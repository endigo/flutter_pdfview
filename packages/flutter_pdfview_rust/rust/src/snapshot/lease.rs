//! Maps the original file, under a read lease where possible. The kernel makes
//! anyone who opens a leased file for writing, or truncates it, wait until the
//! lease is released. The watcher thread copies the file first and maps the copy
//! at the same addresses before releasing the writer.
//!
//! Without a lease, or after a forced expiry, a change makes the document fail.
//! `fault` keeps a reader that is already inside the mapping from crashing.

use std::{
    fs::File,
    io::{self, Read, Seek, SeekFrom},
    mem::MaybeUninit,
    os::{
        fd::{AsRawFd, FromRawFd, RawFd},
        unix::fs::FileExt,
    },
    path::{Path, PathBuf},
    ptr::NonNull,
    sync::{Arc, Mutex, MutexGuard, OnceLock, PoisonError, Weak, mpsc},
    time::SystemTime,
};

use hayro::hayro_syntax::PdfData;

use super::fault;
use crate::{
    ERR_INTERNAL,
    input::{Backing, Input},
};

const F_SETSIG: libc::c_int = 10;
const F_SETOWN_EX: libc::c_int = 15;
const F_OWNER_TID: libc::c_int = 0;
// Ignored by default, so a break reported before the watcher owns the lease is harmless.
const BREAK_SIGNAL: libc::c_int = libc::SIGURG;

#[repr(C)]
struct OwnerEx {
    kind: libc::c_int,
    pid: libc::pid_t,
}

pub(crate) struct Original {
    leased: Arc<Leased>,
    index_view: Weak<View>,
}

pub(super) fn map(file: &File, len: u64, cache: &Path) -> io::Result<Input> {
    if can_lease(file)? {
        match map_leased(file, len, cache) {
            // Someone is writing to the file, so only a copy can stay intact.
            Err(error) if error.kind() == io::ErrorKind::WouldBlock => return Err(error),
            Err(_) => {}
            mapped => return mapped,
        }
    }
    map_shared(file, len, cache)
}

fn can_lease(file: &File) -> io::Result<bool> {
    #[cfg(target_os = "android")]
    {
        use std::os::unix::fs::MetadataExt;
        // A frozen app cannot answer an external writer. Limit exposure to
        // files owned by this app and writable only by its UID.
        let metadata = file.metadata()?;
        if metadata.uid() != unsafe { libc::geteuid() } || metadata.mode() & 0o022 != 0 {
            return Ok(false);
        }
    }
    Ok(on_local_disk(file))
}

pub(super) fn map_leased(file: &File, len: u64, cache: &Path) -> io::Result<Input> {
    let watcher = watcher().ok_or(io::ErrorKind::Unsupported)?;
    let source = Source::lease(file.try_clone()?, watcher.thread)?;
    let (input, leased) = map_source(source, len, cache)?;
    watcher.watch(&leased);
    Ok(input)
}

pub(super) fn map_shared(file: &File, len: u64, cache: &Path) -> io::Result<Input> {
    let source = Source {
        file: file.try_clone()?,
        leased: false,
    };
    Ok(map_source(source, len, cache)?.0)
}

fn map_source(source: Source, len: u64, cache: &Path) -> io::Result<(Input, Arc<Leased>)> {
    if !cfg!(panic = "unwind") || !fault::is_handled() {
        return Err(io::ErrorKind::Unsupported.into());
    }
    let metadata = source.file.metadata()?;
    if !metadata.is_file() || metadata.len() != len {
        return Err(io::ErrorKind::InvalidData.into());
    }
    let leased = Arc::new(Leased {
        cache: cache.to_owned(),
        state: Mutex::new(State {
            source: Some(source),
            private: None,
            len: len as usize,
            modified: metadata.modified()?,
            failed: false,
            regions: Vec::new(),
        }),
    });
    let view = Arc::new(leased.lock().map_original(&leased)?);
    // Page dictionaries can be separated by megabytes of image data.
    // Reading ahead for each fault during indexing pulls in those images.
    view.mapping.advise(libc::MADV_RANDOM);
    let input = Input {
        backing: Backing::Original(Original {
            leased: leased.clone(),
            index_view: Arc::downgrade(&view),
        }),
        data: view.into(),
    };
    Ok((input, leased))
}

impl Drop for Original {
    fn drop(&mut self) {
        // Rendering reads whole streams. Appended views already use the default.
        if let Some(view) = self.index_view.upgrade() {
            view.mapping.advise(libc::MADV_NORMAL);
        }
    }
}

