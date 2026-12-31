use flutter_pdfview_engine::*;
use serde_json::{Value, json};
use std::ptr::{null, null_mut};

fn fixture(name: &str) -> Vec<u8> {
    std::fs::read(format!("../../flutter_pdfview/example/assets/{name}.pdf")).unwrap()
}

fn open(bytes: &[u8], password: Option<&str>) -> i32 {
    let p = password.map_or(null(), str::as_ptr);
    unsafe { fpv_open(bytes.as_ptr(), bytes.len(), p, password.map_or(0, str::len)) }
}

struct Doc(i32);
impl Doc {
    fn new(bytes: &[u8], password: Option<&str>) -> Self {
        let handle = open(bytes, password);
        assert!(handle > 0, "open failed {handle}");
        Doc(handle)
    }

    fn sizes(&self) -> Vec<f32> {
        let mut s = vec![0.; fpv_page_count(self.0) as usize * 2];
        assert_eq!(
            unsafe { fpv_page_sizes(self.0, s.as_mut_ptr(), s.len()) },
            s.len() as i32
        );
        s
    }

    fn json(&self, page: i32, text: bool) -> Value {
        let mut ptr = null_mut();
        let mut len = 0;
        let fun = if text { fpv_page_text } else { fpv_page_links };
        unsafe {
            assert_eq!(
                fun(self.0, page, &mut ptr, &mut len),
                0,
                "page {page}, text {text}"
            );
            assert!(!ptr.is_null());
            let data = std::slice::from_raw_parts(ptr, len);
            let json: Value = serde_json::from_slice(data).unwrap();
            fpv_free(ptr, len);
            if text {
                let boxes = json["boxes"].as_array().unwrap();
                assert_eq!(
                    boxes.len(),
                    4 * json["text"].as_str().unwrap().encode_utf16().count()
                );
                assert!(boxes.iter().all(Value::is_number));
            } else {
                assert!(json.is_array());
            }
            json
        }
    }

    fn outline(&self) -> Value {
        let mut ptr = null_mut();
        let mut len = 0;
        unsafe {
            assert_eq!(fpv_outline(self.0, &mut ptr, &mut len), 0);
            let json = serde_json::from_slice(std::slice::from_raw_parts(ptr, len)).unwrap();
            fpv_free(ptr, len);
            json
        }
    }

    fn render(&self, page: i32, scale: f32, [x, y, w, h]: [i32; 4], flags: u32) -> Vec<u8> {
        let mut out = vec![0; (w * h * 4) as usize];
        assert_eq!(
            unsafe {
                fpv_render(
                    self.0,
                    page,
                    scale,
                    x,
                    y,
                    w,
                    h,
                    flags,
                    0,
                    out.as_mut_ptr(),
                    out.len(),
                )
            },
            0
        );
        assert!(out.as_chunks::<4>().0.iter().all(|p| p[3] == 255));
        out
    }
}

impl Drop for Doc {
    fn drop(&mut self) {
        fpv_close(self.0);
    }
}

fn near(value: &Value, expected: f64) {
    assert!(
        (value.as_f64().unwrap() - expected).abs() < 0.1,
        "{value} vs {expected}"
    );
}

#[test]
fn fixtures() {
    assert_eq!(fpv_abi_version(), 5);
    assert_eq!(open(&fixture("corrupted"), None), -1);
    for (name, count) in [
        ("coast", 5),
        ("demo-landscape", 3),
        ("demo-link", 10),
        ("demo-outline", 6),
        ("demo-protected", 2),
        ("demo-rtl", 5),
        ("demo-text", 3),
        ("demo", 36),
    ] {
        let doc = Doc::new(
            &fixture(name),
            (name == "demo-protected").then_some("hunter2"),
        );
        assert_eq!(fpv_page_count(doc.0), count);
        assert!(doc.sizes().iter().all(|v| v.is_finite() && *v > 0.));
        for i in 0..count {
            let text = doc.json(i, true);
            if name == "demo-rtl" && i == 0 {
                assert!(!text["text"].as_str().unwrap().is_ascii());
            }
            doc.json(i, false);
            doc.render(i, 0.125, [0, 0, 100, 128], 0);
        }
    }
}

