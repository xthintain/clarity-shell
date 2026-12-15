//! Main window state, navigation, scanning, view refreshing and shortcuts.

use std::cell::{Cell, RefCell};
use std::collections::HashSet;
use std::path::{Path, PathBuf};
use std::rc::{Rc, Weak};
use std::sync::{Arc, Mutex};
use std::thread;
use std::time::Duration;

use clarity_common::env;
use clarity_common::fmt;
use clarity_common::gdk;
use clarity_common::gio;
use clarity_common::gio::prelude::*;
use clarity_common::glib;
use clarity_common::theme::{self, DirWatch, ThemeVariant};
use gtk4 as gtk;
use gtk4::prelude::*;
use libadwaita as adw;

use crate::css;
use crate::model::{self, DirPerm, FileEntry, FileRow, PlaceStore, ScanData, ScanError};
use crate::ops;
use crate::thumbs::ThumbnailCache;
use crate::ui::{build_ui, UiParts};

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub(crate) enum ViewMode {
    Grid,
    List,
}

impl ViewMode {
    pub(crate) fn as_str(self) -> &'static str {
        match self {
            ViewMode::Grid => "grid",
            ViewMode::List => "list",
        }
    }
}

#[derive(Clone, Copy, PartialEq, Eq, Hash, Debug)]
pub(crate) enum SortKey {
    Name,
    Perm,
    Mtime,
    Size,
    Kind,
}

pub(crate) struct ListCol {
    pub key: SortKey,
    pub label: &'static str,
    pub width: i32,
    pub expand: bool,
    pub xalign: f32,
}

pub(crate) static LIST_COLS: [ListCol; 5] = [
    ListCol {
        key: SortKey::Name,
        label: "名称",
        width: 260,
        expand: true,
        xalign: 0.0,
    },
    ListCol {
        key: SortKey::Perm,
        label: "我的权限",
        width: 96,
        expand: false,
        xalign: 0.5,
    },
    ListCol {
        key: SortKey::Mtime,
        label: "修改时间",
        width: 112,
        expand: false,
        xalign: 1.0,
    },
    ListCol {
        key: SortKey::Size,
        label: "大小",
        width: 84,
        expand: false,
        xalign: 1.0,
    },
    ListCol {
        key: SortKey::Kind,
        label: "类型",
        width: 96,
        expand: false,
        xalign: 0.0,
    },
];

pub(crate) fn display_name(path: &Path) -> String {
    let name = model::file_name_lossy(path);
    if name.is_empty() {
        path.to_string_lossy().into_owned()
    } else {
        name
    }
}

pub(crate) fn python_parent(path: &Path) -> PathBuf {
    match path.parent() {
        Some(parent) => {
            if parent.as_os_str().is_empty() {
                PathBuf::from(".")
            } else {
                parent.to_path_buf()
            }
        }
        None => path.to_path_buf(),
    }
}

enum ScanOutcome {
    Loaded(ScanData),
    PermissionDenied(PathBuf),
    Io(String),
}

pub(crate) struct Inner {
    pub(crate) self_weak: Weak<Inner>,
    pub(crate) window: adw::ApplicationWindow,
    pub(crate) css_provider: gtk::CssProvider,
    pub(crate) settings_watch: RefCell<Option<DirWatch>>,
    pub(crate) theme_name: Cell<ThemeVariant>,
    pub(crate) current_dir: RefCell<PathBuf>,
    pub(crate) history: RefCell<Vec<PathBuf>>,
    pub(crate) hist_idx: Cell<i32>,
    pub(crate) show_hidden: Cell<bool>,
    pub(crate) view_mode: Cell<ViewMode>,
    pub(crate) sort_key: Cell<SortKey>,
    pub(crate) sort_desc: Cell<bool>,
    pub(crate) search_text: RefCell<String>,
    pub(crate) all_entries: RefCell<Vec<Rc<FileEntry>>>,
    pub(crate) free_bytes: Cell<i64>,
    pub(crate) dir_perm: RefCell<Option<DirPerm>>,
    pub(crate) dir_count: Cell<u32>,
    pub(crate) file_count: Cell<u32>,
    pub(crate) total_file_bytes: Cell<u64>,
    pub(crate) clipboard_mode: RefCell<String>,
    pub(crate) clipboard_paths: RefCell<Vec<PathBuf>>,
    pub(crate) dir_monitor: RefCell<Option<DirWatch>>,
    pub(crate) reload_debounce_id: Cell<Option<glib::SourceId>>,
    pub(crate) scan_gen: Cell<u64>,
    pub(crate) status_flash_id: Cell<Option<glib::SourceId>>,
    pub(crate) paned_save_id: Cell<Option<glib::SourceId>>,
    pub(crate) pending_select_names: RefCell<Vec<String>>,
    pub(crate) pending_properties_path: RefCell<Option<PathBuf>>,
    pub(crate) suppress_search_changed: Cell<bool>,
    pub(crate) thumbs: ThumbnailCache,
    pub(crate) vol_monitor: gio::VolumeMonitor,
    pub(crate) vol_signal_ids: RefCell<Vec<glib::SignalHandlerId>>,
    pub(crate) places: RefCell<PlaceStore>,
    pub(crate) ui: UiParts,
}

