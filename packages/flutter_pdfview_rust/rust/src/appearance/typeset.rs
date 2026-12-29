//! Lays out generated text with the fonts that can draw it: the font that the default
//! appearance names, a system font for the character's script, the form's other embedded
//! fonts, and the standard fonts, whose accents complete Latin letters they lack. A
//! character that no font has is drawn as a box, never left out.

use std::cell::{Cell, RefCell};
use std::collections::{HashMap, HashSet};
use std::ops::Range;

use hayro::hayro_syntax::object::{Dict, FromBytes, MaybeRef, Name};
use hayro_font::hayro_cmap::BfString;
use hayro_font::{CharCode, Font, FontCache, FontGlyph, GlyphId};

use super::AppearanceStream;
use super::content::Color;
use super::shaping::{self, Direction};
use super::text::{FontSource, standard_font, standard_font_dict, vertical_metrics};
use crate::fonts::{self, Face, FaceId, Script, ShapedGlyph, Style};

pub(super) const MAX_CHARS: usize = 20_000;
const MISSING_WIDTH: f32 = 600.;
const SPACE_WIDTH: f32 = 250.;
const MAX_OTHER_FONTS: usize = 16;

#[derive(Clone, Copy, PartialEq, Debug)]
pub(super) enum Code {
    One(u8),
    Two(u16),
}

impl Code {
    fn push_to(self, bytes: &mut Vec<u8>) {
        match self {
            Self::One(byte) => bytes.push(byte),
            Self::Two(value) => bytes.extend_from_slice(&value.to_be_bytes()),
        }
    }
}

/// What a cluster draws; offsets and advances are in thousandths of the font size.
#[derive(Clone, Debug, PartialEq)]
pub(super) enum Mark {
    Glyph {
        slot: usize,
        code: Code,
        /// Left out of a glyph that its character alone does not give.
        text: Option<char>,
        advance: f32,
        dx: f32,
        dy: f32,
    },
    Missing {
        width: f32,
    },
}

#[derive(Clone, Copy, PartialEq, Debug)]
pub(super) enum Kind {
    Text,
    Space,
    Break,
}

/// The glyphs of one character, or of the characters that a ligature joins.
#[derive(Clone, Debug)]
pub(super) struct Cluster {
    pub(super) marks: Vec<Mark>,
    /// What a bracket shows instead in right-to-left text.
    mirrored: Option<Vec<Mark>>,
    pub(super) advance: f32,
    pub(super) kind: Kind,
    direction: Direction,
    /// Whether a line must not end here, as between a Thai consonant and its vowel.
    joins_next: bool,
}

struct Glyph {
    source: FontSource,
    code: Code,
    advance: f32,
}

/// A font of the document, with the characters it can draw found through hayro.
struct PdfFace<'a> {
    font: Font<'a>,
    composite: bool,
    source: FontSource,
    codes: Option<HashMap<char, (CharCode, f32)>>,
    drawable: HashMap<char, bool>,
}

impl<'a> PdfFace<'a> {
    fn new(font: Font<'a>, source: FontSource, dict: &Dict<'_>) -> Self {
        Self {
            font,
            composite: dict.get::<Name<'_>>(b"Subtype").as_deref() == Some(b"Type0"),
            source,
            codes: None,
            drawable: HashMap::new(),
        }
    }

    fn glyph(&mut self, c: char) -> Option<Glyph> {
        let font = &self.font;
        let codes = self
            .codes
            .get_or_insert_with(|| codes_by_char(font, self.composite));
        let &(code, advance) = codes.get(&c)?;
        let drawable = *self.drawable.entry(c).or_insert_with(|| {
            c.is_whitespace()
                || match font.glyph(font.map_code(code), code) {
                    FontGlyph::Outline(glyph) => !glyph.outline().elements().is_empty(),
                    FontGlyph::Type3(glyph) => glyph.program().is_some(),
                }
        });
        drawable.then(|| Glyph {
            source: self.source.clone(),
            code: if code.len == 1 {
                Code::One(code.value as u8)
            } else {
                Code::Two(code.value as u16)
            },
            advance,
        })
    }
}

/// The characters that the standard fonts built into hayro can draw.
pub(super) fn standard_chars<'a>(cache: &FontCache<'a>) -> HashSet<char> {
    let settings = fonts::settings();
    Dict::from_bytes(standard_font_dict("Helvetica"))
        .and_then(|dict| cache.font(&dict, &settings.font_resolver, &settings.cmap_resolver))
        .map(|font| codes_by_char(&font, false).into_keys().collect())
        .unwrap_or_default()
}

/// A composite CMap can mix code lengths and need not map code zero.
pub(super) fn char_codes(composite: bool) -> impl ExactSizeIterator<Item = CharCode> {
    let count = if composite { 256 + 65536 } else { 256 };
    (0..count).map(|i| {
        if i < 256 {
            CharCode { value: i, len: 1 }
        } else {
            CharCode {
                value: i - 256,
                len: 2,
            }
        }
    })
}

