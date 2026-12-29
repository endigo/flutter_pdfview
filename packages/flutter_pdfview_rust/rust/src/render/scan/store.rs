use super::{Layer, MAX_BYTES, Scan, photos};
use hayro::hayro_interpret::CacheKey;
use hayro::hayro_syntax::{
    Pdf,
    object::{Name, ObjectIdentifier, Stream},
};
use std::sync::Mutex;

// Only owned pixels cross worker boundaries. Each worker takes its layers
// out for the duration of a draw, keeping interpretation and rasterization
// independent of the other worker.
#[derive(Default)]
pub(crate) struct Store(Mutex<Vec<Entry>>);

struct Entry {
    slot: usize,
    page: usize,
    order: u32,
    photo: Option<ObjectIdentifier>,
    layers: Vec<Layer>,
}

impl Entry {
    fn is_fit(&self) -> bool {
        matches!(self.layers.as_slice(), [layer] if layer.samples.is_none()
            && layer.scaled.is_some() && layer.bytes() <= super::MAX_FIT)
    }
}

impl Store {
    pub(crate) fn restore(
        &self,
        slot: usize,
        page: usize,
        order: u32,
        pdf: &Pdf,
        scan: &mut Scan<'_>,
    ) {
        let mut stored = self.0.lock().unwrap();
        let found = stored.iter().position(|entry| entry.page == page);
        if let Some(i) = found {
            scan.layers = stored.swap_remove(i).layers;
        } else if let Some(id) = scan.single_photo {
            // Never consult the PDF under the cache lock. Resolving a stream
            // can need I/O and can fail if the mapping has been revoked.
            let candidate = stored.iter().find_map(|e| e.photo);
            drop(stored);
            let mut incoming = 0;
            let matching = candidate.and_then(|previous| {
                let current = pdf.xref().get::<Stream<'_>>(id)?;
                let old = pdf.xref().get::<Stream<'_>>(previous)?;
                if photos::same_photo(&old, &current) {
                    return Some((previous, current.cache_key()));
                }
                if scan.keeps_samples
                    && current.dict().get::<Name<'_>>(b"ColorSpace").as_deref()
                        == Some(b"DeviceRGB")
                {
                    incoming = super::native_bytes(&current) / 4 * 3;
                }
                None
            });
            stored = self.0.lock().unwrap();
            if let Some((previous, key)) = matching
                && let Some(i) = stored.iter().position(|e| e.photo == Some(previous))
            {
                scan.layers = stored.swap_remove(i).layers;
                scan.layers[0].key = key;
            } else if incoming > 0 {
                // Release an older scan before decoding its replacement when the
                // two sets of native samples cannot coexist in the cache.
                stored.retain_mut(|e| {
                    let keep =
                        e.order >= order || bytes(&e.layers) <= MAX_BYTES.saturating_sub(incoming);
                    #[cfg(target_vendor = "apple")]
                    if !keep
                        && scan.image_transform.is_some()
                        && let [old] = e.layers.as_mut_slice()
                        && old.rgb.as_ref().is_some_and(|p| p.len == incoming)
                    {
                        let mut empty = Layer::new(0);
                        empty.rgb = old.rgb.take();
                        scan.layers.push(empty);
                    }
                    keep
                });
            }
        }
        stored.retain(|e| e.slot != slot || e.is_fit());
    }

    pub(crate) fn discard_other_fits(&self, page: usize) {
        self.0
            .lock()
            .unwrap()
            .retain(|e| e.page == page || !e.is_fit());
    }

    pub(crate) fn clear(&self, slot: usize) {
        self.0.lock().unwrap().retain(|e| e.slot != slot);
    }

    pub(crate) fn retain(&self, slot: usize, page: usize, order: u32, scan: &mut Scan<'_>) {
        #[cfg(target_vendor = "apple")]
        for layer in &mut scan.layers {
            if let Some(pixels) = &mut layer.rgb {
                pixels.release();
            }
        }
        let layers = std::mem::take(&mut scan.layers);
        let size = bytes(&layers);
        if size > MAX_BYTES {
            return;
        }
        let photo = scan.single_photo.filter(|_| layers.len() == 1);
        let mut stored = self.0.lock().unwrap();
        stored.push(Entry {
            slot,
            page,
            order,
            layers,
            photo,
        });
        // Allow one extra fit for going back. A slower neighbor may finish
        // after a newer request, so evict by request order, not completion.
        while stored.len() > 3 || stored.iter().map(|e| bytes(&e.layers)).sum::<usize>() > MAX_BYTES
        {
            let oldest = stored
                .iter()
                .enumerate()
                .min_by_key(|(_, e)| e.order)
                .unwrap()
                .0;
            stored.swap_remove(oldest);
        }
    }

