//! Main window controller, background gatherer thread and snapshot delivery.

use std::cell::{Cell, RefCell};
use std::collections::{HashMap, HashSet};
use std::rc::Rc;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Condvar, Mutex};
use std::thread::JoinHandle;
use std::time::{Duration, Instant};

use clarity_common::adw;
use clarity_common::adw::prelude::*;
use clarity_common::env::settings_file;
use clarity_common::fmt::{fmt_bytes_iec, fmt_rate, fmt_uptime};
use clarity_common::gdk;
use clarity_common::glib;
use clarity_common::gtk4;
use clarity_common::pango;
use clarity_common::theme::{
    apply_adw_color_scheme, apply_app_css, read_clarity_theme, DirWatch, ThemeVariant,
};
use glib::subclass::prelude::*;

use crate::collector::{cpu_count, monotonic_now, MonitorTab, ProcInfo, Snapshot, SystemCollector};
use crate::perf::PerfWidgets;
use crate::proc_row::ProcRow;
use crate::procs::{build_procs_page, ProcsWidgets};
use crate::services::ServicesWidgets;
use crate::spark::HISTORY_LEN;
use crate::theme::{build_css, palette_for};
use crate::tree::ProcRowData;

#[derive(Debug, Clone, Copy)]
pub(crate) struct GathererControl {
    pub visible: bool,
    pub minimized_or_suspended: bool,
    pub paused: bool,
    pub active_tab: MonitorTab,
    pub tree_mode: bool,
    pub interval_ms: u64,
    pub force_procs: bool,
    pub fast_followup: bool,
    pub stop: bool,
    pub wake_pending: bool,
}

#[derive(Clone)]
pub(crate) struct Shared {
    pub control: Arc<(Mutex<GathererControl>, Condvar)>,
    pub last_procs_sample_at: Arc<Mutex<f64>>,
    pub closed: Arc<AtomicBool>,
}

impl Shared {
    pub(crate) fn new() -> Self {
        Self {
            control: Arc::new((
                Mutex::new(GathererControl {
                    visible: false,
                    minimized_or_suspended: false,
                    paused: false,
                    active_tab: MonitorTab::Procs,
                    tree_mode: true,
                    interval_ms: 2000,
                    force_procs: false,
                    fast_followup: false,
                    stop: false,
                    wake_pending: false,
                }),
                Condvar::new(),
            )),
            last_procs_sample_at: Arc::new(Mutex::new(0.0)),
            closed: Arc::new(AtomicBool::new(false)),
        }
    }

    pub(crate) fn with_control<R>(&self, f: impl FnOnce(&mut GathererControl) -> R) -> R {
        let (lock, _) = &*self.control;
        let mut guard = lock.lock().unwrap_or_else(|e| e.into_inner());
        f(&mut guard)
    }

    pub(crate) fn wake(&self) {
        let (lock, cv) = &*self.control;
        let mut guard = lock.lock().unwrap_or_else(|e| e.into_inner());
        guard.wake_pending = true;
        cv.notify_all();
    }

    pub(crate) fn stop_and_wake(&self) {
        let (lock, cv) = &*self.control;
        let mut guard = lock.lock().unwrap_or_else(|e| e.into_inner());
        guard.stop = true;
        guard.wake_pending = true;
        cv.notify_all();
    }

    /// Clear any pending wake request before taking a sample so an in-flight
    /// wake cannot cause an immediate 0ms back-to-back sample that zeroes
    /// rate deltas.
    pub(crate) fn clear_wake_pending(&self) {
        self.with_control(|g| g.wake_pending = false);
    }

    pub(crate) fn last_procs_at(&self) -> f64 {
        *self
            .last_procs_sample_at
            .lock()
            .unwrap_or_else(|e| e.into_inner())
    }

    pub(crate) fn set_last_procs_at(&self, at: f64) {
        *self
            .last_procs_sample_at
            .lock()
            .unwrap_or_else(|e| e.into_inner()) = at;
    }

    fn step_decision(&self) -> Decision {
        let (lock, _) = &*self.control;
        let mut g = lock.lock().unwrap_or_else(|e| e.into_inner());
        if g.stop {
            return Decision::Stop;
        }
        if g.paused || g.minimized_or_suspended || !g.visible {
            return Decision::Wait;
        }
        let want_procs = g.active_tab == MonitorTab::Procs || g.force_procs;
        let want_perf = g.active_tab == MonitorTab::Perf;
        g.force_procs = false;
        let mut need_followup = false;
        if want_procs && g.fast_followup {
            g.fast_followup = false;
            need_followup = true;
        }
        Decision::Sample {
            want_procs,
            want_perf,
            need_followup,
            tree_mode: g.tree_mode,
            interval_ms: g.interval_ms,
        }
    }

