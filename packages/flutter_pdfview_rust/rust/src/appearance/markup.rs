//! Appearances of markup annotations (PDF 1.7 §12.5.6). Where the specification leaves
//! the drawing open, it follows what Acrobat, PDFium and PDFKit have in common.

use hayro::hayro_syntax::object::{self, Array, Dict, Name, Object};
use hayro::kurbo::{Point, Vec2};

use super::content::{BLACK, Color, Content};
use super::fields::{AcroForm, BorderStyle, border_style};
use super::text::decode_text;
use super::typeset::{self, Typesetter};
use super::{Appearance, AppearanceStream, GraphicsState, Normal};

const MAX_POINTS: usize = 100_000;
const MAX_COORDINATE: f64 = 1e6;
const MAX_LINES: usize = 500;
const YELLOW: Color = Color::Rgb([1., 1., 0.]);
const FREE_TEXT_SIZE: f32 = 12.;

pub(super) fn appearance(
    subtype: &[u8],
    annot: &Dict<'_>,
    form: &AcroForm<'_>,
) -> Option<Appearance> {
    let rect = rect(annot)?;
    let mut stream = AppearanceStream::new(rect);
    let opacity = annot
        .get::<f32>(b"CA")
        .filter(|o| o.is_finite())
        .map_or(1., |o| o.clamp(0., 1.));
    stream.set_graphics_state(GraphicsState {
        opacity,
        multiply: subtype == b"Highlight",
    });
    let drawn = match subtype {
        b"Highlight" | b"Underline" | b"StrikeOut" | b"Squiggly" => {
            text_markup(&mut stream.content, subtype, annot, rect)
        }
        b"Square" | b"Circle" => shape(&mut stream.content, subtype == b"Circle", annot, rect),
        b"Ink" => ink(&mut stream.content, annot),
        b"Line" => line(&mut stream.content, annot),
        b"Polygon" | b"PolyLine" => poly(&mut stream.content, subtype == b"Polygon", annot),
        b"FreeText" => free_text(&mut stream, annot, rect, form),
        b"Text" => note(&mut stream, annot),
        _ => None,
    };
    drawn?;
    Some(Appearance {
        normal: Normal::Single(stream),
        state: None,
    })
}

fn rect(annot: &Dict<'_>) -> Option<[f64; 4]> {
    let [x0, y0, x1, y1] = super::coordinates(annot, b"Rect")?;
    let rect = [x0.min(x1), y0.min(y1), x0.max(x1), y0.max(y1)];
    (rect.iter().all(|v| v.is_finite()) && rect[2] > rect[0] && rect[3] > rect[1]).then_some(rect)
}

/// A colour entry: absent gives `default`, an empty array means no colour.
fn color_or(annot: &Dict<'_>, key: &[u8], default: Option<Color>) -> Option<Color> {
    match annot.get::<Array<'_>>(key) {
        Some(array) => Color::from_components(&array.iter::<f32>().take(5).collect::<Vec<_>>()),
        None => default,
    }
}

fn numbers(array: &Array<'_>) -> Vec<f64> {
    array
        .iter::<f64>()
        .take(MAX_POINTS * 2)
        .filter(|v| v.is_finite())
        .collect()
}

fn points(values: &[f64]) -> Vec<Point> {
    values
        .as_chunks::<2>()
        .0
        .iter()
        .filter(|[x, y]| x.abs() <= MAX_COORDINATE && y.abs() <= MAX_COORDINATE)
        .map(|&[x, y]| Point::new(x, y))
        .collect()
}

struct Stroke {
    width: f64,
    dash: Vec<f32>,
}

fn stroke(annot: &Dict<'_>) -> Stroke {
    let (width, style, dash) = border_style(annot);
    Stroke {
        width,
        dash: if style == BorderStyle::Dashed {
            dash
        } else {
            Vec::new()
        },
    }
}

impl Stroke {
    fn apply(&self, content: &mut Content, color: &Color) {
        content.stroke_color(color).line_width(self.width);
        if !self.dash.is_empty() {
            content.dash(&self.dash);
        }
    }
}

