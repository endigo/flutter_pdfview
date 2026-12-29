#[path = "generated/metrics.rs"]
pub(crate) mod metrics;

include!(concat!(env!("OUT_DIR"), "/tables.rs"));

struct Strings {
    text: &'static str,
    offsets: &'static [u16],
}

impl Strings {
    fn get(&self, id: u16) -> Option<&'static str> {
        let end = usize::from(id);
        let start = end.checked_sub(1)?;
        self.text
            .get(usize::from(self.offsets[start])..usize::from(self.offsets[end]))
    }
}

pub(crate) struct Named {
    key: u64,
    disps: &'static [(u32, u32)],
    entries: &'static [(u16, u16)],
}

impl Named {
    pub(crate) fn get(&self, name: &str) -> Option<u16> {
        let hash = phf_shared::hash(name, &self.key);
        let i = phf_shared::get_index(&hash, self.disps, self.entries.len());
        let (key, value) = self.entries[i as usize];
        (NAMES.get(key)? == name).then_some(value)
    }
}

pub(crate) mod glyph_names {
    use super::*;

    pub(crate) fn get(name: &str) -> Option<&'static str> {
        UNICODE.get(GLYPH_NAMES.get(name)?)
    }

    pub(crate) fn get_reverse(unicode: char) -> Option<&'static str> {
        let code = u16::try_from(unicode).ok()?;
        let i = REVERSE.binary_search_by_key(&code, |entry| entry.0).ok()?;
        NAMES.get(REVERSE[i].1)
    }
}

pub(crate) mod tex_glyph_names {
    use super::*;

    pub(crate) fn get(name: &str) -> Option<&'static str> {
        UNICODE.get(TEX_GLYPH_NAMES.get(name)?)
    }
}

macro_rules! encoding {
    ($module:ident, $codes:ident, $($extra:item)*) => {
        pub(crate) mod $module {
            use super::*;

            pub(crate) fn get(code: u8) -> Option<&'static str> {
                NAMES.get($codes[usize::from(code)])
            }

            $($extra)*
        }
    };
}

encoding!(standard, STANDARD,);
encoding!(symbol, SYMBOL,);
encoding!(mac_expert, MAC_EXPERT,);
encoding!(
    mac_roman,
    MAC_ROMAN,
    pub(crate) fn get_inverse(name: &str) -> Option<u8> {
        MAC_INVERSE.get(name).map(|code| code as u8)
    }
);
encoding!(
    mac_os_roman,
    MAC_OS_ROMAN,
    pub(crate) fn get_inverse(name: &str) -> Option<u8> {
        MAC_OS_INVERSE.get(name).map(|code| code as u8)
    }
);
encoding!(
    zapf_dings,
    ZAPF_DING_BATS,
    pub(crate) fn glyph_name_to_unicode(name: &str) -> Option<char> {
        char::from_u32(u32::from(DINGBATS.get(name)?))
    }
);

pub(crate) mod win_ansi {
    use super::*;

    pub(crate) fn get(code: u8) -> Option<&'static str> {
        NAMES
            .get(WIN_ANSI[usize::from(code)])
            .or((code > 40).then_some("bullet"))
    }
}
