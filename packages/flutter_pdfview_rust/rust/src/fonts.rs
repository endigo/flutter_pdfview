//! System fonts for text that a document does not embed and that hayro's standard fonts
//! cannot draw: Chinese, Japanese and Korean page text, and generated field values in
//! any script.
//!
//! Native targets read them from the fonts that come with the system, when a document
//! first needs them, and share each file until the last user lets it go. The web has no
//! font files to read. There, and on devices without a font for a script, the app can
//! supply one.

#[cfg(any(target_os = "ios", all(test, target_os = "macos")))]
mod coretext;
pub(crate) mod supplied;
#[cfg(any(target_os = "ios", test))]
mod truetype;

use std::cell::OnceCell;
use std::sync::{Arc, LazyLock};

use hayro::hayro_interpret::InterpreterSettings;
use hayro::hayro_interpret::font::{CharacterQuery, FallbackFontQuery, FontData, FontQuery};
use hayro::hayro_interpret::hayro_cmap::CidFamily;
use skrifa::instance::{LocationRef, Size};
use skrifa::{FontRef, MetadataProvider};

#[derive(Clone, Copy, PartialEq, Eq, Hash, Debug)]
pub(crate) enum Script {
    Latin,
    Greek,
    Cyrillic,
    Hebrew,
    Arabic,
    Thai,
    Devanagari,
    Simplified,
    Traditional,
    Japanese,
    Korean,
    Other,
}

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub(crate) enum Style {
    Sans,
    Serif,
    Mono,
}

/// The script of a character, or `None` for spaces, digits and punctuation that every
/// script shares. Han characters count as Simplified Chinese.
pub(crate) fn script_of(c: char) -> Option<Script> {
    let script = match u32::from(c) {
        0x41..=0x5A | 0x61..=0x7A | 0xC0..=0x24F | 0x1E00..=0x1EFF => Script::Latin,
        0x0..=0x2FF | 0x2000..=0x206F | 0x20A0..=0x20CF => return None,
        0x370..=0x3FF | 0x1F00..=0x1FFF => Script::Greek,
        0x400..=0x52F | 0x1C80..=0x1C8F | 0x2DE0..=0x2DFF | 0xA640..=0xA69F => Script::Cyrillic,
        0x590..=0x5FF | 0xFB1D..=0xFB4F => Script::Hebrew,
        0x600..=0x6FF | 0x750..=0x77F | 0x8A0..=0x8FF | 0xFB50..=0xFDFF | 0xFE70..=0xFEFF => {
            Script::Arabic
        }
        0xE00..=0xE7F => Script::Thai,
        0x900..=0x97F | 0xA8E0..=0xA8FF => Script::Devanagari,
        0x3040..=0x30FF | 0x31F0..=0x31FF | 0xFF66..=0xFF9F => Script::Japanese,
        0x1100..=0x11FF | 0x3130..=0x318F | 0xAC00..=0xD7AF => Script::Korean,
        0x2E80..=0x2FDF | 0x3000..=0x303F | 0x3400..=0x4DBF | 0x4E00..=0x9FFF => Script::Simplified,
        0xF900..=0xFAFF | 0xFF00..=0xFF65 | 0x20000..=0x3134F => Script::Simplified,
        _ => Script::Other,
    };
    Some(script)
}

/// A system font file, or one face of a collection, by its place in this platform's list.
#[derive(Clone, Copy, PartialEq, Eq, Hash, Debug, PartialOrd, Ord)]
pub(crate) struct FaceId(u16);

const FACE_PREFIX: &str = "PdfViewSystemFace";

impl FaceId {
    /// A font name that names this face and that hayro does not take for a standard font.
    pub(crate) fn font_name(self) -> String {
        format!("{FACE_PREFIX}{}", self.0)
    }

    fn from_font_name(name: &str) -> Option<Self> {
        name.strip_prefix(FACE_PREFIX)?.parse().ok().map(Self)
    }
}

