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

#[cfg(target_os = "macos")]
#[test]
#[ignore = "requires scripts/bench/make_large.py and APFS"]
fn compare_snapshots() {
    use std::time::Instant;
    let cache = tempfile::tempdir().unwrap();
    for size in [50, 250, 800] {
        let path = format!("../../../build/large/scan{size}.pdf");
        for mode in ["read", "clone", "copy"] {
            let mut times = Vec::new();
            let mut disk = 0;
            for _ in 0..3 {
                let mut file = File::open(&path).unwrap();
                let len = file.metadata().unwrap().len();
                let start = Instant::now();
                let data = if mode == "read" {
                    read(file, len).unwrap()
                } else {
                    let create = if mode == "clone" { duplicate } else { copy };
                    let tmp = create(&mut file, len, cache.path()).unwrap();
                    disk = private_bytes(&tmp);
                    map_private(&tmp, len).unwrap()
                };
                assert!(data.data.as_ref().starts_with(b"%PDF"));
                times.push(start.elapsed().as_micros());
            }
            times.sort();
            println!("{size} MB {mode} {} us {disk} private bytes", times[1]);
        }
    }
}

#[test]
fn missing_cache_falls_back_to_the_original_bytes() {
    let dir = tempfile::tempdir().unwrap();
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