#[test]
fn passwords() {
    let mut encrypted = fixture("demo-protected");
    assert_eq!(open(&encrypted, None), -2);
    assert_eq!(open(&encrypted, Some("")), -3);
    assert_eq!(open(&encrypted, Some("wrong")), -3);
    let doc = Doc::new(&encrypted, Some("hunter2"));
    assert_eq!(fpv_page_count(doc.0), 2);
    let plain = Doc::new(&fixture("demo-text"), Some("wrong"));
    assert_eq!(plain.json(1, true)["text"], "Gamma Delta");
    let pos = encrypted.windows(4).position(|w| w == b"/V 1").unwrap();
    encrypted[pos + 3] = b'9';
    assert_eq!(open(&encrypted, None), -4);
    assert_eq!(open(&encrypted, Some("hunter2")), -4);
}

#[test]
fn known_text() {
    let doc = Doc::new(&fixture("demo-text"), None);
    assert_eq!(doc.sizes(), [612., 792.].repeat(3));
    let page = doc.json(0, true);
    assert_eq!(page["text"], "Alpha searchable Beta");
    let b = &page["boxes"];
    near(&b[0], 72.);
    near(&b[1], 52.8);
    near(&b[2], 88.);
    near(&b[3], 76.8);
    near(&b[4], 88.);
    let last = doc.json(2, true);
    assert_eq!(last["text"], "searchable Epsilon\nsearchable again");
    let b = last["boxes"].as_array().unwrap();
    assert!(b[72..76].iter().all(|v| v.as_f64() == Some(0.)));
    near(&b[76], 72.);
    near(&b[77], 80.8);
}

#[test]
fn fixture_links() {
    let doc = Doc::new(&fixture("demo-link"), None);
    let toc = doc.json(2, false);
    assert_eq!(toc.as_array().unwrap().len(), 13);
    assert_eq!(toc[0]["page"], 4);
    near(&toc[0]["rect"][0], 81.96);
    near(&toc[0]["rect"][1], 276.34);
    near(&toc[0]["target"][1], 126.67);
    let external = doc.json(4, false);
    assert_eq!(external.as_array().unwrap().len(), 3);
    assert_eq!(external[1]["uri"], "http://www.adobe.com/");
    assert_eq!(doc.json(6, false)[0]["uri"], "http://www.mimuw.edu.pl/");
    assert_eq!(doc.json(7, false).as_array().unwrap().len(), 1);
}

#[test]
fn fixture_outline() {
    let doc = Doc::new(&fixture("demo-outline"), None);
    assert_eq!(
        doc.outline(),
        json!([
            {"title": "Cover", "page": 0},
            {"title": "Trees", "page": 1, "target": [0.0, 0.0], "children": [
                {"title": "Oak", "page": 2, "target": [0.0, 0.0]},
                {"title": "Growth rings", "page": 2, "target": [40.0, 300.0]},
            ]},
            {"title": "Animals", "children": [
                {"title": "Birds", "page": 3, "children": [
                    {"title": "Owl", "page": 4, "target": [50.0, 100.0]},
                ]},
            ]},
            {"title": "Index 索引", "page": 5},
            {"title": "Website", "uri": "https://example.com/"},
        ])
    );
    assert_eq!(Doc::new(&fixture("demo-text"), None).outline(), json!([]));
}

/// A document of one page whose outline has the given entries, from object 5 on.
fn outlined(entries: &[&str]) -> Doc {
    let mut objects = vec![
        "<< /Type /Catalog /Pages 2 0 R /Outlines 4 0 R >>",
        "<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
        "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 9 9] >>",
        "<< /First 5 0 R >>",
    ];
    objects.extend(entries);
    Doc::new(&pdf(&objects), None)
}