impl Original {
    /// Before a break, only the last partial page and the tail go to the private
    /// file; the rest still maps the leased original.
    pub fn append(self, len: usize, tail: &[u8]) -> Result<PdfData, i32> {
        let leased = &self.leased;
        let mut state = leased.lock();
        if state.failed {
            return Err(crate::ERR_FILE);
        }
        debug_assert_eq!(len, state.len);
        let view = state
            .map_appended(leased, tail)
            .or_else(|_| state.map_original(leased))
            .map_err(|_| ERR_INTERNAL)?;
        drop(state);
        Ok(Arc::new(view).into())
    }

    /// Simulates an expiry without changing the machine's lease timeout.
    #[cfg(all(test, target_os = "linux"))]
    pub fn expire(&self) {
        let state = self.leased.lock();
        let fd = state.source.as_ref().unwrap().file.as_raw_fd();
        fcntl(fd, libc::F_SETLEASE, libc::F_UNLCK as libc::c_long).unwrap();
    }

    #[cfg(test)]
    pub fn is_leased(&self) -> bool {
        let state = self.leased.lock();
        state.source.as_ref().is_some_and(|source| source.leased)
    }
}

pub(super) fn on_local_disk(file: &File) -> bool {
    let mut stat = MaybeUninit::<libc::statfs>::uninit();
    if unsafe { libc::fstatfs(file.as_raw_fd(), stat.as_mut_ptr()) } != 0 {
        return false;
    }
    // Network, FUSE and stacked file systems either refuse leases or let writes
    // through another path reach the same data without breaking them.
    #[allow(
        clippy::unnecessary_cast,
        reason = "f_type has a different type per target"
    )]
    let kind = unsafe { stat.assume_init() }.f_type as u32;
    [
        libc::EXT4_SUPER_MAGIC as u32,
        libc::F2FS_SUPER_MAGIC as u32,
        libc::XFS_SUPER_MAGIC as u32,
        libc::BTRFS_SUPER_MAGIC as u32,
        libc::TMPFS_MAGIC as u32,
    ]
    .contains(&kind)
}

struct Source {
    file: File,
    leased: bool,
}

impl Source {
    fn lease(file: File, watcher: libc::pid_t) -> io::Result<Self> {
        let fd = file.as_raw_fd();
        fcntl(fd, F_SETSIG, BREAK_SIGNAL as libc::c_long)?;
        fcntl(fd, libc::F_SETLEASE, libc::F_RDLCK as libc::c_long)?;
        let source = Self { file, leased: true };
        let owner = OwnerEx {
            kind: F_OWNER_TID,
            pid: watcher,
        };
        fcntl(fd, F_SETOWN_EX, (&raw const owner).addr() as libc::c_long)?;
        Ok(source)
    }

    fn is_held(&self) -> bool {
        fcntl(self.file.as_raw_fd(), libc::F_GETLEASE, 0).ok() == Some(libc::F_RDLCK)
    }
}

impl Drop for Source {
    fn drop(&mut self) {
        if self.leased {
            let _ = fcntl(
                self.file.as_raw_fd(),
                libc::F_SETLEASE,
                libc::F_UNLCK as libc::c_long,
            );
        }
    }
}

fn fcntl(fd: RawFd, command: libc::c_int, argument: libc::c_long) -> io::Result<libc::c_int> {
    let result = unsafe { libc::fcntl(fd, command, argument) };
    if result < 0 {
        return Err(io::Error::last_os_error());
    }
    Ok(result)
}

struct Leased {
    cache: PathBuf,
    state: Mutex<State>,
}

impl Leased {
    fn lock(&self) -> MutexGuard<'_, State> {
        self.state.lock().unwrap_or_else(PoisonError::into_inner)
    }

    fn check(&self) -> bool {
        let mut state = self.lock();
        match &state.source {
            Some(source) if !source.leased => state.failed |= !state.is_unchanged(&source.file),
            Some(source) if !source.is_held() => state.detach(&self.cache),
            _ => {}
        }
        !state.failed
    }
}

struct State {
    /// The caller's file, until a private copy replaces it.
    source: Option<Source>,
    /// Holds bytes at their offsets in the document: the appended tail, and
    /// after a break also the copy of the original.
    private: Option<File>,
    len: usize,
    modified: SystemTime,
    failed: bool,
    regions: Vec<Region>,
}

/// A mapping whose first `original` bytes still come from the caller's file.
struct Region {
    address: usize,
    original: usize,
}

