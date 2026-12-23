//! Cache the images of one page by paint order. The same XObject can be
//! painted with different colors, transfer functions and transforms.
mod crop;
#[cfg(not(target_arch = "wasm32"))]
mod store;
#[cfg(not(target_arch = "wasm32"))]
pub(super) use store::Store;

use std::sync::Arc;

use hayro::hayro_interpret::{
    BlendMode, CacheKey, ClipPath, Context, Device, DrawMode, DrawProps, Image, ImageData,
    ImageDrawProps, InterpreterCache, Paint, RectExt, SoftMask, font::GlyphRun, interpret_page,
    util::x_y_advances,
};
use hayro::hayro_syntax::{Filter, content::ops::TypedInstruction, object::Name, page::Page};
use hayro::kurbo::{Affine, BezPath, Rect};
use hayro::vello_cpu::{
    ImageSource, PixelMetadata, Pixmap, RenderContext,
    peniko::{Extend, Fill, ImageQuality, ImageSampler},
};
use pic_scale::{ImageSize, ImageStore, ImageStoreMut, Resampling, ResamplingFunction, Scaler};

// A 300 dpi A4 page fits as RGBA, or as RGB plus a phone-width resample.
const MAX_BYTES: usize = 36 << 20;
const MAX_LAYERS: usize = 256;
const PIXEL_BUDGET: usize = MAX_BYTES - MAX_LAYERS * size_of::<Layer>();

#[derive(Default)]
pub(super) struct Scan<'a> {
    layers: Vec<Layer>,
    fonts_and_colors: InterpreterCache<'a>,
}

impl<'a> Scan<'a> {
    pub(super) fn new(page: &Page<'_>) -> Option<Self> {
        if page.resources().x_objects.is_empty() {
            return None;
        }
        // Avoid a speculative interpretation of long text and path streams.
        // The device checks the actual paint operations, including appearances.
        let mut ops = page.typed_operations();
        let mut invisible = false;
        let mut saved = Vec::new();
        while let Some(op) = ops.next() {
            use TypedInstruction::*;
            match op {
                MoveTo(_) | StrokePath(_) | FillPathEvenOdd(_) | FillPathNonZero(_)
                | Shading(_) => return None,
                XObject(x) => {
                    let object = page.resources().get_x_object(x.0)?;
                    if object.dict().get::<Name<'_>>(b"Subtype").as_deref() != Some(b"Image") {
                        return None;
                    }
                }
                SaveState(_) => saved.push(invisible),
                RestoreState(_) => invisible = saved.pop().unwrap_or_default(),
                TextRenderingMode(mode) => invisible = mode.0.as_i64() == 3,
                ShowText(_) | ShowTexts(_) | NextLineAndShowText(_) | ShowTextWithParameters(_)
                    if !invisible =>
                {
                    return None;
                }
                _ => {}
            }
        }
        Some(Self::default())
    }

    pub(super) fn draw(
        &mut self,
        page: &Page<'a>,
        width: u16,
        height: u16,
        transform: Affine,
    ) -> Option<Pixmap> {
        let mut ctx = RenderContext::new(width, height);
        let target = Rect::new(0., 0., width.into(), height.into());
        let mut state = Context::new(
            transform,
            target,
            &self.fonts_and_colors,
            page.xref(),
            crate::fonts::settings().clone(),
        );
        // Match the crop tolerance in hayro::render_into.
        let crop = page.intersected_crop_box().to_kurbo();
        let page_bounds = transform.transform_rect_bbox(crop);
        let clip = !page_bounds
            .inflate(1. / 256., 1. / 256.)
            .contains_rect(target);
        if clip {
            ctx.set_transform(transform);
            ctx.push_clip_rect(&crop);
        }
        let interior = if clip {
            Rect {
                y1: target.y1 - 1.,
                ..target
            }
        } else {
            target
        };
        let mut device = ImageDevice {
            can_crop: self.layers.len() == 1 && (!clip || page_bounds.contains_rect(interior)),
            interior,
            crop: None,
            layers: &mut self.layers,
            ctx: &mut ctx,
            target,
            next: 0,
            remaining: PIXEL_BUDGET,
            supported: true,
        };
        interpret_page(page, &mut state, &mut device);
        if !device.supported || device.next == 0 {
            return None;
        }
        if clip {
            device.ctx.pop_clip();
        }
        if let Some(mut pixels) = device.crop {
            if clip {
                let first = crop::last_band(height);
                let last = super::rasterize_rows(ctx, first, height - first);
                let start = usize::from(width) * 4 * usize::from(first);
                pixels.data_as_u8_slice_mut()[start..].copy_from_slice(last.data_as_u8_slice());
            }
            return Some(pixels);
        }
        Some(super::rasterize(ctx))
    }
}

