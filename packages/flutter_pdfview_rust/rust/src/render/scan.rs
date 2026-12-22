//! A page consisting of one raster XObject has the same source pixels in every
//! tile. Keep its samples and at most one Vello image on the render worker.
use std::sync::Arc;

use hayro::hayro_interpret::{
    BlendMode, ClipPath, Context, Device, DrawMode, DrawProps, Image, ImageData, ImageDrawProps,
    InterpreterCache, InterpreterSettings, RectExt, SoftMask, font::GlyphRun, interpret_page,
    util::x_y_advances,
};
use hayro::hayro_syntax::{Filter, content::ops::TypedInstruction, object::Name, page::Page};
use hayro::kurbo::{Affine, BezPath, Rect};
use hayro::vello_cpu::{
    ImageSource, PixelMetadata, Pixmap, RenderContext,
    peniko::{Extend, ImageQuality, ImageSampler},
};
use pic_scale::{ImageSize, ImageStore, ImageStoreMut, Resampling, ResamplingFunction, Scaler};

// A 300 dpi A4 page fits as RGBA, or as RGB plus a phone-width resample.
const MAX_BYTES: usize = 36 << 20;

#[derive(Default)]
pub(super) struct Scan {
    samples: Option<ImageData>,
    image: Option<Arc<Pixmap>>,
    interpolate: bool,
}

impl Scan {
    pub(super) fn new(page: &Page<'_>) -> Option<Self> {
        if page.raw().contains_key(b"Annots") {
            return None;
        }
        let mut ops = page.typed_operations();
        let mut found = false;
        while let Some(op) = ops.next() {
            match op {
                TypedInstruction::SaveState(_)
                | TypedInstruction::RestoreState(_)
                | TypedInstruction::Transform(_) => {}
                TypedInstruction::XObject(x) if !found => {
                    let stream = page.resources().get_x_object(x.0)?;
                    let dict = stream.dict();
                    if dict.get::<Name<'_>>(b"Subtype").as_deref() != Some(b"Image")
                        || dict.contains_key(b"Mask")
                        || dict.contains_key(b"SMask")
                        || dict.contains_key(b"ImageMask")
                        || dict.contains_key(b"IM")
                        || stream.filters().contains(&Filter::JpxDecode)
                    {
                        return None;
                    }
                    found = true;
                }
                _ => return None,
            }
        }
        found.then(Self::default)
    }

