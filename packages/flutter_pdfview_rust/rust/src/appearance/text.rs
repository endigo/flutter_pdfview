//! Fonts, text strings and line breaking for variable text (PDF 1.7 §12.7.3.3).

use hayro::hayro_syntax::content::UntypedIter;
use hayro::hayro_syntax::object::{Array, Dict, MaybeRef, Name, Object, ObjectIdentifier};

use super::content::{BLACK, Color};
use super::metrics;

/// Text past this many characters is not laid out: no field can show that much.
const MAX_CHARS: usize = 20_000;

/// PDFDocEncoding where it differs from Latin-1 (PDF 1.7 Annex D.2).
const PDF_DOC_ACCENTS: [char; 8] = ['˘', 'ˇ', 'ˆ', '˙', '˝', '˛', '˚', '˜'];
const PDF_DOC_HIGH: [char; 33] = [
    '•', '†', '‡', '…', '—', '–', 'ƒ', '⁄', '‹', '›', '−', '‰', '„', '“', '”', '‘', '’', '‚', '™',
    'ﬁ', 'ﬂ', 'Ł', 'Œ', 'Š', 'Ÿ', 'Ž', 'ı', 'ł', 'œ', 'š', 'ž', '\u{FFFD}', '€',
];

/// WinAnsiEncoding codes 0x80 to 0x9F; a replacement character marks an unused code.
const WIN_ANSI_HIGH: [char; 32] = [
    '€', '\u{FFFD}', '‚', 'ƒ', '„', '…', '†', '‡', 'ˆ', '‰', 'Š', '‹', 'Œ', '\u{FFFD}', 'Ž',
    '\u{FFFD}', '\u{FFFD}', '‘', '’', '“', '”', '•', '–', '—', '˜', '™', 'š', '›', 'œ', '\u{FFFD}',
    'ž', 'Ÿ',
];

/// Decodes a text string: UTF-16BE or UTF-8 after a byte order mark, else PDFDocEncoding.
pub(super) fn decode_text(bytes: &[u8]) -> String {
    if let Some(utf16) = bytes.strip_prefix(&[0xFE, 0xFF]) {
        let units = utf16
            .as_chunks::<2>()
            .0
            .iter()
            .map(|&pair| u16::from_be_bytes(pair));
        return char::decode_utf16(units)
            .map(|c| c.unwrap_or(char::REPLACEMENT_CHARACTER))
            .collect();
    }
    if let Some(utf8) = bytes.strip_prefix(&[0xEF, 0xBB, 0xBF]) {
        return String::from_utf8_lossy(utf8).into_owned();
    }
    bytes
        .iter()
        .map(|&byte| match byte {
            0x18..=0x1F => PDF_DOC_ACCENTS[usize::from(byte - 0x18)],
            0x80..=0xA0 => PDF_DOC_HIGH[usize::from(byte - 0x80)],
            _ => char::from(byte),
        })
        .collect()
}

fn win_ansi_code(c: char) -> Option<u8> {
    match c {
        ' '..='~' | '\u{A0}'..='\u{FF}' => u8::try_from(u32::from(c)).ok(),
        '\t' => Some(b' '),
        '\r' | '\n' => u8::try_from(u32::from(c)).ok(),
        _ => WIN_ANSI_HIGH
            .iter()
            .position(|&high| high == c && c != '\u{FFFD}')
            .map(|i| 0x80 + i as u8),
    }
}

/// The default appearance string of variable text.
pub(super) struct DefaultAppearance {
    pub(super) font: Option<Vec<u8>>,
    /// Zero asks for a size that fits the field.
    pub(super) size: f32,
    pub(super) color: Color,
}

impl DefaultAppearance {
    pub(super) fn parse(da: &[u8]) -> Self {
        let mut appearance = Self {
            font: None,
            size: 0.,
            color: BLACK,
        };
        let mut ops = UntypedIter::new(da);
        while let Some(op) = ops.next() {
            let operands: Vec<Object<'_>> = op.operands().cloned().collect();
            let numbers: Vec<f32> = operands
                .iter()
                .filter_map(|o| match o {
                    Object::Number(n) => Some(n.as_f32()),
                    _ => None,
                })
                .collect();
            match &**op.operator {
                b"Tf" => {
                    appearance.font = operands.iter().find_map(|o| match o {
                        Object::Name(n) => Some(n.to_vec()),
                        _ => None,
                    });
                    appearance.size = numbers
                        .last()
                        .copied()
                        .filter(|s| s.is_finite())
                        .map_or(0., |s| s.abs().min(1000.));
                }
                b"g" | b"rg" | b"k" => {
                    if let Some(color) = Color::from_components(&numbers) {
                        appearance.color = color;
                    }
                }
                _ => {}
            }
        }
        appearance
    }
}