struct Layer {
    key: u128,
    samples: Option<ImageData>,
    image: Option<Arc<Pixmap>>,
    interpolate: bool,
    ink: Option<[u8; 3]>,
}

#[cfg(target_os = "android")]
fn discard_samples(bytes: &mut [u8]) {
    if bytes.len() < 1 << 20 {
        return;
    }
    let page = unsafe { libc::sysconf(libc::_SC_PAGESIZE) } as usize;
    if !page.is_power_of_two() {
        return;
    }
    let offset = bytes.as_ptr().align_offset(page);
    if offset >= bytes.len() {
        return;
    }
    let pages = &mut bytes[offset..];
    let len = pages.len() / page * page;
    // Android can retain freed multi-megabyte scans in its allocator. Only
    // discard complete pages inside a buffer we're about to release.
    unsafe { libc::madvise(pages.as_mut_ptr().cast(), len, libc::MADV_DONTNEED) };
}

#[cfg(target_os = "android")]
impl Drop for Layer {
    fn drop(&mut self) {
        match &mut self.samples {
            Some(ImageData::Rgb(rgb)) => discard_samples(&mut rgb.data),
            Some(ImageData::Luma(gray)) => discard_samples(&mut gray.data),
            None => {}
        }
    }
}

impl Layer {
    fn draw(
        &mut self,
        ctx: &mut RenderContext,
        image: Image<'_, '_>,
        transform: Affine,
    ) -> Option<()> {
        let (placement, image) = self.prepare(image, transform)?;
        let bounds = Rect::new(0., 0., image.width().into(), image.height().into());
        self.paint(ctx, image, placement, bounds, Extend::Pad);
        Some(())
    }

    fn paint(
        &self,
        ctx: &mut RenderContext,
        image: Arc<Pixmap>,
        placement: Affine,
        bounds: Rect,
        y_extend: Extend,
    ) {
        ctx.set_aliasing_threshold(Some(1));
        ctx.set_transform(placement);
        ctx.set_paint(hayro::vello_cpu::Image {
            image: ImageSource::Pixmap(image),
            sampler: ImageSampler {
                x_extend: Extend::Pad,
                y_extend,
                quality: if self.interpolate {
                    ImageQuality::Medium
                } else {
                    ImageQuality::Low
                },
                alpha: 1.,
            },
        });
        ctx.fill_rect(&bounds);
        ctx.set_aliasing_threshold(None);
    }

    fn decode(&mut self, image: Image<'_, '_>) -> Option<()> {
        let (w, h) = (image.width(), image.height());
        let stream = match &image {
            Image::Raster(r) => r.stream(),
            Image::Stencil(s) => s.stream(),
        };
        if stream.filters().contains(&Filter::JpxDecode)
            || stream.dict().contains_key(b"Mask")
            || stream.dict().contains_key(b"SMask")
        {
            return None;
        }
        match image {
            Image::Raster(r) => r.with_rgba(
                |data, alpha| {
                    if alpha.is_none() {
                        self.samples = Some(data);
                    }
                },
                None,
            ),
            Image::Stencil(s) => s.with_stencil(
                |mask, paint| {
                    if let Paint::Color(color) = paint
                        && let [r, g, b, 255] = color.to_rgba().to_rgba8()
                    {
                        self.ink = Some([r, g, b]);
                        self.samples = Some(ImageData::Luma(mask));
                    }
                },
                None,
            ),
        }
        let data = self.samples.as_ref()?;
        if (data.width(), data.height()) != (w, h) || data.scale_factors() != (1., 1.) {
            return None;
        }
        self.interpolate = data.interpolate();
        Some(())
    }

