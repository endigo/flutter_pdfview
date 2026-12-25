//! Writes content streams for appearances.

use std::io::Write;

use hayro::kurbo::Point;

/// A colour as PDF arrays and operators give it: gray, RGB or CMYK.
#[derive(Clone, Debug, PartialEq)]
pub(super) enum Color {
    Gray(f32),
    Rgb([f32; 3]),
    Cmyk([f32; 4]),
}

impl Color {
    /// Reads a colour array. An empty or malformed array means no colour.
    pub(super) fn from_components(components: &[f32]) -> Option<Self> {
        let clamp = |c: f32| if c.is_finite() { c.clamp(0., 1.) } else { 0. };
        match *components {
            [g] => Some(Self::Gray(clamp(g))),
            [r, g, b] => Some(Self::Rgb([r, g, b].map(clamp))),
            [c, m, y, k] => Some(Self::Cmyk([c, m, y, k].map(clamp))),
            _ => None,
        }
    }

    pub(super) fn scaled(&self, factor: f32) -> Self {
        match self {
            Self::Gray(g) => Self::Gray(g * factor),
            Self::Rgb(rgb) => Self::Rgb(rgb.map(|c| c * factor)),
            Self::Cmyk([c, m, y, k]) => Self::Cmyk([*c, *m, *y, 1. - (1. - k) * factor]),
        }
    }
}

pub(super) const BLACK: Color = Color::Gray(0.);
pub(super) const WHITE: Color = Color::Gray(1.);

/// Kappa for approximating a quarter circle with one cubic Bézier.
const KAPPA: f64 = 0.552_284_75;

#[derive(Default)]
pub(super) struct Content(pub(super) Vec<u8>);

impl Content {
    // Keep one copy of the formatter across all drawing operators.
    #[inline(never)]
    pub(super) fn number(&mut self, value: f64) -> &mut Self {
        let value = if value.is_finite() { value } else { 0. };
        let rounded = (value * 1000.).round() / 1000.;
        let _ = write!(self.0, "{} ", if rounded == 0. { 0. } else { rounded });
        self
    }

    #[inline(never)]
    pub(super) fn op(&mut self, operator: &str) -> &mut Self {
        self.0.extend_from_slice(operator.as_bytes());
        self.0.push(b'\n');
        self
    }

    pub(super) fn raw(&mut self, bytes: &[u8]) -> &mut Self {
        self.0.extend_from_slice(bytes);
        self.0.push(b' ');
        self
    }

    pub(super) fn name(&mut self, name: &[u8]) -> &mut Self {
        self.0.push(b'/');
        for &byte in name {
            if byte.is_ascii_graphic() && !b"()<>[]{}/%#".contains(&byte) {
                self.0.push(byte);
            } else {
                let _ = write!(self.0, "#{byte:02X}");
            }
        }
        self.0.push(b' ');
        self
    }

    pub(super) fn string(&mut self, bytes: &[u8]) -> &mut Self {
        self.0.push(b'<');
        for byte in bytes {
            let _ = write!(self.0, "{byte:02X}");
        }
        self.0.extend_from_slice(b"> ");
        self
    }

    fn color(&mut self, color: &Color, stroke: bool) -> &mut Self {
        let (values, operator): (&[f32], _) = match color {
            Color::Gray(g) => (std::slice::from_ref(g), if stroke { "G" } else { "g" }),
            Color::Rgb(rgb) => (rgb, if stroke { "RG" } else { "rg" }),
            Color::Cmyk(cmyk) => (cmyk, if stroke { "K" } else { "k" }),
        };
        for &value in values {
            self.number(f64::from(value));
        }
        self.op(operator)
    }

    pub(super) fn fill_color(&mut self, color: &Color) -> &mut Self {
        self.color(color, false)
    }

    pub(super) fn stroke_color(&mut self, color: &Color) -> &mut Self {
        self.color(color, true)
    }

    pub(super) fn line_width(&mut self, width: f64) -> &mut Self {
        self.number(width).op("w")
    }

    pub(super) fn dash(&mut self, pattern: &[f32]) -> &mut Self {
        self.0.push(b'[');
        for &length in pattern {
            self.number(f64::from(length));
        }
        self.0.extend_from_slice(b"] ");
        self.number(0.).op("d")
    }

    pub(super) fn rect(&mut self, x: f64, y: f64, width: f64, height: f64) -> &mut Self {
        self.number(x)
            .number(y)
            .number(width)
            .number(height)
            .op("re")
    }

    pub(super) fn move_to(&mut self, p: Point) -> &mut Self {
        self.number(p.x).number(p.y).op("m")
    }

    pub(super) fn line_to(&mut self, p: Point) -> &mut Self {
        self.number(p.x).number(p.y).op("l")
    }

    pub(super) fn curve_to(&mut self, a: Point, b: Point, c: Point) -> &mut Self {
        self.number(a.x).number(a.y).number(b.x).number(b.y);
        self.number(c.x).number(c.y).op("c")
    }

    pub(super) fn polygon(&mut self, points: &[Point]) -> &mut Self {
        for (i, &p) in points.iter().enumerate() {
            if i == 0 {
                self.move_to(p);
            } else {
                self.line_to(p);
            }
        }
        self.op("h")
    }

    pub(super) fn ellipse(&mut self, x0: f64, y0: f64, x1: f64, y1: f64) -> &mut Self {
        let (cx, cy) = ((x0 + x1) / 2., (y0 + y1) / 2.);
        let (rx, ry) = ((x1 - x0) / 2., (y1 - y0) / 2.);
        let (kx, ky) = (rx * KAPPA, ry * KAPPA);
        self.move_to(Point::new(cx + rx, cy));
        self.curve_to(
            Point::new(cx + rx, cy + ky),
            Point::new(cx + kx, cy + ry),
            Point::new(cx, cy + ry),
        );
        self.curve_to(
            Point::new(cx - kx, cy + ry),
            Point::new(cx - rx, cy + ky),
            Point::new(cx - rx, cy),
        );
        self.curve_to(
            Point::new(cx - rx, cy - ky),
            Point::new(cx - kx, cy - ry),
            Point::new(cx, cy - ry),
        );
        self.curve_to(
            Point::new(cx + kx, cy - ry),
            Point::new(cx + rx, cy - ky),
            Point::new(cx + rx, cy),
        );
        self.op("h")
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn writes_compact_numbers_and_escaped_names() {
        let mut content = Content::default();
        content
            .number(1.0)
            .number(-0.0001)
            .number(2.5)
            .number(f64::NAN);
        content.name(b"A B#").string(b"(x)");
        assert_eq!(content.0, b"1 0 2.5 0 /A#20B#23 <287829> ");
    }

    #[test]
    fn reads_colour_arrays() {
        assert_eq!(Color::from_components(&[]), None);
        assert_eq!(Color::from_components(&[2.]), Some(Color::Gray(1.)));
        assert_eq!(
            Color::from_components(&[0., 0.5, 1.]),
            Some(Color::Rgb([0., 0.5, 1.]))
        );
        assert_eq!(Color::from_components(&[0., 0.]), None);
        assert_eq!(
            Color::from_components(&[-1., 0.5, f32::NAN, 2.]),
            Some(Color::Cmyk([0., 0.5, 0., 1.]))
        );
    }
}
