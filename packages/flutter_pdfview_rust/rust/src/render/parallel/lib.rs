//! Scoped helpers shared by rendering, image decoding and color conversion.
use std::sync::{
    Mutex,
    atomic::{AtomicUsize, Ordering},
};

// In addition to the two document workers. Never wait for a slot: another
// page or even the enclosing draw may already have both.
const HELPERS: usize = 2;
static AVAILABLE: AtomicUsize = AtomicUsize::new(HELPERS);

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

fn run(task: &(dyn Fn() + Sync)) {
    std::thread::scope(|scope| {
        for _ in 0..HELPERS {
            let Some(permit) = try_acquire() else { break };
            let helper = std::thread::Builder::new().spawn_scoped(scope, move || {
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
            let job = queue.lock().unwrap().as_mut().ok().and_then(Iterator::next);
            let Some(job) = job else { break };
            if let Err(err) = process(&mut scratch, job) {
                *queue.lock().unwrap() = Err(err);
                break;
            }
        }
    });
    queue.into_inner().unwrap().map(drop)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn helpers_are_bounded_and_return_permits_even_on_failure() {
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
    }
}
