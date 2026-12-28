use crate::Renderer;
use ab_glyph_rasterizer::{Rasterizer, point};
use kurbo::{Affine, BezPath, PathEl, Point, Rect, Shape, Vec2};
use rustc_hash::FxHashMap;
use std::sync::Arc;
use vello_cpu::color::palette::css::BLACK;
use vello_cpu::color::{AlphaColor, Srgb};
use vello_cpu::peniko::{self, ImageAlphaType, ImageQuality, ImageSampler};
use vello_cpu::{Image, ImageSource, PixelMetadata, Pixmap, Tint, TintMode};

const SUBPIXEL_STEPS: f64 = 4.0;

impl Renderer<'_> {
    pub(crate) fn fill_cached_glyph(
        &mut self,
        glyph: u128,
        hinted: bool,
        outline: &BezPath,
        transform: Affine,
        color: AlphaColor<Srgb>,
    ) -> bool {
        let [a, b, c, d, e, f] = transform.as_coeffs();
        let steps = (e * SUBPIXEL_STEPS).round() as i64;
        let x = steps.div_euclid(SUBPIXEL_STEPS as i64) as i32;
        let subpixel = steps.rem_euclid(SUBPIXEL_STEPS as i64) as u8;
        let y = f.round() as i32;
        let key = GlyphKey {
            glyph,
            hinted,
            linear: [a.to_bits(), b.to_bits(), c.to_bits(), d.to_bits()],
            subpixel,
        };

        let offset = f64::from(subpixel) / SUBPIXEL_STEPS;
        let transform = Affine::new([a, b, c, d, offset, 0.0]);
        let mut cache = self.global.glyph_cache.borrow_mut();
        let origin = Vec2::new(f64::from(x), f64::from(y));
        let cached = cache.entry(key).or_insert_with(|| {
            if !self.target().contains(origin.to_point()) {
                // A large glyph can fall back to an unsnapped path. Allow for rounding.
                let bbox = transform
                    .transform_rect_bbox(outline.control_box())
                    .inflate(1.0, 1.0);
                if bbox.is_finite() {
                    return Some(CachedGlyph { bbox, pixmap: None });
                }
            }
            Some(CachedGlyph {
                bbox: Rect::ZERO,
                pixmap: None,
            })
        });
        let Some(glyph) = cached else {
            return true;
        };
        if glyph.bbox != Rect::ZERO && self.misses_target(glyph.bbox + origin) {
            return true;
        }
        let pixmap = if let Some(pixmap) = &glyph.pixmap {
            pixmap
        } else {
            let path = transform * outline;
            let bbox = path.bounding_box();
            if bbox.width() > MAX_CACHED_SIZE || bbox.height() > MAX_CACHED_SIZE {
                cache.remove(&key);
                return false;
            }
            if !bbox.is_finite() || bbox.is_zero_area() {
                *cached = None;
                return true;
            }
            glyph.bbox = bbox.expand();
            if self.misses_target(glyph.bbox + origin) {
                return true;
            }
            glyph.pixmap.insert(Arc::new(rasterize(&path, glyph.bbox)))
        };
        let bbox = glyph.bbox;
        self.ctx
            .set_transform(Affine::translate(bbox.origin().to_vec2() + origin));
        self.ctx.set_paint_transform(Affine::IDENTITY);
        self.ctx.set_paint(Image {
            image: ImageSource::Pixmap(pixmap.clone()),
            sampler: ImageSampler {
                x_extend: peniko::Extend::Pad,
                y_extend: peniko::Extend::Pad,
                quality: ImageQuality::Low,
                alpha: 1.0,
            },
        });
        let tint = color != BLACK;
        if tint {
            self.ctx.set_tint(Some(Tint {
                color,
                mode: TintMode::AlphaMask,
            }));
        }
        self.ctx.fill_rect(&bbox.size().to_rect());
        if tint {
            self.ctx.set_tint(None);
        }

        true
    }
}

pub(crate) type GlyphCache = FxHashMap<GlyphKey, Option<CachedGlyph>>;

#[derive(Clone, Copy, PartialEq, Eq, Hash)]
pub(crate) struct GlyphKey {
    glyph: u128,
    hinted: bool,
    linear: [u64; 4],
    subpixel: u8,
}

pub(crate) struct CachedGlyph {
    bbox: Rect,
    pixmap: Option<Arc<Pixmap>>,
}

const MAX_CACHED_SIZE: f64 = 128.0;

fn rasterize(path: &BezPath, bbox: Rect) -> Pixmap {
    let width = bbox.width() as u16;
    let height = bbox.height() as u16;
    let mut rasterizer = Rasterizer::new(usize::from(width), usize::from(height));
    let to_point = |p: Point| point((p.x - bbox.x0) as f32, (p.y - bbox.y0) as f32);
    let mut start = Point::ZERO;
    let mut last = Point::ZERO;

    for el in path.elements() {
        match *el {
            PathEl::MoveTo(p) => {
                if last != start {
                    rasterizer.draw_line(to_point(last), to_point(start));
                }
                start = p;
                last = p;
            }
            PathEl::LineTo(p) => {
                rasterizer.draw_line(to_point(last), to_point(p));
                last = p;
            }
            PathEl::QuadTo(p1, p2) => {
                rasterizer.draw_quad(to_point(last), to_point(p1), to_point(p2));
                last = p2;
            }
            PathEl::CurveTo(p1, p2, p3) => {
                rasterizer.draw_cubic(to_point(last), to_point(p1), to_point(p2), to_point(p3));
                last = p3;
            }
            PathEl::ClosePath => {
                if last != start {
                    rasterizer.draw_line(to_point(last), to_point(start));
                }
                last = start;
            }
        }
    }

    if last != start {
        rasterizer.draw_line(to_point(last), to_point(start));
    }

    // TODO: Store a single coverage channel once vello supports one-channel images.
    let mut data = vec![0; usize::from(width) * usize::from(height) * 4];
    rasterizer.for_each_pixel(|idx, coverage| {
        data[idx * 4 + 3] = (coverage.min(1.0) * 255.0).round() as u8;
    });

    Pixmap::from_parts(
        data,
        width,
        height,
        PixelMetadata {
            may_have_transparency: true,
            alpha_type: ImageAlphaType::AlphaPremultiplied,
        },
    )
}
