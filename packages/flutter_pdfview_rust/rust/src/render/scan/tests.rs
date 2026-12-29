use super::*;
use crate::render::tests::document;
use crate::render::{Local, Tile};
use hayro::hayro_interpret::font::StandardFont;
use hayro::hayro_syntax::Pdf;
use miniz_oxide::deflate::compress_to_vec_zlib;
use std::time::Instant;

fn pdf(extra: &str, color: &str) -> Pdf {
    page(&format!("q 32 0 0 24 0 0 cm /I Do Q {extra}"), color)
}

fn page(content: &str, color: &str) -> Pdf {
    image_page(content, color, true)
}

fn image_page(content: &str, color: &str, interpolate: bool) -> Pdf {
    // Every row and column differs, so that sampling the wrong one shows.
    let length = 32 * 24 * if color == "RGB" { 3 } else { 1 };
    let data: String = (0..length)
        .map(|i| char::from(b'!' + (i * 7 % 89) as u8))
        .collect();
    let bytes = format!(
        "%PDF-1.7
1 0 obj << /Type /Catalog /Pages 2 0 R >> endobj
2 0 obj << /Type /Pages /Kids [3 0 R] /Count 1 >> endobj
3 0 obj << /Type /Page /Parent 2 0 R /MediaBox [0 0 32 24] /Contents 4 0 R
/Annots [<< /Type /Annot /Subtype /Link /Rect [1 2 3 4] >>]
/Resources << /XObject << /I 5 0 R /Ink 6 0 R /Huge 7 0 R /Stamp 8 0 R >>
/Font << /F << /Type /Font /Subtype /Type1 /BaseFont /Helvetica >> >>
/ExtGState << /GS << /ca 1 /BM /Normal >> /Half << /ca 0.5 /BM /Normal >> >> >> >> endobj
4 0 obj << /Length {} >> stream
{content}
endstream
endobj
5 0 obj << /Type /XObject /Subtype /Image /Width 32 /Height 24 /ColorSpace /Device{color}
/BitsPerComponent 8 /Interpolate {interpolate} /Length {} >> stream
{data}
endstream
endobj
6 0 obj << /Type /XObject /Subtype /Image /Width 8 /Height 4
/ImageMask true /BitsPerComponent 1 /Length 4 >> stream
azby
endstream
endobj
7 0 obj << /Type /XObject /Subtype /Image /Width 2500 /Height 2000
/ColorSpace /DeviceGray /BitsPerComponent 8 /Length 1 >> stream
x
endstream
endobj
8 0 obj << /Type /XObject /Subtype /Form /BBox [0 0 32 24] /Length 12 >> stream
0 0 8 8 re f
endstream
endobj
trailer << /Root 1 0 R /Size 9 >>
%%EOF",
        content.len(),
        data.len()
    );
    Pdf::new(bytes.into_bytes()).unwrap()
}

#[test]
fn scan_reuses_samples_and_scaled_image_across_tiles() {
    for color in ["RGB", "Gray"] {
        let scan = pdf("", color);
        let reference = pdf("0 0 m n", color);
        let mut cached = Local::default();
        let mut normal = Local::default();
        for (scale, x) in [
            (0.5, 0),
            (0.75, 0),
            (0.75, 7),
            (2.5, 1),
            (2.5, 14),
            (0.5, -1),
        ] {
            let tile = || Tile {
                index: 0,
                scale,
                x,
                y: 2,
                width: 18,
                height: 19,
            };
            let previous = cached.scan.as_ref().and_then(|s| s.layers[0].image.clone());
            let actual = cached.pixels(&scan, tile());
            let expected = normal.pixels(&reference, tile());
            assert!(normal.scan.is_none());
            assert_eq!(actual, expected);
            let cache = &cached.scan.as_ref().unwrap().layers[0];
            assert_eq!(
                cache.samples.is_some(),
                scale <= 0.5 || (scale < 1. && color == "Gray")
            );
            if x == 7 || x == 14 {
                assert!(Arc::ptr_eq(
                    &previous.unwrap(),
                    cache.image.as_ref().unwrap()
                ));
            }
        }
    }
}

#[test]
fn a_fitted_scan_keeps_only_the_source_for_zoom() {
    let doc = pdf("", "RGB");
    let mut local = Local::default();
    local.pixels(&doc, tile(0.5, 0));
    let layer = &local.scan.as_ref().unwrap().layers[0];
    assert!(layer.samples.is_some());
    assert!(layer.image.is_none());
    local.pixels(&doc, tile(0.5, 4));
    assert!(local.scan.as_ref().unwrap().layers[0].image.is_some());
}