#[derive(Clone)]
pub struct ClarityFilesWindow {
    inner: Rc<Inner>,
}

impl ClarityFilesWindow {
    pub fn new(app: &adw::Application, initial_dir: Option<PathBuf>) -> Self {
        let window = adw::ApplicationWindow::new(app);
        window.set_title(Some("文件管理器"));
        window.set_icon_name(Some("io.clarity.Files"));
        window.set_default_size(1120, 720);
        window.set_size_request(780, 520);

        let initial = match initial_dir {
            Some(path) if path.is_dir() => path,
            _ => env::home_dir(),
        };
        let theme_name = theme::read_clarity_theme();
        let places = PlaceStore::load_default();
        let sidebar_width = places.sidebar_width;
        let css_provider = gtk::CssProvider::new();
        theme::apply_app_css(&css_provider);
        let thumbs = ThumbnailCache::new();
        let vol_monitor = gio::VolumeMonitor::get();

        let inner = Rc::new_cyclic(move |weak| {
            let self_weak = weak.clone();
            let ui = build_ui(&self_weak, &window, sidebar_width);
            Inner {
                self_weak,
                window: window.clone(),
                css_provider,
                settings_watch: RefCell::new(None),
                theme_name: Cell::new(theme_name),
                current_dir: RefCell::new(initial),
                history: RefCell::new(Vec::new()),
                hist_idx: Cell::new(-1),
                show_hidden: Cell::new(false),
                view_mode: Cell::new(ViewMode::Grid),
                sort_key: Cell::new(SortKey::Name),
                sort_desc: Cell::new(false),
                search_text: RefCell::new(String::new()),
                all_entries: RefCell::new(Vec::new()),
                free_bytes: Cell::new(-1),
                dir_perm: RefCell::new(None),
                dir_count: Cell::new(0),
                file_count: Cell::new(0),
                total_file_bytes: Cell::new(0),
                clipboard_mode: RefCell::new(String::new()),
                clipboard_paths: RefCell::new(Vec::new()),
                dir_monitor: RefCell::new(None),
                reload_debounce_id: Cell::new(None),
                scan_gen: Cell::new(0),
                status_flash_id: Cell::new(None),
                paned_save_id: Cell::new(None),
                pending_select_names: RefCell::new(Vec::new()),
                pending_properties_path: RefCell::new(None),
                suppress_search_changed: Cell::new(false),
                thumbs,
                vol_monitor,
                vol_signal_ids: RefCell::new(Vec::new()),
                places: RefCell::new(places),
                ui,
            }
        });

        let win = Self { inner };
        win.inner.initialize();
        win
    }

    pub fn present(&self) {
        self.inner.window.present();
    }

    pub fn navigate(&self, target: &Path) {
        self.inner.navigate(target);
    }

    pub fn reveal_items(&self, paths: &[PathBuf], show_properties: bool) {
        self.inner.reveal_items(paths, show_properties);
    }

    pub fn connect_closed<F: Fn() + 'static>(&self, f: F) {
        let weak = Rc::downgrade(&self.inner);
        self.inner.window.connect_close_request(move |_| {
            if weak.upgrade().is_some() {
                f();
            }
            glib::Propagation::Proceed
        });
    }
}

pub(crate) fn watch_worker<T, F>(weak: Weak<Inner>, slot: Arc<Mutex<Option<T>>>, apply: F)
where
    T: Send + 'static,
    F: FnOnce(&Inner, T) + 'static,
{
    let mut apply = Some(apply);
    glib::timeout_add_local(Duration::from_millis(15), move || {
        let Some(inner) = weak.upgrade() else {
            return glib::ControlFlow::Break;
        };
        let taken = match slot.lock() {
            Ok(mut guard) => guard.take(),
            Err(poisoned) => poisoned.into_inner().take(),
        };
        if let Some(value) = taken {
            if let Some(f) = apply.take() {
                f(&inner, value);
            }
            glib::ControlFlow::Break
        } else {
            glib::ControlFlow::Continue
        }
    });
}

impl Inner {
    pub(crate) fn initialize(&self) {
        self.update_sort_headers();
        self.update_toolbar_states();
        self.rebuild_sidebar();
        let variant = self.theme_name.get();
        self.apply_theme(variant);
        self.watch_settings();
        self.install_shortcuts();
        self.setup_volume_signals();

        let weak_close = self.self_weak.clone();
        self.window.connect_close_request(move |_| {
            if let Some(inner) = weak_close.upgrade() {
                inner.on_close_request();
            }
            glib::Propagation::Proceed
        });

        let initial = self.current_dir.borrow().clone();
        self.navigate(&initial);
    }