/// Faces with glyphs for `script`: those of the system, with the ones in `style` first,
/// and then those of the app.
pub(crate) fn candidates(script: Script, style: Style) -> Vec<FaceId> {
    #[cfg(test)]
    if supplied::tests::are_system_faces_hidden() {
        return supplied::candidates(script);
    }
    let with_script = || {
        system::FACES
            .iter()
            .enumerate()
            .filter(move |(_, face)| face.scripts.contains(&script))
    };
    let preferred = with_script().filter(|(_, face)| face.style == style);
    let others = with_script().filter(|(_, face)| face.style != style);
    preferred
        .chain(others)
        .map(|(i, _)| FaceId(i as u16))
        .chain(supplied::candidates(script))
        .collect()
}

/// A loaded system face.
#[derive(Clone)]
pub(crate) struct Face {
    data: FontData,
    index: u32,
    shaping_font: OnceCell<Option<harfrust::Font>>,
}

/// A glyph placed by its neighbours, in thousandths of the font size.
pub(crate) struct ShapedGlyph {
    pub(crate) id: u16,
    /// The first of the characters that it, with the glyphs that share this index, shows.
    pub(crate) char_index: usize,
    pub(crate) width: f32,
    /// How far the next glyph is, which kerning can make differ from the width.
    pub(crate) advance: f32,
    pub(crate) dx: f32,
    pub(crate) dy: f32,
}

/// Vertical metrics in thousandths of the font size.
pub(crate) struct VerticalMetrics {
    pub(crate) ascent: f32,
    pub(crate) descent: f32,
}

impl Face {
    fn new(data: FontData, index: u32) -> Self {
        Self {
            data,
            index,
            shaping_font: OnceCell::new(),
        }
    }

    pub(crate) fn load(id: FaceId) -> Option<Self> {
        if let Some(face) = supplied::load(id) {
            return Some(face);
        }
        let (data, index) = system::load(id)?;
        FontRef::from_index((*data).as_ref(), index).ok()?;
        Some(Self::new(data, index))
    }

    fn font(&self) -> FontRef<'_> {
        FontRef::from_index((*self.data).as_ref(), self.index).expect("checked when loaded")
    }

    /// The glyph for `c` and its advance in thousandths of the font size.
    pub(crate) fn glyph(&self, c: char) -> Option<(u16, f32)> {
        let font = self.font();
        let glyph = font.charmap().map(c).filter(|g| g.to_u32() != 0)?;
        let id = u16::try_from(glyph.to_u32()).ok()?;
        let units = f32::from(
            font.metrics(Size::unscaled(), LocationRef::default())
                .units_per_em,
        );
        let advance = font
            .glyph_metrics(Size::unscaled(), LocationRef::default())
            .advance_width(glyph)?;
        Some((id, advance * 1000. / units.max(1.)))
    }

    /// Shapes a run of one left-to-right script, unless the face lacks a glyph for it.
    pub(crate) fn shape(&self, chars: &[char]) -> Option<Vec<ShapedGlyph>> {
        let font = self
            .shaping_font
            .get_or_init(|| harfrust::Font::new(self.data.clone(), self.index))
            .as_ref()?;
        let mut buffer = harfrust::Buffer::new();
        for (i, &c) in chars.iter().enumerate() {
            buffer.push(c.into(), i as u32);
        }
        buffer.guess_segment_properties();
        harfrust::shape(
            &harfrust::ShaperFont::new(font),
            &mut buffer,
            harfrust::ShapeOptions::new(),
        )
        .ok()?;
        if !buffer.allocation_successful() {
            return None;
        }
        let own = self.font();
        let metrics = own.glyph_metrics(Size::unscaled(), LocationRef::default());
        let units = own
            .metrics(Size::unscaled(), LocationRef::default())
            .units_per_em;
        let scale = 1000. / f32::from(units).max(1.);
        let glyphs = buffer.glyph_infos().iter().zip(buffer.glyph_positions());
        glyphs
            .map(|(info, position)| {
                let id = u16::try_from(info.glyph_id).ok().filter(|&id| id != 0)?;
                Some(ShapedGlyph {
                    id,
                    char_index: info.cluster as usize,
                    width: metrics.advance_width(id.into())? * scale,
                    advance: position.x_advance as f32 * scale,
                    dx: position.x_offset as f32 * scale,
                    dy: position.y_offset as f32 * scale,
                })
            })
            .collect()
    }

    pub(crate) fn vertical_metrics(&self) -> VerticalMetrics {
        let metrics = self
            .font()
            .metrics(Size::unscaled(), LocationRef::default());
        let scale = 1000. / f32::from(metrics.units_per_em).max(1.);
        VerticalMetrics {
            ascent: metrics.ascent * scale,
            descent: metrics.descent * scale,
        }
    }
}

