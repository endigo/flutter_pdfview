//! A bounded display list for pages made of solid fills and undashed strokes.
//! Keep the original points. Flattening curves or widening strokes at the first
//! scale would change the antialiasing when zooming.
use super::*;
use hayro::hayro_interpret::{BlendMode, DrawMode, DrawProps, FillRule, Paint, RectExt};
use hayro::kurbo::{BezPath, Cap, Join, PathEl, Point, Rect, Stroke, Vec2};
use hayro::vello_cpu::{
    color::{AlphaColor, Srgb},
    peniko::Fill,
};

const MAX_BYTES: usize = 1 << 20;

#[derive(Default)]
pub(super) struct Paths {
    commands: Vec<Command>,
    verbs: Vec<Verb>,
    points: Vec<[i16; 2]>,
    decimals: Vec<[i32; 2]>,
    precise: Vec<Point>,
}

struct Command {
    end: u32,
    color: [u8; 4],
    mode: Mode,
}

enum Mode {
    Fill(Fill),
    Stroke(f32),
}

enum Verb {
    Move,
    Line,
    Cubic,
    Close,
}

fn room<T>(items: &mut Vec<T>, extra: usize) -> Option<()> {
    if items.len() + extra > items.capacity() {
        items.try_reserve_exact(extra.max(1024)).ok()?;
    }
    Some(())
}

// PDF coordinates are decimal fractions. Use the compact form only when
// reconstructing the number by division gives exactly Hayro's original f64.
const UNITS: f64 = 1_000_000.;

fn decimal([x, y]: [i32; 2]) -> Point {
    Point::new(f64::from(x) / UNITS, f64::from(y) / UNITS)
}

impl Paths {
    // Most coordinates on technical drawings fit exactly in two shorts.
    // Escape other coordinates, including Hayro’s tiny offsets on zero-length lines.
    fn point(&mut self, p: Point) -> Option<()> {
        let (x, y) = (p.x as i16, p.y as i16);
        if x != i16::MIN && f64::from(x) == p.x && f64::from(y) == p.y {
            self.points.push([x, y]);
        } else {
            let pair = [(p.x * UNITS).round() as i32, (p.y * UNITS).round() as i32];
            if decimal(pair) == p {
                room(&mut self.decimals, 1)?;
                self.decimals.push(pair);
                self.points.push([i16::MIN, 1]);
            } else {
                room(&mut self.precise, 1)?;
                self.precise.push(p);
                self.points.push([i16::MIN, 0]);
            }
        }
        Some(())
    }

    pub(super) fn record(
        &mut self,
        path: &BezPath,
        props: DrawProps<'_>,
        mode: &DrawMode,
    ) -> Option<()> {
        let Paint::Color(color) = props.paint else {
            return None;
        };
        if props.soft_mask.is_some()
            || props.blend_mode != BlendMode::Normal
            || props.transform != Affine::IDENTITY
            || path.elements().len() > 1024
        {
            return None;
        }
        let mode = match mode {
            DrawMode::Fill(rule) => {
                let bounds = path.control_box();
                // Hayro treats near-zero fills as hairlines at small scales.
                if bounds.width().min(bounds.height()) < 0.01 {
                    return None;
                }
                Mode::Fill(match rule {
                    FillRule::NonZero => Fill::NonZero,
                    FillRule::EvenOdd => Fill::EvenOdd,
                })
            }
            DrawMode::Stroke(stroke)
                if stroke.dash_array.is_empty()
                    && stroke.line_cap == Cap::Butt
                    && stroke.line_join == Join::Miter
                    && stroke.miter_limit == 10.
                    && stroke.line_width.is_finite() =>
            {
                Mode::Stroke(stroke.line_width)
            }
            _ => return None,
        };
        room(&mut self.commands, 1)?;
        room(&mut self.verbs, path.elements().len())?;
        room(&mut self.points, path.elements().len() * 3)?;
        for el in path.elements() {
            let verb = match *el {
                PathEl::MoveTo(p) => {
                    self.point(p)?;
                    Verb::Move
                }
                PathEl::LineTo(p) => {
                    self.point(p)?;
                    Verb::Line
                }
                PathEl::CurveTo(a, b, c) => {
                    self.point(a)?;
                    self.point(b)?;
                    self.point(c)?;
                    Verb::Cubic
                }
                PathEl::ClosePath => Verb::Close,
                PathEl::QuadTo(..) => return None,
            };
            self.verbs.push(verb);
        }
        if self.commands.capacity() * size_of::<Command>()
            + self.verbs.capacity()
            + self.points.capacity() * size_of::<[i16; 2]>()
            + self.decimals.capacity() * size_of::<[i32; 2]>()
            + self.precise.capacity() * size_of::<Point>()
            > MAX_BYTES
        {
            return None;
        }
        self.commands.push(Command {
            end: self.verbs.len() as u32,
            color: color.to_rgba().to_rgba8(),
            mode,
        });
        Some(())
    }