/// Paints the current path with an optional fill and an optional stroke.
fn paint(content: &mut Content, fill: bool, stroke: bool) {
    content.op(match (fill, stroke) {
        (true, true) => "B",
        (true, false) => "f",
        (false, true) => "S",
        (false, false) => "n",
    });
}

/// A quadrilateral of text, as its bottom edge and the height above it.
struct Quad {
    origin: Point,
    along: Vec2,
    up: Vec2,
    corners: [Point; 4],
}

fn quads(annot: &Dict<'_>, rect: [f64; 4]) -> Vec<Quad> {
    let quad_points = annot.get::<Array<'_>>(b"QuadPoints");
    let values = quad_points.as_ref().map(numbers).unwrap_or_default();
    let mut corners: Vec<[Point; 4]> = points(&values).as_chunks::<4>().0.to_vec();
    if quad_points.is_none() {
        let [x0, y0, x1, y1] = rect;
        corners.push([
            Point::new(x0, y1),
            Point::new(x1, y1),
            Point::new(x0, y0),
            Point::new(x1, y0),
        ]);
    }
    corners
        .into_iter()
        .filter_map(|[top_left, top_right, bottom_left, bottom_right]| {
            let along = bottom_right - bottom_left;
            let length = along.hypot();
            if length < 1e-6 {
                return None;
            }
            let normal = Vec2::new(-along.y, along.x) / length;
            let height = (top_left - bottom_left).dot(normal);
            Some(Quad {
                origin: bottom_left,
                along,
                up: normal * height,
                corners: [top_left, top_right, bottom_right, bottom_left],
            })
        })
        .collect()
}

fn text_markup(
    content: &mut Content,
    subtype: &[u8],
    annot: &Dict<'_>,
    rect: [f64; 4],
) -> Option<()> {
    let highlight = subtype == b"Highlight";
    let color = color_or(annot, b"C", Some(if highlight { YELLOW } else { BLACK }))?;
    let quads = quads(annot, rect);
    if highlight {
        content.fill_color(&color);
        for quad in &quads {
            content.polygon(&quad.corners);
        }
        content.op("f");
        return Some(());
    }
    content.stroke_color(&color);
    let mut remaining = MAX_POINTS;
    for quad in &quads {
        let height = quad.up.hypot();
        let thickness = (height / 16.).max(0.5);
        let at = |t: f64, lift: f64| quad.origin + quad.along * t + quad.up * lift;
        content.line_width(thickness);
        match subtype {
            b"Underline" => {
                let lift = thickness / 2. / height.max(1e-6);
                content.move_to(at(0., lift)).line_to(at(1., lift));
            }
            b"StrikeOut" => {
                content.move_to(at(0., 0.5)).line_to(at(1., 0.5));
            }
            _ => {
                let wave = (height / 6.).max(1.);
                let steps = (quad.along.hypot() / wave).ceil().min(MAX_POINTS as f64) as usize;
                remaining = remaining.checked_sub(steps.max(1))?;
                let amplitude = wave / 2. / height.max(1e-6);
                content.move_to(at(0., thickness / height.max(1e-6)));
                for step in 1..=steps.max(1) {
                    let lift = if step % 2 == 1 { amplitude * 2. } else { 0. };
                    let t = step as f64 / steps.max(1) as f64;
                    content.line_to(at(t, lift + thickness / height.max(1e-6)));
                }
            }
        }
        content.op("S");
    }
    Some(())
}

/// The rectangle inside the rectangle differences, if any (PDF 1.7 §12.5.6.8).
fn inner_rect(annot: &Dict<'_>, rect: [f64; 4]) -> [f64; 4] {
    let [x0, y0, x1, y1] = rect;
    let differences = annot
        .get::<[f64; 4]>(b"RD")
        .filter(|d| d.iter().all(|v| v.is_finite() && *v >= 0.))
        .filter(|[l, t, r, b]| l + r < x1 - x0 && t + b < y1 - y0)
        .unwrap_or([0.; 4]);
    let [left, top, right, bottom] = differences;
    [x0 + left, y0 + bottom, x1 - right, y1 - top]
}

