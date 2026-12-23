use hayro::hayro_syntax::Pdf;
use hayro::hayro_syntax::object::ObjectIdentifier;
use hayro_font::StandardFont;

use super::*;

fn shaped(fonts: Option<&Dict<'_>>, name: &[u8], text: &str) -> Vec<Cluster> {
    let library = FontLibrary::default();
    let mut typesetter = Typesetter::new(&library, fonts, name);
    typesetter.shape(text, true).unwrap()
}

fn sources(typesetter: &Typesetter<'_, '_>, clusters: &[Cluster]) -> Vec<FontSource> {
    clusters
        .iter()
        .flat_map(|c| &c.marks)
        .filter_map(|mark| match mark {
            Mark::Glyph { slot, .. } => Some(typesetter.slots[*slot].clone()),
            Mark::Missing { .. } => None,
        })
        .collect()
}

fn has_missing(clusters: &[Cluster]) -> bool {
    clusters
        .iter()
        .flat_map(|c| &c.marks)
        .any(|mark| matches!(mark, Mark::Missing { .. }))
}

fn system_font_for(c: char) -> bool {
    let script = fonts::script_of(c).unwrap_or(Script::Latin);
    fonts::candidates(script, Style::Sans)
        .into_iter()
        .any(|id| Face::load(id).is_some_and(|face| face.glyph(c).is_some()))
}

#[test]
fn draws_every_polish_letter() {
    let clusters = shaped(None, b"Helv", "Zażółć gęślą jaźń ŁÓDŹ");
    assert!(!has_missing(&clusters));
    assert_eq!(clusters.len(), "Zażółć gęślą jaźń ŁÓDŹ".chars().count());
}

#[test]
fn composes_latin_letters_from_standard_accents() {
    let library = FontLibrary::default();
    let mut typesetter = Typesetter::new(&library, None, b"Helv");
    let (marks, advance) = typesetter.composed('ą').unwrap();
    assert_eq!(marks.len(), 2);
    assert!(advance > 500.);
    let (capital, _) = typesetter.composed('Ż').unwrap();
    assert!(matches!(capital[1], Mark::Glyph { dy, .. } if dy == typesetter.capital_raise));
    let (dotless, _) = typesetter.composed('ǐ').unwrap();
    assert!(matches!(
        dotless[0],
        Mark::Glyph {
            text: '\u{131}',
            ..
        }
    ));
}

#[test]
fn shows_a_box_where_no_font_has_the_glyph() {
    let library = FontLibrary::default();
    let mut typesetter = Typesetter::new(&library, None, b"Helv");
    let clusters = typesetter.shape("a\u{10FFFD}b", false).unwrap();
    assert_eq!(clusters.len(), 3);
    assert!(matches!(clusters[1].marks[..], [Mark::Missing { .. }]));
    let mut stream = AppearanceStream::new([0., 0., 100., 20.]);
    typesetter.draw_line(&mut stream, &clusters, 2., 5., 10., &Color::Gray(0.));
    let content = String::from_utf8_lossy(&stream.content.0).into_owned();
    let ops: Vec<&str> = content.split_whitespace().collect();
    assert!(ops.contains(&"re") && ops.contains(&"S"), "{content}");
}

#[test]
fn takes_cyrillic_from_a_system_font() {
    if !system_font_for('Ж') {
        return;
    }
    let library = FontLibrary::default();
    let mut typesetter = Typesetter::new(&library, None, b"Helv");
    let clusters = typesetter.shape("Жук", false).unwrap();
    assert!(!has_missing(&clusters));
    assert!(
        sources(&typesetter, &clusters)
            .iter()
            .all(|s| matches!(s, FontSource::System(_)))
    );
    let mut stream = AppearanceStream::new([0., 0., 100., 20.]);
    typesetter.draw_line(&mut stream, &clusters, 2., 5., 10., &Color::Gray(0.));
    assert_eq!(
        stream
            .system_glyphs
            .values()
            .map(|g| g.len())
            .sum::<usize>(),
        3
    );
}

#[test]
fn keeps_latin_in_the_standard_font_beside_other_scripts() {
    let library = FontLibrary::default();
    let mut typesetter = Typesetter::new(&library, None, b"Helv");
    let clusters = typesetter.shape("Anna", false).unwrap();
    assert!(
        sources(&typesetter, &clusters)
            .iter()
            .all(|s| *s == FontSource::Standard("Helvetica"))
    );
}

