#[cfg(all(test, not(target_arch = "wasm32")))]
mod budget_tests;
mod paths;
mod scan;

use std::sync::Arc;

use hayro::hayro_interpret::TransformExt;
#[cfg(not(target_arch = "wasm32"))]
use hayro::hayro_syntax::object::{Dict, Name, Stream};
use hayro::hayro_syntax::{Pdf, page::Page};
use hayro::kurbo::Affine;
use hayro::vello_cpu::color::palette::css::WHITE;
use hayro::vello_cpu::{
    Pixmap, PixmapMut, RasterizerSettings, RenderContext, Resources, TargetInit,
};
use hayro::{RenderCache, RenderSettings, render_into};

use crate::ERR_INTERNAL;
pub(super) use worker::Cache;

pub(super) struct Tile {
    pub index: usize,
    pub scale: f32,
    pub x: i32,
    pub y: i32,
    pub width: u16,
    pub height: u16,
}

impl Tile {
    #[cfg(not(target_arch = "wasm32"))]
    fn bytes(&self) -> usize {
        usize::from(self.width) * usize::from(self.height) * 4
    }

    fn transform(&self, page: &Page<'_>) -> Affine {
        Affine::translate((-f64::from(self.x), -f64::from(self.y)))
            * Affine::scale(f64::from(self.scale))
            * page.initial_transform(true).to_kurbo()
    }

    #[cfg(not(target_arch = "wasm32"))]
    fn halves(self) -> (Self, Self) {
        // Rows of whole Vello tiles keep the pixels of an undivided draw.
        let height = (self.height / 2).next_multiple_of(4);
        let lower = Self {
            y: self.y + i32::from(height),
            height: self.height - height,
            ..self
        };
        (Self { height, ..self }, lower)
    }
}

const MAX_USES: u8 = 64;
/// What a page adds to the uses, as its glyphs join those of earlier pages.
const PAGE_USES: u8 = 8;
/// Font programs kept from earlier pages.
const FONT_BUDGET: usize = 4 << 20;
/// A content stream from which two threads draw faster than one.
#[cfg(not(target_arch = "wasm32"))]
const PARALLEL_CONTENT: usize = 64 << 10;
#[cfg(not(target_arch = "wasm32"))]
const PARALLEL_PIXELS: usize = 256 << 10;

// Hayro caches borrow the PDF and can accumulate rasterizations at each zoom.
#[derive(Default)]
struct Local<'a> {
    cache: RenderCache<'a>,
    page: usize,
    uses: u8,
    scan: Option<scan::Scan<'a>>,
    paths: Option<paths::Paths>,
}

