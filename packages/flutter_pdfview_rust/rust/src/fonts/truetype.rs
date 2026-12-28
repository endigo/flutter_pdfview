//! Writes a minimal TrueType font: outlines, advances and a character map.

#[derive(Clone, Copy)]
pub(super) struct Point {
    pub(super) x: f64,
    pub(super) y: f64,
}

struct Node {
    at: Point,
    on_curve: bool,
}

#[derive(Default)]
pub(super) struct Outline {
    contours: Vec<Vec<Node>>,
}

impl Outline {
    pub(super) fn move_to(&mut self, at: Point) {
        self.contours.push(vec![Node { at, on_curve: true }]);
    }

    pub(super) fn line_to(&mut self, at: Point) {
        self.add(at, true);
    }

    pub(super) fn curve_to(&mut self, control: Point, at: Point) {
        self.add(control, false);
        self.add(at, true);
    }

    /// Adds a cubic curve as the quadratic ones that TrueType has.
    pub(super) fn cubic_to(&mut self, a: Point, b: Point, end: Point) {
        let Some(start) = self
            .contours
            .last()
            .and_then(|nodes| Some(nodes.last()?.at))
        else {
            return;
        };
        let bend = |s: f64, a: f64, b: f64, e: f64| e - 3. * b + 3. * a - s;
        let bend = bend(start.x, a.x, b.x, end.x).hypot(bend(start.y, a.y, b.y, end.y));
        let error_of_one = bend * 3f64.sqrt() / 36.;
        let count = (error_of_one / MAX_CURVE_ERROR).cbrt().ceil().clamp(1., 8.);
        let place = |s: f64, a: f64, b: f64, e: f64, t: f64| {
            let u = 1. - t;
            u * u * u * s + 3. * u * u * t * a + 3. * u * t * t * b + t * t * t * e
        };
        let slope = |s: f64, a: f64, b: f64, e: f64, t: f64| {
            let u = 1. - t;
            3. * (u * u * (a - s) + 2. * u * t * (b - a) + t * t * (e - b))
        };
        let control = |s: f64, a: f64, b: f64, e: f64, from: f64, to: f64| {
            let ends = place(s, a, b, e, from) + place(s, a, b, e, to);
            let slopes = slope(s, a, b, e, from) - slope(s, a, b, e, to);
            ends / 2. + slopes * (to - from) / 4.
        };
        for i in 0..count as usize {
            let (from, to) = (i as f64 / count, (i + 1) as f64 / count);
            self.curve_to(
                Point {
                    x: control(start.x, a.x, b.x, end.x, from, to),
                    y: control(start.y, a.y, b.y, end.y, from, to),
                },
                Point {
                    x: place(start.x, a.x, b.x, end.x, to),
                    y: place(start.y, a.y, b.y, end.y, to),
                },
            );
        }
    }

    fn add(&mut self, at: Point, on_curve: bool) {
        if let Some(contour) = self.contours.last_mut() {
            contour.push(Node { at, on_curve });
        }
    }

    /// The contours with rounded coordinates, without the points that TrueType implies:
    /// the closing one, and those halfway between two control points.
    fn compact(&self) -> Vec<Vec<([i16; 2], bool)>> {
        let mut contours = Vec::with_capacity(self.contours.len());
        for contour in &self.contours {
            let mut nodes = &contour[..];
            if let [first, .., last] = nodes
                && last.on_curve
                && round(first.at) == round(last.at)
            {
                nodes = &nodes[..nodes.len() - 1];
            }
            let count = nodes.len();
            let implied = |i: usize| {
                let (before, after) = (&nodes[(i + count - 1) % count], &nodes[(i + 1) % count]);
                let halfway = |a: f64, b: f64, at: f64| ((a + b) / 2. - at).abs() < 0.25;
                nodes[i].on_curve
                    && !before.on_curve
                    && !after.on_curve
                    && halfway(before.at.x, after.at.x, nodes[i].at.x)
                    && halfway(before.at.y, after.at.y, nodes[i].at.y)
            };
            let points: Vec<_> = (0..count)
                .filter(|&i| i == 0 || !implied(i))
                .map(|i| (round(nodes[i].at), nodes[i].on_curve))
                .collect();
            if points.len() > 1 {
                contours.push(points);
            }
        }
        contours
    }
}