impl State {
    fn is_unchanged(&self, file: &File) -> bool {
        file.metadata()
            .is_ok_and(|m| m.len() == self.len as u64 && m.modified().ok() == Some(self.modified))
    }

    fn map_original(&mut self, leased: &Arc<Leased>) -> io::Result<View> {
        let (file, original) = match &self.source {
            Some(source) => (&source.file, self.len),
            None => (self.private.as_ref().ok_or(io::ErrorKind::NotFound)?, 0),
        };
        let mapping = Mapping::new(self.len, file)?;
        self.view(mapping, original, leased)
    }

    fn map_appended(&mut self, leased: &Arc<Leased>, tail: &[u8]) -> io::Result<View> {
        let total = self.len + tail.len();
        let Some(source) = &self.source else {
            let private = self.private.as_ref().ok_or(io::ErrorKind::NotFound)?;
            private.write_all_at(tail, self.len as u64)?;
            let mapping = Mapping::new(total, private)?;
            return self.view(mapping, 0, leased);
        };
        let split = self.len / page_size() * page_size();
        let mut last_page = vec![0; self.len - split];
        source.file.read_exact_at(&mut last_page, split as u64)?;
        if self.private.is_none() {
            self.private = Some(private_file(&leased.cache)?);
        }
        let private = self.private.as_ref().ok_or(io::ErrorKind::NotFound)?;
        private.write_all_at(&last_page, split as u64)?;
        private.write_all_at(tail, self.len as u64)?;
        let mapping = Mapping::new(total, private)?;
        if split > 0 {
            mapping.replace(split, &source.file)?;
        }
        self.view(mapping, split, leased)
    }

    fn view(
        &mut self,
        mapping: Mapping,
        original: usize,
        leased: &Arc<Leased>,
    ) -> io::Result<View> {
        let mut guard = None;
        if original > 0 {
            let address = mapping.address.as_ptr().expose_provenance();
            guard = Some(fault::Guard::new(address, original)?);
            self.regions.push(Region { address, original });
        }
        Ok(View {
            guard,
            mapping,
            leased: leased.clone(),
        })
    }

    fn detach(&mut self, cache: &Path) {
        let Some(source) = self.source.take() else {
            return;
        };
        // A suspended process can miss the entire break interval. Do not
        // accept a copy of bytes written after the kernel released the writer.
        let copy = if self.is_unchanged(&source.file) {
            self.private
                .take()
                .ok_or(io::ErrorKind::NotFound.into())
                .and_then(|existing| copy_into(&source.file, existing, self.len))
                .or_else(|_| copy_into(&source.file, private_file(cache)?, self.len))
                .or_else(|_| copy_into(&source.file, memory_file()?, self.len))
                .ok()
                .filter(|_| self.is_unchanged(&source.file))
        } else {
            None
        };
        self.failed = copy.is_none();
        for region in self.regions.drain(..) {
            let address = std::ptr::with_exposed_provenance_mut::<u8>(region.address);
            let swapped = match &copy {
                Some(private) => replace(address, region.original, Some(private)),
                None => Err(io::ErrorKind::NotFound.into()),
            };
            // Anonymous pages only protect outstanding borrows from SIGBUS.
            if swapped.is_err() {
                self.failed = true;
                let _ = replace(address, region.original, None);
            }
        }
        self.private = copy;
        drop(source);
    }
}

fn copy_into(original: &File, private: File, len: usize) -> io::Result<File> {
    let mut source = original;
    let mut target = &private;
    source.seek(SeekFrom::Start(0))?;
    target.seek(SeekFrom::Start(0))?;
    if io::copy(&mut source.take(len as u64), &mut target)? != len as u64 {
        return Err(io::ErrorKind::UnexpectedEof.into());
    }
    Ok(private)
}

fn private_file(cache: &Path) -> io::Result<File> {
    tempfile::tempfile_in(cache).or_else(|_| memory_file())
}

fn memory_file() -> io::Result<File> {
    let fd = unsafe { libc::syscall(libc::SYS_memfd_create, c"pdf".as_ptr(), libc::MFD_CLOEXEC) };
    if fd < 0 {
        return Err(io::Error::last_os_error());
    }
    Ok(unsafe { File::from_raw_fd(fd as RawFd) })
}

fn page_size() -> usize {
    static PAGE: OnceLock<usize> = OnceLock::new();
    *PAGE.get_or_init(|| unsafe { libc::sysconf(libc::_SC_PAGESIZE) } as usize)
}

