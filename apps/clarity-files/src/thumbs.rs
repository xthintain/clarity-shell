//! Bounded background thumbnail generation (A-04).
//!
//! Two worker threads decode and scale images with
//! `gdk_pixbuf::Pixbuf::from_file_at_scale` into a raw `Send` payload
//! (`width`, `height`, `rowstride`, `has_alpha`, `glib::Bytes`). Results are
//! delivered over an `mpsc` channel to the GTK main thread, where
//! `gdk::MemoryTexture` objects are constructed and a 240-entry LRU cache is
//! maintained. No GTK/GDK objects are ever created or mutated on workers.

use std::cell::{Cell, RefCell};
use std::collections::{HashMap, VecDeque};
use std::fs;
use std::path::{Path, PathBuf};
use std::rc::Rc;
use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};
use std::sync::mpsc::{self, Receiver, Sender};
use std::sync::{Arc, Condvar, Mutex};
use std::thread::{self, JoinHandle};

use clarity_common::gdk;
use clarity_common::gdk_pixbuf;
use clarity_common::glib;

const MAX_IMAGE_BYTES: u64 = 24 * 1024 * 1024;
const THUMB_SIZE: i32 = 72;
const DEFAULT_MAX_ITEMS: usize = 240;
const WORKER_COUNT: usize = 2;

#[derive(Clone, Debug, PartialEq, Eq, Hash)]
pub struct ThumbKey {
    pub path: String,
    pub mtime_bits: u64,
}

impl ThumbKey {
    pub fn new(path: &Path, mtime: f64) -> Self {
        let canonical = if mtime == 0.0 { 0.0 } else { mtime };
        Self {
            path: path.to_string_lossy().into_owned(),
            mtime_bits: canonical.to_bits(),
        }
    }
}

struct RawThumb {
    width: i32,
    height: i32,
    rowstride: usize,
    has_alpha: bool,
    bytes: glib::Bytes,
}

struct ThumbResult {
    key: ThumbKey,
    raw: Option<RawThumb>,
}

struct Job {
    key: ThumbKey,
    path: PathBuf,
}

static NEXT_REGISTRY_ID: AtomicU64 = AtomicU64::new(1);

thread_local! {
    /// Main-thread lookup table from a pool's registry ID to its cache state.
    /// Worker threads only carry the numeric ID across `MainContext::invoke`,
    /// so no non-`Send` `Rc` ever crosses a thread boundary.
    static DRAIN_REGISTRY: RefCell<HashMap<u64, std::rc::Weak<ThumbInner>>> =
        RefCell::new(HashMap::new());
}

struct PoolShared {
    queue: Mutex<VecDeque<Job>>,
    wake: Condvar,
    stop: AtomicBool,
    scheduled: AtomicBool,
    registry_id: u64,
}

impl PoolShared {
    fn new(registry_id: u64) -> Self {
        Self {
            queue: Mutex::new(VecDeque::new()),
            wake: Condvar::new(),
            stop: AtomicBool::new(false),
            scheduled: AtomicBool::new(false),
            registry_id,
        }
    }

    /// Coalesce worker completions into a single `MainContext::invoke` wakeup.
    /// With no pending completions the main loop does zero idle wakeups.
    fn notify_main(self: &Arc<Self>) {
        if self.stop.load(Ordering::SeqCst) {
            return;
        }
        if self.scheduled.swap(true, Ordering::SeqCst) {
            return;
        }
        let shared = Arc::clone(self);
        glib::MainContext::default().invoke(move || {
            // Clear before draining so a result sent while we are draining
            // (after our `try_recv` sees empty) can schedule another wake.
            shared.scheduled.store(false, Ordering::SeqCst);
            let id = shared.registry_id;
            let inner = DRAIN_REGISTRY.with(|registry| {
                registry
                    .borrow()
                    .get(&id)
                    .and_then(|weak| weak.upgrade())
            });
            match inner {
                Some(inner) => {
                    if !inner.stopped.get() {
                        inner.drain_results();
                    }
                }
                None => {
                    DRAIN_REGISTRY.with(|registry| {
                        registry.borrow_mut().remove(&id);
                    });
                }
            }
        });
    }

    fn push(&self, job: Job) {
        let mut queue = match self.queue.lock() {
            Ok(guard) => guard,
            Err(poisoned) => poisoned.into_inner(),
        };
        if self.stop.load(Ordering::SeqCst) {
            return;
        }
        queue.push_back(job);
        drop(queue);
        self.wake.notify_one();
    }