#[test]
fn ordinary_text_and_paths_skip_scan_probe() {
    for extra in [
        "/Stamp Do",
        "0 0 10 10 re f",
        "0 0 m 2 2 l S",
        "BT /F 10 Tf 0 Tr (visible) Tj ET",
        "q BT 3 Tr ET Q BT /F 10 Tf 1 5 Td (visible) Tj ET",
    ] {
        let doc = pdf(extra, "RGB");
        assert!(Scan::new(&doc.pages()[0]).is_none());
    }
}

#[test]
fn in_place_conversion_handles_partial_blocks() {
    let data: Vec<_> = (0..800).map(|i| i as u8).collect();
    for n in [1, 255, 256, 257] {
        let rgb = expand_in_place(data[..3 * n].to_vec(), |&[r, g, b]| [r, g, b, 255]).unwrap();
        let gray = expand_in_place(data[..n].to_vec(), |&[v]| [v, v, v, 255]).unwrap();
        for i in 0..n {
            assert_eq!(
                rgb[i * 4..][..4],
                [data[3 * i], data[3 * i + 1], data[3 * i + 2], 255]
            );
            assert_eq!(gray[i * 4..][..4], [data[i], data[i], data[i], 255]);
        }
    }
}

fn page_with_slow_hidden_font() -> Pdf {
    let mut font = StandardFont::Helvetica
        .font_data()
        .0
        .as_ref()
        .as_ref()
        .to_vec();
    font.resize(24 << 20, 0);
    let font = compress_to_vec_zlib(&font, 1);
    let mut bytes = format!(
        "%PDF-1.7
1 0 obj << /Type /Catalog /Pages 2 0 R >> endobj
2 0 obj << /Type /Pages /Kids [3 0 R] /Count 1 >> endobj
3 0 obj << /Type /Page /Parent 2 0 R /MediaBox [0 0 32 24] /Contents 4 0 R
/Resources << /XObject << /I 5 0 R >> /Font << /F << /Type /Font /Subtype /Type1
/BaseFont /Slow /FirstChar 97 /LastChar 97 /Widths [500]
/FontDescriptor << /Type /FontDescriptor /FontName /Slow /Flags 32 /FontFile 6 0 R >> >> >> >> >> endobj
4 0 obj << /Length 60 >> stream
q 32 0 0 24 0 0 cm /I Do Q BT /F 10 Tf 3 Tr 1 5 Td (a) Tj ET
endstream
endobj
5 0 obj << /Type /XObject /Subtype /Image /Width 1 /Height 1 /ColorSpace /DeviceGray
/BitsPerComponent 8 /Length 1 >> stream
a
endstream
endobj
6 0 obj << /Filter /FlateDecode /Length {} >> stream
",
        font.len()
    )
    .into_bytes();
    bytes.extend(font);
    bytes.extend(b"\nendstream\nendobj\ntrailer << /Root 1 0 R /Size 7 >>\n%%EOF");
    Pdf::new(bytes).unwrap()
}

#[test]
fn hidden_text_loads_its_font_once() {
    let doc = page_with_slow_hidden_font();
    let mut local = Local::default();
    let mut draw = || {
        let start = Instant::now();
        local.pixels(&doc, tile(1., 0));
        start.elapsed()
    };
    let first = draw();
    let later = (0..5).map(|_| draw()).min().unwrap();
    assert!(local.scan.is_some());
    assert!(later * 4 < first, "first {first:?}, later {later:?}");
}

fn tile(scale: f32, x: i32) -> Tile {
    Tile {
        index: 0,
        scale,
        x,
        y: 0,
        width: 16,
        height: 24,
    }
}

fn compare(doc: &Pdf, layers: usize) {
    let mut cached = Local::default();
    let mut normal = Local {
        uses: 1,
        ..Default::default()
    };
    for (scale, x) in [(0.5, 0), (1., 16), (1., 0), (2.5, 24), (2.5, 35)] {
        let actual = cached.pixels(doc, tile(scale, x));
        let expected = normal.pixels(doc, tile(scale, x));
        assert_eq!(actual, expected);
        assert_eq!(cached.scan.as_ref().unwrap().layers.len(), layers);
    }
}