    fn on_close_request(&self) {
        self.stop_dir_monitor();
        self.thumbs.shutdown();
        for id in self.vol_signal_ids.borrow_mut().drain(..) {
            self.vol_monitor.disconnect(id);
        }
        // Remove this window's theme provider so closed windows leave no
        // stray CSS on the shared display.
        #[allow(deprecated)]
        {
            let display = gtk::prelude::WidgetExt::display(&self.window);
            gtk::style_context_remove_provider_for_display(&display, &self.css_provider);
        }
    }

    fn clear_search_silent(&self) {
        self.suppress_search_changed.set(true);
        self.search_text.replace(String::new());
        self.ui.search_entry.set_text("");
        self.suppress_search_changed.set(false);
    }

    // ---- Theme sync ---------------------------------------------------------
    fn watch_settings(&self) {
        let watch = DirWatch::file(env::settings_file());
        let weak = self.self_weak.clone();
        let _handler = watch.connect(move |_event| {
            if let Some(inner) = weak.upgrade() {
                let next = theme::read_clarity_theme();
                if next != inner.theme_name.get() {
                    inner.apply_theme(next);
                }
            }
        });
        *self.settings_watch.borrow_mut() = Some(watch);
    }

    pub(crate) fn apply_theme(&self, variant: ThemeVariant) {
        self.theme_name.set(variant);
        theme::apply_adw_color_scheme(variant);
        self.css_provider.load_from_string(&css::render_css(variant));
        self.window.add_css_class("clarity-files");
    }

    // ---- Sidebar helpers / toolbar state ------------------------------------
    pub(crate) fn toggle_pin_current(&self) {
        let dir = self.current_dir.borrow().clone();
        self.toggle_pin_dir(&dir);
    }

    pub(crate) fn open_in_terminal_current(&self) {
        let dir = self.current_dir.borrow().clone();
        self.open_in_terminal(&dir);
    }

    pub(crate) fn update_toolbar_states(&self) {
        let idx = self.hist_idx.get();
        self.ui.btn_back.set_sensitive(idx > 0);
        let hist_len = self.history.borrow().len() as i32;
        self.ui.btn_fwd.set_sensitive(idx + 1 < hist_len);

        let cur = self.current_dir.borrow().clone();
        self.ui
            .btn_up
            .set_sensitive(python_parent(&cur) != cur);

        let perm_style_text = self.places.borrow().perm_style == "text";
        self.ui
            .btn_perm
            .set_label(if perm_style_text { "文字" } else { "rwx" });
        let pinned = self.places.borrow().is_pinned(&cur);
        self.ui.btn_pin.set_icon_name(if pinned {
            "starred-symbolic"
        } else {
            "non-starred-symbolic"
        });
        let active_flags = [
            (&self.ui.btn_pin, pinned),
            (&self.ui.btn_grid, self.view_mode.get() == ViewMode::Grid),
            (&self.ui.btn_list, self.view_mode.get() == ViewMode::List),
            (&self.ui.btn_hidden, self.show_hidden.get()),
        ];
        for (btn, active) in active_flags {
            if active {
                btn.add_css_class("active");
            } else {
                btn.remove_css_class("active");
            }
        }
    }

    pub(crate) fn toggle_max(&self) {
        if self.window.is_maximized() {
            self.window.unmaximize();
        } else {
            self.window.maximize();
        }
    }

    pub(crate) fn on_paned_position_changed(&self, paned: &gtk::Paned) {
        let pos = paned.position();
        let clamped = pos.clamp(110, 420);
        if clamped != pos {
            paned.set_position(clamped);
            return;
        }
        if let Some(id) = self.paned_save_id.take() {
            id.remove();
        }
        let weak = self.self_weak.clone();
        let id = glib::timeout_add_local(Duration::from_millis(300), move || {
            if let Some(inner) = weak.upgrade() {
                inner.paned_save_id.set(None);
                let width = inner.ui.paned.position();
                inner.places.borrow_mut().set_sidebar_width(width);
            }
            glib::ControlFlow::Break
        });
        self.paned_save_id.set(Some(id));
    }

    // ---- Navigation & Breadcrumbs -------------------------------------------
    pub(crate) fn navigate(&self, target: &Path) {
        self.navigate_inner(target, true);
    }

