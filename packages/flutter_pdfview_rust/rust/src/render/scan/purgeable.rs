//! A full-resolution JPEG can be discarded by the OS between draws.
use super::*;
use std::ffi::c_void;
use std::ptr::NonNull;

unsafe extern "C" {
    fn malloc_default_purgeable_zone() -> *mut c_void;
    fn malloc_zone_calloc(zone: *mut c_void, count: usize, size: usize) -> *mut c_void;
    fn malloc_make_purgeable(ptr: *mut c_void);
    fn malloc_make_nonpurgeable(ptr: *mut c_void) -> i32;
}

pub(super) struct Pixels {
    ptr: NonNull<c_void>,
    pub(super) len: usize,
    volatile: bool,
}

// Moves with its layer. No references to the pixels survive a transfer.
unsafe impl Send for Pixels {}

impl Pixels {
    fn new(len: usize) -> Option<Self> {
        unsafe {
            let zone = NonNull::new(malloc_default_purgeable_zone())?;
            let ptr = NonNull::new(malloc_zone_calloc(zone.as_ptr(), 1, len))?;
            Some(Self {
                ptr,
                len,
                volatile: false,
            })
        }
    }

    pub(super) fn release(&mut self) {
        if !self.volatile {
            unsafe { malloc_make_purgeable(self.ptr.as_ptr()) };
            self.volatile = true;
        }
    }

    fn acquire(&mut self) -> bool {
        let valid = !self.volatile || unsafe { malloc_make_nonpurgeable(self.ptr.as_ptr()) == 0 };
        self.volatile = false;
        valid
    }

    fn data_mut(&mut self) -> &mut [u8] {
        assert!(!self.volatile);
        // The zone returns zeroed storage, including pages reclaimed between draws.
        unsafe { std::slice::from_raw_parts_mut(self.ptr.as_ptr().cast(), self.len) }
    }

    pub(super) fn data(&self) -> &[u8] {
        assert!(!self.volatile);
        unsafe { std::slice::from_raw_parts(self.ptr.as_ptr().cast(), self.len) }
    }
}

impl Drop for Pixels {
    fn drop(&mut self) {
        unsafe { libc::free(self.ptr.as_ptr()) };
    }
}

impl Scan<'_> {
    pub(super) fn prepare_photo(&mut self, page: &Page<'_>, minimum: usize) -> Option<()> {
        let [sx, b, c, sy, _, _] = self.image_transform?.as_coeffs();
        if !self.keeps_samples || b != 0. || c != 0. || sx <= 0. || sy <= 0. {
            return None;
        }
        let id = self.single_photo?;
        if let [layer] = self.layers.as_mut_slice() {
            let pixels = layer.rgb.as_mut()?;
            if pixels.acquire() && layer.source.width != 0 {
                return Some(());
            }
        }
        let image = page.xref().get::<Stream<'_>>(id)?;
        let dict = image.dict();
        if dict.get::<Name<'_>>(b"ColorSpace").as_deref() != Some(b"DeviceRGB")
            || [
                b"Mask".as_slice(),
                b"SMask",
                b"SMaskInData",
                b"Decode",
                b"DecodeParms",
                b"Interpolate",
                b"F",
            ]
            .iter()
            .any(|key| dict.contains_key(key))
        {
            return None;
        }
        let (w, h) = (dict.get::<u16>(b"Width")?, dict.get::<u16>(b"Height")?);
        let len = usize::from(w).checked_mul(usize::from(h))?.checked_mul(3)?;
        if !(minimum..=PIXEL_BUDGET).contains(&len) {
            return None;
        }
        let mut pixels = self
            .layers
            .pop()
            .and_then(|layer| layer.rgb)
            .filter(|rgb| rgb.len == len)
            .or_else(|| Pixels::new(len))?;
        image.decode_rgb_into(w, h, pixels.data_mut())?;
        let mut layer = Layer::new(image.cache_key());
        layer.rgb = Some(pixels);
        layer.source = Source {
            width: w.into(),
            height: h.into(),
            original: (w.into(), h.into()),
            scale: (1., 1.),
            ..Source::default()
        };
        self.layers.push(layer);
        Some(())
    }
}