#[test]
fn clipped_marked_scan_with_invisible_text_and_link() {
    let ocr = "BT /F 10 Tf 3 Tr 1 5 Td (sample) Tj ET";
    let scan = "/Figure << /MCID 0 >> BDC q 3 0 24 24 re W n /GS gs 32 0 0 24 0 0 cm /I Do Q EMC";
    for content in [format!("{ocr} {scan}"), format!("{scan} {ocr}")] {
        compare(&page(&content, "RGB"), 1);
    }
}

#[test]
fn off_tile_strips_keep_their_own_placement() {
    let doc = page(
        "q 16 0 0 24 0 0 cm /I Do Q q 16 0 0 24 16 0 cm /I Do Q",
        "RGB",
    );
    compare(&doc, 2);
}

#[test]
fn repeated_stencil_keeps_each_ink_color() {
    let doc = pdf(
        "q 0.8 0 0 rg 16 0 0 12 0 0 cm /Ink Do Q
                   q 0 0 0.7 rg 16 0 0 12 16 0 cm /Ink Do Q",
        "Gray",
    );
    compare(&doc, 3);
}

#[test]
fn unsupported_paint_discards_partial_draw_and_stays_on_hayro() {
    let doc = pdf("0 0 8 8 re B", "RGB");
    assert!(Scan::new(&doc.pages()[0]).is_some());
    let mut cached = Local::default();
    let mut normal = Local {
        uses: 1,
        ..Default::default()
    };
    let expected = normal.pixels(&doc, tile(1., 0));
    for _ in 0..66 {
        let actual = cached.pixels(&doc, tile(1., 0));
        assert!(cached.scan.is_none());
        assert_eq!(actual, expected);
    }
}

fn images(content: &str, images: Vec<(String, Vec<u8>)>) -> Pdf {
    let names: String = (0..images.len())
        .map(|i| format!("/I{i} {} 0 R ", i + 5))
        .collect();
    let page = format!(
        "/Type /Page /Parent 2 0 R /MediaBox [0 0 64 48] /Contents 4 0 R \
         /Resources << /XObject << {names} >> >>"
    );
    let mut objects = vec![
        ("/Type /Catalog /Pages 2 0 R".into(), vec![]),
        ("/Type /Pages /Kids [3 0 R] /Count 1".into(), vec![]),
        (page, vec![]),
        (String::new(), content.into()),
    ];
    objects.extend(images);
    document(&objects)
}

#[test]
fn jpeg_2000_samples_are_decoded_again_only_for_another_resolution() {
    let image = (
        "/Type /XObject /Subtype /Image /Width 64 /Height 48 /Filter /JPXDecode".into(),
        include_bytes!("colors.jp2").to_vec(),
    );
    let doc = images("q 64 0 0 48 0 0 cm /I0 Do Q", vec![image]);
    let mut cached = Local::default();
    for (scale, x, halvings, width) in [
        (0.25, 0, 2, 16),
        (1.5, 0, 0, 64),
        (1.5, 40, 0, 64),
        (0.5, 3, 1, 32),
        (0.25, 2, 2, 16),
    ] {
        let mut normal = Local {
            uses: 1,
            ..Default::default()
        };
        let tile = || Tile {
            height: 12,
            ..tile(scale, x)
        };
        let actual = cached.pixels(&doc, tile());
        let expected = normal.pixels(&doc, tile());
        assert_eq!(actual, expected);
        let source = &cached.scan.as_ref().unwrap().layers[0].source;
        assert_eq!((source.halvings, source.width), (halvings, width));
    }
    let samples = |local: &Local| match &local.scan.as_ref().unwrap().layers[0].samples {
        Some(ImageData::Rgb(rgb)) => rgb.data.as_ptr(),
        _ => panic!("no samples"),
    };
    cached.pixels(&doc, tile(1.5, 0));
    let first = samples(&cached);
    cached.pixels(&doc, tile(1.5, 40));
    assert_eq!(samples(&cached), first);
}

#[test]
fn rgba_sizes_saturate_before_they_can_wrap() {
    assert_eq!(rgba_bytes(u32::MAX, u32::MAX), usize::MAX);
    assert_eq!(
        rgba_bytes(32768, 32768),
        usize::try_from(1u64 << 32).unwrap_or(usize::MAX)
    );
    assert_eq!(rgba_bytes(640, 480), 640 * 480 * 4);
}

#[test]
fn huge_image_dimensions_never_qualify_for_parallel_drawing() {
    let image = |w, h| {
        (
            format!("/Type /XObject /Subtype /Image /Width {w} /Height {h}"),
            vec![0],
        )
    };
    let doc = images(
        &"q Q ".repeat(16384),
        vec![image(u32::MAX, u32::MAX), image(u32::MAX, 2), image(1, 1)],
    );
    let page = &doc.pages()[0];
    assert!(!crate::render::is_worth_two_threads(page));
    assert!(!Scan::new(page).unwrap().keeps_samples);
}