/// Where the font of an appearance comes from.
#[derive(Clone, Debug, PartialEq)]
pub(super) enum FontSource {
    Existing(ObjectIdentifier),
    Direct(Vec<u8>),
    Standard(&'static str),
}

#[derive(Clone, Copy)]
enum StandardWidths {
    Table(&'static [u16; 224]),
    Monospace,
}

pub(super) struct Font {
    pub(super) source: FontSource,
    widths: Vec<f32>,
    /// Ascent and descent in thousandths of the font size.
    pub(super) ascent: f32,
    pub(super) descent: f32,
}

fn standard_metrics(base_font: &str) -> (&'static str, StandardWidths, f32, f32) {
    let name = base_font
        .split_once('+')
        .filter(|(prefix, _)| prefix.len() == 6)
        .map_or(base_font, |(_, rest)| rest)
        .to_ascii_lowercase();
    let bold = name.contains("bold") || name.contains("black") || name.contains("heavy");
    let italic = name.contains("italic") || name.contains("oblique");
    if name.contains("zapf") || name.contains("dingbat") || name == "zadb" {
        return (
            "ZapfDingbats",
            StandardWidths::Table(&metrics::ZAPF_DINGBATS),
            820.,
            -143.,
        );
    }
    if name.contains("courier") || name.contains("mono") || name == "cour" {
        let base = match (bold, italic) {
            (true, true) => "Courier-BoldOblique",
            (true, false) => "Courier-Bold",
            (false, true) => "Courier-Oblique",
            (false, false) => "Courier",
        };
        return (base, StandardWidths::Monospace, 629., -157.);
    }
    if name.contains("times") || name.contains("serif") && !name.contains("sans") {
        let (base, table) = match (bold, italic) {
            (true, true) => ("Times-BoldItalic", &metrics::TIMES_BOLD_ITALIC),
            (true, false) => ("Times-Bold", &metrics::TIMES_BOLD),
            (false, true) => ("Times-Italic", &metrics::TIMES_ITALIC),
            (false, false) => ("Times-Roman", &metrics::TIMES_ROMAN),
        };
        return (base, StandardWidths::Table(table), 683., -217.);
    }
    let (base, table) = match (bold, italic) {
        (true, true) => ("Helvetica-BoldOblique", &metrics::HELVETICA_BOLD),
        (true, false) => ("Helvetica-Bold", &metrics::HELVETICA_BOLD),
        (false, true) => ("Helvetica-Oblique", &metrics::HELVETICA),
        (false, false) => ("Helvetica", &metrics::HELVETICA),
    };
    (base, StandardWidths::Table(table), 718., -207.)
}

fn width_table(widths: StandardWidths) -> Vec<f32> {
    (0..=255u8)
        .map(|code| match widths {
            StandardWidths::Monospace => 600.,
            StandardWidths::Table(table) => code
                .checked_sub(metrics::FIRST_CODE)
                .map_or(0., |i| f32::from(table[usize::from(i)])),
        })
        .collect()
}

impl Font {
    /// A standard font, which every reader has, as a fallback for missing resources.
    pub(super) fn standard(base_font: &str) -> Self {
        let (name, widths, ascent, descent) = standard_metrics(base_font);
        Self {
            source: FontSource::Standard(name),
            widths: width_table(widths),
            ascent,
            descent,
        }
    }

    /// Reads a simple font. Composite and Type 3 fonts return `None`: their codes cannot
    /// be derived from Unicode without their CMaps.
    pub(super) fn from_dict(source: FontSource, dict: &Dict<'_>) -> Option<Self> {
        let subtype = dict.get::<Name<'_>>(b"Subtype");
        if matches!(subtype.as_deref(), Some(b"Type0" | b"Type3")) {
            return None;
        }
        let base_font = dict
            .get::<Name<'_>>(b"BaseFont")
            .map(|n| n.as_str().to_owned())
            .unwrap_or_default();
        let (_, standard, standard_ascent, standard_descent) = standard_metrics(&base_font);
        let mut widths = width_table(standard);
        if let (Some(first), Some(listed)) = (
            dict.get::<u32>(b"FirstChar"),
            dict.get::<Array<'_>>(b"Widths"),
        ) {
            for (code, width) in (first..256).zip(listed.iter::<f32>()) {
                if width.is_finite() && width >= 0. {
                    widths[code as usize] = width;
                }
            }
        }
        let descriptor = dict.get::<Dict<'_>>(b"FontDescriptor");
        let metric = |key: &[u8]| {
            descriptor
                .as_ref()
                .and_then(|d| d.get::<f32>(key))
                .filter(|v| v.is_finite() && *v != 0. && v.abs() < 5000.)
        };
        Some(Self {
            source,
            widths,
            ascent: metric(b"Ascent").unwrap_or(standard_ascent),
            descent: metric(b"Descent").map_or(standard_descent, |d| -d.abs()),
        })
    }

