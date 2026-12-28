//! TrueType copies of the system fonts that only CoreText can read: recent versions of iOS
//! have their complete Chinese font with outlines in a private format.

use std::ffi::{c_char, c_void};
use std::ops::RangeInclusive;
use std::path::{Path, PathBuf};
use std::ptr::{NonNull, null, null_mut};

use super::truetype::{Glyph, Outline, Point, font};

const UNITS_PER_EM: u16 = 1000;
const THREADS: usize = 4;

/// Fonts that fill the gaps of the copied one, such as Cyrillic letters.
const COMPLETED_BY: [&str; 5] = [
    "PingFangSC-Regular",
    "PingFangTC-Regular",
    "HiraginoSans-W3",
    "Helvetica",
    "AppleSymbols",
];

/// The blocks that Chinese character collections draw from.
const BLOCKS: [RangeInclusive<u16>; 17] = [
    0x20..=0x7E,
    0xA0..=0x17F,
    0x1CD..=0x1DC,
    0x251..=0x261,
    0x2C7..=0x2DD,
    0x391..=0x451,
    0x2010..=0x203E,
    0x20AC..=0x20AC,
    0x2100..=0x22BF,
    0x2312..=0x2312,
    0x2460..=0x266F,
    0x3000..=0x33FF,
    0x3400..=0x4DBF,
    0x4E00..=0x9FFF,
    0xF900..=0xFAFF,
    0xFE30..=0xFE6B,
    0xFF01..=0xFFE6,
];

/// The path of a TrueType copy of the font named `post_script_name`, made on first use.
#[cfg(target_os = "ios")]
pub(super) fn cached_copy(post_script_name: &str) -> Option<PathBuf> {
    let caches = PathBuf::from(std::env::var_os("HOME")?).join("Library/Caches");
    copy_in(&caches.join("flutter_pdfview_engine"), post_script_name)
}

fn copy_in(folder: &Path, post_script_name: &str) -> Option<PathBuf> {
    let path = folder.join(format!("{post_script_name}-1.ttf"));
    if path.is_file() {
        return Some(path);
    }
    let data = copy(post_script_name)?;
    std::fs::create_dir_all(folder).ok()?;
    let mut file = tempfile::NamedTempFile::new_in(folder).ok()?;
    std::io::Write::write_all(&mut file, &data).ok()?;
    file.persist(&path).ok()?;
    Some(path)
}

fn copy(post_script_name: &str) -> Option<Vec<u8>> {
    let sources = || {
        let own = CoreTextFont::named(post_script_name)?;
        let others = COMPLETED_BY.into_iter().filter_map(CoreTextFont::named);
        Some(std::iter::once(own).chain(others).collect::<Vec<_>>())
    };
    let fonts = sources()?;
    let glyphs = chosen_glyphs(&fonts);
    let share = glyphs.len().div_ceil(THREADS).max(1);
    let drawn: Option<Vec<Glyph>> = std::thread::scope(|scope| {
        let workers: Vec<_> = glyphs
            .chunks(share)
            .map(|share| {
                scope.spawn(|| -> Option<Vec<Glyph>> {
                    let fonts = sources()?;
                    let draw = |chosen: &ChosenGlyph| {
                        Some(fonts.get(chosen.font)?.draw(chosen.c, chosen.id))
                    };
                    share.iter().map(draw).collect()
                })
            })
            .collect();
        let mut drawn = Vec::with_capacity(glyphs.len());
        for worker in workers {
            drawn.extend(worker.join().ok()??);
        }
        Some(drawn)
    });
    let (ascent, descent) = fonts[0].vertical_metrics();
    font(&drawn?, UNITS_PER_EM, ascent, descent)
}

struct ChosenGlyph {
    c: u16,
    font: usize,
    id: u16,
}