#[test]
fn wraps_at_spaces_line_breaks_and_long_words() {
    let fonts =
        Dict::from_bytes(b"<</Cour <</Type/Font/Subtype/Type1/BaseFont/Courier>>>>").unwrap();
    let clusters = shaped(Some(&fonts), b"Cour", "aaa bbb\nccccccc");
    assert!(
        clusters
            .iter()
            .all(|c| c.kind == Kind::Break || c.advance == 600. || c.kind == Kind::Space)
    );
    let lines = wrap(&clusters, 600. * 4., 10);
    assert_eq!(lines, [0..3, 4..7, 8..12, 12..15]);
    assert_eq!(wrap(&clusters, 600. * 4., 2).len(), 2);
}

#[test]
fn joins_and_reorders_arabic() {
    if !system_font_for('\u{628}') {
        return;
    }
    let library = FontLibrary::default();
    let mut typesetter = Typesetter::new(&library, None, b"Helv");
    let clusters = typesetter
        .shape("\u{633}\u{644}\u{627}\u{645}", false)
        .unwrap();
    assert_eq!(clusters.len(), 3);
    assert!(!has_missing(&clusters));
}

/// A file whose object 4 is a font resource dictionary that holds Helvetica's built-in program as an embedded font.
fn embedded_font_file() -> Vec<u8> {
    let (data, _) = StandardFont::Helvetica.get_font_data();
    let program: &[u8] = (*data).as_ref();
    let mut file = b"%PDF-1.7\n".to_vec();
    let mut offsets = Vec::new();
    let objects: [Vec<u8>; 7] = [
        b"<< /Type /Font /Subtype /Type1 /BaseFont /ABCDEF+Embedded /Encoding /WinAnsiEncoding /FontDescriptor 2 0 R >>".to_vec(),
        b"<< /Type /FontDescriptor /FontName /ABCDEF+Embedded /Flags 32 /FontFile3 3 0 R >>".to_vec(),
        [
            format!("<< /Subtype /Type1C /Length {} >>\nstream\n", program.len()).as_bytes(),
            program,
            b"\nendstream",
        ]
        .concat(),
        b"<< /Emb 1 0 R >>".to_vec(),
        b"<< /Type /Catalog /Pages 6 0 R >>".to_vec(),
        b"<< /Type /Pages /Kids [7 0 R] /Count 1 >>".to_vec(),
        b"<< /Type /Page /Parent 6 0 R /MediaBox [0 0 10 10] >>".to_vec(),
    ];
    for (i, body) in objects.iter().enumerate() {
        offsets.push(file.len());
        file.extend_from_slice(format!("{} 0 obj\n", i + 1).as_bytes());
        file.extend_from_slice(body);
        file.extend_from_slice(b"\nendobj\n");
    }
    let xref = file.len();
    file.extend_from_slice(b"xref\n0 8\n0000000000 65535 f \n");
    for offset in offsets {
        file.extend_from_slice(format!("{offset:010} 00000 n \n").as_bytes());
    }
    file.extend_from_slice(
        format!("trailer\n<< /Size 8 /Root 5 0 R >>\nstartxref\n{xref}\n%%EOF\n").as_bytes(),
    );
    file
}

#[test]
fn prefers_the_embedded_font_of_the_default_appearance() {
    let pdf = Pdf::new(embedded_font_file()).unwrap();
    let font_id = ObjectIdentifier::new(1, 0);
    let fonts = pdf
        .xref()
        .get::<Dict<'_>>(ObjectIdentifier::new(4, 0))
        .unwrap();
    let library = FontLibrary::default();
    let mut typesetter = Typesetter::new(&library, Some(&fonts), b"Emb");
    let clusters = typesetter.shape("Ab", false).unwrap();
    assert_eq!(
        sources(&typesetter, &clusters),
        [FontSource::Existing(font_id), FontSource::Existing(font_id)]
    );
}

#[test]
fn long_neutral_runs_keep_line_order_and_wrap_within_the_budget() {
    let spaces = " ".repeat(MAX_CHARS - 2);
    let clusters = shaped(None, b"", &format!("a{spaces}b"));
    let levels = shaping::levels(&vec![Direction::Neutral; MAX_CHARS], true);
    assert_eq!(levels, vec![1; MAX_CHARS]);
    let lines = wrap(&clusters, 1200., 2);
    assert_eq!(lines, [0..1, MAX_CHARS - 1..MAX_CHARS]);
}
