use super::{ImageData, Layer, MAX_BYTES, Scan};
use std::sync::Mutex;

// Only owned pixels cross worker boundaries. Each worker takes its layers
// out for the duration of a draw, keeping interpretation and rasterization
// independent of the other worker.
#[derive(Default)]
pub(crate) struct Store(Mutex<[Vec<Layer>; 2]>);

impl Store {
    pub(crate) fn restore(&self, slot: usize, scan: &mut Scan<'_>) {
        scan.layers = std::mem::take(&mut self.0.lock().unwrap()[slot]);
    }

    pub(crate) fn clear(&self, slot: usize) {
        let layers = std::mem::take(&mut self.0.lock().unwrap()[slot]);
        drop(layers);
    }

    pub(crate) fn retain(&self, slot: usize, scan: &mut Scan<'_>) {
        let layers = std::mem::take(&mut scan.layers);
        let size = bytes(&layers);
        if size > MAX_BYTES {
            return;
        }
        let mut stored = self.0.lock().unwrap();
        stored[slot] = layers;
        if size + bytes(&stored[1 - slot]) > MAX_BYTES {
            let evicted = std::mem::take(&mut stored[1 - slot]);
            drop(stored);
            drop(evicted);
        }
    }

    #[cfg(test)]
    pub(crate) fn sizes(&self) -> [usize; 2] {
        self.0.lock().unwrap().each_ref().map(bytes)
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