/// The glyph of each character, from the first font that has one.
fn chosen_glyphs(fonts: &[CoreTextFont]) -> Vec<ChosenGlyph> {
    let chars: Vec<u16> = BLOCKS.into_iter().flatten().collect();
    let ids: Vec<Vec<u16>> = fonts.iter().map(|font| font.glyphs(&chars)).collect();
    let choose = |(i, &c): (usize, &u16)| {
        let font = ids.iter().position(|ids| ids[i] != 0)?;
        Some(ChosenGlyph {
            c,
            font,
            id: ids[font][i],
        })
    };
    chars.iter().enumerate().filter_map(choose).collect()
}

struct Owned(NonNull<c_void>);

impl Owned {
    fn new(reference: *const c_void) -> Option<Self> {
        NonNull::new(reference.cast_mut()).map(Self)
    }

    fn get(&self) -> *const c_void {
        self.0.as_ptr()
    }
}

impl Drop for Owned {
    fn drop(&mut self) {
        // SAFETY: made from a reference that a Create or Copy function returned.
        unsafe { CFRelease(self.get()) }
    }
}

struct CoreTextFont(Owned);

impl CoreTextFont {
    /// CoreText answers an unknown name with another font, which does not count.
    fn named(post_script_name: &str) -> Option<Self> {
        // SAFETY: the string is valid for the call, and every reference is owned.
        unsafe {
            let name = Owned::new(CFStringCreateWithBytes(
                null(),
                post_script_name.as_ptr(),
                post_script_name.len() as isize,
                UTF_8,
                0,
            ))?;
            let font = Owned::new(CTFontCreateWithName(
                name.get(),
                f64::from(UNITS_PER_EM),
                null(),
            ))?;
            let found = Owned::new(CTFontCopyPostScriptName(font.get()))?;
            (CFEqual(found.get(), name.get()) != 0).then_some(Self(font))
        }
    }

    /// The glyph of each character, zero where the font has none.
    fn glyphs(&self, chars: &[u16]) -> Vec<u16> {
        let mut glyphs = vec![0; chars.len()];
        // SAFETY: both buffers hold as many elements as the count says.
        unsafe {
            CTFontGetGlyphsForCharacters(
                self.0.get(),
                chars.as_ptr(),
                glyphs.as_mut_ptr(),
                chars.len() as isize,
            )
        };
        glyphs
    }

    fn vertical_metrics(&self) -> (i16, i16) {
        // SAFETY: the font is valid.
        let (ascent, descent) = unsafe {
            (
                CTFontGetAscent(self.0.get()),
                CTFontGetDescent(self.0.get()),
            )
        };
        (ascent.round() as i16, -descent.round() as i16)
    }

    fn draw(&self, c: u16, id: u16) -> Glyph {
        let mut outline = Outline::default();
        // SAFETY: the glyph buffer holds one element, and the outline outlives the call
        // that hands it to `add_element`.
        let advance = unsafe {
            if let Some(path) = Owned::new(CTFontCreatePathForGlyph(self.0.get(), id, null())) {
                CGPathApply(path.get(), (&raw mut outline).cast(), add_element);
            }
            CTFontGetAdvancesForGlyphs(self.0.get(), 0, &id, null_mut(), 1)
        };
        Glyph {
            c,
            advance: advance.round() as u16,
            outline,
        }
    }
}

#[repr(C)]
struct PathElement {
    kind: i32,
    points: *const [f64; 2],
}

extern "C" fn add_element(info: *mut c_void, element: *const PathElement) {
    // SAFETY: `info` is the outline that `draw` passes, and CoreGraphics gives each kind
    // of element the points that belong to it.
    let (outline, element) = unsafe { (&mut *info.cast::<Outline>(), &*element) };
    let point = |i: usize| {
        let [x, y] = unsafe { *element.points.add(i) };
        Point { x, y }
    };
    match element.kind {
        0 => outline.move_to(point(0)),
        1 => outline.line_to(point(0)),
        2 => outline.curve_to(point(0), point(1)),
        3 => outline.cubic_to(point(0), point(1), point(2)),
        _ => {}
    }
}

const UTF_8: u32 = 0x0800_0100;

