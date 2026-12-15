# Technical Architecture Plan: Clarity Shell Rust Apps Workspace

## 1. Architecture & Module Boundaries

### Cargo Workspace Layout (`apps/Cargo.toml`)
```text
apps/
├── Cargo.toml                   # Workspace root (resolver = "2") + pinned [workspace.dependencies]
├── Cargo.lock                   # Frozen in Wave 1 (T001)
├── clarity-common/              # Shared library crate (no vte4 / no libloading)
│   ├── Cargo.toml
│   └── src/
│       ├── lib.rs               # Re-exports gtk4, adw, glib/gio/gdk/gdk_pixbuf/cairo/pango
│       ├── env.rs               # init_env() (GSK_RENDERER, ADW_DISABLE_PORTAL, GDK_DEBUG), XDG paths
│       ├── theme.rs             # read_clarity_theme(), 3-theme base tokens, DirWatch (Gio::FileMonitor)
│       ├── ui.rs                # build_traffic_lights(), attach_active_window_class(), CSS helpers
│       ├── proc_util.rs         # run_cmd_timeout(), run_python_helper_json(), ManagedChild (PR_SET_PDEATHSIG), spawn_detached()
│       └── fmt.rs               # fmt_size, fmt_bytes_iec, fmt_rate, fmt_uptime
├── clarity-term/                # Binary crate (io.clarity.Terminal, NON_UNIQUE)
│   ├── Cargo.toml               # deps: clarity-common, gtk4, libadwaita, vte4, libc
│   ├── src/
│   │   ├── main.rs              # CLI, ClarityTermApp, ClarityTermWindow, TerminalTab
│   │   ├── vte_spawn.rs         # Audited direct vte4::ffi::vte_terminal_spawn_async wrapper (A-01)
│   │   ├── kitty_conf.rs        # kitty.conf parser & shell resolver
│   │   └── ssh_detect.rs        # /proc BFS interactive SSH/mosh PTY & title detector + unit tests
│   ├── io.clarity.Terminal.desktop
│   └── io.clarity.Terminal.svg
├── clarity-files/               # Binary crate (io.clarity.Files, HANDLES_COMMAND_LINE)
│   ├── Cargo.toml               # deps: clarity-common, gtk4, libadwaita, serde, serde_json, libc
│   ├── src/
│   │   ├── main.rs              # ClarityFilesApp (ObjectSubclass for dbus_register + FileManager1)
│   │   ├── model.rs             # FileEntry, FileRow (glib::ObjectSubclass), PlaceStore, perms
│   │   ├── thumbs.rs            # Main-thread LRU ThumbnailCache + 2-worker raw-bytes decoder (A-04)
│   │   └── window.rs            # ClarityFilesWindow (GridView/ListView, Paned sidebar, ops, dialogs)
│   ├── io.clarity.Files.desktop
│   └── io.clarity.Files.svg
├── clarity-network/             # Binary crate (io.clarity.Network, HANDLES_COMMAND_LINE)
│   ├── Cargo.toml               # deps: clarity-common, gtk4, libadwaita
│   ├── src/
│   │   ├── main.rs              # Tolerant CLI & ClarityNetworkApp
│   │   ├── nmcli.rs             # Async nmcli wrapper, sudo -n fallback, escaped-colon parser + unit tests
│   │   ├── new_dialog.rs        # NewConnectionDialog (Ethernet/Wi-Fi/PPPoE/Bridge/WG/OVPN import)
│   │   └── window.rs            # ClarityNetworkWindow (5 tabs, Hero card, armed delete)
│   ├── io.clarity.Network.desktop
│   └── io.clarity.Network.svg
├── clarity-monitor/             # Binary crate (io.clarity.Monitor, FLAGS_NONE)
│   ├── Cargo.toml               # deps: clarity-common, gtk4, libadwaita, libc, libloading
│   ├── src/
│   │   ├── main.rs              # ClarityMonitorApp
│   │   ├── nvml.rs              # Gatherer-thread-owned lazy libnvidia-ml.so.1 + D3cold sysfs check (A-05)
│   │   ├── collector.rs         # /proc & /sys collector, (pid, starttime) cache, selective statm, subtree PSS
│   │   ├── proc_row.rs          # ProcRow GObject pool (ObjectSubclass + "changed" signal) (A-12)
│   │   ├── spark.rs             # Panic-free Cairo SparkChart DrawingArea (A-14)
│   │   └── window.rs            # ClarityMonitorWindow (3 tabs, 4 KPI cards, ToplevelState auto-pause, batched pkexec)
│   ├── io.clarity.Monitor.desktop
│   └── io.clarity.Monitor.svg
└── clarity-settings/            # Binary crate (io.clarity.Settings, HANDLES_COMMAND_LINE)
    ├── Cargo.toml               # deps: clarity-common, gtk4, libadwaita, serde, serde_json, libc
    ├── src/
    │   ├── main.rs              # ClaritySettingsApp (--page CLI)
    │   ├── prefs.rs             # settings.json load/watch, qs IPC applyPref/pinApp, atomic disk fallback
    │   ├── sound.rs             # pactl/wpctl device model, stream migration, WAV synth, ManagedChild parecord/subscribe
    │   ├── shortcuts.rs         # gdk_event_to_hypr_combo + capture-phase recorder + custom shortcut modal
    │   ├── pages_core.rs        # about, network, bluetooth, appearance, wallpaper, dock, displays, power, notifications, keyboard, touchpad, fonts, language
    │   ├── pages_managers.rs    # apps (clarity-desktop-helper), autostart (clarity-autostart-helper + log viewer)
    │   └── window.rs            # ClaritySettingsWindow (6-group sidebar, lazy 17-page Stack, search)
    ├── io.clarity.Settings.desktop
    └── io.clarity.Settings.svg
```

