use std::sync::{
    Arc, Mutex, OnceLock, PoisonError,
    atomic::{AtomicUsize, Ordering},
};

use hayro::hayro_syntax::{Pdf, page::Page};

use crate::{ERR_ARGUMENT, ERR_INTERNAL, limits, render};

// Hayro keeps each decoded page stream in a OnceLock for the PDF's lifetime.
// Rebuild the page tree over the same immutable bytes before visiting another
// new page once this much content has accumulated. In-flight calls keep their tree.
const STREAM_BUDGET: usize = 64 << 20;

pub(super) struct Document {
    active: Mutex<Arc<Parsed>>,
    password: Box<str>,
}

impl Document {
    pub fn new(pdf: Pdf, password: &str) -> Self {
        Self {
            active: Mutex::new(Arc::new(Parsed::new(pdf))),
            password: password.into(),
        }
    }

    pub fn pdf(&self) -> Arc<Pdf> {
        self.active
            .lock()
            .unwrap_or_else(PoisonError::into_inner)
            .pdf
            .clone()
    }

    pub fn for_page(&self, index: usize) -> Result<Arc<Parsed>, i32> {
        let mut active = self.active.lock().unwrap_or_else(PoisonError::into_inner);
        if active.decoded.load(Ordering::Relaxed) >= STREAM_BUDGET
            && active
                .checks
                .get(index)
                .ok_or(ERR_ARGUMENT)?
                .get()
                .is_none()
        {
            let pdf = Pdf::new_with_password(active.pdf.data().clone(), &self.password)
                .map_err(|_| ERR_INTERNAL)?;
            limits::document(&pdf)?;
            *active = Arc::new(Parsed::new(pdf));
        }
        Ok(active.clone())
    }
}

pub(super) struct Parsed {
    pub pdf: Arc<Pdf>,
    pub cache: render::Cache,
    checks: Vec<OnceLock<Result<(), i32>>>,
    decoded: AtomicUsize,
}

impl Parsed {
    fn new(pdf: Pdf) -> Self {
        Self {
            checks: (0..pdf.pages().len()).map(|_| OnceLock::new()).collect(),
            pdf: Arc::new(pdf),
            cache: render::Cache::default(),
            decoded: AtomicUsize::new(0),
        }
    }

    pub fn checked_page(&self, index: usize) -> Result<&Page<'_>, i32> {
        let page = self.pdf.pages().get(index).ok_or(ERR_ARGUMENT)?;
        (*self.checks[index].get_or_init(|| limits::content(page, &self.decoded)))?;
        Ok(page)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn rebuild_only_for_an_uncached_page_and_keep_existing_readers_alive() {
        let data =
            std::fs::read("../../flutter_pdfview/example/assets/demo-protected.pdf").unwrap();
        let doc = Document::new(Pdf::new_with_password(data, "hunter2").unwrap(), "hunter2");
        let first = doc.for_page(0).unwrap();
        let page = first.checked_page(0).unwrap();
        assert!(first.decoded.load(Ordering::Relaxed) > 0);
        first.decoded.store(STREAM_BUDGET, Ordering::Relaxed);
        assert!(Arc::ptr_eq(&first, &doc.for_page(0).unwrap()));
        let second = doc.for_page(1).unwrap();
        assert!(!Arc::ptr_eq(&first, &second));
        assert!(std::ptr::eq(
            first.pdf.data().as_ref(),
            second.pdf.data().as_ref()
        ));
        assert_eq!(
            page.page_stream(),
            second.checked_page(0).unwrap().page_stream()
        );
        second.checked_page(1).unwrap();
    }

    #[test]
    fn encrypted_widget_keeps_its_value_and_appearance_after_rebuild() {
        use hayro::hayro_syntax::object::{self, Array, Dict, Stream};

        let data = include_bytes!("../tests/fixtures/encrypted-widget.pdf");
        let input = crate::input::Input::from(data.to_vec());
        let pdf = Pdf::new_with_password(input.data, "reader").unwrap();
        let updated = input.backing.prepare(pdf, "reader").unwrap();
        assert!(updated.data().as_ref().len() > data.len());
        let doc = Document::new(updated, "reader");
        let first = doc.for_page(0).unwrap();
        first.checked_page(0).unwrap();
        first.decoded.store(STREAM_BUDGET, Ordering::Relaxed);
        let second = doc.for_page(1).unwrap();
        assert!(!Arc::ptr_eq(&first, &second));
        for parsed in [first, second] {
            let page = parsed.checked_page(0).unwrap();
            let annots = page.raw().get::<Array<'_>>(b"Annots").unwrap();
            let widget = annots.iter::<Dict<'_>>().next().unwrap();
            let value = widget.get::<object::String<'_>>(b"V").unwrap();
            assert_eq!(value.as_bytes(), b"Preserve this text");
            let ap = widget.get::<Dict<'_>>(b"AP").unwrap();
            let normal = ap.get::<Stream<'_>>(b"N").unwrap();
            assert!(
                normal
                    .decoded_data()
                    .unwrap()
                    .windows(2)
                    .any(|w| w == b"Tj")
            );
        }
    }
}