#[test]
fn outline_that_loops_ends() {
    let doc = outlined(&[
        "<< /Title (a) /First 6 0 R /Next 5 0 R >>",
        "<< /Title (b) /First 5 0 R /Next 7 0 R /Dest [99 0 R /Fit] >>",
        "<< /Title (c) /Next 6 0 R >>",
    ]);
    assert_eq!(
        doc.outline(),
        json!([{"title": "a", "children": [{"title": "b"}, {"title": "c"}]}])
    );
}

#[test]
fn outline_depth_is_limited() {
    let entries: Vec<_> = (0..2000)
        .map(|i| format!("<< /Title (x) /First {} 0 R >>", i + 6))
        .collect();
    let doc = outlined(&entries.iter().map(String::as_str).collect::<Vec<_>>());
    let mut outline = &doc.outline();
    let mut depth = 0;
    while let Some(entry) = outline.get(0) {
        outline = &entry["children"];
        depth += 1;
    }
    assert_eq!(depth, 32);
}

#[test]
fn outline_titles_are_decoded() {
    let doc = outlined(&[
        "<< /Title <E9 80 84 A0 1F> /Next 6 0 R >>",
        "<< /Title <EF BB BF C3 A9> /Next 7 0 R >>",
        "<< /Title <FE FF D8 3D DE 00 D8 00> /Next 8 0 R >>",
        "<< /Dest [3 0 R /Fit] >>",
    ]);
    assert_eq!(
        doc.outline(),
        json!([
            {"title": "é•—€˜"},
            {"title": "é"},
            {"title": "😀\u{fffd}"},
            {"title": "", "page": 0},
        ])
    );
}

#[test]
fn region_matches_full_and_concurrent_renders() {
    let doc = Doc::new(&fixture("demo-text"), None);
    let full = doc.render(0, 1., [0, 0, 612, 792], 0);
    let expected: Vec<_> = full
        .as_chunks::<{ 612 * 4 }>()
        .0
        .iter()
        .skip(51)
        .take(40)
        .flat_map(|row| row[83 * 4..291 * 4].iter().copied())
        .collect();
    assert!(expected.contains(&0));
    std::thread::scope(|scope| {
        for _ in 0..4 {
            scope.spawn(|| {
                for _ in 0..4 {
                    assert_eq!(doc.render(0, 1., [83, 51, 208, 40], 0), expected);
                }
            });
        }
    });
}

#[test]
fn invalid_arguments_and_close() {
    unsafe {
        assert!(fpv_alloc(0).is_null());
        assert!(fpv_alloc(usize::MAX).is_null());
        let ptr = fpv_alloc(32);
        assert!(!ptr.is_null());
        assert_eq!(fpv_open(ptr.add(8), 32, null(), 0), -5);
        fpv_free(ptr, 31);
        fpv_free(ptr, 32);
        fpv_free(ptr, 32);
        fpv_free(null_mut(), 0);
        assert_eq!(fpv_open(null(), 0, null(), 0), -5);
        assert_eq!(fpv_open(b"x".as_ptr(), 1, null(), 2), -5);
        let doc = Doc::new(&fixture("demo-text"), None);
        let id = doc.0;
        let mut p = [0f32; 6];
        let mut len = 0;
        let mut buf = null_mut();
        let mut pixel = [0; 4];
        assert_eq!(fpv_page_sizes(id, p.as_mut_ptr(), 5), -5);
        assert_eq!(fpv_page_sizes(id, p.as_mut_ptr().byte_add(1), 6), -5);
        assert_eq!(fpv_page_sizes(id, null_mut(), 6), -5);
        let overlapping = std::ptr::addr_of_mut!(len);
        assert_eq!(fpv_page_text(id, 0, overlapping.cast(), overlapping), -5);
        assert_eq!(fpv_page_text(id, 0, null_mut(), &mut len), -5);
        assert_eq!(fpv_page_links(id, 0, &mut buf, null_mut()), -5);
        assert_eq!(fpv_page_text(id, -1, &mut buf, &mut len), -5);
        assert_eq!(fpv_page_links(id, 3, &mut buf, &mut len), -5);
        for scale in [0., -1., f32::NAN, f32::INFINITY, f32::MAX] {
            assert_eq!(
                fpv_render(id, 0, scale, 0, 0, 1, 1, 0, 0, pixel.as_mut_ptr(), 4),
                -5
            );
        }
        assert_eq!(fpv_render(id, 0, 1., 0, 0, 1, 1, 0, 0, null_mut(), 4), -5);
        assert_eq!(
            fpv_render(id, 0, 1., 0, 0, 8193, 1, 0, 0, pixel.as_mut_ptr(), 4),
            -5
        );
        assert_eq!(
            fpv_render(id, 0, 1., 0, 0, 1, 1, 0, 0, pixel.as_mut_ptr(), 3),
            -5
        );
        drop(doc);
        fpv_close(id);
        assert_eq!(fpv_page_count(id), -5);
        assert_eq!(fpv_page_sizes(id, p.as_mut_ptr(), 6), -5);
        assert_eq!(fpv_page_text(id, 0, &mut buf, &mut len), -5);
        assert_eq!(fpv_page_links(id, 0, &mut buf, &mut len), -5);
        assert_eq!(fpv_outline(id, &mut buf, &mut len), -5);
        assert_eq!(
            fpv_render(id, 0, 1., 0, 0, 1, 1, 0, 0, pixel.as_mut_ptr(), 4),
            -5
        );
    }
}