    fn prepare(
        &mut self,
        image: Image<'_, '_>,
        transform: Affine,
    ) -> Option<(Affine, Arc<Pixmap>)> {
        let (w, h) = (image.width(), image.height());
        // Match hayro 0.10's f32 rounding before Hermite resampling.
        let (x, y) = x_y_advances(&transform);
        let (sx, sy) = (x.length() as f32, y.length() as f32);
        let dimension =
            |n: u32, scale: f32| (n as f32 * scale).ceil().clamp(1., (u16::MAX / 2) as f32) as u16;
        let (width, height) = if sx < 1. || sy < 1. {
            (dimension(w, sx), dimension(h, sy))
        } else {
            (w as u16, h as u16)
        };
        let placement = transform
            * Affine::scale_non_uniform(w as f64 / width as f64, h as f64 / height as f64);
        if let Some(pixmap) = &self.image
            && (pixmap.width(), pixmap.height()) == (width, height)
        {
            return Some((placement, pixmap.clone()));
        }
        self.image = None;
        let budget = w as usize * h as usize * 4;
        if width as usize * height as usize * 4 > budget {
            return None;
        }
        if self.samples.is_none() {
            self.decode(image)?;
        }
        let dest = ImageSize::new(width.into(), height.into());
        let pixels = self.pixels(dest, budget)?;
        let pixmap = Arc::new(Pixmap::from_parts(
            pixels,
            width,
            height,
            PixelMetadata {
                may_have_transparency: self.ink.is_some(),
                ..Default::default()
            },
        ));
        self.image = Some(pixmap.clone());
        Some((placement, pixmap))
    }

    fn pixels(&mut self, dest: ImageSize, budget: usize) -> Option<Vec<u8>> {
        let samples = self.samples.take()?;
        let source = ImageSize::new(samples.width() as usize, samples.height() as usize);
        let rgb = |&[r, g, b]: &[u8; 3]| [r, g, b, 255];
        let luma = |&[value]: &[u8; 1]| match self.ink {
            None => [value, value, value, 255],
            Some(ink) => {
                // Stencil samples are coverage. Match hayro's premultiplication rounding.
                let [r, g, b] = ink.map(|c| ((u16::from(c) * u16::from(value) + 255) >> 8) as u8);
                [r, g, b, value]
            }
        };
        if source == dest {
            return match samples {
                ImageData::Rgb(color) => expand_in_place(color.data, rgb),
                ImageData::Luma(gray) => expand_in_place(gray.data, luma),
            };
        }
        let scaler = Scaler::new(ResamplingFunction::Hermite);
        let (pixels, capacity) = match &samples {
            ImageData::Rgb(color) => {
                let plan = scaler.plan_rgb_resampling(source, dest).ok()?;
                (
                    resize(&color.data, source, dest, plan.as_ref(), rgb)?,
                    color.data.capacity(),
                )
            }
            ImageData::Luma(gray) => {
                let plan = scaler.plan_planar_resampling(source, dest).ok()?;
                (
                    resize(&gray.data, source, dest, plan.as_ref(), luma)?,
                    gray.data.capacity(),
                )
            }
        };
        if pixels.capacity() + capacity <= budget {
            self.samples = Some(samples);
        }
        Some(pixels)
    }
}

// Grow backwards so the full decoded scan and its RGBA copy need not coexist.
// Batching lets the compiler vectorize the conversion despite overlapping buffers.
fn expand_in_place<const N: usize>(
    mut data: Vec<u8>,
    rgba: impl Fn(&[u8; N]) -> [u8; 4],
) -> Option<Vec<u8>> {
    let count = data.len() / N;
    // On the web a failed allocation would close every open document.
    data.try_reserve_exact(count * 4 - data.len()).ok()?;
    data.resize(count * 4, 0);
    let mut block = [[0; N]; 256];
    for start in (0..count).step_by(block.len()).rev() {
        let end = count.min(start + block.len());
        let input = &mut block[..end - start];
        input.copy_from_slice(data[start * N..end * N].as_chunks::<N>().0);
        let output = data[start * 4..end * 4].as_chunks_mut::<4>().0;
        for (dst, src) in output.iter_mut().zip(input) {
            *dst = rgba(src);
        }
    }
    Some(data.into_boxed_slice().into_vec())
}

