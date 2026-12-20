use std::collections::{HashMap, HashSet};
use std::sync::OnceLock;

use hayro::hayro_interpret::{RectExt, TransformExt};
use hayro::hayro_syntax::{
    Pdf,
    object::{self, Array, Dict, MaybeRef, Name, Object, ObjectIdentifier},
};
use hayro::kurbo::{Point, Rect};
use serde::Serialize;

use crate::{ERR_ARGUMENT, ERR_INTERNAL};

const MAX_ANNOTATIONS: usize = 100_000;

#[derive(Serialize)]
#[serde(untagged)]
enum Link {
    Uri {
        rect: [f32; 4],
        uri: String,
    },
    GoTo {
        rect: [f32; 4],
        page: usize,
        #[serde(skip_serializing_if = "Option::is_none")]
        target: Option<[f32; 2]>,
    },
}

/// Where a link or an outline entry leads.
pub(super) enum Target {
    Uri(String),
    GoTo {
        page: usize,
        point: Option<[f32; 2]>,
    },
}

type NameTree<'a> = HashMap<Vec<u8>, MaybeRef<Object<'a>>>;

pub(super) struct Destinations<'a> {
    pdf: &'a Pdf,
    pages: HashMap<ObjectIdentifier, usize>,
    pub(super) catalog: Dict<'a>,
    names: OnceLock<NameTree<'a>>,
}

impl<'a> Destinations<'a> {
    pub(super) fn new(pdf: &'a Pdf) -> Self {
        let pages = pdf
            .pages()
            .iter()
            .enumerate()
            .filter_map(|(i, p)| Some((p.raw().obj_id()?, i)))
            .collect();
        let catalog = pdf.xref().get(pdf.xref().root_id()).unwrap_or_default();
        Self {
            pdf,
            pages,
            catalog,
            names: OnceLock::new(),
        }
    }

    fn name_tree(&self) -> NameTree<'a> {
        let mut names = HashMap::new();
        let root = self
            .catalog
            .get::<Dict<'_>>(b"Names")
            .and_then(|d| d.get::<Dict<'_>>(b"Dests"));
        let mut stack: Vec<_> = root.into_iter().collect();
        let mut seen = HashSet::new();
        let mut ids = HashSet::new();
        let mut remaining = 100_000usize;
        let mut bytes = 8 << 20;
        while let Some(node) = stack.pop() {
            // Direct children can share an object id with their parent.
            if !seen.insert(node.data().as_ptr()) {
                continue;
            }
            if let Some(entries) = node.get::<Array<'_>>(b"Names") {
                let mut pairs = entries.raw_iter();
                while let (Some(key), Some(value)) = (pairs.next(), pairs.next()) {
                    if remaining == 0 {
                        return names;
                    }
                    remaining -= 1;
                    if let Some(Object::String(key)) = self.object(key) {
                        if key.len() > bytes {
                            return names;
                        }
                        bytes -= key.len();
                        names.insert(key.to_vec(), value);
                    }
                }
            }
            if let Some(kids) = node.get::<Array<'_>>(b"Kids") {
                for kid in kids.raw_iter() {
                    if remaining == 0 {
                        return names;
                    }
                    remaining -= 1;
                    // Deduplicate indirect children before parsing their dictionaries.
                    if kid.as_obj_ref().is_some_and(|id| !ids.insert(id)) {
                        continue;
                    }
                    if let Some(Object::Dict(child)) = self.object(kid) {
                        stack.push(child);
                    }
                }
            }
        }
        names
    }

    /// Resolves `raw` without a trace of where it was found.
    pub(super) fn object(&self, raw: MaybeRef<Object<'a>>) -> Option<Object<'a>> {
        match raw {
            MaybeRef::Ref(id) => self.pdf.xref().get(id.into()),
            MaybeRef::NotRef(o) => Some(o),
        }
    }

    fn named(&self, key: &[u8], string: bool) -> Option<Object<'a>> {
        let legacy = || self.catalog.get::<Dict<'_>>(b"Dests")?.get(key);
        let tree = || match self.names.get_or_init(|| self.name_tree()).get(key)? {
            MaybeRef::Ref(id) => self.pdf.xref().get((*id).into()),
            MaybeRef::NotRef(o) => Some(o.clone()),
        };
        if string {
            tree().or_else(legacy)
        } else {
            legacy().or_else(tree)
        }
    }

    fn resolve(&self, mut dest: Object<'a>) -> Option<Array<'a>> {
        // Also bound chains of aliases and self-referential /D dictionaries.
        for _ in 0..16 {
            dest = match dest {
                Object::Array(array) => return Some(array),
                Object::Dict(d) => d.get(b"D")?,
                Object::String(key) => self.named(&key, true)?,
                Object::Name(key) => self.named(&key, false)?,
                _ => return None,
            };
        }
        None
    }

    /// Follows the action or destination of `source`.
    pub(super) fn target(&self, source: &Dict<'a>) -> Option<Target> {
        let dest = if let Some(action) = source.get::<Dict<'_>>(b"A") {
            match &*action.get::<Name<'_>>(b"S")? {
                b"URI" => {
                    let value = action.get::<object::String<'_>>(b"URI")?;
                    if value.is_empty() || value.len() > 65536 {
                        return None;
                    }
                    let uri = if let Some(bytes) = value.strip_prefix(&[0xfe, 0xff]) {
                        let units = bytes
                            .as_chunks::<2>()
                            .0
                            .iter()
                            .map(|b| u16::from_be_bytes([b[0], b[1]]))
                            .collect::<Vec<_>>();
                        String::from_utf16(&units).ok()?
                    } else {
                        std::str::from_utf8(&value).ok()?.to_owned()
                    };
                    return Some(Target::Uri(uri));
                }
                b"GoTo" => action.get(b"D")?,
                _ => return None,
            }
        } else {
            source.get(b"Dest")?
        };
        let array = self.resolve(dest)?;
        let mut raw = array.raw_iter();
        let page = match raw.next()? {
            MaybeRef::Ref(id) => *self.pages.get(&id.into())?,
            MaybeRef::NotRef(index) => usize::try_from(index.into_i32()?).ok()?,
        };
        let target_page = self.pdf.pages().get(page)?;
        let crop = target_page.intersected_crop_box();
        // Resolving the page dictionary here would discard same-page links
        // when Hayro detects the back-reference to its containing page.
        let mut items = raw.map_while(|item| self.object(item));
        let mode = items.next()?.into_name()?;
        let mut number = || items.next()?.into_number().map(|n| n.as_f64());
        let transform = target_page.initial_transform(true).to_kurbo();
        let point = match &*mode {
            b"XYZ" => match (number(), number()) {
                (None, None) => None,
                (x, y) => Some(transform * Point::new(x.unwrap_or(crop.x0), y.unwrap_or(crop.y1))),
            },
            b"FitH" | b"FitBH" => number().map(|y| transform * Point::new(crop.x0, y)),
            b"FitV" | b"FitBV" => number().map(|x| transform * Point::new(x, crop.y1)),
            b"FitR" => {
                let rect = Rect::new(number()?, number()?, number()?, number()?);
                Some(transform.transform_rect_bbox(rect).origin())
            }
            b"Fit" | b"FitB" => None,
            _ => return None,
        };
        let point = point.and_then(|p| {
            (p.x.abs() <= 1e8 && p.y.abs() <= 1e8).then_some([p.x as f32, p.y as f32])
        });
        Some(Target::GoTo { page, point })
    }
}

