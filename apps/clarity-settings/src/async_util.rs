//! Main-thread dispatch helpers for running blocking system/helper commands on
//! worker threads while updating GTK widgets safely on the main loop.

use std::cell::RefCell;
use std::collections::HashMap;
use std::rc::Rc;
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::{Arc, Mutex};

use clarity_common::glib;

thread_local! {
    static ONCE_TASKS: RefCell<HashMap<u64, Box<dyn FnOnce()>>> = RefCell::new(HashMap::new());
    static PERSISTENT_TASKS: RefCell<HashMap<u64, Rc<dyn Fn()>>> = RefCell::new(HashMap::new());
}

static NEXT_ID: AtomicU64 = AtomicU64::new(1);

fn next_id() -> u64 {
    NEXT_ID.fetch_add(1, Ordering::Relaxed)
}

/// Run `work` on a background thread and deliver its result to `done` on the
/// GTK main thread.
pub fn spawn_async<T, F, C>(work: F, done: C)
where
    T: Send + 'static,
    F: FnOnce() -> T + Send + 'static,
    C: FnOnce(T) + 'static,
{
    let slot: Arc<Mutex<Option<T>>> = Arc::new(Mutex::new(None));
    let slot_main = Arc::clone(&slot);
    let mut done_opt = Some(done);
    let id = next_id();

    let callback: Box<dyn FnOnce()> = Box::new(move || {
        let value = slot_main
            .lock()
            .unwrap_or_else(|e| e.into_inner())
            .take();
        if let (Some(value), Some(done)) = (value, done_opt.take()) {
            done(value);
        }
    });
    ONCE_TASKS.with(|tasks| {
        tasks.borrow_mut().insert(id, callback);
    });

    std::thread::spawn(move || {
        let value = work();
        *slot.lock().unwrap_or_else(|e| e.into_inner()) = Some(value);
        let ctx = glib::MainContext::default();
        ctx.invoke(move || {
            let callback = ONCE_TASKS.with(|tasks| tasks.borrow_mut().remove(&id));
            if let Some(callback) = callback {
                callback();
            }
        });
    });
}

/// Fire-and-forget background thread for commands whose results are ignored.
pub fn spawn_bg<F>(work: F)
where
    F: FnOnce() + Send + 'static,
{
    std::thread::spawn(work);
}

/// A sendable handle that invokes a registered main-thread callback from any
/// background thread (used by long-lived watchers such as `pactl subscribe`).
#[derive(Clone)]
pub struct MainDispatcher {
    id: u64,
}

impl MainDispatcher {
    pub fn new<F>(callback: F) -> Self
    where
        F: Fn() + 'static,
    {
        let id = next_id();
        PERSISTENT_TASKS.with(|tasks| {
            tasks.borrow_mut().insert(id, Rc::new(callback));
        });
        Self { id }
    }

    pub fn post(&self) {
        let id = self.id;
        glib::MainContext::default().invoke(move || {
            let callback = PERSISTENT_TASKS.with(|tasks| tasks.borrow().get(&id).cloned());
            if let Some(callback) = callback {
                callback();
            }
        });
    }

    pub fn close(&self) {
        let id = self.id;
        glib::MainContext::default().invoke(move || {
            PERSISTENT_TASKS.with(|tasks| {
                tasks.borrow_mut().remove(&id);
            });
        });
    }
}
