use super::*;
use std::io::Write;

#[test]
fn private_copy_survives_a_rewrite() {
    let dir = tempfile::tempdir().unwrap();
    let mut source = tempfile::tempfile().unwrap();
    source.write_all(b"original").unwrap();
    source.rewind().unwrap();
    let snapshot = copy(&mut source, 8, dir.path()).unwrap();
    let data = map_private(&snapshot, 8).unwrap();
    drop(snapshot);
    source.set_len(0).unwrap();
    assert_eq!(data.data.as_ref(), b"original");
    drop(data);
    assert_eq!(dir.path().read_dir().unwrap().count(), 0);
}

#[cfg(target_os = "macos")]
fn private_bytes(file: &File) -> u64 {
    use std::os::fd::AsRawFd;
    let mut attrs = libc::attrlist {
        bitmapcount: 5,
        reserved: 0,
        commonattr: 0,
        volattr: 0,
        dirattr: 0,
        fileattr: 0,
        forkattr: libc::ATTR_CMNEXT_PRIVATESIZE,
    };
    let mut result = [0u8; 12];
    let rc = unsafe {
        libc::fgetattrlist(
            file.as_raw_fd(),
            (&raw mut attrs).cast(),
            result.as_mut_ptr().cast(),
            result.len(),
            libc::FSOPT_ATTR_CMN_EXTENDED,
        )
    };
    assert_eq!(rc, 0, "{}", io::Error::last_os_error());
    u64::from_ne_bytes(result[4..].try_into().unwrap())
}

#[cfg(target_os = "linux")]
fn private_bytes(file: &File) -> u64 {
    std::os::unix::fs::MetadataExt::blocks(&file.metadata().unwrap()) * 512
}

#[cfg(any(target_os = "macos", target_os = "linux"))]
fn disk_bytes(input: &Input) -> u64 {
    match &input.backing {
        crate::input::Backing::Private(private) => private_bytes(private),
        _ => 0,
    }
}

#[cfg(any(target_os = "macos", target_os = "linux"))]
fn snapshot(mode: &str, file: &mut File, len: u64, cache: &Path) -> io::Result<Input> {
    match mode {
        "read" => Ok(read(file.try_clone()?, len).unwrap()),
        "copy" => map_private(&copy(file, len, cache)?, len),
        "copy+sync" => {
            let private = copy(file, len, cache)?;
            private.sync_data()?;
            map_private(&private, len)
        }
        #[cfg(target_os = "macos")]
        "clone" => map_private(&duplicate(file, len, cache)?, len),
        #[cfg(target_os = "linux")]
        "reflink" => map_private(&reflink(file, cache)?, len),
        #[cfg(target_os = "linux")]
        "lease" => lease::map(file, len, cache),
        _ => unreachable!(),
    }
}

/// LARGE_DIR overrides the folder. DROP_CACHES=1 (Linux, root) times cold reads.
#[cfg(any(target_os = "macos", target_os = "linux"))]
#[test]
#[ignore = "requires scripts/bench/make_large.py"]
fn compare_snapshots() {
    use hayro::hayro_syntax::Pdf;
    use std::time::Instant;
    let large = std::env::var("LARGE_DIR").unwrap_or_else(|_| "../../../build/large".into());
    let cold = std::env::var_os("DROP_CACHES").is_some();
    let cache = tempfile::tempdir().unwrap();
    let modes: &[&str] = if cfg!(target_os = "macos") {
        &["read", "clone", "copy", "copy+sync"]
    } else {
        &["read", "reflink", "lease", "copy", "copy+sync"]
    };
    for size in [50, 250, 800] {
        let path = format!("{large}/scan{size}.pdf");
        for mode in modes {
            let mut snapshots = Vec::new();
            let mut parses = Vec::new();
            let mut disk = 0;
            for _ in 0..3 {
                if cold {
                    std::fs::write("/proc/sys/vm/drop_caches", "3").unwrap();
                }
                let mut file = File::open(&path).unwrap();
                let len = file.metadata().unwrap().len();
                let start = Instant::now();
                let Ok(data) = snapshot(mode, &mut file, len, cache.path()) else {
                    break;
                };
                let mapped = start.elapsed();
                disk = disk_bytes(&data);
                let pdf = Pdf::new(data.data).unwrap();
                assert!(!pdf.pages().is_empty());
                snapshots.push(mapped.as_micros());
                parses.push((start.elapsed() - mapped).as_micros());
            }
            if snapshots.is_empty() {
                println!("{size} MB {mode} unavailable");
                continue;
            }
            snapshots.sort();
            parses.sort();
            let middle = snapshots.len() / 2;
            println!(
                "{size} MB {mode} snapshot {} us, parse {} us, {disk} private bytes",
                snapshots[middle], parses[middle]
            );
        }
    }
}

