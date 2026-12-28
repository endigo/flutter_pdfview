use std::{
    fs::File,
    io::{self, Read, Seek},
    path::{Path, PathBuf},
    sync::Arc,
};

use crate::input::{Backing, Input};
use memmap2::Mmap;

use crate::{ERR_FILE, ERR_INTERNAL, ERR_TOO_LARGE, MAX_BYTES};

#[cfg(any(target_os = "linux", target_os = "android"))]
mod fault;
#[cfg(any(target_os = "linux", target_os = "android"))]
mod lease;
#[cfg(any(target_os = "linux", target_os = "android"))]
pub(crate) use lease::Original;

const MAP_THRESHOLD: u64 = 32 << 20;
const COPY_THRESHOLD: u64 = 128 << 20;

pub(super) fn load(path: &Path, cache: Option<&Path>, temporary: bool) -> Result<Input, i32> {
    let mut file = File::options()
        .read(true)
        .write(temporary)
        .open(path)
        .or_else(|_| File::open(path))
        .map_err(|_| ERR_FILE)?;
    let metadata = file.metadata().map_err(|_| ERR_FILE)?;
    if !metadata.is_file() {
        return Err(ERR_FILE);
    }
    let len = metadata.len();
    if len > MAX_BYTES as u64 {
        return Err(ERR_TOO_LARGE);
    }

    if len >= MAP_THRESHOLD {
        #[cfg(unix)]
        if temporary
            && std::fs::remove_file(path).is_ok()
            && let Ok(data) = map_private(&file, len)
        {
            return Ok(data);
        }
        if !temporary && (cfg!(target_vendor = "apple") || len >= COPY_THRESHOLD) {
            let directory = cache.map(Path::to_owned).unwrap_or_else(cache_dir);
            #[cfg(any(target_os = "linux", target_os = "android"))]
            if let Ok(clone) = reflink(&file, &directory)
                && let Ok(data) = map_private(&clone, len)
            {
                return Ok(data);
            }
            #[cfg(any(target_os = "linux", target_os = "android"))]
            if let Ok(data) = lease::map(&file, len, &directory) {
                return Ok(data);
            }
            if let Ok(private) = duplicate(&mut file, len, &directory)
                && let Ok(data) = map_private(&private, len)
            {
                return Ok(data);
            }
            // A failed copy may have advanced the original's file position.
            file.rewind().map_err(|_| ERR_FILE)?;
        }
    }
    #[cfg(any(target_vendor = "apple", target_os = "android"))]
    // Reading into anonymous pages keeps the first draw off the disk
    // write path. Dropping them later returns the full range to the OS.
    if (16 << 20..COPY_THRESHOLD).contains(&len)
        && let Ok(mut bytes) = memmap2::MmapMut::map_anon(len as usize)
    {
        use std::os::unix::fs::FileExt;
        let mid = bytes.len() / 2;
        let (start, end) = bytes.split_at_mut(mid);
        let result = std::thread::scope(|scope| {
            let first =
                std::thread::Builder::new().spawn_scoped(scope, || file.read_exact_at(start, 0));
            file.read_exact_at(end, mid as u64)?;
            first?.join().unwrap()
        });
        if result.is_err() {
            file.read_exact(&mut bytes).map_err(|_| ERR_FILE)?;
        }
        let data = hayro::hayro_syntax::PdfData::from(Arc::new(bytes));
        let dir = cache.map(Path::to_owned).unwrap_or_else(cache_dir);
        return Ok(Input {
            backing: Backing::Staged(data.clone(), dir),
            data,
        });
    }
    read(file, len)
}

#[cfg(any(target_vendor = "apple", target_os = "android"))]
pub(crate) fn store(bytes: &[u8], directory: &Path) -> io::Result<Input> {
    use std::io::Write;
    let mut file = tempfile::tempfile_in(directory)?;
    file.write_all(bytes)?;
    map_private(&file, bytes.len() as u64)
}

