//! Non-embedded fonts whose characters the standard fonts lack, such as Cyrillic Arial,
//! drawn with a system face that has them. hayro gives every non-embedded simple font a
//! standard font, and every non-embedded composite font whose name it knows one too, so
//! such a font is rewritten to name the system face instead.

use std::cell::OnceCell;
use std::collections::HashSet;

use hayro::hayro_syntax::Pdf;
use hayro::hayro_syntax::object::{Array, Dict, MaybeRef, Name, ObjectIdentifier, Stream};
use hayro_font::hayro_cmap::BfString;
use hayro_font::{CharCode, Font, FontCache, FontGlyph, GlyphId};

use super::text::{standard_font, vertical_metrics};
use super::typeset::{char_codes, is_embedded, standard_chars};
use crate::fonts::{self, Face, FaceId, Script};

const MAX_FONTS: usize = 1_000;
const MAX_FORMS: usize = 2_000;

pub(super) enum Kind {
    /// A simple font, which becomes a composite font with one-byte codes.
    Simple {
        texts: Vec<(u8, String)>,
        widths: Vec<f32>,
        ascent: f32,
        descent: f32,
    },
    /// A composite font, which keeps everything but its name.
    Composite,
}

pub(super) struct Substitute {
    pub(super) id: ObjectIdentifier,
    pub(super) face: FaceId,
    pub(super) kind: Kind,
}

pub(super) struct Scan<'a> {
    pdf: &'a Pdf,
    cache: FontCache<'a>,
    standard_chars: OnceCell<HashSet<char>>,
    fonts_seen: HashSet<ObjectIdentifier>,
    forms_seen: HashSet<ObjectIdentifier>,
    /// Resources of forms still to scan.
    pending: Vec<Dict<'a>>,
    substitutes: Vec<Substitute>,
    entries_left: usize,
    codes_left: usize,
}

impl<'a> Scan<'a> {
    pub(super) fn new(pdf: &'a Pdf) -> Self {
        Self {
            pdf,
            cache: FontCache::new(),
            standard_chars: OnceCell::new(),
            fonts_seen: HashSet::new(),
            forms_seen: HashSet::new(),
            pending: Vec::new(),
            substitutes: Vec::new(),
            entries_left: 200_000,
            codes_left: 2_000_000,
        }
    }

    pub(super) fn finish(mut self) -> Vec<Substitute> {
        while let Some(resources) = self.pending.pop() {
            if let Some(fonts) = resources.get::<Dict<'_>>(b"Font") {
                self.fonts(&fonts);
            }
            if let Some(objects) = resources.get::<Dict<'_>>(b"XObject") {
                self.xobjects(&objects);
            }
        }
        self.substitutes
    }

    pub(super) fn fonts(&mut self, fonts: &Dict<'a>) {
        for key in fonts.keys().take(self.entries_left) {
            self.entries_left -= 1;
            if let Some(MaybeRef::Ref(id)) = fonts.get_raw::<Dict<'_>>(key.as_ref()) {
                let id = ObjectIdentifier::from(id);
                if self.fonts_seen.len() < MAX_FONTS
                    && self.fonts_seen.insert(id)
                    && let Some(dict) = self.pdf.xref().get::<Dict<'a>>(id)
                    && let Some(substitute) = self.substitute(id, &dict)
                {
                    self.substitutes.push(substitute);
                }
            }
        }
    }

    pub(super) fn xobjects(&mut self, xobjects: &Dict<'a>) {
        for key in xobjects.keys().take(self.entries_left) {
            self.entries_left -= 1;
            if let Some(MaybeRef::Ref(id)) = xobjects.get_raw::<Stream<'_>>(key.as_ref()) {
                self.form(id.into());
            }
        }
    }

    fn form(&mut self, id: ObjectIdentifier) {
        if self.forms_seen.len() < MAX_FORMS
            && self.forms_seen.insert(id)
            && let Some(stream) = self.pdf.xref().get::<Stream<'a>>(id)
            && let Some(resources) = stream.dict().get::<Dict<'a>>(b"Resources")
        {
            self.pending.push(resources);
        }
    }

    pub(super) fn appearances(&mut self, annot: &Dict<'a>) {
        if !fonts::can_substitute() || !may_show_text(annot) {
            return;
        }
        let Some(normal) = annot
            .get::<Dict<'a>>(b"AP")
            .and_then(|ap| ap.get_raw::<Dict<'a>>(b"N"))
        else {
            return;
        };
        let states = match normal {
            MaybeRef::Ref(id) => {
                self.form(id.into());
                return;
            }
            MaybeRef::NotRef(states) => states,
        };
        for key in states.keys().take(self.entries_left) {
            self.entries_left -= 1;
            if let Some(MaybeRef::Ref(id)) = states.get_raw::<Stream<'_>>(key.as_ref()) {
                self.form(id.into());
            }
        }
    }

    /// How a non-embedded font that hayro would draw with a standard font lacking some of
    /// its characters is to be drawn instead.
    fn substitute(&mut self, id: ObjectIdentifier, dict: &Dict<'a>) -> Option<Substitute> {
        let subtype = dict.get::<Name<'_>>(b"Subtype")?;
        let composite = match subtype.as_ref() {
            b"Type1" | b"MMType1" | b"TrueType" => false,
            b"Type0" => true,
            _ => return None,
        };
        if is_embedded(dict) || !composite && has_standard_characters(dict) {
            return None;
        }
        let cjk = composite && is_cjk(dict);
        if cjk && fonts::supplied::offered() == 0 {
            return None;
        }
        let settings = fonts::settings();
        // The resolver records that a Chinese, Japanese or Korean font is missing.
        let font = self
            .cache
            .font(dict, &settings.font_resolver, &settings.cmap_resolver)?;
        if cjk {
            return None;
        }
        let codes = char_codes(composite);
        let mut texts = Vec::new();
        self.codes_left = self.codes_left.checked_sub(codes.len())?;
        let mut missing = Vec::new();
        let mut seen = HashSet::new();
        for code in codes {
            let glyph = font.map_code(code);
            let Some(text) = unicode(&font, glyph, code) else {
                continue;
            };
            let Some(c) = text.chars().next().filter(|c| !c.is_control()) else {
                continue;
            };
            if !composite {
                texts.push((code.value as u8, text));
            }
            let lacking = if composite {
                !self
                    .standard_chars
                    .get_or_init(|| standard_chars(&self.cache))
                    .contains(&c)
            } else {
                glyph == GlyphId::NOTDEF
            };
            if lacking && !c.is_whitespace() && seen.insert(c) {
                missing.push(c);
            }
        }
        if missing.is_empty() {
            return None;
        }
        let base_font = dict
            .get::<Name<'_>>(b"BaseFont")
            .map(|n| n.as_str().to_owned())
            .unwrap_or_default();
        let standard = standard_font(&base_font);
        let face = face_for(&missing, &standard)?;
        let kind = if composite {
            Kind::Composite
        } else {
            let widths = (0..=255u32)
                .map(|value| font.code_advance(CharCode { value, len: 1 }).x as f32)
                .collect();
            let (ascent, descent) = vertical_metrics(dict, &standard);
            Kind::Simple {
                texts,
                widths,
                ascent,
                descent,
            }
        };
        Some(Substitute { id, face, kind })
    }
}

