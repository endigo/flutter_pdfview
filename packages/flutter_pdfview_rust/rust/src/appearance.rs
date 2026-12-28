//! Draws annotations whose appearance stream is missing, and form fields whose
//! appearance is missing or stale (PDF 1.7 §12.5.5, §12.7.3.3).
//!
//! Hayro draws only appearance streams, and its renderer is private. So the appearances
//! made here are appended to the file as an incremental update, which hayro then draws
//! in annotation order, with the page's transform, rotation, crop box and blending,
//! in every tile alike. A page without such annotations is drawn as before.

mod content;
mod fields;
mod markup;
mod shaping;
mod substitution;
mod text;
mod typeset;
mod update;

use std::collections::{BTreeMap, HashMap, HashSet};
use std::fmt::Display;

use hayro::hayro_syntax::Pdf;
use hayro::hayro_syntax::object::{Array, Dict, MaybeRef, Name, Object, ObjectIdentifier, Stream};

use content::Content;
use text::{FontSource, standard_font_dict};

use substitution::{Kind, Substitute};

use crate::fonts::{Face, FaceId};
use update::{Trailer, Update};

/// The most annotations looked at in one document.
const MAX_ANNOTATIONS: usize = 200_000;
/// The update stops growing past this size; the annotations after it stay undrawn.
const MAX_UPDATE_BYTES: usize = 64 << 20;

const HIDDEN: u32 = 1 << 1;
const NO_VIEW: u32 = 1 << 5;

/// One appearance stream: a form XObject.
struct AppearanceStream {
    bbox: [f64; 4],
    matrix: Option<[f64; 6]>,
    fonts: Vec<(Vec<u8>, FontSource)>,
    graphics_state: Option<GraphicsState>,
    xobjects: Vec<(Vec<u8>, ObjectIdentifier)>,
    content: Content,
    system_glyphs: SystemGlyphs,
}

/// Glyphs drawn from a system face, with the character and advance of each. Hayro looks up
/// the glyph of the character, if there is one, instead of drawing the glyph itself.
type FaceGlyphs = BTreeMap<u16, (Option<char>, f32)>;
type SystemGlyphs = BTreeMap<FaceId, FaceGlyphs>;

/// Opacity and blending, given to the content as the graphics state named GS0.
#[derive(Clone, Copy, PartialEq)]
struct GraphicsState {
    opacity: f32,
    multiply: bool,
}

impl AppearanceStream {
    fn new(bbox: [f64; 4]) -> Self {
        Self {
            bbox,
            matrix: None,
            fonts: Vec::new(),
            graphics_state: None,
            xobjects: Vec::new(),
            content: Content::default(),
            system_glyphs: BTreeMap::new(),
        }
    }

    fn use_system_glyph(&mut self, face: FaceId, glyph: u16, text: Option<char>, advance: f32) {
        self.system_glyphs
            .entry(face)
            .or_default()
            .insert(glyph, (text, advance));
    }

    /// Registers a font and returns its resource name.
    fn font(&mut self, source: &FontSource) -> Vec<u8> {
        if let Some((name, _)) = self.fonts.iter().find(|(_, s)| s == source) {
            return name.clone();
        }
        let name = format!("F{}", self.fonts.len()).into_bytes();
        self.fonts.push((name.clone(), source.clone()));
        name
    }

    /// Applies opacity and blending to what follows, when they differ from the defaults.
    fn set_graphics_state(&mut self, state: GraphicsState) {
        if state.opacity < 1. || state.multiply {
            self.graphics_state = Some(state);
            self.content.name(b"GS0").op("gs");
        }
    }
}

enum Normal {
    Single(AppearanceStream),
    States(Vec<(Vec<u8>, AppearanceStream)>),
}

struct Appearance {
    normal: Normal,
    /// The appearance state to set, for a button that had none.
    state: Option<Vec<u8>>,
}