---

## 2. Verified Dependency Lockstep & Exact Contracts

### Workspace Dependencies (`apps/Cargo.toml`, verified by Blue Team on Fedora 44 / `rustc 1.100.0`)
```toml
[workspace]
resolver = "2"
members = [
    "clarity-common",
    "clarity-term",
    "clarity-files",
    "clarity-network",
    "clarity-monitor",
    "clarity-settings",
]

[workspace.package]
version = "0.4.0"
edition = "2024"
license = "MIT"

[workspace.dependencies]
gtk4 = { version = "0.11", features = ["v4_14"] }
libadwaita = { version = "0.9", features = ["v1_5"] }
vte4 = { version = "0.10", features = ["v0_76"] }
serde = { version = "1", features = ["derive"] }
serde_json = "1"
libc = "0.2"
libloading = "0.8"
```
**Critical Version Rules**:
- **NEVER** enable `vte4` feature `v0_78` (marks `window_title` / `current_directory_uri` deprecated while `ref_termprop_uri` is unimplemented).
- **NEVER** add direct `glib`, `gio`, `gdk4`, `gdk-pixbuf`, `cairo-rs`, or `pango` crate pins — always access them via `gtk4::{glib, gio, gdk, gdk_pixbuf, cairo, pango}` (re-exported by `clarity-common`) so Cargo resolves zero duplicate GTK/GLib crate versions.
- **NEVER** add unused dependencies to any crate's `Cargo.toml` (`rustc 1.100.0` warns on unused crate dependencies).