impl<'a> Local<'a> {
    fn draw(
        &mut self,
        pdf: &'a Pdf,
        tile: Tile,
        out: &mut [u8],
        restore: impl FnOnce(Option<&mut scan::Scan<'a>>),
    ) -> Result<(), i32> {
        let page = pdf.pages().get(tile.index).ok_or(ERR_INTERNAL)?;
        let turned = self.page != tile.index;
        if turned || self.uses == 0 {
            self.paths = None;
            self.scan = scan::Scan::new(page);
            self.paths = scan::record_paths(page);
        }
        restore(self.scan.as_mut());
        if turned {
            self.uses = self.uses.saturating_add(PAGE_USES);
        }
        if self.uses >= MAX_USES || turned && self.cache.font_program_bytes() > FONT_BUDGET {
            self.cache = RenderCache::new();
            self.uses = 0;
        }
        if turned || self.uses == 0 {
            let record = self.paths.is_none() && self.scan.is_none();
            self.cache.cache_page(record.then_some(page));
        }
        self.page = tile.index;
        self.uses += 1;
        if let Some(scan) = &mut self.scan {
            let transform = tile.transform(page);
            if scan
                .draw(page, tile.width, tile.height, transform, out)
                .is_some()
            {
                return Ok(());
            }
            self.scan = None;
        }
        self.draw_page(page, tile, out);
        Ok(())
    }

    #[cfg(test)]
    fn pixels(&mut self, pdf: &'a Pdf, tile: Tile) -> Vec<u8> {
        let mut out = vec![0x5a; usize::from(tile.width) * usize::from(tile.height) * 4];
        self.draw(pdf, tile, &mut out, |_| {}).unwrap();
        out
    }

    #[cfg(target_arch = "wasm32")]
    fn draw_page(&self, page: &'a Page<'a>, tile: Tile, out: &mut [u8]) {
        draw_whole(page, &self.cache, &tile, out, self.paths.as_ref());
    }

    #[cfg(not(target_arch = "wasm32"))]
    fn draw_page(&self, page: &'a Page<'a>, tile: Tile, out: &mut [u8]) {
        let paths = self.paths.as_ref();
        if tile.height < 8 || !is_worth_two_threads(page) {
            return draw_whole(page, &self.cache, &tile, out, paths);
        }
        let (upper, lower) = tile.halves();
        let (upper_out, lower_out) = out.split_at_mut(upper.bytes());
        let Some(_permit) = pdfview_parallel::try_acquire() else {
            draw_whole(page, &RenderCache::new(), &upper, upper_out, paths);
            return draw_whole(page, &self.cache, &lower, lower_out, paths);
        };
        std::thread::scope(|scope| {
            let helper = worker::thread().spawn_scoped(scope, || {
                draw_whole(page, &RenderCache::new(), &upper, upper_out, paths);
            });
            draw_whole(page, &self.cache, &lower, lower_out, paths);
            finish(helper);
        });
    }
}

/// Waits for a helper. Its failure fails the draw.
#[cfg(not(target_arch = "wasm32"))]
fn finish(helper: std::io::Result<std::thread::ScopedJoinHandle<'_, ()>>) {
    let result = helper.map_err(|error| Box::new(error) as _);
    if let Err(panic) = result.and_then(|thread| thread.join()) {
        std::panic::resume_unwind(panic);
    }
}

/// Both threads decode an image that crosses the middle, so only small ones may.
#[cfg(not(target_arch = "wasm32"))]
fn is_worth_two_threads(page: &Page<'_>) -> bool {
    let mut content = page.content().len();
    let mut pixels = 0usize;
    let objects = &page.resources().x_objects;
    for object in objects
        .keys()
        .filter_map(|name| objects.get::<Stream<'_>>(name))
    {
        let dict = object.dict();
        if dict.get::<Name<'_>>(b"Subtype").as_deref() == Some(b"Image") {
            let (Some(w), Some(h)) = (dict.get::<u32>(b"Width"), dict.get::<u32>(b"Height")) else {
                return false;
            };
            pixels = pixels.saturating_add((w as usize).saturating_mul(h as usize));
        } else if dict
            .get::<Dict<'_>>(b"Resources")
            .is_some_and(|resources| resources.contains_key(b"XObject"))
        {
            return false;
        } else {
            content = content.saturating_add(dict.get::<usize>(b"Length").unwrap_or_default());
        }
    }
    content >= PARALLEL_CONTENT && pixels <= PARALLEL_PIXELS
}

fn draw_whole<'a>(
    page: &'a Page<'a>,
    cache: &RenderCache<'a>,
    tile: &Tile,
    out: &mut [u8],
    paths: Option<&paths::Paths>,
) {
    if let Some(paths) = paths {
        return paths.draw(page, tile, out);
    }
    let mut context = RenderContext::new(tile.width, tile.height);
    render_into(
        page,
        cache,
        crate::fonts::settings(),
        &RenderSettings::default(),
        &mut context,
        tile.transform(page),
    );
    rasterize_into(context, 0, out);
}

fn rasterize(context: RenderContext) -> Pixmap {
    let mut pixmap = Pixmap::new(context.width(), context.height());
    rasterize_into(context, 0, pixmap.data_as_u8_slice_mut());
    pixmap.set_may_have_transparency(false);
    pixmap
}