fn cache_dir() -> PathBuf {
    #[cfg(target_os = "linux")]
    if let Some(dir) = std::env::var_os("XDG_CACHE_HOME")
        .map(PathBuf::from)
        .or_else(|| std::env::var_os("HOME").map(|home| PathBuf::from(home).join(".cache")))
        && dir.is_absolute()
        && dir.is_dir()
    {
        return dir;
    }
    std::env::temp_dir()
}

fn read(file: File, len: u64) -> Result<Input, i32> {
    let mut bytes = Vec::new();
    bytes
        .try_reserve_exact(len as usize)
        .map_err(|_| ERR_INTERNAL)?;
    let read = file
        .take(len)
        .read_to_end(&mut bytes)
        .map_err(|_| ERR_FILE)?;
    if read as u64 != len {
        return Err(ERR_FILE);
    }
    Ok(bytes.into())
}

fn map_private(file: &File, len: u64) -> io::Result<Input> {
    let meta = file.metadata()?;
    #[cfg(unix)]
    if std::os::unix::fs::MetadataExt::nlink(&meta) != 0 {
        return Err(io::ErrorKind::PermissionDenied.into());
    }
    if !meta.is_file() || meta.len() != len {
        return Err(io::ErrorKind::InvalidData.into());
    }
    // Only private unlinked files (Windows: exclusive delete-on-close).
    // No writer survives. An external file could fault even with MAP_PRIVATE.
    let map = unsafe { Mmap::map(file) }?;
    Ok(Input {
        data: Arc::new(map).into(),
        backing: Backing::Private(file.try_clone()?),
    })
}

#[cfg(target_vendor = "apple")]
fn duplicate(file: &mut File, _: u64, cache: &Path) -> io::Result<File> {
    use std::os::{
        fd::{AsRawFd, FromRawFd},
        unix::fs::PermissionsExt,
    };

    let dir = tempfile::Builder::new()
        .permissions(std::fs::Permissions::from_mode(0o700))
        .tempdir_in(cache)?;
    let parent = File::open(dir.path())?;
    let fd = parent.as_raw_fd();
    let name = c"pdf".as_ptr();
    // Clone the checked descriptor even if the original path was replaced.
    const CLONE_NOOWNERCOPY: u32 = 2;
    if unsafe { libc::fclonefileat(file.as_raw_fd(), fd, name, CLONE_NOOWNERCOPY) } != 0 {
        return Err(io::Error::last_os_error());
    }
    let flags = libc::O_RDWR | libc::O_NOFOLLOW | libc::O_CLOEXEC;
    let raw = unsafe { libc::openat(fd, name, flags) };
    if raw < 0 {
        return Err(io::Error::last_os_error());
    }
    let copy = unsafe { File::from_raw_fd(raw) };
    if unsafe { libc::unlinkat(fd, name, 0) } != 0 {
        return Err(io::Error::last_os_error());
    }
    Ok(copy)
}

#[cfg(not(target_vendor = "apple"))]
fn duplicate(file: &mut File, len: u64, cache: &Path) -> io::Result<File> {
    copy(file, len, cache)
}

#[cfg(any(target_os = "linux", target_os = "android"))]
fn reflink(file: &File, cache: &Path) -> io::Result<File> {
    use std::os::fd::AsRawFd;
    let clone = tempfile::tempfile_in(cache)?;
    if unsafe { libc::ioctl(clone.as_raw_fd(), libc::FICLONE as _, file.as_raw_fd()) } != 0 {
        return Err(io::Error::last_os_error());
    }
    Ok(clone)
}

/// Linux copies inside the kernel. The copy is unlinked, so it needs no sync.
#[cfg(any(not(target_vendor = "apple"), test))]
fn copy(file: &mut File, len: u64, cache: &Path) -> io::Result<File> {
    let mut snapshot = tempfile::tempfile_in(cache)?;
    let mut source = io::BufReader::with_capacity(4 << 20, file.take(len));
    if io::copy(&mut source, &mut snapshot)? != len {
        return Err(io::ErrorKind::UnexpectedEof.into());
    }
    Ok(snapshot)
}

#[cfg(test)]
mod tests;