enum Change {
    Generated(Appearance),
    /// Draws the existing appearance inside a form that carries the annotation's
    /// optional content, which hayro checks for forms but not for annotations.
    Wrapped(ObjectIdentifier, [f64; 4]),
}

struct Job<'a> {
    id: ObjectIdentifier,
    raw: &'a [u8],
    optional_content: Option<&'a [u8]>,
    change: Change,
}

/// Piggyback on the required page validation. Many books repeat the same
/// short font dictionary on every page. Resolve it only when it changes.
pub(super) fn prepare(pdf: &Pdf) -> Result<Option<Vec<u8>>, i32> {
    let mut candidates = Vec::new();
    let mut last_fonts = &[][..];
    crate::limits::check_pages(pdf, |index, page| {
        let resources = page.resources();
        let fonts = resources.fonts.data();
        let check_fonts = crate::fonts::can_substitute()
            && !fonts.is_empty()
            && !std::ptr::eq(fonts, last_fonts)
            && (fonts.len() > 4096 || fonts != last_fonts);
        if check_fonts {
            last_fonts = fonts;
        }
        let check_forms = crate::fonts::can_substitute() && !resources.x_objects.is_empty();
        if check_fonts || check_forms || page.raw().contains_key(b"Annots") {
            candidates.push((index, check_fonts));
        }
    })?;
    if candidates.is_empty() {
        return Ok(None);
    }
    Ok(generate(pdf, candidates, MAX_UPDATE_BYTES))
}

fn generate(pdf: &Pdf, candidates: Vec<(usize, bool)>, limit: usize) -> Option<Vec<u8>> {
    let mut writer = None;
    let mut form = None;
    let mut seen = HashSet::new();
    let mut remaining = MAX_ANNOTATIONS;
    let mut scan = substitution::Scan::new(pdf);
    'pages: for (index, check_fonts) in candidates {
        let page = &pdf.pages()[index];
        let resources = page.resources();
        if check_fonts {
            scan.fonts(&resources.fonts);
        }
        if crate::fonts::can_substitute() && !resources.x_objects.is_empty() {
            scan.xobjects(&resources.x_objects);
        }
        if remaining == 0 {
            continue;
        }
        let Some(annots) = page.raw().get::<Array<'_>>(b"Annots") else {
            continue;
        };
        let form = form.get_or_insert_with(|| {
            let catalog = pdf
                .xref()
                .get::<Dict<'_>>(pdf.xref().root_id())
                .unwrap_or_default();
            fields::AcroForm::new(&catalog)
        });
        form.library.set_page_fonts(resources.fonts.clone());
        for item in annots.raw_iter().take(remaining) {
            remaining -= 1;
            let reference = match item {
                MaybeRef::Ref(reference) => reference,
                MaybeRef::NotRef(Object::Dict(annot)) => {
                    scan.appearances(&annot);
                    continue;
                }
                _ => continue,
            };
            let id = ObjectIdentifier::from(reference);
            if !seen.insert(id) {
                continue;
            }
            let Some(annot) = pdf.xref().get::<Dict<'_>>(id) else {
                continue;
            };
            scan.appearances(&annot);
            if form.library.exhausted() {
                break 'pages;
            }
            if let Some(job) = job(id, &annot, form) {
                if writer.is_none() {
                    writer = Some(Writer::new(pdf, limit)?);
                }
                if !writer.as_mut()?.append(|writer| writer.job(&job))? {
                    return writer?.finish();
                }
            }
        }
    }
    for substitute in scan.finish() {
        if writer.is_none() {
            writer = Some(Writer::new(pdf, limit)?);
        }
        let writer = writer.as_mut()?;
        if !writer.append(|writer| writer.substitute(&substitute))? {
            break;
        }
    }
    writer?.finish()
}

