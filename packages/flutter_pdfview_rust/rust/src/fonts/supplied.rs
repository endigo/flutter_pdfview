//! Fonts that the app supplies for scripts that the device has no font for, as on the web.
//!
//! The app first offers scripts. Documents then report which of those they have text in
//! but no font for, and the app adds only these fonts.

use std::cell::Cell;
use std::sync::atomic::{AtomicU32, Ordering};
use std::sync::{Arc, PoisonError, RwLock, RwLockReadGuard};

use skrifa::instance::{LocationRef, Size};
use skrifa::outline::{DrawSettings, OutlinePen};
use skrifa::{FontRef, MetadataProvider};

use super::{Face, FaceId, Script, script_of};
use crate::{ERR_ARGUMENT, ERR_INVALID, ERR_TOO_LARGE};

/// Larger files are not fonts.
const MAX_FONT_BYTES: usize = 64 << 20;
const MAX_FONTS: usize = 64;
/// Outlines to read before a font is trusted.
const SAMPLES: usize = 200;

struct Supplied {
    data: Arc<Vec<u8>>,
    scripts: u32,
}

static OFFERED: AtomicU32 = AtomicU32::new(0);
static SUPPLIED: RwLock<Vec<Supplied>> = RwLock::new(Vec::new());

thread_local! {
    #[allow(clippy::missing_const_for_thread_local)] // Clippy misses the `const` on Android.
    static MISSING: Cell<u32> = const { Cell::new(0) };
}

fn bit(script: Script) -> u32 {
    1 << script as u32
}

fn supplied() -> RwLockReadGuard<'static, Vec<Supplied>> {
    SUPPLIED.read().unwrap_or_else(PoisonError::into_inner)
}

pub(crate) fn offer(scripts: u32) {
    OFFERED.store(scripts, Ordering::Relaxed);
}

pub(crate) fn offered() -> u32 {
    OFFERED.load(Ordering::Relaxed)
}

/// Records that text in `script` has no font.
pub(crate) fn note_missing(script: Script) {
    let offered = users_of(script) & offered();
    let missing = if offered & bit(script) == 0 && offered != 0 {
        offered
    } else {
        bit(script)
    };
    MISSING.set(MISSING.get() | missing);
}

/// Runs `run` and returns the scripts that it found no font for.
pub(crate) fn collect_missing<T>(run: impl FnOnce() -> T) -> (T, u32) {
    MISSING.set(0);
    let result = run();
    (result, MISSING.take())
}

/// Makes a font available for those of `scripts` that it has characters of, and returns
/// them. Adding the same font again changes nothing.
pub(crate) fn add(data: Arc<Vec<u8>>, scripts: u32) -> Result<u32, i32> {
    if data.len() > MAX_FONT_BYTES {
        return Err(ERR_TOO_LARGE);
    }
    let scripts = usable_scripts(&data, scripts).ok_or(ERR_INVALID)?;
    let mut fonts = SUPPLIED.write().unwrap_or_else(PoisonError::into_inner);
    if let Some(known) = fonts.iter_mut().find(|font| font.data == data) {
        known.scripts |= scripts;
    } else if fonts.len() < MAX_FONTS {
        fonts.push(Supplied { data, scripts });
    } else {
        return Err(ERR_ARGUMENT);
    }
    Ok(scripts)
}

/// The scripts among `scripts` that a font can draw, or `None` if that is none.
fn usable_scripts(data: &Arc<Vec<u8>>, scripts: u32) -> Option<u32> {
    let font = FontRef::from_index(data, 0).ok()?;
    let outlines = font.outline_glyphs();
    let mut covered = 0;
    let mut samples = Vec::new();
    for (c, glyph) in font.charmap().mappings() {
        let Some(script) = char::from_u32(c).and_then(script_of) else {
            continue;
        };
        let found = scripts & users_of(script);
        if found != 0 && (found & !covered != 0 || samples.len() < SAMPLES) {
            let outline = outlines.get(glyph)?;
            let settings = DrawSettings::unhinted(Size::unscaled(), LocationRef::default());
            outline.draw(settings, &mut Discard).ok()?;
            covered |= found;
            samples.extend(char::from_u32(c));
        }
    }
    let face = Face::new(data.clone(), 0);
    face.vertical_metrics();
    face.shape(&samples);
    (covered != 0).then_some(covered)
}

/// The scripts that a character counts for: Han characters are shared.
fn users_of(script: Script) -> u32 {
    match script {
        Script::Simplified => {
            bit(Script::Simplified) | bit(Script::Traditional) | bit(Script::Japanese)
        }
        script => bit(script),
    }
}