    /// Looks a font up by its resource name, falling back to Helvetica.
    pub(super) fn from_resources(fonts: Option<&Dict<'_>>, name: &[u8]) -> Self {
        fonts
            .and_then(|fonts| {
                let source = match fonts.get_raw::<Dict<'_>>(name)? {
                    MaybeRef::Ref(id) => FontSource::Existing(id.into()),
                    MaybeRef::NotRef(dict) => FontSource::Direct(dict.data().to_vec()),
                };
                Self::from_dict(source, &fonts.get::<Dict<'_>>(name)?)
            })
            .unwrap_or_else(|| Self::standard("Helvetica"))
    }

    /// Encodes text in WinAnsiEncoding, leaving out what it cannot represent. Line
    /// breaks stay, for `wrap` to find.
    pub(super) fn encode(&self, text: &str) -> Vec<u8> {
        text.chars()
            .take(MAX_CHARS)
            .filter_map(win_ansi_code)
            .collect()
    }

    /// Encodes text for one line, where a line break shows as a space.
    pub(super) fn encode_line(&self, text: &str) -> Vec<u8> {
        let mut codes = self.encode(text);
        for code in &mut codes {
            if matches!(*code, b'\r' | b'\n') {
                *code = b' ';
            }
        }
        codes
    }

    /// The advance of `codes` in thousandths of the font size.
    pub(super) fn width(&self, codes: &[u8]) -> f32 {
        codes.iter().map(|&c| self.widths[usize::from(c)]).sum()
    }
}

/// Breaks encoded text into lines no wider than `width` at `size`, at explicit line
/// breaks, after spaces, or inside a word that alone is too wide. Stops at `max_lines`.
pub(super) fn wrap(
    font: &Font,
    codes: &[u8],
    size: f32,
    width: f32,
    max_lines: usize,
) -> Vec<Vec<u8>> {
    let limit = width * 1000. / size.max(0.01);
    let mut lines = Vec::new();
    for paragraph in split_paragraphs(codes) {
        let mut line: Vec<u8> = Vec::new();
        for word in paragraph.split_inclusive(|&c| c == b' ') {
            if lines.len() >= max_lines {
                return lines;
            }
            let trimmed = word.strip_suffix(b" ").unwrap_or(word);
            if font.width(&line) + font.width(trimmed) <= limit {
                line.extend_from_slice(word);
                continue;
            }
            if !line.is_empty() {
                lines.push(trim_end(std::mem::take(&mut line)));
            }
            for &code in word {
                if !line.is_empty() && font.width(&line) + font.width(&[code]) > limit {
                    if lines.len() >= max_lines {
                        return lines;
                    }
                    lines.push(trim_end(std::mem::take(&mut line)));
                }
                line.push(code);
            }
        }
        if lines.len() >= max_lines {
            return lines;
        }
        lines.push(trim_end(line));
    }
    lines
}

fn trim_end(mut line: Vec<u8>) -> Vec<u8> {
    while line.last() == Some(&b' ') {
        line.pop();
    }
    line
}

/// Splits at CR, LF and CR LF; the codes come from WinAnsiEncoding, where they keep
/// their ASCII values.
fn split_paragraphs(codes: &[u8]) -> Vec<&[u8]> {
    let mut paragraphs = Vec::new();
    let mut start = 0;
    let mut i = 0;
    while i < codes.len() {
        if codes[i] == b'\r' || codes[i] == b'\n' {
            paragraphs.push(&codes[start..i]);
            if codes[i] == b'\r' && codes.get(i + 1) == Some(&b'\n') {
                i += 1;
            }
            start = i + 1;
        }
        i += 1;
    }
    paragraphs.push(&codes[start..]);
    paragraphs
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn decodes_text_strings() {
        assert_eq!(decode_text(b"\xFE\xFF\x00A\x4E\x2D"), "A中");
        assert_eq!(decode_text(b"\xEF\xBB\xBFcaf\xC3\xA9"), "café");
        assert_eq!(decode_text(b"\x80 caf\xE9 \xA0"), "• café €");
    }

    #[test]
    fn encodes_win_ansi_and_drops_the_rest() {
        let font = Font::standard("Helvetica");
        assert_eq!(font.encode("é€\t中a"), [0xE9, 0x80, b' ', b'a']);
        assert_eq!(font.width(b"AV"), 667. + 667.);
    }

    #[test]
    fn parses_default_appearance() {
        let da = DefaultAppearance::parse(b"0 0 1 rg /Helv 12 Tf");
        assert_eq!(da.font.as_deref(), Some(&b"Helv"[..]));
        assert_eq!(da.size, 12.);
        assert_eq!(da.color, Color::Rgb([0., 0., 1.]));
        let broken = DefaultAppearance::parse(b"/F1 Tf ) ] 9 g");
        assert_eq!(broken.size, 0.);
    }

    #[test]
    fn wraps_at_spaces_line_breaks_and_long_words() {
        let font = Font::standard("Courier");
        let codes = font.encode("aaa bbb\nccccccc");
        let lines = wrap(&font, &codes, 10., 6. * 4., 10);
        assert_eq!(lines, [&b"aaa"[..], b"bbb", b"cccc", b"ccc"]);
        assert_eq!(wrap(&font, &codes, 10., 6. * 4., 2).len(), 2);
    }
}