fn pdf(objects: &[&str]) -> Vec<u8> {
    use std::fmt::Write;
    let mut data = String::from("%PDF-1.7\n");
    let mut rows = String::from("0000000000 65535 f \n");
    for (i, obj) in objects.iter().enumerate() {
        writeln!(rows, "{:010} 00000 n ", data.len()).unwrap();
        writeln!(data, "{} 0 obj\n{obj}\nendobj", i + 1).unwrap();
    }
    let start = data.len();
    let count = objects.len() + 1;
    write!(data,"xref\n0 {count}\n{rows}trailer\n<< /Size {count} /Root 1 0 R >>\nstartxref\n{start}\n%%EOF\n").unwrap();
    data.into_bytes()
}

fn stream(attrs: &str, data: &str) -> String {
    format!(
        "<< {attrs} /Length {} >>\nstream\n{data}\nendstream",
        data.len()
    )
}

const ROOT: &str = "<< /Type /Catalog /Pages 2 0 R >>";
const TREE: &str = "<< /Type /Pages /Count 1 /Kids [3 0 R] >>";

#[test]
fn concurrent_scan_caches_belong_to_their_document() {
    fn scan(value: &str) -> Doc {
        Doc::new(
            &pdf(&[
                ROOT,
                TREE,
                "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 16 16] /Contents 4 0 R
                    /Resources << /XObject << /Scan 5 0 R >> >> >>",
                &stream("", "q 16 0 0 16 0 0 cm /Scan Do Q"),
                &stream(
                    "/Type /XObject /Subtype /Image /Width 16 /Height 16
                    /ColorSpace /DeviceGray /BitsPerComponent 8",
                    &value.repeat(256),
                ),
            ]),
            None,
        )
    }

    let first = scan("a");
    let second = scan("z");
    std::thread::scope(|scope| {
        for (doc, gray) in [(&first, b'a'), (&second, b'z')] {
            scope.spawn(move || {
                for scale in [0.5, 1., 2.5, 1.] {
                    let pixels = doc.render(0, scale, [0, 0, 8, 8], 0);
                    assert_eq!(pixels, [gray, gray, gray, 255].repeat(64));
                }
            });
        }
    });
    drop(first);
    assert_eq!(
        second.render(0, 1., [3, 4, 1, 1], 0),
        [b'z', b'z', b'z', 255]
    );
}

