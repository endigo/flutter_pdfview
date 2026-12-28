//! Some producers embed the same photo many times under different names.
//! Match the dictionary and the bytes, never just the name or dimensions.
use super::*;

#[derive(Default)]
pub(super) struct Photos {
    aliases: Vec<(u128, u128)>,
}

impl Photos {
    #[cfg(any(test, not(target_arch = "wasm32")))]
    pub(super) fn is_empty(&self) -> bool {
        self.aliases.is_empty()
    }

    pub(super) fn original(&self, key: u128) -> Option<u128> {
        self.aliases
            .iter()
            .find(|pair| pair.0 == key)
            .map(|pair| pair.1)
    }

    pub(super) fn record(&mut self, previous: &Stream<'_>, current: &Stream<'_>) {
        if !same_photo(previous, current) {
            return;
        }
        let first = previous.cache_key();
        let key = current.cache_key();
        let original = self.original(first).unwrap_or_else(|| {
            self.aliases.push((first, first));
            first
        });
        if first != key && self.original(key).is_none() {
            self.aliases.push((key, original));
        }
    }
}

pub(super) fn is_photo(stream: &Stream<'_>) -> bool {
    let dict = stream.dict();
    dict.obj_id().is_some()
        && !dict.contains_key(b"CS")
        && !dict.contains_key(b"IM")
        && !dict.contains_key(b"ImageMask")
        && matches!(
            dict.get::<Name<'_>>(b"ColorSpace").as_deref(),
            Some(b"DeviceRGB" | b"DeviceGray" | b"DeviceCMYK")
        )
        && stream.filters().as_slice() == [Filter::DctDecode]
}

pub(super) fn same_photo(a: &Stream<'_>, b: &Stream<'_>) -> bool {
    // An encrypted stream can have an object-specific decryption key.
    a.obj_id() == b.obj_id()
        || (a == b
            && matches!(a.raw_data(), std::borrow::Cow::Borrowed(_))
            && matches!(b.raw_data(), std::borrow::Cow::Borrowed(_)))
}