    /// Mirrors Python `stop_ev.wait(0.22)`: waits for stop, ignoring wake.
    fn wait_stop_timeout(&self, duration: Duration) -> bool {
        let (lock, cv) = &*self.control;
        let deadline = Instant::now() + duration;
        let mut g = lock.lock().unwrap_or_else(|e| e.into_inner());
        loop {
            if g.stop {
                return true;
            }
            let now = Instant::now();
            if now >= deadline {
                return false;
            }
            let (next, _) = cv
                .wait_timeout(g, deadline - now)
                .unwrap_or_else(|e| e.into_inner());
            g = next;
        }
    }

    /// Mirrors Python `wake_ev.wait()` followed by `wake_ev.clear()`.
    fn wait_wake_blocking(&self) -> bool {
        let (lock, cv) = &*self.control;
        let mut g = lock.lock().unwrap_or_else(|e| e.into_inner());
        loop {
            if g.stop {
                return true;
            }
            if g.wake_pending {
                g.wake_pending = false;
                return false;
            }
            g = cv.wait(g).unwrap_or_else(|e| e.into_inner());
        }
    }

    /// Mirrors Python `wake_ev.wait(timeout=...)` then `wake_ev.clear()`.
    fn wait_wake_timeout(&self, duration: Duration) -> bool {
        let (lock, cv) = &*self.control;
        let deadline = Instant::now() + duration;
        let mut g = lock.lock().unwrap_or_else(|e| e.into_inner());
        loop {
            if g.stop {
                g.wake_pending = false;
                return true;
            }
            if g.wake_pending {
                g.wake_pending = false;
                return false;
            }
            let now = Instant::now();
            if now >= deadline {
                return false;
            }
            let (next, _) = cv
                .wait_timeout(g, deadline - now)
                .unwrap_or_else(|e| e.into_inner());
            g = next;
        }
    }
}

enum Decision {
    Stop,
    Wait,
    Sample {
        want_procs: bool,
        want_perf: bool,
        need_followup: bool,
        tree_mode: bool,
        interval_ms: u64,
    },
}

struct SlotInner {
    pending: Option<Snapshot>,
    ui_scheduled: bool,
}

struct SnapshotSlot {
    inner: Mutex<SlotInner>,
}

impl SnapshotSlot {
    fn new() -> Self {
        Self {
            inner: Mutex::new(SlotInner {
                pending: None,
                ui_scheduled: false,
            }),
        }
    }
}

fn post_snapshot(
    slot: &Arc<SnapshotSlot>,
    shared: &Shared,
    snap: Snapshot,
    send_weak: &glib::SendWeakRef<MonitorWindow>,
) {
    let should_schedule = {
        let mut inner = slot.inner.lock().unwrap_or_else(|e| e.into_inner());
        inner.pending = Some(snap);
        if !inner.ui_scheduled && !shared.closed.load(Ordering::SeqCst) {
            inner.ui_scheduled = true;
            true
        } else {
            false
        }
    };
    if should_schedule {
        let slot_cb = slot.clone();
        let shared_cb = shared.clone();
        let send_weak_cb = send_weak.clone();
        glib::MainContext::default().invoke(move || {
            let snap_opt = {
                let mut inner = slot_cb.inner.lock().unwrap_or_else(|e| e.into_inner());
                let snap = inner.pending.take();
                inner.ui_scheduled = false;
                snap
            };
            if let Some(snap) = snap_opt {
                if !shared_cb.closed.load(Ordering::SeqCst) {
                    let weak_ref = send_weak_cb.into_weak_ref();
                    if let Some(mon) = weak_ref.upgrade() {
                        let st = mon.state();
                        if !st.shared.closed.load(Ordering::SeqCst) {
                            st.apply_snapshot(&snap);
                        }
                    }
                }
            }
        });
    }
}

fn gatherer_loop(
    shared: Shared,
    slot: Arc<SnapshotSlot>,
    send_weak: glib::SendWeakRef<MonitorWindow>,
) {
    let mut collector = SystemCollector::new();
    let initial_tree = shared.with_control(|g| g.tree_mode);
    // Sample #1 must also consume any wake queued during startup so it does
    // not trigger an immediate back-to-back sample with ~0ms dt.
    shared.clear_wake_pending();
    let _ = collector.sample(true, false, initial_tree);
    shared.set_last_procs_at(monotonic_now());
    if shared.wait_stop_timeout(Duration::from_millis(220)) {
        collector.close();
        return;
    }

    loop {
        match shared.step_decision() {
            Decision::Stop => break,
            Decision::Wait => {
                if shared.wait_wake_blocking() {
                    break;
                }
                continue;
            }
            Decision::Sample {
                want_procs,
                want_perf,
                need_followup,
                tree_mode,
                interval_ms,
            } => {
                if want_procs {
                    shared.set_last_procs_at(monotonic_now());
                }
                // Clear any wake queued while waiting/starting this sample;
                // otherwise wait_wake_timeout below returns immediately and
                // the next sample has ~0ms dt, zeroing CPU/IO/net deltas.
                shared.clear_wake_pending();
                let sample_result = std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| {
                    collector.sample(want_procs, want_perf, tree_mode)
                }));
                if let Ok(snap) = sample_result {
                    if !shared.closed.load(Ordering::SeqCst) {
                        post_snapshot(&slot, &shared, snap, &send_weak);
                    }
                }
                let wait_ms = if need_followup { 250 } else { interval_ms };
                if shared.wait_wake_timeout(Duration::from_millis(wait_ms)) {
                    break;
                }
            }
        }
    }
    collector.close();
}