/// Fills `out` with the rows from `start`.
fn rasterize_into(mut context: RenderContext, start: u16, out: &mut [u8]) {
    context.flush();
    let (width, height) = (context.width(), context.height() - start);
    let target = PixmapMut::new(width, height, out).expect("a buffer for these rows");
    context.render_with(
        target,
        &mut Resources::default(),
        RasterizerSettings {
            target_init: TargetInit::Clear(WHITE),
            offset: (0, -i32::from(start)),
            ..Default::default()
        },
    );
}

// Only the worker touches Rc. The last document reference closes its channel,
// including when close runs on a different thread from render.
#[cfg(not(target_arch = "wasm32"))]
mod worker {
    use super::*;
    use std::sync::{
        Mutex, OnceLock, PoisonError,
        mpsc::{self, SyncSender},
    };

    enum Request {
        Draw(Tile, u32, Output, SyncSender<Result<(), i32>>),
        Trim,
    }

    /// The pixels of a caller that waits for the reply.
    struct Output(*mut [u8]);

    // SAFETY: the caller lends them to the worker until it replies.
    unsafe impl Send for Output {}

    pub(super) fn thread() -> std::thread::Builder {
        pdfview_parallel::thread().name("fpv-render".into())
    }

    struct Worker {
        sender: SyncSender<Request>,
        thread: std::thread::JoinHandle<()>,
    }

