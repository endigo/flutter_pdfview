use super::*;
use miniz_oxide::deflate::compress_to_vec_zlib;

fn scans() -> Arc<Pdf> {
    let image = compress_to_vec_zlib(&vec![127; 3000 * 3000 * 3], 1);
    let content = "q 3000 0 0 3000 0 0 cm /Image Do Q";
    let mut bytes = format!(
        "%PDF-1.7
1 0 obj << /Type /Catalog /Pages 2 0 R >> endobj
2 0 obj << /Type /Pages /Kids [3 0 R 4 0 R] /Count 2 >> endobj
3 0 obj << /Type /Page /Parent 2 0 R /MediaBox [0 0 3000 3000] /Contents 5 0 R
/Resources << /XObject << /Image 6 0 R >> >> >> endobj
4 0 obj << /Type /Page /Parent 2 0 R /MediaBox [0 0 3000 3000] /Contents 5 0 R
/Resources << /XObject << /Image 6 0 R >> >> >> endobj
5 0 obj << /Length {} >> stream
{content}
endstream
endobj
6 0 obj << /Type /XObject /Subtype /Image /Width 3000 /Height 3000 /ColorSpace /DeviceRGB
/BitsPerComponent 8 /Filter /FlateDecode /Length {} >> stream
",
        content.len(),
        image.len()
    )
    .into_bytes();
    bytes.extend(image);
    bytes.extend(b"\nendstream\nendobj\ntrailer << /Root 1 0 R /Size 7 >>\n%%EOF");
    Arc::new(Pdf::new(bytes).unwrap())
}

#[test]
fn adjacent_scans_share_one_budget_and_keep_the_last_page() {
    let pdf = scans();
    let cache = Cache::default();
    let draw = |index, order| {
        cache
            .render(
                &pdf,
                Tile {
                    index,
                    scale: 0.25,
                    x: 0,
                    y: 0,
                    width: 750,
                    height: 750,
                },
                order,
                &mut vec![0; 750 * 750 * 4],
            )
            .unwrap();
    };
    for (order, index) in [0, 1, 0].into_iter().enumerate() {
        draw(index, order as u32);
        let sizes = cache.retained();
        assert!(sizes[index] >= 27_000_000);
        assert!(sizes.iter().sum::<usize>() <= 36 << 20, "{sizes:?}");
    }
    for (order, last) in [(10, 0), (20, 1), (30, 0)] {
        std::thread::scope(|scope| {
            scope.spawn(|| draw(last, order + 1));
            draw(1 - last, order);
        });
        let sizes = cache.retained();
        assert!(sizes[last] >= 27_000_000, "{sizes:?}");
        assert!(sizes.iter().sum::<usize>() <= 36 << 20, "{sizes:?}");
    }
    cache.trim();
    let deadline = std::time::Instant::now() + std::time::Duration::from_secs(5);
    while cache.retained() != [0, 0] {
        assert!(std::time::Instant::now() < deadline);
        std::thread::yield_now();
    }
    draw(0, 40);
    assert!(cache.retained()[0] >= 27_000_000);
}

#[test]
fn turning_to_a_page_without_images_keeps_the_cover() {
    let content = "q 200 0 0 200 0 0 cm /Cover Do Q";
    let bytes = format!(
        "%PDF-1.7
1 0 obj << /Type /Catalog /Pages 2 0 R >> endobj
2 0 obj << /Type /Pages /Kids [3 0 R 4 0 R] /Count 2 /MediaBox [0 0 200 200] >> endobj
3 0 obj << /Type /Page /Parent 2 0 R /Contents 5 0 R
/Resources << /XObject << /Cover 6 0 R >> >> >> endobj
4 0 obj << /Type /Page /Parent 2 0 R >> endobj
5 0 obj << /Length {} >> stream
{content}
endstream
endobj
6 0 obj << /Type /XObject /Subtype /Image /Width 2 /Height 2 /ColorSpace /DeviceRGB
/BitsPerComponent 8 /Length 12 >> stream
abcdefghijkl
endstream
endobj
trailer << /Root 1 0 R /Size 7 >>
%%EOF",
        content.len()
    );
    let pdf = Arc::new(Pdf::new(bytes.into_bytes()).unwrap());
    let cache = Cache::default();
    for index in [0, 1, 0] {
        let tile = Tile {
            index,
            scale: 0.5,
            x: 0,
            y: 0,
            width: 100,
            height: 100,
        };
        cache.render(&pdf, tile, 0, &mut vec![0; 40_000]).unwrap();
        assert!(cache.retained()[0] >= 12);
    }
}