### Exact `vte_spawn_async_no_child_setup` Contract (Mandated by A-01)
`vte4-0.10.0` `TerminalExtManual::spawn_async` has an upstream UB/panic bug (`Box<ThreadGuard<Q>>` unpacked post-fork and freed as `Box<Q>`). `clarity-term/src/vte_spawn.rs` MUST use this verified direct FFI wrapper:
```rust
use std::ptr;
use gtk4::gio;
use gtk4::glib;
use gtk4::glib::translate::{FromGlib, FromGlibPtrNone, IntoGlib, ToGlibPtr};
use gtk4::prelude::IsA;

pub fn vte_spawn_async_no_child_setup<F>(
    terminal: &vte4::Terminal,
    pty_flags: vte4::PtyFlags,
    working_directory: Option<&str>,
    argv: &[&str],
    envv: Option<&[&str]>,
    spawn_flags: glib::SpawnFlags,
    timeout: i32,
    cancellable: Option<&impl IsA<gio::Cancellable>>,
    callback: F,
) where
    F: FnOnce(Result<glib::Pid, glib::Error>) + 'static,
{
    assert!(!argv.is_empty(), "argv must not be empty");
    unsafe extern "C" fn trampoline<F: FnOnce(Result<glib::Pid, glib::Error>) + 'static>(
        _terminal: *mut vte4::ffi::VteTerminal,
        pid: glib::ffi::GPid,
        error: *mut glib::ffi::GError,
        user_data: glib::ffi::gpointer,
    ) {
        let result = unsafe {
            if let Some(err) = Option::<glib::Error>::from_glib_none(error) {
                Err(err)
            } else {
                Ok(glib::Pid::from_glib(pid))
            }
        };
        let cb: Box<F> = unsafe { Box::from_raw(user_data as *mut F) };
        cb(result);
    }
    let user_data = Box::into_raw(Box::new(callback)) as glib::ffi::gpointer;
    let wd_stash = working_directory.to_glib_none();
    let argv_stash = argv.to_glib_none();
    let envv_stash = envv.map(|e| e.to_glib_none());
    let envv_ptr = envv_stash.as_ref().map_or(ptr::null_mut(), |s| s.0);
    let cancellable = cancellable.map(|c| c.as_ref());
    let cancellable_stash = cancellable.to_glib_none();
    unsafe {
        vte4::ffi::vte_terminal_spawn_async(
            terminal.to_glib_none().0,
            pty_flags.into_glib(),
            wd_stash.0,
            argv_stash.0,
            envv_ptr,
            spawn_flags.into_glib(),
            None,
            ptr::null_mut(),
            None,
            timeout,
            cancellable_stash.0,
            Some(trampoline::<F>),
            user_data,
        );
    }
}
```

### Exact `clarity-common` Public API Contract (Implemented in T001, Frozen for Wave 2)
- `clarity_common::init_env()`: sets `GSK_RENDERER=cairo`, `ADW_DISABLE_PORTAL=1`, `GDK_DEBUG=no-portals` via `unsafe { std::env::set_var(...) }` ONLY when not already set; MUST be called on line 1 of `main()` in all 5 binaries before any thread or GTK call.
- `clarity_common::env::{home_dir, config_dir, state_dir, cache_dir, data_dir, settings_dir, settings_file, expand_user}`.
- `clarity_common::theme::{ThemeVariant, read_clarity_theme, apply_adw_color_scheme, parse_rgba, apply_app_css, DirWatch}`.
- `clarity_common::ui::{build_traffic_lights, attach_active_window_class, traffic_light_css, safe_current_exe}`.
- `clarity_common::proc_util::{CmdResult, run_cmd_timeout, run_cmd_env_timeout, run_python_helper_json, ManagedChild, spawn_detached, which}`.
  - `ManagedChild::spawn(cmd)`: sets `pre_exec` `libc::prctl(libc::PR_SET_PDEATHSIG, libc::SIGTERM)` on Linux, provides `kill_and_wait()`, and calls `kill_and_wait()` automatically in `Drop`.
  - `spawn_detached(argv, cwd)`: spawns in a new session (`setsid`) via double-fork (or background reaper thread) so child processes NEVER become `<defunct>` zombies.
  - `run_cmd_timeout`: reads stdout/stderr concurrently in helper threads (avoiding pipe-buffer deadlocks!), waits with deadline polling, and sends `SIGKILL` + `wait()` on timeout.
  - `run_python_helper_json(helper_path, args, timeout_ms)`: executes `Command::new("python3").arg(helper_path).args(args)` via `run_cmd_timeout` and parses JSON stdout.
- `clarity_common::fmt::{fmt_size, fmt_bytes_iec, fmt_rate, fmt_uptime, fmt_mtime}`.