    fn start(
        pdf: Arc<Pdf>,
        scans: Arc<scan::Store>,
        slot: usize,
        second: pdfview_parallel::SecondWorker,
    ) -> Option<Worker> {
        let (sender, rx) = mpsc::sync_channel::<Request>(1);
        let thread = thread()
            .spawn(move || {
                if slot == 0 {
                    second.lend();
                }
                let mut local = Local::default();
                loop {
                    let request = if local.paths.is_some() {
                        match rx.recv_timeout(std::time::Duration::from_secs(5)) {
                            Ok(request) => request,
                            Err(mpsc::RecvTimeoutError::Timeout) => {
                                local.paths = None;
                                continue;
                            }
                            Err(mpsc::RecvTimeoutError::Disconnected) => break,
                        }
                    } else if let Ok(request) = rx.recv() {
                        request
                    } else {
                        break;
                    };
                    let Request::Draw(tile, order, out, reply) = request else {
                        scans.clear(slot);
                        local = Local::default();
                        continue;
                    };
                    // SAFETY: `Cache::render` borrows them until the reply below.
                    let out = unsafe { &mut *out.0 };
                    let result = std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| {
                        let index = tile.index;
                        let result = local.draw(&pdf, tile, out, |scan| match scan {
                            Some(scan) => scans.restore(slot, index, order, &pdf, scan),
                            // Text pages share the primary font cache. Keep the
                            // opposite page's scan for a turn back to its cover.
                            None => scans.clear(index % 2),
                        });
                        if let Some(scan) = &mut local.scan {
                            scans.retain(slot, index, order, scan);
                        }
                        result
                    }))
                    .unwrap_or_else(|_| {
                        local = Local::default();
                        Err(ERR_INTERNAL)
                    });
                    let _ = reply.send(result);
                }
            })
            .ok()?;
        Some(Worker { sender, thread })
    }

    #[derive(Default)]
    pub(crate) struct Cache {
        workers: [OnceLock<Worker>; 2],
        starting: Mutex<()>,
        primary: Mutex<()>,
        second: pdfview_parallel::SecondWorker,
        scans: Arc<scan::Store>,
    }

    impl Cache {
        #[cfg(any(target_vendor = "apple", target_os = "android"))]
        pub(crate) fn reuse_scans(&mut self, previous: &Self) {
            self.scans.clone_from(&previous.scans);
        }

        fn worker(
            &self,
            slot: usize,
            start: impl FnOnce() -> Option<Worker>,
        ) -> Result<&Worker, i32> {
            let cell = &self.workers[slot];
            if let Some(worker) = cell.get() {
                return Ok(worker);
            }
            let _guard = self.starting.lock().unwrap_or_else(PoisonError::into_inner);
            if cell.get().is_none() {
                let worker = if slot == 1 {
                    self.second.claim(start)
                } else {
                    start()
                };
                cell.set(worker.ok_or(ERR_INTERNAL)?)
                    .map_err(|_| ERR_INTERNAL)?;
            }
            cell.get().ok_or(ERR_INTERNAL)
        }

        pub(crate) fn trim(&self) {
            for (slot, worker) in self.workers.iter().enumerate() {
                if let Some(worker) = worker.get() {
                    // The caller is a background isolate. Queue the trim
                    // after any two outstanding draws, even on a full queue.
                    let _ = worker.sender.send(Request::Trim);
                } else {
                    // Scans from before a change of backing have no worker yet.
                    self.scans.clear(slot);
                }
            }
        }

        #[cfg(test)]
        pub(super) fn retained(&self) -> [usize; 2] {
            self.scans.sizes()
        }

        pub(crate) fn render(
            &self,
            pdf: &Arc<Pdf>,
            tile: Tile,
            order: u32,
            out: &mut [u8],
        ) -> Result<(), i32> {
            let page = pdf.pages().get(tile.index).ok_or(ERR_INTERNAL)?;
            let no_images = page.resources().x_objects.is_empty();
            // Reuse fonts and command buffers across sequential pages.
            // Concurrent phone bands can still run on separate workers.
            let primary = no_images.then(|| self.primary.try_lock());
            let slot = match primary {
                Some(Ok(_)) => 0,
                Some(Err(_)) => 1,
                // Run a decoder that can occupy all cores on one page at a
                // time. Two simultaneous JPEG 2000 decodes also double peak RSS.
                None if scan::parallel_image(page) => 0,
                None => tile.index % self.workers.len(),
            };
            // A zoom can require a full JPEG 2000 decode even for a small tile.
            let (w, h) = page.render_dimensions();
            if w * h * tile.scale * tile.scale > (2 << 20) as f32 {
                self.scans.discard_other_fits(tile.index);
            }
            // A large output buffer also competes with the other worker's cache.
            if u32::from(tile.width) * u32::from(tile.height) > 2 << 20
                && let Some(other) = self.workers[1 - slot].get()
            {
                let _ = other.sender.try_send(Request::Trim);
            }
            let worker = self.worker(slot, || {
                start(pdf.clone(), self.scans.clone(), slot, self.second.clone())
            })?;
            let (tx, rx) = mpsc::sync_channel(1);
            worker
                .sender
                .send(Request::Draw(tile, order, Output(out), tx))
                .map_err(|_| ERR_INTERNAL)?;
            rx.recv().map_err(|_| ERR_INTERNAL)?
        }
    }

    #[cfg(any(target_vendor = "apple", target_os = "android"))]
    #[test]
    fn trimming_reaches_scans_from_before_a_change_of_backing() {
        let samples = vec![b'7'; 32 * 24 * 3];
        let pdf = Arc::new(tests::document(&[
            ("/Type /Catalog /Pages 2 0 R".into(), vec![]),
            ("/Type /Pages /Kids [3 0 R] /Count 1".into(), vec![]),
            (
                "/Type /Page /Parent 2 0 R /MediaBox [0 0 32 24] /Contents 4 0 R
                 /Resources << /XObject << /I 5 0 R >> >>"
                    .into(),
                vec![],
            ),
            (String::new(), b"q 32 0 0 24 0 0 cm /I Do Q".to_vec()),
            (
                "/Type /XObject /Subtype /Image /Width 32 /Height 24
                 /ColorSpace /DeviceRGB /BitsPerComponent 8"
                    .into(),
                samples,
            ),
        ]));
        let previous = Cache::default();
        for order in 0..2 {
            let tile = Tile {
                index: 0,
                scale: 1.,
                x: 0,
                y: 0,
                width: 32,
                height: 24,
            };
            previous
                .render(&pdf, tile, order, &mut [0; 32 * 24 * 4])
                .unwrap();
        }
        let mut cache = Cache::default();
        cache.reuse_scans(&previous);
        assert!(cache.retained()[0] > 0);
        cache.trim();
        assert_eq!(cache.retained(), [0, 0]);
    }

    #[test]
    fn failed_worker_start_can_be_retried() {
        let cache = Cache::default();
        let bytes = include_bytes!("../../../flutter_pdfview/example/assets/demo-text.pdf");
        let pdf = Arc::new(Pdf::new(bytes.to_vec()).unwrap());
        for slot in 0..2 {
            assert!(matches!(cache.worker(slot, || None), Err(ERR_INTERNAL)));
            let _busy = (slot == 1).then(|| cache.primary.lock().unwrap());
            let tile = Tile {
                index: 0,
                scale: 1.,
                x: 0,
                y: 0,
                width: 10,
                height: 10,
            };
            cache.render(&pdf, tile, 0, &mut [0; 400]).unwrap();
            assert!(cache.workers[slot].get().is_some());
        }
    }

    impl Drop for Cache {
        fn drop(&mut self) {
            for worker in self.workers.iter_mut().filter_map(OnceLock::take) {
                drop(worker.sender);
                let _ = worker.thread.join();
            }
        }
    }
}