/// Only a leased file can be copied when another program starts to change it.
fn keeps_changed_files(dir: &Path) -> bool {
    #[cfg(any(target_os = "linux", target_os = "android"))]
    return lease::on_local_disk(&File::open(dir).unwrap());
    #[cfg(not(any(target_os = "linux", target_os = "android")))]
    return dir.is_dir();
}

#[test]
fn missing_cache_falls_back_to_the_original_bytes() {
    let dir = tempfile::tempdir().unwrap();
    if !keeps_changed_files(dir.path()) {
        return;
    }
    let path = dir.path().join("original");
    let mut source = File::create(&path).unwrap();
    source.write_all(b"hello").unwrap();
    source.set_len(COPY_THRESHOLD).unwrap();
    drop(source);
    let bytes = load(&path, Some(&dir.path().join("missing")), false).unwrap();
    std::fs::write(path, b"changed").unwrap();
    assert_eq!(&bytes.data.as_ref()[..5], b"hello");
    assert_eq!(bytes.data.as_ref().len(), COPY_THRESHOLD as usize);
}

#[cfg(unix)]
#[test]
fn only_an_owned_temporary_file_is_unlinked() {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("copy");
    let mut source = File::create(&path).unwrap();
    source.write_all(b"copy").unwrap();
    source.set_len(MAP_THRESHOLD).unwrap();
    drop(source);
    let data = load(&path, Some(dir.path()), true).unwrap();
    assert!(!path.exists());
    std::fs::write(&path, b"new file").unwrap();
    assert_eq!(&data.data.as_ref()[..4], b"copy");
    drop(data);
    assert_eq!(std::fs::read(&path).unwrap(), b"new file");
}

#[test]
fn original_can_change_while_snapshot_is_open() {
    let dir = tempfile::tempdir().unwrap();
    if !keeps_changed_files(dir.path()) {
        return;
    }
    let path = dir.path().join("source");
    let mut file = File::create(&path).unwrap();
    file.write_all(b"head").unwrap();
    file.seek(io::SeekFrom::Start(COPY_THRESHOLD)).unwrap();
    file.write_all(b"tail").unwrap();
    drop(file);
    let data = load(&path, Some(dir.path()), false).unwrap();
    assert!(path.exists());
    std::fs::write(&path, b"changed").unwrap();
    assert!(data.data.as_ref().starts_with(b"head"));
    assert!(data.data.as_ref().ends_with(b"tail"));
    drop(data);
    assert_eq!(dir.path().read_dir().unwrap().count(), 1);
}

#[cfg(any(target_os = "linux", target_os = "android"))]
mod leased {
    use super::*;
    use crate::input::Backing;
    use std::{os::unix::fs::FileExt, path::PathBuf, thread};

    const LEN: usize = COPY_THRESHOLD as usize + 4;

    /// The kernel only tracks writers on local file systems.
    fn leasable_dir() -> Option<tempfile::TempDir> {
        let dir = tempfile::tempdir().unwrap();
        if lease::on_local_disk(&File::open(dir.path()).unwrap()) {
            return Some(dir);
        }
        eprintln!("skipped: {} cannot be leased", dir.path().display());
        None
    }

    fn large_file(dir: &Path) -> PathBuf {
        let path = dir.join("source");
        let file = File::create(&path).unwrap();
        file.write_all_at(b"head", 0).unwrap();
        file.write_all_at(b"tail", COPY_THRESHOLD).unwrap();
        path
    }

