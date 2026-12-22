use super::*;
use crate::render::rasterize;

// Vello samples four rows at once. A fractional clip can change the spans
// (and thus rounding) of the entire band containing the last row.
pub(super) fn last_band(height: u16) -> u16 {
    (height - 1) & !3
}

impl Layer {
    // A zoom into an opaque scan needs only the visible RGB samples. Keep the
    // decoded image in its original format for panning and zooming back out.
    pub(super) fn crop(
        &self,
        ctx: &mut RenderContext,
        transform: Affine,
        bounds: Rect,
        bottom: bool,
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
        let (width, height) = (ctx.width(), ctx.height());
        if bottom && !width.is_multiple_of(4) {
            return None;
        }
        let full_rows = if bottom { last_band(height) } else { height };
        if full_rows == 0 {
            return None;
        }
        let columns = self.indices((w, 1), (width, 1), transform, bounds);
        let rows = self.indices((1, h), (1, full_rows), transform, bounds);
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
        if bottom {
            let last = bottom_rows(&rgb.data, w, h);
            self.paint(ctx, Arc::new(last), transform, bounds, Extend::Repeat);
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
        self.paint(&mut ctx, Arc::new(ramp), transform, bounds, Extend::Pad);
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

// Keep the original transform for the clipped band. Repeating a power-of-two
// texture preserves the sample indices without translating the image. Four
// source rows suffice at 1:1 or larger, plus padding for the fractional edge.
fn bottom_rows(rgb: &[u8], width: u16, height: u16) -> Pixmap {
    const ROWS: u16 = 8;
    let mut strip = Pixmap::new(width, ROWS);
    let stride = usize::from(width);
    let data = strip.data_as_u8_slice_mut().as_chunks_mut::<4>().0;
    let end = usize::from(height);
    let first = end.saturating_sub(4);
    for y in first..first + usize::from(ROWS) {
        let src = y.min(end - 1) * stride * 3;
        let dst = y % usize::from(ROWS) * stride;
        for (pixel, &[r, g, b]) in data[dst..][..stride]
            .iter_mut()
            .zip(rgb[src..].as_chunks::<3>().0)
        {
            *pixel = [r, g, b, 255];
        }
    }
    strip.set_may_have_transparency(false);
    strip
}
