use hayro::vello_cpu::color::palette::css::WHITE;
use hayro::{PixmapSettings, RenderCache, RenderSettings, render};

use super::*;

/// Builds a file with a classic cross-reference table from numbered object bodies.
fn file(objects: &[&str]) -> Vec<u8> {
    let mut data = b"%PDF-1.7\n".to_vec();
    let mut offsets = Vec::new();
    for (i, body) in objects.iter().enumerate() {
        offsets.push(data.len());
        data.extend_from_slice(format!("{} 0 obj\n{body}\nendobj\n", i + 1).as_bytes());
    }
    let xref = data.len();
    data.extend_from_slice(
        format!("xref\n0 {}\n0000000000 65535 f \n", objects.len() + 1).as_bytes(),
    );
    for offset in offsets {
        data.extend_from_slice(format!("{offset:010} 00000 n \n").as_bytes());
    }
    data.extend_from_slice(
        format!(
            "trailer\n<< /Size {} /Root 1 0 R >>\nstartxref\n{xref}\n%%EOF\n",
            objects.len() + 1
        )
        .as_bytes(),
    );
    data
}

/// A 100 by 100 page whose annotations are objects 4 onwards.
fn page_with(catalog_extra: &str, annots: &[&str]) -> Vec<u8> {
    let refs: Vec<String> = (0..annots.len())
        .map(|i| format!("{} 0 R", i + 4))
        .collect();
    let catalog = format!("<< /Type /Catalog /Pages 2 0 R {catalog_extra} >>");
    let page = format!(
        "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 100 100] /Annots [{}] >>",
        refs.join(" ")
    );
    let mut objects = vec![
        catalog.as_str(),
        "<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
        page.as_str(),
    ];
    objects.extend_from_slice(annots);
    file(&objects)
}

fn prepared(data: Vec<u8>) -> Pdf {
    let input = crate::input::Input::from(data);
    input
        .backing
        .prepare(Pdf::new(input.data).unwrap(), "")
        .unwrap()
        .pdf
}

fn normal_appearance(pdf: &Pdf, annot: u32) -> Vec<u8> {
    let annot = pdf
        .xref()
        .get::<Dict<'_>>(ObjectIdentifier::new(annot, 0))
        .unwrap();
    selected_appearance(&annot)
        .map(|s| s.decoded().unwrap().to_vec())
        .unwrap_or_default()
}

fn pixel(pdf: &Pdf, x: u16, y: u16) -> [u8; 4] {
    let pixmap = render(
        &pdf.pages()[0],
        &RenderCache::new(),
        crate::fonts::settings(),
        &RenderSettings::default(),
        &PixmapSettings {
            bg_color: WHITE,
            ..Default::default()
        },
    );
    let index = (usize::from(y) * usize::from(pixmap.width()) + usize::from(x)) * 4;
    pixmap.data_as_u8_slice()[index..index + 4]
        .try_into()
        .unwrap()
}

fn contains(haystack: &[u8], needle: &[u8]) -> bool {
    haystack.windows(needle.len()).any(|w| w == needle)
}

#[test]
fn a_page_without_annotations_is_left_alone() {
    let data = page_with("", &[]);
    let length = data.len();
    assert_eq!(prepared(data).data().as_ref().len(), length);
}

#[test]
fn an_annotation_with_an_appearance_is_left_alone() {
    let data = file(&[
        "<< /Type /Catalog /Pages 2 0 R >>",
        "<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
        "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 100 100] /Annots [4 0 R] >>",
        "<< /Type /Annot /Subtype /Square /Rect [10 10 90 90] /AP << /N 5 0 R >> >>",
        "<< /Type /XObject /Subtype /Form /BBox [0 0 1 1] /Length 0 >>\nstream\n\nendstream",
    ]);
    let length = data.len();
    assert_eq!(prepared(data).data().as_ref().len(), length);
}

