//! Characters of the glyph IDs in fonts that are not embedded.

use crate::GlyphId;

const FIRST: u32 = 3;
const LAST_ASCII: u32 = 97;

/// The glyph order that Arial, Times New Roman and Courier New share, from ID 3 on.
/// Other fonts agree with less of its start.
const COMMON_ORDER: &str = " !\"#$%&'()*+,-./0123456789:;<=>?@ABCDEFGHIJKLMNOPQRSTUVWXYZ[\\]^_`abcdefghijklm\
nopqrstuvwxyz{|}~ÄÅÇÉÑÖÜáàâäãåçéèêëíìîïñóòôöõúùûü†°¢£§•¶ß®©™´¨≠ÆØ∞±≤≥¥µ∂∑∏\0∫ªºΩ\
æø¿¡¬√ƒ≈∆«»…ÀÃÕŒœ–—“”‘’÷◊ÿŸ⁄€‹›\u{fb01}\u{fb02}‡∙‚„‰ÂÊÁËÈÍÎÏÌÓÔÒÚÛÙıˆ˜ˉ˘˙˚¸˝˛ˇŁł\
ŠšŽž¦ÐðÝýÞþ−×¹²³½¼¾₣ĞğİŞşĆćČčđ¯·ĂăĄąĎďĐĘęĚěĹĺĽľĿŀŃńŇňŐőŔŕŘřŚśŢţŤťŮůŰűŹźŻżΓΘΦαδεσ\
τφ‗‼ⁿ₧←↑→↓↔↕↨∟∩≡⌂⌐⌠⌡─│┌┐└┘├┤┬┴┼═║╒╓╔╕╖╗╘╙╚╛╜╝╞╟╠╡╢╣╤╥╦╧╨╩╪╫╬▀▄█▌▐░▒▓■▬▲►▼◄○◘◙☺☻☼\
♀♂♠♣♥♦♪♫Ĳĳŉ′″℅ℓ□▪▫●◦ĀāĈĉĊċĒēĔĕĖėĜĝĠġĢģĤĥĦħĨĩĪīĬĭĮįĴĵĶķĸĻļŅņŊŋŌōŎŏŖŗŜŝŦŧŨũŪūŬŭŲųŴ\
ŵŶŷſǺǻǼǽǾǿ·\u{1e80}\u{1e81}\u{1e82}\u{1e83}\u{1e84}\u{1e85}\u{1ef2}\u{1ef3}‛‾₤℮⅛\
⅜⅝⅞\0\0΄΅ΆΈΉΊΌΎΏΐΑΒΔΕΖΗΙΚΛΜΝΞΟΠΡΣΤΥΧΨΩΪΫάέήίΰβγζηθικλμνξορςυχψωϊϋόύώЁЂЃЄЅІЇЈЉЊЋЌ\
ЎЏАБВГДЕЖЗИЙКЛМНОПРСТУФХЦЧШЩЪЫЬЭЮЯабвгдежзийклмнопрстуфхцчшщъыьэюяёђѓєѕіїјљњћќўџ\
Ґґ―№π\u{5b0}\u{5b1}\u{5b2}\u{5b3}\u{5b4}\u{5b5}\u{5b6}\u{5b7}\u{5b8}\u{5b9}\u{5bb}\
\u{5bc}\u{5bd}\u{5be}\u{5bf}\u{5c0}\u{5c1}\u{5c2}\u{5c3}\u{5d0}\u{5d1}\u{5d2}\u{5d3}\
\u{5d4}\u{5d5}\u{5d6}\u{5d7}\u{5d8}\u{5d9}\u{5da}\u{5db}\u{5dc}\u{5dd}\u{5de}\u{5df}\
\u{5e0}\u{5e1}\u{5e2}\u{5e3}\u{5e4}\u{5e5}\u{5e6}\u{5e7}\u{5e8}\u{5e9}\u{5ea}\u{5f0}\
\u{5f1}";

/// How many glyph IDs of a font follow the common order.
#[derive(Clone, Copy, Debug)]
pub(crate) struct GlyphOrder {
    last: u32,
}

impl GlyphOrder {
    pub(crate) fn new(font_name: &str) -> Option<Self> {
        let name = font_name.to_ascii_lowercase().replace([' ', '-'], "");
        let is_any = |names: &[&str]| names.iter().any(|n| name.contains(n));

        if is_any(&[
            "calibri",
            "cambria",
            "candara",
            "consolas",
            "constantia",
            "corbel",
            "segoe",
            "aptos",
            "wingdings",
            "webdings",
            "symbol",
        ]) {
            return None;
        }

        let last = if is_any(&["arialunicode", "arialblack"]) {
            LAST_ASCII
        } else if is_any(&["arial", "timesnewroman", "couriernew"]) {
            u32::MAX
        } else if is_any(&["verdana", "tahoma", "georgia"]) {
            259
        } else {
            LAST_ASCII
        };

        Some(Self { last })
    }

    pub(crate) fn character(self, glyph: GlyphId) -> Option<char> {
        let id = glyph.to_u32();

        if id > self.last {
            return None;
        }

        COMMON_ORDER
            .chars()
            .nth(id.checked_sub(FIRST)? as usize)
            .filter(|c| *c != '\0')
    }
}

#[cfg(test)]
mod tests {
    use super::GlyphOrder;
    use crate::GlyphId;

    fn character(font: &str, id: u32) -> Option<char> {
        GlyphOrder::new(font)?.character(GlyphId::new(id))
    }

    #[test]
    fn letters_have_the_same_ids_in_common_fonts() {
        for font in [
            "ArialMT",
            "Times New Roman,Bold",
            "Verdana",
            "CenturyGothic",
        ] {
            assert_eq!(character(font, 3), Some(' '));
            assert_eq!(character(font, 36), Some('A'));
            assert_eq!(character(font, 97), Some('~'));
        }
        assert_eq!(character("Arial", 570), Some('А'));
        assert_eq!(character("Verdana", 259), Some('ă'));
    }

    #[test]
    fn ids_that_differ_between_fonts_stay_unknown() {
        assert_eq!(character("Verdana", 570), None);
        assert_eq!(character("Arial Unicode MS", 98), None);
        assert_eq!(character("Calibri", 36), None);
        assert_eq!(character("Arial", 0), None);
        assert_eq!(character("Arial", 60_000), None);
    }
}
