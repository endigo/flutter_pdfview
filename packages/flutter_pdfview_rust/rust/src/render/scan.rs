//! Cache the images of one page by paint order. The same XObject can be
//! painted with different colors, transfer functions and transforms.
mod copy;
mod photos;
#[cfg(target_vendor = "apple")]
mod purgeable;
#[cfg(not(target_arch = "wasm32"))]
mod store;
#[cfg(not(target_arch = "wasm32"))]
pub(super) use store::Store;

use std::sync::Arc;

use hayro::hayro_interpret::{
    BlendMode, CacheKey, ClipPath, Context, Device, DrawMode, DrawProps, Image, ImageData,
    ImageDrawProps, InterpreterCache, LumaData, Paint, Path, RectExt, RgbData, TransparencyGroup,
    font::GlyphRun, interpret_page, util::x_y_advances,
};
use hayro::hayro_syntax::{
    Filter,
    content::ops::TypedInstruction,
    object::{Name, Stream},
    page::Page,
};
use hayro::kurbo::{Affine, Rect};
use hayro::vello_cpu::{
    ImageSource, PixelMetadata, Pixmap, RenderContext,
    peniko::{Extend, Fill, ImageQuality, ImageSampler},
};
use pic_scale::{ImageSize, ImageStore, ImageStoreMut, Resampling, ResamplingFunction, Scaler};

// A 300 dpi A4 page fits as RGBA, or as RGB plus a phone-width resample.
const MAX_BYTES: usize = 36 << 20;
const MAX_LAYERS: usize = 256;
const MAX_FIT: usize = 6 << 20;
/// An image as RGBA from which its decoding outweighs a thread.
#[cfg(not(target_arch = "wasm32"))]
const LARGE_IMAGE: usize = 1 << 20;
const PIXEL_BUDGET: usize = MAX_BYTES - MAX_LAYERS * size_of::<Layer>();

#[derive(Default)]
pub(super) struct Scan<'a> {
    layers: Vec<Layer>,
    photos: photos::Photos,
    image_transform: Option<Affine>,
    #[cfg(not(target_arch = "wasm32"))]
    single_photo: Option<hayro::hayro_syntax::object::ObjectIdentifier>,
    /// Whether the samples of all images fit in the cache.
    keeps_samples: bool,
    fonts_and_colors: InterpreterCache<'a>,
}

