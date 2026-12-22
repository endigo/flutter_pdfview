use super::*;
use crate::render::rasterize;

impl Layer {
    // A zoom into an opaque scan needs only the visible RGB samples. Keep the
    // decoded image in its original format for panning and zooming back out.
    pub(super) fn crop(
        &self,
        width: u16,
        height: u16,
        transform: Affine,
        bounds: Rect,
    ) -> Option<Pixmap> {
        let [sx, b, c, sy, _, _] = transform.as_coeffs();
        if !transform.is_finite()
            || b != 0.
            || c != 0.
            || sx < 1.
            || sy < 1.
            || self.interpolate
            || self.ink.is_some()
        {
            return None;
        }
        let ImageData::Rgb(rgb) = self.samples.as_ref()? else {
            return None;
        };
        let w = u16::try_from(rgb.width).ok()?;
        let h = u16::try_from(rgb.height).ok()?;
        let columns = self.indices((w, 1), (width, 1), transform, bounds);
        let rows = self.indices((1, h), (1, height), transform, bounds);
        if columns.iter().any(|&x| x >= usize::from(w)) || rows.iter().any(|&y| y >= usize::from(h))
        {
            return None;
        }
        let mut output = Pixmap::new(width, height);
        for (line, y) in output
            .data_as_u8_slice_mut()
            .chunks_exact_mut(usize::from(width) * 4)
            .zip(rows)
        {
            let offset = y * usize::from(w) * 3;
            let source = rgb.data[offset..][..usize::from(w) * 3].as_chunks::<3>().0;
            for (pixel, &x) in line.as_chunks_mut::<4>().0.iter_mut().zip(&columns) {
                let [r, g, b] = source[x];
                *pixel = [r, g, b, 255];
            }
        }
        Some(output)
    }

    // Vello advances sample positions in f32 within a span. Rounding the inverse
    // transform per pixel instead can select a neighboring sample. Draw one row
    // and one column of source indices with the same sampler as the full image.
    fn indices(
        &self,
        source: (u16, u16),
        target: (u16, u16),
        transform: Affine,
        bounds: Rect,
    ) -> Vec<usize> {
        let (w, h) = source;
        let mut ramp = Pixmap::new(w, h);
        for (i, p) in ramp
            .data_as_u8_slice_mut()
            .as_chunks_mut::<4>()
            .0
            .iter_mut()
            .enumerate()
        {
            let [lo, hi] = (i as u16).to_le_bytes();
            *p = [lo, hi, 0, 255];
        }
        ramp.set_may_have_transparency(false);
        let (width, height) = target;
        let mut ctx = RenderContext::new(width, height);
        ctx.push_layer(None, Some(Default::default()), Some(1.), None, None);
        self.paint(&mut ctx, Arc::new(ramp), transform, bounds);
        ctx.pop_layer();
        rasterize(ctx)
            .data_as_u8_slice()
            .as_chunks::<4>()
            .0
            .iter()
            .map(|&[lo, hi, _, _]| u16::from_le_bytes([lo, hi]) as usize)
            .collect()
    }
}