mod imp_win {
    use super::*;

    #[derive(Default)]
    pub struct MonitorWindow {
        pub(crate) state: RefCell<Option<Rc<WindowState>>>,
    }

    #[glib::object_subclass]
    impl ObjectSubclass for MonitorWindow {
        const NAME: &'static str = "ClarityMonitorWindowController";
        type Type = super::MonitorWindow;
        type ParentType = glib::Object;
    }

    impl ObjectImpl for MonitorWindow {}
}

glib::wrapper! {
    pub struct MonitorWindow(ObjectSubclass<imp_win::MonitorWindow>);
}

impl MonitorWindow {
    pub fn new(app: &adw::Application) -> Self {
        let window = adw::ApplicationWindow::builder().application(app).build();
        window.set_title(Some("任务管理器"));
        window.set_icon_name(Some("io.clarity.Monitor"));
        window.set_default_size(1040, 700);
        window.set_size_request(760, 520);

        let obj: MonitorWindow = glib::Object::new();
        let weak = obj.downgrade();

        let css_provider = gtk4::CssProvider::new();
        apply_app_css(&css_provider);

        let state = Rc::new(WindowState::new(window, weak, css_provider));
        *obj.imp().state.borrow_mut() = Some(state.clone());

        state.init_runtime();
        obj
    }

    pub(crate) fn state(&self) -> Rc<WindowState> {
        self.imp()
            .state
            .borrow()
            .clone()
            .expect("window state initialized")
    }

    pub fn present(&self) {
        self.state().window.present();
    }

    pub fn window(&self) -> adw::ApplicationWindow {
        self.state().window.clone()
    }
}

pub(crate) fn set_lbl_text(label: &gtk4::Label, text: &str) {
    if label.label().as_str() != text {
        label.set_text(text);
    }
}

/// `gtk4::SearchEntry` delegates focus to its internal text child, so
/// `has_focus()` is false while the user is typing. Check the focused child
/// and the FOCUS_WITHIN state flag instead.
fn search_entry_focused(entry: &gtk4::SearchEntry) -> bool {
    entry.focus_child().is_some()
        || entry
            .state_flags()
            .contains(gtk4::StateFlags::FOCUS_WITHIN)
}

fn push_hist(hist: &RefCell<Vec<f64>>, value: f64) {
    let mut h = hist.borrow_mut();
    h.push(value);
    if h.len() > HISTORY_LEN {
        h.remove(0);
    }
}

fn make_kpi(
    parent: &gtk4::Box,
    weak: &glib::WeakRef<MonitorWindow>,
    title: &str,
    on_click_perf: bool,
) -> (gtk4::Label, gtk4::Label) {
    let kbox = gtk4::Box::new(gtk4::Orientation::Vertical, 2);
    kbox.add_css_class("cm-kpi");
    if on_click_perf {
        let click = gtk4::GestureClick::new();
        let weak_cb = weak.clone();
        click.connect_released(move |_g, _n, _x, _y| {
            if let Some(mon) = weak_cb.upgrade() {
                let st = mon.state();
                st.switch_tab("perf");
            }
        });
        kbox.add_controller(click);
        kbox.set_cursor_from_name(Some("pointer"));
    }
    let top = gtk4::Box::new(gtk4::Orientation::Horizontal, 6);
    let lbl = gtk4::Label::new(Some(title));
    lbl.set_xalign(0.0);
    lbl.add_css_class("cm-kpi-label");
    lbl.set_hexpand(true);
    let val = gtk4::Label::new(Some("--"));
    val.set_xalign(1.0);
    val.add_css_class("cm-kpi-val");
    top.append(&lbl);
    top.append(&val);
    let sub = gtk4::Label::new(Some("--"));
    sub.set_xalign(0.0);
    sub.add_css_class("cm-kpi-sub");
    sub.set_ellipsize(pango::EllipsizeMode::End);
    kbox.append(&top);
    kbox.append(&sub);
    parent.append(&kbox);
    (val, sub)
}

pub(crate) struct WindowState {
    pub(crate) weak_self: glib::WeakRef<MonitorWindow>,
    pub(crate) window: adw::ApplicationWindow,
    pub(crate) shared: Shared,
    pub(crate) worker: RefCell<Option<JoinHandle<()>>>,
    pub(crate) file_monitor: RefCell<Option<DirWatch>>,
    pub(crate) theme_name: Cell<ThemeVariant>,
    pub(crate) css_provider: gtk4::CssProvider,

    pub(crate) hist_cpu: RefCell<Vec<f64>>,
    pub(crate) hist_mem: RefCell<Vec<f64>>,
    pub(crate) hist_gpu: RefCell<Vec<f64>>,
    pub(crate) hist_rx: RefCell<Vec<f64>>,
    pub(crate) hist_tx: RefCell<Vec<f64>>,
    pub(crate) hist_rd: RefCell<Vec<f64>>,
    pub(crate) hist_wr: RefCell<Vec<f64>>,