impl<'a> Scan<'a> {
    pub(super) fn new(page: &Page<'_>) -> Option<Self> {
        if page.resources().x_objects.is_empty() {
            return None;
        }
        // An external graphics state can apply a different transfer function
        // each time the same image is painted, including inside an appearance.
        let mut plain =
            page.resources().ext_g_states.is_empty() && !page.raw().contains_key(b"Annots");
        let mut photos = photos::Photos::default();
        let mut previous = None;
        let mut images_seen = 0;
        let mut simple = plain;
        let mut image_transform = None;
        let mut step = 0;
        let mut ops = hayro::hayro_syntax::content::TypedIter::new(page.content());
        let mut invisible = false;
        let mut saved = Vec::new();
        while let Some(op) = ops.next() {
            use TypedInstruction::*;
            if simple {
                match (step, &op) {
                    (0, SaveState(_)) | (2, XObject(_)) | (3, RestoreState(_)) => {}
                    (1, Transform(t)) => {
                        image_transform = Some(Affine::new([
                            t.0.as_f64(),
                            t.1.as_f64(),
                            t.2.as_f64(),
                            t.3.as_f64(),
                            t.4.as_f64(),
                            t.5.as_f64(),
                        ]));
                    }
                    _ => simple = false,
                }
                step += 1;
            }
            match op {
                MoveTo(_) | StrokePath(_) | FillPathEvenOdd(_) | FillPathNonZero(_)
                | Shading(_) => return None,
                XObject(x) => {
                    let object = page.resources().get_x_object(x.0)?;
                    if object.dict().get::<Name<'_>>(b"Subtype").as_deref() != Some(b"Image") {
                        return None;
                    }
                    images_seen += 1;
                    simple &= !object.dict().contains_key(b"OC");
                    if plain && images_seen <= MAX_LAYERS && photos::is_photo(&object) {
                        if let Some(last) = &previous {
                            photos.record(last, &object);
                        }
                        previous = Some(object);
                    }
                }
                InlineImage(_) => {
                    plain = false;
                    photos = photos::Photos::default();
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
        Some(Self {
            photos,
            image_transform: image_transform.filter(|_| simple && step == 4),
            #[cfg(not(target_arch = "wasm32"))]
            single_photo: previous
                .filter(|_| plain && images_seen == 1)
                .map(|s| s.obj_id()),
            keeps_samples: images(page).fold(0, |total: usize, image| {
                total.saturating_add(native_bytes(&image))
            }) <= PIXEL_BUDGET,
            ..Self::default()
        })
    }

    pub(super) fn draw(
        &mut self,
        page: &Page<'a>,
        width: u16,
        height: u16,
        transform: Affine,
        out: &mut [u8],
    ) -> Option<()> {
        #[cfg(not(target_arch = "wasm32"))]
        if self.has_images_for_two_threads(page)
            && let Some(_permit) = pdfview_parallel::try_acquire()
        {
            self.prepare_on_two_threads(page, width, height, transform);
        }
        #[cfg(target_vendor = "apple")]
        if self.prepare_photo(page, 8 << 20).is_none()
            && self.layers.iter().any(|l| l.rgb.is_some())
        {
            self.layers.clear();
        }
        let mut ctx = RenderContext::new(width, height);
        let target = Rect::new(0., 0., width.into(), height.into());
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
            can_copy: self.layers.len() < 2
                && (!clip || inflate(page_bounds).contains_rect(interior)),
            interior,
            alone: None,
            layers: &mut self.layers,
            photos: &self.photos,
            paths: None,
            ctx: &mut ctx,
            target,
            next: 0,
            keeps_samples: self.keeps_samples,
            supported: true,
            only_prepare: None,
        };
        if self
            .image_transform
            .and_then(|matrix| device.replay(transform * matrix))
            .is_none()
        {
            device.interpret(page, transform, &self.fonts_and_colors);
        }
        let copied = device.copy_alone(clip, out);
        if !device.supported || device.next == 0 {
            return None;
        }
        if clip {
            device.ctx.pop_clip();
        }
        if copied.is_none() {
            super::rasterize_into(ctx, 0, out);
        } else if clip {
            let first = copy::last_band(height);
            let start = usize::from(width) * 4 * usize::from(first);
            super::rasterize_into(ctx, first, &mut out[start..]);
        }
        Some(())
    }
}

fn images<'a>(page: &'a Page<'_>) -> impl Iterator<Item = Stream<'a>> {
    let objects = &page.resources().x_objects;
    objects.keys().filter_map(|name| objects.get(name))
}

#[cfg(not(target_arch = "wasm32"))]
pub(super) fn parallel_image(page: &Page<'_>) -> bool {
    if page.resources().x_objects.len() != 1 {
        return false;
    }
    images(page).next().is_some_and(|image| {
        native_bytes(&image) >= LARGE_IMAGE
            && (image.filters().contains(&Filter::JpxDecode)
                || image.dict().get::<Name<'_>>(b"ColorSpace").as_deref() == Some(b"DeviceCMYK"))
    })
}

/// The size of an image as RGBA.
fn native_bytes(image: &Stream<'_>) -> usize {
    let number = |key: &[u8]| image.dict().get::<u32>(key).unwrap_or_default();
    rgba_bytes(number(b"Width"), number(b"Height"))
}

fn rgba_bytes(width: u32, height: u32) -> usize {
    (width as usize)
        .saturating_mul(height as usize)
        .saturating_mul(4)
}

#[cfg(not(target_arch = "wasm32"))]
impl<'a> Scan<'a> {
    fn has_images_for_two_threads(&self, page: &Page<'_>) -> bool {
        if !self.photos.is_empty() {
            return false;
        }
        let is_ready = |layer: &Layer| layer.bytes() > 0;
        if !self.layers.is_empty() && self.layers.iter().all(is_ready) {
            return false;
        }
        // A JPEG 2000 decoder needs many times the memory of its samples.
        let is_jpx = |image: Stream<'_>| image.filters().contains(&Filter::JpxDecode);
        let sizes = || images(page).map(|image| native_bytes(&image));
        sizes().filter(|&size| size >= LARGE_IMAGE).count() > 1
            && (self.keeps_samples || sizes().all(|size| size <= PIXEL_BUDGET / 4))
            && !images(page).any(is_jpx)
    }

    fn prepare_on_two_threads(
        &mut self,
        page: &Page<'a>,
        width: u16,
        height: u16,
        transform: Affine,
    ) {
        let prepare = |layers: &mut Vec<Layer>, cache: &InterpreterCache<'a>, turn| {
            let target = Rect::new(0., 0., width.into(), height.into());
            let mut device = ImageDevice {
                layers,
                photos: &self.photos,
                paths: None,
                ctx: &mut RenderContext::new(width, height),
                target,
                next: 0,
                keeps_samples: self.keeps_samples,
                supported: true,
                can_copy: false,
                interior: target,
                alone: None,
                only_prepare: Some(turn),
            };
            device.interpret(page, transform, cache);
        };
        let mut others: Vec<Layer> = Vec::with_capacity(self.layers.len());
        for (index, layer) in self.layers.iter_mut().enumerate() {
            let empty = Layer::new(layer.key);
            others.push(if index % 2 == 1 {
                std::mem::replace(layer, empty)
            } else {
                empty
            });
        }
        std::thread::scope(|scope| {
            let helper = super::worker::thread().spawn_scoped(scope, || {
                prepare(&mut others, &InterpreterCache::new(), 1);
            });
            prepare(&mut self.layers, &self.fonts_and_colors, 0);
            super::finish(helper);
        });
        for (layer, other) in self.layers.iter_mut().zip(others).skip(1).step_by(2) {
            *layer = other;
        }
    }
}

/// Allows for the rounding of a page that was scaled to fit whole pixels.
fn inflate(rect: Rect) -> Rect {
    rect.inflate(1. / 1024., 1. / 1024.)
}

struct Layer {
    key: u128,
    source: Source,
    #[cfg(target_vendor = "apple")]
    rgb: Option<purgeable::Pixels>,
    samples: Option<ImageData>,
    /// The samples at the size of the last draw, until Vello needs a pixmap.
    scaled: Option<ImageData>,
    image: Option<Arc<Pixmap>>,
    interpolate: bool,
    ink: Option<[u8; 3]>,
}

/// The size of the decoded samples, which JPEG 2000 can halve repeatedly.
#[derive(Clone, Copy, Default)]
struct Source {
    original: (u32, u32),
    jpx: bool,
    halvings: u32,
    width: u32,
    height: u32,
    scale: (f32, f32),
}

/// Where the scaled samples go.
#[derive(Clone, Copy)]
struct Placement {
    transform: Affine,
    width: u16,
    height: u16,
}

impl Placement {
    fn bounds(&self) -> Rect {
        Rect::new(0., 0., self.width.into(), self.height.into())
    }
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
        for samples in [&mut self.samples, &mut self.scaled].into_iter().flatten() {
            match samples {
                ImageData::Rgb(rgb) => discard_samples(&mut rgb.data),
                ImageData::Luma(gray) => discard_samples(&mut gray.data),
            }
        }
    }
}