    fn navigate_inner(&self, target: &Path, record_history: bool) {
        let resolved = ops::resolve_path(target);
        if !resolved.is_dir() {
            self.flash_status(&format!("无法打开目录: {}", resolved.display()));
            return;
        }

        if record_history {
            let mut history = self.history.borrow_mut();
            let idx = self.hist_idx.get();
            let unchanged = idx >= 0
                && history
                    .get(idx as usize)
                    .map(|entry| entry == &resolved)
                    .unwrap_or(false);
            if !unchanged {
                if idx < 0 {
                    history.clear();
                } else {
                    history.truncate((idx + 1) as usize);
                }
                history.push(resolved.clone());
                self.hist_idx.set(history.len() as i32 - 1);
            }
        }

        self.current_dir.replace(resolved.clone());
        if record_history {
            self.places
                .borrow_mut()
                .record_visit(&resolved, &ops::builtin_place_paths());
        }
        let name = model::file_name_lossy(&resolved);
        let title = if name.is_empty() {
            "/ — 文件管理器".to_string()
        } else {
            format!("{name} — 文件管理器")
        };
        self.window.set_title(Some(&title));
        self.clear_search_silent();
        self.ui.path_stack.set_visible_child_name("crumbs");
        self.rebuild_breadcrumbs();
        self.rebuild_sidebar();
        self.update_toolbar_states();
        self.watch_current_dir();
        self.load_directory_async();
    }

    pub(crate) fn go_back(&self) {
        let idx = self.hist_idx.get();
        if idx > 0 {
            let next_idx = idx - 1;
            self.hist_idx.set(next_idx);
            let path = self.history.borrow().get(next_idx as usize).cloned();
            if let Some(path) = path {
                self.navigate_inner(&path, false);
            }
        }
    }

    pub(crate) fn go_forward(&self) {
        let idx = self.hist_idx.get();
        let next_idx = idx + 1;
        let path = if next_idx >= 0 && (next_idx as usize) < self.history.borrow().len() {
            self.history.borrow().get(next_idx as usize).cloned()
        } else {
            None
        };
        if let Some(path) = path {
            self.hist_idx.set(next_idx);
            self.navigate_inner(&path, false);
        }
    }

    pub(crate) fn go_up(&self) {
        let cur = self.current_dir.borrow().clone();
        let parent = python_parent(&cur);
        if parent != cur {
            self.navigate(&parent);
        }
    }

    fn rebuild_breadcrumbs(&self) {
        while let Some(child) = self.ui.crumb_box.first_child() {
            self.ui.crumb_box.remove(&child);
        }

        let home = env::home_dir();
        let cur = self.current_dir.borrow().clone();
        let mut segments: Vec<(String, PathBuf)> = Vec::new();
        if let Ok(rel) = cur.strip_prefix(&home) {
            segments.push(("~".to_string(), home.clone()));
            let mut acc = home.clone();
            for part in rel.components() {
                acc = acc.join(part.as_os_str());
                segments.push((part.as_os_str().to_string_lossy().into_owned(), acc.clone()));
            }
        } else {
            segments.push(("/".to_string(), PathBuf::from("/")));
            let mut acc = PathBuf::from("/");
            let mut comps = cur.components();
            let _ = comps.next();
            for part in comps {
                acc.push(part.as_os_str());
                segments.push((part.as_os_str().to_string_lossy().into_owned(), acc.clone()));
            }
        }

        let last_idx = segments.len().saturating_sub(1);
        for (idx, (label, path)) in segments.into_iter().enumerate() {
            if idx > 0 {
                let sep = gtk::Label::new(Some("›"));
                sep.add_css_class("cf-crumb-sep");
                self.ui.crumb_box.append(&sep);
            }
            let b = gtk::Button::with_label(&label);
            b.add_css_class("cf-crumb-btn");
            if idx == last_idx {
                b.add_css_class("current");
            }
            let w = self.self_weak.clone();
            let p = path;
            b.connect_clicked(move |_| {
                if let Some(inner) = w.upgrade() {
                    inner.navigate(&p);
                }
            });
            self.ui.crumb_box.append(&b);
        }
    }

    pub(crate) fn begin_path_edit(&self) {
        let cur = self.current_dir.borrow().clone();
        self.ui
            .path_entry
            .set_text(&cur.to_string_lossy());
        self.ui.path_stack.set_visible_child_name("edit");
        let _ = self.ui.path_entry.grab_focus();
        self.ui.path_entry.select_region(0, -1);
    }

    pub(crate) fn on_path_entry_activate(&self, entry: &gtk::Entry) {
        let raw = entry.text().trim().to_string();
        self.ui.path_stack.set_visible_child_name("crumbs");
        if !raw.is_empty() {
            self.navigate(Path::new(&raw));
        }
    }

    // ---- Directory Scanning & Live FileMonitor ------------------------------
    pub(crate) fn stop_dir_monitor(&self) {
        if let Some(watch) = self.dir_monitor.borrow_mut().take() {
            watch.cancel();
        }
        if let Some(id) = self.reload_debounce_id.take() {
            id.remove();
        }
    }

