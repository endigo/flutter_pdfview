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
mod metrics;
mod text;
mod update;

use std::collections::{HashMap, HashSet};

use hayro::hayro_syntax::Pdf;
use hayro::hayro_syntax::object::{Array, Dict, MaybeRef, Name, Object, ObjectIdentifier, Stream};

use content::Content;
use text::FontSource;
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
}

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
        }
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

struct Job {
    id: ObjectIdentifier,
    raw: Vec<u8>,
    optional_content: Option<Vec<u8>>,
    change: Change,
}

/// Returns the document with appearances added, or the document itself when none
/// were needed or they could not be added.
pub(super) fn prepare(pdf: Pdf, password: &str) -> Pdf {
    match add_appearances(&pdf, password) {
        Some(updated) => updated,
        None => pdf,
    }
}

fn add_appearances(pdf: &Pdf, password: &str) -> Option<Pdf> {
    let jobs = collect(pdf);
    if jobs.is_empty() {
        return None;
    }
    let original = pdf.data().as_ref();
    let trailer = Trailer::read(original)?;
    let mut writer = Writer {
        pdf,
        update: Update::new(original.len(), trailer.is_encrypted()),
        next_id: trailer.size.max(1),
        standard_fonts: HashMap::new(),
    };
    for job in &jobs {
        if writer.update.len() > MAX_UPDATE_BYTES {
            break;
        }
        writer.job(job)?;
    }
    let xref = writer.allocate();
    let file = writer.update.finish(original, &trailer, xref)?;
    let updated = Pdf::new_with_password(file, password).ok()?;
    (updated.pages().len() == pdf.pages().len()).then_some(updated)
}

fn collect(pdf: &Pdf) -> Vec<Job> {
    let catalog = pdf
        .xref()
        .get::<Dict<'_>>(pdf.xref().root_id())
        .unwrap_or_default();
    let form = fields::AcroForm::new(&catalog);
    let mut seen = HashSet::new();
    let mut jobs = Vec::new();
    for page in pdf.pages().iter() {
        let Some(annots) = page.raw().get::<Array<'_>>(b"Annots") else {
            continue;
        };
        for item in annots.raw_iter() {
            if seen.len() >= MAX_ANNOTATIONS {
                return jobs;
            }
            let MaybeRef::Ref(reference) = item else {
                continue;
            };
            let id = ObjectIdentifier::from(reference);
            if !seen.insert(id) {
                continue;
            }
            if let Some(annot) = pdf.xref().get::<Dict<'_>>(id)
                && let Some(job) = job(id, &annot, &form)
            {
                jobs.push(job);
            }
        }
    }
    jobs
}

fn job(id: ObjectIdentifier, annot: &Dict<'_>, form: &fields::AcroForm<'_>) -> Option<Job> {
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
    let entries = update::dict_entries(raw)?;
    let optional_content = entries
        .into_iter()
        .find(|(key, _)| has_optional_content && *key == b"OC")
        .map(|(_, value)| value.to_vec());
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
        raw: raw.to_vec(),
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

fn transformed_bbox(stream: &Stream<'_>) -> Option<[f64; 4]> {
    let [x0, y0, x1, y1] = stream.dict().get::<[f64; 4]>(b"BBox")?;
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
    bbox.iter().all(|v| v.is_finite()).then_some(bbox)
}

struct Writer<'a> {
    pdf: &'a Pdf,
    update: Update,
    next_id: u32,
    standard_fonts: HashMap<&'static str, ObjectIdentifier>,
}

fn reference(id: ObjectIdentifier) -> Vec<u8> {
    format!("{} {} R", id.obj_number, id.gen_number).into_bytes()
}

impl Writer<'_> {
    fn allocate(&mut self) -> ObjectIdentifier {
        loop {
            let id = ObjectIdentifier::new(self.next_id, 0);
            self.next_id = self.next_id.saturating_add(1);
            if self.pdf.xref().get::<Object<'_>>(id).is_none() {
                return id;
            }
        }
    }

    fn job(&mut self, job: &Job) -> Option<()> {
        let oc = job.optional_content.as_deref();
        let mut replaced: Vec<&[u8]> = vec![b"AP"];
        let mut added = b"/AP<</N ".to_vec();
        match &job.change {
            Change::Generated(appearance) => {
                match &appearance.normal {
                    Normal::Single(stream) => {
                        let id = self.stream(stream, oc);
                        added.extend_from_slice(&reference(id));
                    }
                    Normal::States(states) => {
                        added.extend_from_slice(b"<<");
                        for (state, stream) in states {
                            let id = self.stream(stream, oc);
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
                let id = self.stream(&wrapper, oc);
                added.extend_from_slice(&reference(id));
                added.extend_from_slice(b">>");
            }
        }
        let mut body = b"<<".to_vec();
        for (key, value) in update::dict_entries(&job.raw)? {
            if !replaced.contains(&key) {
                body.push(b'/');
                body.extend_from_slice(key);
                body.push(b' ');
                body.extend_from_slice(value);
            }
        }
        body.extend_from_slice(&added);
        body.extend_from_slice(b">>");
        self.update.object(job.id, &body);
        Some(())
    }

    fn standard_font(&mut self, base_font: &'static str) -> ObjectIdentifier {
        if let Some(&id) = self.standard_fonts.get(base_font) {
            return id;
        }
        let id = self.allocate();
        let encoding = if base_font == "ZapfDingbats" {
            ""
        } else {
            "/Encoding/WinAnsiEncoding"
        };
        let body = format!("<</Type/Font/Subtype/Type1/BaseFont/{base_font}{encoding}>>");
        self.update.object(id, body.as_bytes());
        self.standard_fonts.insert(base_font, id);
        id
    }

    fn stream(&mut self, stream: &AppearanceStream, oc: Option<&[u8]>) -> ObjectIdentifier {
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
                        let id = self.standard_font(base_font);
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
        let id = self.allocate();
        self.update.stream(id, &dict.0, &stream.content.0);
        id
    }
}

#[cfg(test)]
mod tests;
