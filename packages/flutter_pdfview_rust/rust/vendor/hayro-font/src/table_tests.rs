#[path = "../tables/mod.rs"]
mod tables;

use super::generated::*;

#[test]
fn glyph_names_round_trip() {
    for &(name, value) in tables::glyph_names::GLYPH_NAMES {
        assert_eq!(glyph_names::get(name), Some(value));
    }
    for &(ch, name) in tables::glyph_names::REVERSE_GLYPH_NAMES {
        assert_eq!(glyph_names::get_reverse(ch), Some(name));
    }
    for &(name, value) in tables::tex_glyph_names::TEX_GLYPH_NAMES {
        assert_eq!(tex_glyph_names::get(name), Some(value));
    }
    for &(name, value) in tables::zapf_dings::GLYPH_NAMES {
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
                    .iter()
                    .find(|&&(key, _)| key == code)
                    .map(|&(_, value)| value)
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
    for &(name, value) in tables::mac_roman::MAC_ROMAN_INVERSE {
        assert_eq!(mac_roman::get_inverse(name), Some(value));
    }
    for &(name, value) in tables::mac_os_roman::MAC_OS_ROMAN_INVERSE {
        assert_eq!(mac_os_roman::get_inverse(name), Some(value));
    }
}

#[test]
fn all_standard_font_widths_are_exact() {
    macro_rules! check {
        ($($font:ident),*) => {$(
            for &(name, width) in tables::metrics::$font {
                assert_eq!(metrics::$font.get(name).map(f32::from), Some(width));
            }
            assert_eq!(metrics::$font.get("not-a-glyph"), None);
        )*};
    }
    check!(
        COURIER,
        COURIER_BOLD,
        COURIER_BOLD_OBLIQUE,
        COURIER_OBLIQUE,
        HELVETICA,
        HELVETICA_BOLD,
        HELVETICA_BOLD_OBLIQUE,
        HELVETICA_OBLIQUE,
        TIMES_ROMAN,
        TIMES_BOLD,
        TIMES_ITALIC,
        TIMES_BOLD_ITALIC,
        SYMBOL,
        ZAPF_DING_BATS
    );
}