fn shape(content: &mut Content, ellipse: bool, annot: &Dict<'_>, rect: [f64; 4]) -> Option<()> {
    let stroke_color = color_or(annot, b"C", Some(BLACK));
    let fill = color_or(annot, b"IC", None);
    let stroke = stroke(annot);
    let has_stroke = stroke_color.is_some() && stroke.width > 0.;
    let [x0, y0, x1, y1] = inner_rect(annot, rect);
    let half = if has_stroke { stroke.width / 2. } else { 0. };
    let (x0, y0, x1, y1) = (x0 + half, y0 + half, x1 - half, y1 - half);
    if x1 <= x0 || y1 <= y0 || (fill.is_none() && !has_stroke) {
        return None;
    }
    if let Some(fill) = &fill {
        content.fill_color(fill);
    }
    if let Some(color) = stroke_color.as_ref().filter(|_| has_stroke) {
        stroke.apply(content, color);
    }
    if ellipse {
        content.ellipse(x0, y0, x1, y1);
    } else {
        content.rect(x0, y0, x1 - x0, y1 - y0);
    }
    paint(content, fill.is_some(), has_stroke);
    Some(())
}

fn ink(content: &mut Content, annot: &Dict<'_>) -> Option<()> {
    let color = color_or(annot, b"C", Some(BLACK))?;
    let stroke = stroke(annot);
    if stroke.width <= 0. {
        return None;
    }
    stroke.apply(content, &color);
    content.op("1 J 1 j");
    let mut budget = MAX_POINTS;
    for path in annot
        .get::<Array<'_>>(b"InkList")?
        .filter_iter::<Array<'_>>()
        .take(MAX_POINTS)
    {
        let coords: Vec<_> = path.iter::<f64>().take(budget * 2).collect();
        budget -= coords.len().div_ceil(2);
        let path = points(&coords);
        let Some((&first, rest)) = path.split_first() else {
            if budget == 0 {
                break;
            }
            continue;
        };
        content.move_to(first);
        if rest.is_empty() {
            content.line_to(first);
        }
        for &p in rest {
            content.line_to(p);
        }
        if budget == 0 {
            break;
        }
    }
    content.op("S");
    Some(())
}

#[derive(Clone, Copy, PartialEq)]
enum Ending {
    None,
    Square,
    Circle,
    Diamond,
    OpenArrow,
    ClosedArrow,
    Butt,
    ReversedOpenArrow,
    ReversedClosedArrow,
    Slash,
}

fn endings(annot: &Dict<'_>) -> [Ending; 2] {
    let ending = |name: Option<Name<'_>>| match name.as_deref() {
        Some(b"Square") => Ending::Square,
        Some(b"Circle") => Ending::Circle,
        Some(b"Diamond") => Ending::Diamond,
        Some(b"OpenArrow") => Ending::OpenArrow,
        Some(b"ClosedArrow") => Ending::ClosedArrow,
        Some(b"Butt") => Ending::Butt,
        Some(b"ROpenArrow") => Ending::ReversedOpenArrow,
        Some(b"RClosedArrow") => Ending::ReversedClosedArrow,
        Some(b"Slash") => Ending::Slash,
        _ => Ending::None,
    };
    if let Some(name) = annot.get::<Name<'_>>(b"LE") {
        return [ending(Some(name)), Ending::None];
    }
    let names = annot.get::<Array<'_>>(b"LE");
    let mut iter = names.iter().flat_map(|a| a.iter::<Name<'_>>());
    [ending(iter.next()), ending(iter.next())]
}