static SETTINGS: LazyLock<InterpreterSettings> = LazyLock::new(|| {
    let mut settings = InterpreterSettings::default();
    let standard = settings.font_resolver.clone();
    settings.font_resolver = Arc::new(move |query| match query {
        FontQuery::Fallback(fallback) => fallback_font(fallback).or_else(|| standard(query)),
        FontQuery::Character(character) => character_font(character),
        FontQuery::Standard(_) => standard(query),
    });
    settings
});

/// Interpreter settings whose font resolver also finds system fonts.
pub(crate) fn settings() -> &'static InterpreterSettings {
    &SETTINGS
}

fn character_font(query: &CharacterQuery) -> Option<(FontData, u32)> {
    let script = script_of(query.character).unwrap_or(Script::Latin);
    let style = if query.is_fixed_pitch {
        Style::Mono
    } else if query.is_serif {
        Style::Serif
    } else {
        Style::Sans
    };
    let found = candidates(script, style)
        .into_iter()
        .chain(candidates(Script::Other, style))
        .find_map(|id| {
            let face = Face::load(id)?;
            face.glyph(query.character)?;
            Some((id, face))
        });
    let Some((id, face)) = found else {
        supplied::note_missing(script);
        return None;
    };
    supplied::note_use(id, script);
    Some((face.data, face.index))
}

fn fallback_font(query: &FallbackFontQuery) -> Option<(FontData, u32)> {
    let face = match query
        .post_script_name
        .as_deref()
        .and_then(FaceId::from_font_name)
    {
        Some(id) => Face::load(id)?,
        None => {
            let script = cjk_script(query)?;
            let style = if is_serif(query) {
                Style::Serif
            } else {
                Style::Sans
            };
            let found = candidates(script, style)
                .into_iter()
                .find_map(|id| Some((id, Face::load(id)?)));
            match found {
                Some((id, face)) => {
                    supplied::note_use(id, script);
                    face
                }
                None => {
                    supplied::note_missing(script);
                    return None;
                }
            }
        }
    };
    Some((face.data, face.index))
}

const SIMPLIFIED_NAMES: [&str; 12] = [
    "simsun",
    "simhei",
    "stsong",
    "stheiti",
    "stkaiti",
    "stfangsong",
    "songti",
    "heiti",
    "yahei",
    "kaiti",
    "fangsong",
    "gb2312",
];
const TRADITIONAL_NAMES: [&str; 7] = [
    "mingliu", "msung", "mhei", "dfkai", "kaiu", "big5", "jhenghei",
];
const JAPANESE_NAMES: [&str; 11] = [
    "mincho",
    "ms-gothic",
    "msgothic",
    "ms-pgothic",
    "kozmin",
    "kozgo",
    "heisei",
    "ryumin",
    "gothicbbb",
    "meiryo",
    "hiragino",
];
const KOREAN_NAMES: [&str; 9] = [
    "batang", "gulim", "dotum", "gungsuh", "malgun", "myeongjo", "myungjo", "hygothic", "nanum",
];
const SERIF_NAMES: [&str; 7] = [
    "song", "ming", "mincho", "myeongjo", "myungjo", "batang", "kai",
];

fn names(query: &FallbackFontQuery) -> String {
    [
        &query.post_script_name,
        &query.font_name,
        &query.font_family,
    ]
    .into_iter()
    .flatten()
    .map(|name| name.to_ascii_lowercase())
    .collect::<Vec<_>>()
    .join(" ")
}

