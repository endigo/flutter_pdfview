//! Reading a mapped file raises SIGBUS once another program has shortened it, or
//! when its disk fails. The handler puts empty pages in place of the file and
//! marks the mapping, so only that document fails. Other signals go to the
//! handler that was there before.

use std::{
    ffi::{c_int, c_void},
    io,
    mem::MaybeUninit,
    ptr,
    sync::{
        OnceLock,
        atomic::{AtomicBool, AtomicUsize, Ordering::SeqCst},
    },
};

#[cfg(target_os = "android")]
use libc::__errno as errno;
#[cfg(target_os = "linux")]
use libc::__errno_location as errno;

// The handler cannot take a lock or allocate, so the slots are fixed.
static SLOTS: [Slot; 64] = [const { Slot::new() }; 64];
static PREVIOUS: OnceLock<libc::sigaction> = OnceLock::new();

struct Slot {
    taken: AtomicBool,
    uses: AtomicUsize,
    start: AtomicUsize,
    len: AtomicUsize,
    faulted: AtomicBool,
}

impl Slot {
    const fn new() -> Self {
        Self {
            taken: AtomicBool::new(false),
            uses: AtomicUsize::new(0),
            start: AtomicUsize::new(0),
            len: AtomicUsize::new(0),
            faulted: AtomicBool::new(false),
        }
    }

    fn recover(&self, address: usize) -> bool {
        let uses = self.uses.load(SeqCst);
        let start = self.start.load(SeqCst);
        let len = self.len.load(SeqCst);
        // Another slot can change here. The one that matches cannot: its reader
        // is stopped in this handler and keeps the mapping alive.
        if start == 0 || self.uses.load(SeqCst) != uses || !(start..start + len).contains(&address)
        {
            return false;
        }
        self.faulted.store(true, SeqCst);
        super::lease::replace(ptr::with_exposed_provenance_mut(start), len, None).is_ok()
    }
}

/// Covers a mapping until dropped. Drop it before unmapping.
pub(super) struct Guard(&'static Slot);

impl Guard {
    pub fn new(start: usize, len: usize) -> io::Result<Self> {
        let slot = SLOTS
            .iter()
            .find(|slot| !slot.taken.swap(true, SeqCst))
            .ok_or(io::ErrorKind::ResourceBusy)?;
        slot.uses.fetch_add(1, SeqCst);
        slot.faulted.store(false, SeqCst);
        slot.len.store(len, SeqCst);
        slot.start.store(start, SeqCst);
        Ok(Self(slot))
    }

    pub fn faulted(&self) -> bool {
        self.0.faulted.load(SeqCst)
    }
}

impl Drop for Guard {
    fn drop(&mut self) {
        self.0.start.store(0, SeqCst);
        self.0.taken.store(false, SeqCst);
    }
}

/// Whether faults reach this handler. A crash reporter installed later takes
/// them first and would report a crash.
pub(super) fn is_handled() -> bool {
    static INSTALLED: OnceLock<bool> = OnceLock::new();
    *INSTALLED.get_or_init(|| install().is_ok())
        && current().is_ok_and(|action| action.sa_sigaction == handler())
}

fn handler() -> usize {
    on_fault as extern "C" fn(c_int, *mut libc::siginfo_t, *mut c_void) as usize
}

fn current() -> io::Result<libc::sigaction> {
    let mut action = MaybeUninit::uninit();
    if unsafe { libc::sigaction(libc::SIGBUS, ptr::null(), action.as_mut_ptr()) } != 0 {
        return Err(io::Error::last_os_error());
    }
    Ok(unsafe { action.assume_init() })
}

fn install() -> io::Result<()> {
    PREVIOUS.get_or_init(|| current().unwrap_or_else(|_| default_action()));
    let mut action = default_action();
    action.sa_sigaction = handler();
    action.sa_flags = libc::SA_SIGINFO | libc::SA_ONSTACK;
    set(&action)
}

fn default_action() -> libc::sigaction {
    // All zeros is SIG_DFL without flags or blocked signals.
    unsafe { std::mem::zeroed() }
}

fn set(action: &libc::sigaction) -> io::Result<()> {
    if unsafe { libc::sigaction(libc::SIGBUS, action, ptr::null_mut()) } != 0 {
        return Err(io::Error::last_os_error());
    }
    Ok(())
}

fn previous_action() -> libc::sigaction {
    static USED: AtomicBool = AtomicBool::new(false);
    PREVIOUS
        .get()
        .filter(|action| {
            let one_shot =
                action.sa_flags & libc::SA_RESETHAND != 0 && action.sa_sigaction != libc::SIG_IGN;
            !one_shot || !USED.swap(true, SeqCst)
        })
        .copied()
        .unwrap_or_else(default_action)
}

// Only async-signal-safe work: atomics, mmap, sigaction and raise.
extern "C" fn on_fault(signal: c_int, info: *mut libc::siginfo_t, context: *mut c_void) {
    let sent_by_a_process = unsafe { (*info).si_code } <= 0;
    if !sent_by_a_process {
        let address = unsafe { (*info).si_addr() }.addr();
        let errno = unsafe { &mut *errno() };
        let saved = *errno;
        let recovered = SLOTS.iter().any(|slot| slot.recover(address));
        *errno = saved;
        if recovered {
            return;
        }
    }
    let previous = previous_action();
    match previous.sa_sigaction {
        libc::SIG_IGN if sent_by_a_process => {}
        libc::SIG_DFL | libc::SIG_IGN => {
            // Returning repeats the faulting access, which now ends the process.
            let _ = set(&default_action());
            if sent_by_a_process {
                unsafe { libc::raise(signal) };
            }
        }
        handler if previous.sa_flags & libc::SA_SIGINFO != 0 => {
            let handler: extern "C" fn(c_int, *mut libc::siginfo_t, *mut c_void) =
                unsafe { std::mem::transmute(handler) };
            handler(signal, info, context);
        }
        handler => {
            let handler: extern "C" fn(c_int) = unsafe { std::mem::transmute(handler) };
            handler(signal);
        }
    }
}
