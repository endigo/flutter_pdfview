//! Scoped helpers shared by rendering, image decoding and color conversion.
use std::cell::OnceCell;
use std::sync::{
    Arc, Mutex, PoisonError, TryLockError,
    atomic::{AtomicUsize, Ordering},
};

// In addition to the two document workers. Never wait for a slot: another
// page or even the enclosing draw may already have both.
const HELPERS: usize = 2;
static AVAILABLE: AtomicUsize = AtomicUsize::new(HELPERS);

/// Until the second page worker starts, the first can lend its thread slot to
/// a tiled decoder. Each document has its own pair of persistent workers.
#[derive(Clone, Default)]
pub struct SecondWorker(Arc<Mutex<bool>>);

thread_local! {
    static SPARE: OnceCell<SecondWorker> = const { OnceCell::new() };
}

impl SecondWorker {
    /// Called once on the primary worker thread.
    pub fn lend(&self) {
        SPARE.with(|slot| {
            let _ = slot.set(self.clone());
        });
    }

    /// Wait for the current loan and retire the slot only after a successful spawn.
    pub fn claim<T>(&self, start: impl FnOnce() -> Option<T>) -> Option<T> {
        let mut claimed = self.0.lock().unwrap_or_else(PoisonError::into_inner);
        let worker = start()?;
        *claimed = true;
        Some(worker)
    }
}

pub struct Permit(());

pub fn try_acquire() -> Option<Permit> {
    let available = AVAILABLE.load(Ordering::Relaxed);
    AVAILABLE
        .compare_exchange(
            available,
            available.checked_sub(1)?,
            Ordering::Relaxed,
            Ordering::Relaxed,
        )
        .ok()
        .map(|_| Permit(()))
}

impl Drop for Permit {
    fn drop(&mut self) {
        AVAILABLE.fetch_add(1, Ordering::Relaxed);
    }
}

/// Page workers and helpers can both recurse through nested PDF objects.
pub fn thread() -> std::thread::Builder {
    std::thread::Builder::new().stack_size(8 << 20)
}

fn run(task: &(dyn Fn() + Sync)) {
    let spare = SPARE.with(|slot| slot.get().cloned());
    let loan = spare
        .as_ref()
        .and_then(|s| match s.0.try_lock() {
            Ok(guard) => Some(guard),
            Err(TryLockError::Poisoned(error)) => Some(error.into_inner()),
            Err(TryLockError::WouldBlock) => None,
        })
        .filter(|used| !**used);
    std::thread::scope(|scope| {
        if loan.is_some() {
            let _ = thread().spawn_scoped(scope, task);
        }
        for _ in 0..HELPERS {
            let Some(permit) = try_acquire() else { break };
            let helper = thread().spawn_scoped(scope, move || {
                let _permit = permit;
                task();
            });
            if helper.is_err() {
                break;
            }
        }
        task();
    });
}

/// Each participant keeps its own scratch space until the queue is drained.
/// A failed job closes the queue and all helpers finish before returning.
pub fn try_for_each<I: Iterator + Send, S: Default, E: Send>(
    jobs: I,
    process: impl Fn(&mut S, I::Item) -> Result<(), E> + Sync,
) -> Result<(), E> {
    let queue = Mutex::new(Ok(jobs));
    run(&|| {
        let mut scratch = S::default();
        loop {
            let job = {
                let Ok(mut jobs) = queue.lock() else { break };
                jobs.as_mut().ok().and_then(Iterator::next)
            };
            let Some(job) = job else { break };
            if let Err(err) = process(&mut scratch, job) {
                if let Ok(mut jobs) = queue.lock() {
                    *jobs = Err(err);
                }
                break;
            }
        }
    });
    queue
        .into_inner()
        .unwrap_or_else(PoisonError::into_inner)
        .map(drop)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn the_extra_decoder_finishes_before_the_second_worker_starts() {
        let second = SecondWorker::default();
        std::thread::scope(|scope| {
            let (ready, started) = std::sync::mpsc::channel();
            let lender = second.clone();
            let first = scope.spawn(move || {
                let second = lender;
                second.lend();
                run(&|| {
                    assert!(second.0.try_lock().is_err());
                    ready.send(()).unwrap();
                });
            });
            started.recv().unwrap();
            second.claim(|| Some(())).unwrap();
            first.join().unwrap();
            assert!(*second.0.lock().unwrap());
        });
    }

    #[test]
    fn helpers_are_bounded_and_return_permits_even_on_failure() {
        the_extra_decoder_finishes_before_the_second_worker_starts();
        let first = try_acquire().unwrap();
        let second = try_acquire().unwrap();
        assert!(try_acquire().is_none());
        let result = try_for_each(0..10, |count: &mut usize, index| {
            assert_eq!(index, *count);
            *count += 1;
            if index == 4 { Err(index) } else { Ok(()) }
        });
        assert_eq!(result, Err(4));
        drop((first, second));
        let mut values = [0; 1024];
        try_for_each(values.iter_mut(), |_: &mut (), value| {
            *value += 1;
            Ok::<_, ()>(())
        })
        .unwrap();
        assert_eq!(values, [1; 1024]);
        let _a = try_acquire().unwrap();
        let _b = try_acquire().unwrap();
        assert!(try_acquire().is_none());
        panic_does_not_disable_the_loan();
    }

    fn panic_does_not_disable_the_loan() {
        let second = SecondWorker::default();
        assert_eq!(second.claim(|| None::<()>), None);
        second.lend();
        let caller = std::thread::current().id();
        let failure = std::panic::catch_unwind(|| {
            run(&|| {
                if std::thread::current().id() != caller {
                    panic!("decoder failed");
                }
            });
        });
        assert!(failure.is_err());
        let participants = AtomicUsize::new(0);
        run(&|| {
            participants.fetch_add(1, Ordering::Relaxed);
        });
        assert_eq!(participants.into_inner(), 2);
    }
}