/// Maps `file` read-only over the first `len` bytes at `address`, or anonymous
/// zero pages without a file. Readers of the range see either mapping.
pub(super) fn replace(address: *mut u8, len: usize, file: Option<&File>) -> io::Result<()> {
    let (flags, fd) = match file {
        Some(file) => (libc::MAP_SHARED, file.as_raw_fd()),
        None => (libc::MAP_PRIVATE | libc::MAP_ANONYMOUS, -1),
    };
    let flags = flags | libc::MAP_FIXED;
    let mapped = unsafe { libc::mmap(address.cast(), len, libc::PROT_READ, flags, fd, 0) };
    if mapped == libc::MAP_FAILED {
        return Err(io::Error::last_os_error());
    }
    Ok(())
}

struct Mapping {
    address: NonNull<u8>,
    len: usize,
}

impl Mapping {
    fn new(len: usize, file: &File) -> io::Result<Self> {
        let flags = libc::MAP_SHARED;
        let fd = file.as_raw_fd();
        let address =
            unsafe { libc::mmap(std::ptr::null_mut(), len, libc::PROT_READ, flags, fd, 0) };
        if address == libc::MAP_FAILED {
            return Err(io::Error::last_os_error());
        }
        let address = NonNull::new(address.cast()).ok_or(io::ErrorKind::InvalidData)?;
        Ok(Self { address, len })
    }

    fn advise(&self, advice: libc::c_int) {
        unsafe { libc::madvise(self.address.as_ptr().cast(), self.len, advice) };
    }

    fn replace(&self, len: usize, file: &File) -> io::Result<()> {
        replace(self.address.as_ptr(), len, Some(file))
    }
}

impl Drop for Mapping {
    fn drop(&mut self) {
        unsafe { libc::munmap(self.address.as_ptr().cast(), self.len) };
    }
}

struct View {
    // Dropped before the mapping it covers.
    guard: Option<fault::Guard>,
    mapping: Mapping,
    leased: Arc<Leased>,
}

// The mapping is read-only and stays valid until drop.
unsafe impl Send for View {}
unsafe impl Sync for View {}

impl AsRef<[u8]> for View {
    fn as_ref(&self) -> &[u8] {
        if self.guard.as_ref().is_some_and(fault::Guard::faulted) || !self.leased.check() {
            return &[];
        }
        unsafe { std::slice::from_raw_parts(self.mapping.address.as_ptr(), self.mapping.len) }
    }
}

impl Drop for View {
    fn drop(&mut self) {
        let address = self.mapping.address.as_ptr().addr();
        self.leased
            .lock()
            .regions
            .retain(|region| region.address != address);
    }
}

struct Watcher {
    thread: libc::pid_t,
    leases: Arc<Mutex<Vec<Weak<Leased>>>>,
}

impl Watcher {
    fn watch(&self, leased: &Arc<Leased>) {
        let mut leases = self.leases.lock().unwrap_or_else(PoisonError::into_inner);
        leases.retain(|lease| lease.strong_count() > 0);
        leases.push(Arc::downgrade(leased));
        drop(leases);
        // A break that started before the watcher owned the lease sent no signal to it.
        if leased
            .lock()
            .source
            .as_ref()
            .is_some_and(|source| !source.is_held())
        {
            unsafe {
                libc::syscall(libc::SYS_tgkill, libc::getpid(), self.thread, BREAK_SIGNAL);
            }
        }
    }
}

fn watcher() -> Option<&'static Watcher> {
    static WATCHER: OnceLock<Option<Watcher>> = OnceLock::new();
    WATCHER
        .get_or_init(|| {
            let leases = Arc::new(Mutex::new(Vec::new()));
            let (started, thread) = mpsc::channel();
            let watched = leases.clone();
            std::thread::Builder::new()
                .name("pdf-lease-watcher".into())
                .spawn(move || watch(&started, &watched))
                .ok()?;
            Some(Watcher {
                thread: thread.recv().ok()?,
                leases,
            })
        })
        .as_ref()
}