#[test]
fn draws_a_highlight_from_its_quad_points() {
    let pdf = prepared(page_with(
        "",
        &["<< /Type /Annot /Subtype /Highlight /Rect [0 0 100 100] \
           /QuadPoints [10 60 90 60 10 40 90 40] /C [1 0 0] >>"],
    ));
    assert_eq!(pixel(&pdf, 50, 50), [255, 0, 0, 255]);
    assert_eq!(pixel(&pdf, 50, 20), [255, 255, 255, 255]);
}

#[test]
fn draws_nothing_for_unusable_quad_points() {
    let pdf = prepared(page_with(
        "",
        &["<< /Type /Annot /Subtype /Highlight /Rect [0 0 100 100] \
           /QuadPoints [10 60 90 60 10] /C [1 0 0] >>"],
    ));
    assert_eq!(pixel(&pdf, 50, 50), [255, 255, 255, 255]);
}

#[test]
fn hidden_annotations_get_nothing() {
    let data = page_with(
        "",
        &["<< /Type /Annot /Subtype /Square /Rect [10 10 90 90] /F 2 >>"],
    );
    let length = data.len();
    assert_eq!(prepared(data).data().as_ref().len(), length);
}

#[test]
fn regenerates_a_stale_field_when_appearances_are_needed() {
    let pdf = prepared(page_with(
        "/AcroForm << /NeedAppearances true /DA (/Helv 10 Tf 0 g) >>",
        &[
            "<< /Type /Annot /Subtype /Widget /FT /Tx /Rect [0 0 100 20] /V (New) \
             /A#50 << /N 5 0 R >> >>",
            "<< /Type /XObject /Subtype /Form /BBox [0 0 100 20] /Length 9 >>\nstream\n(Old) Tj \nendstream",
        ],
    ));
    let content = normal_appearance(&pdf, 4);
    assert!(contains(&content, b"<4E6577>"));
    assert!(!contains(&content, b"Old"));
}

#[test]
fn keeps_a_field_appearance_unless_appearances_are_needed() {
    let data = page_with(
        "/AcroForm << /DA (/Helv 10 Tf 0 g) >>",
        &[
            "<< /Type /Annot /Subtype /Widget /FT /Tx /Rect [0 0 100 20] /V (New) \
             /AP << /N 5 0 R >> >>",
            "<< /Type /XObject /Subtype /Form /BBox [0 0 100 20] /Length 0 >>\nstream\n\nendstream",
        ],
    );
    let length = data.len();
    assert_eq!(prepared(data).data().as_ref().len(), length);
}

#[test]
fn a_password_field_never_shows_its_value() {
    let pdf = prepared(page_with(
        "/AcroForm << /DA (/Helv 10 Tf 0 g) >>",
        &["<< /Type /Annot /Subtype /Widget /FT /Tx /Ff 8192 /Rect [0 0 100 20] /V (secret) >>"],
    ));
    let content = normal_appearance(&pdf, 4);
    assert!(contains(&content, b"/Tx BMC"));
    assert!(!contains(&content, b"Tj"));
}

#[test]
fn inherits_type_value_and_appearance_from_the_parent_field() {
    let pdf = prepared(page_with(
        "/AcroForm << /Fields [5 0 R] >>",
        &[
            "<< /Type /Annot /Subtype /Widget /Parent 5 0 R /Rect [0 0 100 20] >>",
            "<< /FT /Tx /V (Kid) /DA (/Helv 0 Tf 1 0 0 rg) /Q 2 /Kids [4 0 R] /Parent 5 0 R >>",
        ],
    ));
    let content = normal_appearance(&pdf, 4);
    assert!(contains(&content, b"<4B6964>"));
    assert!(contains(&content, b"1 0 0 rg"));
}