    fn leased(path: &Path, cache: &Path) -> Input {
        lease::map(&File::open(path).unwrap(), LEN as u64, cache).unwrap()
    }

    fn assert_original(data: &[u8]) {
        assert_eq!(data.len(), LEN);
        assert!(data.starts_with(b"head"));
        assert!(data.ends_with(b"tail"));
        // A page that still mapped a truncated original would fault here.
        let first_bytes: usize = data.iter().step_by(4096).map(|&b| b as usize).sum();
        assert_eq!(first_bytes, b'h' as usize + b't' as usize);
    }

    fn is_leased(input: &Input) -> bool {
        matches!(&input.backing, Backing::Original(original) if original.is_leased())
    }

    fn in_another_thread(change: impl FnOnce() + Send + 'static) {
        thread::spawn(change).join().unwrap();
    }

    #[test]
    fn rewriting_waits_until_the_copy_replaces_the_original() {
        let Some(dir) = leasable_dir() else { return };
        let path = large_file(dir.path());
        let input = leased(&path, dir.path());
        assert!(is_leased(&input));
        let target = path.clone();
        in_another_thread(move || std::fs::write(target, b"changed").unwrap());
        assert!(!is_leased(&input));
        assert_original(input.data.as_ref());
        assert_eq!(std::fs::read(&path).unwrap(), b"changed");
        assert_eq!(dir.path().read_dir().unwrap().count(), 1);
    }

    #[test]
    fn truncating_by_path_and_writing_in_place_wait_for_the_copy() {
        let Some(dir) = leasable_dir() else { return };
        let path = large_file(dir.path());
        let truncated = leased(&path, dir.path());
        let name = std::ffi::CString::new(path.as_os_str().as_encoded_bytes()).unwrap();
        in_another_thread(move || assert_eq!(unsafe { libc::truncate(name.as_ptr(), 0) }, 0));
        assert_original(truncated.data.as_ref());

        let path = large_file(dir.path());
        let overwritten = leased(&path, dir.path());
        let target = path.clone();
        in_another_thread(move || {
            let file = File::options().write(true).open(target).unwrap();
            file.write_all_at(b"HEAD", 0).unwrap();
        });
        assert_original(overwritten.data.as_ref());
    }

    #[test]
    fn replacing_or_deleting_keeps_the_lease() {
        let Some(dir) = leasable_dir() else { return };
        let path = large_file(dir.path());
        let input = leased(&path, dir.path());
        let replacement = dir.path().join("replacement");
        std::fs::write(&replacement, b"new").unwrap();
        std::fs::rename(&replacement, &path).unwrap();
        std::fs::remove_file(&path).unwrap();
        assert!(is_leased(&input));
        assert_original(input.data.as_ref());
    }

    #[test]
    fn closing_releases_the_lease() {
        let Some(dir) = leasable_dir() else { return };
        let path = large_file(dir.path());
        let inode = std::os::unix::fs::MetadataExt::ino(&path.metadata().unwrap());
        let held = || {
            std::fs::read_to_string("/proc/locks")
                .unwrap()
                .lines()
                .any(|line| line.contains("LEASE") && line.contains(&format!(":{inode} ")))
        };
        let input = leased(&path, dir.path());
        assert!(held());
        drop(input);
        // The watcher may be checking this lease for another test's break.
        let deadline = std::time::Instant::now() + std::time::Duration::from_secs(1);
        while held() && std::time::Instant::now() < deadline {
            thread::yield_now();
        }
        assert!(!held());
    }

    #[test]
    fn an_open_writer_leads_to_a_copy() {
        let Some(dir) = leasable_dir() else { return };
        let path = large_file(dir.path());
        let writer = File::options().write(true).open(&path).unwrap();
        let refused = lease::map(&File::open(&path).unwrap(), LEN as u64, dir.path());
        assert_eq!(refused.err().unwrap().kind(), io::ErrorKind::WouldBlock);
        let input = load(&path, Some(dir.path()), false).unwrap();
        assert!(!matches!(input.backing, Backing::Original(_)));
        writer.set_len(0).unwrap();
        assert_original(input.data.as_ref());
    }

