//! C ABI over hayro. See `include/flutter_pdfview_engine.h` for the contract.

mod appearance;
mod document;
mod fonts;
mod input;
mod limits;
mod links;
mod outline;
mod render;
#[cfg(not(target_arch = "wasm32"))]
mod snapshot;
mod text;

use std::collections::{BTreeMap, HashMap};
use std::panic::{AssertUnwindSafe, catch_unwind};
use std::sync::{Arc, LazyLock, Mutex, PoisonError};

use hayro::hayro_syntax::{DecryptionError, LoadPdfError, Pdf, PdfData};

use fonts::supplied;
use input::Prepared;

use document::Document;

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

#[derive(Default)]
struct Registry {
    next: i32,
    docs: HashMap<i32, Arc<Document>>,
    snapshots: HashMap<i32, Arc<Mutex<Snapshot>>>,
}

impl Registry {
    fn allocate(&mut self) -> Result<i32, i32> {
        self.next = self.next.checked_add(1).ok_or(ERR_INTERNAL)?;
        Ok(self.next)
    }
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
        Err(payload) => payload.downcast().map_or(ERR_INTERNAL, |code| *code),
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
    5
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

/// The exact buffer that `fpv_alloc` returned as `data`.
fn allocation(data: *const u8, len: usize) -> Result<Arc<Vec<u8>>, i32> {
    BUFFERS
        .lock()
        .unwrap_or_else(PoisonError::into_inner)
        .get(&data.addr())
        .filter(|b| b.len() == len)
        .cloned()
        .ok_or(ERR_ARGUMENT)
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
        open(allocation(data, len)?.into(), unsafe {
            password_str(password, password_len)
        }?)
    })
}

/// # Safety
/// The path, cache directory and optional password must be readable UTF-8.
/// With flag 1 the caller grants exclusive ownership of a temporary copy.
/// It must have no other writers and may be unlinked by this call.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn fpv_open_path(
    path: *const u8,
    len: usize,
    password: *const u8,
    password_len: usize,
    cache: *const u8,
    cache_len: usize,
    flags: u32,
) -> i32 {
    guard(|| {
        let password = unsafe { password_str(password, password_len) }?;
        let input = unsafe { load_path(path, len, cache, cache_len, flags) }?;
        open(input, password)
    })
}

unsafe fn load_path(
    path: *const u8,
    len: usize,
    cache: *const u8,
    cache_len: usize,
    flags: u32,
) -> Result<input::Input, i32> {
    if flags > 1 || len == 0 {
        return Err(ERR_ARGUMENT);
    }
    let path = unsafe { input_str(path, len) }?.ok_or(ERR_ARGUMENT)?;
    let cache = unsafe { input_str(cache, cache_len) }?;
    #[cfg(not(target_arch = "wasm32"))]
    {
        use std::path::Path;
        snapshot::load(Path::new(path), cache.map(Path::new), flags == 1)
    }
    #[cfg(target_arch = "wasm32")]
    {
        let _ = (path, cache);
        Err(ERR_FILE)
    }
}

/// # Safety
/// Paths and flags have the same requirements as in `fpv_open_path`.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn fpv_snapshot_path(
    path: *const u8,
    len: usize,
    cache: *const u8,
    cache_len: usize,
    flags: u32,
) -> i32 {
    guard(|| {
        let input = unsafe { load_path(path, len, cache, cache_len, flags) }?;
        let mut registry = registry();
        let handle = registry.allocate()?;
        registry
            .snapshots
            .insert(handle, Arc::new(Mutex::new(Snapshot::Original(input))));
        Ok(handle)
    })
}

/// # Safety
/// The optional password must be readable UTF-8.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn fpv_open_snapshot(handle: i32, password: *const u8, len: usize) -> i32 {
    guard(|| {
        let password = unsafe { password_str(password, len) }?;
        let snapshot = registry()
            .snapshots
            .get(&handle)
            .cloned()
            .ok_or(ERR_ARGUMENT)?;
        let mut snapshot = snapshot.lock().map_err(|_| ERR_INTERNAL)?;
        snapshot.open(password)
    })
}

unsafe fn password_str<'a>(ptr: *const u8, len: usize) -> Result<Option<&'a str>, i32> {
    if len > 65536 {
        return Err(ERR_ARGUMENT);
    }
    unsafe { input_str(ptr, len) }
}

unsafe fn input_str<'a>(ptr: *const u8, len: usize) -> Result<Option<&'a str>, i32> {
    if ptr.is_null() && len == 0 {
        return Ok(None);
    }
    if !valid(ptr, len) {
        return Err(ERR_ARGUMENT);
    }
    std::str::from_utf8(unsafe { std::slice::from_raw_parts(ptr, len) })
        .map(Some)
        .map_err(|_| ERR_ARGUMENT)
}

fn open(input: input::Input, password: Option<&str>) -> Result<i32, i32> {
    Snapshot::Original(input).open(password)
}

enum Snapshot {
    Original(input::Input),
    Prepared {
        data: PdfData,
        original: usize,
        missing: u32,
    },
    Failed,
}

