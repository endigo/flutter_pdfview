use super::*;
use crate::render::rasterize;

/// Resampling rounds the size up to whole pixels, so its result shrinks slightly.
const MIN_SCALE: f64 = 0.9;

// Vello samples four rows at once. A fractional clip can change the spans
// (and thus rounding) of the entire band containing the last row.
pub(super) fn last_band(height: u16) -> u16 {
    (height - 1) & !3
}

impl Layer {
    /// Copies an opaque image that covers the target, as Vello would paint it.
    ///
    /// The image keeps its original format, for panning and zooming back out.
    pub(super) fn copy(
        &self,
        ctx: &mut RenderContext,
        placement: Placement,
        clipped: bool,
        out: &mut [u8],
    ) -> Option<()> {
        let [sx, b, c, sy, _, _] = placement.transform.as_coeffs();
        if !placement.transform.is_finite()
            || b != 0.
            || c != 0.
            || sx < MIN_SCALE
            || sy < MIN_SCALE
            || self.interpolate
            || self.ink.is_some()
        {
            return None;
        }
        let source = (self.source.width, self.source.height);
        if let Some(data) = self.rgb()
            && source == (placement.width.into(), placement.height.into())
        {
            return self.copy_samples::<3>(data, ctx, placement, clipped, out);
        }
        let samples = [&self.scaled, &self.samples]
            .into_iter()
            .flatten()
            .find(|samples| fits(samples, placement))?;
        match samples {
            ImageData::Rgb(rgb) => self.copy_samples::<3>(&rgb.data, ctx, placement, clipped, out),
            ImageData::Luma(gray) => {
                self.copy_samples::<1>(&gray.data, ctx, placement, clipped, out)
            }
        }
    }

    fn copy_samples<const N: usize>(
        &self,
        data: &[u8],
        ctx: &mut RenderContext,
        placement: Placement,
        clipped: bool,
        out: &mut [u8],
    ) -> Option<()> {
        let Placement {
            transform,
            width: w,
            height: h,
        } = placement;
        let (width, height) = (ctx.width(), ctx.height());
        if clipped && !width.is_multiple_of(4) {
            return None;
        }
        let full_rows = if clipped { last_band(height) } else { height };
        if full_rows == 0 {
            return None;
        }
        let bounds = placement.bounds();
        let columns = self.indices((w, 1), (width, 1), transform, bounds);
        let rows = self.indices((1, h), (1, full_rows), transform, bounds);
        if columns.iter().any(|&x| x >= usize::from(w)) || rows.iter().any(|&y| y >= usize::from(h))
        {
            return None;
        }
        let first = columns[0];
        let adjacent = columns.iter().zip(first..).all(|(&x, next)| x == next);
        let samples = data.as_chunks::<N>().0;
        for (line, y) in out.chunks_exact_mut(usize::from(width) * 4).zip(rows) {
            let source = &samples[y * usize::from(w)..][..usize::from(w)];
            let line = line.as_chunks_mut::<4>().0;
            if adjacent {
                for (pixel, sample) in line.iter_mut().zip(&source[first..]) {
                    *pixel = opaque(sample);
                }
            } else {
                for (pixel, &x) in line.iter_mut().zip(&columns) {
                    *pixel = opaque(&source[x]);
                }
            }
        }
        if clipped {
            let last = bottom_rows(samples, w, h);
            self.paint_in_group(ctx, Arc::new(last), transform, bounds, Extend::Repeat);
        }
        Some(())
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
        self.paint_in_group(&mut ctx, Arc::new(ramp), transform, bounds, Extend::Pad);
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
// texture preserves the sample indices without translating the image. The band
// shows at most five source rows, plus padding for the fractional edge.
fn bottom_rows<const N: usize>(samples: &[[u8; N]], width: u16, height: u16) -> Pixmap {
    const ROWS: usize = 8;
    let mut strip = Pixmap::new(width, ROWS as u16);
    let stride = usize::from(width);
    let data = strip.data_as_u8_slice_mut().as_chunks_mut::<4>().0;
    let end = usize::from(height);
    let first = end.saturating_sub(6);
    for y in first..first + ROWS {
        let source = &samples[y.min(end - 1) * stride..][..stride];
        for (pixel, sample) in data[y % ROWS * stride..].iter_mut().zip(source) {
            *pixel = opaque(sample);
        }
    }
    strip.set_may_have_transparency(false);
    strip
}