fn size(samples: &ImageData) -> usize {
    match samples {
        ImageData::Rgb(rgb) => rgb.data.capacity(),
        ImageData::Luma(gray) => gray.data.capacity(),
    }
}

fn resolution(transform: Affine, w: u32, h: u32, jpx: bool) -> ((u32, u32), u32) {
    let (x, y) = x_y_advances(&transform);
    let shown = |n: u32, scale: f64| ((scale * f64::from(n)).ceil() as u32).max(1);
    let target = (shown(w, x.length()), shown(h, y.length()));
    let halvings = if jpx {
        let levels = |n: u32, target: u32| (n / target).checked_ilog2().unwrap_or(0);
        levels(w, target.0).min(levels(h, target.1))
    } else {
        0
    };
    (target, halvings)
}

impl Layer {
    fn new(key: u128) -> Self {
        Self {
            key,
            source: Source::default(),
            #[cfg(target_vendor = "apple")]
            rgb: None,
            samples: None,
            scaled: None,
            image: None,
            interpolate: false,
            ink: None,
        }
    }

    fn bytes(&self) -> usize {
        let samples = [&self.samples, &self.scaled].into_iter().flatten();
        let image = self
            .image
            .iter()
            .map(|image| image.data_as_u8_slice().len());
        #[cfg(target_vendor = "apple")]
        let retained = self.rgb.as_ref().map_or(0, |rgb| rgb.len);
        #[cfg(not(target_vendor = "apple"))]
        let retained = 0;
        samples
            .map(size)
            .chain(image)
            .fold(retained, usize::saturating_add)
    }

