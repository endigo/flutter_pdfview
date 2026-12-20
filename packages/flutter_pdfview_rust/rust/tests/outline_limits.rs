//! How much memory reading an outline takes. In a file of its own, because it
//! counts every allocation of the process.

use std::alloc::{GlobalAlloc, Layout, System};
use std::ptr::null_mut;
use std::sync::atomic::{AtomicUsize, Ordering::Relaxed};

use flutter_pdfview_engine::*;

struct Counting;

static ALLOCATED: AtomicUsize = AtomicUsize::new(0);

unsafe impl GlobalAlloc for Counting {
    unsafe fn alloc(&self, layout: Layout) -> *mut u8 {
        ALLOCATED.fetch_add(layout.size(), Relaxed);
        unsafe { System.alloc(layout) }
    }

    unsafe fn dealloc(&self, ptr: *mut u8, layout: Layout) {
        unsafe { System.dealloc(ptr, layout) }
    }
}

#[global_allocator]
static ALLOCATOR: Counting = Counting;

/// The bytes allocated to read an outline with the given entries, from object 5
/// on, and the length of the result.
fn cost(entries: impl Iterator<Item = String>) -> (usize, usize) {
    let mut data = String::from("%PDF-1.7\n");
    let mut rows = String::from("0000000000 65535 f \n");
    let mut count = 1;
    for object in [
        "<< /Type /Catalog /Pages 2 0 R /Outlines 4 0 R >>",
        "<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
        "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 9 9] >>",
        "<< /First 5 0 R >>",
    ]
    .map(String::from)
    .into_iter()
    .chain(entries)
    {
        rows += &format!("{:010} 00000 n \n", data.len());
        data += &format!("{count} 0 obj\n{object}\nendobj\n");
        count += 1;
    }
    let start = data.len();
    data += &format!(
        "xref\n0 {count}\n{rows}trailer\n<< /Size {count} /Root 1 0 R >>\nstartxref\n{start}\n%%EOF\n"
    );
    unsafe {
        let doc = fpv_open(data.as_ptr(), data.len(), null_mut(), 0);
        assert!(doc > 0);
        let (mut ptr, mut len) = (null_mut(), 0);
        let before = ALLOCATED.load(Relaxed);
        assert_eq!(fpv_outline(doc, &mut ptr, &mut len), 0);
        let allocated = ALLOCATED.load(Relaxed) - before;
        fpv_free(ptr, len);
        fpv_close(doc);
        (allocated, len)
    }
}

// One test, so that nothing else allocates meanwhile.
#[test]
fn outline_work_is_bounded() {
    let siblings = |n: usize| cost((0..n).map(|i| format!("<< /Title (x) /Next {} 0 R >>", i + 6)));
    let (small, _) = siblings(2_000);
    let (large, len) = siblings(8_000);
    assert_eq!(len, 8_000 * r#"{"title":"x"},"#.len() + 1);
    assert!(
        large < small * 6,
        "{small} bytes for 2000 entries, {large} for 8000"
    );

    // Longer than all titles together may be, and three times that once decoded.
    let huge = format!("<< /Title ({}) >>", "\x1f".repeat((8 << 20) + 1));
    let (allocated, len) = cost([huge].into_iter());
    assert_eq!(len, 2);
    assert!(
        allocated < 1 << 20,
        "{allocated} bytes for a title that is left out"
    );
}