    fn watch_current_dir(&self) {
        self.stop_dir_monitor();
        let cur = self.current_dir.borrow().clone();
        let watch = DirWatch::directory(&cur);
        let weak = self.self_weak.clone();
        let _handler = watch.connect(move |_event| {
            if let Some(inner) = weak.upgrade() {
                inner.on_dir_changed();
            }
        });
        *self.dir_monitor.borrow_mut() = Some(watch);
    }

    fn on_dir_changed(&self) {
        if let Some(id) = self.reload_debounce_id.take() {
            id.remove();
        }
        let weak = self.self_weak.clone();
        let id = glib::timeout_add_local(Duration::from_millis(180), move || {
            if let Some(inner) = weak.upgrade() {
                inner.reload_debounce_id.set(None);
                inner.load_directory_async();
            }
            glib::ControlFlow::Break
        });
        self.reload_debounce_id.set(Some(id));
    }

    pub(crate) fn load_directory_async(&self) {
        self.scan_gen.set(self.scan_gen.get().wrapping_add(1));
        let scan_generation = self.scan_gen.get();
        let target = self.current_dir.borrow().clone();
        let slot: Arc<Mutex<Option<ScanOutcome>>> = Arc::new(Mutex::new(None));
        let slot_thread = Arc::clone(&slot);
        let slot_fallback = Arc::clone(&slot);
        let worker_target = target.clone();

        let spawn_result = thread::Builder::new()
            .name("clarity-files-scan".to_string())
            .spawn(move || {
                let outcome = match model::scan_directory(&worker_target) {
                    Ok(data) => ScanOutcome::Loaded(data),
                    Err(ScanError::PermissionDenied(path)) => ScanOutcome::PermissionDenied(path),
                    Err(ScanError::Io(msg)) => ScanOutcome::Io(msg),
                };
                match slot_thread.lock() {
                    Ok(mut guard) => *guard = Some(outcome),
                    Err(poisoned) => *poisoned.into_inner() = Some(outcome),
                }
            });
        if let Err(err) = spawn_result {
            if let Ok(mut guard) = slot_fallback.lock() {
                *guard = Some(ScanOutcome::Io(format!("无法启动扫描线程: {err}")));
            }
        }

        let weak = self.self_weak.clone();
        watch_worker(weak, slot, move |inner, outcome| {
            // Ignore results from superseded scans, including errors, so a
            // stale failure can never clear a newer reveal's pending state.
            if scan_generation != inner.scan_gen.get() {
                return;
            }
            match outcome {
                ScanOutcome::PermissionDenied(path) => {
                    // A failed navigation must not leave pending reveal state
                    // behind for a later unrelated scan to consume.
                    inner.pending_select_names.replace(Vec::new());
                    inner.pending_properties_path.replace(None);
                    inner.flash_status(&format!("无权限访问: {}", path.display()));
                }
                ScanOutcome::Io(msg) => {
                    inner.pending_select_names.replace(Vec::new());
                    inner.pending_properties_path.replace(None);
                    inner.flash_status(&format!("读取失败: {msg}"));
                }
                ScanOutcome::Loaded(data) => {
                    inner.all_entries.replace(data.entries.into_iter().map(Rc::new).collect());
                    inner.free_bytes.set(data.free_bytes);
                    inner.dir_perm.replace(Some(data.dir_perm));
                    inner.refresh_view();
                }
            }
        });
    }