impl Snapshot {
    fn open(&mut self, password: Option<&str>) -> Result<i32, i32> {
        let data = match self {
            Self::Original(input) => &input.data,
            Self::Prepared { data, .. } => data,
            Self::Failed => return Err(ERR_INTERNAL),
        };
        if data.as_ref().is_empty() {
            return Err(ERR_INVALID);
        }
        let given = password.is_some();
        let password = password.unwrap_or_default();
        let pdf = Pdf::new_with_password(data.clone(), password).map_err(|error| match error {
            // The file changed or became unreadable while it was being parsed.
            _ if data.as_ref().is_empty() => ERR_FILE,
            LoadPdfError::Decryption(DecryptionError::UnsupportedAlgorithm) => {
                ERR_UNSUPPORTED_ENCRYPTION
            }
            LoadPdfError::Decryption(DecryptionError::PasswordProtected) if given => {
                ERR_PASSWORD_INCORRECT
            }
            LoadPdfError::Decryption(DecryptionError::PasswordProtected) => ERR_PASSWORD_MISSING,
            LoadPdfError::Decryption(DecryptionError::InvalidEncryption)
            | LoadPdfError::Invalid => ERR_INVALID,
        })?;
        #[cfg(any(target_vendor = "apple", target_os = "android"))]
        let staged = match &*self {
            Self::Original(input::Input {
                backing: input::Backing::Staged(_, dir),
                ..
            }) => Some(dir.clone()),
            _ => None,
        };
        // Overlapping attempts must authenticate separately, but only one may
        // append appearances to the private backing file.
        let prepared = match std::mem::replace(self, Self::Failed) {
            Self::Original(input) => {
                drop(input.data);
                input.backing.prepare(pdf, password)?
            }
            Self::Prepared {
                original, missing, ..
            } => Prepared {
                pdf,
                original,
                missing,
            },
            Self::Failed => return Err(ERR_INTERNAL),
        };
        let data = prepared.pdf.data().clone();
        if data.as_ref().is_empty() {
            return Err(ERR_FILE);
        }
        *self = Self::Prepared {
            data,
            original: prepared.original,
            missing: prepared.missing,
        };
        let doc = Arc::new(Document::new(prepared, password));
        #[cfg(any(target_vendor = "apple", target_os = "android"))]
        doc.stage(staged);
        let mut registry = registry();
        let handle = registry.allocate()?;
        registry.docs.insert(handle, doc);
        Ok(handle)
    }
}

#[unsafe(no_mangle)]
pub extern "C" fn fpv_offer_fonts(scripts: u32) {
    supplied::offer(scripts);
}

/// # Safety
/// Stop writing to the allocation before this call. Only fpv_free may
/// subsequently use the pointer.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn fpv_add_font(data: *const u8, len: usize, scripts: u32) -> i32 {
    guard(|| Ok(supplied::add(allocation(data, len)?, scripts)? as i32))
}

#[unsafe(no_mangle)]
pub extern "C" fn fpv_missing_fonts(doc: i32) -> i32 {
    guard(|| Ok(document(doc)?.missing_fonts() as i32))
}

#[unsafe(no_mangle)]
pub extern "C" fn fpv_refresh_fonts(doc: i32) -> i32 {
    guard(|| {
        let doc = document(doc)?;
        doc.refresh_fonts()?;
        Ok(doc.missing_fonts() as i32)
    })
}

/// Optional on ABI 5. Releases disposable render caches after in-flight draws.
#[unsafe(no_mangle)]
pub extern "C" fn fpv_trim_memory(doc: i32) -> i32 {
    guard(|| {
        document(doc)?.trim();
        Ok(0)
    })
}

#[unsafe(no_mangle)]
pub extern "C" fn fpv_close(doc: i32) {
    guard(|| {
        let mut registry = registry();
        let document = registry.docs.remove(&doc);
        let snapshot = registry.snapshots.remove(&doc);
        drop(registry);
        drop((document, snapshot));
        Ok(0)
    });
}

#[unsafe(no_mangle)]
pub extern "C" fn fpv_page_count(doc: i32) -> i32 {
    guard(|| Ok(document(doc)?.pdf().pages().len() as i32))
}

/// # Safety
/// `out` must be writable for `capacity` floats.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn fpv_page_sizes(doc: i32, out: *mut f32, capacity: usize) -> i32 {
    guard(|| {
        let pdf = document(doc)?.pdf();
        let pages = pdf.pages();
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
    order: u32,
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
        let index = page as usize;
        let owner = document(doc)?;
        let doc = owner.for_page(index)?;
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
        let pixels = unsafe {
            // The caller's memory may be uninitialized, which a slice must not be.
            out.write_bytes(0, out_len);
            std::slice::from_raw_parts_mut(out, out_len)
        };
        doc.cache.render(&doc.pdf, tile, order, pixels)?;
        #[cfg(any(target_vendor = "apple", target_os = "android"))]
        owner.after_draw(&doc);
        if flags == 1 {
            render::dark(pixels);
        }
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
            let index = page as usize;
            text::extract(document(doc)?.for_page(index)?.checked_page(index)?)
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
            links::extract(&document(doc)?.pdf(), page as usize)
        })
    })
}

/// # Safety
/// `out` and `out_len` must be writable and disjoint.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn fpv_outline(doc: i32, out: *mut *mut u8, out_len: *mut usize) -> i32 {
    guard(|| unsafe { output(out, out_len, || outline::extract(&document(doc)?.pdf())) })
}