fn job<'a>(id: ObjectIdentifier, annot: &Dict<'a>, form: &fields::AcroForm<'_>) -> Option<Job<'a>> {
    if annot.data().len() > 8 << 20 {
        return None;
    }
    let flags = annot.get::<u32>(b"F").unwrap_or(0);
    if flags & (HIDDEN | NO_VIEW) != 0 {
        return None;
    }
    let subtype = annot.get::<Name<'_>>(b"Subtype")?;
    let generated = if &*subtype == b"Widget" {
        fields::appearance(annot, form)
    } else if !has_normal_appearance(annot) {
        markup::appearance(&subtype, annot, form)
    } else {
        None
    };
    let has_optional_content = annot.contains_key(b"OC");
    if generated.is_none() && !has_optional_content {
        return None;
    }
    let raw = annot.data();
    let optional_content = if has_optional_content {
        update::dict_entries(raw)?
            .into_iter()
            .find(|(key, _)| Name::new(key).as_deref() == Some(b"OC"))
            .map(|(_, value)| value)
    } else {
        None
    };
    let change = match generated {
        Some(appearance) => Change::Generated(appearance),
        None => {
            optional_content.as_ref()?;
            let stream = selected_appearance(annot)?;
            Change::Wrapped(stream.obj_id(), transformed_bbox(&stream)?)
        }
    };
    Some(Job {
        id,
        raw,
        optional_content,
        change,
    })
}