fn resize<const N: usize>(
    data: &[u8],
    source: ImageSize,
    dest: ImageSize,
    plan: &Resampling<u8, N>,
    rgba: impl Fn(&[u8; N]) -> [u8; 4],
) -> Option<Vec<u8>> {
    let mut scaled = vec![0; dest.width * dest.height * N];
    let src = ImageStore::from_slice(data, source.width, source.height).ok()?;
    let mut dst = ImageStoreMut::from_slice(&mut scaled, dest.width, dest.height).ok()?;
    plan.resample(&src, &mut dst).ok()?;
    let mut pixels = vec![0; dest.width * dest.height * 4];
    for (dst, src) in pixels
        .as_chunks_mut::<4>()
        .0
        .iter_mut()
        .zip(scaled.as_chunks::<N>().0)
    {
        *dst = rgba(src);
    }
    Some(pixels)
}

struct ImageDevice<'a> {
    layers: &'a mut Vec<Layer>,
    ctx: &'a mut RenderContext,
    target: Rect,
    next: usize,
    remaining: usize,
    supported: bool,
    can_crop: bool,
    interior: Rect,
    crop: Option<Pixmap>,
}

impl ImageDevice<'_> {
    fn paint(&mut self, image: Image<'_, '_>, transform: Affine) -> Option<()> {
        let (w, h) = (
            u16::try_from(image.width()).ok()?,
            u16::try_from(image.height()).ok()?,
        );
        // Reserve each layer's native RGBA size even if this tile misses it.
        let pixels = w as usize * h as usize;
        self.remaining = self.remaining.checked_sub(pixels.checked_mul(4)?)?;
        let key = image.cache_key();
        if self.next == self.layers.len() {
            if self.next >= MAX_LAYERS {
                return None;
            }
            self.layers.push(Layer {
                key,
                samples: None,
                image: None,
                interpolate: false,
                ink: None,
            });
        }
        let layer = &mut self.layers[self.next];
        self.next += 1;
        if layer.key != key {
            return None;
        }
        let bounds = Rect::new(0., 0., w.into(), h.into());
        let placed = transform.transform_rect_bbox(bounds);
        if placed.overlaps(self.target) {
            if self.crop.is_some() {
                return None;
            }
            let clipped = self.interior != self.target;
            if self.can_crop
                && self.next == 1
                && placed.contains_rect(self.interior)
                && (!clipped || placed.y1 <= self.target.y1)
            {
                self.crop = layer.crop(self.ctx, transform, bounds, clipped);
                if self.crop.is_some() {
                    return Some(());
                }
            }
            layer.draw(self.ctx, image, transform)?;
            // A whole image has no adjacent tiles that need the same resample.
            if layer.samples.is_some()
                && self
                    .target
                    .inflate(1. / 256., 1. / 256.)
                    .contains_rect(placed)
            {
                layer.image = None;
            }
        }
        Some(())
    }
}

impl<'a> Device<'a> for ImageDevice<'_> {
    fn draw_image(&mut self, image: Image<'a, '_>, props: ImageDrawProps<'a>) {
        self.supported = self.supported
            && props.soft_mask.is_none()
            && props.blend_mode == BlendMode::Normal
            && self.paint(image, props.transform).is_some();
    }

    fn draw_path(&mut self, _: &BezPath, _: DrawProps<'a>, _: &DrawMode) {
        self.supported = false;
    }

    fn draw_glyph_run(&mut self, _: &GlyphRun<'_, 'a>, _: DrawProps<'a>, mode: &DrawMode) {
        self.supported &= matches!(mode, DrawMode::Invisible);
    }

    fn push_clip_rect(&mut self, rect: &Rect) {
        self.can_crop = false;
        if self.supported {
            self.ctx.set_transform(Affine::IDENTITY);
            self.ctx.set_fill_rule(Fill::NonZero);
            self.ctx.push_clip_rect(rect);
        }
    }

    fn push_clip_path(&mut self, _: &ClipPath) {
        self.supported = false;
    }

    fn pop_clip(&mut self) {
        if self.supported {
            self.ctx.pop_clip();
        }
    }

    fn push_transparency_group(
        &mut self,
        opacity: f32,
        mask: Option<SoftMask<'a>>,
        blend: BlendMode,
        _: bool,
        _: bool,
    ) {
        self.can_crop &= opacity == 1.;
        self.supported &= mask.is_none() && blend == BlendMode::Normal;
        if self.supported {
            self.ctx
                .push_layer(None, Some(Default::default()), Some(opacity), None, None);
        }
    }

    fn pop_transparency_group(&mut self) {
        if self.supported {
            self.ctx.pop_layer();
        }
    }
}

#[cfg(test)]
mod tests;
