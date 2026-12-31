//! Finds the scripts of a document's text that need a font from the app, before any of it
//! is drawn. Only fonts that are not embedded can lack characters.

use std::cell::OnceCell;
use std::collections::{HashMap, HashSet};
use std::sync::Arc;

use hayro::hayro_syntax::Pdf;
use hayro::hayro_syntax::object::{Array, Dict, MaybeRef, Name, ObjectIdentifier, Stream};
use hayro_font::hayro_cmap::BfString;
use hayro_font::{CharCode, Font, FontCache, FontGlyph, FontQuery, FontResolverFn, GlyphId};

use super::text::standard_font;
use super::typeset::{char_codes, is_embedded, standard_chars};
use crate::fonts::{self, Face, FaceId, Script, Style};

const MAX_FONTS: usize = 1_000;
const MAX_FORMS: usize = 2_000;

pub(super) struct Scan<'a> {
    pdf: &'a Pdf,
    cache: FontCache<'a>,
    /// Leaves out the fonts that stand in for missing characters.
    resolver: FontResolverFn,
    standard_chars: OnceCell<HashSet<char>>,
    fonts_seen: HashSet<ObjectIdentifier>,
    forms_seen: HashSet<ObjectIdentifier>,
    /// Resources of forms still to scan.
    pending: Vec<Dict<'a>>,
    entries_left: usize,
    codes_left: usize,
}

impl<'a> Scan<'a> {
    pub(super) fn new(pdf: &'a Pdf) -> Self {
        Self {
            pdf,
            cache: FontCache::new(),
            resolver: Arc::new(|query| match query {
                FontQuery::Character(_) => None,
                _ => (fonts::settings().font_resolver)(query),
            }),
            standard_chars: OnceCell::new(),
            fonts_seen: HashSet::new(),
            forms_seen: HashSet::new(),
            pending: Vec::new(),
            entries_left: 200_000,
            codes_left: 2_000_000,
        }
    }

    pub(super) fn finish(mut self) {
        while let Some(resources) = self.pending.pop() {
            if let Some(fonts) = resources.get::<Dict<'_>>(b"Font") {
                self.fonts(&fonts);
            }
            if let Some(objects) = resources.get::<Dict<'_>>(b"XObject") {
                self.xobjects(&objects);
            }
        }
    }

    pub(super) fn fonts(&mut self, fonts: &Dict<'a>) {
        for key in fonts.keys().take(self.entries_left) {
            self.entries_left -= 1;
            if let Some(id) = fonts.get_ref(key.as_ref()) {
                let id = ObjectIdentifier::from(id);
                if self.fonts_seen.len() < MAX_FONTS
                    && self.fonts_seen.insert(id)
                    && let Some(dict) = self.pdf.xref().get::<Dict<'a>>(id)
                {
                    self.font(&dict);
                }
            }
        }
    }

    pub(super) fn xobjects(&mut self, xobjects: &Dict<'a>) {
        for key in xobjects.keys().take(self.entries_left) {
            self.entries_left -= 1;
            if let Some(id) = xobjects.get_ref(key.as_ref()) {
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
        if !may_show_text(annot) {
            return;
        }
        let Some(normal) = annot.get::<Dict<'a>>(b"AP").and_then(|ap| ap.get_raw(b"N")) else {
            return;
        };
        let states = match normal {
            MaybeRef::Ref(id) => {
                self.form(id.into());
                return;
            }
            MaybeRef::NotRef(hayro::hayro_syntax::object::Object::Dict(states)) => states,
            _ => return,
        };
        for key in states.keys().take(self.entries_left) {
            self.entries_left -= 1;
            if let Some(id) = states.get_ref(key.as_ref()) {
                self.form(id.into());
            }
        }
    }

    /// Records the scripts of the characters that no font has.
    fn font(&mut self, dict: &Dict<'a>) -> Option<()> {
        let subtype = dict.get::<Name<'_>>(b"Subtype")?;
        let composite = match subtype.as_ref() {
            b"Type1" | b"MMType1" | b"TrueType" => false,
            b"Type0" => true,
            _ => return None,
        };
        if is_embedded(dict) || !composite && has_standard_characters(dict) {
            return None;
        }
        // The resolver records that a Chinese, Japanese or Korean font is missing.
        let settings = fonts::settings();
        let font = self
            .cache
            .font(dict, &self.resolver, &settings.cmap_resolver)?;
        if composite && is_cjk(dict) {
            return None;
        }
        let codes = char_codes(composite);
        self.codes_left = self.codes_left.checked_sub(codes.len())?;
        let mut missing = HashSet::new();
        for code in codes.filter(|code| !font.is_unlikely(*code)) {
            let glyph = font.map_code(code);
            let Some(c) = first_char(&font, glyph, code) else {
                continue;
            };
            let lacking = if composite {
                !self
                    .standard_chars
                    .get_or_init(|| standard_chars(&self.cache))
                    .contains(&c)
            } else {
                glyph == GlyphId::NOTDEF
            };
            if lacking && !c.is_control() && !c.is_whitespace() {
                missing.insert(c);
            }
        }
        if !missing.is_empty() {
            let base_font = dict
                .get::<Name<'_>>(b"BaseFont")
                .map(|n| n.as_str().to_owned())
                .unwrap_or_default();
            note_missing(&missing, standard_font(&base_font).style);
        }
        Some(())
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

fn first_char(font: &Font<'_>, glyph: GlyphId, code: CharCode) -> Option<char> {
    let unicode = match font.glyph(glyph, code) {
        FontGlyph::Outline(glyph) => glyph.as_unicode(),
        FontGlyph::Type3(glyph) => glyph.as_unicode(),
    };
    match unicode? {
        BfString::Char(c) => Some(c),
        BfString::String(s) => s.chars().next(),
    }
}

/// Records the scripts of those of `missing` that no system font or font of the app has.
fn note_missing(missing: &HashSet<char>, style: Style) {
    let mut loaded: HashMap<Script, Vec<(FaceId, Face)>> = HashMap::new();
    for &c in missing {
        let script = fonts::script_of(c).unwrap_or(Script::Latin);
        let faces = loaded.entry(script).or_insert_with(|| {
            fonts::candidates(script, style)
                .into_iter()
                .chain(fonts::candidates(Script::Other, style))
                .filter_map(|id| Some((id, Face::load(id)?)))
                .collect()
        });
        match faces.iter().find(|(_, face)| face.glyph(c).is_some()) {
            Some((id, _)) => fonts::supplied::note_use(*id, script),
            None => fonts::supplied::note_missing(script),
        }
    }
}
