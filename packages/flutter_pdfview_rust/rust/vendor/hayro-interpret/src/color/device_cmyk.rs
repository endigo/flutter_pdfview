use super::ToRgb;
use super::icc::ICCProfile;
use std::cell::Cell;
use std::sync::LazyLock;

static CMYK_TRANSFORM: LazyLock<ICCProfile> = LazyLock::new(|| {
    ICCProfile::new(
        include_bytes!("../../assets/CGATS001Compat-v2-micro.icc"),
        4,
    )
    .unwrap()
});

#[derive(Debug, Clone)]
pub(crate) struct DeviceCmyk;

impl ToRgb for DeviceCmyk {
    fn convert(&self, input: &[u8], output: &mut [u8]) -> Option<()> {
        // Adjacent mesh vertices often quantize to the same four bytes.
        // The profile is constant, so an exact match is valid across pages.
        if let (Ok(pixel), Ok(rgb)) = (
            <[u8; 4]>::try_from(input),
            <&mut [u8; 3]>::try_from(&mut *output),
        ) {
            type Entry = Cell<Option<(u32, [u8; 3])>>;
            thread_local! {
                static COLORS: [Entry; 1024] =
                    const { [const { Cell::new(None) }; 1024] };
            }
            let key = u32::from_ne_bytes(pixel);
            let index = (key.wrapping_mul(0x9e37_79b9) >> 22) as usize;
            return COLORS.with(|colors| {
                let entry = &colors[index];
                if let Some((previous, value)) = entry.get()
                    && previous == key
                {
                    *rgb = value;
                } else {
                    CMYK_TRANSFORM.convert(input, rgb)?;
                    entry.set(Some((key, *rgb)));
                }
                Some(())
            });
        }

        CMYK_TRANSFORM.convert(input, output)
    }
}
