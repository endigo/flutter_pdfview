//! Stream a large photograph through the vertical Hermite pass. Horizontal
//! filtering still uses the same pic-scale plan on a few rows at a time.
use super::*;
use hayro_interpret::RasterImage;

const ROWS: usize = 16;
const TAPS: usize = 8;

pub(super) fn decode(
    image: &RasterImage<'_>,
    target: Option<(u32, u32)>,
    scaler: &Scaler,
    transform: Affine,
    target_rect: Rect,
) -> Option<Vec<u8>> {
    let (w, h) = (
        u16::try_from(image.width()).ok()?,
        u16::try_from(image.height()).ok()?,
    );
    let (width, height) = (usize::from(w), usize::from(h));
    if width * height < 10 << 20 || !image.plain_rgb_jpeg() {
        return None;
    }
    let Some(target) = target else {
        return image.stream().decode_opaque_rgba(w, h);
    };
    let (cols, rows) = (target.0 as usize, target.1 as usize);
    // Limit this to near-uniform reductions where the normal plan filters
    // columns first, and at most eight rows contribute to any output row.
    if cols >= width
        || rows >= height
        || height > rows * 4
        || height * 10 < rows * 11
        || (width * rows).abs_diff(height * cols) > height * cols / 64
    {
        return None;
    }
    let matrix = transform
        * Affine::scale_non_uniform(width as f64 / cols as f64, height as f64 / rows as f64);
    let bounds = matrix.inverse().transform_rect_bbox(target_rect);
    if !bounds.is_finite() {
        return None;
    }
    // Keep the original image coordinates for Vello, including the rows
    // on both sides of a fractional or clipped edge.
    let visible = (bounds.y0.floor() as usize).saturating_sub(4)
        ..(bounds.y1.ceil() as usize).saturating_add(4);
    image.stream().with_rgb_rows(w, h, |read| {
        resize(read, width, height, cols, rows, scaler, visible)
    })
}

fn resize(
    read: &mut dyn FnMut(&mut [u8]) -> Option<usize>,
    width: usize,
    height: usize,
    cols: usize,
    rows: usize,
    scaler: &Scaler,
    visible: std::ops::Range<usize>,
) -> Option<Vec<u8>> {
    let plan = scaler
        .plan_rgb_resampling(ImageSize::new(width, ROWS), ImageSize::new(cols, ROWS))
        .ok()?;
    let stride = width * 3;
    let mut input = vec![0; (64 + TAPS) * stride];
    let mut filtered = vec![0; ROWS * stride];
    let mut rgb = vec![0; ROWS * cols * 3];
    let mut rgba = Vec::new();
    rgba.try_reserve_exact(cols * rows * 4).ok()?;
    let (mut first, mut end) = (0, 0);
    let stop = rows.min(visible.end);
    let start = visible.start.min(stop);
    rgba.resize(start * cols * 4, 0);
    for y in start..stop {
        let kernel = Kernel::new(y, height, rows)?;
        while end < kernel.start + kernel.len {
            let keep = kernel.start.min(end);
            input.copy_within((keep - first) * stride..(end - first) * stride, 0);
            first = keep;
            end += read(&mut input[(end - first) * stride..])?;
        }
        let row = (y - start) % ROWS;
        kernel.apply(
            &input[(kernel.start - first) * stride..],
            &mut filtered[row * stride..][..stride],
        );
        if row + 1 == ROWS || y + 1 == stop {
            let src = ImageStore::from_slice(&filtered, width, ROWS).ok()?;
            let mut dst = ImageStoreMut::from_slice(&mut rgb, cols, ROWS).ok()?;
            plan.resample(&src, &mut dst).ok()?;
            rgba.extend(
                rgb[..(row + 1) * cols * 3]
                    .as_chunks::<3>()
                    .0
                    .iter()
                    .flat_map(|&[r, g, b]| [r, g, b, 255]),
            );
        }
    }
    rgba.resize(rows * cols * 4, 0);
    Some(rgba)
}

struct Kernel {
    start: usize,
    len: usize,
    weights: [i32; TAPS],
}