#[test]
fn dark_and_out_of_page_pixels() {
    let doc = Doc::new(
        &pdf(&[
            ROOT,
            TREE,
            "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 30 10] /Contents 4 0 R >>",
            &stream("", "0 0 10 10 re f 1 0 0 rg 10 0 10 10 re f"),
        ]),
        None,
    );
    let light = doc.render(0, 1., [0, 0, 30, 10], 0);
    let dark = doc.render(0, 1., [0, 0, 30, 10], 1);
    assert_eq!(&light[..4], &[0, 0, 0, 255]);
    assert_eq!(&dark[..4], &[255; 4]);
    assert_eq!(&dark[60..64], &[255, 85, 85, 255]);
    assert_eq!(&dark[100..104], &[0, 0, 0, 255]);
    assert_eq!(doc.render(0, 1., [i32::MIN, 0, 1, 1], 1), [0, 0, 0, 255]);
    assert_eq!(
        doc.render(0, 1., [-1, 0, 2, 1], 0),
        [255, 255, 255, 255, 0, 0, 0, 255]
    );
}

#[test]
fn rotated_form_invisible_text_and_gaps() {
    let doc = Doc::new(
        &pdf(&[
            ROOT,
            TREE,
            "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 250 400] /CropBox [10 20 210 320] /Rotate 90 /Resources << /XObject << /Fm 5 0 R >> >> /Contents 4 0 R >>",
            &stream("", "q 1 0 0 1 10 20 cm /Fm Do Q"),
            &stream(
                "/Subtype /Form /BBox [0 0 200 300] /Resources << /Font << /F 6 0 R >> >>",
                "BT /F 10 Tf 3 Tr 20 200 Td [(A) -400 (B)] TJ 0 -60 Td 2 Tr (C) Tj ET",
            ),
            "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>",
        ]),
        None,
    );
    assert_eq!(doc.sizes(), [300., 200.]);
    let t = doc.json(0, true);
    assert_eq!(t["text"], "A B\nC");
    let b = t["boxes"].as_array().unwrap();
    near(&b[0], 198.);
    near(&b[1], 20.);
    near(&b[2], 208.);
    near(&b[3], 26.67);
    assert!(b[4..8].iter().all(|v| v.as_f64() == Some(0.)));
    near(&b[16], 138.);
    assert!(
        doc.render(0, 1., [190, 10, 30, 50], 0)
            .iter()
            .all(|v| *v == 255)
    );
}

#[test]
fn unicode_ligature_and_surrogate() {
    let doc = Doc::new(
        &pdf(&[
            ROOT,
            TREE,
            "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 200 200] /Resources << /Font << /F 5 0 R >> >> /Contents 4 0 R >>",
            &stream("", "BT /F 20 Tf 10 100 Td (AB) Tj ET"),
            "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /ToUnicode 6 0 R >>",
            &stream(
                "",
                "begincmap\n1 begincodespacerange\n<00> <ff>\nendcodespacerange\n2 beginbfchar\n<41> <00660069>\n<42> <D83DDE00>\nendbfchar\nendcmap",
            ),
        ]),
        None,
    );
    let pixels = doc.render(0, 1., [0, 0, 200, 200], 0);
    assert!(pixels.iter().any(|&v| v != 255));
    let t = doc.json(0, true);
    assert_eq!(t["text"], "fi😀");
    let b = t["boxes"].as_array().unwrap();
    assert_eq!(b[2], b[4]);
    near(&b[2], 16.67);
    assert_eq!(b[8..12], b[12..16]);
}