fn cjk_script(query: &FallbackFontQuery) -> Option<Script> {
    match query.character_collection.as_ref().map(|c| &c.family) {
        Some(CidFamily::AdobeGB1) => return Some(Script::Simplified),
        Some(CidFamily::AdobeCNS1) => return Some(Script::Traditional),
        Some(CidFamily::AdobeJapan1) => return Some(Script::Japanese),
        Some(CidFamily::AdobeKorea1) => return Some(Script::Korean),
        _ => {}
    }
    let names = names(query);
    let any = |list: &[&str]| list.iter().any(|n| names.contains(n));
    if any(&SIMPLIFIED_NAMES) {
        Some(Script::Simplified)
    } else if any(&TRADITIONAL_NAMES) {
        Some(Script::Traditional)
    } else if any(&JAPANESE_NAMES) {
        Some(Script::Japanese)
    } else if any(&KOREAN_NAMES) {
        Some(Script::Korean)
    } else {
        None
    }
}

fn is_serif(query: &FallbackFontQuery) -> bool {
    let names = names(query);
    query.is_serif || SERIF_NAMES.iter().any(|n| names.contains(n))
}

#[cfg_attr(target_arch = "wasm32", allow(dead_code))]
struct FaceEntry {
    /// Places to look for the file, the first that exists wins.
    paths: &'static [&'static str],
    index: u32,
    scripts: &'static [Script],
    style: Style,
}

#[cfg(target_arch = "wasm32")]
mod system {
    use super::{FaceEntry, FaceId, FontData};

    pub(super) const FACES: [FaceEntry; 0] = [];

    pub(super) fn load(_: FaceId) -> Option<(FontData, u32)> {
        None
    }
}

#[cfg(not(target_arch = "wasm32"))]
mod system {
    use std::collections::HashMap;
    use std::path::{Path, PathBuf};
    use std::sync::{Arc, LazyLock, Mutex, PoisonError, Weak};

    use super::Script::*;
    use super::Style::{Mono, Sans, Serif};
    use super::{FaceEntry, FaceId, FontData, Script};

    /// Larger files are not fonts.
    const MAX_FONT_BYTES: u64 = 96 << 20;

    type SharedFontData = dyn AsRef<[u8]> + Send + Sync;

    static LOADED: LazyLock<Mutex<HashMap<FaceId, Weak<SharedFontData>>>> =
        LazyLock::new(Mutex::default);

    pub(super) fn load(id: FaceId) -> Option<(FontData, u32)> {
        let entry = FACES.get(usize::from(id.0))?;
        let mut loaded = LOADED.lock().unwrap_or_else(PoisonError::into_inner);
        if let Some(data) = loaded.get(&id).and_then(Weak::upgrade) {
            return Some((data, entry.index));
        }
        let data = entry.paths.iter().find_map(|path| {
            let path = resolve(path)?;
            let metadata = std::fs::metadata(&path).ok()?;
            if !metadata.is_file() || metadata.len() > MAX_FONT_BYTES {
                return None;
            }
            map(&path)
        })?;
        loaded.insert(id, Arc::downgrade(&data));
        Some((data, entry.index))
    }

    /// Maps a font file, so that only the parts of it that are read take memory.
    fn map(path: &Path) -> Option<FontData> {
        let file = std::fs::File::open(path).ok()?;
        // SAFETY: the mapping is read only, and the system replaces font files rather
        // than rewriting them in place, so the mapped bytes do not change under it.
        let mapped = unsafe { memmap2::Mmap::map(&file) }.ok()?;
        Some(Arc::new(mapped))
    }

    fn resolve(path: &str) -> Option<PathBuf> {
        #[cfg(target_os = "ios")]
        if let Some(name) = path.strip_prefix("copy of ") {
            return super::coretext::cached_copy(name);
        }
        Some(if cfg!(windows) && Path::new(path).is_relative() {
            let root = std::env::var_os("WINDIR").unwrap_or_else(|| "C:\\Windows".into());
            PathBuf::from(root).join("Fonts").join(path)
        } else if let Some(root) = simulator_root() {
            // A simulated app sees the files of the Mac.
            PathBuf::from(root).join(path.trim_start_matches('/'))
        } else {
            PathBuf::from(path)
        })
    }

