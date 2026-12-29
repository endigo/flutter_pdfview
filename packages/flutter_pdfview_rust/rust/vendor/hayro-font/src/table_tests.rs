#[allow(dead_code)]
#[path = "generated/mod.rs"]
mod tables;

use super::generated::*;

#[test]
fn glyph_names_round_trip() {
    for (&name, &value) in tables::glyph_names::GLYPH_NAMES.entries() {
        assert_eq!(glyph_names::get(name), Some(value));
    }
    for (&ch, &name) in tables::glyph_names::REVERSE_GLYPH_NAMES.entries() {
        assert_eq!(glyph_names::get_reverse(ch), Some(name));
    }
    for (&name, &value) in tables::tex_glyph_names::TEX_GLYPH_NAMES.entries() {
        assert_eq!(tex_glyph_names::get(name), Some(value));
    }
    for (&name, &value) in tables::zapf_dings::GLYPH_NAMES.entries() {
        assert_eq!(zapf_dings::glyph_name_to_unicode(name), Some(value));
    }
    assert_eq!(glyph_names::get_reverse('🙂'), None);
    assert_eq!(glyph_names::get("not-a-glyph"), None);
}

#[test]
fn every_byte_and_missing_encoding() {
    macro_rules! check {
        ($module:ident, $table:ident, $fallback:expr) => {
            for code in 0..=255 {
                let expected = tables::$module::$table
                    .get(&code)
                    .copied()
                    .or_else(|| $fallback(code));
                assert_eq!($module::get(code), expected);
            }
        };
    }
    check!(standard, STANDARD, |_| None);
    check!(symbol, SYMBOL, |_| None);
    check!(mac_roman, MAC_ROMAN, |_| None);
    check!(mac_os_roman, MAC_OS_ROMAN, |_| None);
    check!(mac_expert, MAC_EXPERT, |_| None);
    check!(zapf_dings, ZAPF_DING_BATS, |_| None);
    check!(win_ansi, WIN_ANSI, |code| (code > 40).then_some("bullet"));
    for (&name, &value) in tables::mac_roman::MAC_ROMAN_INVERSE.entries() {
        assert_eq!(mac_roman::get_inverse(name), Some(value));
    }
    for (&name, &value) in tables::mac_os_roman::MAC_OS_ROMAN_INVERSE.entries() {
        assert_eq!(mac_os_roman::get_inverse(name), Some(value));
    }
}