    pub(super) fn draw(&self, page: &Page<'_>, tile: &Tile, out: &mut [u8]) {
        let mut ctx = RenderContext::new(tile.width, tile.height);
        let transform = tile.transform(page);
        let target = Rect::new(0., 0., tile.width.into(), tile.height.into());
        let crop = page.intersected_crop_box().to_kurbo();
        let clip = !transform
            .transform_rect_bbox(crop)
            .inflate(1. / 256., 1. / 256.)
            .contains_rect(target);
        ctx.set_transform(transform);
        if clip {
            ctx.push_clip_rect(&crop);
        }
        let mut path = BezPath::new();
        let mut at = 0;
        let mut decimals = self.decimals.iter().copied();
        let mut precise = self.precise.iter().copied();
        let mut points = self.points.iter().map(|&[x, y]| match [x, y] {
            [i16::MIN, 0] => precise.next().unwrap(),
            [i16::MIN, _] => decimal(decimals.next().unwrap()),
            _ => Point::new(f64::from(x), f64::from(y)),
        });
        let [a, b, c, d, _, _] = transform.as_coeffs();
        let factor = Vec2::new(a, b).length().max(Vec2::new(c, d).length()) as f32;
        let mut last_color = None;
        for cmd in &self.commands {
            path.truncate(0);
            for verb in &self.verbs[at..cmd.end as usize] {
                let mut next = || points.next().unwrap();
                match verb {
                    Verb::Move => path.move_to(next()),
                    Verb::Line => path.line_to(next()),
                    Verb::Cubic => path.curve_to(next(), next(), next()),
                    Verb::Close => path.close_path(),
                }
            }
            at = cmd.end as usize;
            if last_color != Some(cmd.color) {
                let [r, g, b, a] = cmd.color;
                ctx.set_paint(AlphaColor::<Srgb>::from_rgba8(r, g, b, a));
                last_color = Some(cmd.color);
            }
            match cmd.mode {
                Mode::Fill(rule) => {
                    ctx.set_fill_rule(rule);
                    ctx.fill_path(&path);
                }
                Mode::Stroke(width) => {
                    let mut width = width.max(0.01 / factor);
                    if width * factor < 1. {
                        width /= width * factor;
                    }
                    let width = f64::from(width);
                    let bbox = path.control_box().inflate(5. * width, 5. * width);
                    if !transform.transform_rect_bbox(bbox).overlaps(target) {
                        continue;
                    }
                    // Hayro outlines a single butt-capped line directly.
                    if let [PathEl::MoveTo(p), PathEl::LineTo(q)] = *path.elements() {
                        let delta = q - p;
                        let len = delta.hypot();
                        if len > 0. && len.is_finite() {
                            let dir = delta / len;
                            let n = Vec2::new(-dir.y, dir.x) * (width * 0.5);
                            path.truncate(0);
                            path.move_to(p + n);
                            path.line_to(q + n);
                            path.line_to(q - n);
                            path.line_to(p - n);
                            path.close_path();
                            ctx.set_fill_rule(Fill::NonZero);
                            ctx.fill_path(&path);
                            continue;
                        }
                    }
                    ctx.set_stroke(Stroke {
                        width,
                        start_cap: Cap::Butt,
                        end_cap: Cap::Butt,
                        join: Join::Miter,
                        miter_limit: 10.,
                        ..Default::default()
                    });
                    ctx.stroke_path(&path);
                }
            }
        }
        if clip {
            ctx.pop_clip();
        }
        rasterize_into(ctx, 0, out);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn drawing(content: &str) -> Pdf {
        let bytes = format!(
            "%PDF-1.7\n1 0 obj<</Type/Catalog/Pages 2 0 R>>endobj\n\
             2 0 obj<</Type/Pages/Kids[3 0 R]/Count 1>>endobj\n\
             3 0 obj<</Type/Page/Parent 2 0 R/MediaBox[0 0 400 400]/Contents 4 0 R>>endobj\n\
             4 0 obj<</Length {}>>stream\n{content}\nendstream endobj\n\
             trailer<</Root 1 0 R>>\n%%EOF",
            content.len()
        );
        Pdf::new(bytes.into_bytes()).unwrap()
    }

    #[test]
    fn decimal_coordinates_fit_without_rounding_the_exceptions() {
        let commands = "1.5678 2.9374 m 3.051 2.4483 l 3.784 6.2416 l 2.1272 5.4309 l h f*\n";
        let pdf = drawing(&(commands.repeat(12_000) + "0.12345678 1 m 32768 2 l S"));
        let list = scan::record_paths(&pdf.pages()[0]).unwrap();
        assert_eq!(list.decimals.len(), 48_000);
        assert_eq!(list.precise.len(), 2);
    }

    #[test]
    fn repeated_crops_match_hayro_at_each_scale() {
        let content: String = (0..950).map(|i| {
            let (x, y) = (i % 42 * 9, i / 42 * 15);
            format!("0.4 w {x} {y}.125 m {x} {y} l S 0.8 0.4 0 rg {x} {y} m {} {} l {} {} {} {} {} {} c f*\n",
                x+7,y+2,x+8,y+11,x+3,y+1,x+1,y+6)
        }).collect();
        let pdf = drawing(&content);
        let page = &pdf.pages()[0];
        let list = scan::record_paths(page).unwrap();
        for (scale, x, y) in [(0.5, 0, 0), (1., 32, 30), (3.125, 200, 233)] {
            let tile = Tile {
                index: 0,
                scale,
                x,
                y,
                width: 257,
                height: 176,
            };
            let mut expected = vec![0; 257 * 176 * 4];
            let mut actual = expected.clone();
            draw_whole(page, &RenderCache::new(), &tile, &mut expected, None);
            list.draw(page, &tile, &mut actual);
            assert!(actual == expected);
        }
        let clipped = drawing(&format!("0 0 300 300 re W n {content}"));
        assert!(scan::record_paths(&clipped.pages()[0]).is_none());
        let dashed = drawing(&format!("[1 2] 0 d {content}"));
        assert!(scan::record_paths(&dashed.pages()[0]).is_none());
        let large = drawing(&"1 2 m 3 4 l S\n".repeat(60_000));
        assert!(scan::record_paths(&large.pages()[0]).is_none());
    }
}