    pub(crate) sort_key: Cell<&'static str>,
    pub(crate) sort_desc: Cell<bool>,
    pub(crate) scope: Cell<&'static str>,
    pub(crate) tree_mode: Cell<bool>,
    pub(crate) expanded_pids: RefCell<HashSet<i32>>,
    pub(crate) search_text: RefCell<String>,
    pub(crate) selected_pid: Cell<Option<i32>>,
    pub(crate) selected_starttime: RefCell<Option<Vec<u8>>>,
    pub(crate) latest_procs: RefCell<HashMap<i32, ProcInfo>>,
    pub(crate) latest_row_data: RefCell<HashMap<i32, Rc<ProcRowData>>>,
    pub(crate) latest_children: RefCell<HashMap<i32, Vec<i32>>>,
    pub(crate) latest_parent: RefCell<HashMap<i32, i32>>,
    pub(crate) row_pool: RefCell<Vec<ProcRow>>,
    pub(crate) service_scope: Cell<&'static str>,
    pub(crate) active_tab: Cell<MonitorTab>,
    pub(crate) interval_sec: Cell<f64>,
    pub(crate) paused: Cell<bool>,
    pub(crate) minimized: Cell<bool>,
    pub(crate) svc_gen: Cell<u64>,

    pub(crate) cpu_model: RefCell<String>,
    pub(crate) gpu_name: RefCell<String>,
    pub(crate) perf: RefCell<Option<PerfWidgets>>,
    pub(crate) services: RefCell<Option<ServicesWidgets>>,
    pub(crate) procs: ProcsWidgets,

    pub(crate) header_meta: gtk4::Label,
    pub(crate) rate_btn: gtk4::Button,
    pub(crate) tab_btns: HashMap<&'static str, gtk4::Button>,
    pub(crate) kpi_cpu_val: gtk4::Label,
    pub(crate) kpi_cpu_sub: gtk4::Label,
    pub(crate) kpi_mem_val: gtk4::Label,
    pub(crate) kpi_mem_sub: gtk4::Label,
    pub(crate) kpi_gpu_val: gtk4::Label,
    pub(crate) kpi_gpu_sub: gtk4::Label,
    pub(crate) kpi_io_val: gtk4::Label,
    pub(crate) kpi_io_sub: gtk4::Label,
    pub(crate) stack: gtk4::Stack,
}

