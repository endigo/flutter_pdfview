//! Refuse documents built to exhaust time or memory.
//!
//! Hayro copes with broken and recursive input by itself. What is left are small
//! files that expand without bound, so these limits sit far above real pages.
use std::collections::HashMap;
use std::sync::atomic::{AtomicUsize, Ordering};

use hayro::hayro_syntax::{
    Filter, Pdf,
    content::UntypedIter,
    object::{Array, Dict, Name, Object, ObjectIdentifier, Stream},
    page::{Page, Resources},
};
use miniz_oxide::inflate::{decompress_to_vec_with_limit, decompress_to_vec_zlib_with_limit};

use crate::ERR_INVALID;

const MAX_PAGES: usize = 100_000;
/// Expanded size of one content stream.
const MAX_CONTENT: usize = 256 << 20;
/// Operators on a page, counting a form each time it is drawn.
const MAX_OPERATIONS: u64 = 20_000_000;
const MAX_FORM_DEPTH: usize = 64;
/// DEFLATE cannot expand further than this.
const MAX_DEFLATE_RATIO: usize = 1032;

pub(super) fn document(pdf: &Pdf) -> Result<(), i32> {
    check_pages(pdf, |_, _| {})
}

pub(super) fn check_pages<'a>(
    pdf: &'a Pdf,
    mut visit: impl FnMut(usize, &'a Page<'a>),
) -> Result<(), i32> {
    let pages = pdf.pages();
    if pages.is_empty() || pages.len() > MAX_PAGES {
        return Err(ERR_INVALID);
    }
    for (index, page) in pages.iter().enumerate() {
        let (w, h) = page.render_dimensions();
        if ![w, h].iter().all(|v| (0.001..=1_000_000.).contains(v)) {
            return Err(ERR_INVALID);
        }
        visit(index, page);
    }
    Ok(())
}

pub(super) fn content(page: &Page<'_>, decoded: &AtomicUsize) -> Result<(), i32> {
    match page.raw().get::<Object<'_>>(b"Contents") {
        Some(Object::Stream(s)) => check_size(&s)?,
        Some(Object::Array(a)) => a
            .filter_iter::<Stream<'_>>()
            .try_for_each(|s| check_size(&s))?,
        _ => {}
    }
    let stream = page.content();
    decoded.fetch_add(page.cached_content_bytes(), Ordering::Relaxed);
    let mut forms = Forms::default();
    let mut total = 0u64;
    let annots = page.raw().get::<Array<'_>>(b"Annots").unwrap_or_default();
    for annot in annots.filter_iter::<Dict<'_>>() {
        let normal =
            annot
                .get::<Dict<'_>>(b"AP")
                .and_then(|ap| match ap.get::<Object<'_>>(b"N")? {
                    Object::Stream(s) => Some(s),
                    Object::Dict(states) => states.get(annot.get::<Name<'_>>(b"AS")?),
                    _ => None,
                });
        if let Some(form) = normal {
            total = total.saturating_add(forms.form(&form, page.resources(), None, 0)?);
        }
    }
    // An operator takes at least a byte, so most pages need no count.
    let most = total.saturating_add(stream.len() as u64);
    if page.resources().x_objects.is_empty() && most <= MAX_OPERATIONS {
        return Ok(());
    }
    total = total.saturating_add(forms.operations(stream, page.resources(), None, 0)?);
    if total > MAX_OPERATIONS {
        return Err(ERR_INVALID);
    }
    Ok(())
}

/// Expands a stream only when it is large enough to exceed the limit.
fn check_size(stream: &Stream<'_>) -> Result<(), i32> {
    let raw = stream.raw_data();
    let deflated = stream.filters().contains(&Filter::FlateDecode);
    if !deflated || raw.len() <= MAX_CONTENT / MAX_DEFLATE_RATIO {
        return Ok(());
    }
    let zlib = raw[0] & 15 == 8 && u16::from_be_bytes([raw[0], raw[1]]).is_multiple_of(31);
    let result = if zlib {
        decompress_to_vec_zlib_with_limit(&raw, MAX_CONTENT)
    } else {
        decompress_to_vec_with_limit(&raw, MAX_CONTENT)
    };
    match result {
        Err(e) if e.status == miniz_oxide::inflate::TINFLStatus::HasMoreOutput => Err(ERR_INVALID),
        // Hayro recovers what it can from damaged data.
        _ => Ok(()),
    }
}