    fn append(input: Input, tail: &[u8]) -> hayro::hayro_syntax::PdfData {
        drop(input.data);
        let Backing::Original(original) = input.backing else {
            panic!("not leased");
        };
        original.append(LEN, tail).unwrap()
    }

    fn assert_appended(data: &[u8]) {
        assert_eq!(&data[LEN..], b"update");
        assert_original(&data[..LEN]);
    }

    #[test]
    fn update_appended_before_a_rewrite_survives_it() {
        let Some(dir) = leasable_dir() else { return };
        let path = large_file(dir.path());
        let first = leased(&path, dir.path());
        let earlier = first.data.clone();
        let updated = append(first, b"update");
        assert_appended(updated.as_ref());
        let target = path.clone();
        in_another_thread(move || std::fs::write(target, b"changed").unwrap());
        assert_appended(updated.as_ref());
        assert_original(earlier.as_ref());
    }

    #[test]
    fn update_appended_after_a_rewrite_uses_the_copy() {
        let Some(dir) = leasable_dir() else { return };
        let path = large_file(dir.path());
        let input = leased(&path, dir.path());
        let target = path.clone();
        in_another_thread(move || std::fs::write(target, b"changed").unwrap());
        assert_appended(append(input, b"update").as_ref());
    }

    #[test]
    fn private_bytes_go_to_memory_without_a_cache_folder() {
        let Some(dir) = leasable_dir() else { return };
        let path = large_file(dir.path());
        let input = leased(&path, &dir.path().join("missing"));
        let earlier = input.data.clone();
        let updated = append(input, b"update");
        let target = path.clone();
        in_another_thread(move || std::fs::write(target, b"changed").unwrap());
        assert_appended(updated.as_ref());
        assert_original(earlier.as_ref());
    }
}

#[cfg(target_os = "linux")]
mod shared {
    use super::*;
    use crate::input::Backing;
    use std::{
        os::unix::{fs::FileExt, process::ExitStatusExt},
        path::PathBuf,
        process::{Command, ExitStatus},
        sync::atomic::{AtomicUsize, Ordering::Relaxed},
    };

    const PDF: &[u8] = include_bytes!("../../../../flutter_pdfview/example/assets/demo-text.pdf");

    fn shared(dir: &Path) -> (PathBuf, Input) {
        let path = dir.join("source");
        std::fs::write(&path, PDF).unwrap();
        let file = File::open(&path).unwrap();
        let input = lease::map_shared(&file, PDF.len() as u64, dir).unwrap();
        (path, input)
    }

    fn truncate(path: &Path) {
        let file = File::options().write(true).open(path).unwrap();
        file.set_len(0).unwrap();
    }

    fn render(doc: i32) -> i32 {
        let mut pixels = vec![0; 200 * 200 * 4];
        unsafe {
            crate::fpv_render(
                doc,
                0,
                1.,
                0,
                0,
                200,
                200,
                0,
                0,
                pixels.as_mut_ptr(),
                pixels.len(),
            )
        }
    }

    /// Signal handlers belong to the process, so run such a test in its own.
    fn in_child(test: &str, body: impl FnOnce()) -> Option<ExitStatus> {
        const CHILD: &str = "FPV_TEST_CHILD";
        if std::env::var_os(CHILD).is_some() {
            body();
            return None;
        }
        let test = format!("snapshot::tests::shared::{test}");
        let status = Command::new(std::env::current_exe().unwrap())
            .args(["--exact", &test, "--nocapture"])
            .env(CHILD, "1")
            .status();
        Some(status.unwrap())
    }

    /// Reads past the end of a mapping that does not belong to a document.
    fn fault_elsewhere() {
        let file = tempfile::tempfile().unwrap();
        file.set_len(1).unwrap();
        let map = unsafe { Mmap::map(&file) }.unwrap();
        file.set_len(0).unwrap();
        std::hint::black_box(map[0]);
    }