#[test]
fn checks_a_box_whose_value_names_its_on_state() {
    let pdf = prepared(page_with(
        "",
        &[
            "<< /Type /Annot /Subtype /Widget /FT /Btn /V /Agree /Rect [0 0 20 20] \
           /MK << /BC [0 0 0] >> >>",
        ],
    ));
    let annot = pdf
        .xref()
        .get::<Dict<'_>>(ObjectIdentifier::new(4, 0))
        .unwrap();
    assert_eq!(annot.get::<Name<'_>>(b"AS").as_deref(), Some(&b"Agree"[..]));
    let content = normal_appearance(&pdf, 4);
    assert!(contains(&content, b"<34> Tj"));
}

#[test]
fn selects_a_radio_button_whose_states_have_no_streams() {
    let pdf = prepared(page_with(
        "",
        &[
            "<< /Type /Annot /Subtype /Widget /Parent 5 0 R /Rect [0 0 20 20] \
             /AP << /N << /B null /Off null >> >> >>",
            "<< /FT /Btn /Ff 49152 /V /B /Kids [4 0 R] >>",
        ],
    ));
    let annot = pdf
        .xref()
        .get::<Dict<'_>>(ObjectIdentifier::new(4, 0))
        .unwrap();
    assert_eq!(annot.get::<Name<'_>>(b"AS").as_deref(), Some(&b"B"[..]));
    assert!(contains(&normal_appearance(&pdf, 4), b"<6C> Tj"));
}

#[test]
fn hides_annotations_on_a_hidden_layer() {
    let catalog = "/OCProperties << /OCGs [6 0 R 7 0 R] /D << /OFF [7 0 R] >> >>";
    let square = |layer: u32, x: u32| {
        format!(
            "<< /Type /Annot /Subtype /Square /Rect [{x} 10 {} 90] /IC [0 0 1] /C [] /O#43 {layer} 0 R >>",
            x + 40
        )
    };
    let (visible, hidden) = (square(6, 5), square(7, 55));
    let pdf = prepared(page_with(
        catalog,
        &[
            visible.as_str(),
            hidden.as_str(),
            "<< /Type /OCG /Name (On) >>",
            "<< /Type /OCG /Name (Off) >>",
        ],
    ));
    assert_eq!(pixel(&pdf, 25, 50), [0, 0, 255, 255]);
    assert_eq!(pixel(&pdf, 75, 50), [255, 255, 255, 255]);
}

#[test]
fn hides_existing_appearances_on_a_hidden_layer() {
    let pdf = prepared(page_with(
        "/OCProperties << /OCGs [6 0 R] /D << /OFF [6 0 R] >> >>",
        &[
            "<< /Type /Annot /Subtype /Square /Rect [10 10 90 90] /OC 6 0 R /AP << /N 5 0 R >> >>",
            "<< /Type /XObject /Subtype /Form /BBox [0 0 1 1] /Length 15 >>\nstream\n0 0 1 1 re f   \nendstream",
            "<< /Type /OCG /Name (Off) >>",
        ],
    ));
    assert_eq!(normal_appearance(&pdf, 4), b"0 0 1 1 re f   ");
    assert_eq!(pixel(&pdf, 50, 50), [255, 255, 255, 255]);
}

#[test]
fn rotates_a_widget_by_its_rotation_entry() {
    let pdf = prepared(page_with(
        "",
        &[
            "<< /Type /Annot /Subtype /Widget /FT /Tx /Rect [0 0 20 100] /V (x) \
           /MK << /R 90 /BG [0 1 0] >> >>",
        ],
    ));
    let annot = pdf
        .xref()
        .get::<Dict<'_>>(ObjectIdentifier::new(4, 0))
        .unwrap();
    let stream = selected_appearance(&annot).unwrap();
    assert_eq!(
        stream.dict().get::<[f64; 4]>(b"BBox"),
        Some([0., 0., 100., 20.])
    );
    assert_eq!(pixel(&pdf, 10, 50), [0, 255, 0, 255]);
}

#[test]
fn survives_cycles_and_oversized_input() {
    let long_value = format!("({})", "W ".repeat(50_000));
    let comb = format!(
        "<< /Type /Annot /Subtype /Widget /FT /Tx /Ff 16777216 /MaxLen 999999999 \
         /Rect [0 0 100 20] /V {long_value} >>"
    );
    let multiline = format!(
        "<< /Type /Annot /Subtype /Widget /FT /Tx /Ff 4096 /Rect [0 0 100 100] /V {long_value} >>"
    );
    let ink_points = "1 2 ".repeat(200_000);
    let ink =
        format!("<< /Type /Annot /Subtype /Ink /Rect [0 0 100 100] /InkList [[{ink_points}]] >>");
    let pdf = prepared(page_with(
        "",
        &[
            "<< /Type /Annot /Subtype /Widget /Parent 4 0 R /FT /Tx /Rect [0 0 1 1] >>",
            comb.as_str(),
            multiline.as_str(),
            ink.as_str(),
            "<< /Type /Annot /Subtype /Square /Rect [0 0 0 0] >>",
            "<< /Type /Annot /Subtype /Square /Rect [0 0 1e300 1e300] /BS << /W 1e30 >> >>",
            "<< /Type /Annot /Subtype /Highlight /Rect [0 0 9 9] /QuadPoints [1 1 1 1 1 1 1 1] >>",
        ],
    ));
    assert!(pdf.data().as_ref().len() < 8 << 20);
    assert!(contains(&normal_appearance(&pdf, 5), b"Tj"));
    pixel(&pdf, 0, 0);
}

#[test]
fn extends_a_file_with_a_cross_reference_stream() {
    let objects = [
        "<< /Type /Catalog /Pages 2 0 R >>",
        "<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
        "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 100 100] /Annots [4 0 R] >>",
        "<< /Type /Annot /Subtype /Square /Rect [10 10 90 90] /IC [0 1 0] >>",
    ];
    let mut data = b"%PDF-1.7\n".to_vec();
    let mut offsets = Vec::new();
    for (i, body) in objects.iter().enumerate() {
        offsets.push(data.len());
        data.extend_from_slice(format!("{} 0 obj\n{body}\nendobj\n", i + 1).as_bytes());
    }
    let xref = data.len();
    let mut rows = vec![0u8, 0, 0, 0, 0, 0xFF, 0xFF];
    for offset in offsets {
        rows.push(1);
        rows.extend_from_slice(&(offset as u32).to_be_bytes());
        rows.extend_from_slice(&[0, 0]);
    }
    data.extend_from_slice(
        format!(
            "5 0 obj\n<< /Type /XRef /Size 6 /W [1 4 2] /Root 1 0 R /Length {} >>\nstream\n",
            rows.len() + 7
        )
        .as_bytes(),
    );
    rows.extend_from_slice(&[1]);
    rows.extend_from_slice(&(xref as u32).to_be_bytes());
    rows.extend_from_slice(&[0, 0]);
    data.extend_from_slice(&rows);
    data.extend_from_slice(format!("\nendstream\nendobj\nstartxref\n{xref}\n%%EOF\n").as_bytes());
    let pdf = prepared(data);
    assert_eq!(pixel(&pdf, 50, 50), [0, 255, 0, 255]);
}

#[test]
fn falls_back_when_the_cross_reference_is_broken() {
    let mut data = page_with(
        "",
        &["<< /Type /Annot /Subtype /Square /Rect [10 10 90 90] /IC [0 1 0] >>"],
    );
    let at = data.windows(9).rposition(|w| w == b"startxref").unwrap();
    data.truncate(at);
    data.extend_from_slice(b"startxref\n12\n%%EOF\n");
    let pdf = prepared(data);
    assert_eq!(pixel(&pdf, 50, 50), [0, 255, 0, 255]);
}

fn has_dark_pixel(pdf: &Pdf, xs: std::ops::Range<u16>, ys: std::ops::Range<u16>) -> bool {
    ys.clone()
        .any(|y| xs.clone().any(|x| pixel(pdf, x, y)[0] < 100))
}

fn system_font_for(c: char) -> bool {
    use crate::fonts::{Face, Script, Style, candidates, script_of};
    candidates(script_of(c).unwrap_or(Script::Latin), Style::Sans)
        .into_iter()
        .any(|id| Face::load(id).is_some_and(|face| face.glyph(c).is_some()))
}

#[test]
fn draws_a_cyrillic_field_value_with_a_system_font_or_boxes() {
    let pdf = prepared(page_with(
        "/AcroForm << /DR << /Font << /Helv 5 0 R >> >> >>",
        &[
            "<< /Type /Annot /Subtype /Widget /FT /Tx /Rect [10 40 90 60] /DA (/Helv 12 Tf 0 g) /V <FEFF041604430439> >>",
            "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /Encoding /WinAnsiEncoding >>",
        ],
    ));
    let appearance = String::from_utf8_lossy(&normal_appearance(&pdf, 4)).into_owned();
    if system_font_for('Ж') {
        assert!(appearance.contains("Tj"), "{appearance}");
    } else {
        assert!(appearance.contains(" re"), "{appearance}");
    }
    assert!(has_dark_pixel(&pdf, 12..40, 44..56));
}

/// A page that shows code 0xC0 of a non-embedded Arial whose encoding gives it `glyph`.
fn page_with_arial(glyph: &str) -> Vec<u8> {
    let font = format!(
        "<< /Type /Font /Subtype /TrueType /BaseFont /ArialMT /FirstChar 192 /LastChar 192 /Widths [700] \
         /Encoding << /BaseEncoding /WinAnsiEncoding /Differences [192 /{glyph}] >> >>"
    );
    file(&[
        "<< /Type /Catalog /Pages 2 0 R >>",
        "<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
        "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 100 100] /Resources << /Font << /F1 4 0 R >> >> /Contents 5 0 R >>",
        &font,
        "<< /Length 31 >>\nstream\nBT /F1 60 Tf 10 30 Td <C0> Tj ET\nendstream",
    ])
}

#[test]
fn draws_non_embedded_cyrillic_with_a_system_font() {
    let data = page_with_arial("afii10024");
    let length = data.len();
    let pdf = prepared(data);
    assert_eq!(pdf.data().as_ref().len(), length, "the file stays as it is");
    if system_font_for('Ж') {
        assert!(has_dark_pixel(&pdf, 12..50, 40..65));
    }
}

/// A page that shows `text` in a font that is not embedded, with `font` as its entries.
fn page_with_font(font: &str, text: &str) -> Pdf {
    let content = format!("BT /F1 60 Tf 10 30 Td {text} Tj ET");
    prepared(file(&[
        "<< /Type /Catalog /Pages 2 0 R >>",
        "<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
        "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 100 100] /Resources << /Font << /F1 4 0 R >> >> /Contents 5 0 R >>",
        &format!("<< /Type /Font {font} >>"),
        &format!(
            "<< /Length {} >>\nstream\n{content}\nendstream",
            content.len()
        ),
    ]))
}

fn pixels(pdf: &Pdf) -> Vec<[u8; 4]> {
    (0..100)
        .flat_map(|y| (0..100).map(move |x| pixel(pdf, x, y)))
        .collect()
}

#[test]
fn a_missing_letter_does_not_change_the_font_of_the_others() {
    const ENCODING: &str = "/Encoding << /Differences [1 /afii10024] >>";
    for base_font in ["Times-Bold", "Courier", "Helvetica-Oblique"] {
        let simple = format!("/Subtype /Type1 /BaseFont /{base_font}");
        let plain = page_with_font(&simple, "(R)");
        let with_missing = page_with_font(&format!("{simple} {ENCODING}"), "(R)");
        assert!(pixels(&plain) == pixels(&with_missing), "{base_font}");
    }
}

/// A composite font that says nothing about the characters of its glyph IDs.
fn glyph_ids(base_font: &str) -> String {
    format!(
        "/Subtype /Type0 /BaseFont /{base_font} /Encoding /Identity-H /DescendantFonts [<< /Type /Font /Subtype /CIDFontType2 /BaseFont /{base_font} /CIDSystemInfo << /Registry (Adobe) /Ordering (Identity) /Supplement 0 >> /DW 722 >>]"
    )
}

#[test]
fn glyph_ids_of_a_font_that_is_not_embedded_give_its_letters() {
    let ids = page_with_font(&glyph_ids("ArialMT"), "<0035>");
    let letter = page_with_font("/Subtype /TrueType /BaseFont /ArialMT", "(R)");
    assert!(pixels(&ids) == pixels(&letter));
    let text = crate::text::extract(&ids.pages()[0]).unwrap();
    assert!(text.starts_with(br#"{"text":"R""#));

    let cyrillic = page_with_font(&glyph_ids("ArialMT"), "<0240>");
    if system_font_for('Ж') {
        assert!(has_dark_pixel(&cyrillic, 12..55, 30..70));
    }
    let unknown = page_with_font(&glyph_ids("Calibri"), "<0035>");
    assert!(!has_dark_pixel(&unknown, 0..100, 0..100), "a wrong letter");
}

#[test]
fn only_a_copy_of_the_glyph_ids_is_no_unicode_map() {
    for (map, expected) in [("<0041> 65", "A"), ("<0003> 3 <0035> 53", "R")] {
        let map = format!("begincmap 2 begincidchar {map} endcidchar endcmap");
        let code = if expected == "A" { "0041" } else { "0035" };
        let content = format!("BT /F1 60 Tf 10 30 Td <{code}> Tj ET");
        let stream =
            |data: &str| format!("<< /Length {} >>\nstream\n{data}\nendstream", data.len());
        let pdf = prepared(file(&[
            "<< /Type /Catalog /Pages 2 0 R >>",
            "<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
            "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 100 100] /Resources << /Font << /F1 4 0 R >> >> /Contents 5 0 R >>",
            &format!(
                "<< /Type /Font {} /ToUnicode 6 0 R >>",
                glyph_ids("ArialMT")
            ),
            &stream(&content),
            &stream(&map),
        ]));
        let text = crate::text::extract(&pdf.pages()[0]).unwrap();
        let start = format!(r#"{{"text":"{expected}""#);
        assert!(
            text.starts_with(start.as_bytes()),
            "{}",
            String::from_utf8_lossy(&text)
        );
    }
}

#[test]
fn keeps_every_letter_of_a_glyph_name() {
    let pdf = prepared(page_with_arial("f_f_i"));
    let text = crate::text::extract(&pdf.pages()[0]).unwrap();
    assert!(text.starts_with(br#"{"text":"ffi""#));
    if system_font_for('f') {
        assert!(
            has_dark_pixel(&pdf, 10..50, 30..75),
            "draws the first letter"
        );
    }
}

#[test]
fn leaves_fonts_that_the_standard_fonts_can_draw() {
    let data = page_with_arial("Aacute");
    let length = data.len();
    assert_eq!(prepared(data).data().as_ref().len(), length);
}

#[test]
fn value_array_and_font_cycles_stop_at_the_widget() {
    let data = file(&[
        "<< /Type /Catalog /Pages 2 0 R >>",
        "<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
        "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 100 100] /Annots [4 0 R] /Resources << /Font << /F 7 0 R >> >> >>",
        "<< /Subtype /Widget /Parent 5 0 R /Rect [0 0 100 100] /V 6 0 R /MK << /BG [0 1 0] >> >>",
        "<< /FT /Tx /Parent 4 0 R /Kids [5 0 R 4 0 R] >>",
        "[6 0 R]",
        "<< /Type /Font /Subtype /Type0 /DescendantFonts [7 0 R] /FontDescriptor 7 0 R /FontFile 7 0 R >>",
    ]);
    let pdf = prepared(data);
    assert_eq!(pixel(&pdf, 50, 50), [0, 255, 0, 255]);
}

#[test]
fn refuse_impossible_geometry_and_excessive_wave_segments() {
    let quads = "0 1 999999 1 0 0 999999 0 ".repeat(40);
    let wave = format!("<< /Subtype /Squiggly /Rect [0 0 100 10] /QuadPoints [{quads}] >>");
    let input = page_with(
        "",
        &[
            "<< /Subtype /Widget /FT /Tx /Rect [0 0 1e300 8] /V (value) >>",
            "<< /Subtype /Circle /Rect [0 0 999999999 999999999] >>",
            "<< /Subtype /Line /Rect [0 0 100 10] /L [1 2 3 1e300] >>",
            "<< /Subtype /Square /Rect [0 0 NaN 4] >>",
            &wave,
        ],
    );
    let original_len = input.len();
    assert_eq!(prepared(input).data().as_ref().len(), original_len);
}

#[test]
fn oversized_trailer_size_does_not_reuse_or_wrap_object_numbers() {
    let data = page_with("", &["<< /Subtype /Square /Rect [1 1 8 8] /IC [1 0 0] >>"]);
    let start = data.windows(7).position(|v| v == b"/Size 5").unwrap();
    let mut malformed = data.clone();
    malformed.splice(start..start + 7, b"/Size 4294967295".iter().copied());
    let original_len = malformed.len();
    assert_eq!(prepared(malformed).data().as_ref().len(), original_len);
    let mut undersized = data;
    undersized[start + 6] = b'1';
    let pdf = prepared(undersized);
    assert!(!normal_appearance(&pdf, 4).is_empty());
}

#[test]
fn many_long_inherited_values_have_a_document_budget() {
    let value = " ".repeat(20_000);
    let parent = format!("<< /FT /Tx /V ({value}) >>");
    let mut objects = vec![
        "<< /Type /Catalog /Pages 2 0 R /AcroForm << /NeedAppearances true >> >>",
        "<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
    ];
    let ids = (5..2005).map(|id| format!("{id} 0 R ")).collect::<String>();
    let page = format!("<< /Type /Page /Parent 2 0 R /MediaBox [0 0 100 100] /Annots [{ids}] >>");
    objects.extend([page.as_str(), parent.as_str()]);
    objects.extend(std::iter::repeat_n(
        "<< /Subtype /Widget /Rect [1 1 99 99] /Parent 4 0 R >>",
        2000,
    ));
    objects[104] = "<< /Subtype /Widget /Rect [1 1 99 99] /Parent 4 0 R /AP << /N 2005 0 R >> >>";
    objects.push("<< /Type /XObject /Subtype /Form /BBox [0 0 98 98] /Length 9 >>\nstream\n(Old) Tj \nendstream");
    let pdf = prepared(file(&objects));
    assert!(!normal_appearance(&pdf, 5).is_empty());
    assert!(!normal_appearance(&pdf, 104).is_empty());
    assert!(contains(&normal_appearance(&pdf, 105), b"Old"));
    assert!(normal_appearance(&pdf, 2004).is_empty());
}

#[test]
fn comb_quadding_positions_whole_cells() {
    for (q, x) in [(0, 0), (1, 25), (2, 75)] {
        let widget = format!(
            "<< /Subtype/Widget /FT/Tx /Rect[0 0 100 20] /Ff 16777216 /MaxLen 4 /V(A) /Q {q} >>"
        );
        let pdf = prepared(page_with(
            "/AcroForm << /DA (/Helv 10 Tf 0 g) >>",
            &[&widget],
        ));
        assert!(has_dark_pixel(&pdf, x + 8..x + 17, 85..95), "Q={q}");
    }
}

#[test]
fn list_uses_form_quadding_unless_overridden() {
    let widget = |q: &str| format!("<< /Subtype/Widget /FT/Ch /Rect[0 0 100 40] /Opt[(A)] {q} >>");
    let pdf = prepared(page_with(
        "/AcroForm << /Q 2 >>",
        &[&widget(""), &widget("/Q 2"), &widget("/Q 0")],
    ));
    assert_eq!(normal_appearance(&pdf, 4), normal_appearance(&pdf, 5));
    assert_ne!(normal_appearance(&pdf, 4), normal_appearance(&pdf, 6));
}

#[test]
fn replaces_escaped_keys_and_preserves_unrelated_spellings() {
    let raw = b"<</A#53/Off/Base#46ont/Arial/T#20x(abc)>>";
    assert_eq!(
        rewritten(raw, &[b"AS", b"BaseFont"], b"/AS/Yes").unwrap(),
        b"<</T#20x (abc)/AS/Yes>>"
    );
}

#[test]
fn oversized_ink_keeps_the_completed_appearance() {
    let ink = format!(
        "<< /Subtype/Ink /Rect[0 0 100 100] /InkList[[{}]] >>",
        "10 10 90 90 ".repeat(400)
    );
    let mut data = page_with(
        "",
        &[
            "<< /Subtype/Ink /Rect[0 0 100 100] /InkList[[1 1 50 50]] >>",
            &ink,
        ],
    );
    let pdf = Pdf::new(data.clone()).unwrap();
    let tail = generate(&pdf, vec![(0, false)], 4096).unwrap();
    assert!(tail.len() <= 4096);
    data.extend(tail);
    let updated = Pdf::new(data).unwrap();
    assert!(!normal_appearance(&updated, 4).is_empty());
    assert!(normal_appearance(&updated, 5).is_empty());
}

#[test]
fn update_reserves_room_for_shared_fonts_and_xref() {
    let data = page_with(
        "",
        &[
            "<< /Subtype/Widget /FT/Tx /Rect[0 0 100 20] /V<FEFF0416> >>",
            "<< /Subtype/Widget /FT/Tx /Rect[0 20 100 40] /V<FEFF04160443> >>",
        ],
    );
    let pdf = Pdf::new(data.clone()).unwrap();
    let mut writer = Writer::new(&pdf, 4096).unwrap();
    let form = fields::AcroForm::new(&Dict::default());
    for id in 4..=5 {
        let id = ObjectIdentifier::new(id, 0);
        let annot = pdf.xref().get::<Dict<'_>>(id).unwrap();
        let job = job(id, &annot, &form).unwrap();
        if id.obj_number == 5 {
            writer.budget = writer.update.size_bound(0) + 1;
        }
        assert_eq!(writer.append(|w| w.job(&job)), Some(id.obj_number == 4));
    }
    let tail = writer.finish().unwrap();
    assert!(tail.len() <= 4096);
    let updated = Pdf::new([data, tail].concat()).unwrap();
    assert!(!normal_appearance(&updated, 4).is_empty());
    assert!(normal_appearance(&updated, 5).is_empty());
}

#[test]
fn custom_cmap_without_code_zero() {
    let encoding = "begincmap\n1 begincodespacerange <8100><81FF> endcodespacerange\n1 begincidchar <8141> 34 endcidchar\nendcmap";
    let unicode = to_unicode_cmap([(0x8141, 'Ж')].into_iter());
    let stream = |text: &str| format!("<< /Length {} >>\nstream\n{text}\nendstream", text.len());
    let data = file(&[
        "<< /Type/Catalog /Pages 2 0 R /AcroForm << /DR << /Font << /F 5 0 R >> >> >> >>",
        "<< /Type/Pages /Kids [3 0 R] /Count 1 >>",
        "<< /Type/Page /Parent 2 0 R /MediaBox [0 0 100 100] /Resources << /Font << /F 5 0 R >> >> /Annots [4 0 R] >>",
        "<< /Subtype/Widget /FT/Tx /Rect[0 0 100 20] /DA (/F 12 Tf 0 g) /V <FEFF0416> >>",
        "<< /Type/Font /Subtype/Type0 /BaseFont/ArialMT /Encoding 6 0 R /DescendantFonts [7 0 R] /ToUnicode 8 0 R >>",
        &stream(encoding),
        "<< /Type/Font /Subtype/CIDFontType2 /BaseFont/ArialMT /CIDSystemInfo << /Registry(Adobe) /Ordering(Identity) /Supplement 0 >> >>",
        &stream(std::str::from_utf8(&unicode).unwrap()),
    ]);
    let pdf = prepared(data);
    assert!(contains(&normal_appearance(&pdf, 4), b"<8141>"));
    if system_font_for('Ж') {
        assert!(has_dark_pixel(&pdf, 0..20, 80..100));
    }
}