    pub(crate) fn refresh_view(&self) {
        let q = self.search_text.borrow().clone();
        let show_hidden = self.show_hidden.get();
        let entries = self.all_entries.borrow().clone();
        let mut filtered: Vec<Rc<FileEntry>> = Vec::new();
        let mut dir_count = 0u32;
        let mut file_count = 0u32;
        let mut total_file_bytes = 0u64;

        for e in entries {
            if !show_hidden && e.name.starts_with('.') {
                continue;
            }
            if !q.is_empty() && !e.name.to_lowercase().contains(&q) {
                continue;
            }
            if e.is_dir {
                dir_count += 1;
            } else {
                file_count += 1;
                total_file_bytes = total_file_bytes.saturating_add(e.size);
            }
            filtered.push(e);
        }

        let key = self.sort_key.get();
        let desc = self.sort_desc.get();
        let ordered = |ord: std::cmp::Ordering| {
            if desc {
                ord.reverse()
            } else {
                ord
            }
        };
        match key {
            SortKey::Name => {
                filtered.sort_by(|a, b| {
                    ordered(a.name.to_lowercase().cmp(&b.name.to_lowercase()))
                });
            }
            SortKey::Perm => {
                filtered.sort_by(|a, b| {
                    ordered(
                        a.perm_rank
                            .cmp(&b.perm_rank)
                            .then_with(|| a.name.to_lowercase().cmp(&b.name.to_lowercase())),
                    )
                });
            }
            SortKey::Mtime => {
                filtered.sort_by(|a, b| {
                    ordered(
                        a.mtime
                            .partial_cmp(&b.mtime)
                            .unwrap_or(std::cmp::Ordering::Equal),
                    )
                });
            }
            SortKey::Size => {
                filtered.sort_by(|a, b| ordered(a.size.cmp(&b.size)));
            }
            SortKey::Kind => {
                filtered.sort_by(|a, b| {
                    ordered(
                        a.kind_label
                            .to_lowercase()
                            .cmp(&b.kind_label.to_lowercase())
                            .then_with(|| a.name.to_lowercase().cmp(&b.name.to_lowercase())),
                    )
                });
            }
        }
        filtered.sort_by_key(|e| if e.is_dir { 0u8 } else { 1u8 });

        let rows: Vec<FileRow> = filtered.iter().map(|e| FileRow::new(e.clone())).collect();
        self.ui.store.splice(0, self.ui.store.n_items(), &rows);

        if rows.is_empty() {
            self.ui.empty_label.set_text(if q.is_empty() {
                "此文件夹为空"
            } else {
                "没有匹配的文件"
            });
            self.ui.view_stack.set_visible_child_name("empty");
        } else {
            self.ui
                .view_stack
                .set_visible_child_name(self.view_mode.get().as_str());
        }

        self.dir_count.set(dir_count);
        self.file_count.set(file_count);
        self.total_file_bytes.set(total_file_bytes);

        let pending_names = self.pending_select_names.replace(Vec::new());
        if !pending_names.is_empty() {
            let targets: HashSet<String> = pending_names.into_iter().collect();
            self.ui.sel.unselect_all();
            let mut first_idx: Option<u32> = None;
            for (i, e) in filtered.iter().enumerate() {
                if targets.contains(&e.name) {
                    self.ui.sel.select_item(i as u32, false);
                    if first_idx.is_none() {
                        first_idx = Some(i as u32);
                    }
                }
            }
            if let Some(idx) = first_idx {
                if self.view_mode.get() == ViewMode::List {
                    self.ui
                        .list_view
                        .scroll_to(idx, gtk::ListScrollFlags::FOCUS, None);
                } else {
                    self.ui
                        .grid_view
                        .scroll_to(idx, gtk::ListScrollFlags::FOCUS, None);
                }
            }
        }

        if let Some(prop_path) = self.pending_properties_path.take() {
            let weak = self.self_weak.clone();
            glib::idle_add_local_once(move || {
                if let Some(inner) = weak.upgrade() {
                    inner.show_properties_for(&prop_path);
                }
            });
        }

        self.update_status_bar();
    }

    pub(crate) fn reveal_items(&self, paths: &[PathBuf], show_properties: bool) {
        let Some(first) = paths.first().cloned() else {
            return;
        };
        if first.is_dir() && !show_properties {
            self.navigate(&first);
            return;
        }
        let parent = {
            let p = python_parent(&first);
            if p.is_dir() {
                p
            } else {
                env::home_dir()
            }
        };
        let names: Vec<String> = paths
            .iter()
            .filter(|p| python_parent(p) == parent)
            .map(|p| model::file_name_lossy(p))
            .collect();
        if names.iter().any(|n| n.starts_with('.')) && !self.show_hidden.get() {
            self.show_hidden.set(true);
            self.update_toolbar_states();
        }
        // Clear any active filter before arming pending reveal state so the
        // delayed `search-changed` signal cannot refresh early and consume
        // the pending selection/properties against stale entries.
        self.clear_search_silent();
        self.pending_select_names.replace(names);
        self.pending_properties_path
            .replace(if show_properties { Some(first) } else { None });
        self.navigate(&parent);
    }

    // ---- Selection & Status --------------------------------------------------
    pub(crate) fn selected_entries(&self) -> Vec<Rc<FileEntry>> {
        let mut out = Vec::new();
        let bitset = self.ui.sel.selection();
        let mut indices: Vec<u32> = Vec::new();
        if let Some((mut iter, first)) = gtk::BitsetIter::init_first(&bitset) {
            indices.push(first);
            indices.extend(&mut iter);
        }
        for idx in indices {
            if let Some(obj) = self.ui.store.item(idx) {
                if let Some(row) = obj.downcast_ref::<FileRow>() {
                    if let Some(entry) = row.entry() {
                        out.push(entry);
                    }
                }
            }
        }
        out
    }