    #[test]
    fn preparing_a_parsed_document_rejects_a_revoked_mapping() {
        let dir = tempfile::tempdir().unwrap();
        let (path, input) = shared(dir.path());
        let pdf = hayro::hayro_syntax::Pdf::new(input.data).unwrap();
        truncate(&path);
        assert_eq!(
            input.backing.prepare(pdf, "").map(|_| ()).err(),
            Some(ERR_FILE)
        );
    }

    #[test]
    fn shortening_the_file_during_a_read_does_not_crash() {
        let dir = tempfile::tempdir().unwrap();
        let (path, input) = shared(dir.path());
        let reading = input.data.as_ref();
        truncate(&path);
        assert!(reading.iter().all(|&byte| byte == 0));
        assert!(input.data.as_ref().is_empty());
        // Restoring the file does not bring back the replaced pages.
        std::fs::write(&path, PDF).unwrap();
        assert!(input.data.as_ref().is_empty());
    }

    #[test]
    fn shortening_the_file_fails_only_its_document() {
        let dir = tempfile::tempdir().unwrap();
        let (path, input) = shared(dir.path());
        let other = crate::open(PDF.to_vec().into(), None).unwrap();
        let doc = crate::open(input, None).unwrap();
        assert_eq!(render(doc), 0);
        truncate(&path);
        assert_eq!(render(doc), ERR_FILE);
        assert_eq!(render(other), 0);
        crate::fpv_close(doc);
        crate::fpv_close(other);
    }

    #[test]
    fn a_lost_lease_during_a_read_does_not_crash() {
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join("source");
        std::fs::write(&path, PDF).unwrap();
        let file = File::open(&path).unwrap();
        let Ok(input) = lease::map_leased(&file, PDF.len() as u64, dir.path()) else {
            eprintln!("skipped: {} cannot be leased", dir.path().display());
            return;
        };
        let reading = input.data.as_ref();
        let Backing::Original(original) = &input.backing else {
            unreachable!()
        };
        original.expire();
        truncate(&path);
        assert!(reading.iter().all(|&byte| byte == 0));
        assert!(input.data.as_ref().is_empty());
    }

    #[test]
    fn writing_in_place_invalidates_the_document() {
        let dir = tempfile::tempdir().unwrap();
        let (path, input) = shared(dir.path());
        assert_eq!(input.data.as_ref(), PDF);
        // File times can be as coarse as one kernel tick.
        std::thread::sleep(std::time::Duration::from_millis(20));
        let file = File::options().write(true).open(path).unwrap();
        file.write_all_at(b"%PDF", 0).unwrap();
        assert!(input.data.as_ref().is_empty());
    }

    #[test]
    fn replacing_or_deleting_the_file_keeps_the_document() {
        let dir = tempfile::tempdir().unwrap();
        let (path, input) = shared(dir.path());
        let replacement = dir.path().join("replacement");
        std::fs::write(&replacement, b"new").unwrap();
        std::fs::rename(&replacement, &path).unwrap();
        std::fs::remove_file(&path).unwrap();
        assert_eq!(input.data.as_ref(), PDF);
    }

    #[test]
    fn an_appended_update_reads_the_file_in_place() {
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join("source");
        let original = vec![b'a'; 200_000];
        std::fs::write(&path, &original).unwrap();
        let file = File::open(&path).unwrap();
        let input = lease::map_shared(&file, original.len() as u64, dir.path()).unwrap();
        drop(input.data);
        let updated = input.backing.append(original.len(), b"update").unwrap();
        let reading = updated.as_ref();
        assert_eq!(reading, [&original[..], b"update"].concat());
        assert_eq!(std::fs::read(&path).unwrap(), original);
        truncate(&path);
        assert_eq!(reading[0], 0);
        assert!(reading.ends_with(b"aupdate"));
        assert!(updated.as_ref().is_empty());
    }

    #[test]
    fn too_many_mappings_are_refused_until_one_closes() {
        let status = in_child("too_many_mappings_are_refused_until_one_closes", || {
            let dir = tempfile::tempdir().unwrap();
            let (path, first) = shared(dir.path());
            let file = File::open(path).unwrap();
            let map = || lease::map_shared(&file, PDF.len() as u64, dir.path());
            let others: Vec<_> = std::iter::from_fn(|| map().ok()).take(100).collect();
            assert_eq!(others.len(), 63);
            drop(first);
            assert!(map().is_ok());
        });
        assert!(status.is_none_or(|status| status.success()));
    }

