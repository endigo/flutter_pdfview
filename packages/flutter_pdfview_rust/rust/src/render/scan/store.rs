use super::{ImageData, Layer, MAX_BYTES, Scan};
use std::sync::Mutex;

// Only owned pixels cross worker boundaries. Each worker takes its layers
// out for the duration of a draw, keeping interpretation and rasterization
// independent of the other worker.
#[derive(Default)]
pub(crate) struct Store(Mutex<[Entry; 2]>);

#[derive(Default)]
struct Entry {
    order: u64,
    layers: Vec<Layer>,
}

impl Store {
    pub(crate) fn restore(&self, slot: usize, scan: &mut Scan<'_>) {
        scan.layers = std::mem::take(&mut self.0.lock().unwrap()[slot].layers);
    }

    pub(crate) fn clear(&self, slot: usize) {
        let layers = std::mem::take(&mut self.0.lock().unwrap()[slot]);
        drop(layers);
    }

    pub(crate) fn retain(&self, slot: usize, order: u64, scan: &mut Scan<'_>) {
        let layers = std::mem::take(&mut scan.layers);
        let size = bytes(&layers);
        if size > MAX_BYTES {
            return;
        }
        let mut stored = self.0.lock().unwrap();
        stored[slot] = Entry { order, layers };
        if size + bytes(&stored[1 - slot].layers) > MAX_BYTES {
            // A slower neighbor can finish after a more recent request.
            let older = usize::from(stored[1].order < stored[0].order);
            let evicted = std::mem::take(&mut stored[older]);
            drop(stored);
            drop(evicted);
        }
    }

    #[cfg(test)]
    pub(crate) fn sizes(&self) -> [usize; 2] {
        self.0
            .lock()
            .unwrap()
            .each_ref()
            .map(|entry| bytes(&entry.layers))
    }
}

fn bytes(layers: &Vec<Layer>) -> usize {
    let mut total = layers.capacity() * size_of::<Layer>();
    for layer in layers {
        total += match &layer.samples {
            Some(ImageData::Rgb(rgb)) => rgb.data.capacity(),
            Some(ImageData::Luma(gray)) => gray.data.capacity(),
            None => 0,
        };
        if let Some(image) = &layer.image {
            total += image.data_as_u8_slice().len();
        }
    }
    total
}

#[cfg(test)]
mod tests {
    use super::*;
    use hayro::vello_cpu::Pixmap;
    use std::sync::Arc;

    #[test]
    fn slower_neighbor_does_not_displace_the_last_requested_scan() {
        let store = Store::default();
        let mut scan = Scan::default();
        for (slot, order) in [(0, 2), (1, 1)] {
            scan.layers.push(Layer {
                key: 1,
                image: Some(Arc::new(Pixmap::new(2500, 2000))),
                samples: None,
                ink: None,
                interpolate: false,
            });
            store.retain(slot, order, &mut scan);
        }
        let [current, neighbor] = store.sizes();
        assert!(current >= 20_000_000);
        assert_eq!(neighbor, 0);
    }
}