// Import-free wasm runs on a single thread. Bind the borrow to its owning Arc
// inside a safe cell, and keep just the most recently used document hot.
#[cfg(target_arch = "wasm32")]
mod worker {
    use super::*;
    use std::{
        cell::RefCell,
        sync::{OnceLock, Weak},
    };

    self_cell::self_cell! {
        struct Entry {
            owner: Arc<Pdf>,
            #[not_covariant]
            dependent: Local,
        }
    }
    thread_local! {
        static LAST: RefCell<Option<Entry>> = const { RefCell::new(None) };
    }

    #[derive(Default)]
    pub(crate) struct Cache(OnceLock<Weak<Pdf>>);

    impl Cache {
        pub(crate) fn render(
            &self,
            pdf: &Arc<Pdf>,
            tile: Tile,
            _: u32,
            out: &mut [u8],
        ) -> Result<(), i32> {
            self.0.get_or_init(|| Arc::downgrade(pdf));
            LAST.with_borrow_mut(|slot| {
                if slot
                    .as_ref()
                    .is_some_and(|e| !Arc::ptr_eq(e.borrow_owner(), pdf))
                {
                    *slot = None;
                }
                let entry =
                    slot.get_or_insert_with(|| Entry::new(pdf.clone(), |_| Local::default()));
                entry.with_dependent_mut(|pdf, local| local.draw(pdf, tile, out, |_| {}))
            })
        }
    }

    impl Drop for Cache {
        fn drop(&mut self) {
            self.trim();
        }
    }

    impl Cache {
        pub(crate) fn trim(&self) {
            if let Some(pdf) = self.0.get() {
                LAST.with_borrow_mut(|slot| {
                    if slot
                        .as_ref()
                        .is_some_and(|e| pdf.as_ptr() == Arc::as_ptr(e.borrow_owner()))
                    {
                        *slot = None;
                    }
                });
            }
        }
    }
}