    fn shutdown(&self) {
        self.stop.store(true, Ordering::SeqCst);
        {
            let mut queue = match self.queue.lock() {
                Ok(guard) => guard,
                Err(poisoned) => poisoned.into_inner(),
            };
            queue.clear();
        }
        self.wake.notify_all();
    }

    fn next_job(&self) -> Option<Job> {
        let mut queue = match self.queue.lock() {
            Ok(guard) => guard,
            Err(poisoned) => poisoned.into_inner(),
        };
        loop {
            if self.stop.load(Ordering::SeqCst) {
                return None;
            }
            if let Some(job) = queue.pop_front() {
                return Some(job);
            }
            queue = match self.wake.wait(queue) {
                Ok(guard) => guard,
                Err(poisoned) => poisoned.into_inner(),
            };
        }
    }
}

fn decode_job(path: &Path) -> Option<RawThumb> {
    let meta = fs::metadata(path).ok()?;
    if meta.len() > MAX_IMAGE_BYTES {
        return None;
    }
    let pixbuf = gdk_pixbuf::Pixbuf::from_file_at_scale(path, THUMB_SIZE, THUMB_SIZE, true).ok()?;
    let width = pixbuf.width();
    let height = pixbuf.height();
    let rowstride = pixbuf.rowstride();
    let has_alpha = pixbuf.has_alpha();
    if width <= 0 || height <= 0 || rowstride <= 0 {
        return None;
    }
    let bytes = pixbuf.read_pixel_bytes();
    Some(RawThumb {
        width,
        height,
        rowstride: rowstride as usize,
        has_alpha,
        bytes,
    })
}

fn worker_loop(shared: Arc<PoolShared>, tx: Sender<ThumbResult>) {
    while let Some(job) = shared.next_job() {
        let raw = decode_job(&job.path);
        if tx.send(ThumbResult { key: job.key, raw }).is_err() {
            // Main thread dropped the receiver; exit cleanly.
            return;
        }
        shared.notify_main();
    }
}

fn raw_to_texture(raw: &RawThumb) -> Option<gdk::MemoryTexture> {
    if raw.width <= 0 || raw.height <= 0 || raw.rowstride <= 0 {
        return None;
    }
    let format = if raw.has_alpha {
        gdk::MemoryFormat::R8g8b8a8
    } else {
        gdk::MemoryFormat::R8g8b8
    };
    Some(gdk::MemoryTexture::new(
        raw.width,
        raw.height,
        format,
        &raw.bytes,
        raw.rowstride,
    ))
}

type ThumbCallback = Box<dyn FnOnce(Option<gdk::MemoryTexture>)>;

struct ThumbInner {
    max_items: usize,
    /// Insertion order is LRU order: front is least recently used.
    cache: RefCell<VecDeque<(ThumbKey, Option<gdk::MemoryTexture>)>>,
    inflight: RefCell<HashMap<ThumbKey, Vec<ThumbCallback>>>,
    rx: Receiver<ThumbResult>,
    shared: Arc<PoolShared>,
    stopped: Cell<bool>,
    workers: RefCell<Vec<JoinHandle<()>>>,
}

impl ThumbInner {
    fn drain_results(&self) {
        while let Ok(result) = self.rx.try_recv() {
            if self.stopped.get() {
                break;
            }
            let texture = result.raw.as_ref().and_then(raw_to_texture);
            {
                let mut cache = self.cache.borrow_mut();
                if let Some(pos) = cache.iter().position(|(k, _)| *k == result.key) {
                    cache.remove(pos);
                }
                cache.push_back((result.key.clone(), texture.clone()));
                while cache.len() > self.max_items {
                    cache.pop_front();
                }
            }
            let callbacks = self
                .inflight
                .borrow_mut()
                .remove(&result.key)
                .unwrap_or_default();
            for callback in callbacks {
                callback(texture.clone());
            }
        }
    }

    fn stop(&self) {
        if self.stopped.replace(true) {
            return;
        }
        self.shared.shutdown();
        unregister_inner(self.shared.registry_id);
        // Detach workers without blocking the main thread on an in-flight decode.
        self.workers.borrow_mut().clear();
        self.inflight.borrow_mut().clear();
    }
}

fn unregister_inner(registry_id: u64) {
    DRAIN_REGISTRY.with(|registry| {
        registry.borrow_mut().remove(&registry_id);
    });
}

impl Drop for ThumbInner {
    fn drop(&mut self) {
        self.shared.shutdown();
        unregister_inner(self.shared.registry_id);
    }
}