#[test]
fn rotated_destinations_and_cyclic_names() {
    let doc = Doc::new(
        &pdf(&[
            "<< /Type /Catalog /Pages 2 0 R /Dests << /old [4 0 R /XYZ 50 80 null] >> /Names << /Dests 5 0 R >> >>",
            "<< /Type /Pages /Kids [3 0 R 4 0 R] /Count 2 /MediaBox [0 0 250 400] /CropBox [10 20 210 320] >>",
            "<< /Type /Page /Parent 2 0 R /Rotate 90 /Annots [
        << /Subtype /Link /Rect [30 40 60 70] /Dest /old >>
        << /Subtype /Link /Rect [30 40 60 70] /Dest (new) >>
        << /Subtype /Link /Rect [30 40 60 70] /Dest [3 0 R /Fit] >>
        << /Subtype /Link /Rect [30 40 60 70] /Dest (missing) >>
        << /Subtype /Link /Rect [30 40 60 70] /Dest (cycle) >>
        << /Subtype /Link /Rect [30 40 60 70] /A << /S /GoTo /D [4 0 R /XYZ null 80 null] >> >>
        ] >>",
            "<< /Type /Page /Parent 2 0 R /Rotate 270 >>",
            "<< /Kids [5 0 R 6 0 R] >>",
            "<< /Names [(new) << /D [3 0 R /XYZ 50 80 null] >> (cycle) (cycle)] >>",
        ]),
        None,
    );
    let links = doc.json(0, false);
    assert_eq!(links.as_array().unwrap().len(), 4);
    assert_eq!(links[0]["rect"], serde_json::json!([20., 20., 50., 50.]));
    assert_eq!(links[0]["page"], 1);
    assert_eq!(links[0]["target"], serde_json::json!([240., 160.]));
    assert_eq!(links[1]["target"], serde_json::json!([60., 40.]));
    assert_eq!(links[2]["page"], 0);
    assert!(links[2].get("target").is_none());
    assert_eq!(links[3]["target"], serde_json::json!([240., 200.]));
}

/// Opens the document and returns the results of drawing and reading page 0.
fn use_page(objects: &[&str]) -> (i32, i32) {
    let doc = Doc::new(&pdf(objects), None);
    let mut pixels = [0; 4];
    let (mut text, mut len) = (null_mut(), 0);
    let drawn = unsafe { fpv_render(doc.0, 0, 1., 0, 0, 1, 1, 0, 0, pixels.as_mut_ptr(), 4) };
    let read = unsafe { fpv_page_text(doc.0, 0, &mut text, &mut len) };
    if read >= 0 {
        unsafe { fpv_free(text, len) };
    }
    (drawn, read)
}

const FORM_PAGE: &str = "<< /Type /Page /MediaBox [0 0 20 20] /Contents 4 0 R /Resources << /XObject << /Fm 5 0 R >> >> >>";

#[test]
fn page_trees_without_usable_pages_do_not_open() {
    let page = "<< /Type /Page /MediaBox [0 0 999999999 1] >>";
    assert_eq!(open(&pdf(&[ROOT, TREE, page]), None), -1);
    let cycle = "<< /Type /Pages /Kids [2 0 R] /Count 99999 >>";
    assert_eq!(open(&pdf(&[ROOT, cycle]), None), -1);
}

#[test]
fn damaged_pages_are_still_drawn() {
    // Like other viewers, fall back to a default size for an unusable box.
    for rect in ["0 0 0 10", "0 0 NaN 1"] {
        let page = format!("<< /Type /Page /MediaBox [{rect}] >>");
        assert_eq!(use_page(&[ROOT, TREE, &page]), (0, 0), "{rect}");
    }
    for content in [
        "1 0 0 1 NaN 2 cm",
        "99999999999 0 m",
        "100000 0 0 1 0 0 cm 100000 0 0 1 0 0 cm",
    ] {
        let objects = [ROOT, TREE, FORM_PAGE, &stream("", content)];
        assert_eq!(use_page(&objects), (0, 0), "{content}");
    }
    let image =
        "/Subtype /Image /Width 50000 /Height 50000 /ColorSpace /DeviceRGB /BitsPerComponent 8";
    let objects = [
        ROOT,
        TREE,
        FORM_PAGE,
        &stream("", "/Fm Do"),
        &stream(image, "x"),
    ];
    assert_eq!(use_page(&objects), (0, 0));
}