    pub(crate) fn update_status_bar(&self) {
        let sel = self.selected_entries();
        if !sel.is_empty() {
            let sel_bytes: u64 = sel
                .iter()
                .filter(|e| !e.is_dir)
                .fold(0u64, |acc, e| acc.saturating_add(e.size));
            let extra = if sel_bytes > 0 {
                format!(" ({})", fmt::fmt_size(sel_bytes))
            } else {
                String::new()
            };
            let perm_hint = if sel.len() == 1 {
                let e0 = &sel[0];
                format!(" · 我的权限: {} ({})", e0.perm_sym, e0.perm_text)
            } else {
                String::new()
            };
            self.ui.status_left.set_text(&format!(
                "已选中 {} 项{}{}",
                sel.len(),
                extra,
                perm_hint
            ));
        } else {
            let d = self.dir_count.get();
            let f = self.file_count.get();
            let b = self.total_file_bytes.get();
            let dp = self.dir_perm.borrow();
            let dp_hint = if let Some(dp) = dp.as_ref() {
                let dp_disp = if self.places.borrow().perm_style == "text" {
                    &dp.1
                } else {
                    &dp.0
                };
                format!(" · 当前目录权限: {dp_disp}")
            } else {
                String::new()
            };
            self.ui.status_left.set_text(&format!(
                "{d} 个文件夹 · {f} 个文件 ({}){}",
                fmt::fmt_size(b),
                dp_hint
            ));
        }

        let free_b = self.free_bytes.get();
        let clip_tag = {
            let clip_paths = self.clipboard_paths.borrow();
            if clip_paths.is_empty() {
                String::new()
            } else {
                let op = if self.clipboard_mode.borrow().as_str() == "copy" {
                    "已复制"
                } else {
                    "已剪切"
                };
                format!("{op} {} 项 · ", clip_paths.len())
            }
        };
        let free_tag = if free_b >= 0 {
            format!("可用 {}", fmt::fmt_size(free_b))
        } else {
            String::new()
        };
        self.ui.status_right.set_text(&format!("{clip_tag}{free_tag}"));
    }

    pub(crate) fn flash_status(&self, msg: &str) {
        self.flash_status_ms(msg, 2600);
    }

    pub(crate) fn flash_status_ms(&self, msg: &str, ms: u64) {
        self.ui.status_left.set_text(msg);
        if let Some(id) = self.status_flash_id.take() {
            id.remove();
        }
        let weak = self.self_weak.clone();
        let id = glib::timeout_add_local_once(Duration::from_millis(ms), move || {
            if let Some(inner) = weak.upgrade() {
                inner.status_flash_id.set(None);
                inner.update_status_bar();
            }
        });
        self.status_flash_id.set(Some(id));
    }

    // ---- View controls --------------------------------------------------------
    pub(crate) fn set_view_mode(&self, mode: ViewMode) {
        self.view_mode.set(mode);
        self.update_toolbar_states();
        if self.ui.store.n_items() > 0 {
            self.ui.view_stack.set_visible_child_name(mode.as_str());
        }
    }

    pub(crate) fn toggle_hidden(&self) {
        self.show_hidden.set(!self.show_hidden.get());
        self.update_toolbar_states();
        self.refresh_view();
    }

    pub(crate) fn on_search_changed(&self, entry: &gtk::SearchEntry) {
        if self.suppress_search_changed.get() {
            return;
        }
        let next = entry.text().trim().to_lowercase();
        // Skip redundant refreshes (including the delayed `search-changed`
        // emitted after a programmatic clear) that would consume pending
        // reveal state before the directory scan completes.
        if next == *self.search_text.borrow() {
            return;
        }
        self.search_text.replace(next);
        self.refresh_view();
    }

    pub(crate) fn toggle_sort(&self, key: SortKey) {
        if self.sort_key.get() == key {
            self.sort_desc.set(!self.sort_desc.get());
        } else {
            self.sort_key.set(key);
            self.sort_desc.set(matches!(key, SortKey::Mtime | SortKey::Size));
        }
        self.update_sort_headers();
        self.refresh_view();
    }

    pub(crate) fn update_sort_headers(&self) {
        let arrow = if self.sort_desc.get() { " ↓" } else { " ↑" };
        let current = self.sort_key.get();
        for col in LIST_COLS.iter() {
            if let Some((btn, lbl)) = self.ui.col_btns.get(&col.key) {
                if col.key == current {
                    btn.add_css_class("sorted");
                    lbl.set_text(&format!("{}{}", col.label, arrow));
                } else {
                    btn.remove_css_class("sorted");
                    lbl.set_text(col.label);
                }
            }
        }
    }

    pub(crate) fn on_item_activate(&self, pos: u32) {
        let row = self.ui.store.item(pos).and_downcast::<FileRow>();
        if let Some(row) = row {
            if let Some(entry) = row.entry() {
                self.open_entry(&entry);
            }
        }
    }