/// Draws a line ending at `tip`, where `outward` points away from the line.
fn draw_ending(
    content: &mut Content,
    ending: Ending,
    tip: Point,
    outward: Vec2,
    width: f64,
    fill: Option<&Color>,
) {
    let size = (width * 6.).max(4.);
    let dir = outward.normalize();
    let normal = Vec2::new(-dir.y, dir.x);
    let filled = fill.is_some();
    let arrow = |content: &mut Content, tip: Point, dir: Vec2, closed: bool| {
        let back = tip - dir * size;
        let wing = normal * size * 0.5;
        content
            .move_to(back + wing)
            .line_to(tip)
            .line_to(back - wing);
        if closed {
            content.op("h");
            paint(content, filled, true);
        } else {
            content.op("S");
        }
    };
    match ending {
        Ending::None => {}
        Ending::Square => {
            let h = size / 2.;
            content.polygon(&[
                tip + (dir + normal) * h,
                tip + (normal - dir) * h,
                tip - (dir + normal) * h,
                tip + (dir - normal) * h,
            ]);
            paint(content, filled, true);
        }
        Ending::Circle => {
            let r = size / 2.;
            content.ellipse(tip.x - r, tip.y - r, tip.x + r, tip.y + r);
            paint(content, filled, true);
        }
        Ending::Diamond => {
            let h = size / 2.;
            content.polygon(&[
                tip + dir * h,
                tip + normal * h,
                tip - dir * h,
                tip - normal * h,
            ]);
            paint(content, filled, true);
        }
        Ending::OpenArrow => arrow(content, tip, dir, false),
        Ending::ClosedArrow => arrow(content, tip, dir, true),
        Ending::ReversedOpenArrow => arrow(content, tip - dir * size, -dir, false),
        Ending::ReversedClosedArrow => arrow(content, tip - dir * size, -dir, true),
        Ending::Butt => {
            let h = normal * size / 2.;
            content.move_to(tip + h).line_to(tip - h).op("S");
        }
        Ending::Slash => {
            let slant = (normal * 0.866 + dir * 0.5) * size / 2.;
            content.move_to(tip + slant).line_to(tip - slant).op("S");
        }
    }
}

fn line(content: &mut Content, annot: &Dict<'_>) -> Option<()> {
    let color = color_or(annot, b"C", Some(BLACK))?;
    let stroke = stroke(annot);
    let [x1, y1, x2, y2] = super::coordinates(annot, b"L")?;
    let (start, end) = (Point::new(x1, y1), Point::new(x2, y2));
    let along = end - start;
    if !along.is_finite() || along.hypot() < 1e-6 || stroke.width <= 0. {
        return None;
    }
    let normal = Vec2::new(-along.y, along.x).normalize();
    let finite = |v: Option<f64>| v.filter(|v| v.abs() <= MAX_COORDINATE).unwrap_or(0.);
    let leader = finite(annot.get::<f64>(b"LL"));
    let extension = finite(annot.get::<f64>(b"LLE")).abs();
    let offset = finite(annot.get::<f64>(b"LLO")).abs();
    let sign = if leader < 0. { -1. } else { 1. };
    let shift = normal * (leader + sign * offset);
    let (a, b) = (start + shift, end + shift);
    stroke.apply(content, &color);
    let fill = color_or(annot, b"IC", None);
    if let Some(fill) = &fill {
        content.fill_color(fill);
    }
    if leader != 0. {
        let from = normal * sign * offset;
        let to = normal * (leader + sign * (offset + extension));
        content.move_to(start + from).line_to(start + to);
        content.move_to(end + from).line_to(end + to);
    }
    content.move_to(a).line_to(b).op("S");
    content.dash(&[]);
    let [first, last] = endings(annot);
    draw_ending(content, first, a, a - b, stroke.width, fill.as_ref());
    draw_ending(content, last, b, b - a, stroke.width, fill.as_ref());
    Some(())
}

