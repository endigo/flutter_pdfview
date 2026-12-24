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
    let stream = page.page_stream().unwrap_or_default();
    decoded.fetch_add(stream.len(), Ordering::Relaxed);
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
            total = total.saturating_add(forms.form(&form, page.resources(), 0)?);
        }
    }
    // An operator takes at least a byte, so most pages need no count.
    let most = total.saturating_add(stream.len() as u64);
    if page.resources().x_objects.is_empty() && most <= MAX_OPERATIONS {
        return Ok(());
    }
    total = total.saturating_add(forms.operations(stream, page.resources(), 0)?);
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

/// Counts operators, visiting each form once however often it is drawn.
///
/// A form is `None` while it is being counted. Meeting it again then means that it
/// draws itself, which PDF forbids and which takes exponential time to draw.
#[derive(Default)]
struct Forms(HashMap<ObjectIdentifier, Option<u64>>);

impl Forms {
    fn operations(
        &mut self,
        data: &[u8],
        resources: &Resources<'_>,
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
                    total = total.saturating_add(self.form(&stream, resources, depth + 1)?);
                }
            }
        }
        Ok(total)
    }

    fn form(
        &mut self,
        stream: &Stream<'_>,
        resources: &Resources<'_>,
        depth: usize,
    ) -> Result<u64, i32> {
        if depth > MAX_FORM_DEPTH {
            return Err(ERR_INVALID);
        }
        let id = stream.obj_id();
        if let Some(known) = self.0.get(&id) {
            return known.ok_or(ERR_INVALID);
        }
        self.0.insert(id, None);
        check_size(stream)?;
        let data = stream.decoded_data().unwrap_or_default();
        let local = stream.dict().get(b"Resources").map(Resources::new);
        let total = self.operations(&data, local.as_ref().unwrap_or(resources), depth)?;
        self.0.insert(id, Some(total));
        Ok(total)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn annotations_that_multiply_are_refused_on_a_page_without_objects() {
        let mut file = String::from(
            "%PDF-1.7\n1 0 obj<</Type/Catalog/Pages 2 0 R>>endobj\n\
             2 0 obj<</Type/Pages/Kids[3 0 R]/Count 1>>endobj\n\
             3 0 obj<</Type/Page/Parent 2 0 R/MediaBox[0 0 9 9]/Annots[<</Type/Annot\
             /Subtype/Stamp/Rect[0 0 9 9]/AP<</N 4 0 R>>>>]>>endobj\n",
        );
        for id in 4..12 {
            let uses = "/F Do ".repeat(10);
            file += &format!(
                "{id} 0 obj<</Type/XObject/Subtype/Form/BBox[0 0 9 9]/Resources<</XObject\
                 <</F {} 0 R>>>>/Length {}>>stream\n{uses}\nendstream endobj\n",
                id + 1,
                uses.len()
            );
        }
        file += "12 0 obj<</Type/XObject/Subtype/Form/BBox[0 0 9 9]/Length 8>>stream\n\
                 q Q q Q \nendstream endobj\ntrailer<</Root 1 0 R>>\n%%EOF";
        let pdf = Pdf::new(file.into_bytes()).unwrap();
        let result = content(&pdf.pages()[0], &AtomicUsize::new(0));
        assert_eq!(result, Err(ERR_INVALID));
    }

    fn page_with(content: &[u8]) -> Pdf {
        let mut file = format!(
            "%PDF-1.7\n1 0 obj<</Type/Catalog/Pages 2 0 R>>endobj\n\
             2 0 obj<</Type/Pages/Kids[3 0 R]/Count 1>>endobj\n\
             3 0 obj<</Type/Page/Parent 2 0 R/MediaBox[0 0 9 9]/Contents 4 0 R>>endobj\n\
             4 0 obj<</Filter/FlateDecode/Length {}>>stream\n",
            content.len()
        )
        .into_bytes();
        file.extend_from_slice(content);
        file.extend_from_slice(b"\nendstream endobj\ntrailer<</Root 1 0 R>>\n%%EOF");
        Pdf::new(file).unwrap()
    }

    #[test]
    fn deflate_bomb_is_refused() {
        let compress = |len| miniz_oxide::deflate::compress_to_vec_zlib(&vec![b' '; len], 1);
        for (len, expected) in [(1 << 20, Ok(())), (MAX_CONTENT + 1, Err(ERR_INVALID))] {
            let pdf = page_with(&compress(len));
            assert_eq!(content(&pdf.pages()[0], &AtomicUsize::new(0)), expected);
        }
    }
}