    fn simulator_root() -> Option<std::ffi::OsString> {
        cfg!(target_os = "ios")
            .then(|| std::env::var_os("IPHONE_SIMULATOR_ROOT"))
            .flatten()
    }

    const ALPHABETS: &[Script] = &[Latin, Greek, Cyrillic, Hebrew, Arabic];
    #[cfg(not(windows))]
    const EUROPEAN: &[Script] = &[Latin, Greek, Cyrillic];

    const fn face(
        paths: &'static [&'static str],
        index: u32,
        scripts: &'static [Script],
        style: super::Style,
    ) -> FaceEntry {
        FaceEntry {
            paths,
            index,
            scripts,
            style,
        }
    }

    #[cfg(target_os = "macos")]
    pub(super) const FACES: [FaceEntry; 19] = {
        [
            face(
                &["/System/Library/Fonts/Supplemental/Arial.ttf"],
                0,
                ALPHABETS,
                Sans,
            ),
            face(
                &["/System/Library/Fonts/Supplemental/Times New Roman.ttf"],
                0,
                ALPHABETS,
                Serif,
            ),
            face(
                &["/System/Library/Fonts/Supplemental/Courier New.ttf"],
                0,
                ALPHABETS,
                Mono,
            ),
            face(&["/System/Library/Fonts/GeezaPro.ttc"], 0, &[Arabic], Sans),
            face(&["/System/Library/Fonts/ArialHB.ttc"], 0, &[Hebrew], Sans),
            face(
                &["/System/Library/Fonts/Supplemental/Tahoma.ttf"],
                0,
                &[Thai],
                Sans,
            ),
            face(
                &["/System/Library/Fonts/Kohinoor.ttc"],
                0,
                &[Devanagari],
                Sans,
            ),
            face(
                &["/System/Library/Fonts/Supplemental/Songti.ttc"],
                6,
                &[Simplified],
                Serif,
            ),
            face(
                &["/System/Library/Fonts/Hiragino Sans GB.ttc"],
                0,
                &[Simplified],
                Sans,
            ),
            face(
                &["/System/Library/Fonts/STHeiti Light.ttc"],
                1,
                &[Simplified],
                Sans,
            ),
            face(
                &["/System/Library/Fonts/Supplemental/Songti.ttc"],
                7,
                &[Traditional],
                Serif,
            ),
            face(
                &["/System/Library/Fonts/STHeiti Light.ttc"],
                0,
                &[Traditional],
                Sans,
            ),
            face(
                &["/System/Library/Fonts/ヒラギノ明朝 ProN.ttc"],
                0,
                &[Japanese],
                Serif,
            ),
            face(
                &["/System/Library/Fonts/ヒラギノ角ゴシック W3.ttc"],
                0,
                &[Japanese],
                Sans,
            ),
            face(
                &["/System/Library/Fonts/Supplemental/AppleMyungjo.ttf"],
                0,
                &[Korean],
                Serif,
            ),
            face(
                &["/System/Library/Fonts/AppleSDGothicNeo.ttc"],
                0,
                &[Korean],
                Sans,
            ),
            face(&["/System/Library/Fonts/Helvetica.ttc"], 0, EUROPEAN, Sans),
            face(&["/System/Library/Fonts/Times.ttc"], 0, EUROPEAN, Serif),
            face(
                &[
                    "/System/Library/Fonts/Supplemental/Arial Unicode.ttf",
                    "/Library/Fonts/Arial Unicode.ttf",
                ],
                0,
                &[
                    Latin, Greek, Cyrillic, Hebrew, Arabic, Thai, Devanagari, Other,
                ],
                Sans,
            ),
        ]
    };

    #[cfg(windows)]
    pub(super) const FACES: [FaceEntry; 17] = [
        face(&["arial.ttf"], 0, ALPHABETS, Sans),
        face(&["times.ttf"], 0, ALPHABETS, Serif),
        face(&["cour.ttf"], 0, ALPHABETS, Mono),
        face(
            &["tahoma.ttf"],
            0,
            &[Thai, Latin, Greek, Cyrillic, Hebrew, Arabic],
            Sans,
        ),
        face(
            &["Nirmala.ttc", "Nirmala.ttf", "mangal.ttf"],
            0,
            &[Devanagari],
            Sans,
        ),
        face(&["simsun.ttc"], 0, &[Simplified], Serif),
        face(&["msyh.ttc"], 0, &[Simplified], Sans),
        face(&["mingliu.ttc"], 0, &[Traditional], Serif),
        face(&["msjh.ttc"], 0, &[Traditional], Sans),
        face(&["msmincho.ttc"], 0, &[Japanese], Serif),
        face(&["yumin.ttf"], 0, &[Japanese], Serif),
        face(&["YuGothM.ttc"], 0, &[Japanese], Sans),
        face(&["msgothic.ttc"], 0, &[Japanese], Sans),
        face(&["batang.ttc"], 0, &[Korean], Serif),
        face(&["malgun.ttf"], 0, &[Korean], Sans),
        face(&["segoeui.ttf"], 0, ALPHABETS, Sans),
        face(&["seguisym.ttf"], 0, &[Other], Sans),
    ];

    /// Noto Sans and Serif CJK collections hold Japanese, Korean, Simplified Chinese,
    /// Traditional Chinese and Hong Kong faces, in that order.
    #[cfg(any(target_os = "android", target_os = "linux"))]
    macro_rules! noto_cjk {
        ($file:literal) => {
            &[
                concat!("/system/fonts/", $file),
                concat!("/usr/share/fonts/opentype/noto/", $file),
                concat!("/usr/share/fonts/noto-cjk/", $file),
                concat!("/usr/share/fonts/google-noto-cjk/", $file),
                concat!("/usr/share/fonts/google-noto-sans-cjk-fonts/", $file),
                concat!("/usr/share/fonts/google-noto-serif-cjk-fonts/", $file),
            ]
        };
    }

    #[cfg(any(target_os = "android", target_os = "linux"))]
    pub(super) const FACES: [FaceEntry; 19] = [
        face(
            &[
                "/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf",
                "/usr/share/fonts/dejavu/DejaVuSans.ttf",
                "/usr/share/fonts/TTF/DejaVuSans.ttf",
            ],
            0,
            ALPHABETS,
            Sans,
        ),
        face(
            &[
                "/usr/share/fonts/truetype/dejavu/DejaVuSerif.ttf",
                "/usr/share/fonts/dejavu/DejaVuSerif.ttf",
                "/usr/share/fonts/TTF/DejaVuSerif.ttf",
            ],
            0,
            EUROPEAN,
            Serif,
        ),
        face(
            &[
                "/usr/share/fonts/truetype/dejavu/DejaVuSansMono.ttf",
                "/usr/share/fonts/dejavu/DejaVuSansMono.ttf",
                "/usr/share/fonts/TTF/DejaVuSansMono.ttf",
            ],
            0,
            EUROPEAN,
            Mono,
        ),
        face(&["/system/fonts/Roboto-Regular.ttf"], 0, EUROPEAN, Sans),
        face(&["/system/fonts/NotoSerif-Regular.ttf"], 0, EUROPEAN, Serif),
        face(&["/system/fonts/DroidSansMono.ttf"], 0, EUROPEAN, Mono),
        face(
            &[
                "/system/fonts/NotoNaskhArabic-Regular.ttf",
                "/usr/share/fonts/truetype/noto/NotoNaskhArabic-Regular.ttf",
            ],
            0,
            &[Arabic],
            Sans,
        ),
        face(
            &[
                "/system/fonts/NotoSansHebrew-Regular.ttf",
                "/usr/share/fonts/truetype/noto/NotoSansHebrew-Regular.ttf",
            ],
            0,
            &[Hebrew],
            Sans,
        ),
        face(
            &[
                "/system/fonts/NotoSansThai-Regular.ttf",
                "/usr/share/fonts/truetype/noto/NotoSansThai-Regular.ttf",
            ],
            0,
            &[Thai],
            Sans,
        ),
        face(
            &[
                "/system/fonts/NotoSansDevanagari-Regular.otf",
                "/system/fonts/NotoSansDevanagari-Regular.ttf",
                // Since Android 12.
                "/system/fonts/NotoSansDevanagari-VF.ttf",
                "/usr/share/fonts/truetype/noto/NotoSansDevanagari-Regular.ttf",
            ],
            0,
            &[Devanagari],
            Sans,
        ),
        face(noto_cjk!("NotoSerifCJK-Regular.ttc"), 0, &[Japanese], Serif),
        face(noto_cjk!("NotoSansCJK-Regular.ttc"), 0, &[Japanese], Sans),
        face(noto_cjk!("NotoSerifCJK-Regular.ttc"), 1, &[Korean], Serif),
        face(noto_cjk!("NotoSansCJK-Regular.ttc"), 1, &[Korean], Sans),
        face(
            noto_cjk!("NotoSerifCJK-Regular.ttc"),
            2,
            &[Simplified],
            Serif,
        ),
        face(noto_cjk!("NotoSansCJK-Regular.ttc"), 2, &[Simplified], Sans),
        face(
            noto_cjk!("NotoSerifCJK-Regular.ttc"),
            3,
            &[Traditional],
            Serif,
        ),
        face(
            noto_cjk!("NotoSansCJK-Regular.ttc"),
            3,
            &[Traditional],
            Sans,
        ),
        face(
            &[
                "/system/fonts/DroidSansFallback.ttf",
                "/usr/share/fonts/truetype/wqy/wqy-microhei.ttc",
                "/usr/share/fonts/truetype/droid/DroidSansFallbackFull.ttf",
            ],
            0,
            &[Simplified, Traditional, Japanese, Korean],
            Sans,
        ),
    ];

    #[cfg(target_os = "ios")]
    pub(super) const FACES: [FaceEntry; 13] = [
        face(
            &["/System/Library/Fonts/Core/Helvetica.ttc"],
            0,
            EUROPEAN,
            Sans,
        ),
        face(
            &["/System/Library/Fonts/Core/TimesNewRoman.ttf"],
            0,
            ALPHABETS,
            Serif,
        ),
        face(
            &["/System/Library/Fonts/Core/CourierNew.ttf"],
            0,
            ALPHABETS,
            Mono,
        ),
        face(
            &["/System/Library/Fonts/Core/ArialHB.ttc"],
            0,
            &[Hebrew],
            Sans,
        ),
        face(
            &["/System/Library/Fonts/Core/GeezaPro.ttc"],
            0,
            &[Arabic],
            Sans,
        ),
        face(
            &["/System/Library/Fonts/Core/Thonburi.ttc"],
            0,
            &[Thai],
            Sans,
        ),
        face(
            &["/System/Library/Fonts/LanguageSupport/Kohinoor.ttc"],
            0,
            &[Devanagari],
            Sans,
        ),
        // Recent versions of iOS only have PingFang with outlines in a format of Apple,
        // which skrifa cannot read.
        face(
            &[
                "/System/Library/Fonts/LanguageSupport/PingFang.ttc",
                "/System/Library/Fonts/Core/PingFang.ttc",
                "copy of PingFangSC-Regular",
            ],
            0,
            &[Simplified],
            Sans,
        ),
        face(
            &[
                "/System/Library/Fonts/LanguageSupport/PingFang.ttc",
                "/System/Library/Fonts/Core/PingFang.ttc",
                "copy of PingFangTC-Regular",
            ],
            0,
            &[Traditional],
            Sans,
        ),
        // Has most Traditional characters and about two thirds of the Simplified ones.
        face(
            &["/System/Library/Fonts/Core/HiraginoKakuGothic.ttc"],
            4,
            &[Japanese, Simplified, Traditional],
            Sans,
        ),
        face(
            &["/System/Library/Fonts/AppFonts/HiraginoMincho.ttc"],
            0,
            &[Japanese],
            Serif,
        ),
        face(
            &["/System/Library/Fonts/Core/AppleSDGothicNeo.ttc"],
            0,
            &[Korean],
            Sans,
        ),
        face(
            &["/System/Library/Fonts/Core/AppleSymbols.ttf"],
            0,
            &[Other],
            Sans,
        ),
    ];

    #[cfg(not(any(
        target_os = "macos",
        target_os = "ios",
        target_os = "android",
        target_os = "linux",
        windows
    )))]
    pub(super) const FACES: [FaceEntry; 0] = [];
}

