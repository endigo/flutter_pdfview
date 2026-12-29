use std::sync::Arc;

use hayro::hayro_syntax::{Pdf, PdfData};
#[cfg(not(target_arch = "wasm32"))]
use std::{
    fs::File,
    io::{Seek, SeekFrom, Write},
};

use crate::{ERR_INTERNAL, appearance, fonts::supplied, limits};

pub(crate) struct Input {
    pub data: PdfData,
    pub backing: Backing,
}

pub(crate) enum Backing {
    Memory(Arc<Vec<u8>>),
    #[cfg(any(target_vendor = "apple", target_os = "android"))]
    Staged(PdfData, std::path::PathBuf),
    #[cfg(not(target_arch = "wasm32"))]
    Private(File),
    /// The caller's file, mapped while nothing can change it.
    #[cfg(any(target_os = "linux", target_os = "android"))]
    Original(crate::snapshot::Original),
    /// A document in use, to copy.
    Shared(PdfData),
}

/// A document with the appearances that it lacked.
pub(crate) struct Prepared {
    pub pdf: Pdf,
    /// The size of the document without them.
    pub original: usize,
    /// The scripts that no font was found for.
    pub missing: u32,
}

impl From<Arc<Vec<u8>>> for Input {
    fn from(bytes: Arc<Vec<u8>>) -> Self {
        Self {
            data: bytes.clone().into(),
            backing: Backing::Memory(bytes),
        }
    }
}

impl From<Vec<u8>> for Input {
    fn from(bytes: Vec<u8>) -> Self {
        Arc::new(bytes).into()
    }
}

impl Backing {
    pub fn prepare(self, pdf: Pdf, password: &str) -> Result<Prepared, i32> {
        let (tail, missing) = supplied::collect_missing(|| appearance::prepare(&pdf));
        let tail = tail?;
        let original = pdf.data().as_ref().len();
        if original == 0 {
            return Err(crate::ERR_FILE);
        }
        let prepared = |pdf| Prepared {
            pdf,
            original,
            missing,
        };
        let Some(tail) = tail else {
            return Ok(prepared(pdf));
        };
        let pages = pdf.pages().len();
        // Release the read-only mapping or the last parser reference to the Vec.
        drop(pdf);
        let data = self.append(original, &tail)?;
        drop(tail);
        if let Ok(updated) = Pdf::new_with_password(data.clone(), password)
            && updated.pages().len() == pages
            && limits::document(&updated).is_ok()
        {
            return Ok(prepared(updated));
        }
        Pdf::new_with_password(prefix(data, original), password)
            .map(prepared)
            .map_err(|_| ERR_INTERNAL)
    }

    pub(crate) fn append(self, len: usize, tail: &[u8]) -> Result<PdfData, i32> {
        match self {
            #[cfg(any(target_vendor = "apple", target_os = "android"))]
            Self::Staged(bytes, _) => Self::Shared(bytes).append(len, tail),
            Self::Memory(bytes) => {
                let mut owned = match Arc::try_unwrap(bytes) {
                    Ok(bytes) => bytes,
                    // fpv_open_buffer must preserve the caller's allocation.
                    Err(shared) => {
                        let mut copy = Vec::new();
                        if copy.try_reserve_exact(len + tail.len()).is_err() {
                            return Ok(shared.into());
                        }
                        copy.extend_from_slice(&shared);
                        copy
                    }
                };
                if owned.try_reserve_exact(tail.len()).is_ok() {
                    owned.extend_from_slice(tail);
                }
                Ok(owned.into())
            }
            #[cfg(not(target_arch = "wasm32"))]
            Self::Private(mut file) => {
                let updated = file
                    .seek(SeekFrom::Start(len as u64))
                    .and_then(|_| file.write_all(tail));
                // A partial append or failed remap must still leave the original readable.
                let map = |size| unsafe { memmap2::MmapOptions::new().len(size).map(&file) };
                let data = updated
                    .and_then(|_| map(len + tail.len()))
                    .or_else(|_| map(len))
                    .map_err(|_| ERR_INTERNAL)?;
                Ok(Arc::new(data).into())
            }
            #[cfg(any(target_os = "linux", target_os = "android"))]
            Self::Original(original) => original.append(len, tail),
            Self::Shared(data) => {
                let mut copy = Vec::new();
                copy.try_reserve_exact(len + tail.len())
                    .map_err(|_| ERR_INTERNAL)?;
                copy.extend_from_slice(&data.as_ref()[..len]);
                copy.extend_from_slice(tail);
                Ok(copy.into())
            }
        }
    }
}

/// The first `len` bytes of a document.
pub(crate) fn prefix(data: PdfData, len: usize) -> PdfData {
    Arc::new(Prefix(data, len)).into()
}

struct Prefix(PdfData, usize);

impl AsRef<[u8]> for Prefix {
    fn as_ref(&self) -> &[u8] {
        &self.0.as_ref()[..self.1]
    }
}

#[cfg(all(test, not(target_arch = "wasm32")))]
mod tests {
    use super::*;

    #[test]
    fn append_reuses_owned_storage_and_preserves_shared_buffers() {
        let mut data = Vec::with_capacity(16);
        data.extend_from_slice(b"base");
        let address = data.as_ptr();
        let input = Input::from(data);
        drop(input.data);
        let updated = input.backing.append(4, b"tail").unwrap();
        assert_eq!(updated.as_ref().as_ptr(), address);
        let shared = Arc::new(b"base".to_vec());
        let copy = Backing::Memory(shared.clone()).append(4, b"tail").unwrap();
        assert_eq!(shared.as_slice(), b"base");
        assert_eq!(copy.as_ref(), b"basetail");
    }

    #[test]
    fn writes_only_the_update_to_the_private_file() {
        let mut file = tempfile::tempfile().unwrap();
        file.write_all(b"base").unwrap();
        let reader = file.try_clone().unwrap();
        let updated = Backing::Private(file).append(4, b"tail").unwrap();
        assert_eq!(reader.metadata().unwrap().len(), 8);
        assert_eq!(updated.as_ref(), b"basetail");
    }
}