pub(super) fn extract(pdf: &Pdf, index: usize) -> Result<Vec<u8>, i32> {
    let page = pdf.pages().get(index).ok_or(ERR_ARGUMENT)?;
    let Some(annots) = page.raw().get::<Array<'_>>(b"Annots") else {
        return Ok(b"[]".to_vec());
    };
    let transform = page.initial_transform(true).to_kurbo();
    let (w, h) = page.render_dimensions();
    let bounds = Rect::new(0., 0., w as f64, h as f64);
    let destinations = Destinations::new(pdf);
    let mut links = Vec::new();
    let mut uri_bytes = 0;
    for annot in annots.filter_iter::<Dict<'_>>().take(MAX_ANNOTATIONS) {
        if annot.get::<Name<'_>>(b"Subtype").as_deref() != Some(b"Link")
            || annot.get::<u32>(b"F").unwrap_or(0) & (2 | 32) != 0
        {
            continue;
        }
        let Some(rect) = annot.get::<object::Rect>(b"Rect") else {
            continue;
        };
        let r = transform.transform_rect_bbox(rect.to_kurbo());
        if !r.is_finite() {
            continue;
        }
        let r = r.intersect(bounds);
        if r.width() > 0.
            && r.height() > 0.
            && let Some(target) = destinations.target(&annot)
        {
            let rect = [r.x0 as f32, r.y0 as f32, r.x1 as f32, r.y1 as f32];
            links.push(match target {
                Target::Uri(uri) => {
                    uri_bytes += uri.len();
                    if uri_bytes > 4 << 20 {
                        break;
                    }
                    Link::Uri { rect, uri }
                }
                Target::GoTo { page, point } => Link::GoTo {
                    rect,
                    page,
                    target: point,
                },
            });
        }
    }
    serde_json::to_vec(&links).map_err(|_| ERR_INTERNAL)
}