/// Whether `annot` has a normal appearance stream for at least one state.
fn has_normal_appearance(annot: &Dict<'_>) -> bool {
    match annot
        .get::<Dict<'_>>(b"AP")
        .and_then(|ap| ap.get::<Object<'_>>(b"N"))
    {
        Some(Object::Stream(_)) => true,
        Some(Object::Dict(states)) => states
            .keys()
            .any(|state| states.get::<Stream<'_>>(state.as_ref()).is_some()),
        _ => false,
    }
}

/// The normal appearance that hayro draws for `annot`.
fn selected_appearance<'a>(annot: &Dict<'a>) -> Option<Stream<'a>> {
    match annot.get::<Dict<'_>>(b"AP")?.get::<Object<'_>>(b"N")? {
        Object::Stream(stream) => Some(stream),
        Object::Dict(states) => annot
            .get::<Name<'_>>(b"AS")
            .and_then(|state| states.get::<Stream<'_>>(state))
            .or_else(|| states.get::<Stream<'_>>(b"Off")),
        _ => None,
    }
}

fn coordinates(dict: &Dict<'_>, key: &[u8]) -> Option<[f64; 4]> {
    dict.get::<[f64; 4]>(key)
        .filter(|values| values.iter().all(|v| v.abs() <= 1e6))
}

fn transformed_bbox(stream: &Stream<'_>) -> Option<[f64; 4]> {
    let [x0, y0, x1, y1] = coordinates(stream.dict(), b"BBox")?;
    let [a, b, c, d, e, f] = stream
        .dict()
        .get::<[f64; 6]>(b"Matrix")
        .unwrap_or([1., 0., 0., 1., 0., 0.]);
    let corners = [(x0, y0), (x1, y0), (x0, y1), (x1, y1)]
        .map(|(x, y)| (a * x + c * y + e, b * x + d * y + f));
    let xs = corners.map(|p| p.0);
    let ys = corners.map(|p| p.1);
    let min = |v: [f64; 4]| v.into_iter().fold(f64::INFINITY, f64::min);
    let max = |v: [f64; 4]| v.into_iter().fold(f64::NEG_INFINITY, f64::max);
    let bbox = [min(xs), min(ys), max(xs), max(ys)];
    bbox.iter().all(|v| v.abs() <= 1e6).then_some(bbox)
}

struct Writer<'a> {
    pdf: &'a Pdf,
    update: Update,
    trailer: Trailer<'a>,
    next_id: u32,
    standard_fonts: HashMap<&'static str, ObjectIdentifier>,
    system_fonts: BTreeMap<FaceId, (ObjectIdentifier, FaceGlyphs)>,
    pending_glyphs: SystemGlyphs,
    budget: usize,
}

fn reference(id: ObjectIdentifier) -> Vec<u8> {
    format!("{} {} R", id.obj_number, id.gen_number).into_bytes()
}

impl<'a> Writer<'a> {
    fn new(pdf: &'a Pdf, limit: usize) -> Option<Self> {
        let original = pdf.data().as_ref();
        let trailer = Trailer::read(original)?;
        Some(Self {
            pdf,
            budget: limit.checked_sub(trailer.carried_bytes())?,
            update: Update::new(original.len(), trailer.is_encrypted()),
            next_id: trailer.size.max(1),
            trailer,
            standard_fonts: HashMap::new(),
            system_fonts: BTreeMap::new(),
            pending_glyphs: BTreeMap::new(),
        })
    }

    fn append(&mut self, write: impl FnOnce(&mut Self) -> Option<()>) -> Option<bool> {
        let checkpoint = self.update.checkpoint();
        let next = self.next_id;
        write(self)?;
        // Each face adds four objects, plus widths and UTF-16 mappings per glyph.
        let faces = self.system_fonts.len();
        let glyphs = self
            .system_fonts
            .values()
            .map(|(_, g)| g.len())
            .sum::<usize>()
            + self
                .pending_glyphs
                .values()
                .map(BTreeMap::len)
                .sum::<usize>();
        let fonts = faces * 2048 + glyphs * 80;
        if self.update.size_bound(4 * faces) + fonts > self.budget {
            self.update.rollback(checkpoint);
            self.next_id = next;
            self.standard_fonts.retain(|_, id| id.obj_number < next);
            self.system_fonts.retain(|_, (id, _)| id.obj_number < next);
            self.pending_glyphs.clear();
            return Some(false);
        }
        for (face, drawn) in std::mem::take(&mut self.pending_glyphs) {
            self.system_fonts.get_mut(&face)?.1.extend(drawn);
        }
        Some(true)
    }

    fn finish(mut self) -> Option<Vec<u8>> {
        self.system_fonts()?;
        let xref = self.allocate()?;
        self.update.finish(&self.trailer, xref)
    }

    fn allocate(&mut self) -> Option<ObjectIdentifier> {
        while self.next_id < i32::MAX as u32 {
            let id = ObjectIdentifier::new(self.next_id, 0);
            self.next_id += 1;
            if self.pdf.xref().get::<Object<'_>>(id).is_none() {
                return Some(id);
            }
        }
        None
    }

    fn job(&mut self, job: &Job<'_>) -> Option<()> {
        let oc = job.optional_content;
        let mut replaced: Vec<&[u8]> = vec![b"AP"];
        let mut added = b"/AP<</N ".to_vec();
        match &job.change {
            Change::Generated(appearance) => {
                match &appearance.normal {
                    Normal::Single(stream) => {
                        let id = self.stream(stream, oc)?;
                        added.extend_from_slice(&reference(id));
                    }
                    Normal::States(states) => {
                        added.extend_from_slice(b"<<");
                        for (state, stream) in states {
                            let id = self.stream(stream, oc)?;
                            let mut name = Content::default();
                            name.name(state);
                            added.extend_from_slice(&name.0);
                            added.extend_from_slice(&reference(id));
                        }
                        added.extend_from_slice(b">>");
                    }
                }
                added.extend_from_slice(b">>");
                if let Some(state) = &appearance.state {
                    replaced.push(b"AS");
                    let mut name = Content::default();
                    name.name(state);
                    added.extend_from_slice(b"/AS");
                    added.extend_from_slice(&name.0);
                }
            }
            Change::Wrapped(original, bbox) => {
                let mut wrapper = AppearanceStream::new(*bbox);
                wrapper.xobjects.push((b"X0".to_vec(), *original));
                wrapper.content.name(b"X0").op("Do");
                let id = self.stream(&wrapper, oc)?;
                added.extend_from_slice(&reference(id));
                added.extend_from_slice(b">>");
            }
        }
        let body = rewritten(job.raw, &replaced, &added)?;
        self.replace(job.id, job.raw, &body)
    }

    fn replace(&mut self, id: ObjectIdentifier, raw: &[u8], body: &[u8]) -> Option<()> {
        // Hayro borrows plain dictionaries from the file but object-stream
        // members from its separate decoded stream storage.
        if self.update.is_encrypted()
            && !self
                .pdf
                .data()
                .as_ref()
                .as_ptr_range()
                .contains(&raw.as_ptr())
        {
            let container = self.allocate()?;
            self.update.member(id, container, body);
        } else {
            self.update.object(id, body);
        }
        Some(())
    }

    fn substitute(&mut self, substitute: &Substitute) -> Option<()> {
        let name = substitute.face.font_name();
        let Kind::Simple {
            texts,
            widths,
            ascent,
            descent,
        } = &substitute.kind
        else {
            let raw = self.pdf.xref().get::<Dict<'_>>(substitute.id)?;
            let body = rewritten(
                raw.data(),
                &[b"BaseFont"],
                format!("/BaseFont/{name}").as_bytes(),
            )?;
            return self.replace(substitute.id, raw.data(), &body);
        };
        let (encoding, descendant, descriptor, to_unicode, glyph_map) = (
            self.allocate()?,
            self.allocate()?,
            self.allocate()?,
            self.allocate()?,
            self.allocate()?,
        );
        let type0 = format!(
            "<</Type/Font/Subtype/Type0/BaseFont/{name}/Encoding {}/DescendantFonts[{}]/ToUnicode {}>>",
            String::from_utf8_lossy(&reference(encoding)),
            String::from_utf8_lossy(&reference(descendant)),
            String::from_utf8_lossy(&reference(to_unicode)),
        );
        let mut cid_font = format!(
            "<</Type/Font/Subtype/CIDFontType2/BaseFont/{name}/FontDescriptor {}/CIDToGIDMap {}/DW 0/W[0[",
            String::from_utf8_lossy(&reference(descriptor)),
            String::from_utf8_lossy(&reference(glyph_map)),
        )
        .into_bytes();
        let mut width_list = Content::default();
        for width in widths {
            width_list.number(f64::from(*width));
        }
        cid_font.extend_from_slice(&width_list.0);
        cid_font.extend_from_slice(b"]]>>");
        self.update.object(substitute.id, type0.as_bytes());
        self.update.stream(
            encoding,
            b"/Type/CMap/CMapName/PdfViewOneByte",
            ONE_BYTE_CMAP,
        );
        self.update.object(descendant, &cid_font);
        self.update.object(
            descriptor,
            descriptor_body(&name, *ascent, *descent).as_bytes(),
        );
        // hayro finds a glyph through ToUnicode only for a single character.
        let face = Face::load(substitute.face)?;
        let mut glyphs = [0; 512];
        for (code, text) in texts {
            if let Some((glyph, _)) = text.chars().next().and_then(|c| face.glyph(c)) {
                glyphs[usize::from(*code) * 2..][..2].copy_from_slice(&glyph.to_be_bytes());
            }
        }
        self.update.stream(glyph_map, b"", &glyphs);
        let codes = texts.iter().map(|(code, text)| (u32::from(*code), text));
        self.update
            .stream(to_unicode, b"", &to_unicode_cmap(1, codes));
        Some(())
    }

    fn standard_font(&mut self, base_font: &'static str) -> Option<ObjectIdentifier> {
        if let Some(&id) = self.standard_fonts.get(base_font) {
            return Some(id);
        }
        let id = self.allocate()?;
        self.update.object(id, standard_font_dict(base_font));
        self.standard_fonts.insert(base_font, id);
        Some(id)
    }

    /// The shared font object of a system face, which collects the glyphs drawn from it.
    fn system_font(&mut self, face: FaceId, used: &SystemGlyphs) -> Option<ObjectIdentifier> {
        let id = match self.system_fonts.get(&face) {
            Some((id, _)) => *id,
            None => self.allocate()?,
        };
        self.system_fonts
            .entry(face)
            .or_insert_with(|| (id, BTreeMap::new()));
        if let Some(drawn) = used.get(&face) {
            self.pending_glyphs
                .entry(face)
                .or_default()
                .extend(drawn.iter().map(|(&glyph, &value)| (glyph, value)));
        }
        Some(id)
    }

    /// Writes the system faces as composite fonts that name, but do not embed, the face.
    /// Glyph ids are their codes; the font resolver finds the face by its name.
    fn system_fonts(&mut self) -> Option<()> {
        for (face, (id, glyphs)) in std::mem::take(&mut self.system_fonts) {
            let name = face.font_name();
            let (descendant, descriptor, to_unicode) =
                (self.allocate()?, self.allocate()?, self.allocate()?);
            let (ascent, descent) = Face::load(face)
                .map(|f| f.vertical_metrics())
                .map_or((800., -200.), |m| (m.ascent, m.descent));
            let mut widths = Content::default();
            for (glyph, (_, advance)) in &glyphs {
                widths.number(f64::from(*glyph)).raw(b"[");
                widths.number(f64::from(*advance)).raw(b"]");
            }
            let system_info = if self.update.is_encrypted() {
                ""
            } else {
                "/CIDSystemInfo<</Registry(Adobe)/Ordering(Identity)/Supplement 0>>"
            };
            let type0 = format!(
                "<</Type/Font/Subtype/Type0/BaseFont/{name}/Encoding/Identity-H/DescendantFonts[{}]/ToUnicode {}>>",
                String::from_utf8_lossy(&reference(descendant)),
                String::from_utf8_lossy(&reference(to_unicode)),
            );
            let mut cid_font = format!(
                "<</Type/Font/Subtype/CIDFontType2/BaseFont/{name}{system_info}/FontDescriptor {}/DW 1000/CIDToGIDMap/Identity/W[",
                String::from_utf8_lossy(&reference(descriptor)),
            )
            .into_bytes();
            cid_font.extend_from_slice(&widths.0);
            cid_font.extend_from_slice(b"]>>");
            let font_descriptor = descriptor_body(&name, ascent, descent);
            self.update.object(id, type0.as_bytes());
            self.update.object(descendant, &cid_font);
            self.update.object(descriptor, font_descriptor.as_bytes());
            let codes = glyphs
                .iter()
                .filter_map(|(&glyph, &(c, _))| Some((u32::from(glyph), c?)));
            self.update
                .stream(to_unicode, b"", &to_unicode_cmap(2, codes));
        }
        Some(())
    }

    fn stream(&mut self, stream: &AppearanceStream, oc: Option<&[u8]>) -> Option<ObjectIdentifier> {
        let mut dict = Content::default();
        dict.raw(b"/Type/XObject/Subtype/Form/BBox[");
        for value in stream.bbox {
            dict.number(value);
        }
        dict.raw(b"]");
        if let Some(matrix) = stream.matrix {
            dict.raw(b"/Matrix[");
            for value in matrix {
                dict.number(value);
            }
            dict.raw(b"]");
        }
        dict.raw(b"/Resources<<");
        if !stream.fonts.is_empty() {
            dict.raw(b"/Font<<");
            for (name, source) in &stream.fonts {
                dict.name(name);
                match source {
                    FontSource::Existing(id) => dict.raw(&reference(*id)),
                    FontSource::Direct(raw) => dict.raw(raw),
                    FontSource::Standard(base_font) => {
                        let id = self.standard_font(base_font)?;
                        dict.raw(&reference(id))
                    }
                    FontSource::System(face) => {
                        let id = self.system_font(*face, &stream.system_glyphs)?;
                        dict.raw(&reference(id))
                    }
                };
            }
            dict.raw(b">>");
        }
        if let Some(state) = stream.graphics_state {
            dict.raw(b"/ExtGState<</GS0<<");
            dict.raw(b"/CA").number(f64::from(state.opacity));
            dict.raw(b"/ca").number(f64::from(state.opacity));
            if state.multiply {
                dict.raw(b"/BM/Multiply");
            }
            dict.raw(b">>>>");
        }
        if !stream.xobjects.is_empty() {
            dict.raw(b"/XObject<<");
            for (name, id) in &stream.xobjects {
                dict.name(name).raw(&reference(*id));
            }
            dict.raw(b">>");
        }
        dict.raw(b">>");
        if let Some(oc) = oc {
            dict.raw(b"/OC").raw(oc);
        }
        let id = self.allocate()?;
        self.update.stream(id, &dict.0, &stream.content.0);
        Some(id)
    }
}