    // ---- Keyboard Shortcuts ---------------------------------------------------
    fn install_shortcuts(&self) {
        let ctrl = gtk::EventControllerKey::new();
        let weak = self.self_weak.clone();
        ctrl.connect_key_pressed(move |_ctrl, key, _keycode, state| {
            if let Some(inner) = weak.upgrade() {
                inner.on_key_pressed(key, state)
            } else {
                glib::Propagation::Proceed
            }
        });
        self.window.add_controller(ctrl);
    }

    fn on_key_pressed(&self, key: gdk::Key, state: gdk::ModifierType) -> glib::Propagation {
        let editing = self.ui.search_entry.has_focus() || self.ui.path_entry.has_focus();
        let mods = state
            & (gdk::ModifierType::CONTROL_MASK
                | gdk::ModifierType::SHIFT_MASK
                | gdk::ModifierType::ALT_MASK);

        if mods == gdk::ModifierType::CONTROL_MASK {
            if key == gdk::Key::w || key == gdk::Key::W || key == gdk::Key::q || key == gdk::Key::Q
            {
                self.window.close();
                return glib::Propagation::Stop;
            }
            if key == gdk::Key::l || key == gdk::Key::L {
                self.begin_path_edit();
                return glib::Propagation::Stop;
            }
            if key == gdk::Key::f || key == gdk::Key::F {
                let _ = self.ui.search_entry.grab_focus();
                return glib::Propagation::Stop;
            }
            if key == gdk::Key::h || key == gdk::Key::H {
                self.toggle_hidden();
                return glib::Propagation::Stop;
            }
            if key == gdk::Key::t || key == gdk::Key::T {
                self.open_in_terminal_current();
                return glib::Propagation::Stop;
            }
            if key == gdk::Key::d || key == gdk::Key::D {
                self.toggle_pin_current();
                return glib::Propagation::Stop;
            }
            if key == gdk::Key::r || key == gdk::Key::R {
                self.load_directory_async();
                return glib::Propagation::Stop;
            }
            if !editing {
                if key == gdk::Key::c || key == gdk::Key::C {
                    self.copy_selection(false);
                    return glib::Propagation::Stop;
                }
                if key == gdk::Key::x || key == gdk::Key::X {
                    self.copy_selection(true);
                    return glib::Propagation::Stop;
                }
                if key == gdk::Key::v || key == gdk::Key::V {
                    self.paste_clipboard();
                    return glib::Propagation::Stop;
                }
                if key == gdk::Key::a || key == gdk::Key::A {
                    self.ui.sel.select_all();
                    return glib::Propagation::Stop;
                }
            }
        }

        if mods
            == (gdk::ModifierType::CONTROL_MASK | gdk::ModifierType::SHIFT_MASK)
        {
            if key == gdk::Key::n || key == gdk::Key::N {
                self.prompt_new_folder();
                return glib::Propagation::Stop;
            }
            if key == gdk::Key::c || key == gdk::Key::C {
                self.copy_paths_text();
                return glib::Propagation::Stop;
            }
        }

        if mods == gdk::ModifierType::ALT_MASK {
            if key == gdk::Key::Left {
                self.go_back();
                return glib::Propagation::Stop;
            }
            if key == gdk::Key::Right {
                self.go_forward();
                return glib::Propagation::Stop;
            }
            if key == gdk::Key::Up {
                self.go_up();
                return glib::Propagation::Stop;
            }
        }

        if !editing {
            if key == gdk::Key::F2 {
                self.prompt_rename();
                return glib::Propagation::Stop;
            }
            if key == gdk::Key::F5 {
                self.load_directory_async();
                return glib::Propagation::Stop;
            }
            if key == gdk::Key::BackSpace {
                self.go_up();
                return glib::Propagation::Stop;
            }
            if key == gdk::Key::Delete {
                if mods == gdk::ModifierType::SHIFT_MASK {
                    self.delete_permanently_prompt();
                } else {
                    self.trash_selection();
                }
                return glib::Propagation::Stop;
            }
        } else if key == gdk::Key::Escape && self.ui.search_entry.has_focus() {
            self.ui.search_entry.set_text("");
            return glib::Propagation::Stop;
        }

        glib::Propagation::Proceed
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn python_parent_matches_pathlib_for_root_and_relative() {
        assert_eq!(python_parent(Path::new("/")), PathBuf::from("/"));
        assert_eq!(python_parent(Path::new("/foo")), PathBuf::from("/"));
        assert_eq!(python_parent(Path::new("/foo/bar")), PathBuf::from("/foo"));
        assert_eq!(python_parent(Path::new("foo")), PathBuf::from("."));
    }

    #[test]
    fn display_name_falls_back_to_full_path_for_root() {
        assert_eq!(display_name(Path::new("/")), "/");
        assert_eq!(display_name(Path::new("/tmp/x")), "x");
    }

    #[test]
    fn scan_worker_outcome_is_send() {
        fn assert_send<T: Send>() {}
        assert_send::<ScanOutcome>();
    }
}