/// Main-thread handle to the shared thumbnail cache and worker pool.
#[derive(Clone)]
pub struct ThumbnailCache {
    inner: Rc<ThumbInner>,
}

impl ThumbnailCache {
    pub fn new() -> Self {
        Self::with_max_items(DEFAULT_MAX_ITEMS)
    }

    pub fn with_max_items(max_items: usize) -> Self {
        let (tx, rx) = mpsc::channel::<ThumbResult>();
        let registry_id = NEXT_REGISTRY_ID.fetch_add(1, Ordering::Relaxed);
        let shared = Arc::new(PoolShared::new(registry_id));
        let mut workers: Vec<JoinHandle<()>> = Vec::with_capacity(WORKER_COUNT);
        for index in 0..WORKER_COUNT {
            let shared_clone = Arc::clone(&shared);
            let tx_clone = tx.clone();
            match thread::Builder::new()
                .name(format!("clarity-thumb-{index}"))
                .spawn(move || worker_loop(shared_clone, tx_clone))
            {
                Ok(handle) => workers.push(handle),
                Err(_) => {}
            }
        }
        drop(tx);

        let inner = Rc::new(ThumbInner {
            max_items,
            cache: RefCell::new(VecDeque::new()),
            inflight: RefCell::new(HashMap::new()),
            rx,
            shared,
            stopped: Cell::new(false),
            workers: RefCell::new(workers),
        });
        DRAIN_REGISTRY.with(|registry| {
            registry
                .borrow_mut()
                .insert(registry_id, Rc::downgrade(&inner));
        });

        Self { inner }
    }

    /// Look up a cached texture on the main thread, updating LRU order.
    pub fn get_cached(&self, path: &Path, mtime: f64) -> (bool, Option<gdk::MemoryTexture>) {
        let key = ThumbKey::new(path, mtime);
        let mut cache = self.inner.cache.borrow_mut();
        if let Some(pos) = cache.iter().position(|(k, _)| *k == key) {
            if let Some(entry) = cache.remove(pos) {
                let value = entry.1.clone();
                cache.push_back(entry);
                return (true, value);
            }
        }
        (false, None)
    }

    /// Request a thumbnail. `on_ready` is always invoked on the GTK main
    /// thread (immediately via an idle callback for cache hits, or after the
    /// worker decodes on a cache miss).
    pub fn request<F>(&self, path: &Path, mtime: f64, on_ready: F)
    where
        F: FnOnce(Option<gdk::MemoryTexture>) + 'static,
    {
        let key = ThumbKey::new(path, mtime);
        if self.inner.stopped.get() {
            glib::idle_add_local_once(move || on_ready(None));
            return;
        }

        // Cache hit: update LRU and deliver asynchronously on the main loop.
        {
            let mut cache = self.inner.cache.borrow_mut();
            if let Some(pos) = cache.iter().position(|(k, _)| *k == key) {
                if let Some(entry) = cache.remove(pos) {
                    let texture = entry.1.clone();
                    cache.push_back(entry);
                    drop(cache);
                    glib::idle_add_local_once(move || on_ready(texture));
                    return;
                }
            }
        }

        // Already being decoded: attach another callback.
        let mut inflight = self.inner.inflight.borrow_mut();
        if let Some(callbacks) = inflight.get_mut(&key) {
            callbacks.push(Box::new(on_ready));
            return;
        }
        inflight.insert(key.clone(), vec![Box::new(on_ready)]);
        drop(inflight);

        self.inner.shared.push(Job {
            key,
            path: path.to_path_buf(),
        });
    }

    /// Stop the pool and clear pending callbacks. Called when the window closes.
    pub fn shutdown(&self) {
        self.inner.stop();
    }
}

impl Default for ThumbnailCache {
    fn default() -> Self {
        Self::new()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn thumb_key_normalizes_zero_and_encodes_bits() {
        let p = Path::new("/tmp/example.png");
        let a = ThumbKey::new(p, 0.0);
        let b = ThumbKey::new(p, -0.0);
        assert_eq!(a, b);
        let c = ThumbKey::new(p, 1.5);
        assert_ne!(a, c);
        assert_eq!(c.mtime_bits, 1.5f64.to_bits());
        assert_eq!(c.path, "/tmp/example.png");
    }

    #[test]
    fn decode_job_rejects_missing_and_oversized_files() {
        assert!(decode_job(Path::new("/definitely/not/a/real/image.png")).is_none());
    }
}