impl WindowState {
    fn new(
        window: adw::ApplicationWindow,
        weak_self: glib::WeakRef<MonitorWindow>,
        css_provider: gtk4::CssProvider,
    ) -> Self {
        let root = gtk4::Box::new(gtk4::Orientation::Vertical, 0);
        window.set_content(Some(&root));

        let handle = gtk4::WindowHandle::new();
        let header = gtk4::CenterBox::new();
        header.add_css_class("cm-header");
        handle.set_child(Some(&header));
        root.append(&handle);

        let left = gtk4::Box::new(gtk4::Orientation::Horizontal, 8);
        left.set_valign(gtk4::Align::Center);
        let dots = gtk4::Box::new(gtk4::Orientation::Horizontal, 7);
        for (cls, tip) in [
            ("cm-dot-close", "关闭"),
            ("cm-dot-min", "最小化"),
            ("cm-dot-max", "最大化/还原"),
        ] {
            let b = gtk4::Button::new();
            b.add_css_class("cm-dot");
            b.add_css_class(cls);
            b.set_tooltip_text(Some(tip));
            b.set_valign(gtk4::Align::Center);
            let weak_cb = weak_self.clone();
            b.connect_clicked(move |_| {
                if let Some(mon) = weak_cb.upgrade() {
                    let st = mon.state();
                    if cls == "cm-dot-close" {
                        st.window.close();
                    } else if cls == "cm-dot-min" {
                        st.window.minimize();
                    } else {
                        st.toggle_max();
                    }
                }
            });
            dots.append(&b);
        }
        left.append(&dots);
        let title_lbl = gtk4::Label::new(Some("任务管理器"));
        title_lbl.add_css_class("cm-title");
        title_lbl.set_margin_start(6);
        left.append(&title_lbl);
        header.set_start_widget(Some(&left));

        let seg = gtk4::Box::new(gtk4::Orientation::Horizontal, 2);
        seg.add_css_class("cm-seg-box");
        let mut tab_btns = HashMap::new();
        for (key, label) in [
            ("procs", "进程"),
            ("perf", "性能监控"),
            ("services", "系统服务"),
        ] {
            let btn = gtk4::Button::new();
            btn.set_label(label);
            btn.add_css_class("cm-seg-btn");
            if key == "procs" {
                btn.add_css_class("active");
            }
            let weak_cb = weak_self.clone();
            btn.connect_clicked(move |_| {
                if let Some(mon) = weak_cb.upgrade() {
                    let st = mon.state();
                    st.switch_tab(key);
                }
            });
            tab_btns.insert(key, btn.clone());
            seg.append(&btn);
        }
        header.set_center_widget(Some(&seg));

        let right = gtk4::Box::new(gtk4::Orientation::Horizontal, 8);
        right.set_valign(gtk4::Align::Center);
        let header_meta = gtk4::Label::new(Some(""));
        header_meta.add_css_class("cm-muted");
        header_meta.add_css_class("cm-mono");
        right.append(&header_meta);
        let rate_btn = gtk4::Button::new();
        rate_btn.set_label("2s");
        rate_btn.add_css_class("cm-rate-btn");
        rate_btn.set_tooltip_text(Some("切换刷新频率 (2s → 5s → 1s → 暂停)"));
        {
            let weak_cb = weak_self.clone();
            rate_btn.connect_clicked(move |_| {
                if let Some(mon) = weak_cb.upgrade() {
                    let st = mon.state();
                    st.cycle_rate();
                }
            });
        }
        right.append(&rate_btn);
        header.set_end_widget(Some(&right));

        let kpi_bar = gtk4::Box::new(gtk4::Orientation::Horizontal, 10);
        kpi_bar.set_margin_start(14);
        kpi_bar.set_margin_end(14);
        kpi_bar.set_margin_top(10);
        kpi_bar.set_margin_bottom(8);
        kpi_bar.set_homogeneous(true);
        root.append(&kpi_bar);

        let (kpi_cpu_val, kpi_cpu_sub) = make_kpi(&kpi_bar, &weak_self, "CPU", false);
        let (kpi_mem_val, kpi_mem_sub) = make_kpi(&kpi_bar, &weak_self, "内存", false);
        let (kpi_gpu_val, kpi_gpu_sub) = make_kpi(&kpi_bar, &weak_self, "GPU", true);
        let (kpi_io_val, kpi_io_sub) =
            make_kpi(&kpi_bar, &weak_self, "网络 / 进程", false);

        let stack = gtk4::Stack::new();
        stack.set_vexpand(true);
        stack.set_hexpand(true);
        stack.set_transition_type(gtk4::StackTransitionType::Crossfade);
        stack.set_transition_duration(120);
        root.append(&stack);

        let (procs_page, procs) = build_procs_page(&weak_self);
        stack.add_named(&procs_page, Some("procs"));

        let theme_name = read_clarity_theme();
        let hist = || RefCell::new(vec![0.0; HISTORY_LEN]);
        Self {
            weak_self,
            window,
            shared: Shared::new(),
            worker: RefCell::new(None),
            file_monitor: RefCell::new(None),
            theme_name: Cell::new(theme_name),
            css_provider,
            hist_cpu: hist(),
            hist_mem: hist(),
            hist_gpu: hist(),
            hist_rx: hist(),
            hist_tx: hist(),
            hist_rd: hist(),
            hist_wr: hist(),
            sort_key: Cell::new("rss_bytes"),
            sort_desc: Cell::new(true),
            scope: Cell::new("all"),
            tree_mode: Cell::new(true),
            expanded_pids: RefCell::new(HashSet::new()),
            search_text: RefCell::new(String::new()),
            selected_pid: Cell::new(None),
            selected_starttime: RefCell::new(None),
            latest_procs: RefCell::new(HashMap::new()),
            latest_row_data: RefCell::new(HashMap::new()),
            latest_children: RefCell::new(HashMap::new()),
            latest_parent: RefCell::new(HashMap::new()),
            row_pool: RefCell::new(Vec::new()),
            service_scope: Cell::new("user"),
            active_tab: Cell::new(MonitorTab::Procs),
            interval_sec: Cell::new(2.0),
            paused: Cell::new(false),
            minimized: Cell::new(false),
            svc_gen: Cell::new(0),
            cpu_model: RefCell::new(format!("CPU ({} 线程)", cpu_count())),
            gpu_name: RefCell::new(String::new()),
            perf: RefCell::new(None),
            services: RefCell::new(None),
            procs,
            header_meta,
            rate_btn,
            tab_btns,
            kpi_cpu_val,
            kpi_cpu_sub,
            kpi_mem_val,
            kpi_mem_sub,
            kpi_gpu_val,
            kpi_gpu_sub,
            kpi_io_val,
            kpi_io_sub,
            stack,
        }
    }

    fn init_runtime(self: &Rc<Self>) {
        self.apply_theme(self.theme_name.get());
        self.watch_settings();
        self.install_shortcuts();
        self.connect_window_signals();
        self.start_gatherer();
    }

    pub(crate) fn set_force_procs(&self, value: bool) {
        self.shared.with_control(|g| g.force_procs = value);
    }

    pub(crate) fn schedule_wake_after(&self, delay_ms: u64) {
        let weak = self.weak_self.clone();
        glib::timeout_add_local_once(Duration::from_millis(delay_ms), move || {
            if let Some(mon) = weak.upgrade() {
                let st = mon.state();
                st.shared.wake();
            }
        });
    }

