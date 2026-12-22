//! Fonts for Chinese, Japanese and Korean text that a document does not embed.
//!
//! Hayro substitutes the Latin standard fonts itself but has no glyphs for these scripts.
//! Native targets take them from the fonts that come with the system, read when a
//! document first needs them and released with the last document that uses them. The
//! web has no font files to read, so such text stays blank there.

use std::sync::{Arc, LazyLock};

use hayro::hayro_interpret::InterpreterSettings;
use hayro::hayro_interpret::font::{FallbackFontQuery, FontQuery};
use hayro::hayro_interpret::hayro_cmap::CidFamily;

#[derive(Clone, Copy, PartialEq, Eq, Hash, Debug)]
enum Script {
    Simplified,
    Traditional,
    Japanese,
    Korean,
}

static SETTINGS: LazyLock<InterpreterSettings> = LazyLock::new(|| {
    let mut settings = InterpreterSettings::default();
    let standard = settings.font_resolver.clone();
    settings.font_resolver = Arc::new(move |query| match query {
        FontQuery::Fallback(fallback) => script(fallback)
            .and_then(|script| system::font(script, is_serif(fallback)))
            .or_else(|| standard(query)),
        FontQuery::Standard(_) => standard(query),
    });
    settings
});

/// Interpreter settings whose font resolver also finds system fonts.
pub(crate) fn settings() -> &'static InterpreterSettings {
    &SETTINGS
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