struct Discard;

impl OutlinePen for Discard {
    fn move_to(&mut self, _: f32, _: f32) {}
    fn line_to(&mut self, _: f32, _: f32) {}
    fn quad_to(&mut self, _: f32, _: f32, _: f32, _: f32) {}
    fn curve_to(&mut self, _: f32, _: f32, _: f32, _: f32, _: f32, _: f32) {}
    fn close(&mut self) {}
}

/// Supplied fonts have the ids from here on.
const FIRST_ID: u16 = 1 << 15;

pub(super) fn candidates(script: Script) -> Vec<FaceId> {
    let fonts = supplied();
    let with = |scripts: u32, but: u32| {
        fonts
            .iter()
            .enumerate()
            .filter(move |(_, font)| font.scripts & scripts != 0 && font.scripts & but == 0)
            .map(|(i, _)| FaceId(FIRST_ID + i as u16))
    };
    let own = bit(script);
    with(own, 0).chain(with(users_of(script), own)).collect()
}

/// Records that `script` has no font if face `id` only stands in for one that the app offers.
pub(crate) fn note_use(id: FaceId, script: Script) {
    let own = bit(script);
    if id.0 >= FIRST_ID
        && offered() & own != 0
        && !supplied().iter().any(|font| font.scripts & own != 0)
    {
        note_missing(script);
    }
}

pub(super) fn load(id: FaceId) -> Option<Face> {
    let index = usize::from(id.0.checked_sub(FIRST_ID)?);
    let data = supplied().get(index)?.data.clone();
    Some(Face::new(data, 0))
}

#[cfg(test)]
pub(super) mod tests {
    use std::sync::atomic::AtomicI32;

    use super::super::truetype::{Glyph, Outline, Point, font};
    use super::*;
    use crate::*;

    thread_local! {
        static SYSTEM_FACES_HIDDEN: Cell<bool> = const { Cell::new(false) };
    }

    pub(crate) fn are_system_faces_hidden() -> bool {
        SYSTEM_FACES_HIDDEN.get()
    }

    const KOREAN: u32 = 1 << Script::Korean as u32;
    const THAI: u32 = 1 << Script::Thai as u32;

    /// A font that draws each of `chars`, which are in order, as a square.
    fn squares(chars: &str) -> Arc<Vec<u8>> {
        let square = || {
            let mut outline = Outline::default();
            outline.move_to(Point { x: 0., y: 0. });
            for (x, y) in [(0., 800.), (800., 800.), (800., 0.)] {
                outline.line_to(Point { x, y });
            }
            outline
        };
        let glyphs: Vec<Glyph> = chars
            .chars()
            .map(|c| Glyph {
                c: u32::from(c) as u16,
                advance: 900,
                outline: square(),
            })
            .collect();
        Arc::new(font(&glyphs, 1000, 800, -200).unwrap())
    }

    #[test]
    fn shaping_one_run_does_not_change_the_next() {
        let face = Face::new(squares("กข글한"), 0);
        let first = face.shape(&['ก', 'ข']).unwrap();
        assert!(face.shape(&['ค']).is_none());
        let korean = face.shape(&['한']).unwrap();
        assert_eq!(korean[0].id, face.glyph('한').unwrap().0);
        let reversed = face.shape(&['ข', 'ก']).unwrap();
        assert_eq!(reversed[0].id, first[1].id);
        assert_eq!(reversed[1].id, first[0].id);
        assert_eq!(reversed[0].char_index, 0);
    }

    fn open(objects: &[&str]) -> i32 {
        let mut data = "%PDF-1.7\n".to_owned();
        for (i, body) in objects.iter().enumerate() {
            data += &format!("{} 0 obj\n{body}\nendobj\n", i + 1);
        }
        data += "trailer\n<< /Root 1 0 R >>\n%%EOF\n";
        let doc = unsafe { fpv_open(data.as_ptr(), data.len(), std::ptr::null(), 0) };
        assert!(doc > 0, "{doc}");
        doc
    }

    fn dark_pixels(doc: i32) -> usize {
        static ORDER: AtomicI32 = AtomicI32::new(0);
        let mut out = vec![0; 100 * 100 * 4];
        let order = ORDER.fetch_add(1, Ordering::Relaxed) as u32;
        let result = unsafe {
            fpv_render(
                doc,
                0,
                1.,
                0,
                0,
                100,
                100,
                0,
                order,
                out.as_mut_ptr(),
                out.len(),
            )
        };
        assert_eq!(result, 0);
        out.as_chunks::<4>().0.iter().filter(|p| p[0] < 128).count()
    }

