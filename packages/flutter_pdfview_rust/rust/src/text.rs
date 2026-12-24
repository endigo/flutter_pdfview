//! Preserve content-stream order, including RTL runs. A visually ordered
//! source stays visual: geometry alone cannot reconstruct mixed bidi text.

use hayro::hayro_interpret::{
    BlendMode, ClipPath, Context, Device, DrawMode, DrawProps, Image, ImageDrawProps,
    InterpreterCache, InterpreterSettings, SoftMask, TransformExt,
    font::{Glyph, GlyphRun},
    hayro_cmap::{BfString, WritingMode},
    interpret_page,
};
use hayro::hayro_syntax::page::Page;
use hayro::kurbo::{Affine, BezPath, Point, Rect, Vec2};
use serde::Serialize;

use crate::ERR_INTERNAL;

/// Text past this many UTF-16 units on one page is left out.
const MAX_UNITS: usize = 2_000_000;

/// Decodes UTF-16BE and UTF-8 with a byte order mark, otherwise PDFDocEncoding.
pub(super) fn decode_string(bytes: &[u8]) -> String {
    if let Some(bytes) = bytes.strip_prefix(&[0xfe, 0xff]) {
        let units = bytes.as_chunks::<2>().0.iter();
        return char::decode_utf16(units.map(|b| u16::from_be_bytes(*b)))
            .map(|c| c.unwrap_or(char::REPLACEMENT_CHARACTER))
            .collect();
    }
    if let Some(bytes) = bytes.strip_prefix(&[0xef, 0xbb, 0xbf]) {
        return String::from_utf8_lossy(bytes).into_owned();
    }
    // Where PDFDocEncoding differs from Latin-1.
    const ACCENTS: [char; 8] = ['˘', 'ˇ', 'ˆ', '˙', '˝', '˛', '˚', '˜'];
    const SPECIAL: [char; 33] = [
        '•', '†', '‡', '…', '—', '–', 'ƒ', '⁄', '‹', '›', '−', '‰', '„', '“', '”', '‘', '’', '‚',
        '™', 'ﬁ', 'ﬂ', 'Ł', 'Œ', 'Š', 'Ÿ', 'Ž', 'ı', 'ł', 'œ', 'š', 'ž', '\u{fffd}', '€',
    ];
    bytes
        .iter()
        .map(|&b| match b {
            0x18..=0x1f => ACCENTS[b as usize - 0x18],
            0x80..=0xa0 => SPECIAL[b as usize - 0x80],
            _ => char::from(b),
        })
        .collect()
}

#[derive(Default, Serialize)]
struct PageText {
    text: String,
    boxes: Vec<f32>,
}

#[derive(Default)]
struct Collector {
    output: PageText,
    previous: Option<Position>,
    last_fill: Option<(Affine, usize, u32)>,
    overflow: bool,
}

struct Position {
    start: Point,
    advance: Vec2,
    height: f64,
}

impl Position {
    fn separator(&self, next: &Self) -> Option<char> {
        let axis = self.advance.normalize();
        let delta = next.start - self.start;
        let height = self.height.max(next.height);
        if axis.cross(delta).abs() > height * 0.55 || axis.dot(next.advance.normalize()).abs() < 0.7
        {
            return Some('\n');
        }
        // Measure the open interval in either direction for logical RTL runs.
        let start = axis.dot(delta);
        let end = start + axis.dot(next.advance);
        let gap = (start.min(end) - self.advance.length()).max(-start.max(end));
        (gap > height * 0.16).then_some(' ')
    }
}

