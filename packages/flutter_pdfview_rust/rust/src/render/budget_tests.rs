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
    let draw = |index| {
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
            )
            .unwrap();
    };
    for index in [0, 1, 0] {
        draw(index);
        let sizes = cache.retained();
        assert!(sizes[index] >= 27_000_000);
        assert!(sizes.iter().sum::<usize>() <= 36 << 20, "{sizes:?}");
    }
    std::thread::scope(|scope| {
        scope.spawn(|| draw(0));
        draw(1);
    });
    let sizes = cache.retained();
    assert!(sizes.iter().sum::<usize>() <= 36 << 20);
    assert!(sizes.iter().any(|&bytes| bytes >= 27_000_000));
}
