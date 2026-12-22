//! C ABI over hayro. See `include/flutter_pdfview_engine.h` for the contract.

mod limits;
mod links;
mod outline;
mod render;
mod text;

use std::collections::{BTreeMap, HashMap};
use std::panic::{AssertUnwindSafe, catch_unwind};
use std::sync::{Arc, LazyLock, Mutex, OnceLock, PoisonError};

use hayro::hayro_syntax::{DecryptionError, LoadPdfError, Pdf, PdfData, page::Page};

const ERR_INVALID: i32 = -1;
const ERR_PASSWORD_MISSING: i32 = -2;
const ERR_PASSWORD_INCORRECT: i32 = -3;
const ERR_UNSUPPORTED_ENCRYPTION: i32 = -4;
const ERR_ARGUMENT: i32 = -5;
const ERR_TOO_LARGE: i32 = -6;
const ERR_FILE: i32 = -7;
const ERR_INTERNAL: i32 = -100;
const MAX_BYTES: usize = if cfg!(target_pointer_width = "32") {
    512 << 20
} else {
    1024 << 20
};

struct Document {
    pdf: Arc<Pdf>,
    checks: Vec<OnceLock<Result<(), i32>>>,
    cache: render::Cache,
}

impl Document {
    fn checked_page(&self, index: usize) -> Result<&Page<'_>, i32> {
        let page = self.pdf.pages().get(index).ok_or(ERR_ARGUMENT)?;
        (*self.checks[index].get_or_init(|| limits::content(page)))?;
        Ok(page)
    }
}

#[derive(Default)]
struct Registry {
    next: i32,
    docs: HashMap<i32, Arc<Document>>,
}

static REGISTRY: LazyLock<Mutex<Registry>> = LazyLock::new(Mutex::default);

fn registry() -> std::sync::MutexGuard<'static, Registry> {
    REGISTRY.lock().unwrap_or_else(PoisonError::into_inner)
}

fn document(doc: i32) -> Result<Arc<Document>, i32> {
    registry().docs.get(&doc).cloned().ok_or(ERR_ARGUMENT)
}

fn guard(run: impl FnOnce() -> Result<i32, i32>) -> i32 {
    match catch_unwind(AssertUnwindSafe(run)) {
        Ok(Ok(value)) | Ok(Err(value)) => value,
        Err(_) => ERR_INTERNAL,
    }
}

fn valid<T>(ptr: *const T, count: usize) -> bool {
    let Some(len) = count.checked_mul(size_of::<T>()) else {
        return false;
    };
    let Some(end) = ptr.addr().checked_add(len) else {
        return false;
    };
    if ptr.is_null() || !ptr.is_aligned() || len > isize::MAX as usize {
        return false;
    }
    #[cfg(target_arch = "wasm32")]
    if end > core::arch::wasm32::memory_size(0).saturating_mul(65536) {
        return false;
    }
    // The caller owns external buffers. We can also check the extent of
    // buffers allocated here, including interior pointers into a wasm slab.
    let buffers = BUFFERS.lock().unwrap_or_else(PoisonError::into_inner);
    if let Some((&base, bytes)) = buffers.range(..=ptr.addr()).next_back()
        && ptr.addr() - base < bytes.len()
    {
        return end - base <= bytes.len();
    }
    true
}

#[unsafe(no_mangle)]
pub extern "C" fn fpv_abi_version() -> u32 {
    3
}

// Keep ownership until a matching free. Never reconstruct a Vec from caller data.
type Buffers = BTreeMap<usize, Arc<Vec<u8>>>;
static BUFFERS: LazyLock<Mutex<Buffers>> = LazyLock::new(Mutex::default);

fn share(mut bytes: Vec<u8>) -> *mut u8 {
    let ptr = bytes.as_mut_ptr();
    BUFFERS
        .lock()
        .unwrap_or_else(PoisonError::into_inner)
        .insert(ptr.addr(), Arc::new(bytes));
    ptr
}

#[unsafe(no_mangle)]
pub extern "C" fn fpv_alloc(len: usize) -> *mut u8 {
    catch_unwind(|| {
        let mut bytes = Vec::new();
        if len == 0 || len > MAX_BYTES || bytes.try_reserve_exact(len).is_err() {
            return std::ptr::null_mut();
        }
        bytes.resize(len, 0);
        share(bytes)
    })
    .unwrap_or(std::ptr::null_mut())
}

/// # Safety
/// Do not access the buffer during or after free.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn fpv_free(ptr: *mut u8, len: usize) {
    guard(|| {
        let mut buffers = BUFFERS.lock().unwrap_or_else(PoisonError::into_inner);
        if buffers.get(&ptr.addr()).is_some_and(|b| b.len() == len) {
            buffers.remove(&ptr.addr());
        }
        Ok(0)
    });
}