    fn rgb(&self) -> Option<&[u8]> {
        #[cfg(target_vendor = "apple")]
        if let Some(rgb) = &self.rgb {
            return Some(rgb.data());
        }
        None
    }

    fn draw(&mut self, ctx: &mut RenderContext, placement: Placement) -> Option<()> {
        let image = self.pixmap(placement)?;
        self.paint(
            ctx,
            image,
            placement.transform,
            placement.bounds(),
            Extend::Pad,
        );
        Some(())
    }

    /// Paints in a group, as hayro does, because that rounds a clipped edge differently.
    fn paint_in_group(
        &self,
        ctx: &mut RenderContext,
        image: Arc<Pixmap>,
        placement: Affine,
        bounds: Rect,
        y_extend: Extend,
    ) {
        ctx.push_layer(None, Some(Default::default()), Some(1.), None, None);
        self.paint(ctx, image, placement, bounds, y_extend);
        ctx.pop_layer();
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

    fn decode(&mut self, image: Image<'_, '_>, target: (u32, u32)) -> Option<()> {
        let (w, h) = (image.width(), image.height());
        match image {
            Image::Raster(r) => r.with_rgba(
                |data, alpha| {
                    if alpha.is_none() {
                        self.samples = Some(data);
                    }
                },
                Some(target),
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
                Some(target),
            ),
        }
        let data = self.samples.as_ref()?;
        if data.width() > w || data.height() > h {
            return None;
        }
        self.source = Source {
            original: (w, h),
            width: data.width(),
            height: data.height(),
            scale: data.scale_factors(),
            ..self.source
        };
        self.interpolate = data.interpolate();
        Some(())
    }

    /// Makes the samples ready for `transform` and says where they go.
    fn prepare(&mut self, image: Image<'_, '_>, transform: Affine) -> Option<Placement> {
        let (w, h) = (image.width(), image.height());
        let stream = match &image {
            Image::Raster(r) => r.stream(),
            Image::Stencil(s) => s.stream(),
        };
        if [b"Mask".as_slice(), b"SMask", b"SMaskInData"]
            .iter()
            .any(|key| stream.dict().contains_key(key))
        {
            return None;
        }
        let jpx = stream.filters().contains(&Filter::JpxDecode);
        let (target, halvings) = resolution(transform, w, h, jpx);
        if self.source.halvings != halvings {
            (self.samples, self.scaled, self.image) = (None, None, None);
            self.source = Source {
                halvings,
                ..Source::default()
            };
        }
        self.source.jpx = jpx;
        if self.source.width == 0 {
            self.decode(image, target)?;
            return self.scale(transform);
        }
        if let Some(placement) = self.ready(transform) {
            return Some(placement);
        }
        if self.samples.is_none() && self.rgb().is_none() {
            (self.scaled, self.image) = (None, None);
            self.decode(image, target)?;
        }
        self.scale(transform)
    }

    fn ready(&self, transform: Affine) -> Option<Placement> {
        let placement = self.place(transform);
        let size = (placement.width, placement.height);
        (self.image.as_ref().map(|i| (i.width(), i.height())) == Some(size)
            || self.scaled.as_ref().is_some_and(|s| fits(s, placement)))
        .then_some(placement)
    }

    fn place(&self, transform: Affine) -> Placement {
        let Source {
            width: w,
            height: h,
            scale: (scale_x, scale_y),
            ..
        } = self.source;
        let transform = transform * Affine::scale_non_uniform(scale_x.into(), scale_y.into());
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
        Placement {
            transform: transform
                * Affine::scale_non_uniform(w as f64 / width as f64, h as f64 / height as f64),
            width,
            height,
        }
    }

    fn scale(&mut self, transform: Affine) -> Option<Placement> {
        let placement = self.place(transform);
        (self.scaled, self.image) = (None, None);
        let (w, h) = self.source.original;
        let budget = rgba_bytes(w, h);
        let bytes = rgba_bytes(placement.width.into(), placement.height.into());
        if bytes > budget || bytes > isize::MAX as usize {
            return None;
        }
        #[cfg(target_vendor = "apple")]
        if let Some(rgb) = &self.rgb {
            if (w, h) != (placement.width.into(), placement.height.into()) {
                // A large fit can use both planes while drawing. Trim the
                // scaled pixels first so a zoom can reuse the volatile RGB.
                self.scaled = Some(resample_rgb(rgb.data(), self.source, placement, false)?);
            }
            return Some(placement);
        }
        let samples = self.samples.take()?;
        if fits(&samples, placement) {
            self.samples = Some(samples);
            return Some(placement);
        }
        self.scaled = Some(resample(&samples, self.source, placement)?);
        if size(&samples) <= budget - bytes {
            self.samples = Some(samples);
        }
        Some(placement)
    }

    fn pixmap(&mut self, placement: Placement) -> Option<Arc<Pixmap>> {
        if self.image.is_none() {
            let samples = self.scaled.take().or_else(|| self.samples.take())?;
            let pixels = match samples {
                ImageData::Rgb(color) => expand_in_place(color.data, opaque::<3>),
                ImageData::Luma(gray) => match self.ink {
                    None => expand_in_place(gray.data, opaque::<1>),
                    // Stencil samples are coverage. Match hayro's premultiplication rounding.
                    Some(ink) => expand_in_place(gray.data, |&[value]| {
                        let [r, g, b] =
                            ink.map(|c| ((u16::from(c) * u16::from(value) + 255) >> 8) as u8);
                        [r, g, b, value]
                    }),
                },
            }?;
            self.image = Some(Arc::new(Pixmap::from_parts(
                pixels,
                placement.width,
                placement.height,
                PixelMetadata {
                    may_have_transparency: self.ink.is_some(),
                    ..Default::default()
                },
            )));
        }
        self.image.clone()
    }

    /// Drops what only another draw at the same size could use.
    fn keep_source(&mut self, has_room: bool) {
        if self.source.halvings > 0 || !has_room {
            (self.samples, self.scaled, self.image) = (None, None, None);
        }
        if self.samples.is_some() || self.rgb().is_some() {
            (self.scaled, self.image) = (None, None);
        }
    }
}

fn fits(samples: &ImageData, placement: Placement) -> bool {
    (samples.width(), samples.height()) == (placement.width.into(), placement.height.into())
}

fn opaque<const N: usize>(sample: &[u8; N]) -> [u8; 4] {
    let [r, g, b] = if N == 1 {
        [sample[0]; 3]
    } else {
        [sample[0], sample[1], sample[2]]
    };
    [r, g, b, 255]
}

// Grow backwards so the full decoded scan and its RGBA copy need not coexist.
// Batching lets the compiler vectorize the conversion despite overlapping buffers.
fn expand_in_place<const N: usize>(
    mut data: Vec<u8>,
    rgba: impl Fn(&[u8; N]) -> [u8; 4],
) -> Option<Vec<u8>> {
    let count = data.len() / N;
    // On the web a failed allocation would close every open document.
    let bytes = count.checked_mul(4)?;
    data.try_reserve_exact(bytes.checked_sub(data.len())?)
        .ok()?;
    data.resize(bytes, 0);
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

fn resample_rgb(
    data: &[u8],
    source: Source,
    placement: Placement,
    interpolate: bool,
) -> Option<ImageData> {
    let size = ImageSize::new(source.width as usize, source.height as usize);
    let dest = ImageSize::new(placement.width.into(), placement.height.into());
    let plan = Scaler::new(ResamplingFunction::Hermite)
        .plan_rgb_resampling(size, dest)
        .ok()?;
    Some(ImageData::Rgb(RgbData {
        data: resize(data, size, dest, plan.as_ref())?,
        width: placement.width.into(),
        height: placement.height.into(),
        scale_factors: source.scale,
        interpolate,
    }))
}

fn resample(samples: &ImageData, source: Source, placement: Placement) -> Option<ImageData> {
    match samples {
        ImageData::Rgb(color) => resample_rgb(&color.data, source, placement, color.interpolate),
        ImageData::Luma(gray) => {
            let size = ImageSize::new(source.width as usize, source.height as usize);
            let dest = ImageSize::new(placement.width.into(), placement.height.into());
            let plan = Scaler::new(ResamplingFunction::Hermite)
                .plan_planar_resampling(size, dest)
                .ok()?;
            Some(ImageData::Luma(LumaData {
                data: resize(&gray.data, size, dest, plan.as_ref())?,
                width: placement.width.into(),
                height: placement.height.into(),
                interpolate: gray.interpolate,
                scale_factors: source.scale,
            }))
        }
    }
}

fn resize<const N: usize>(
    data: &[u8],
    source: ImageSize,
    dest: ImageSize,
    plan: &Resampling<u8, N>,
) -> Option<Vec<u8>> {
    let len = dest.width.checked_mul(dest.height)?.checked_mul(N)?;
    let mut scaled = Vec::new();
    scaled.try_reserve_exact(len).ok()?;
    scaled.resize(len, 0);
    let src = ImageStore::from_slice(data, source.width, source.height).ok()?;
    let mut dst = ImageStoreMut::from_slice(&mut scaled, dest.width, dest.height).ok()?;
    plan.resample(&src, &mut dst).ok()?;
    Some(scaled)
}

struct ImageDevice<'a> {
    layers: &'a mut Vec<Layer>,
    photos: &'a photos::Photos,
    paths: Option<&'a mut super::paths::Paths>,
    ctx: &'a mut RenderContext,
    target: Rect,
    next: usize,
    keeps_samples: bool,
    supported: bool,
    can_copy: bool,
    interior: Rect,
    /// The first image while nothing else was painted. It covers the target.
    alone: Option<Placement>,
    /// Whether to skip drawing, and to prepare only the even or the odd images.
    only_prepare: Option<usize>,
}

pub(super) fn record_paths(page: &Page<'_>) -> Option<super::paths::Paths> {
    let resources = page.resources();
    if !resources.x_objects.is_empty()
        || !resources.ext_g_states.is_empty()
        || !resources.patterns.is_empty()
        || page.raw().contains_key(b"Annots")
        || !(65536..=2_000_000).contains(&page.content().len())
    {
        return None;
    }
    // Avoid a second pass through text, clipped artwork and dashed strokes.
    if page
        .content()
        .windows(2)
        .any(|op| matches!(op, b"BT" | b" W" | b"] " | b"cm"))
    {
        return None;
    }
    let mut paths = super::paths::Paths::default();
    let target = page.intersected_crop_box().to_kurbo();
    let mut device = ImageDevice {
        paths: Some(&mut paths),
        layers: &mut Vec::new(),
        photos: &photos::Photos::default(),
        ctx: &mut RenderContext::new(1, 1),
        target,
        next: 0,
        keeps_samples: false,
        supported: true,
        can_copy: false,
        interior: target,
        alone: None,
        only_prepare: None,
    };
    device.interpret(page, Affine::IDENTITY, &InterpreterCache::new());
    device.supported.then_some(paths)
}

impl ImageDevice<'_> {
    fn interpret<'a>(&mut self, page: &Page<'a>, transform: Affine, cache: &InterpreterCache<'a>) {
        let settings = crate::fonts::settings().clone();
        let mut state = Context::new(transform, self.target, cache, page.xref(), settings);
        interpret_page(page, &mut state, self);
    }

    // A single q / cm / Do / Q with its samples still resident. Concatenate
    // the two transforms separately to preserve the interpreter’s rounding.
    fn replay(&mut self, matrix: Affine) -> Option<()> {
        let [layer] = self.layers.as_mut_slice() else {
            return None;
        };
        let (w, h) = layer.source.original;
        if !self.can_copy || w == 0 || h == 0 || layer.ink.is_some() {
            return None;
        }
        let transform =
            matrix * Affine::new([1. / f64::from(w), 0., 0., -1. / f64::from(h), 0., 1.]);
        let placed = transform.transform_rect_bbox(Rect::new(0., 0., w.into(), h.into()));
        if !inflate(placed).contains_rect(self.interior)
            || (self.interior != self.target && placed.y1 > self.target.y1)
            || resolution(transform, w, h, layer.source.jpx).1 != layer.source.halvings
        {
            return None;
        }
        let placement = layer.ready(transform).or_else(|| {
            if layer.samples.is_none() && layer.rgb().is_none() {
                return None;
            }
            layer.scale(transform)
        })?;
        self.next = 1;
        self.alone = Some(placement);
        self.trim(0);
        Some(())
    }

    fn paint(&mut self, image: Image<'_, '_>, transform: Affine) -> Option<()> {
        self.paint_alone()?;
        let (w, h) = (
            u16::try_from(image.width()).ok()?,
            u16::try_from(image.height()).ok()?,
        );
        let key = image.cache_key();
        let original = self.photos.original(key);
        let key = original.unwrap_or(key);
        if self.next == self.layers.len() {
            if self.next >= MAX_LAYERS {
                return None;
            }
            self.layers.push(Layer::new(key));
        }
        let index = if original.is_some() {
            self.layers[..self.next]
                .iter()
                .position(|l| l.key == key)
                .unwrap_or(self.next)
        } else {
            self.next
        };
        let layer = &mut self.layers[index];
        self.next += 1;
        if layer.key != key {
            return None;
        }
        let placed = transform.transform_rect_bbox(Rect::new(0., 0., w.into(), h.into()));
        if !placed.overlaps(self.target) {
            return Some(());
        }
        if self.only_prepare.is_some_and(|turn| index % 2 != turn) {
            return Some(());
        }
        let placement = layer.prepare(image, transform)?;
        self.trim(index);
        if self.only_prepare.is_some() {
            return Some(());
        }
        if self.can_copy
            && self.next == 1
            && inflate(placed).contains_rect(self.interior)
            && (self.interior == self.target || placed.y1 <= self.target.y1)
        {
            self.alone = Some(placement);
            return Some(());
        }
        self.layers[index].draw(self.ctx, placement)?;
        if original.is_none() {
            self.release(index, placed);
        }
        self.trim(self.next);
        Some(())
    }

    /// Drops samples and then whole images, but none from the layer `keep` on.
    fn trim(&mut self, keep: usize) {
        let budget = match self.only_prepare {
            Some(_) => PIXEL_BUDGET / 2,
            None => PIXEL_BUDGET,
        };
        let mut held = self
            .layers
            .iter()
            .map(Layer::bytes)
            .fold(0, usize::saturating_add);
        for layer in self.layers.iter_mut() {
            if (held > budget || !self.keeps_samples)
                && (layer.scaled.is_some() || layer.image.is_some())
            {
                held -= layer.samples.take().as_ref().map_or(0, size);
            }
        }
        for layer in &mut self.layers[..keep] {
            if held > budget {
                held -= layer.bytes();
                (layer.samples, layer.scaled, layer.image) = (None, None, None);
            }
        }
    }

    /// A whole image has no adjacent tiles that need the same resample.
    fn release(&mut self, index: usize, placed: Rect) {
        let target = self.target.inflate(1. / 256., 1. / 256.);
        if target.contains_rect(placed) {
            self.layers[index].keep_source(self.keeps_samples);
        }
    }

    fn paint_alone(&mut self) -> Option<()> {
        let Some(placement) = self.alone.take() else {
            return Some(());
        };
        let layer = &mut self.layers[0];
        let image = layer.pixmap(placement)?;
        let (transform, bounds) = (placement.transform, placement.bounds());
        layer.paint_in_group(self.ctx, image, transform, bounds, Extend::Pad);
        Some(())
    }

    fn copy_alone(&mut self, clipped: bool, out: &mut [u8]) -> Option<()> {
        let placement = self.alone.filter(|_| self.supported)?;
        let copied = self.layers[0].copy(self.ctx, placement, clipped, out);
        if copied.is_none() {
            self.supported = self.paint_alone().is_some();
        }
        // An oversized JPEG cannot stay decoded. Keep its phone-sized
        // resample instead. JPEG 2000 needs the memory for its next decode.
        let layer = &mut self.layers[0];
        if cfg!(not(target_arch = "wasm32"))
            && copied.is_some()
            && !self.keeps_samples
            && layer.source.halvings == 0
            && layer.scaled.as_ref().is_some_and(|s| size(s) <= MAX_FIT)
        {
            layer.samples = None;
        } else {
            self.release(
                0,
                placement.transform.transform_rect_bbox(placement.bounds()),
            );
        }
        self.trim(self.next);
        copied
    }
}