fn script(query: &FallbackFontQuery) -> Option<Script> {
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

#[cfg(target_arch = "wasm32")]
mod system {
    use super::Script;
    use hayro::hayro_interpret::font::FontData;

    pub(super) fn font(_: Script, _: bool) -> Option<(FontData, u32)> {
        None
    }
}

#[cfg(not(target_arch = "wasm32"))]
mod system {
    use std::collections::HashMap;
    use std::path::PathBuf;
    use std::sync::{Arc, LazyLock, Mutex, PoisonError, Weak};

    use super::Script;
    use hayro::hayro_interpret::font::FontData;

    /// Larger files are not fonts that this engine should hold in memory.
    const MAX_FONT_BYTES: u64 = 96 << 20;

    type Loaded = HashMap<(Script, bool), (Weak<Vec<u8>>, u32)>;
    static LOADED: LazyLock<Mutex<Loaded>> = LazyLock::new(Mutex::default);

    pub(super) fn font(script: Script, serif: bool) -> Option<(FontData, u32)> {
        let mut loaded = LOADED.lock().unwrap_or_else(PoisonError::into_inner);
        if let Some((data, index)) = loaded.get(&(script, serif))
            && let Some(data) = data.upgrade()
        {
            return Some((data, *index));
        }
        let (data, index) = candidates(script, serif)
            .into_iter()
            .find_map(|(path, index)| {
                let metadata = std::fs::metadata(&path).ok()?;
                if !metadata.is_file() || metadata.len() > MAX_FONT_BYTES {
                    return None;
                }
                Some((Arc::new(std::fs::read(&path).ok()?), index))
            })?;
        loaded.insert((script, serif), (Arc::downgrade(&data), index));
        Some((data, index))
    }

    fn preferred<T>(serif: bool, serif_faces: T, sans_faces: T) -> [T; 2] {
        if serif {
            [serif_faces, sans_faces]
        } else {
            [sans_faces, serif_faces]
        }
    }

    fn paths(faces: &[&[(&str, u32)]]) -> Vec<(PathBuf, u32)> {
        faces
            .iter()
            .flat_map(|list| list.iter())
            .map(|&(path, index)| (PathBuf::from(path), index))
            .collect()
    }

    #[cfg(target_os = "macos")]
    pub(super) fn candidates(script: Script, serif: bool) -> Vec<(PathBuf, u32)> {
        let (serif_faces, sans_faces): (&[_], &[_]) = match script {
            Script::Simplified => (
                &[("/System/Library/Fonts/Supplemental/Songti.ttc", 6)],
                &[
                    ("/System/Library/Fonts/Hiragino Sans GB.ttc", 0),
                    ("/System/Library/Fonts/STHeiti Light.ttc", 1),
                ],
            ),
            Script::Traditional => (
                &[("/System/Library/Fonts/Supplemental/Songti.ttc", 7)],
                &[("/System/Library/Fonts/STHeiti Light.ttc", 0)],
            ),
            Script::Japanese => (
                &[("/System/Library/Fonts/ヒラギノ明朝 ProN.ttc", 0)],
                &[("/System/Library/Fonts/ヒラギノ角ゴシック W3.ttc", 0)],
            ),
            Script::Korean => (
                &[("/System/Library/Fonts/Supplemental/AppleMyungjo.ttf", 0)],
                &[("/System/Library/Fonts/AppleSDGothicNeo.ttc", 0)],
            ),
        };
        paths(&preferred(serif, serif_faces, sans_faces))
    }

    #[cfg(target_os = "ios")]
    pub(super) fn candidates(script: Script, _: bool) -> Vec<(PathBuf, u32)> {
        let faces: &[_] = match script {
            Script::Simplified | Script::Traditional => {
                &[("/System/Library/Fonts/Core/PingFang.ttc", 0)]
            }
            Script::Japanese => &[("/System/Library/Fonts/Core/HiraginoSans-W3.ttc", 0)],
            Script::Korean => &[("/System/Library/Fonts/Core/AppleSDGothicNeo.ttc", 0)],
        };
        paths(&[faces])
    }

    #[cfg(windows)]
    pub(super) fn candidates(script: Script, serif: bool) -> Vec<(PathBuf, u32)> {
        let (serif_faces, sans_faces): (&[_], &[_]) = match script {
            Script::Simplified => (&[("simsun.ttc", 0)], &[("msyh.ttc", 0)]),
            Script::Traditional => (&[("mingliu.ttc", 0)], &[("msjh.ttc", 0)]),
            Script::Japanese => (
                &[("msmincho.ttc", 0), ("yumin.ttf", 0)],
                &[("YuGothM.ttc", 0), ("msgothic.ttc", 0)],
            ),
            Script::Korean => (&[("batang.ttc", 0)], &[("malgun.ttf", 0)]),
        };
        let fonts =
            PathBuf::from(std::env::var_os("WINDIR").unwrap_or_else(|| "C:\\Windows".into()))
                .join("Fonts");
        preferred(serif, serif_faces, sans_faces)
            .iter()
            .flat_map(|list| list.iter())
            .map(|&(name, index)| (fonts.join(name), index))
            .collect()
    }

    /// Noto Sans and Serif CJK collections hold Japanese, Korean, Simplified Chinese,
    /// Traditional Chinese and Hong Kong faces, in that order.
    #[cfg(any(target_os = "android", target_os = "linux"))]
    pub(super) fn candidates(script: Script, serif: bool) -> Vec<(PathBuf, u32)> {
        const DIRECTORIES: [&str; 6] = [
            "/system/fonts",
            "/usr/share/fonts/opentype/noto",
            "/usr/share/fonts/noto-cjk",
            "/usr/share/fonts/google-noto-cjk",
            "/usr/share/fonts/google-noto-sans-cjk-fonts",
            "/usr/share/fonts/google-noto-serif-cjk-fonts",
        ];
        const FALLBACKS: [&str; 3] = [
            "/system/fonts/DroidSansFallback.ttf",
            "/usr/share/fonts/truetype/wqy/wqy-microhei.ttc",
            "/usr/share/fonts/truetype/droid/DroidSansFallbackFull.ttf",
        ];
        let index = match script {
            Script::Japanese => 0,
            Script::Korean => 1,
            Script::Simplified => 2,
            Script::Traditional => 3,
        };
        let noto = preferred(serif, "NotoSerifCJK-Regular.ttc", "NotoSansCJK-Regular.ttc");
        noto.iter()
            .flat_map(|file| {
                DIRECTORIES
                    .iter()
                    .map(move |dir| (PathBuf::from(dir).join(file), index))
            })
            .chain(FALLBACKS.iter().map(|path| (PathBuf::from(path), 0)))
            .collect()
    }

    #[cfg(not(any(
        target_os = "macos",
        target_os = "ios",
        target_os = "android",
        target_os = "linux",
        windows
    )))]
    pub(super) fn candidates(_: Script, _: bool) -> Vec<(PathBuf, u32)> {
        Vec::new()
    }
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

    #[cfg(not(target_arch = "wasm32"))]
    #[test]
    fn loads_a_system_font_when_one_is_installed_and_shares_it() {
        for script in [Script::Simplified, Script::Japanese, Script::Korean] {
            let installed = system::candidates(script, false)
                .iter()
                .any(|(path, _)| path.is_file());
            let first = system::font(script, false);
            assert_eq!(first.is_some(), installed, "{script:?}");
            if let Some((data, _)) = first {
                let (again, _) = system::font(script, false).unwrap();
                assert!(Arc::ptr_eq(&data, &again));
            }
        }
    }

    #[test]
    fn recognises_scripts_by_collection_then_by_name() {
        let gb = query("Anything", Some(CidFamily::AdobeGB1));
        assert_eq!(script(&gb), Some(Script::Simplified));
        assert_eq!(script(&query("MS-Mincho", None)), Some(Script::Japanese));
        assert_eq!(
            script(&query("HYSMyeongJo-Medium", None)),
            Some(Script::Korean)
        );
        assert_eq!(script(&query("MingLiU", None)), Some(Script::Traditional));
        assert_eq!(script(&query("CenturyGothic", None)), None);
        assert!(is_serif(&query("STSong-Light", None)));
        assert!(!is_serif(&query("STHeiti", None)));
    }
}