/// # Safety
/// `data` and `password` must be readable for their lengths, or null.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn fpv_open(
    data: *const u8,
    len: usize,
    password: *const u8,
    password_len: usize,
) -> i32 {
    guard(|| {
        if len > MAX_BYTES {
            return Err(ERR_TOO_LARGE);
        }
        if !valid(data, len) {
            return Err(ERR_ARGUMENT);
        }
        let bytes = unsafe { std::slice::from_raw_parts(data, len) };
        let password = unsafe { password_str(password, password_len) }?;
        let mut owned = Vec::new();
        owned.try_reserve_exact(len).map_err(|_| ERR_INTERNAL)?;
        owned.extend_from_slice(bytes);
        open(owned.into(), password)
    })
}

/// # Safety
/// Stop writing to the allocation before this call. Only fpv_free may
/// subsequently use the pointer. The password must be readable or null.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn fpv_open_buffer(
    data: *const u8,
    len: usize,
    password: *const u8,
    password_len: usize,
) -> i32 {
    guard(|| {
        if len > MAX_BYTES {
            return Err(ERR_TOO_LARGE);
        }
        let bytes = BUFFERS
            .lock()
            .unwrap_or_else(PoisonError::into_inner)
            .get(&data.addr())
            .filter(|b| b.len() == len)
            .cloned()
            .ok_or(ERR_ARGUMENT)?;
        open(bytes.into(), unsafe {
            password_str(password, password_len)
        }?)
    })
}

/// # Safety
/// The path and optional password must be readable UTF-8 for their lengths.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn fpv_open_path(
    path: *const u8,
    len: usize,
    password: *const u8,
    password_len: usize,
) -> i32 {
    guard(|| {
        if !valid(path, len) || len == 0 {
            return Err(ERR_ARGUMENT);
        }
        let path = std::str::from_utf8(unsafe { std::slice::from_raw_parts(path, len) })
            .map_err(|_| ERR_ARGUMENT)?;
        let password = unsafe { password_str(password, password_len) }?;
        open(snapshot(path)?.into(), password)
    })
}

#[cfg(target_arch = "wasm32")]
fn snapshot(_: &str) -> Result<Vec<u8>, i32> {
    Err(ERR_FILE)
}

#[cfg(not(target_arch = "wasm32"))]
fn snapshot(path: &str) -> Result<Vec<u8>, i32> {
    use std::fs::File;
    use std::io::Read;

    // Even a private mapping can fault if another process truncates the file.
    let file = File::open(path).map_err(|_| ERR_FILE)?;
    let metadata = file.metadata().map_err(|_| ERR_FILE)?;
    if !metadata.is_file() {
        return Err(ERR_FILE);
    }
    if metadata.len() > MAX_BYTES as u64 {
        return Err(ERR_TOO_LARGE);
    }
    let len = metadata.len() as usize;
    let mut bytes = Vec::new();
    bytes.try_reserve_exact(len).map_err(|_| ERR_INTERNAL)?;
    let read = file
        .take(metadata.len())
        .read_to_end(&mut bytes)
        .map_err(|_| ERR_FILE)?;
    if read != len {
        return Err(ERR_FILE);
    }
    Ok(bytes)
}

unsafe fn password_str<'a>(ptr: *const u8, len: usize) -> Result<Option<&'a str>, i32> {
    if ptr.is_null() && len == 0 {
        return Ok(None);
    }
    if len > 65536 || !valid(ptr, len) {
        return Err(ERR_ARGUMENT);
    }
    std::str::from_utf8(unsafe { std::slice::from_raw_parts(ptr, len) })
        .map(Some)
        .map_err(|_| ERR_ARGUMENT)
}

fn open(owned: PdfData, password: Option<&str>) -> Result<i32, i32> {
    if owned.as_ref().is_empty() {
        return Err(ERR_INVALID);
    }
    let given = password.is_some();
    let password = password.unwrap_or_default();
    let pdf = Pdf::new_with_password(owned, password).map_err(|error| match error {
        LoadPdfError::Decryption(DecryptionError::UnsupportedAlgorithm) => {
            ERR_UNSUPPORTED_ENCRYPTION
        }
        LoadPdfError::Decryption(DecryptionError::PasswordProtected) if given => {
            ERR_PASSWORD_INCORRECT
        }
        LoadPdfError::Decryption(DecryptionError::PasswordProtected) => ERR_PASSWORD_MISSING,
        LoadPdfError::Decryption(DecryptionError::InvalidEncryption) | LoadPdfError::Invalid => {
            ERR_INVALID
        }
    })?;
    limits::document(&pdf)?;
    let doc = Arc::new(Document {
        checks: (0..pdf.pages().len()).map(|_| OnceLock::new()).collect(),
        pdf: Arc::new(pdf),
        cache: render::Cache::default(),
    });
    let mut registry = registry();
    let handle = registry.next.checked_add(1).ok_or(ERR_INTERNAL)?;
    registry.next = handle;
    registry.docs.insert(handle, doc);
    Ok(handle)
}