/// A dictionary without the entries in `replaced`, and with `added` at its end.
fn rewritten(raw: &[u8], replaced: &[&[u8]], added: &[u8]) -> Option<Vec<u8>> {
    let mut body = b"<<".to_vec();
    for (key, value) in update::dict_entries(raw)? {
        if !replaced.contains(&Name::new(key)?.as_ref()) {
            body.push(b'/');
            body.extend_from_slice(key);
            body.push(b' ');
            body.extend_from_slice(value);
        }
    }
    body.extend_from_slice(added);
    body.extend_from_slice(b">>");
    Some(body)
}

fn descriptor_body(name: &str, ascent: f32, descent: f32) -> String {
    format!(
        "<</Type/FontDescriptor/FontName/{name}/Flags 32/FontBBox[-1000 -1000 2000 2000]/ItalicAngle 0/Ascent {ascent:.0}/Descent {descent:.0}/CapHeight {ascent:.0}/StemV 80>>"
    )
}

/// An encoding whose one-byte codes are their own CIDs.
const ONE_BYTE_CMAP: &[u8] = b"/CIDInit/ProcSet findresource begin 12 dict begin begincmap\n/CMapName/PdfViewOneByte def/CMapType 1 def\n1 begincodespacerange <00><FF> endcodespacerange\n1 begincidrange <00><FF> 0 endcidrange\nendcmap CMapName currentdict/CMap defineresource pop end end\n";