fn round(point: Point) -> [i16; 2] {
    [point.x.round() as i16, point.y.round() as i16]
}

pub(super) struct Glyph {
    pub(super) c: u16,
    pub(super) advance: u16,
    pub(super) outline: Outline,
}

#[derive(Default)]
struct Table(Vec<u8>);

impl Table {
    fn u16s(&mut self, values: &[u16]) -> &mut Self {
        for value in values {
            self.0.extend_from_slice(&value.to_be_bytes());
        }
        self
    }

    fn i16s(&mut self, values: &[i16]) -> &mut Self {
        for value in values {
            self.0.extend_from_slice(&value.to_be_bytes());
        }
        self
    }

    fn u32s(&mut self, values: &[u32]) -> &mut Self {
        for value in values {
            self.0.extend_from_slice(&value.to_be_bytes());
        }
        self
    }
}

/// In units of the font, of which an em has a thousand or more.
const MAX_CURVE_ERROR: f64 = 0.5;

const ON_CURVE: u8 = 1;
const SHORT: [u8; 2] = [2, 4];
/// A short coordinate is positive, or a long one is left out as it does not change.
const SAME_OR_POSITIVE: [u8; 2] = [16, 32];

fn bounds(contours: &[Vec<([i16; 2], bool)>]) -> [i16; 4] {
    let points = || contours.iter().flatten().map(|(at, _)| at);
    let least = |axis: usize| points().map(|at| at[axis]).min().unwrap_or(0);
    let most = |axis: usize| points().map(|at| at[axis]).max().unwrap_or(0);
    [least(0), least(1), most(0), most(1)]
}

/// Appends a glyph to the `glyf` table and returns its bounds. An empty one takes no space.
fn write_glyph(table: &mut Table, outline: &Outline) -> Option<[i16; 4]> {
    let contours = outline.compact();
    let bounds = bounds(&contours);
    if contours.is_empty() {
        return Some(bounds);
    }
    table
        .i16s(&[i16::try_from(contours.len()).ok()?])
        .i16s(&bounds);
    let mut points = 0;
    for contour in &contours {
        points += contour.len();
        table.u16s(&[u16::try_from(points - 1).ok()?]);
    }
    let no_instructions = 0;
    table.u16s(&[no_instructions]);
    let mut coordinates = [Vec::new(), Vec::new()];
    let mut previous = [0; 2];
    for &(at, on_curve) in contours.iter().flatten() {
        let mut flag = if on_curve { ON_CURVE } else { 0 };
        for axis in 0..2 {
            let delta = at[axis] - previous[axis];
            match u8::try_from(delta.unsigned_abs()) {
                Ok(0) => flag |= SAME_OR_POSITIVE[axis],
                Ok(short) => {
                    flag |= SHORT[axis];
                    if delta > 0 {
                        flag |= SAME_OR_POSITIVE[axis];
                    }
                    coordinates[axis].push(short);
                }
                Err(_) => coordinates[axis].extend_from_slice(&delta.to_be_bytes()),
            }
        }
        table.0.push(flag);
        previous = at;
    }
    table.0.extend(coordinates.concat());
    table.0.resize(table.0.len().next_multiple_of(4), 0);
    Some(bounds)
}

