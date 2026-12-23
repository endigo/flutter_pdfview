//! Run with cargo run --release --example bench -- file.pdf
use flutter_pdfview_engine::*;
use std::{env, fs, ptr::null, time::Instant};

fn main() -> Result<(), String> {
    let path = env::args_os().nth(1).ok_or("expected a PDF path")?;
    let bytes = fs::read(path).map_err(|e| e.to_string())?;
    let start = Instant::now();
    let doc = unsafe { fpv_open(bytes.as_ptr(), bytes.len(), null(), 0) };
    if doc <= 0 {
        return Err(format!("fpv_open failed ({doc})"));
    }
    println!(
        "Opened {} pages in {:?}",
        fpv_page_count(doc),
        start.elapsed()
    );
    let result = measure(doc);
    fpv_close(doc);
    result
}

fn measure(doc: i32) -> Result<(), String> {
    let mut out = vec![0; 512 * 512 * 4];
    let render = |out: &mut [u8], i: i32| {
        let result = unsafe {
            fpv_render(
                doc,
                0,
                2.,
                512 * (i % 2),
                512 * ((i / 2) % 2),
                512,
                512,
                0,
                0,
                out.as_mut_ptr(),
                out.len(),
            )
        };
        if result < 0 {
            return Err(format!("fpv_render failed ({result})"));
        }
        Ok(())
    };
    let start = Instant::now();
    render(&mut out, 0)?;
    println!(
        "First 512 × 512 tile on page 1 at 2× took {:?}",
        start.elapsed()
    );
    let start = Instant::now();
    for i in 1..=32 {
        render(&mut out, i)?;
    }
    println!("Mean over 32 more tiles was {:?}", start.elapsed() / 32);
    Ok(())
}