impl Collector {
    fn glyph(&mut self, matrix: Affine, width: f64, text: &str) {
        if text.is_empty() || self.overflow {
            return;
        }
        let start = matrix * Point::ORIGIN;
        let pos = Position {
            start,
            advance: matrix * Point::new(width, 0.) - start,
            height: (matrix * Point::new(0., 1000.) - start).length(),
        };
        // Hayro normalizes font metrics to 1000 units/em. Use an em box
        // around the baseline so spaces and descenders remain selectable.
        let bounds = matrix.transform_rect_bbox(Rect::new(0., -200., width, 800.));
        if !bounds.is_finite()
            || [bounds.x0, bounds.y0, bounds.x1, bounds.y1]
                .iter()
                .any(|c| c.abs() > 1e8)
            || !(0.0001..=1e7).contains(&pos.height)
            || !(0.0..=1e7).contains(&pos.advance.length())
        {
            return;
        }
        let output = &mut self.output;
        if output.boxes.len() / 4 + text.encode_utf16().count() + 1 > MAX_UNITS {
            self.overflow = true;
            return;
        }
        // Combining marks may have Unicode but no advance. Preserve their
        // code units without changing the baseline used for gap detection.
        if pos.advance.length() < 0.0001 {
            output.text.push_str(text);
            output
                .boxes
                .extend(text.encode_utf16().flat_map(|_| [0.; 4]));
            return;
        }
        if let Some(separator) = self.previous.as_ref().and_then(|p| p.separator(&pos))
            && !output.text.ends_with('\n')
            && !text.starts_with('\n')
            && (separator == '\n'
                || (!output.text.ends_with(char::is_whitespace)
                    && !text.starts_with(char::is_whitespace)))
        {
            output.text.push(separator);
            output.boxes.extend([0.; 4]);
        }
        self.previous = Some(pos);
        let step = width / text.chars().count() as f64;
        for (i, c) in text.chars().enumerate() {
            let x = i as f64 * step;
            let r = matrix.transform_rect_bbox(Rect::new(x, -200., x + step, 800.));
            output.text.push(c);
            for _ in 0..c.len_utf16() {
                output
                    .boxes
                    .extend([r.x0 as f32, r.y0 as f32, r.x1 as f32, r.y1 as f32]);
            }
        }
    }
}

impl<'a> Device<'a> for Collector {
    fn draw_glyph_run(&mut self, run: &GlyphRun<'_, 'a>, props: DrawProps<'a>, mode: &DrawMode) {
        let Some(first) = run.glyphs().first() else {
            return;
        };
        // A fill-and-stroke run is delivered twice by the interpreter.
        let key = (
            props.transform * first.transform(),
            run.glyphs().len(),
            first.char_code(),
        );
        if self.last_fill.take() == Some(key) && matches!(mode, DrawMode::Stroke(_)) {
            return;
        }
        if matches!(mode, DrawMode::Fill(_)) {
            self.last_fill = Some(key);
        }
        for glyph in run.glyphs() {
            let Some(mapping) = glyph.as_unicode() else {
                continue;
            };
            let mut buf = [0; 4];
            let text = match &mapping {
                BfString::String(s) => s.as_str(),
                BfString::Char(c) => match c {
                    'ﬀ' => "ff",
                    'ﬁ' => "fi",
                    'ﬂ' => "fl",
                    'ﬃ' => "ffi",
                    'ﬄ' => "ffl",
                    'ﬅ' | 'ﬆ' => "st",
                    _ => c.encode_utf8(&mut buf),
                },
            };
            let matrix = props.transform * glyph.transform();
            if run.writing_mode() == WritingMode::Vertical {
                self.glyph(
                    matrix * Affine::new([0., -1., 1., 0., 200., 800.]),
                    1000.,
                    text,
                );
            } else {
                let width = match &**glyph {
                    Glyph::Outline(g) => g.advance_width(),
                    Glyph::Type3(g) => g.advance_width(),
                }
                .unwrap_or(500.);
                self.glyph(matrix, f64::from(width), text);
            }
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
    fn draw_image(&mut self, _: Image<'a, '_>, _: ImageDrawProps<'a>) {}
    fn pop_clip(&mut self) {}
    fn pop_transparency_group(&mut self) {}
}

pub(super) fn extract(page: &Page<'_>) -> Result<Vec<u8>, i32> {
    let (w, h) = page.render_dimensions();
    let mut context = Context::new(
        page.initial_transform(true).to_kurbo(),
        Rect::new(0., 0., w as f64, h as f64),
        &InterpreterCache::new(),
        page.xref(),
        InterpreterSettings::default(),
    );
    let mut device = Collector::default();
    interpret_page(page, &mut context, &mut device);
    serde_json::to_vec(&device.output).map_err(|_| ERR_INTERNAL)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn rtl_and_nonfinite() {
        let mut c = Collector::default();
        for (x, s) in [(10., "א"), (5., "ב"), (f64::NAN, "?"), (-5., "ג")] {
            c.glyph(Affine::translate((x, 10.)) * Affine::scale(0.01), 500., s);
        }
        assert_eq!(c.output.text, "אב ג");
        assert_eq!(c.output.boxes.len(), 16);
    }
}