impl<'a> Device<'a> for ImageDevice<'_> {
    fn defers_hairlines(&self) -> bool {
        self.paths.is_some()
    }

    fn draw_image(&mut self, image: Image<'a, '_>, props: ImageDrawProps<'a>) {
        self.supported = self.supported
            && self.paths.is_none()
            && props.soft_mask.is_none()
            && props.blend_mode == BlendMode::Normal
            && self.paint(image, props.transform).is_some();
    }

    fn draw_path(&mut self, path: &Path, props: DrawProps<'a>, mode: &DrawMode) {
        self.supported = self.supported
            && path.as_rect().is_none()
            && self
                .paths
                .as_mut()
                .is_some_and(|paths| paths.record(path, props, mode).is_some());
    }

    fn draw_glyph_run(&mut self, _: &GlyphRun<'_, 'a>, _: DrawProps<'a>, mode: &DrawMode) {
        self.supported &= self.paths.is_none() && matches!(mode, DrawMode::Invisible);
    }

    fn push_clip_path(&mut self, clip: &ClipPath) {
        let Some(rect) = clip.path.as_rect() else {
            self.supported = false;
            return;
        };
        self.can_copy = false;
        self.supported = self.supported && self.paths.is_none() && self.paint_alone().is_some();
        if self.supported {
            self.ctx.set_transform(Affine::IDENTITY);
            self.ctx.set_fill_rule(Fill::NonZero);
            self.ctx.push_clip_rect(&rect);
        }
    }

    fn pop_clip(&mut self) {
        if self.supported {
            self.ctx.pop_clip();
        }
    }

    fn push_transparency_group(&mut self, group: TransparencyGroup<'a>) {
        let TransparencyGroup {
            opacity,
            soft_mask: mask,
            blend_mode: blend,
            ..
        } = group;
        self.can_copy &= opacity == 1.;
        self.supported = self.supported
            && self.paths.is_none()
            && mask.is_none()
            && blend == BlendMode::Normal
            && self.paint_alone().is_some();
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