/// A font of `glyphs`, which are in the order of their characters.
pub(super) fn font(
    glyphs: &[Glyph],
    units_per_em: u16,
    ascent: i16,
    descent: i16,
) -> Option<Vec<u8>> {
    let count = u16::try_from(glyphs.len() + 1).ok()?;
    let (mut glyf, mut loca, mut hmtx) = (Table::default(), Table::default(), Table::default());
    let mut font_bounds = [i16::MAX, i16::MAX, i16::MIN, i16::MIN];
    hmtx.u16s(&[units_per_em, 0]);
    loca.u32s(&[0, 0]);
    for glyph in glyphs {
        let [left, bottom, right, top] = write_glyph(&mut glyf, &glyph.outline)?;
        font_bounds = [
            font_bounds[0].min(left),
            font_bounds[1].min(bottom),
            font_bounds[2].max(right),
            font_bounds[3].max(top),
        ];
        hmtx.u16s(&[glyph.advance]).i16s(&[left]);
        loca.u32s(&[u32::try_from(glyf.0.len()).ok()?]);
    }

    let mut groups: Vec<[u32; 3]> = Vec::new();
    for (c, id) in glyphs.iter().map(|glyph| u32::from(glyph.c)).zip(1u32..) {
        match groups.last_mut() {
            Some([_, last, _]) if *last + 1 == c => *last = c,
            _ => groups.push([c, c, id]),
        }
    }
    let mut cmap = Table::default();
    let (windows, full_unicode, segmented) = (3, 10, 12);
    cmap.u16s(&[0, 1, windows, full_unicode]).u32s(&[12]);
    let length = 16 + 12 * groups.len() as u32;
    cmap.u16s(&[segmented, 0])
        .u32s(&[length, 0, groups.len() as u32]);
    for group in &groups {
        cmap.u32s(group);
    }

    let (version, magic, long_offsets) = (0x1_0000, 0x5F0F_3CF5, 1);
    let mut head = Table::default();
    head.u32s(&[version, version, 0, magic])
        .u16s(&[0, units_per_em])
        .u32s(&[0; 4])
        .i16s(&font_bounds)
        .u16s(&[0, 8, 2, long_offsets, 0]);
    let mut hhea = Table::default();
    let widest = glyphs.iter().map(|glyph| glyph.advance).max()?;
    hhea.u32s(&[version])
        .i16s(&[ascent, descent, 0])
        .u16s(&[widest, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, count]);
    let mut maxp = Table::default();
    maxp.u32s(&[version])
        .u16s(&[count, u16::MAX, u16::MAX, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0]);

    Some(assemble(&[
        (b"cmap", cmap),
        (b"glyf", glyf),
        (b"head", head),
        (b"hhea", hhea),
        (b"hmtx", hmtx),
        (b"loca", loca),
        (b"maxp", maxp),
    ]))
}

/// Joins tables, which are in the order of their tags. Checksums stay zero: no reader of
/// ours checks them.
fn assemble(tables: &[(&[u8; 4], Table)]) -> Vec<u8> {
    let count = tables.len() as u16;
    let power = count.ilog2() as u16;
    let range = 16 << power;
    let mut file = Table::default();
    file.u32s(&[0x1_0000])
        .u16s(&[count, range, power, count * 16 - range]);
    let mut offset = 12 + 16 * tables.len();
    for (tag, table) in tables {
        file.0.extend_from_slice(*tag);
        file.u32s(&[0, offset as u32, table.0.len() as u32]);
        offset += table.0.len().next_multiple_of(4);
    }
    for (_, table) in tables {
        file.0.extend_from_slice(&table.0);
        file.0.resize(file.0.len().next_multiple_of(4), 0);
    }
    file.0
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn quadratic_curves_follow_a_cubic_one() {
        let radius = 400.;
        let handle = radius * 0.552_284_75;
        let mut outline = Outline::default();
        let point = |x, y| Point { x, y };
        outline.move_to(point(radius, 0.));
        outline.cubic_to(
            point(radius, handle),
            point(handle, radius),
            point(0., radius),
        );
        let nodes = &outline.contours[0];
        assert!(nodes.len() > 3);
        for quad in nodes.windows(3).step_by(2) {
            let [a, control, b] = [&quad[0], &quad[1], &quad[2]].map(|node| node.at);
            let middle = |a: f64, c: f64, b: f64| (a + 2. * c + b) / 4.;
            let distance = middle(a.x, control.x, b.x).hypot(middle(a.y, control.y, b.y));
            assert!((distance - radius).abs() < 1., "{distance}");
        }
    }
}