#[test]
fn images_beyond_the_budget_keep_no_samples() {
    let huge = || {
        let dict = "/Type /XObject /Subtype /Image /Width 2500 /Height 2000 \
                    /ColorSpace /DeviceGray /BitsPerComponent 8";
        (dict.into(), vec![127; 2500 * 2000])
    };
    let doc = images(
        "q 8 0 0 8 0 0 cm /I0 Do Q q 8 0 0 8 8 0 cm /I1 Do Q",
        vec![huge(), huge()],
    );
    let mut local = Local::default();
    for scale in [1., 4., 1.] {
        local.pixels(&doc, tile(scale, 0));
        let layers = &local.scan.as_ref().unwrap().layers;
        assert_eq!(layers.len(), 2);
        assert!(layers.iter().all(|layer| layer.samples.is_none()));
    }
}

#[test]
fn strips_decoded_on_two_threads_match_hayro() {
    let strip = |seed: usize| {
        let data: Vec<_> = (0..600 * 500).map(|i| (i * seed % 251) as u8).collect();
        let dict = "/Type /XObject /Subtype /Image /Width 600 /Height 500 \
                    /ColorSpace /DeviceGray /BitsPerComponent 8";
        (dict.into(), data)
    };
    let content: String = (0..3)
        .map(|i| format!("q 64 0 0 16 0 {} cm /I{i} Do Q ", 32 - 16 * i))
        .collect();
    let doc = images(&content, vec![strip(7), strip(11), strip(13)]);
    let page = &doc.pages()[0];
    assert!(Scan::new(page).unwrap().has_images_for_two_threads(page));
    compare(&doc, 3);
}

#[test]
fn magnified_samples_match_vello_without_expanding_the_source() {
    for color in ["RGB", "Gray"] {
        let doc = image_page("q 32 0 0 24 0 0 cm /I Do Q", color, false);
        let mut cached = Local::default();
        let mut normal = Local {
            uses: 1,
            ..Default::default()
        };
        for (scale, x, y, width, height) in [
            (0.5, 0, 0, 16, 12),
            (1.25, 3, 7, 35, 18),
            (1.09, 1, 6, 32, 21),
            (1.09, 1, 7, 32, 20),
            (1.09, 1, 8, 32, 19),
            (1.09, 1, 9, 32, 18),
            (9.7, 9, 1, 264, 177),
            (12.25, 14, 71, 377, 221),
            (1., 1, 1, 31, 23),
            (0.5, 0, 0, 16, 12),
        ] {
            let request = || Tile {
                index: 0,
                scale,
                x,
                y,
                width,
                height,
            };
            let actual = cached.pixels(&doc, request());
            let expected = normal.pixels(&doc, request());
            assert_eq!(actual, expected);
            let layer = &cached.scan.as_ref().unwrap().layers[0];
            assert!(layer.samples.is_some());
            assert!(layer.image.is_none());
        }
    }
}

#[test]
fn magnified_rgb_respects_clipping_and_opacity() {
    for content in [
        "q 8 0 16 24 re W n 32 0 0 24 0 0 cm /I Do Q",
        "q /Half gs 32 0 0 24 0 0 cm /I Do Q",
    ] {
        let doc = image_page(content, "RGB", false);
        compare(&doc, 1);
    }
}

#[test]
fn jpeg_2000_tiles_reconstruct_their_own_rows_and_columns() {
    // Lossless RGB, 256-pixel tiles with a one-pixel last row and column.
    let doc = document(&[
        ("/Type /Catalog /Pages 2 0 R".into(), vec![]),
        ("/Type /Pages /Kids [3 0 R] /Count 1".into(), vec![]),
        (
            "/Type /Page /Parent 2 0 R /MediaBox [0 0 1025 1025] /Contents 4 0 R \
          /Resources << /XObject << /I 5 0 R >> >>"
                .into(),
            vec![],
        ),
        (String::new(), b"q 1025 0 0 1025 0 0 cm /I Do Q".to_vec()),
        (
            "/Type /XObject /Subtype /Image /Width 1025 /Height 1025 /Filter /JPXDecode".into(),
            include_bytes!("tiled.jp2").to_vec(),
        ),
    ]);
    let pixels = Local::default().pixels(
        &doc,
        Tile {
            width: 1025,
            height: 1025,
            ..tile(1., 0)
        },
    );
    for (i, pixel) in pixels.as_chunks::<4>().0.iter().enumerate() {
        let (x, y) = ((i % 1025 / 256) as u8, (i / 1025 / 256) as u8);
        assert_eq!(*pixel, [37 * x, 29 * y, 255 - 19 * x - 32 * y, 255]);
    }
}