#[cfg(test)]
mod tests {
    use super::*;
    use hayro::hayro_interpret::hayro_cmap::CharacterCollection;

    fn query(name: &str, family: Option<CidFamily>) -> FallbackFontQuery {
        FallbackFontQuery {
            post_script_name: Some(name.into()),
            character_collection: family.map(|family| CharacterCollection {
                family,
                supplement: 0,
            }),
            ..Default::default()
        }
    }

    #[test]
    fn recognises_cjk_by_collection_then_by_name() {
        let gb = query("Anything", Some(CidFamily::AdobeGB1));
        assert_eq!(cjk_script(&gb), Some(Script::Simplified));
        assert_eq!(
            cjk_script(&query("MS-Mincho", None)),
            Some(Script::Japanese)
        );
        assert_eq!(
            cjk_script(&query("HYSMyeongJo-Medium", None)),
            Some(Script::Korean)
        );
        assert_eq!(
            cjk_script(&query("MingLiU", None)),
            Some(Script::Traditional)
        );
        assert_eq!(cjk_script(&query("CenturyGothic", None)), None);
        assert!(is_serif(&query("STSong-Light", None)));
        assert!(!is_serif(&query("STHeiti", None)));
    }

    #[test]
    fn tells_scripts_apart() {
        assert_eq!(script_of('ą'), Some(Script::Latin));
        assert_eq!(script_of('Ж'), Some(Script::Cyrillic));
        assert_eq!(script_of('λ'), Some(Script::Greek));
        assert_eq!(script_of('ש'), Some(Script::Hebrew));
        assert_eq!(script_of('س'), Some(Script::Arabic));
        assert_eq!(script_of('か'), Some(Script::Japanese));
        assert_eq!(script_of('한'), Some(Script::Korean));
        assert_eq!(script_of('中'), Some(Script::Simplified));
        assert_eq!(script_of('7'), None);
        assert_eq!(script_of(' '), None);
    }