    #[test]
    fn other_faults_reach_the_earlier_handler() {
        extern "C" fn earlier(_: libc::c_int) {
            unsafe { libc::_exit(42) };
        }
        let status = in_child("other_faults_reach_the_earlier_handler", || {
            let handler = earlier as extern "C" fn(libc::c_int) as usize;
            unsafe { libc::signal(libc::SIGBUS, handler) };
            let dir = tempfile::tempdir().unwrap();
            let _input = shared(dir.path());
            fault_elsewhere();
        });
        assert!(status.is_none_or(|status| status.code() == Some(42)));
    }

    #[test]
    fn a_handler_for_one_signal_is_called_once() {
        static CALLS: AtomicUsize = AtomicUsize::new(0);
        extern "C" fn once(_: libc::c_int) {
            CALLS.fetch_add(1, Relaxed);
        }
        let status = in_child("a_handler_for_one_signal_is_called_once", || {
            let mut action: libc::sigaction = unsafe { std::mem::zeroed() };
            action.sa_sigaction = once as extern "C" fn(libc::c_int) as usize;
            action.sa_flags = libc::SA_RESETHAND;
            unsafe { libc::sigaction(libc::SIGBUS, &action, std::ptr::null_mut()) };
            let dir = tempfile::tempdir().unwrap();
            let _input = shared(dir.path());
            unsafe { libc::raise(libc::SIGBUS) };
            assert_eq!(CALLS.load(Relaxed), 1);
            let mut second = 0;
            unsafe {
                let fork = libc::fork();
                if fork == 0 {
                    libc::raise(libc::SIGBUS);
                    libc::_exit(0);
                }
                assert_eq!(libc::waitpid(fork, &mut second, 0), fork);
            }
            assert!(libc::WIFSIGNALED(second) && libc::WTERMSIG(second) == libc::SIGBUS);
        });
        assert!(status.is_none_or(|status| status.success()));
    }

    #[test]
    fn an_ignored_signal_stays_ignored() {
        let status = in_child("an_ignored_signal_stays_ignored", || {
            let mut action: libc::sigaction = unsafe { std::mem::zeroed() };
            action.sa_sigaction = libc::SIG_IGN;
            action.sa_flags = libc::SA_RESETHAND;
            unsafe { libc::sigaction(libc::SIGBUS, &action, std::ptr::null_mut()) };
            let dir = tempfile::tempdir().unwrap();
            let _input = shared(dir.path());
            unsafe { libc::raise(libc::SIGBUS) };
            unsafe { libc::raise(libc::SIGBUS) };
        });
        assert!(status.is_none_or(|status| status.success()));
    }

    #[test]
    fn other_faults_still_end_the_process() {
        let status = in_child("other_faults_still_end_the_process", || {
            unsafe { libc::signal(libc::SIGBUS, libc::SIG_DFL) };
            let dir = tempfile::tempdir().unwrap();
            let _input = shared(dir.path());
            fault_elsewhere();
        });
        assert!(status.is_none_or(|status| status.signal() == Some(libc::SIGBUS)));
    }

    #[test]
    fn a_later_crash_reporter_leads_to_a_copy() {
        let status = in_child("a_later_crash_reporter_leads_to_a_copy", || {
            let dir = tempfile::tempdir().unwrap();
            let (path, _input) = shared(dir.path());
            unsafe { libc::signal(libc::SIGBUS, libc::SIG_DFL) };
            let refused = lease::map(&File::open(&path).unwrap(), PDF.len() as u64, dir.path());
            assert_eq!(refused.err().unwrap().kind(), io::ErrorKind::Unsupported);
            let file = File::options().write(true).open(&path).unwrap();
            file.set_len(COPY_THRESHOLD).unwrap();
            drop(file);
            let copied = load(&path, Some(dir.path()), false).unwrap();
            assert!(matches!(copied.backing, Backing::Private(_)));
        });
        assert!(status.is_none_or(|status| status.success()));
    }
}