fn photo(extra: &str) -> (String, Vec<u8>) {
    (
        format!(
            "/Type /XObject /Subtype /Image /Width 32 /Height 24 /ColorSpace /DeviceRGB \
            /BitsPerComponent 8 /Filter /DCTDecode {extra}"
        ),
        include_bytes!("pattern.jpg").to_vec(),
    )
}

#[test]
fn identical_photos_share_a_pixmap_and_keep_their_own_transform() {
    let doc = images(
        "q 32 0 0 24 0 0 cm /I0 Do Q q 32 0 0 24 32 0 cm /I1 Do Q",
        vec![photo(""), photo("")],
    );
    compare(&doc, 2);
    let mut local = Local::default();
    let pixels = local.pixels(
        &doc,
        Tile {
            width: 64,
            height: 48,
            ..tile(1., 0)
        },
    );
    for row in pixels.as_chunks::<{ 64 * 4 }>().0 {
        assert_eq!(row[..128], row[128..]);
    }
    let layers = &local.scan.unwrap().layers;
    assert!(layers[0].image.is_some());
    assert_eq!(layers[1].bytes(), 0);
}

#[test]
fn different_decodes_and_different_streams_do_not_alias() {
    let mut different = photo("");
    different.1.push(0);
    for other in [photo("/Decode [1 0 1 0 1 0]"), different] {
        let doc = images(
            "q 32 0 0 24 0 0 cm /I0 Do Q q 32 0 0 24 32 0 cm /I1 Do Q",
            vec![photo(""), other],
        );
        assert!(Scan::new(&doc.pages()[0]).unwrap().photos.is_empty());
        compare(&doc, 2);
    }
}

#[cfg(not(target_arch = "wasm32"))]
#[test]
fn only_identical_single_photos_can_move_between_workers() {
    let page = |image| {
        (
            format!(
                "/Type /Page /Parent 2 0 R /MediaBox [0 0 32 24] /Contents 6 0 R \
                 /Resources << /XObject << /I {image} 0 R >> >>"
            ),
            vec![],
        )
    };
    let pdf = document(&[
        ("/Type /Catalog /Pages 2 0 R".into(), vec![]),
        (
            "/Type /Pages /Kids [3 0 R 4 0 R 5 0 R] /Count 3".into(),
            vec![],
        ),
        page(7),
        page(8),
        page(9),
        (String::new(), b"q 32 0 0 24 0 0 cm /I Do Q".to_vec()),
        photo(""),
        photo(""),
        photo("/Decode [1 0 1 0 1 0]"),
    ]);
    let store = Store::default();
    let mut local = Local::default();
    let mut draw = |index, order, reused| {
        let tile = Tile {
            index,
            width: 32,
            height: 24,
            ..tile(1., 0)
        };
        let mut pixels = vec![0; 32 * 24 * 4];
        local
            .draw(&pdf, tile, &mut pixels, |scan| {
                let scan = scan.unwrap();
                store.restore(index % 2, index, order, &pdf, scan);
                assert_eq!(!scan.layers.is_empty(), reused);
            })
            .unwrap();
        store.retain(index % 2, index, order, local.scan.as_mut().unwrap());
        pixels
    };
    let first = draw(0, 1, false);
    assert!(first == draw(1, 2, true));
    assert!(first != draw(2, 3, false));
    assert!(first == draw(1, 4, true));
}

#[test]
fn cmyk_chunks_and_custom_decode_match_hayro() {
    for decode in ["", "/Decode [1 0 1 0 1 0 1 0]"] {
        let image = (
            format!(
                "/Type /XObject /Subtype /Image /Width 513 /Height 513 \
                     /Filter /DCTDecode /ColorSpace /DeviceCMYK /BitsPerComponent 8 {decode}"
            ),
            include_bytes!("inks.jpg").to_vec(),
        );
        let doc = images("q 64 0 0 48 0 0 cm /I0 Do Q", vec![image]);
        compare(&doc, 1);
    }
}

