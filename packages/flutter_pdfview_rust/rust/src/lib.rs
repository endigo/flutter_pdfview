//! C ABI over hayro. See `include/flutter_pdfview_engine.h` for the contract.

use std::collections::HashMap;
use std::panic::{AssertUnwindSafe, catch_unwind};
use std::sync::{Arc, LazyLock, Mutex, PoisonError};

use hayro::hayro_interpret::InterpreterSettings;
use hayro::hayro_syntax::{LoadPdfError, Pdf};
use hayro::kurbo::Affine;
use hayro::vello_cpu::color::palette::css::WHITE;
use hayro::vello_cpu::{Pixmap, RasterizerSettings, RenderContext, Resources, TargetInit};
use hayro::{RenderCache, RenderSettings, render_into};

const ERR_INVALID: i32 = -1;
const ERR_PASSWORD_MISSING: i32 = -2;
const ERR_PASSWORD_INCORRECT: i32 = -3;
const ERR_ARGUMENT: i32 = -5;
const ERR_INTERNAL: i32 = -100;

#[derive(Default)]
struct Registry {
    next: i32,
    docs: HashMap<i32, Arc<Pdf>>,
}

static REGISTRY: LazyLock<Mutex<Registry>> = LazyLock::new(Mutex::default);

fn registry() -> std::sync::MutexGuard<'static, Registry> {
    REGISTRY.lock().unwrap_or_else(PoisonError::into_inner)
}

fn document(doc: i32) -> Result<Arc<Pdf>, i32> {
    registry().docs.get(&doc).cloned().ok_or(ERR_ARGUMENT)
}

fn guard(run: impl FnOnce() -> Result<i32, i32>) -> i32 {
    match catch_unwind(AssertUnwindSafe(run)) {
        Ok(Ok(value)) | Ok(Err(value)) => value,
        Err(_) => ERR_INTERNAL,
    }
}

#[unsafe(no_mangle)]
pub extern "C" fn fpv_abi_version() -> u32 {
    1
}

#[unsafe(no_mangle)]
pub extern "C" fn fpv_alloc(len: usize) -> *mut u8 {
    if len == 0 {
        return std::ptr::null_mut();
    }
    Box::into_raw(vec![0u8; len].into_boxed_slice()).cast()
}

/// # Safety
/// `ptr` must come from this library with the same `len`, and not be used again.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn fpv_free(ptr: *mut u8, len: usize) {
    if !ptr.is_null() {
        drop(unsafe { Box::from_raw(std::ptr::slice_from_raw_parts_mut(ptr, len)) });
    }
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
        if data.is_null() {
            return Err(ERR_ARGUMENT);
        }
        let bytes = unsafe { std::slice::from_raw_parts(data, len) }.to_vec();
        let given = !password.is_null();
        let password = if given {
            std::str::from_utf8(unsafe { std::slice::from_raw_parts(password, password_len) })
                .map_err(|_| ERR_PASSWORD_INCORRECT)?
        } else {
            ""
        };
        let pdf = Pdf::new_with_password(bytes, password).map_err(|error| match error {
            // TODO(engine): tell unsupported encryption apart.
            LoadPdfError::Decryption(_) if given => ERR_PASSWORD_INCORRECT,
            LoadPdfError::Decryption(_) => ERR_PASSWORD_MISSING,
            LoadPdfError::Invalid => ERR_INVALID,
        })?;
        let mut registry = registry();
        registry.next += 1;
        let handle = registry.next;
        registry.docs.insert(handle, Arc::new(pdf));
        Ok(handle)
    })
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
    guard(|| Ok(document(doc)?.pages().len() as i32))
}

/// # Safety
/// `out` must be writable for `capacity` floats.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn fpv_page_sizes(doc: i32, out: *mut f32, capacity: usize) -> i32 {
    guard(|| {
        let pdf = document(doc)?;
        let pages = pdf.pages();
        if out.is_null() || capacity < pages.len() * 2 {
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
    _flags: u32, // TODO(engine): FPV_RENDER_DARK.
    out: *mut u8,
    out_len: usize,
) -> i32 {
    guard(|| {
        let size = 1..=8192;
        if out.is_null()
            || !(scale.is_finite() && scale > 0.0)
            || !size.contains(&width)
            || !size.contains(&height)
            || out_len != width as usize * height as usize * 4
        {
            return Err(ERR_ARGUMENT);
        }
        let pdf = document(doc)?;
        let page = usize::try_from(page).map_err(|_| ERR_ARGUMENT)?;
        let page = pdf.pages().get(page).ok_or(ERR_ARGUMENT)?;
        let transform = Affine::translate((-f64::from(x), -f64::from(y)))
            * Affine::scale(f64::from(scale))
            * hayro::hayro_interpret::util::TransformExt::to_kurbo(&page.initial_transform(true));
        let mut context = RenderContext::new(width as u16, height as u16);
        render_into(
            page,
            &RenderCache::new(),
            &InterpreterSettings::default(),
            &RenderSettings::default(),
            &mut context,
            transform,
        );
        context.flush();
        let mut pixmap = Pixmap::new(width as u16, height as u16);
        context.render_with(
            &mut pixmap,
            &mut Resources::default(),
            RasterizerSettings {
                target_init: TargetInit::Clear(WHITE),
                ..Default::default()
            },
        );
        let pixels = pixmap.data_as_u8_slice();
        unsafe { std::ptr::copy_nonoverlapping(pixels.as_ptr(), out, out_len) };
        Ok(0)
    })
}

unsafe fn give(json: String, out: *mut *mut u8, out_len: *mut usize) -> Result<i32, i32> {
    if out.is_null() || out_len.is_null() {
        return Err(ERR_ARGUMENT);
    }
    let bytes = json.into_bytes().into_boxed_slice();
    unsafe {
        out_len.write(bytes.len());
        out.write(Box::into_raw(bytes).cast());
    }
    Ok(0)
}

/// # Safety
/// `out` and `out_len` must be writable.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn fpv_page_text(
    doc: i32,
    page: i32,
    out: *mut *mut u8,
    out_len: *mut usize,
) -> i32 {
    guard(|| {
        let pdf = document(doc)?;
        pdf.pages().get(page as usize).ok_or(ERR_ARGUMENT)?;
        // TODO(engine): extract text.
        unsafe { give(r#"{"text":"","boxes":[]}"#.into(), out, out_len) }
    })
}

/// # Safety
/// `out` and `out_len` must be writable.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn fpv_page_links(
    doc: i32,
    page: i32,
    out: *mut *mut u8,
    out_len: *mut usize,
) -> i32 {
    guard(|| {
        let pdf = document(doc)?;
        pdf.pages().get(page as usize).ok_or(ERR_ARGUMENT)?;
        // TODO(engine): read link annotations.
        unsafe { give("[]".into(), out, out_len) }
    })
}