    #[cfg(test)]
    pub(crate) fn sizes(&self) -> [usize; 2] {
        let mut sizes = [0; 2];
        for entry in self.0.lock().unwrap().iter() {
            sizes[entry.slot] += bytes(&entry.layers);
        }
        sizes
    }
}

fn bytes(layers: &Vec<Layer>) -> usize {
    let storage = layers.capacity().saturating_mul(size_of::<Layer>());
    layers
        .iter()
        .map(Layer::bytes)
        .fold(storage, usize::saturating_add)
}

#[cfg(test)]
mod tests {
    use super::*;
    use hayro::vello_cpu::Pixmap;
    use std::sync::Arc;

    #[test]
    fn only_a_newer_photo_that_needs_the_space_evicts_before_decoding() {
        let photo = |width| {
            (
                format!(
                    "/Subtype /Image /Width {width} /Height 3000 /ColorSpace /DeviceRGB /Filter /DCTDecode"
                ),
                vec![width as u8],
            )
        };
        let pdf = crate::render::tests::document(&[
            ("/Type /Catalog /Pages 2 0 R".into(), vec![]),
            ("/Type /Pages /Kids [] /Count 0".into(), vec![]),
            photo(2500),
            photo(200),
            photo(2600),
        ]);
        let store = Store::default();
        let mut layer = Layer::new(1);
        layer.image = Some(Arc::new(Pixmap::new(2500, 2000)));
        let mut scan = Scan {
            single_photo: Some(ObjectIdentifier::new(3, 0)),
            layers: vec![layer],
            keeps_samples: true,
            ..Scan::default()
        };
        store.retain(0, 0, 2, &mut scan);
        for (id, order, keep) in [(4, 3, true), (5, 1, true), (5, 3, false)] {
            scan.single_photo = Some(ObjectIdentifier::new(id, 0));
            store.restore(1, 1, order, &pdf, &mut scan);
            assert_eq!(store.sizes()[0] > 0, keep);
        }
    }

    #[test]
    fn going_back_can_claim_a_fit_until_it_is_evicted() {
        use hayro::hayro_interpret::{ImageData, LumaData};

        let bytes = include_bytes!("../../../../../flutter_pdfview/example/assets/demo-text.pdf");
        let pdf = Pdf::new(bytes.to_vec()).unwrap();
        let store = Store::default();
        let mut scan = Scan::default();
        for page in 0..4 {
            store.restore(page % 2, page, page as u32, &pdf, &mut scan);
            assert!(scan.layers.is_empty());
            let mut layer = Layer::new(page as u128);
            layer.scaled = Some(ImageData::Luma(LumaData {
                data: vec![7; 32 * 24],
                width: 32,
                height: 24,
                interpolate: false,
                scale_factors: (1., 1.),
            }));
            scan.layers.push(layer);
            store.retain(page % 2, page, page as u32, &mut scan);
        }
        store.restore(0, 0, 4, &pdf, &mut scan);
        assert!(scan.layers.is_empty());
        store.discard_other_fits(1);
        assert_eq!(store.sizes()[0], 0);
        store.restore(1, 1, 5, &pdf, &mut scan);
        assert_eq!(scan.layers[0].key, 1);
        assert!(scan.layers[0].scaled.is_some());
    }

    #[test]
    fn slower_neighbor_does_not_displace_the_last_requested_scan() {
        let store = Store::default();
        let mut scan = Scan::default();
        for (slot, order) in [(0, 2), (1, 1)] {
            let mut layer = Layer::new(1);
            layer.image = Some(Arc::new(Pixmap::new(2500, 2000)));
            scan.layers.push(layer);
            store.retain(slot, slot, order, &mut scan);
        }
        let [current, neighbor] = store.sizes();
        assert!(current >= 20_000_000);
        assert_eq!(neighbor, 0);
    }
}