/// Counts operators, visiting each form once however often it is drawn. One without
/// resources uses those around it, so it counts again for each form that has some.
///
/// A form is `None` while it is being counted. Meeting it again then means that it
/// draws itself, which PDF forbids and which takes exponential time to draw.
#[derive(Default)]
struct Forms(HashMap<(ObjectIdentifier, Owner), Option<u64>>);

/// The form that has the resources in use, or `None` for those of the page.
type Owner = Option<ObjectIdentifier>;

impl Forms {
    fn operations(
        &mut self,
        data: &[u8],
        resources: &Resources<'_>,
        owner: Owner,
        depth: usize,
    ) -> Result<u64, i32> {
        let mut total = 0u64;
        let mut ops = UntypedIter::new(data);
        while let Some(op) = ops.next() {
            total = total.saturating_add(1);
            if &**op.operator != b"Do" {
                continue;
            }
            for operand in op.operands() {
                if let Object::Name(name) = operand
                    && let Some(stream) = resources.get_x_object(name)
                    && stream.dict().get::<Name<'_>>(b"Subtype").as_deref() == Some(b"Form")
                {
                    total =
                        total.saturating_add(self.form(&stream, resources, owner, depth + 1)?);
                    if total > MAX_OPERATIONS {
                        return Err(ERR_INVALID);
                    }
                }
            }
        }
        Ok(total)
    }