pub(super) fn dark(pixels: &mut [u8]) {
    for p in pixels.as_chunks_mut::<4>().0 {
        // PdfColorMatrix's additive bias becomes alpha in premultiplied space.
        let alpha = i16::from(p[3]);
        let sum = i16::from(p[0]) + i16::from(p[1]) + i16::from(p[2]);
        let shift = alpha - (2 * sum + 1) / 3;
        for c in &mut p[..3] {
            *c = (i16::from(*c) + shift).clamp(0, alpha) as u8;
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    pub(super) fn document(objects: &[(String, Vec<u8>)]) -> Pdf {
        let mut bytes = b"%PDF-1.7\n".to_vec();
        for (i, (dict, data)) in objects.iter().enumerate() {
            bytes.extend(format!("{} 0 obj << {dict}", i + 1).bytes());
            if data.is_empty() {
                bytes.extend(b" >> endobj\n");
            } else {
                bytes.extend(format!(" /Length {} >> stream\n", data.len()).bytes());
                bytes.extend(data);
                bytes.extend(b"\nendstream endobj\n");
            }
        }
        bytes.extend(b"trailer << /Root 1 0 R >>\n%%EOF");
        Pdf::new(bytes).unwrap()
    }

    #[test]
    fn oversized_decoded_fonts_do_not_survive_a_page_turn() {
        use miniz_oxide::deflate::compress_to_vec_zlib;

        let mut font = include_bytes!(
            "../../../flutter_pdfview/example/assets/fonts/NotoSansThai-Regular.ttf"
        )
        .to_vec();
        font.resize(5 << 20, 0);
        let compressed = compress_to_vec_zlib(&font, 1);
        assert!(compressed.len() < FONT_BUDGET);
        let text = b"BT /F 10 Tf 1 5 Td (A) Tj ET";
        let fonts = "/Font <</F 6 0 R>>";
        for (resources, content) in [
            (format!("/Resources <<{fonts}>>"), text.as_slice()),
            ("/Resources <</XObject <</Fm 5 0 R>>>>".into(), b"/Fm Do"),
            (
                "/Annots [<</Subtype /Stamp /Rect [0 0 20 20] /AP <</N 5 0 R>>>>]".into(),
                b"q Q",
            ),
        ] {
            let pdf = document(&[
                ("/Type/Catalog/Pages 2 0 R".into(), vec![]),
                (
                    "/Type/Pages/Kids[3 0 R 8 0 R]/Count 2/MediaBox[0 0 20 20]".into(),
                    vec![],
                ),
                (
                    format!("/Type/Page/Parent 2 0 R/Contents 4 0 R {resources}"),
                    vec![],
                ),
                (String::new(), content.into()),
                (
                    format!("/Type/XObject/Subtype/Form/BBox[0 0 20 20]/Resources <<{fonts}>>"),
                    text.to_vec(),
                ),
                (
                    "/Type/Font/Subtype/TrueType/BaseFont/Test/FontDescriptor <</FontFile2 7 0 R>>"
                        .into(),
                    vec![],
                ),
                ("/Filter/FlateDecode".into(), compressed.clone()),
                ("/Type/Page/Parent 2 0 R".into(), vec![]),
            ]);
            let mut local = Local::default();
            for index in [0, 0, 1] {
                local.pixels(
                    &pdf,
                    Tile {
                        index,
                        scale: 1.,
                        x: 0,
                        y: 0,
                        width: 20,
                        height: 20,
                    },
                );
                if index == 0 {
                    assert_eq!(local.cache.font_program_bytes(), font.len(), "{resources}");
                }
            }
            assert_eq!(local.uses, 1, "{resources}");
            assert_eq!(local.cache.font_program_bytes(), 0);
        }
    }

    #[cfg(not(target_arch = "wasm32"))]
    #[test]
    fn dropping_cache_releases_pdf() {
        let bytes = include_bytes!("../../../flutter_pdfview/example/assets/demo-text.pdf");
        let pdf = Arc::new(Pdf::new(bytes.to_vec()).unwrap());
        let cache = Cache::default();
        for index in [0, 1] {
            cache
                .render(
                    &pdf,
                    Tile {
                        index,
                        scale: 1.,
                        x: 0,
                        y: 0,
                        width: 10,
                        height: 10,
                    },
                    0,
                    &mut [0; 400],
                )
                .unwrap();
        }
        let weak = Arc::downgrade(&pdf);
        drop(pdf);
        assert!(weak.upgrade().is_some());
        drop(cache);
        assert!(weak.upgrade().is_none());
    }

    #[test]
    fn raster_workers_match_short_serial_bands_including_the_last_row() {
        use hayro::kurbo::Rect;
        use hayro::vello_cpu::color::AlphaColor;

        let mut ctx = RenderContext::new(900, 809);
        for i in 0..500 {
            let x = f64::from(i * 37 % 903);
            let y = f64::from(i * 71 % 817);
            ctx.set_paint(AlphaColor::from_rgba8(i as u8, 70, 60, 150));
            ctx.fill_rect(&Rect::new(x + 0.1, y + 0.3, x + 87.5, y + 91.2));
        }
        ctx.flush();
        let mut serial = vec![0; 809 * 900 * 4];
        for (i, band) in serial.chunks_mut(400 * 900 * 4).enumerate() {
            let height = (band.len() / (900 * 4)) as u16;
            ctx.render_with(
                PixmapMut::new(900, height, band).unwrap(),
                &mut Resources::default(),
                RasterizerSettings {
                    target_init: TargetInit::Clear(WHITE),
                    offset: (0, -400 * i as i32),
                    ..Default::default()
                },
            );
        }
        let mut whole = vec![0; serial.len()];
        rasterize_into(ctx, 0, &mut whole);
        assert!(whole == serial);
    }

    #[test]
    fn only_round_caps_paint_zero_length_lines() {
        let pdf = document(&[
            ("/Type /Catalog /Pages 2 0 R".into(), vec![]),
            ("/Type /Pages /Count 1 /Kids [3 0 R]".into(), vec![]),
            (
                "/Type /Page /Parent 2 0 R /MediaBox [0 0 60 20] /Contents 4 0 R".into(),
                vec![],
            ),
            (
                String::new(),
                b"10 w 0 J 10 10 m 10 10 l S 1 J 30 10 m 30 10 l S 2 J 50 10 m 50 10 l S".to_vec(),
            ),
        ]);
        let tile = Tile {
            index: 0,
            scale: 1.0,
            x: 0,
            y: 0,
            width: 60,
            height: 20,
        };
        let pixels = Local::default().pixels(&pdf, tile);
        for row in pixels.as_chunks::<{ 60 * 4 }>().0 {
            assert!(
                row[..20 * 4]
                    .iter()
                    .chain(&row[40 * 4..])
                    .all(|&v| v == 255)
            );
        }
        let middle = (10 * 60 + 30) * 4;
        assert_eq!(&pixels[middle..middle + 4], &[0, 0, 0, 255]);
    }

    #[test]
    fn recorded_text_dashes_clips_and_images_match_a_fresh_interpretation() {
        let content = "q 1.1 0 0 0.9 0 2 cm 10 10 120 180 re W n
            q 180 0 0 190 0 0 cm /Im Do Q
            0 0 1 RG 2 w [3 2 4] 1 d 1 25 m 140 25 l S
            0 0.4 0 rg BT /F 16 Tf 5 80 Td (Replayed glyphs) Tj ET
            q 0.8 0.02 0.05 1 2 5 cm 11 40 m 60 45 l 130 95 l h W* n
            0.4 g 0 0 150 150 re f Q Q";
        let data = format!(
            "%PDF-1.7\n1 0 obj<</Type/Catalog/Pages 2 0 R>>endobj\n\
             2 0 obj<</Type/Pages/Kids[3 0 R]/Count 1>>endobj\n\
             3 0 obj<</Type/Page/Parent 2 0 R/MediaBox[0 0 160 200]/Contents 4 0 R\
             /Resources<</Font<</F 5 0 R>>/XObject<</Im 6 0 R>>>>>>endobj\n\
             4 0 obj<</Length {}>>stream\n{content}\nendstream endobj\n\
             5 0 obj<</Type/Font/Subtype/Type1/BaseFont/Helvetica>>endobj\n\
             6 0 obj<</Type/XObject/Subtype/Image/Width 2/Height 2/ColorSpace/DeviceRGB\
             /BitsPerComponent 8/Length 12>>stream\nabcdefghijkl\nendstream endobj\n\
             trailer<</Root 1 0 R>>\n%%EOF",
            content.len()
        );
        let pdf = Pdf::new(data.into_bytes()).unwrap();
        let mut local = Local::default();
        for (scale, x, y) in [
            (1.0, 0, 0),
            (2.735, 73, 110),
            (2.735, 220, 211),
            (0.5, 0, 0),
        ] {
            let tile = Tile {
                index: 0,
                scale,
                x,
                y,
                width: 160,
                height: 200,
            };
            let mut reference = vec![0; 160 * 200 * 4];
            draw_whole(
                &pdf.pages()[0],
                &RenderCache::new(),
                &tile,
                &mut reference,
                None,
            );
            assert!(reference.iter().any(|c| *c != 255));
            assert!(local.pixels(&pdf, tile) == reference);
        }
    }

    #[test]
    fn adjacent_tiles_join_like_a_single_render() {
        let bytes = include_bytes!("../../../flutter_pdfview/example/assets/demo-text.pdf");
        let pdf = Pdf::new(bytes.to_vec()).unwrap();
        let tile = |x, y, width, height| Tile {
            index: 0,
            scale: 2700. / 612.,
            x,
            y,
            width,
            height,
        };
        let whole = Local::default().pixels(&pdf, tile(512, 256, 1536, 128));
        let mut local = Local::default();
        // The first tile misses the text. Later tiles must still paint those glyphs.
        local.pixels(&pdf, tile(0, 0, 32, 32));
        for (x, width) in [(0, 256), (256, 1280)] {
            for (y, height) in [(0, 32), (32, 96)] {
                let tile = local.pixels(&pdf, tile(512 + x, 256 + y, width, height));
                let stride = usize::from(width) * 4;
                for (row, pixels) in tile.chunks_exact(stride).enumerate() {
                    let start = ((y as usize + row) * 1536 + x as usize) * 4;
                    assert!(
                        pixels == &whole[start..start + stride],
                        "tile ({x}, {y}), row {row}"
                    );
                }
            }
        }
    }

    #[test]
    fn fonts_stay_cached_across_pages_within_their_budget() {
        let bytes = include_bytes!("../../../flutter_pdfview/example/assets/demo-text.pdf");
        let pdf = Pdf::new(bytes.to_vec()).unwrap();
        let tile = |index| Tile {
            index,
            scale: 1.,
            x: 0,
            y: 0,
            width: 10,
            height: 10,
        };
        let mut local = Local::default();
        let mut uses = 0;
        for index in [0, 1, 0, 1] {
            local.pixels(&pdf, tile(index));
            assert!(local.uses > uses);
            uses = local.uses;
        }
        assert!((1..=FONT_BUDGET).contains(&local.cache.font_program_bytes()));
        for index in 0..100 {
            local.pixels(&pdf, tile(index % 2));
            assert!(local.uses <= MAX_USES);
        }
    }

    #[cfg(not(target_arch = "wasm32"))]
    #[test]
    fn halves_of_a_long_page_join_like_a_single_draw() {
        let squares: String = (0..4000)
            .map(|i| {
                let (x, y) = (i % 80 * 5, i / 80 * 8);
                format!("0.{} 0 0.5 rg {x} {y} 4 13 re f\n", i % 10)
            })
            .collect();
        let bytes = format!(
            "%PDF-1.7\n1 0 obj<</Type/Catalog/Pages 2 0 R>>endobj\n\
             2 0 obj<</Type/Pages/Kids[3 0 R]/Count 1>>endobj\n\
             3 0 obj<</Type/Page/Parent 2 0 R/MediaBox[0 0 400 400]/Contents 4 0 R>>endobj\n\
             4 0 obj<</Length {}>>stream\n{squares}\nendstream endobj\n\
             trailer<</Root 1 0 R>>\n%%EOF",
            squares.len()
        );
        let pdf = Pdf::new(bytes.into_bytes()).unwrap();
        let page = &pdf.pages()[0];
        assert!(is_worth_two_threads(page));
        for height in [400, 201, 9] {
            let tile = Tile {
                index: 0,
                scale: 1.,
                x: 0,
                y: 3,
                width: 400,
                height,
            };
            let mut whole = vec![0; tile.bytes()];
            draw_whole(page, &RenderCache::new(), &tile, &mut whole, None);
            assert!(Local::default().pixels(&pdf, tile) == whole);
        }
    }

    #[test]
    fn premultiplied_matrix() {
        let mut pixels = [0, 0, 0, 0, 128, 0, 0, 128, 20, 30, 40, 100, 255, 0, 0, 255];
        dark(&mut pixels);
        assert_eq!(
            pixels,
            [
                0, 0, 0, 0, 128, 43, 43, 128, 60, 70, 80, 100, 255, 85, 85, 255
            ]
        );
    }
}