/// Whether a simple font's characters all come from an encoding that the standard
/// fonts cover.
fn has_standard_characters(dict: &Dict<'_>) -> bool {
    let encoding = dict.get::<Name<'_>>(b"Encoding");
    !dict.contains_key(b"ToUnicode")
        && (matches!(
            encoding.as_deref(),
            Some(b"WinAnsiEncoding" | b"StandardEncoding")
        ) || (!dict.contains_key(b"Encoding")
            && matches!(
                dict.get::<Name<'_>>(b"BaseFont").as_deref(),
                Some(b"Helvetica" | b"Times-Roman" | b"Courier")
            )))
}

/// Whether an annotation's appearance may show text, unlike those drawn from geometry.
fn may_show_text(annot: &Dict<'_>) -> bool {
    matches!(
        annot.get::<Name<'_>>(b"Subtype").as_deref(),
        Some(b"Widget" | b"FreeText" | b"Stamp" | b"Redact")
    )
}

/// Whether a composite font uses a Chinese, Japanese or Korean character collection,
/// which the font resolver already finds system fonts for.
fn is_cjk(dict: &Dict<'_>) -> bool {
    let ordering = dict
        .get::<Array<'_>>(b"DescendantFonts")
        .and_then(|fonts| fonts.iter::<Dict<'_>>().next())
        .and_then(|descendant| descendant.get::<Dict<'_>>(b"CIDSystemInfo"))
        .and_then(|info| info.get::<hayro::hayro_syntax::object::String<'_>>(b"Ordering"))
        .map(|ordering| ordering.as_bytes().to_vec());
    let predefined_encoding = dict
        .get::<Name<'_>>(b"Encoding")
        .is_some_and(|name| !name.as_ref().starts_with(b"Identity"));
    predefined_encoding
        || matches!(
            ordering.as_deref(),
            Some(b"Japan1" | b"GB1" | b"CNS1" | b"Korea1")
        )
}

fn unicode(font: &Font<'_>, glyph: GlyphId, code: CharCode) -> Option<String> {
    let unicode = match font.glyph(glyph, code) {
        FontGlyph::Outline(glyph) => glyph.as_unicode(),
        FontGlyph::Type3(glyph) => glyph.as_unicode(),
    };
    match unicode? {
        BfString::Char(c) => Some(c.to_string()),
        BfString::String(s) => Some(s),
    }
}

/// The system face, in the font's style, with the most of the missing characters.
fn face_for(missing: &[char], standard: &super::text::Standard) -> Option<FaceId> {
    let script = missing
        .iter()
        .find_map(|&c| fonts::script_of(c))
        .unwrap_or(Script::Latin);
    let candidates = fonts::candidates(script, standard.style)
        .into_iter()
        .chain(fonts::candidates(Script::Other, standard.style));
    let mut best: Option<(usize, FaceId)> = None;
    for id in candidates {
        let Some(face) = Face::load(id) else {
            continue;
        };
        let covered = missing.iter().filter(|&&c| face.glyph(c).is_some()).count();
        if covered == missing.len() && covered > 0 {
            fonts::supplied::note_use(id, script);
            return Some(id);
        }
        if covered > best.map_or(0, |(count, _)| count) {
            best = Some((covered, id));
        }
    }
    let best = best.map(|(_, id)| id);
    if let Some(id) = best {
        fonts::supplied::note_use(id, script);
    }
    let face = best.and_then(Face::load);
    for &c in missing {
        if face.as_ref().is_none_or(|face| face.glyph(c).is_none()) {
            fonts::supplied::note_missing(fonts::script_of(c).unwrap_or(Script::Latin));
        }
    }
    best
}