    #[test]
    fn face_names_round_trip_and_avoid_standard_font_words() {
        let name = FaceId(12).font_name();
        assert_eq!(FaceId::from_font_name(&name), Some(FaceId(12)));
        let lower = name.to_ascii_lowercase();
        for word in [
            "sans",
            "serif",
            "mono",
            "arial",
            "times",
            "courier",
            "helvetica",
        ] {
            assert!(!lower.contains(word));
        }
    }

    #[cfg(target_os = "ios")]
    #[test]
    fn ios_has_a_face_for_every_script() {
        for c in "Ąλжשسกअ中國か한→".chars() {
            let face = candidates(script_of(c).unwrap_or(Script::Other), Style::Sans)
                .into_iter()
                .find_map(Face::load);
            assert!(face.is_some_and(|face| face.glyph(c).is_some()), "{c}");
        }
        for (script, c) in [(Script::Latin, 'A'), (Script::Japanese, 'か')] {
            let serif = candidates(script, Style::Serif)[0];
            assert!(Face::load(serif).unwrap().glyph(c).is_some());
        }
    }

    #[cfg(not(target_arch = "wasm32"))]
    #[test]
    fn shares_a_loaded_face() {
        for script in [Script::Latin, Script::Simplified, Script::Korean] {
            let loaded = candidates(script, Style::Sans)
                .into_iter()
                // Other tests supply fonts at the same time.
                .filter(|&id| supplied::load(id).is_none())
                .find_map(|id| Some((id, Face::load(id)?)));
            if let Some((id, face)) = loaded {
                let again = Face::load(id).unwrap();
                assert!(Arc::ptr_eq(&face.data, &again.data));
                assert!(
                    face.glyph(if script == Script::Latin { 'A' } else { '中' })
                        .is_some()
                );
            }
        }
    }
}