#[test]
fn a_form_that_draws_itself_is_drawn_once() {
    let itself = stream("/Subtype /Form /BBox [0 0 20 20]", "/Fm Do /Fm Do");
    let objects = [ROOT, TREE, FORM_PAGE, &stream("", "/Fm Do"), &itself];
    assert_eq!(use_page(&objects), (0, 0));
}

#[test]
fn forms_that_multiply_are_refused() {
    let mut objects: Vec<String> = [ROOT, TREE, FORM_PAGE].map(String::from).into();
    objects.push(stream("", "/Fm Do"));
    // Each of 40 forms draws the next one twice.
    for next in 6..46 {
        let dict = format!(
            "/Subtype /Form /BBox [0 0 20 20] /Resources << /XObject << /Fm {next} 0 R >> >>"
        );
        objects.push(stream(&dict, "/Fm Do /Fm Do"));
    }
    objects.push(stream("/Subtype /Form /BBox [0 0 20 20]", "0 0 9 9 re f"));
    let objects: Vec<&str> = objects.iter().map(String::as_str).collect();
    assert_eq!(use_page(&objects), (-1, -1));
}

#[test]
fn shared_buffer_requires_an_exact_allocation_and_survives_free() {
    let bytes = fixture("demo-text");
    unsafe {
        let ptr = fpv_alloc(bytes.len());
        assert!(!ptr.is_null());
        ptr.copy_from_nonoverlapping(bytes.as_ptr(), bytes.len());
        assert_eq!(fpv_open_buffer(ptr.add(1), bytes.len() - 1, null(), 0), -5);
        assert_eq!(fpv_open_buffer(ptr, bytes.len() - 1, null(), 0), -5);
        let doc = Doc(fpv_open_buffer(ptr, bytes.len(), null(), 0));
        assert!(doc.0 > 0);
        fpv_free(ptr, bytes.len());
        assert_eq!(doc.json(0, true)["text"], "Alpha searchable Beta");
    }
}

#[test]
fn snapshot_survives_truncation_and_a_rejected_second_open() {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("文.pdf");
    let name = path.to_str().unwrap();
    let load = || unsafe { fpv_open_path(name.as_ptr(), name.len(), null(), 0, null(), 0, 0) };
    std::fs::write(&path, fixture("demo-text")).unwrap();
    let doc = Doc(load());
    assert!(doc.0 > 0);
    let file = std::fs::File::create(&path).unwrap();
    assert_eq!(load(), -1);
    let limit = if usize::BITS == 32 { 512 } else { 1024 } << 20;
    file.set_len(limit + 1).unwrap();
    assert_eq!(load(), -6);
    assert!(fpv_alloc(limit as usize + 1).is_null());
    drop(file);
    std::fs::remove_file(&path).unwrap();
    assert_eq!(load(), -7);
    assert_eq!(doc.json(0, true)["text"], "Alpha searchable Beta");
}

#[test]
fn snapshot_retries_and_close_are_independent_of_the_document() {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("locked.pdf");
    std::fs::write(&path, fixture("demo-protected")).unwrap();
    let name = path.to_str().unwrap();
    let snapshot = || unsafe { fpv_snapshot_path(name.as_ptr(), name.len(), null(), 0, 0) };
    let unlock = |id| unsafe { fpv_open_snapshot(id, b"hunter2".as_ptr(), 7) };
    let cancelled = snapshot();
    assert!(cancelled > 0);
    assert_eq!(unsafe { fpv_open_snapshot(cancelled, null(), 0) }, -2);
    fpv_close(cancelled);
    assert_eq!(unlock(cancelled), -5);
    let source = snapshot();
    assert!(source > 0);
    std::fs::remove_file(path).unwrap();
    let wrong = || unsafe { fpv_open_snapshot(source, b"wrong".as_ptr(), 5) };
    assert_eq!(wrong(), -3);
    let doc = Doc(unlock(source));
    assert_eq!(wrong(), -3);
    fpv_close(source);
    assert_eq!(unlock(source), -5);
    assert_eq!(fpv_page_count(doc.0), 2);
}
