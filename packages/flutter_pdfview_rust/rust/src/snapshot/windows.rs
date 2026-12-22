//! Maps the original file through a handle that denies writers. Windows refuses
//! to truncate a file while a view of it exists, and other programs cannot open
//! it for writing while this handle is open, so the bytes cannot change.
//! Deletion and renaming stay allowed: they do not change the mapped data.

use std::{
    fs::File,
    io::{self, Seek},
    os::windows::fs::OpenOptionsExt,
    path::{Path, PathBuf},
    sync::Arc,
};

use hayro::hayro_syntax::PdfData;
use memmap2::Mmap;

use crate::{
    ERR_INTERNAL,
    input::{Backing, Input},
};

const FILE_SHARE_READ: u32 = 1;
const FILE_SHARE_DELETE: u32 = 4;

pub(super) fn open_denying_writers(path: &Path) -> io::Result<File> {
    File::options()
        .read(true)
        .share_mode(FILE_SHARE_READ | FILE_SHARE_DELETE)
        .open(path)
}

pub(crate) struct Original {
    file: File,
    cache: PathBuf,
}

/// Owns the handle, so the share mode lasts as long as the view.
struct Locked {
    map: Mmap,
    _file: File,
}

impl AsRef<[u8]> for Locked {
    fn as_ref(&self) -> &[u8] {
        &self.map
    }
}

pub(super) fn map(file: &File, len: u64, cache: &Path) -> io::Result<Input> {
    let map = unsafe { Mmap::map(file) }?;
    if map.len() as u64 != len {
        return Err(io::ErrorKind::InvalidData.into());
    }
    let locked = Locked {
        map,
        _file: file.try_clone()?,
    };
    Ok(Input {
        data: Arc::new(locked).into(),
        backing: Backing::Original(Original {
            file: file.try_clone()?,
            cache: cache.to_owned(),
        }),
    })
}

impl Original {
    /// The original cannot be written, so the update needs a private copy.
    pub fn append(mut self, len: usize, tail: &[u8]) -> Result<PdfData, i32> {
        self.file.rewind().map_err(|_| ERR_INTERNAL)?;
        match super::copy(&mut self.file, len as u64, &self.cache) {
            Ok(private) => Backing::Private(private).append(len, tail),
            Err(_) => map(&self.file, len as u64, &self.cache)
                .map(|input| input.data)
                .map_err(|_| ERR_INTERNAL),
        }
    }
}