    pub(crate) fn toggle_max(&self) {
        if self.window.is_maximized() {
            self.window.unmaximize();
        } else {
            self.window.maximize();
        }
    }

    pub(crate) fn cycle_rate(&self) {
        let paused = self.paused.get();
        let interval = self.interval_sec.get();
        if !paused && interval == 2.0 {
            self.interval_sec.set(5.0);
            self.rate_btn.set_label("5s");
        } else if !paused && interval == 5.0 {
            self.interval_sec.set(1.0);
            self.rate_btn.set_label("1s");
        } else if !paused && interval == 1.0 {
            self.paused.set(true);
            self.rate_btn.set_label("已暂停");
        } else {
            self.paused.set(false);
            self.interval_sec.set(2.0);
            self.rate_btn.set_label("2s");
        }
        let paused = self.paused.get();
        let interval_ms = (self.interval_sec.get() * 1000.0) as u64;
        self.shared.with_control(|g| {
            g.paused = paused;
            g.interval_ms = interval_ms;
        });
        self.shared.wake();
    }

    pub(crate) fn switch_tab(&self, key: &'static str) {
        if key == "perf" && self.perf.borrow().is_none() {
            self.ensure_perf_built();
        } else if key == "services" && self.services.borrow().is_none() {
            self.ensure_services_built();
        }
        let tab = match key {
            "perf" => MonitorTab::Perf,
            "services" => MonitorTab::Services,
            _ => MonitorTab::Procs,
        };
        self.active_tab.set(tab);
        self.shared.with_control(|g| g.active_tab = tab);
        self.stack.set_visible_child_name(tab.as_str());
        for (k, b) in &self.tab_btns {
            if *k == key {
                b.add_css_class("active");
            } else {
                b.remove_css_class("active");
            }
        }
        if key == "services" {
            self.refresh_services();
        } else if key == "perf" {
            self.redraw_perf_charts();
            self.shared.wake();
        } else if key == "procs" {
            self.set_force_procs(true);
            if monotonic_now() - self.shared.last_procs_at() > 3.0 {
                self.shared.with_control(|g| g.fast_followup = true);
            }
            self.shared.wake();
        }
    }

    fn apply_theme(&self, variant: ThemeVariant) {
        self.theme_name.set(variant);
        apply_adw_color_scheme(variant);
        let css = build_css(variant);
        self.css_provider.load_from_string(&css);
        self.window.add_css_class("clarity-monitor");
        if let Some(perf) = self.perf.borrow().as_ref() {
            perf.set_theme(*palette_for(variant));
        }
    }

    fn watch_settings(&self) {
        let watch = DirWatch::file(settings_file());
        let weak = self.weak_self.clone();
        let _ = watch.connect_relevant(move || {
            if let Some(mon) = weak.upgrade() {
                let st = mon.state();
                let nxt = read_clarity_theme();
                if nxt != st.theme_name.get() {
                    st.apply_theme(nxt);
                }
            }
        });
        *self.file_monitor.borrow_mut() = Some(watch);
    }

    fn install_shortcuts(self: &Rc<Self>) {
        let controller = gtk4::EventControllerKey::new();
        let weak = self.weak_self.clone();
        controller.connect_key_pressed(move |_ctrl, keyval, _keycode, state| {
            let Some(mon) = weak.upgrade() else {
                return glib::Propagation::Proceed;
            };
            let st = mon.state();
            let mods = state
                & (gdk::ModifierType::CONTROL_MASK
                    | gdk::ModifierType::SHIFT_MASK
                    | gdk::ModifierType::ALT_MASK);
            if mods == gdk::ModifierType::CONTROL_MASK
                && matches!(
                    keyval,
                    gdk::Key::w | gdk::Key::W | gdk::Key::q | gdk::Key::Q
                )
            {
                st.window.close();
                return glib::Propagation::Stop;
            }
            if mods == gdk::ModifierType::CONTROL_MASK
                && matches!(keyval, gdk::Key::f | gdk::Key::F)
            {
                st.switch_tab("procs");
                st.procs.search_entry.grab_focus();
                return glib::Propagation::Stop;
            }
            if keyval == gdk::Key::Delete
                && st.active_tab.get() == MonitorTab::Procs
                && !search_entry_focused(&st.procs.search_entry)
                && st.selected_pid.get().is_some()
            {
                st.send_signal_single(libc::SIGTERM);
                return glib::Propagation::Stop;
            }
            if st.active_tab.get() == MonitorTab::Procs
                && st.tree_mode.get()
                && !search_entry_focused(&st.procs.search_entry)
            {
                if let Some(sel_pid) = st.selected_pid.get() {
                    if keyval == gdk::Key::Right {
                        let should_expand = {
                            let map = st.latest_row_data.borrow();
                            map.get(&sel_pid)
                                .map(|rd| rd.has_children && !rd.expanded)
                                .unwrap_or(false)
                        };
                        if should_expand {
                            st.toggle_expand(sel_pid);
                            return glib::Propagation::Stop;
                        }
                    } else if keyval == gdk::Key::Left {
                        let (should_collapse, parent_opt) = {
                            let map = st.latest_row_data.borrow();
                            let should_collapse = map
                                .get(&sel_pid)
                                .map(|rd| rd.has_children && rd.expanded)
                                .unwrap_or(false);
                            let parent = st.latest_parent.borrow().get(&sel_pid).copied();
                            let parent_valid = parent
                                .map(|p| map.contains_key(&p))
                                .unwrap_or(false);
                            (should_collapse, if parent_valid { parent } else { None })
                        };
                        if should_collapse {
                            st.toggle_expand(sel_pid);
                            return glib::Propagation::Stop;
                        }
                        if let Some(par) = parent_opt {
                            let par_start = st
                                .latest_procs
                                .borrow()
                                .get(&par)
                                .map(|p| p.starttime.clone());
                            st.selected_pid.set(Some(par));
                            *st.selected_starttime.borrow_mut() = par_start;
                            st.rebuild_proc_list();
                            return glib::Propagation::Stop;
                        }
                    }
                }
            }
            if keyval == gdk::Key::Escape && search_entry_focused(&st.procs.search_entry) {
                st.procs.search_entry.set_text("");
                st.procs.proc_list.grab_focus();
                return glib::Propagation::Stop;
            }
            glib::Propagation::Proceed
        });
        self.window.add_controller(controller);
    }