    fn form(
        &mut self,
        stream: &Stream<'_>,
        resources: &Resources<'_>,
        owner: Owner,
        depth: usize,
    ) -> Result<u64, i32> {
        if depth > MAX_FORM_DEPTH {
            return Err(ERR_INVALID);
        }
        let id = stream.obj_id();
        let own = stream.dict().get::<Dict<'_>>(b"Resources");
        let owner = if own.is_some() { Some(id) } else { owner };
        let key = (id, owner);
        if let Some(known) = self.0.get(&key) {
            return known.ok_or(ERR_INVALID);
        }
        self.0.insert(key, None);
        check_size(stream)?;
        let data = stream.decoded_data().unwrap_or_default();
        let own = own.map(Resources::new);
        let resources = own.as_ref().unwrap_or(resources);
        let total = self.operations(&data, resources, owner, depth)?;
        self.0.insert(key, Some(total));
        Ok(total)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// A page with `entries`, the `objects` from number 20 on, and in number 4 a form that
    /// draws a hundred million operators.
    fn with_multiplying_form(entries: &str, objects: &[&str]) -> Pdf {
        let mut file = format!(
            "%PDF-1.7\n1 0 obj<</Type/Catalog/Pages 2 0 R>>endobj\n\
             2 0 obj<</Type/Pages/Kids[3 0 R]/Count 1>>endobj\n\
             3 0 obj<</Type/Page/Parent 2 0 R/MediaBox[0 0 9 9]{entries}>>endobj\n",
        );
        for id in 4..12 {
            let resources = format!("/Resources<</XObject<</F {} 0 R>>>>", id + 1);
            file += &form(id, &resources, &"/F Do ".repeat(10));
        }
        file += &form(12, "", "q Q q Q ");
        for (id, object) in (20..).zip(objects) {
            file += &object.replacen("ID", &id.to_string(), 1);
        }
        file += "trailer<</Root 1 0 R>>\n%%EOF";
        Pdf::new(file.into_bytes()).unwrap()
    }

    fn form(id: impl std::fmt::Display, resources: &str, content: &str) -> String {
        format!(
            "{id} 0 obj<</Type/XObject/Subtype/Form/BBox[0 0 9 9]{resources}/Length {}>>stream\n\
             {content}\nendstream endobj\n",
            content.len()
        )
    }

    #[test]
    fn annotations_that_multiply_are_refused_on_a_page_without_objects() {
        let annots = "/Annots[<</Type/Annot/Subtype/Stamp/Rect[0 0 9 9]/AP<</N 4 0 R>>>>]";
        let pdf = with_multiplying_form(annots, &[]);
        let result = content(&pdf.pages()[0], &AtomicUsize::new(0));
        assert_eq!(result, Err(ERR_INVALID));
    }

    #[test]
    fn a_form_counts_with_the_resources_around_it() {
        // Number 22 has no resources, and draws what its caller names X.
        let uses = |x: u32| format!("/Resources<</XObject<</Shared 22 0 R/X {x} 0 R>>>>");
        let objects = [
            form("ID", &uses(12), "/Shared Do"),
            form("ID", &uses(4), "/Shared Do"),
            form("ID", "", "/X Do"),
            "ID 0 obj<</Length 12>>stream\n/A Do /B Do \nendstream endobj\n".to_owned(),
        ];
        let objects: Vec<_> = objects.iter().map(String::as_str).collect();
        for (second, expected) in [(20, Ok(())), (21, Err(ERR_INVALID))] {
            let entries =
                format!("/Contents 23 0 R/Resources<</XObject<</A 20 0 R/B {second} 0 R>>>>");
            let pdf = with_multiplying_form(&entries, &objects);
            let result = content(&pdf.pages()[0], &AtomicUsize::new(0));
            assert_eq!(result, expected);
        }
    }

    fn page_with(filter: &str, content: &[u8]) -> Pdf {
        let mut file = format!(
            "%PDF-1.7\n1 0 obj<</Type/Catalog/Pages 2 0 R>>endobj\n\
             2 0 obj<</Type/Pages/Kids[3 0 R]/Count 1>>endobj\n\
             3 0 obj<</Type/Page/Parent 2 0 R/MediaBox[0 0 9 9]/Contents 4 0 R>>endobj\n\
             4 0 obj<</Filter/{filter}/Length {}>>stream\n",
            content.len()
        )
        .into_bytes();
        file.extend_from_slice(content);
        file.extend_from_slice(b"\nendstream endobj\ntrailer<</Root 1 0 R>>\n%%EOF");
        Pdf::new(file).unwrap()
    }

    #[test]
    fn only_extra_storage_counts_toward_the_stream_budget() {
        let object = "ID 0 obj<</Length 3>>stream\nq Q\nendstream endobj\n";
        let pdf = with_multiplying_form("/Contents 20 0 R", &[object]);
        let page = &pdf.pages()[0];
        let decoded = AtomicUsize::new(0);
        content(page, &decoded).unwrap();
        assert_eq!(page.content(), b"q Q");
        assert!(
            pdf.data()
                .as_ref()
                .as_ptr_range()
                .contains(&page.content().as_ptr())
        );
        assert_eq!(decoded.load(Ordering::Relaxed), 0);

        let joined = with_multiplying_form("/Contents [20 0 R 20 0 R]", &[object]);
        let page = &joined.pages()[0];
        content(page, &decoded).unwrap();
        assert_eq!(page.content(), b"q Q q Q ");
        assert_eq!(decoded.load(Ordering::Relaxed), 8);

        let compressed = miniz_oxide::deflate::compress_to_vec_zlib(b"q Q", 1);
        let filtered = page_with("FlateDecode", &compressed);
        let page = &filtered.pages()[0];
        content(page, &decoded).unwrap();
        assert_eq!(page.content(), b"q Q");
        assert_eq!(decoded.load(Ordering::Relaxed), 11);
    }

    #[test]
    fn deflate_bomb_is_refused() {
        let compress = |len| miniz_oxide::deflate::compress_to_vec_zlib(&vec![b' '; len], 1);
        for (len, expected) in [(1 << 20, Ok(())), (MAX_CONTENT + 1, Err(ERR_INVALID))] {
            let pdf = page_with("FlateDecode", &compress(len));
            assert_eq!(content(&pdf.pages()[0], &AtomicUsize::new(0)), expected);
        }
    }

    #[test]
    fn brotli_bomb_is_not_expanded() {
        // One space more than MAX_CONTENT.
        let pdf = page_with(
            "BrotliDecode",
            include_bytes!("../tests/fixtures/spaces.br"),
        );
        assert!(pdf.pages()[0].content().is_empty());
    }
}