/// A ToUnicode CMap from codes of `code_bytes` bytes to the characters they show.
fn to_unicode_cmap<T: Display>(
    code_bytes: usize,
    codes: impl Iterator<Item = (u32, T)>,
) -> Vec<u8> {
    let digits = code_bytes * 2;
    let (first, last) = if code_bytes == 1 {
        ("00", "FF")
    } else {
        ("0000", "FFFF")
    };
    let mut cmap = format!(
        "/CIDInit/ProcSet findresource begin 12 dict begin begincmap\n/CIDSystemInfo<</Registry(Adobe)/Ordering(UCS)/Supplement 0>>def\n/CMapName/Adobe-Identity-UCS def/CMapType 2 def\n1 begincodespacerange <{first}><{last}> endcodespacerange\n",
    );
    let entries: Vec<(u32, T)> = codes.collect();
    for chunk in entries.chunks(100) {
        cmap.push_str(&format!("{} beginbfchar\n", chunk.len()));
        for (code, text) in chunk {
            let hex: String = text
                .to_string()
                .encode_utf16()
                .map(|unit| format!("{unit:04X}"))
                .collect();
            cmap.push_str(&format!("<{code:0digits$X}><{hex}>\n"));
        }
        cmap.push_str("endbfchar\n");
    }
    cmap.push_str("endcmap CMapName currentdict/CMap defineresource pop end end\n");
    cmap.into_bytes()
}

#[cfg(test)]
mod tests;