/// The first code of each character that the font maps to a glyph, with its advance.
fn codes_by_char(font: &Font<'_>, composite: bool) -> HashMap<char, (CharCode, f32)> {
    let mut codes = HashMap::new();
    for code in char_codes(composite) {
        let glyph = font.map_code(code);
        if glyph == GlyphId::NOTDEF {
            continue;
        }
        let unicode = match font.glyph(glyph, code) {
            FontGlyph::Outline(glyph) => glyph.as_unicode(),
            FontGlyph::Type3(glyph) => glyph.as_unicode(),
        };
        if let Some(BfString::Char(c)) = unicode {
            codes
                .entry(c)
                .or_insert((code, font.code_advance(code).x as f32));
        }
    }
    codes
}

pub(super) fn is_embedded(dict: &Dict<'_>) -> bool {
    let descriptor = dict.get::<Dict<'_>>(b"FontDescriptor").or_else(|| {
        dict.get::<hayro::hayro_syntax::object::Array<'_>>(b"DescendantFonts")?
            .iter::<Dict<'_>>()
            .next()?
            .get::<Dict<'_>>(b"FontDescriptor")
    });
    descriptor.is_some_and(|d| {
        d.contains_key(b"FontFile") || d.contains_key(b"FontFile2") || d.contains_key(b"FontFile3")
    })
}

/// The embedded fonts of a font resource dictionary, but the one named `except`.
fn embedded_fonts<'a>(
    fonts: &Dict<'a>,
    except: &[u8],
) -> impl Iterator<Item = (FontSource, Dict<'a>)> {
    let keys: Vec<Vec<u8>> = fonts
        .keys()
        .take(256)
        .filter(|key| key.len() <= 1024)
        .map(|key| key.to_vec())
        .filter(|key| key.as_slice() != except)
        .collect();
    let fonts = fonts.clone();
    keys.into_iter().filter_map(move |key| {
        let dict = fonts.get::<Dict<'a>>(key.as_slice())?;
        is_embedded(&dict).then_some(())?;
        Some((source_of(&fonts, &key)?, dict))
    })
}

fn source_of(fonts: &Dict<'_>, name: &[u8]) -> Option<FontSource> {
    Some(match fonts.get_raw(name)? {
        MaybeRef::Ref(id) => FontSource::Existing(id.into()),
        MaybeRef::NotRef(hayro::hayro_syntax::object::Object::Dict(dict))
            if dict.data().len() <= 65536 =>
        {
            FontSource::Direct(dict.data().into())
        }
        _ => return None,
    })
}

/// The fonts that generated appearances draw with, loaded once for a whole document.
#[derive(Default)]
pub(super) struct FontLibrary<'a> {
    cache: FontCache<'a>,
    faces: RefCell<HashMap<FontSource, Option<PdfFace<'a>>>>,
    system: RefCell<HashMap<FaceId, Option<Face>>>,
    page_fonts: RefCell<Dict<'a>>,
    shaped: Cell<usize>,
}

impl<'a> FontLibrary<'a> {
    pub(super) fn exhausted(&self) -> bool {
        self.shaped.get() > 2_000_000
    }

    /// Sets the font resources of the page whose annotations come next, whose
    /// embedded fonts are a last resort before the standard fonts.
    pub(super) fn set_page_fonts(&self, fonts: Dict<'a>) {
        *self.page_fonts.borrow_mut() = fonts;
    }

    fn glyph(&self, source: &FontSource, dict: &Dict<'a>, c: char) -> Option<Glyph> {
        let mut faces = self.faces.borrow_mut();
        if faces.len() >= 128 && !faces.contains_key(source) {
            return None;
        }
        let face = faces.entry(source.clone()).or_insert_with(|| {
            let font = self.cache.font(
                dict,
                &fonts::settings().font_resolver,
                &fonts::settings().cmap_resolver,
            )?;
            Some(PdfFace::new(font, source.clone(), dict))
        });
        face.as_mut()?.glyph(c)
    }

    fn system_glyph(&self, id: FaceId, c: char) -> Option<Glyph> {
        let mut system = self.system.borrow_mut();
        let face = system.entry(id).or_insert_with(|| Face::load(id));
        let (glyph, advance) = face.as_ref()?.glyph(c)?;
        Some(Glyph {
            source: FontSource::System(id),
            code: Code::Two(glyph),
            advance,
        })
    }

    fn shape(&self, id: FaceId, chars: &[char]) -> Option<Vec<ShapedGlyph>> {
        let mut system = self.system.borrow_mut();
        let face = system.entry(id).or_insert_with(|| Face::load(id));
        face.as_ref()?.shape(chars)
    }

    fn ascent(&self, id: FaceId) -> f32 {
        match self.system.borrow().get(&id) {
            Some(Some(face)) => face.vertical_metrics().ascent,
            _ => 0.,
        }
    }

    /// The advance of a ZapfDingbats symbol in thousandths of the font size.
    pub(super) fn symbol_width(&self, code: u8) -> f32 {
        let source = FontSource::Standard("ZapfDingbats");
        let Some(dict) = Dict::from_bytes(standard_font_dict("ZapfDingbats")) else {
            return MISSING_WIDTH;
        };
        let mut faces = self.faces.borrow_mut();
        let face = faces.entry(source.clone()).or_insert_with(|| {
            let font = self.cache.font(
                &dict,
                &fonts::settings().font_resolver,
                &fonts::settings().cmap_resolver,
            )?;
            Some(PdfFace::new(font, source, &dict))
        });
        face.as_ref().map_or(MISSING_WIDTH, |face| {
            face.font
                .code_advance(CharCode {
                    value: u32::from(code),
                    len: 1,
                })
                .x as f32
        })
    }
}

