use std::sync::{
    Arc, Mutex, OnceLock, PoisonError,
    atomic::{AtomicU32, AtomicUsize, Ordering},
};

use hayro::hayro_syntax::{Pdf, PdfData, page::Page};

use crate::input::{Backing, Prepared, prefix};
use crate::{ERR_ARGUMENT, ERR_INTERNAL, fonts::supplied, limits, render};

// Hayro keeps each decoded page stream in a OnceLock for the PDF's lifetime.
// Rebuild the page tree over the same immutable bytes before visiting another
// new page once this much content has accumulated. In-flight calls keep their tree.
const STREAM_BUDGET: usize = 64 << 20;

/// Larger documents keep the form fields that they opened with, instead of being copied.
const MAX_COPY: usize = 128 << 20;

// Cached pages and outlines can be returned without Hayro consulting the
// backing bytes again. Check the backing on entry and before returning even
// those results. The C ABI's guard turns an invalidated read into ERR_FILE.
pub(super) struct Read<T> {
    value: T,
    data: PdfData,
}

impl<T> Read<T> {
    fn new(value: T, data: &PdfData) -> Self {
        Self {
            value,
            data: data.clone(),
        }
    }
}

fn validate(data: &PdfData) {
    if data.as_ref().is_empty() {
        // Revocation can happen inside an infallible query. Only builds
        // with an unwinding ABI guard enable revocable mappings.
        std::panic::resume_unwind(Box::new(crate::ERR_FILE));
    }
}

impl<T> std::ops::Deref for Read<T> {
    type Target = T;

    fn deref(&self) -> &T {
        &self.value
    }
}

impl<T> Drop for Read<T> {
    fn drop(&mut self) {
        if !std::thread::panicking() {
            validate(&self.data);
        }
    }
}

pub(super) struct Document {
    active: Mutex<Arc<Parsed>>,
    password: Box<str>,
    original: usize,
    missing: AtomicU32,
}

impl Document {
    pub fn new(prepared: Prepared, password: &str) -> Self {
        Self {
            active: Mutex::new(Arc::new(Parsed::new(prepared.pdf))),
            password: password.into(),
            original: prepared.original,
            missing: AtomicU32::new(prepared.missing),
        }
    }

    /// The scripts that it has text in, that the app offers a font for and that have none.
    pub fn missing_fonts(&self) -> u32 {
        self.missing.load(Ordering::Relaxed) & supplied::offered()
    }

    /// Draws with the fonts that there are now. If that fails, the document stays as it is.
    pub fn refresh_fonts(&self) -> Result<(), i32> {
        let current = self.pdf();
        let data = current.data();
        let parse = |data| Pdf::new_with_password(data, &self.password).map_err(|_| ERR_INTERNAL);
        let pdf = if self.original > MAX_COPY {
            parse(data.clone())?
        } else {
            let original = parse(prefix(data.clone(), self.original))?;
            let prepared = Backing::Shared(data.clone()).prepare(original, &self.password)?;
            self.missing.store(prepared.missing, Ordering::Relaxed);
            prepared.pdf
        };
        if pdf.pages().len() != current.pages().len() {
            return Err(ERR_INTERNAL);
        }
        let refreshed = Arc::new(Parsed::new(pdf));
        let mut active = self.active.lock().unwrap_or_else(PoisonError::into_inner);
        let previous = std::mem::replace(&mut *active, refreshed);
        drop(active);
        drop(previous);
        Ok(())
    }

    pub fn trim(&self) {
        let parsed = self
            .active
            .lock()
            .unwrap_or_else(PoisonError::into_inner)
            .clone();
        parsed.cache.trim();
    }

    pub fn pdf(&self) -> Read<Arc<Pdf>> {
        let pdf = self
            .active
            .lock()
            .unwrap_or_else(PoisonError::into_inner)
            .pdf
            .clone();
        validate(pdf.data());
        Read::new(pdf.clone(), pdf.data())
    }

    pub fn for_page(&self, index: usize) -> Result<Read<Arc<Parsed>>, i32> {
        let mut active = self.active.lock().unwrap_or_else(PoisonError::into_inner);
        if active.pdf.data().as_ref().is_empty() {
            return Err(crate::ERR_FILE);
        }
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
        Ok(Read::new(active.clone(), active.pdf.data()))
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

#[cfg(all(test, target_os = "linux"))]
impl Document {
    pub(crate) fn during_first_page_check<T>(
        &self,
        start: impl FnOnce() -> T,
        detach: impl FnOnce(),
    ) -> T {
        let parsed = self.active.lock().unwrap().clone();
        let mut task = None;
        let _ = parsed.checks[0].get_or_init(|| {
            let readers = Arc::strong_count(&parsed);
            task = Some(start());
            let deadline = std::time::Instant::now() + std::time::Duration::from_secs(5);
            while Arc::strong_count(&parsed) == readers {
                assert!(std::time::Instant::now() < deadline);
                std::thread::yield_now();
            }
            detach();
            Ok(())
        });
        task.unwrap()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn rebuild_only_for_an_uncached_page_and_keep_existing_readers_alive() {
        let data =
            std::fs::read("../../flutter_pdfview/example/assets/demo-protected.pdf").unwrap();
        let prepared = Prepared {
            original: data.len(),
            pdf: Pdf::new_with_password(data, "hunter2").unwrap(),
            missing: 0,
        };
        let doc = Document::new(prepared, "hunter2");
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
        assert!(updated.pdf.data().as_ref().len() > data.len());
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