    fn connect_window_signals(&self) {
        {
            let weak = self.weak_self.clone();
            self.window.connect_visible_notify(move |win| {
                if let Some(mon) = weak.upgrade() {
                    let st = mon.state();
                    let vis = win.is_visible();
                    st.shared.with_control(|g| g.visible = vis);
                    if vis && !st.paused.get() {
                        st.shared.wake();
                    }
                }
            });
        }
        {
            let weak = self.weak_self.clone();
            self.window.connect_realize(move |win| {
                if let Some(toplevel) = win.surface().and_downcast::<gdk::Toplevel>() {
                    let weak_t = weak.clone();
                    toplevel.connect_state_notify(move |surf| {
                        if let Some(mon) = weak_t.upgrade() {
                            let st = mon.state();
                            let was_min = st.minimized.get();
                            let now_min = surf.state().intersects(
                                gdk::ToplevelState::MINIMIZED
                                    | gdk::ToplevelState::SUSPENDED,
                            );
                            st.minimized.set(now_min);
                            st.shared
                                .with_control(|g| g.minimized_or_suspended = now_min);
                            if was_min && !now_min {
                                if st.active_tab.get() == MonitorTab::Procs {
                                    st.set_force_procs(true);
                                    if monotonic_now() - st.shared.last_procs_at() > 3.0 {
                                        st.shared.with_control(|g| g.fast_followup = true);
                                    }
                                }
                                st.shared.wake();
                            }
                        }
                    });
                }
            });
        }
        {
            let weak = self.weak_self.clone();
            self.window.connect_close_request(move |_win| {
                if let Some(mon) = weak.upgrade() {
                    let st = mon.state();
                    st.shared.closed.store(true, Ordering::SeqCst);
                    st.shared.stop_and_wake();
                    if let Some(watch) = st.file_monitor.borrow_mut().take() {
                        watch.cancel();
                    }
                    let handle = st.worker.borrow_mut().take();
                    if let Some(handle) = handle {
                        let _ = handle.join();
                    }
                }
                glib::Propagation::Proceed
            });
        }
    }

    fn start_gatherer(&self) {
        let shared = self.shared.clone();
        let slot = Arc::new(SnapshotSlot::new());
        let send_weak = glib::SendWeakRef::from(self.weak_self.clone());
        let handle = std::thread::Builder::new()
            .name("clarity-gatherer".to_string())
            .spawn(move || gatherer_loop(shared, slot, send_weak));
        *self.worker.borrow_mut() = handle.ok();
    }