#[test]
fn one_image_replays_only_an_unmodified_placement() {
    let image = photo("");
    let doc = images("q 64 0 0 48 0 0 cm /I0 Do Q", vec![image]);
    let scan = Scan::new(&doc.pages()[0]).unwrap();
    assert_eq!(
        scan.image_transform,
        Some(Affine::scale_non_uniform(64., 48.))
    );
    compare(&doc, 1);
    for content in [
        "q 0 0 10 12 re W n 64 0 0 48 0 0 cm /I0 Do Q",
        "q 64 0 0 48 0 0 cm /I0 Do /I0 Do Q",
    ] {
        let doc = images(content, vec![photo("")]);
        assert!(
            Scan::new(&doc.pages()[0])
                .unwrap()
                .image_transform
                .is_none()
        );
    }
}

#[cfg(target_vendor = "apple")]
#[test]
fn volatile_photo_matches_normal_decode_on_fit_reuse_and_replacement() {
    let pdf = images("q 64 0 0 48 0 0 cm /I0 Do Q", vec![photo("")]);
    let page = &pdf.pages()[0];
    let mut scan = Scan::new(page).unwrap();
    let store = Store::default();
    for (order, scale) in [0.25, 1., 0.25, 0.375, 1.].into_iter().enumerate() {
        store.restore(0, 0, order as u32, &pdf, &mut scan);
        if order == 2 {
            // The replacement must refill the donated allocation even if it survived.
            scan.layers[0].source = Source::default();
        }
        scan.prepare_photo(page, 1).unwrap();
        let tile = Tile {
            index: 0,
            scale,
            x: 0,
            y: 0,
            width: 16,
            height: 12,
        };
        let mut actual = vec![0; 16 * 12 * 4];
        scan.draw(
            page,
            tile.width,
            tile.height,
            tile.transform(page),
            &mut actual,
        )
        .unwrap();
        let normal = Local {
            uses: 1,
            ..Default::default()
        }
        .pixels(&pdf, tile);
        assert_eq!(actual, normal);
        assert!(scan.layers[0].rgb.is_some());
        store.retain(0, 0, order as u32, &mut scan);
        assert!(store.sizes()[0] >= 32 * 24 * 3);
    }

    let mut scan = Scan::new(page).unwrap();
    scan.prepare_photo(page, 1).unwrap();
    for x in [-4, 2] {
        let tile = Tile {
            index: 0,
            scale: 0.25,
            x,
            y: 2,
            width: 8,
            height: 6,
        };
        let mut actual = vec![0; 8 * 6 * 4];
        scan.draw(page, 8, 6, tile.transform(page), &mut actual)
            .unwrap();
        let normal = Local {
            uses: 1,
            ..Default::default()
        }
        .pixels(&pdf, tile);
        assert_eq!(actual, normal, "tile at {x}");
    }

    let inverted = images(
        "q 64 0 0 48 0 0 cm /I0 Do Q",
        vec![photo("/Decode [1 0 1 0 1 0]")],
    );
    let page = &inverted.pages()[0];
    assert!(Scan::new(page).unwrap().prepare_photo(page, 1).is_none());
}

#[cfg(target_arch = "aarch64")]
#[test]
fn scanlines_match_the_full_jpeg_including_the_short_final_strip() {
    let pdf = images("q 64 0 0 48 0 0 cm /I0 Do Q", vec![photo("")]);
    let stream = super::images(&pdf.pages()[0]).next().unwrap();
    use hayro::hayro_syntax::object::stream::ImageDecodeParams;
    let expected = stream
        .decoded_image(&ImageDecodeParams {
            width: 32,
            height: 24,
            num_components: Some(3),
            ..Default::default()
        })
        .unwrap()
        .data;
    let actual = stream
        .with_rgb_rows(32, 24, |read| {
            let mut pixels = Vec::new();
            let mut block = [0; 32 * 3 * 16];
            while pixels.len() < 32 * 24 * 3 {
                let count = read(&mut block)?;
                pixels.extend_from_slice(&block[..count * 32 * 3]);
            }
            Some(pixels)
        })
        .unwrap();
    assert_eq!(actual.as_slice(), expected.as_ref());
    assert!(stream.with_rgb_rows(32, 25, |_| Some(())).is_none());
    let rgba = stream.decode_opaque_rgba(32, 24).unwrap();
    assert_eq!(rgba.len(), 32 * 24 * 4);
    for (pixel, &[r, g, b]) in rgba
        .as_chunks::<4>()
        .0
        .iter()
        .zip(expected.as_chunks::<3>().0)
    {
        assert_eq!(*pixel, [r, g, b, 255]);
    }
}
