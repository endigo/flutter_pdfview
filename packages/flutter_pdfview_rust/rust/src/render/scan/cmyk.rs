//! Plain DeviceCMYK photographs. Hayro still reads the filter chain and
//! handles JPEG color transforms. Only the final ICC pass is split into chunks.
use super::*;
use hayro::hayro_interpret::RasterImage;
use hayro::hayro_syntax::object::stream::{ImageColorSpace, ImageDecodeParams};
use moxcms::{ColorProfile, Layout, Transform8BitExecutor};
use std::sync::LazyLock;

// Same CGATS profile and transform as Hayro 0.10's DeviceCmyk.
static TRANSFORM: LazyLock<Option<Arc<Transform8BitExecutor>>> = LazyLock::new(|| {
    let profile =
        include_bytes!("../../../vendor/hayro-jpeg2000/assets/CGATS001Compat-v2-micro.icc");
    ColorProfile::new_from_slice(profile)
        .ok()?
        .create_transform_8bit(
            Layout::Rgba,
            &ColorProfile::new_srgb(),
            Layout::Rgb,
            Default::default(),
        )
        .ok()
});

pub(super) fn convert(image: &RasterImage<'_>) -> Option<ImageData> {
    let (width, height) = (image.width(), image.height());
    let count = (width as usize).checked_mul(height as usize)?;
    let stream = image.stream();
    let dict = stream.dict();
    if !(256 << 10..=PIXEL_BUDGET / 4).contains(&count)
        || dict.get::<Name<'_>>(b"ColorSpace").as_deref() != Some(b"DeviceCMYK")
        || dict.get::<u8>(b"BitsPerComponent") != Some(8)
        || [b"D".as_slice(), b"Decode", b"BPC"]
            .iter()
            .any(|key| dict.contains_key(key))
    {
        return None;
    }
    let transform = TRANSFORM.as_ref()?;
    let decoded = stream
        .decoded_image(&ImageDecodeParams {
            width,
            height,
            num_components: Some(4),
            bpc: Some(8),
            ..Default::default()
        })
        .ok()?;
    let metadata = decoded.image_data?;
    if !matches!(metadata.color_space, Some(ImageColorSpace::Cmyk))
        || metadata.alpha.is_some()
        || metadata.bits_per_component != 8
        || (metadata.width, metadata.height) != (width, height)
        || decoded.data.len() != count * 4
    {
        return None;
    }
    let mut data = Vec::new();
    data.try_reserve_exact(count * 3).ok()?;
    data.resize(count * 3, 0);
    const PIXELS: usize = 64 << 10;
    let chunks = decoded
        .data
        .chunks(4 * PIXELS)
        .zip(data.chunks_mut(3 * PIXELS));
    pdfview_parallel::try_for_each(chunks, |_: &mut (), (src, dst)| {
        transform.transform(src, dst)
    })
    .ok()?;
    Some(ImageData::Rgb(RgbData {
        width,
        height,
        data,
        scale_factors: (1., 1.),
        interpolate: dict
            .get::<bool>(b"I")
            .or_else(|| dict.get(b"Interpolate"))
            .unwrap_or(false),
    }))
}
