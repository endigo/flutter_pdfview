//! Text strings, default appearances and standard fonts for variable text (PDF 1.7
//! §12.7.3.3).

use hayro::hayro_syntax::content::UntypedIter;
use std::sync::LazyLock;

use hayro::hayro_syntax::object::{Dict, Object, ObjectIdentifier};

use super::content::{BLACK, Color};
use crate::fonts::{FaceId, Style};

/// PDFDocEncoding where it differs from Latin-1 (PDF 1.7 Annex D.2).
const PDF_DOC_ACCENTS: [char; 8] = ['˘', 'ˇ', 'ˆ', '˙', '˝', '˛', '˚', '˜'];
const PDF_DOC_HIGH: [char; 33] = [
    '•', '†', '‡', '…', '—', '–', 'ƒ', '⁄', '‹', '›', '−', '‰', '„', '“', '”', '‘', '’', '‚', '™',
    'ﬁ', 'ﬂ', 'Ł', 'Œ', 'Š', 'Ÿ', 'Ž', 'ı', 'ł', 'œ', 'š', 'ž', '\u{FFFD}', '€',
];

/// Decodes a text string: UTF-16BE or UTF-8 after a byte order mark, else PDFDocEncoding.
pub(super) fn decode_text(bytes: &[u8]) -> String {
    let bytes = &bytes[..bytes.len().min(4 * super::typeset::MAX_CHARS + 3)];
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
        let mut ops = UntypedIter::new(da.get(..65536).unwrap_or(da));
        while let Some(op) = ops.next() {
            let operands: Vec<Object<'_>> = op.operands().take(5).cloned().collect();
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
#[derive(Clone, Debug, PartialEq, Eq, Hash)]
pub(super) enum FontSource {
    Existing(ObjectIdentifier),
    Direct(std::sync::Arc<[u8]>),
    Standard(&'static str),
    System(FaceId),
}

/// One of the standard fonts that every reader has, as a stand-in for a font.
pub(super) struct Standard {
    pub(super) name: &'static str,
    /// Ascent and descent in thousandths of the font size.
    pub(super) ascent: f32,
    pub(super) descent: f32,
    pub(super) style: Style,
    /// How far capital letters rise above the height that accents are drawn for.
    pub(super) capital_raise: f32,
}

/// The standard font closest to a font name.
pub(super) fn standard_font(base_font: &str) -> Standard {
    let name = base_font
        .split_once('+')
        .filter(|(prefix, _)| prefix.len() == 6)
        .map_or(base_font, |(_, rest)| rest)
        .to_ascii_lowercase();
    let bold = name.contains("bold") || name.contains("black") || name.contains("heavy");
    let italic = name.contains("italic") || name.contains("oblique");
    let pick = |plain, bold_name, italic_name, both| match (bold, italic) {
        (true, true) => both,
        (true, false) => bold_name,
        (false, true) => italic_name,
        (false, false) => plain,
    };
    if name.contains("zapf") || name.contains("dingbat") || name == "zadb" {
        return Standard {
            name: "ZapfDingbats",
            ascent: 820.,
            descent: -143.,
            style: Style::Sans,
            capital_raise: 0.,
        };
    }
    if name.contains("courier") || name.contains("mono") || name == "cour" {
        return Standard {
            name: pick(
                "Courier",
                "Courier-Bold",
                "Courier-Oblique",
                "Courier-BoldOblique",
            ),
            ascent: 629.,
            descent: -157.,
            style: Style::Mono,
            capital_raise: 136.,
        };
    }
    if name.contains("times") || name.contains("serif") && !name.contains("sans") {
        return Standard {
            name: pick(
                "Times-Roman",
                "Times-Bold",
                "Times-Italic",
                "Times-BoldItalic",
            ),
            ascent: 683.,
            descent: -217.,
            style: Style::Serif,
            capital_raise: 214.,
        };
    }
    Standard {
        name: pick(
            "Helvetica",
            "Helvetica-Bold",
            "Helvetica-Oblique",
            "Helvetica-BoldOblique",
        ),
        ascent: 718.,
        descent: -207.,
        style: Style::Sans,
        capital_raise: 195.,
    }
}

/// Glyphs of the standard fonts that WinAnsiEncoding lacks, given codes from 1 up.
const EXTRA_GLYPHS: [&str; 13] = [
    "Lslash",
    "lslash",
    "dotlessi",
    "ring",
    "caron",
    "breve",
    "dotaccent",
    "ogonek",
    "hungarumlaut",
    "minus",
    "fraction",
    "fi",
    "fl",
];

const STANDARD_NAMES: [&str; 13] = [
    "Helvetica",
    "Helvetica-Bold",
    "Helvetica-Oblique",
    "Helvetica-BoldOblique",
    "Courier",
    "Courier-Bold",
    "Courier-Oblique",
    "Courier-BoldOblique",
    "Times-Roman",
    "Times-Bold",
    "Times-Italic",
    "Times-BoldItalic",
    "ZapfDingbats",
];

static STANDARD_DICTS: LazyLock<Vec<Vec<u8>>> = LazyLock::new(|| {
    let extras = EXTRA_GLYPHS.map(|name| format!("/{name}")).concat();
    STANDARD_NAMES
        .iter()
        .map(|name| {
            let encoding = if *name == "ZapfDingbats" {
                String::new()
            } else {
                format!("/Encoding<</BaseEncoding/WinAnsiEncoding/Differences[1{extras}]>>")
            };
            format!("<</Type/Font/Subtype/Type1/BaseFont/{name}{encoding}>>").into_bytes()
        })
        .collect()
});

/// The font dictionary that generated appearances use for a standard font.
pub(super) fn standard_font_dict(name: &str) -> &'static [u8] {
    let index = STANDARD_NAMES.iter().position(|n| *n == name).unwrap_or(0);
    &STANDARD_DICTS[index]
}

/// A font's ascent and descent in thousandths of the font size, from its descriptor.
pub(super) fn vertical_metrics(dict: &Dict<'_>, standard: &Standard) -> (f32, f32) {
    let descriptor = dict.get::<Dict<'_>>(b"FontDescriptor");
    let metric = |key: &[u8]| {
        descriptor
            .as_ref()
            .and_then(|d| d.get::<f32>(key))
            .filter(|v| v.is_finite() && *v != 0. && v.abs() < 5000.)
    };
    (
        metric(b"Ascent").unwrap_or(standard.ascent),
        metric(b"Descent").map_or(standard.descent, |d| -d.abs()),
    )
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
    fn parses_default_appearance() {
        let da = DefaultAppearance::parse(b"0 0 1 rg /Helv 12 Tf");
        assert_eq!(da.font.as_deref(), Some(&b"Helv"[..]));
        assert_eq!(da.size, 12.);
        assert_eq!(da.color, Color::Rgb([0., 0., 1.]));
        let broken = DefaultAppearance::parse(b"/F1 Tf ) ] 9 g");
        assert_eq!(broken.size, 0.);
    }

    #[test]
    fn picks_the_closest_standard_font() {
        assert_eq!(standard_font("ABCDEF+Arial-BoldMT").name, "Helvetica-Bold");
        assert_eq!(
            standard_font("TimesNewRomanPS-ItalicMT").name,
            "Times-Italic"
        );
        assert_eq!(standard_font("Cour").name, "Courier");
        assert_eq!(standard_font("ZaDb").name, "ZapfDingbats");
    }
}