    #[test]
    fn draws_with_a_font_that_arrives_after_the_document() {
        SYSTEM_FACES_HIDDEN.set(true);
        offer(KOREAN);
        let field = open(&[
            "<< /Type /Catalog /Pages 2 0 R /AcroForm << >> >>",
            "<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
            "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 100 100] /Annots [4 0 R] >>",
            "<< /Type /Annot /Subtype /Widget /FT /Tx /Rect [0 40 100 60] /DA (/Helv 12 Tf 0 g) /V <FEFFD55CAE00> >>",
        ]);
        let page = open(&[
            "<< /Type /Catalog /Pages 2 0 R >>",
            "<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
            "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 100 100] /Contents 4 0 R /Resources << /Font << /F 5 0 R >> >> >>",
            "<< /Length 41 >> stream\nBT /F 40 Tf 5 40 Td <D55CAE00> Tj ET     \nendstream",
            "<< /Type /Font /Subtype /Type0 /BaseFont /Batang /Encoding /UniKS-UTF16-H /DescendantFonts [6 0 R] >>",
            "<< /Type /Font /Subtype /CIDFontType0 /BaseFont /Batang /CIDSystemInfo << /Registry (Adobe) /Ordering (Korea1) /Supplement 1 >> /FontDescriptor << /Type /FontDescriptor /FontName /Batang /Flags 6 >> >>",
        ]);
        let latin = open(&[
            "<< /Type /Catalog /Pages 2 0 R >>",
            "<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
            "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 100 100] >>",
        ]);
        assert_eq!(fpv_missing_fonts(field), KOREAN as i32);
        assert_eq!(fpv_missing_fonts(page), KOREAN as i32);
        assert_eq!(fpv_missing_fonts(latin), 0);
        let boxes = dark_pixels(field);

        assert_eq!(add(squares("글한"), KOREAN | THAI), Ok(KOREAN));
        for doc in [field, page] {
            assert_eq!(fpv_refresh_fonts(doc), 0);
        }
        assert!(
            dark_pixels(field) > boxes + 50,
            "{} {boxes}",
            dark_pixels(field)
        );
        assert_eq!(fpv_refresh_fonts(field), 0, "again");
        for doc in [field, page, latin] {
            fpv_close(doc);
        }
        assert_eq!(fpv_refresh_fonts(field), ERR_ARGUMENT);

        // A font that only stands in does not keep the offered one from being loaded.
        let [simplified, traditional] = [Script::Simplified, Script::Traditional].map(bit);
        offer(simplified | traditional);
        assert_eq!(add(squares("體繁"), traditional), Ok(traditional));
        let id = candidates(Script::Traditional)[0];
        let missing = |script| collect_missing(|| note_use(id, script)).1;
        assert_eq!(missing(Script::Simplified), simplified);
        assert_eq!(missing(Script::Traditional), 0);
        offer(KOREAN);
        SYSTEM_FACES_HIDDEN.set(false);
    }

    #[test]
    fn han_characters_take_the_font_of_another_script() {
        let traditional = bit(Script::Traditional);
        assert_eq!(add(squares("繁體"), traditional), Ok(traditional));
        let simplified = candidates(Script::Simplified);
        let id = candidates(Script::Traditional)[0];
        assert!(simplified.contains(&id));
        assert!(!candidates(Script::Korean).contains(&id));
    }

    #[test]
    fn rejects_what_it_cannot_draw_with() {
        let font = squares("กข");
        assert_eq!(
            add(Arc::new(b"wOF2 is not supported".to_vec()), THAI),
            Err(ERR_INVALID)
        );
        assert_eq!(add(Arc::new(Vec::new()), THAI), Err(ERR_INVALID));
        assert_eq!(add(font.clone(), KOREAN), Err(ERR_INVALID));
        assert_eq!(add(font.clone(), 0), Err(ERR_INVALID));
        for len in (0..font.len()).step_by(7) {
            let _ = usable_scripts(&Arc::new(font[..len].to_vec()), THAI);
        }
        for at in 0..font.len() {
            let mut damaged = font.to_vec();
            damaged[at] ^= 0xFF;
            let _ = usable_scripts(&Arc::new(damaged), THAI);
        }
    }

    #[test]
    fn keeps_one_copy_of_a_font() {
        let font = squares("กขค");
        for _ in 0..2 {
            assert_eq!(add(Arc::new(font.to_vec()), THAI), Ok(THAI));
        }
        assert_eq!(
            supplied().iter().filter(|known| known.data == font).count(),
            1
        );
    }
}