#[link(name = "CoreFoundation", kind = "framework")]
unsafe extern "C" {
    fn CFRelease(reference: *const c_void);
    fn CFEqual(a: *const c_void, b: *const c_void) -> u8;
    fn CFStringCreateWithBytes(
        allocator: *const c_void,
        bytes: *const u8,
        length: isize,
        encoding: u32,
        is_external: u8,
    ) -> *const c_void;
}

#[link(name = "CoreGraphics", kind = "framework")]
unsafe extern "C" {
    fn CGPathApply(
        path: *const c_void,
        info: *mut c_void,
        function: extern "C" fn(*mut c_void, *const PathElement),
    );
}

#[link(name = "CoreText", kind = "framework")]
unsafe extern "C" {
    fn CTFontCreateWithName(name: *const c_void, size: f64, matrix: *const c_void)
    -> *const c_void;
    fn CTFontCopyPostScriptName(font: *const c_void) -> *const c_void;
    fn CTFontGetAscent(font: *const c_void) -> f64;
    fn CTFontGetDescent(font: *const c_void) -> f64;
    fn CTFontGetGlyphsForCharacters(
        font: *const c_void,
        characters: *const u16,
        glyphs: *mut u16,
        count: isize,
    ) -> c_char;
    fn CTFontGetAdvancesForGlyphs(
        font: *const c_void,
        orientation: u32,
        glyphs: *const u16,
        advances: *mut c_void,
        count: isize,
    ) -> f64;
    fn CTFontCreatePathForGlyph(
        font: *const c_void,
        glyph: u16,
        matrix: *const c_void,
    ) -> *const c_void;
}

#[cfg(test)]
mod tests {
    use skrifa::instance::{LocationRef, Size};
    use skrifa::outline::{DrawSettings, OutlinePen};
    use skrifa::{FontRef, MetadataProvider};

    use super::*;

    #[derive(Default)]
    struct Bounds([f32; 4], usize);

    impl Bounds {
        fn add(&mut self, x: f32, y: f32) {
            let [left, bottom, right, top] = self.0;
            self.0 = [left.min(x), bottom.min(y), right.max(x), top.max(y)];
            self.1 += 1;
        }
    }

    impl OutlinePen for Bounds {
        fn move_to(&mut self, x: f32, y: f32) {
            self.add(x, y);
        }
        fn line_to(&mut self, x: f32, y: f32) {
            self.add(x, y);
        }
        fn quad_to(&mut self, _: f32, _: f32, x: f32, y: f32) {
            self.add(x, y);
        }
        fn curve_to(&mut self, _: f32, _: f32, _: f32, _: f32, _: f32, _: f32) {
            panic!("TrueType has no cubic curves");
        }
        fn close(&mut self) {}
    }

    #[test]
    fn copies_every_common_chinese_character() {
        for name in ["PingFangSC-Regular", "PingFangTC-Regular"] {
            let folder = tempfile::tempdir().unwrap();
            let path = copy_in(folder.path(), name).unwrap();
            let data = std::fs::read(&path).unwrap();
            let font = FontRef::new(&data).unwrap();
            let outlines = font.outline_glyphs();
            for c in ('\u{4E00}'..='\u{9FA5}').chain("，。Aя7λ→㎡ぁア".chars()) {
                let glyph = font.charmap().map(c).unwrap_or_else(|| panic!("no {c}"));
                let mut bounds = Bounds::default();
                let settings = DrawSettings::unhinted(Size::unscaled(), LocationRef::default());
                outlines
                    .get(glyph)
                    .unwrap()
                    .draw(settings, &mut bounds)
                    .unwrap();
                assert!(bounds.1 > 2, "{c} is empty");
                let [left, bottom, right, top] = bounds.0;
                assert!(
                    left > -200. && bottom > -400. && right < 1200. && top < 1200.,
                    "{c}"
                );
            }
            assert_eq!(copy_in(folder.path(), name), Some(path));
        }
    }

    #[test]
    fn does_not_copy_a_substitute() {
        let folder = tempfile::tempdir().unwrap();
        assert_eq!(copy_in(folder.path(), "NoSuchFont-Regular"), None);
    }
}