fn poly(content: &mut Content, closed: bool, annot: &Dict<'_>) -> Option<()> {
    let vertices = points(&numbers(&annot.get::<Array<'_>>(b"Vertices")?));
    if vertices.len() < 2 {
        return None;
    }
    let color = color_or(annot, b"C", Some(BLACK));
    let fill = if closed {
        color_or(annot, b"IC", None)
    } else {
        None
    };
    let stroke = stroke(annot);
    let has_stroke = color.is_some() && stroke.width > 0.;
    if !has_stroke && fill.is_none() {
        return None;
    }
    if let Some(fill) = &fill {
        content.fill_color(fill);
    }
    if let Some(color) = color.as_ref().filter(|_| has_stroke) {
        stroke.apply(content, color);
    }
    if closed {
        content.polygon(&vertices);
        paint(content, fill.is_some(), has_stroke);
        return Some(());
    }
    content.move_to(vertices[0]);
    for &p in &vertices[1..] {
        content.line_to(p);
    }
    content.op("S").dash(&[]);
    let ending_fill = color_or(annot, b"IC", None);
    if let Some(fill) = &ending_fill {
        content.fill_color(fill);
    }
    let [first, last] = endings(annot);
    let n = vertices.len();
    draw_ending(
        content,
        first,
        vertices[0],
        vertices[0] - vertices[1],
        stroke.width,
        ending_fill.as_ref(),
    );
    draw_ending(
        content,
        last,
        vertices[n - 1],
        vertices[n - 1] - vertices[n - 2],
        stroke.width,
        ending_fill.as_ref(),
    );
    Some(())
}

fn free_text(
    stream: &mut AppearanceStream,
    annot: &Dict<'_>,
    rect: [f64; 4],
    form: &AcroForm<'_>,
) -> Option<()> {
    let da = form.default_appearance(
        annot
            .get::<object::String<'_>>(b"DA")
            .as_ref()
            .map(|s| s.as_bytes()),
    );
    let border_color = default_stroke_color(annot).unwrap_or_else(|| da.color.clone());
    let stroke = stroke(annot);
    let [x0, y0, x1, y1] = inner_rect(annot, rect);
    let content = &mut stream.content;
    if let Some(background) = color_or(annot, b"C", None) {
        content
            .fill_color(&background)
            .rect(x0, y0, x1 - x0, y1 - y0)
            .op("f");
    }
    if stroke.width > 0. {
        let half = stroke.width / 2.;
        stroke.apply(content, &border_color);
        content.rect(
            x0 + half,
            y0 + half,
            x1 - x0 - stroke.width,
            y1 - y0 - stroke.width,
        );
        content.op("S").dash(&[]);
    }
    if let Some(callout) = annot.get::<Array<'_>>(b"CL") {
        let callout = points(&numbers(&callout));
        if callout.len() >= 2 {
            content
                .stroke_color(&border_color)
                .line_width(stroke.width.max(0.5));
            content.move_to(callout[0]);
            for &p in &callout[1..] {
                content.line_to(p);
            }
            content.op("S");
            let [first, _] = endings(annot);
            draw_ending(
                content,
                first,
                callout[0],
                callout[0] - callout[1],
                stroke.width.max(0.5),
                None,
            );
        }
    }
    let text = annot
        .get::<object::String<'_>>(b"Contents")
        .map(|s| decode_text(s.as_bytes()))
        .unwrap_or_default();
    let font = da.font.as_deref().unwrap_or(b"Helv");
    let mut typesetter = Typesetter::new(&form.library, form.fonts.as_ref(), font);
    let clusters = typesetter.shape(&text, true)?;
    if clusters.is_empty() {
        return Some(());
    }
    let size = if da.size > 0. {
        da.size
    } else {
        FREE_TEXT_SIZE
    };
    let padding = stroke.width + 2.;
    let width = (x1 - x0 - 2. * padding).max(1.);
    let lines = typeset::wrap(&clusters, width as f32 * 1000. / size, MAX_LINES);
    let quadding = annot.get::<i64>(b"Q").unwrap_or(0);
    stream
        .content
        .op("q")
        .rect(x0, y0, x1 - x0, y1 - y0)
        .op("W")
        .op("n");
    let leading = f64::from(size * 1.15);
    let first = y1 - padding - f64::from(typesetter.ascent * size / 1000.);
    for (i, line) in lines.into_iter().enumerate() {
        let y = first - i as f64 * leading;
        if y < y0 - leading {
            break;
        }
        let line = &clusters[line];
        let advance = f64::from(typeset::width(line) * size / 1000.);
        let x = match quadding {
            1 => (x0 + x1 - advance) / 2.,
            2 => x1 - padding - advance,
            _ => x0 + padding,
        };
        typesetter.draw_line(stream, line, x, y, size, &da.color);
    }
    stream.content.op("Q");
    Some(())
}

/// A stroke colour that the default appearance string sets, for the border.
fn default_stroke_color(annot: &Dict<'_>) -> Option<Color> {
    let da = annot.get::<object::String<'_>>(b"DA")?;
    let mut ops = hayro::hayro_syntax::content::UntypedIter::new(
        da.as_bytes().get(..65536).unwrap_or(da.as_bytes()),
    );
    let mut color = None;
    while let Some(op) = ops.next() {
        if matches!(&**op.operator, b"G" | b"RG" | b"K") {
            let values: Vec<f32> = op
                .operands()
                .filter_map(|o| match o {
                    Object::Number(n) => Some(n.as_f32()),
                    _ => None,
                })
                .collect();
            color = Color::from_components(&values).or(color);
        }
    }
    color
}

/// Draws the icon of a text annotation (PDF 1.7 §12.5.6.4) on a 20 by 20 grid.
fn note(stream: &mut AppearanceStream, annot: &Dict<'_>) -> Option<()> {
    let fill = color_or(annot, b"C", Some(YELLOW)).unwrap_or(YELLOW);
    stream.bbox = [0., 0., 20., 20.];
    let content = &mut stream.content;
    let p = Point::new;
    content.fill_color(&fill).stroke_color(&Color::Gray(0.25));
    content.line_width(0.8).op("1 j");
    match annot.get::<Name<'_>>(b"Name").as_deref() {
        Some(b"Comment") => {
            content
                .move_to(p(2., 18.))
                .line_to(p(18., 18.))
                .line_to(p(18., 6.));
            content
                .line_to(p(9., 6.))
                .line_to(p(4., 2.))
                .line_to(p(5., 6.));
            content.line_to(p(2., 6.)).op("h").op("B");
            text_lines(content, &[15., 12., 9.], 4.5, 15.5);
        }
        Some(b"Help") => {
            content.ellipse(1.5, 1.5, 18.5, 18.5).op("B");
            content.line_width(2.).op("1 J");
            content
                .move_to(p(7., 13.))
                .curve_to(p(7., 17.), p(13., 17.), p(13., 13.));
            content
                .curve_to(p(13., 10.), p(10., 11.), p(10., 8.))
                .op("S");
            content.ellipse(9., 4., 11., 6.).op("f");
        }
        Some(b"Insert") => {
            content
                .polygon(&[p(10., 18.), p(18.5, 2.), p(1.5, 2.)])
                .op("B");
        }
        Some(b"Key") => {
            content.ellipse(2., 9., 10., 17.).op("B");
            content.polygon(&[
                p(9., 11.),
                p(18., 2.),
                p(18., 5.),
                p(16., 5.),
                p(16., 7.),
                p(14., 7.),
                p(11., 13.5),
            ]);
            content.op("B");
        }
        Some(b"Paragraph" | b"NewParagraph") => {
            content
                .move_to(p(10., 18.))
                .line_to(p(17., 18.))
                .line_to(p(17., 2.));
            content
                .line_to(p(14., 2.))
                .line_to(p(14., 16.))
                .line_to(p(12., 16.));
            content
                .line_to(p(12., 2.))
                .line_to(p(9., 2.))
                .line_to(p(9., 10.));
            content
                .curve_to(p(4., 10.), p(4., 18.), p(10., 18.))
                .op("h")
                .op("B");
        }
        _ => {
            content.polygon(&[
                p(3., 1.5),
                p(3., 18.5),
                p(17., 18.5),
                p(17., 6.),
                p(12.5, 1.5),
            ]);
            content.op("B");
            content
                .move_to(p(12.5, 1.5))
                .line_to(p(12.5, 6.))
                .line_to(p(17., 6.))
                .op("S");
            text_lines(content, &[15., 12., 9.], 6., 14.);
        }
    }
    Some(())
}

fn text_lines(content: &mut Content, heights: &[f64], from: f64, to: f64) {
    for &y in heights {
        content
            .move_to(Point::new(from, y))
            .line_to(Point::new(to, y));
    }
    content.op("S");
}