    pub(super) fn draw(
        &mut self,
        page: &Page<'_>,
        ctx: &mut RenderContext,
        transform: Affine,
    ) -> bool {
        let target = Rect::new(0., 0., ctx.width().into(), ctx.height().into());
        let mut state = Context::new(
            transform,
            target,
            &InterpreterCache::new(),
            page.xref(),
            InterpreterSettings::default(),
        );
        let mut device = ImageDevice {
            scan: self,
            target,
            placement: None,
        };
        interpret_page(page, &mut state, &mut device);
        let Some((placement, image)) = device.placement else {
            return false;
        };

        // Mirror render_into's crop tolerance and draw_pdf_image's sampler.
        let crop = page.intersected_crop_box().to_kurbo();
        let clip = !transform
            .transform_rect_bbox(crop)
            .inflate(1. / 256., 1. / 256.)
            .contains_rect(target);
        if clip {
            ctx.set_transform(transform);
            ctx.push_clip_rect(&crop);
        }
        ctx.push_layer(None, Some(Default::default()), Some(1.), None, None);
        ctx.set_aliasing_threshold(Some(1));
        ctx.set_transform(placement);
        let bounds = Rect::new(0., 0., image.width().into(), image.height().into());
        ctx.set_paint(hayro::vello_cpu::Image {
            image: ImageSource::Pixmap(image),
            sampler: ImageSampler {
                x_extend: Extend::Pad,
                y_extend: Extend::Pad,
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
        ctx.pop_layer();
        if clip {
            ctx.pop_clip();
        }
        true
    }

    fn prepare(
        &mut self,
        image: Image<'_, '_>,
        transform: Affine,
    ) -> Option<(Affine, Arc<Pixmap>)> {
        let Image::Raster(raster) = image else {
            return None;
        };
        let (w, h) = (raster.width(), raster.height());
        if u64::from(w) * u64::from(h) > (MAX_BYTES / 4) as u64
            || w > u16::MAX.into()
            || h > u16::MAX.into()
        {
            return None;
        }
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
        if width as usize * height as usize > MAX_BYTES / 4 {
            self.samples = None;
            return None;
        }
        if self.samples.is_none() {
            raster.with_rgba(
                |data, alpha| {
                    if alpha.is_none()
                        && (data.width(), data.height()) == (w, h)
                        && data.scale_factors() == (1., 1.)
                    {
                        self.interpolate = data.interpolate();
                        self.samples = Some(data);
                    }
                },
                None,
            );
        }
        let dest = ImageSize::new(width.into(), height.into());
        let pixels = self.pixels(dest)?;
        let pixmap = Arc::new(Pixmap::from_parts(
            pixels,
            width,
            height,
            PixelMetadata {
                may_have_transparency: false,
                ..Default::default()
            },
        ));
        self.image = Some(pixmap.clone());
        Some((placement, pixmap))
    }

    fn pixels(&mut self, dest: ImageSize) -> Option<Vec<u8>> {
        let samples = self.samples.take()?;
        let source = ImageSize::new(samples.width() as usize, samples.height() as usize);
        if source == dest {
            return Some(match samples {
                ImageData::Rgb(rgb) => expand_in_place::<3>(rgb.data),
                ImageData::Luma(gray) => expand_in_place::<1>(gray.data),
            });
        }
        let scaler = Scaler::new(ResamplingFunction::Hermite);
        let (pixels, capacity) = match &samples {
            ImageData::Rgb(rgb) => {
                let plan = scaler.plan_rgb_resampling(source, dest).ok()?;
                (
                    resize(&rgb.data, source, dest, plan.as_ref())?,
                    rgb.data.capacity(),
                )
            }
            ImageData::Luma(gray) => {
                let plan = scaler.plan_planar_resampling(source, dest).ok()?;
                (
                    resize(&gray.data, source, dest, plan.as_ref())?,
                    gray.data.capacity(),
                )
            }
        };
        if pixels.capacity() + capacity <= MAX_BYTES {
            self.samples = Some(samples);
        }
        Some(pixels)
    }
}

fn rgba<const N: usize>(samples: &[u8; N]) -> [u8; 4] {
    match samples.as_slice() {
        [r, g, b] => [*r, *g, *b, 255],
        [gray] => [*gray, *gray, *gray, 255],
        _ => unreachable!(),
    }
}

// Grow backwards so the full decoded scan and its RGBA copy need not coexist.
// Batching lets the compiler vectorize the conversion despite overlapping buffers.
fn expand_in_place<const N: usize>(mut data: Vec<u8>) -> Vec<u8> {
    let count = data.len() / N;
    data.reserve_exact(count * 4 - data.len());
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
    data.into_boxed_slice().into_vec()
}

fn resize<const N: usize>(
    data: &[u8],
    source: ImageSize,
    dest: ImageSize,
    plan: &Resampling<u8, N>,
) -> Option<Vec<u8>> {
    let mut scaled = vec![0; dest.width * dest.height * N];
    let src = ImageStore::from_slice(data, source.width, source.height).ok()?;
    let mut dst = ImageStoreMut::from_slice(&mut scaled, dest.width, dest.height).ok()?;
    plan.resample(&src, &mut dst).ok()?;
    Some(scaled.as_chunks::<N>().0.iter().flat_map(rgba).collect())
}

struct ImageDevice<'a> {
    scan: &'a mut Scan,
    target: Rect,
    placement: Option<(Affine, Arc<Pixmap>)>,
}

impl<'a> Device<'a> for ImageDevice<'_> {
    fn draw_image(&mut self, image: Image<'a, '_>, props: ImageDrawProps<'a>) {
        let bounds = Rect::new(0., 0., image.width().into(), image.height().into());
        if props
            .transform
            .transform_rect_bbox(bounds)
            .overlaps(self.target)
        {
            self.placement = self.scan.prepare(image, props.transform);
        }
    }

    fn draw_path(&mut self, _: &BezPath, _: DrawProps<'a>, _: &DrawMode) {}
    fn push_clip_path(&mut self, _: &ClipPath) {}
    fn push_transparency_group(
        &mut self,
        _: f32,
        _: Option<SoftMask<'a>>,
        _: BlendMode,
        _: bool,
        _: bool,
    ) {
    }
    fn draw_glyph_run(&mut self, _: &GlyphRun<'_, 'a>, _: DrawProps<'a>, _: &DrawMode) {}
    fn pop_clip(&mut self) {}
    fn pop_transparency_group(&mut self) {}
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::render::{Local, Tile};
    use hayro::hayro_syntax::Pdf;

    fn pdf(extra: &str, color: &str) -> Pdf {
        let content = format!("q 32 0 0 24 0 0 cm /I Do Q {extra}");
        let data = "abcd1234".repeat(if color == "RGB" { 288 } else { 96 });
        let bytes = format!(
            "%PDF-1.7
1 0 obj << /Type /Catalog /Pages 2 0 R >> endobj
2 0 obj << /Type /Pages /Kids [3 0 R] /Count 1 >> endobj
3 0 obj << /Type /Page /Parent 2 0 R /MediaBox [0 0 32 24] /Contents 4 0 R
/Resources << /XObject << /I 5 0 R >> >> >> endobj
4 0 obj << /Length {} >> stream
{content}
endstream
endobj
5 0 obj << /Type /XObject /Subtype /Image /Width 32 /Height 24 /ColorSpace /Device{color}
/BitsPerComponent 8 /Interpolate true /Length {} >> stream
{data}
endstream
endobj
trailer << /Root 1 0 R /Size 6 >>
%%EOF",
            content.len(),
            data.len()
        );
        Pdf::new(bytes.into_bytes()).unwrap()
    }

    #[test]
    fn scan_reuses_samples_and_scaled_image_across_tiles() {
        for color in ["RGB", "Gray"] {
            let scan = pdf("", color);
            let reference = pdf("0 0 m n", color);
            let mut cached = Local::default();
            let mut normal = Local::default();
            for (scale, x) in [
                (0.5, 0),
                (0.75, 0),
                (0.75, 7),
                (2.5, 1),
                (2.5, 14),
                (0.5, -1),
            ] {
                let tile = || Tile {
                    index: 0,
                    scale,
                    x,
                    y: 2,
                    width: 18,
                    height: 19,
                };
                let previous = cached.scan.as_ref().and_then(|s| s.image.clone());
                let actual = cached.draw(&scan, tile()).unwrap();
                let expected = normal.draw(&reference, tile()).unwrap();
                assert!(normal.scan.is_none());
                assert_eq!(actual.data_as_u8_slice(), expected.data_as_u8_slice());
                let cache = cached.scan.as_ref().unwrap();
                assert_eq!(cache.samples.is_some(), scale < 1.);
                if x == 7 || x == 14 {
                    assert!(Arc::ptr_eq(
                        &previous.unwrap(),
                        cache.image.as_ref().unwrap()
                    ));
                }
            }
        }
    }

    #[test]
    fn additional_paint_or_clip_disables_scan_reuse() {
        for extra in ["/I Do", "0 0 10 10 re f", "0 0 10 10 re W n"] {
            let doc = pdf(extra, "RGB");
            assert!(Scan::new(&doc.pages()[0]).is_none());
        }
    }

    #[test]
    fn in_place_conversion_handles_partial_blocks() {
        let data: Vec<_> = (0..800).map(|i| i as u8).collect();
        for n in [1, 255, 256, 257] {
            let rgb = expand_in_place::<3>(data[..3 * n].to_vec());
            let gray = expand_in_place::<1>(data[..n].to_vec());
            for i in 0..n {
                assert_eq!(
                    rgb[i * 4..][..4],
                    [data[3 * i], data[3 * i + 1], data[3 * i + 2], 255]
                );
                assert_eq!(gray[i * 4..][..4], [data[i], data[i], data[i], 255]);
            }
        }
    }
}