impl Kernel {
    // Pixel centers are half a sample in from either edge. Keep offsets
    // rational until the f32 spline, then normalize and round to Q15.
    fn new(y: usize, height: usize, rows: usize) -> Option<Self> {
        let center = ((2 * y + 1) * height - rows) as i64;
        let denominator = 2 * rows as i64;
        let radius = 2 * height as i64;
        let start = (1 + (center - radius).div_euclid(denominator)).max(0) as usize;
        let end = (((center + radius - 1) / denominator + 1) as usize).min(height);
        let len = end.checked_sub(start)?;
        let mut taps = [0.; TAPS];
        let scale = (rows as f64 / height as f64) as f32;
        for (k, tap) in taps.get_mut(..len)?.iter_mut().enumerate() {
            let distance = (denominator * (start + k) as i64 - center).unsigned_abs();
            let x = (distance as f64 / denominator as f64) as f32 * scale;
            let square = x * x;
            *tap = f64::from((12. * (square * x) - 18. * square + 6.) * (1. / 6.));
        }
        let sum = taps.iter().sum::<f64>();
        let mut weights = taps.map(|v| ((v / sum) as f32 * 32768.).round() as i32);
        let largest = (0..len).max_by_key(|&i| (weights[i], TAPS - i))?;
        weights[largest] += 32768 - weights.iter().sum::<i32>();
        if weights[largest] > 32767 {
            return None;
        }
        Some(Self {
            start,
            len,
            weights,
        })
    }

    fn apply(&self, src: &[u8], dst: &mut [u8]) {
        match self.len {
            1 => self.row::<1>(src, dst),
            2 => self.row::<2>(src, dst),
            3 => self.row::<3>(src, dst),
            4 => self.row::<4>(src, dst),
            5 => self.row::<5>(src, dst),
            6 => self.row::<6>(src, dst),
            7 => self.row::<7>(src, dst),
            8 => self.row::<8>(src, dst),
            _ => unreachable!(),
        }
    }

    #[inline(always)]
    fn row<const N: usize>(&self, src: &[u8], dst: &mut [u8]) {
        let stride = dst.len();
        let rows: [&[u8]; N] = std::array::from_fn(|j| &src[j * stride..][..stride]);
        for (i, pixel) in dst.iter_mut().enumerate() {
            let mut sum = 1 << 14;
            for (row, &weight) in rows.iter().zip(&self.weights) {
                sum += i32::from(row[i]) * weight;
            }
            *pixel = (sum >> 15) as u8;
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn bounded_strips_match_whole_hermite_with_partial_last_rows() {
        let scaler = Scaler::new(ResamplingFunction::Hermite);
        let (width, height) = (193, 257);
        let mut state = 23_u32;
        let data: Vec<u8> = (0..width * height * 3)
            .map(|_| {
                state = state.wrapping_mul(1664525).wrapping_add(1013904223);
                (state >> 24) as u8
            })
            .collect();
        for rows in 65..=233 {
            let cols = (rows * width + height / 2) / height;
            let reference = super::super::resize_rgb(
                &scaler,
                data.clone(),
                (width as u32, height as u32),
                (cols as u32, rows as u32),
            );
            let mut strips = data.chunks(16 * width * 3);
            let mut read = |buffer: &mut [u8]| {
                let strip = strips.next()?;
                assert!(buffer.len() <= 72 * width * 3);
                buffer[..strip.len()].copy_from_slice(strip);
                Some(strip.len() / (width * 3))
            };
            let range = if rows % 2 == 0 { 7..rows - 2 } else { 0..rows };
            let bytes =
                resize(&mut read, width, height, cols, rows, &scaler, range.clone()).unwrap();
            assert_eq!(bytes.len(), cols * rows * 4);
            for i in range.start * cols..range.end * cols {
                assert_eq!(
                    &bytes[4 * i..4 * i + 3],
                    &reference[3 * i..3 * i + 3],
                    "row count {rows}, pixel {i}"
                );
                assert_eq!(bytes[4 * i + 3], 255);
            }
        }
    }
}