#[unsafe(no_mangle)]
pub extern "C" fn fpv_close(doc: i32) {
    guard(|| {
        let removed = registry().docs.remove(&doc);
        drop(removed);
        Ok(0)
    });
}

#[unsafe(no_mangle)]
pub extern "C" fn fpv_page_count(doc: i32) -> i32 {
    guard(|| Ok(document(doc)?.pdf.pages().len() as i32))
}

/// # Safety
/// `out` must be writable for `capacity` floats.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn fpv_page_sizes(doc: i32, out: *mut f32, capacity: usize) -> i32 {
    guard(|| {
        let doc = document(doc)?;
        let pages = doc.pdf.pages();
        if !valid(out, capacity) || capacity < pages.len() * 2 {
            return Err(ERR_ARGUMENT);
        }
        for (index, page) in pages.iter().enumerate() {
            let (width, height) = page.render_dimensions();
            unsafe {
                out.add(index * 2).write(width);
                out.add(index * 2 + 1).write(height);
            }
        }
        Ok(pages.len() as i32 * 2)
    })
}

/// # Safety
/// `out` must be writable for `out_len` bytes.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn fpv_render(
    doc: i32,
    page: i32,
    scale: f32,
    x: i32,
    y: i32,
    width: i32,
    height: i32,
    flags: u32,
    out: *mut u8,
    out_len: usize,
) -> i32 {
    guard(|| {
        let size = 1..=8192;
        if !valid(out, out_len)
            || !(scale.is_finite() && scale > 0.0)
            || !size.contains(&width)
            || !size.contains(&height)
            || out_len != width as usize * height as usize * 4
            || flags & !1 != 0
        {
            return Err(ERR_ARGUMENT);
        }
        let doc = document(doc)?;
        let index = page as usize;
        let page = doc.checked_page(index)?;
        let (w, h) = page.render_dimensions();
        if w.max(h) * scale > 16_777_216.0 {
            return Err(ERR_ARGUMENT);
        }
        if x as f32 >= w * scale || y as f32 >= h * scale || x <= -width || y <= -height {
            let fill = if flags == 0 { [255; 4] } else { [0, 0, 0, 255] };
            let row = fill.repeat(width as usize);
            for offset in (0..out_len).step_by(row.len()) {
                unsafe { std::ptr::copy_nonoverlapping(row.as_ptr(), out.add(offset), row.len()) };
            }
            return Ok(0);
        }
        let tile = render::Tile {
            index,
            scale,
            x,
            y,
            width: width as u16,
            height: height as u16,
        };
        let mut pixmap = doc.cache.render(&doc.pdf, tile)?;
        let pixels = pixmap.data_as_u8_slice_mut();
        if flags == 1 {
            render::dark(pixels);
        }
        unsafe { std::ptr::copy_nonoverlapping(pixels.as_ptr(), out, out_len) };
        Ok(0)
    })
}

unsafe fn output(
    out: *mut *mut u8,
    out_len: *mut usize,
    make: impl FnOnce() -> Result<Vec<u8>, i32>,
) -> Result<i32, i32> {
    if !valid(out, 1)
        || !valid(out_len, 1)
        || out.addr().abs_diff(out_len.addr()) < size_of::<usize>()
    {
        return Err(ERR_ARGUMENT);
    }
    let bytes = make()?;
    let len = bytes.len();
    let ptr = share(bytes);
    unsafe {
        out_len.write(len);
        out.write(ptr);
    }
    Ok(0)
}

/// # Safety
/// `out` and `out_len` must be writable and disjoint.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn fpv_page_text(
    doc: i32,
    page: i32,
    out: *mut *mut u8,
    out_len: *mut usize,
) -> i32 {
    guard(|| unsafe {
        output(out, out_len, || {
            text::extract(document(doc)?.checked_page(page as usize)?)
        })
    })
}

/// # Safety
/// `out` and `out_len` must be writable and disjoint.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn fpv_page_links(
    doc: i32,
    page: i32,
    out: *mut *mut u8,
    out_len: *mut usize,
) -> i32 {
    guard(|| unsafe {
        output(out, out_len, || {
            links::extract(&document(doc)?.pdf, page as usize)
        })
    })
}

/// # Safety
/// `out` and `out_len` must be writable and disjoint.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn fpv_outline(doc: i32, out: *mut *mut u8, out_len: *mut usize) -> i32 {
    guard(|| unsafe { output(out, out_len, || outline::extract(&document(doc)?.pdf)) })
}