### Exact `FileManager1` D-Bus Contract (`clarity-files`, Mandated by A-09)
- Subclass `adw::Application` via `glib::ObjectSubclass` implementing `ObjectImpl`, `ApplicationImpl` (`dbus_register`, `dbus_unregister`, `command_line`, `activate`, `startup`, `shutdown`), `GtkApplicationImpl`, `AdwApplicationImpl`.
- In `dbus_register`: register `/org/freedesktop/FileManager1` using `connection.register_object("/org/freedesktop/FileManager1", &iface_info).method_call(...).build()` with a `WeakRef` to the app; call `gio::bus_own_name_on_connection(connection, "org.freedesktop.FileManager1", BusNameOwnerFlags::ALLOW_REPLACEMENT | BusNameOwnerFlags::REPLACE, ..., ...)`.
- In `dbus_unregister` / `shutdown`: unregister `RegistrationId` and `gio::bus_unown_name(owner_id)` to avoid refcycles.
- Method handler: reply `invocation.return_value(None)` immediately, then schedule UI action via `glib::idle_add_local_once`.
- `--dbus-service` / `--gapplication-service`: acquire `ApplicationHoldGuard` and release after 8 seconds via `glib::timeout_add_seconds_local_once(8, ...)` unless a window takes over.

### Exact `clarity-monitor` Gatherer & `ProcRow` Contract (Mandated by A-05, A-12, A-14)
- `GathererControl` behind `Arc<(Mutex<GathererControl>, Condvar)>`: fields `visible: bool`, `minimized_or_suspended: bool`, `paused: bool`, `active_tab: MonitorTab`, `tree_mode: bool`, `interval_ms: u64`, `force_procs: bool`, `fast_followup: bool`, `stop: bool`.
- `GpuMonitor` (`libloading::Library::new("libnvidia-ml.so.1")`) lives exclusively inside the gatherer thread; `nvmlShutdown()` runs cleanly on gatherer thread exit (before `JoinHandle::join()` returns in `close-request`). Never init NVML unless `active_tab == Perf` AND PCI `power/runtime_status != "suspended"`.
- `ProcRow` (`glib::ObjectSubclass`): holds `RefCell<Option<ProcRowData>>`, registers GObject signal `"changed"`, drops `RefMut` before `self.emit_by_name::<()>("changed", &[])`. ListItemFactory stores `SignalHandlerId` and disconnects in `unbind`.
- Downcast `window.surface().and_downcast::<gdk::Toplevel>()` in `connect_realize` to monitor `ToplevelState::SUSPENDED | ToplevelState::MINIMIZED`.

---

## 3. Risks, Tradeoffs & Mitigations

1. **Cargo Workspace Parallel Contention (`A-03`)**: Wave 1 builds & locks `apps/Cargo.lock` and pre-compiles `gtk4`/`libadwaita`/`vte4` into `apps/target/`. Wave 2 runs at `maxConcurrency: 3` with strict `ownedPaths` (`apps/clarity-<app>/src/**` only) and `CARGO_BUILD_JOBS=2 cargo check --locked --offline -p clarity-<app>`.
2. **Release Build Disk & Time on Fresh Installs (`A-06`)**: `install.sh` builds the workspace ONCE via `cargo build --release --locked` in `step_deploy_apps`, skipping compilation under `--dry-run` while still logging planned `[dry-run] install ...` lines for `tests/check.sh`.
3. **System `rustc` Version Portability**: Workspace uses `edition = "2024"` (verified on host `rustc 1.100.0` and Fedora 44 / Arch rolling `rust` >= 1.92, which is also `gtk4 0.11`'s MSRV).
4. **Legacy Python Script Preservation During Waves 1–2**: Keeping `apps/clarity-*/clarity-*` untouched during Waves 1–2 lets every Wave 2 Claude worker read the exact Python source as its authoritative spec; Wave 3 (`T007`) deletes all 5 legacy Python scripts and `apps/*/__pycache__` once all 5 Rust binaries build and pass tests.
