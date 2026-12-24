//! Reads the text of a page: gathers its glyphs here, and builds words, lines and the
//! order of reading in [`layout`].

mod layout;
mod letters;

use hayro::hayro_interpret::{
    BlendMode, ClipPath, Context, Device, DrawMode, DrawProps, Image, ImageDrawProps,
    InterpreterCache, InterpreterSettings, SoftMask, TransformExt,
    font::{Glyph, GlyphRun},
    hayro_cmap::{BfString, WritingMode},
    interpret_page,
};
use hayro::hayro_syntax::object::{Dict, String as PdfString};
use hayro::hayro_syntax::page::Page;
use hayro::kurbo::{Affine, BezPath, Rect};

use self::layout::{Glyphs, Replacement};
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

struct Collector {
    glyphs: Glyphs,
    /// What is left of the page after each open clip.
    clips: Vec<Rect>,
    marked: usize,
    /// The outermost open `ActualText`, and how many sequences were open around it.
    replacement: Option<(usize, Replacement)>,
    replaced_bytes: usize,
}

impl Collector {
    fn new(page: Rect) -> Self {
        Self {
            glyphs: Glyphs::default(),
            clips: vec![page],
            marked: 0,
            replacement: None,
            replaced_bytes: 0,
        }
    }

    fn clip(&self) -> Rect {
        self.clips.last().copied().unwrap_or(Rect::ZERO)
    }
}

impl<'a> Device<'a> for Collector {
    fn draw_glyph_run(&mut self, run: &GlyphRun<'_, 'a>, props: DrawProps<'a>, mode: &DrawMode) {
        let clip = self.clip();
        let invisible = matches!(mode, DrawMode::Invisible);
        for glyph in run.glyphs() {
            let mut buf = [0; 4];
            let mapping = glyph.as_unicode();
            let text = match (&mapping, &**glyph) {
                (Some(BfString::String(s)), _) => s.as_str(),
                (Some(BfString::Char(c)), _) => c.encode_utf8(&mut buf),
                // The codes of a font without known names are ASCII more often than not.
                (None, Glyph::Type3(g)) => match u8::try_from(g.char_code()) {
                    Ok(code @ b' '..=b'~') => char::from(code).encode_utf8(&mut buf),
                    _ => continue,
                },
                (None, Glyph::Outline(_)) => continue,
            };
            let mut matrix = props.transform * glyph.transform();
            let width = if run.writing_mode() == WritingMode::Vertical {
                matrix *= Affine::new([0., -1., 1., 0., 200., 800.]);
                1000.
            } else {
                match &**glyph {
                    Glyph::Outline(g) => g.advance_width(),
                    Glyph::Type3(g) => g.advance_width(),
                }
                .map_or(500., f64::from)
            };
            self.glyphs.push(matrix, width, text, clip, invisible);
        }
        self.glyphs.end_run();
    }

    fn begin_marked_content(&mut self, _: &[u8], properties: Option<&Dict<'_>>) {
        if self.replacement.is_none()
            && self.replaced_bytes <= MAX_UNITS
            && let Some(text) = properties.and_then(|p| p.get::<PdfString<'_>>(b"ActualText"))
        {
            // The same text may stand for any number of sequences.
            self.replaced_bytes = self.replaced_bytes.saturating_add(text.as_bytes().len());
            let text = decode_string(text.as_bytes());
            self.replacement = Some((self.marked, self.glyphs.begin_replacement(text)));
        }
        self.marked += 1;
    }

    fn end_marked_content(&mut self) {
        self.marked = self.marked.saturating_sub(1);
        if let Some((_, replacement)) = self
            .replacement
            .take_if(|(marked, _)| *marked == self.marked)
        {
            self.glyphs.end_replacement(replacement);
        }
    }

    fn push_clip_path(&mut self, clip: &ClipPath) {
        // The bounds of the control points never hide more than the clip does.
        self.clips
            .push(self.clip().intersect(clip.path.control_box()));
    }

    fn pop_clip(&mut self) {
        self.clips.pop();
    }

    fn draw_path(&mut self, _: &BezPath, _: DrawProps<'a>, _: &DrawMode) {}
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
    fn pop_transparency_group(&mut self) {}
}

pub(super) fn extract(page: &Page<'_>) -> Result<Vec<u8>, i32> {
    let (w, h) = page.render_dimensions();
    let bounds = Rect::new(0., 0., w as f64, h as f64);
    let mut context = Context::new(
        page.initial_transform(true).to_kurbo(),
        bounds,
        &InterpreterCache::new(),
        page.xref(),
        InterpreterSettings::default(),
    );
    let mut device = Collector::new(bounds);
    interpret_page(page, &mut context, &mut device);
    let text = device.glyphs.finish();
    text.to_json().map_err(|_| ERR_INTERNAL)
}