fn watch(started: &mpsc::Sender<libc::pid_t>, leases: &Mutex<Vec<Weak<Leased>>>) {
    let mut signals = MaybeUninit::<libc::sigset_t>::uninit();
    let blocked = unsafe {
        libc::sigemptyset(signals.as_mut_ptr());
        libc::sigaddset(signals.as_mut_ptr(), BREAK_SIGNAL);
        libc::pthread_sigmask(libc::SIG_BLOCK, signals.as_ptr(), std::ptr::null_mut())
    };
    if blocked != 0 {
        return;
    }
    let thread = unsafe { libc::syscall(libc::SYS_gettid) } as libc::pid_t;
    if started.send(thread).is_err() {
        return;
    }
    loop {
        let waited =
            unsafe { libc::sigtimedwait(signals.as_ptr(), std::ptr::null_mut(), std::ptr::null()) };
        if waited < 0 {
            continue;
        }
        let watched = leases
            .lock()
            .unwrap_or_else(PoisonError::into_inner)
            .clone();
        // Signals coalesce, so check every lease.
        for leased in watched.iter().filter_map(Weak::upgrade) {
            leased.check();
        }
    }
}

#[cfg(all(test, target_os = "linux"))]
mod tests {
    use super::*;
    use std::{process::Command, ptr, thread};

    fn source(dir: &Path) -> (PathBuf, Input) {
        let path = dir.join("source");
        let bytes = include_bytes!("../../../../flutter_pdfview/example/assets/demo-text.pdf");
        std::fs::write(&path, bytes).unwrap();
        let input = map(&File::open(&path).unwrap(), bytes.len() as u64, dir).unwrap();
        (path, input)
    }

    #[test]
    fn lost_lease_is_checked_before_accessing_a_truncated_mapping() {
        let dir = tempfile::tempdir().unwrap();
        if !on_local_disk(&File::open(dir.path()).unwrap()) {
            return;
        }
        let (path, input) = source(dir.path());
        let Backing::Original(original) = &input.backing else {
            unreachable!()
        };
        // Simulate expiry without changing the machine's lease timeout.
        let state = original.leased.lock();
        let fd = state.source.as_ref().unwrap().file.as_raw_fd();
        fcntl(fd, libc::F_SETLEASE, libc::F_UNLCK as libc::c_long).unwrap();
        std::fs::write(path, []).unwrap();
        drop(state);
        assert!(input.data.as_ref().is_empty());
    }

    #[test]
    fn failed_detach_invalidates_running_and_future_calls() {
        const CHILD: &str = "FPV_TEST_FILE_LIMIT";
        if std::env::var_os(CHILD).is_none() {
            let status = Command::new(std::env::current_exe().unwrap())
                .args([
                    "--exact",
                    "snapshot::lease::tests::failed_detach_invalidates_running_and_future_calls",
                    "--nocapture",
                ])
                .env(CHILD, "1")
                .status()
                .unwrap();
            assert!(status.success());
            return;
        }
        let dir = tempfile::tempdir().unwrap();
        if !on_local_disk(&File::open(dir.path()).unwrap()) {
            eprintln!("skipped: no local leases");
            return;
        }
        let (path, input) = source(dir.path());
        let handle = crate::open(input, None).unwrap();
        let count = crate::fpv_page_count(handle);
        assert!(count > 0);
        let mut sizes = vec![0.; count as usize * 2];
        // An off-page render normally succeeds without reading any more bytes.
        let render = move || {
            let mut pixels = [0; 16];
            unsafe {
                crate::fpv_render(
                    handle,
                    0,
                    1.,
                    10000,
                    0,
                    2,
                    2,
                    0,
                    0,
                    pixels.as_mut_ptr(),
                    pixels.len(),
                )
            }
        };
        let limit = libc::rlimit {
            rlim_cur: 0,
            rlim_max: 0,
        };
        unsafe {
            assert_ne!(libc::signal(libc::SIGXFSZ, libc::SIG_IGN), libc::SIG_ERR);
            assert_eq!(libc::setrlimit(libc::RLIMIT_FSIZE, &limit), 0);
        }
        let doc = crate::document(handle).unwrap();
        let running = doc.during_first_page_check(
            || thread::spawn(render),
            || {
                std::fs::write(path, []).unwrap();
            },
        );
        assert_eq!(running.join().unwrap(), crate::ERR_FILE);
        assert_eq!(render(), crate::ERR_FILE);
        assert!(crate::fpv_page_count(handle) < 0);
        let mut out = ptr::null_mut();
        let mut len = 0;
        unsafe {
            assert!(crate::fpv_page_sizes(handle, sizes.as_mut_ptr(), sizes.len()) < 0);
            assert!(crate::fpv_page_text(handle, 0, &mut out, &mut len) < 0);
            assert!(crate::fpv_page_links(handle, 0, &mut out, &mut len) < 0);
            assert!(crate::fpv_outline(handle, &mut out, &mut len) < 0);
        }
        assert!(out.is_null());
        crate::fpv_close(handle);
    }
}