    pub(crate) fn apply_snapshot(&self, snap: &Snapshot) {
        if self.shared.closed.load(Ordering::SeqCst) {
            return;
        }
        push_hist(&self.hist_cpu, snap.cpu_pct);
        push_hist(&self.hist_mem, snap.mem.pct);
        push_hist(
            &self.hist_gpu,
            if snap.gpu.available {
                snap.gpu.util
            } else {
                0.0
            },
        );
        push_hist(&self.hist_rx, snap.net_rx);
        push_hist(&self.hist_tx, snap.net_tx);
        push_hist(&self.hist_rd, snap.disk_rd);
        push_hist(&self.hist_wr, snap.disk_wr);
        *self.cpu_model.borrow_mut() = snap.cpu_model.clone();
        *self.gpu_name.borrow_mut() = snap.gpu_name.clone();

        set_lbl_text(
            &self.header_meta,
            &format!("运行 {} · Load {}", fmt_uptime(snap.uptime), snap.load),
        );

        let cpu_n = cpu_count();
        let temp_part = match snap.cpu_temp {
            Some(t) => format!("{t:.0}°C"),
            None => format!("{cpu_n} 线程"),
        };
        let fan_part = if snap.fans.iter().any(|r| *r > 0) {
            let vals: Vec<String> = snap
                .fans
                .iter()
                .filter(|r| **r > 0)
                .map(|r| r.to_string())
                .collect();
            format!(" · 风扇 {} RPM", vals.join("/"))
        } else {
            String::new()
        };
        set_lbl_text(&self.kpi_cpu_val, &format!("{:.1}%", snap.cpu_pct));
        set_lbl_text(
            &self.kpi_cpu_sub,
            &format!("{} · {} 核{}", temp_part, cpu_n, fan_part),
        );

        set_lbl_text(&self.kpi_mem_val, &format!("{:.1}%", snap.mem.pct));
        let swap_part = if snap.mem.swap_used >= 512.0 * 1024.0 * 1024.0 {
            format!(" · Swap {}", fmt_bytes_iec(snap.mem.swap_used))
        } else {
            String::new()
        };
        set_lbl_text(
            &self.kpi_mem_sub,
            &format!(
                "{} / {}{}",
                fmt_bytes_iec(snap.mem.used),
                fmt_bytes_iec(snap.mem.total),
                swap_part
            ),
        );

        if snap.gpu.available {
            if snap.gpu.suspended {
                let gname = if snap.gpu.name.is_empty() {
                    "GPU"
                } else {
                    snap.gpu.name.as_str()
                };
                set_lbl_text(&self.kpi_gpu_val, "休眠");
                set_lbl_text(&self.kpi_gpu_sub, &format!("{gname} · 节能挂起中"));
            } else {
                let g_util = snap.gpu.util;
                let v_used = snap.gpu.vram_used;
                let v_tot = snap.gpu.vram_total;
                let g_temp = snap.gpu.temp_c;
                let g_pwr = snap.gpu.power_w;
                set_lbl_text(&self.kpi_gpu_val, &format!("{g_util:.0}%"));
                if v_tot > 0 {
                    set_lbl_text(
                        &self.kpi_gpu_sub,
                        &format!(
                            "{}/{} MiB · {:.0}°C · {:.1}W",
                            v_used / 1048576,
                            v_tot / 1048576,
                            g_temp,
                            g_pwr
                        ),
                    );
                } else {
                    let gname = if snap.gpu.name.is_empty() {
                        "GPU"
                    } else {
                        snap.gpu.name.as_str()
                    };
                    set_lbl_text(&self.kpi_gpu_sub, gname);
                }
            }
        } else if snap.gpu.lazy_nvml {
            set_lbl_text(&self.kpi_gpu_val, "按需");
            set_lbl_text(&self.kpi_gpu_sub, "点击切至「性能监控」查看");
        } else {
            set_lbl_text(&self.kpi_gpu_val, "N/A");
            set_lbl_text(&self.kpi_gpu_sub, "无 GPU 传感器");
        }

        set_lbl_text(&self.kpi_io_val, &format!("{} 进程", snap.proc_count));
        set_lbl_text(
            &self.kpi_io_sub,
            &format!(
                "{} 线程 · ↓{} ↑{}",
                snap.thread_count,
                fmt_rate(snap.net_rx),
                fmt_rate(snap.net_tx)
            ),
        );

        if self.active_tab.get() == MonitorTab::Perf && self.perf.borrow().is_some() {
            self.update_perf_ui(snap, &temp_part);
        }

        if let Some(procs) = &snap.procs {
            *self.latest_procs.borrow_mut() =
                procs.iter().map(|p| (p.pid, p.clone())).collect();
            if self.active_tab.get() == MonitorTab::Procs {
                self.rebuild_proc_list();
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn clear_wake_pending_resets_flag_before_sampling() {
        let shared = Shared::new();
        shared.with_control(|g| {
            g.visible = true;
            g.wake_pending = true;
        });
        assert!(shared.with_control(|g| g.wake_pending));
        shared.clear_wake_pending();
        assert!(!shared.with_control(|g| g.wake_pending));
        // Clearing a wake must not disturb other control flags.
        assert!(shared.with_control(|g| g.visible));
    }

    #[test]
    fn control_and_slot_mutexes_recover_from_poison() {
        let shared = Shared::new();
        let control = shared.control.clone();
        let _ = std::thread::spawn(move || {
            let (lock, _) = &*control;
            let _guard = lock.lock().unwrap();
            panic!("poison control mutex intentionally");
        })
        .join();
        shared.clear_wake_pending();
        shared.with_control(|g| g.interval_ms = 1234);
        assert_eq!(shared.with_control(|g| g.interval_ms), 1234);
        assert!(!shared.last_procs_at().is_nan());

        let slot = Arc::new(SnapshotSlot::new());
        let slot_poison = slot.clone();
        let _ = std::thread::spawn(move || {
            let _guard = slot_poison.inner.lock().unwrap();
            panic!("poison snapshot slot intentionally");
        })
        .join();
        let guard = slot.inner.lock().unwrap_or_else(|e| e.into_inner());
        assert!(guard.pending.is_none());
        assert!(!guard.ui_scheduled);
    }
}