pub(super) struct Typesetter<'l, 'a> {
    library: &'l FontLibrary<'a>,
    primary: Option<(FontSource, Dict<'a>)>,
    standard: Option<(FontSource, Dict<'a>)>,
    standard_first: bool,
    others: Vec<(FontSource, Dict<'a>)>,
    style: Style,
    han_script: Script,
    capital_raise: f32,
    slots: Vec<FontSource>,
    pub(super) ascent: f32,
    /// The ascent with that of the system fonts of scripts with marks above their letters.
    pub(super) tallest_ascent: f32,
    pub(super) descent: f32,
}

impl<'l, 'a> Typesetter<'l, 'a> {
    /// Sets text in the font that `name` names in `fonts`, or in Helvetica.
    pub(super) fn new(library: &'l FontLibrary<'a>, fonts: Option<&Dict<'a>>, name: &[u8]) -> Self {
        let primary =
            fonts.and_then(|fonts| Some((source_of(fonts, name)?, fonts.get::<Dict<'a>>(name)?)));
        let base_font = primary
            .as_ref()
            .and_then(|(_, dict)| dict.get::<Name<'_>>(b"BaseFont"))
            .map(|n| n.as_str().to_owned())
            .unwrap_or_default();
        let standard = standard_font(&base_font);
        let (ascent, descent) = primary
            .as_ref()
            .map_or((standard.ascent, standard.descent), |(_, dict)| {
                vertical_metrics(dict, &standard)
            });
        let standard_first = primary.as_ref().is_none_or(|(_, dict)| !is_embedded(dict));
        let page_fonts = library.page_fonts.borrow().clone();
        let mut others: Vec<(FontSource, Dict<'a>)> = Vec::new();
        for font in fonts
            .into_iter()
            .flat_map(|fonts| embedded_fonts(fonts, name))
            .chain(embedded_fonts(&page_fonts, b""))
        {
            if others.len() >= MAX_OTHER_FONTS {
                break;
            }
            if Some(&font.0) != primary.as_ref().map(|(source, _)| source)
                && !others.iter().any(|(source, _)| *source == font.0)
            {
                others.push(font);
            }
        }
        let standard_dict = Dict::from_bytes(standard_font_dict(standard.name))
            .map(|dict| (FontSource::Standard(standard.name), dict));
        Self {
            library,
            primary,
            standard: standard_dict,
            standard_first,
            others,
            style: standard.style,
            han_script: Script::Simplified,
            capital_raise: standard.capital_raise,
            slots: Vec::new(),
            ascent,
            tallest_ascent: ascent,
            descent,
        }
    }

    fn slot(&mut self, source: FontSource) -> usize {
        if let Some(i) = self.slots.iter().position(|s| *s == source) {
            return i;
        }
        self.slots.push(source);
        self.slots.len() - 1
    }

    fn pdf_glyph(&self, font: Option<&(FontSource, Dict<'a>)>, c: char) -> Option<Glyph> {
        let (source, dict) = font?;
        self.library.glyph(source, dict, c)
    }

    fn lookup(&self, c: char) -> Option<Glyph> {
        if let Some(glyph) = self.pdf_glyph(self.primary.as_ref(), c) {
            return Some(glyph);
        }
        if self.standard_first
            && let Some(glyph) = self.pdf_glyph(self.standard.as_ref(), c)
        {
            return Some(glyph);
        }
        self.system_glyph(c)
            .or_else(|| {
                self.others
                    .iter()
                    .find_map(|font| self.pdf_glyph(Some(font), c))
            })
            .or_else(|| self.pdf_glyph(self.standard.as_ref(), c))
    }

    fn missing(&self, c: char) -> Mark {
        fonts::supplied::note_missing(self.script_of(c));
        Mark::Missing {
            width: MISSING_WIDTH,
        }
    }

    fn script_of(&self, c: char) -> Script {
        match fonts::script_of(c) {
            Some(Script::Simplified) => self.han_script,
            Some(script) => script,
            None => Script::Latin,
        }
    }

    fn system_glyph(&self, c: char) -> Option<Glyph> {
        let script = self.script_of(c);
        let (id, glyph) = fonts::candidates(script, self.style)
            .into_iter()
            .chain(fonts::candidates(Script::Other, self.style))
            .find_map(|id| Some((id, self.library.system_glyph(id, c)?)))?;
        fonts::supplied::note_use(id, script);
        Some(glyph)
    }

    fn mark(&mut self, glyph: Glyph, text: char, dx: f32, dy: f32) -> Mark {
        Mark::Glyph {
            slot: self.slot(glyph.source),
            code: glyph.code,
            text: Some(text),
            advance: glyph.advance,
            dx,
            dy,
        }
    }

    /// Splits text into clusters. Single-line text shows line breaks as spaces.
    pub(super) fn shape(&mut self, text: &str, multiline: bool) -> Option<Vec<Cluster>> {
        let chars = normalized(text, multiline);
        self.library
            .shaped
            .set(self.library.shaped.get().saturating_add(chars.len()));
        if self.library.exhausted() {
            return None;
        }
        self.han_script = han_script(&chars);
        let mut clusters: Vec<Cluster> = Vec::with_capacity(chars.len());
        let mut rest = &chars[..];
        for scripts in complex_scripts(&chars).chunk_by(PartialEq::eq) {
            let (run, after) = rest.split_at(scripts.len());
            rest = after;
            match scripts[0].and_then(|script| self.shape_complex(script, run)) {
                Some(shaped) => clusters.extend(shaped),
                None => self.shape_simple(run, &mut clusters),
            }
        }
        Some(clusters)
    }

    /// Lets a system font place and join the letters of a script that needs it.
    fn shape_complex(&mut self, script: Script, chars: &[char]) -> Option<Vec<Cluster>> {
        let (face, glyphs) = fonts::candidates(script, self.style)
            .into_iter()
            .find_map(|face| Some((face, self.library.shape(face, chars)?)))?;
        let slot = self.slot(FontSource::System(face));
        self.tallest_ascent = self.tallest_ascent.max(self.library.ascent(face));
        let mut clusters: Vec<Cluster> = glyphs
            .chunk_by(|a, b| a.char_index == b.char_index)
            .map(|glyphs| {
                let mut pen = 0.;
                let marks = glyphs
                    .iter()
                    .map(|glyph| {
                        let mark = Mark::Glyph {
                            slot,
                            code: Code::Two(glyph.id),
                            text: None,
                            advance: glyph.width,
                            dx: pen + glyph.dx,
                            dy: glyph.dy,
                        };
                        pen += glyph.advance;
                        mark
                    })
                    .collect();
                Cluster {
                    marks,
                    mirrored: None,
                    advance: pen,
                    kind: Kind::Text,
                    direction: Direction::Left,
                    joins_next: false,
                }
            })
            .collect();
        let firsts: Vec<char> = glyphs
            .chunk_by(|a, b| a.char_index == b.char_index)
            .map(|glyphs| chars[glyphs[0].char_index])
            .collect();
        for (cluster, pair) in clusters.iter_mut().zip(firsts.windows(2)) {
            cluster.joins_next = is_thai_leading_vowel(pair[0]) || is_thai_following_sign(pair[1]);
        }
        Some(clusters)
    }

    fn shape_simple(&mut self, chars: &[char], clusters: &mut Vec<Cluster>) {
        for unit in shaping::shape(chars) {
            if unit.shown == '\n' {
                clusters.push(Cluster {
                    marks: Vec::new(),
                    mirrored: None,
                    advance: 0.,
                    kind: Kind::Break,
                    direction: Direction::Neutral,
                    joins_next: false,
                });
                continue;
            }
            if is_combining(unit.shown)
                && let Some(base) = clusters.last().filter(|c| c.kind == Kind::Text)
            {
                let base_advance = base.advance;
                let mark = match self.lookup(unit.shown) {
                    Some(glyph) => {
                        let dx = if glyph.advance > 0. {
                            (base_advance - glyph.advance) / 2.
                        } else {
                            base_advance
                        };
                        self.mark(glyph, unit.shown, dx, 0.)
                    }
                    None => self.missing(unit.shown),
                };
                let base = clusters.last_mut().expect("checked above");
                if let Mark::Missing { width } = mark {
                    base.advance += width;
                }
                base.marks.push(mark);
                continue;
            }
            let cluster = self.cluster(unit);
            clusters.push(cluster);
        }
    }

    fn cluster(&mut self, unit: shaping::Unit) -> Cluster {
        let first = unit.plain[0].unwrap_or(unit.shown);
        let direction = shaping::direction(first);
        let kind = if unit.shown == ' ' {
            Kind::Space
        } else {
            Kind::Text
        };
        let cluster = |marks: Vec<Mark>, advance: f32| Cluster {
            marks,
            mirrored: None,
            advance,
            kind,
            direction,
            joins_next: false,
        };
        if let Some(glyph) = self.lookup(unit.shown) {
            let advance = glyph.advance;
            let mirrored = shaping::mirror(unit.shown).and_then(|counterpart| {
                let glyph = self.lookup(counterpart)?;
                Some(vec![self.mark(glyph, counterpart, 0., 0.)])
            });
            return Cluster {
                mirrored,
                ..cluster(vec![self.mark(glyph, unit.shown, 0., 0.)], advance)
            };
        }
        let mut plain: Vec<char> = unit.plain.iter().flatten().copied().collect();
        if plain != [unit.shown] {
            if direction == Direction::Right {
                plain.reverse();
            }
            let glyphs: Option<Vec<(Glyph, char)>> = plain
                .iter()
                .map(|&c| self.lookup(c).map(|glyph| (glyph, c)))
                .collect();
            if let Some(glyphs) = glyphs {
                let mut marks = Vec::new();
                let mut advance = 0.;
                for (glyph, c) in glyphs {
                    let width = glyph.advance;
                    marks.push(self.mark(glyph, c, advance, 0.));
                    advance += width;
                }
                return cluster(marks, advance);
            }
        }
        if kind == Kind::Space {
            return cluster(Vec::new(), SPACE_WIDTH);
        }
        if let Some((marks, advance)) = self.composed(first) {
            return cluster(marks, advance);
        }
        cluster(vec![self.missing(first)], MISSING_WIDTH)
    }

    /// A Latin letter drawn from a standard font's base letter and spacing accent.
    fn composed(&mut self, c: char) -> Option<(Vec<Mark>, f32)> {
        let &(_, base, accent) = DECOMPOSITIONS.iter().find(|(letter, _, _)| *letter == c)?;
        let above = !matches!(accent, Accent::Cedilla | Accent::Ogonek);
        let base = if above && base == 'i' {
            '\u{131}'
        } else {
            base
        };
        let base_glyph = self.pdf_glyph(self.standard.as_ref(), base)?;
        let accent_glyph = self.pdf_glyph(self.standard.as_ref(), accent.spacing())?;
        let advance = base_glyph.advance;
        let dx = match accent {
            Accent::Ogonek => advance - accent_glyph.advance,
            _ => (advance - accent_glyph.advance) / 2.,
        };
        let dy = if above && base.is_uppercase() {
            self.capital_raise
        } else {
            0.
        };
        let marks = vec![
            self.mark(base_glyph, base, 0., 0.),
            self.mark(accent_glyph, accent.spacing(), dx, dy),
        ];
        Some((marks, advance))
    }

    /// Draws clusters, each at its own x, on the baseline `y`.
    pub(super) fn draw(
        &self,
        stream: &mut AppearanceStream,
        placed: &[(&[Mark], f64)],
        y: f64,
        size: f32,
        color: &Color,
    ) {
        let scale = f64::from(size) / 1000.;
        let mut boxes = Vec::new();
        let mut current: Option<usize> = None;
        let mut run: Option<(f64, f64, f64, Vec<u8>)> = None;
        stream.content.op("BT").fill_color(color);
        let flush = |stream: &mut AppearanceStream, run: &mut Option<(f64, f64, f64, Vec<u8>)>| {
            if let Some((x, y, _, bytes)) = run.take() {
                stream.content.number(1.).number(0.).number(0.).number(1.);
                stream
                    .content
                    .number(x)
                    .number(y)
                    .op("Tm")
                    .string(&bytes)
                    .op("Tj");
            }
        };
        for &(marks, x) in placed {
            for mark in marks {
                match *mark {
                    Mark::Glyph {
                        slot,
                        code,
                        text,
                        advance,
                        dx,
                        dy,
                    } => {
                        let gx = x + f64::from(dx) * scale;
                        let gy = y + f64::from(dy) * scale;
                        if current != Some(slot) {
                            flush(stream, &mut run);
                            let name = stream.font(&self.slots[slot]);
                            stream.content.name(&name).number(f64::from(size)).op("Tf");
                            current = Some(slot);
                        }
                        if let FontSource::System(face) = self.slots[slot]
                            && let Code::Two(glyph) = code
                        {
                            stream.use_system_glyph(face, glyph, text, advance);
                        }
                        let continues = run
                            .as_ref()
                            .is_some_and(|(_, ry, end, _)| *ry == gy && (*end - gx).abs() < 1e-6);
                        if !continues {
                            flush(stream, &mut run);
                            run = Some((gx, gy, gx, Vec::new()));
                        }
                        let (_, _, end, bytes) = run.as_mut().expect("set above");
                        code.push_to(bytes);
                        *end = gx + f64::from(advance) * scale;
                    }
                    Mark::Missing { width } => boxes.push((x, f64::from(width) * scale)),
                }
            }
        }
        flush(stream, &mut run);
        stream.content.op("ET");
        if !boxes.is_empty() {
            let content = &mut stream.content;
            content
                .op("q")
                .stroke_color(color)
                .line_width(f64::from(size) * 0.05);
            for (x, width) in boxes {
                content.rect(x + width * 0.1, y, width * 0.8, f64::from(size) * 0.7);
            }
            content.op("S").op("Q");
        }
    }

    /// Draws a line of clusters in visual order, starting at `x`.
    pub(super) fn draw_line(
        &self,
        stream: &mut AppearanceStream,
        clusters: &[Cluster],
        x: f64,
        y: f64,
        size: f32,
        color: &Color,
    ) {
        let scale = f64::from(size) / 1000.;
        let directions: Vec<Direction> = clusters.iter().map(|c| c.direction).collect();
        let right_to_left = shaping::is_right_to_left(directions.iter().copied());
        let levels = shaping::levels(&directions, right_to_left);
        let mut pen = x;
        let placed: Vec<(&[Mark], f64)> = shaping::visual_order(&levels)
            .into_iter()
            .map(|i| {
                let at = pen;
                let cluster = &clusters[i];
                pen += f64::from(cluster.advance) * scale;
                let marks = match &cluster.mirrored {
                    Some(mirrored) if levels[i] % 2 == 1 => mirrored,
                    _ => &cluster.marks,
                };
                (marks.as_slice(), at)
            })
            .collect();
        self.draw(stream, &placed, y, size, color);
    }
}

/// The advance of clusters in thousandths of the font size.
pub(super) fn width(clusters: &[Cluster]) -> f32 {
    clusters.iter().map(|c| c.advance).sum()
}

/// Breaks clusters into lines no wider than `limit` thousandths of the font size, at
/// line breaks, after spaces, or inside a word that alone is too wide. Lines leave out
/// their trailing spaces. Stops at `max_lines`.
pub(super) fn wrap(clusters: &[Cluster], limit: f32, max_lines: usize) -> Vec<Range<usize>> {
    let mut sums = Vec::with_capacity(clusters.len() + 1);
    sums.push(0f32);
    for cluster in clusters {
        sums.push(sums.last().copied().unwrap_or(0.) + cluster.advance);
    }
    let span = |range: &Range<usize>| sums[range.end] - sums[range.start];
    let mut ends = Vec::with_capacity(clusters.len() + 1);
    ends.push(0);
    for (i, cluster) in clusters.iter().enumerate() {
        ends.push(if cluster.kind == Kind::Space {
            ends[i]
        } else {
            i + 1
        });
    }
    let trimmed = |start: usize, end: usize| start..ends[end].max(start);
    let mut lines = Vec::new();
    let mut paragraph = 0;
    while paragraph <= clusters.len() && lines.len() < max_lines {
        let end = clusters[paragraph..]
            .iter()
            .position(|c| c.kind == Kind::Break)
            .map_or(clusters.len(), |i| paragraph + i);
        let mut line = paragraph;
        let mut i = paragraph;
        while i < end {
            let word_end = clusters[i..end]
                .iter()
                .position(|c| c.kind == Kind::Space)
                .map_or(end, |k| i + k + 1);
            if span(&trimmed(line, word_end)) <= limit {
                i = word_end;
                continue;
            }
            if line < i {
                lines.push(trimmed(line, i));
                line = i;
            }
            for j in i..word_end {
                if j > line && span(&trimmed(line, j + 1)) > limit {
                    let next = (line + 1..=j)
                        .rev()
                        .find(|&end| !clusters[end - 1].joins_next)
                        .unwrap_or(j);
                    lines.push(trimmed(line, next));
                    line = next;
                }
            }
            if lines.len() >= max_lines {
                lines.truncate(max_lines);
                return lines;
            }
            i = word_end;
        }
        lines.push(trimmed(line, end));
        paragraph = end + 1;
    }
    lines.truncate(max_lines);
    lines
}

fn normalized(text: &str, multiline: bool) -> Vec<char> {
    let mut chars = Vec::new();
    let mut previous = '\0';
    for c in text.chars().take(MAX_CHARS) {
        match c {
            '\n' if previous == '\r' => {}
            '\r' | '\n' | '\u{2028}' | '\u{2029}' => chars.push(if multiline { '\n' } else { ' ' }),
            '\t' => chars.push(' '),
            c if c.is_control() => {}
            c => chars.push(c),
        }
        previous = c;
    }
    chars
}

/// Han characters belong to Japanese or Korean text when kana or hangul sit beside them.
fn han_script(chars: &[char]) -> Script {
    let scripts = chars.iter().filter_map(|&c| fonts::script_of(c));
    let mut han = Script::Simplified;
    for script in scripts {
        if matches!(script, Script::Japanese | Script::Korean) {
            han = script;
            break;
        }
    }
    han
}

/// The script of each character whose form or place depends on its neighbours in ways that
/// only its font describes. Zero width joiners belong to the letter before them.
fn complex_scripts(chars: &[char]) -> Vec<Option<Script>> {
    let mut previous = None;
    let scripts = chars.iter().map(|&c| {
        if !matches!(c, '\u{200C}' | '\u{200D}') {
            previous = fonts::script_of(c)
                .filter(|script| matches!(script, Script::Thai | Script::Devanagari));
        }
        previous
    });
    scripts.collect()
}

fn is_thai_leading_vowel(c: char) -> bool {
    matches!(c, '\u{E40}'..='\u{E44}')
}

fn is_thai_following_sign(c: char) -> bool {
    matches!(
        c,
        '\u{E2F}' | '\u{E30}' | '\u{E32}' | '\u{E33}' | '\u{E45}' | '\u{E46}'
    )
}

fn is_combining(c: char) -> bool {
    matches!(u32::from(c),
        0x300..=0x36F | 0x483..=0x489 | 0x591..=0x5BD | 0x5BF | 0x5C1..=0x5C2 | 0x5C4..=0x5C5
        | 0x5C7 | 0x610..=0x61A | 0x64B..=0x65F | 0x670 | 0x6D6..=0x6DC | 0x6DF..=0x6E4
        | 0x6E7..=0x6E8 | 0x6EA..=0x6ED | 0xE31 | 0xE34..=0xE3A | 0xE47..=0xE4E
        | 0x900..=0x903 | 0x93A..=0x94F | 0x951..=0x957 | 0x962..=0x963 | 0x1AB0..=0x1AFF
        | 0x1DC0..=0x1DFF | 0x20D0..=0x20FF | 0xFE20..=0xFE2F)
}

#[derive(Clone, Copy, Debug)]
enum Accent {
    Grave,
    Acute,
    Circumflex,
    Tilde,
    Macron,
    Breve,
    Dot,
    Dieresis,
    Ring,
    DoubleAcute,
    Caron,
    Cedilla,
    Ogonek,
}

impl Accent {
    /// The spacing form, which the standard fonts have.
    fn spacing(self) -> char {
        match self {
            Self::Grave => '\u{60}',
            Self::Acute => '\u{B4}',
            Self::Circumflex => '\u{2C6}',
            Self::Tilde => '\u{2DC}',
            Self::Macron => '\u{AF}',
            Self::Breve => '\u{2D8}',
            Self::Dot => '\u{2D9}',
            Self::Dieresis => '\u{A8}',
            Self::Ring => '\u{2DA}',
            Self::DoubleAcute => '\u{2DD}',
            Self::Caron => '\u{2C7}',
            Self::Cedilla => '\u{B8}',
            Self::Ogonek => '\u{2DB}',
        }
    }
}

use Accent::*;

const DECOMPOSITIONS: [(char, char, Accent); 198] = [
    ('\u{100}', 'A', Macron),
    ('\u{101}', 'a', Macron),
    ('\u{102}', 'A', Breve),
    ('\u{103}', 'a', Breve),
    ('\u{104}', 'A', Ogonek),
    ('\u{105}', 'a', Ogonek),
    ('\u{106}', 'C', Acute),
    ('\u{107}', 'c', Acute),
    ('\u{108}', 'C', Circumflex),
    ('\u{109}', 'c', Circumflex),
    ('\u{10A}', 'C', Dot),
    ('\u{10B}', 'c', Dot),
    ('\u{10C}', 'C', Caron),
    ('\u{10D}', 'c', Caron),
    ('\u{10E}', 'D', Caron),
    ('\u{10F}', 'd', Caron),
    ('\u{112}', 'E', Macron),
    ('\u{113}', 'e', Macron),
    ('\u{114}', 'E', Breve),
    ('\u{115}', 'e', Breve),
    ('\u{116}', 'E', Dot),
    ('\u{117}', 'e', Dot),
    ('\u{118}', 'E', Ogonek),
    ('\u{119}', 'e', Ogonek),
    ('\u{11A}', 'E', Caron),
    ('\u{11B}', 'e', Caron),
    ('\u{11C}', 'G', Circumflex),
    ('\u{11D}', 'g', Circumflex),
    ('\u{11E}', 'G', Breve),
    ('\u{11F}', 'g', Breve),
    ('\u{120}', 'G', Dot),
    ('\u{121}', 'g', Dot),
    ('\u{122}', 'G', Cedilla),
    ('\u{123}', 'g', Cedilla),
    ('\u{124}', 'H', Circumflex),
    ('\u{125}', 'h', Circumflex),
    ('\u{128}', 'I', Tilde),
    ('\u{129}', 'i', Tilde),
    ('\u{12A}', 'I', Macron),
    ('\u{12B}', 'i', Macron),
    ('\u{12C}', 'I', Breve),
    ('\u{12D}', 'i', Breve),
    ('\u{12E}', 'I', Ogonek),
    ('\u{12F}', 'i', Ogonek),
    ('\u{130}', 'I', Dot),
    ('\u{134}', 'J', Circumflex),
    ('\u{135}', 'j', Circumflex),
    ('\u{136}', 'K', Cedilla),
    ('\u{137}', 'k', Cedilla),
    ('\u{139}', 'L', Acute),
    ('\u{13A}', 'l', Acute),
    ('\u{13B}', 'L', Cedilla),
    ('\u{13C}', 'l', Cedilla),
    ('\u{13D}', 'L', Caron),
    ('\u{13E}', 'l', Caron),
    ('\u{143}', 'N', Acute),
    ('\u{144}', 'n', Acute),
    ('\u{145}', 'N', Cedilla),
    ('\u{146}', 'n', Cedilla),
    ('\u{147}', 'N', Caron),
    ('\u{148}', 'n', Caron),
    ('\u{14C}', 'O', Macron),
    ('\u{14D}', 'o', Macron),
    ('\u{14E}', 'O', Breve),
    ('\u{14F}', 'o', Breve),
    ('\u{150}', 'O', DoubleAcute),
    ('\u{151}', 'o', DoubleAcute),
    ('\u{154}', 'R', Acute),
    ('\u{155}', 'r', Acute),
    ('\u{156}', 'R', Cedilla),
    ('\u{157}', 'r', Cedilla),
    ('\u{158}', 'R', Caron),
    ('\u{159}', 'r', Caron),
    ('\u{15A}', 'S', Acute),
    ('\u{15B}', 's', Acute),
    ('\u{15C}', 'S', Circumflex),
    ('\u{15D}', 's', Circumflex),
    ('\u{15E}', 'S', Cedilla),
    ('\u{15F}', 's', Cedilla),
    ('\u{160}', 'S', Caron),
    ('\u{161}', 's', Caron),
    ('\u{162}', 'T', Cedilla),
    ('\u{163}', 't', Cedilla),
    ('\u{164}', 'T', Caron),
    ('\u{165}', 't', Caron),
    ('\u{168}', 'U', Tilde),
    ('\u{169}', 'u', Tilde),
    ('\u{16A}', 'U', Macron),
    ('\u{16B}', 'u', Macron),
    ('\u{16C}', 'U', Breve),
    ('\u{16D}', 'u', Breve),
    ('\u{16E}', 'U', Ring),
    ('\u{16F}', 'u', Ring),
    ('\u{170}', 'U', DoubleAcute),
    ('\u{171}', 'u', DoubleAcute),
    ('\u{172}', 'U', Ogonek),
    ('\u{173}', 'u', Ogonek),
    ('\u{174}', 'W', Circumflex),
    ('\u{175}', 'w', Circumflex),
    ('\u{176}', 'Y', Circumflex),
    ('\u{177}', 'y', Circumflex),
    ('\u{178}', 'Y', Dieresis),
    ('\u{179}', 'Z', Acute),
    ('\u{17A}', 'z', Acute),
    ('\u{17B}', 'Z', Dot),
    ('\u{17C}', 'z', Dot),
    ('\u{17D}', 'Z', Caron),
    ('\u{17E}', 'z', Caron),
    ('\u{1CD}', 'A', Caron),
    ('\u{1CE}', 'a', Caron),
    ('\u{1CF}', 'I', Caron),
    ('\u{1D0}', 'i', Caron),
    ('\u{1D1}', 'O', Caron),
    ('\u{1D2}', 'o', Caron),
    ('\u{1D3}', 'U', Caron),
    ('\u{1D4}', 'u', Caron),
    ('\u{1E6}', 'G', Caron),
    ('\u{1E7}', 'g', Caron),
    ('\u{1E8}', 'K', Caron),
    ('\u{1E9}', 'k', Caron),
    ('\u{1EA}', 'O', Ogonek),
    ('\u{1EB}', 'o', Ogonek),
    ('\u{1F0}', 'j', Caron),
    ('\u{1F4}', 'G', Acute),
    ('\u{1F5}', 'g', Acute),
    ('\u{1F8}', 'N', Grave),
    ('\u{1F9}', 'n', Grave),
    ('\u{21E}', 'H', Caron),
    ('\u{21F}', 'h', Caron),
    ('\u{226}', 'A', Dot),
    ('\u{227}', 'a', Dot),
    ('\u{228}', 'E', Cedilla),
    ('\u{229}', 'e', Cedilla),
    ('\u{22E}', 'O', Dot),
    ('\u{22F}', 'o', Dot),
    ('\u{232}', 'Y', Macron),
    ('\u{233}', 'y', Macron),
    ('\u{1E02}', 'B', Dot),
    ('\u{1E03}', 'b', Dot),
    ('\u{1E0A}', 'D', Dot),
    ('\u{1E0B}', 'd', Dot),
    ('\u{1E10}', 'D', Cedilla),
    ('\u{1E11}', 'd', Cedilla),
    ('\u{1E1E}', 'F', Dot),
    ('\u{1E1F}', 'f', Dot),
    ('\u{1E20}', 'G', Macron),
    ('\u{1E21}', 'g', Macron),
    ('\u{1E22}', 'H', Dot),
    ('\u{1E23}', 'h', Dot),
    ('\u{1E26}', 'H', Dieresis),
    ('\u{1E27}', 'h', Dieresis),
    ('\u{1E28}', 'H', Cedilla),
    ('\u{1E29}', 'h', Cedilla),
    ('\u{1E30}', 'K', Acute),
    ('\u{1E31}', 'k', Acute),
    ('\u{1E3E}', 'M', Acute),
    ('\u{1E3F}', 'm', Acute),
    ('\u{1E40}', 'M', Dot),
    ('\u{1E41}', 'm', Dot),
    ('\u{1E44}', 'N', Dot),
    ('\u{1E45}', 'n', Dot),
    ('\u{1E54}', 'P', Acute),
    ('\u{1E55}', 'p', Acute),
    ('\u{1E56}', 'P', Dot),
    ('\u{1E57}', 'p', Dot),
    ('\u{1E58}', 'R', Dot),
    ('\u{1E59}', 'r', Dot),
    ('\u{1E60}', 'S', Dot),
    ('\u{1E61}', 's', Dot),
    ('\u{1E6A}', 'T', Dot),
    ('\u{1E6B}', 't', Dot),
    ('\u{1E7C}', 'V', Tilde),
    ('\u{1E7D}', 'v', Tilde),
    ('\u{1E80}', 'W', Grave),
    ('\u{1E81}', 'w', Grave),
    ('\u{1E82}', 'W', Acute),
    ('\u{1E83}', 'w', Acute),
    ('\u{1E84}', 'W', Dieresis),
    ('\u{1E85}', 'w', Dieresis),
    ('\u{1E86}', 'W', Dot),
    ('\u{1E87}', 'w', Dot),
    ('\u{1E8A}', 'X', Dot),
    ('\u{1E8B}', 'x', Dot),
    ('\u{1E8C}', 'X', Dieresis),
    ('\u{1E8D}', 'x', Dieresis),
    ('\u{1E8E}', 'Y', Dot),
    ('\u{1E8F}', 'y', Dot),
    ('\u{1E90}', 'Z', Circumflex),
    ('\u{1E91}', 'z', Circumflex),
    ('\u{1E97}', 't', Dieresis),
    ('\u{1E98}', 'w', Ring),
    ('\u{1E99}', 'y', Ring),
    ('\u{1EBC}', 'E', Tilde),
    ('\u{1EBD}', 'e', Tilde),
    ('\u{1EF2}', 'Y', Grave),
    ('\u{1EF3}', 'y', Grave),
    ('\u{1EF8}', 'Y', Tilde),
    ('\u{1EF9}', 'y', Tilde),
];

#[cfg(test)]
mod tests;
