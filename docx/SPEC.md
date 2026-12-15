# Project Specification: Clarity Shell Native Rust Applications Rewrite

## 1. Constitution & Non-Negotiable Gates

1. **Zero Script Execution for Desktop Apps**: All 5 Clarity Shell GUI applications (`clarity-term`, `clarity-files`, `clarity-network`, `clarity-monitor`, `clarity-settings`) MUST compile into standalone native ELF executables built with Rust (GTK4 + Libadwaita + VTE4). No Python interpreter may be spawned to run any of the 5 desktop apps.
2. **100% Feature, Contract & Visual Parity**: Every CLI flag, `APP_ID` (`StartupWMClass`), `Gio::ApplicationFlags`, D-Bus service (`org.freedesktop.FileManager1`), config/state JSON schema, keyboard shortcut, context menu, Chinese UI label, 3-theme live CSS palette (`dark` / `light` / `warm`), macOS traffic-light CSD titlebar, and performance optimization present in the existing Python apps MUST be preserved.
3. **Modularity Over Monoliths**: Shared environment initialization, XDG path resolution, live `settings.json` monitoring, theme palettes, macOS traffic-light CSD helpers, timeout-bounded subprocess runners, RAII `ManagedChild`, and zombie-free detached launchers MUST live in a shared workspace library crate `apps/clarity-common`.
4. **Safety & Lifecycle Invariants**: Zero GTK main-thread violations (`!Send` textures/widgets), zero `vte4-0.10.0` `spawn_async` UB, zero D3cold GPU wakeups or NVML shutdown races, zero orphaned `parecord`/`pactl subscribe` or `<defunct>` zombie child processes, and zero `.unwrap()` panics in Cairo draw callbacks.
5. **Integration-First Verification**: All 5 binaries must compile cleanly in release mode (`cargo build --release --locked`), pass `cargo test --workspace --locked`, pass `./tests/check.sh`, and verify live on the Fedora 44 Hyprland desktop.

---

## 2. Capability Tree & Scope

### In-Scope Capabilities

1. **Workspace & Common Runtime (`apps/Cargo.toml`, `apps/clarity-common`)**
   - Unified Cargo workspace (`resolver = "2"`, `edition = "2024"` or `"2021"` compatible with `rustc 1.100.0`).
   - Pre-GTK env setup (`GSK_RENDERER=cairo`, `ADW_DISABLE_PORTAL=1`, `GDK_DEBUG=no-portals`, set only if unset).
   - XDG paths (`settings.json`, state/config/cache/data dirs), live `Gio::FileMonitor` theme watcher, macOS traffic-light CSD titlebar + `.clarity-inactive` active-window dimming.
   - Safe subprocess layer: `run_cmd_timeout`, `run_python_helper_json` (uses `"python3"` + timeout + kill/reap), `ManagedChild` (RAII kill + wait + `PR_SET_PDEATHSIG(SIGTERM)`), `spawn_detached` (double-fork / no zombies).
   - Audited `vte_spawn_async_no_child_setup` FFI helper (in `clarity-term` or `clarity-common` — placed in `clarity-term` so `clarity-common` does not pull `vte4`).

2. **`clarity-term` (`io.clarity.Terminal`, `NON_UNIQUE`)**
   - CLI: `-d` / `--working-directory <dir>`, `-e` / `--command <cmd...>` (passes all trailing tokens & flags like `-p 22` verbatim).
   - Multi-tab VTE 3.91 terminal (`10,000` scrollback, Sixel, OSC-8 hyperlinks, IBEAM cursor, optional `kitty.conf` wallpaper/palette/font/shell inheritance, live reload on `settings.json` & `kitty.conf` change).
   - Capture-phase shortcuts (`Ctrl+Insert`/`Ctrl+Shift+C` with exact `return shift` on empty selection, `Shift+Insert`/`Ctrl+Shift+V`, `Ctrl+Shift+T/W/N`, `Ctrl+Tab`/`Ctrl+Shift+Tab`, `Alt+1..9`, zoom `Ctrl++/-/0`).
   - Right-click context menu (`复制`, `粘贴`, `新建标签页`, `清屏`, `重置缩放`), Ctrl+Left-click hyperlink open via `xdg-open`.
   - Interactive SSH/mosh badge (`SSH` pill): `/proc/<pid>` BFS depth 4 checking `/dev/pts/*` TTY match, filtering transport parents (`git*`, `rsync`, `scp`, `sftp`, `sshfs`, `rclone`, `ansible*`) and non-interactive SSH flags (`-T -N -O -W -s -n -f`, `[mux]`, `git-upload-pack`, etc.) + title check excluding local hostnames.
   - Safe self-re-exec on `Ctrl+Shift+N` handling Linux `" (deleted)"` `current_exe()` suffix.

3. **`clarity-files` (`io.clarity.Files`, `HANDLES_COMMAND_LINE`)**
   - CLI: `--dbus-service` / `--gapplication-service` (8s hold guard waiting for D-Bus call), positional file paths / `file://` URIs.
   - D-Bus export on `gio::DBusConnection` (`org.freedesktop.FileManager1` with `ALLOW_REPLACEMENT | REPLACE`, object `/org/freedesktop/FileManager1`): `ShowFolders`, `ShowItems` (auto-enables hidden files when any target starts with `.`), `ShowItemProperties`. Immediate `invocation.return_value(None)` before `idle_add_local_once`.
   - Virtualized `GridView` + sortable `ListView` (`name`, `perm`, `mtime`, `size`, `kind`; folders first) backed by `gio::ListStore` + `gtk4::MultiSelection`.
   - Headerbar: traffic lights, Back/Forward/Up, clickable breadcrumbs ↔ editable `Entry` (`Ctrl+L` / double-click), search filter, `rwx` ↔ `文字` effective POSIX permission toggle, Pin star, Grid/List toggle, Show Hidden, New Folder, Open in Terminal.
   - Resizable `Paned` sidebar: 快捷访问 (pinned), 最近访问 (LFU top 5), 位置 (Home/Desktop/Documents/Downloads/Pictures/Trash), 设备 (`/` + live `Gio::VolumeMonitor`).
   - Main-thread LRU `ThumbnailCache` fed by bounded 2-worker background thread decoding images to `glib::Bytes` + metadata (`gdk::MemoryTexture` built ONLY on main thread).
   - Async `scandir` with generation counter, async paste/move with conflict auto-rename, debounced `Gio::FileMonitor`, Freedesktop Trash + permanent delete/rename/new-folder/new-file/properties dialogs, `wl-copy` integration, persistent `$XDG_STATE_HOME/clarity-files/state.json`.

4. **`clarity-network` (`io.clarity.Network`, `HANDLES_COMMAND_LINE`)**
   - CLI: `--edit <uuid>`, `-e <uuid>`, `--edit=<uuid>`, tolerant of unknown `nm-connection-editor` symlink flags (`--show`, `--create`, `--type`, etc.).
   - Async `nmcli` (`LC_ALL=C`) with generation counters, custom escaped-colon parser, and automatic `sudo -n nmcli` fallback on authorization errors.
   - Grouped connection sidebar (以太网, Wi-Fi, PPPoE, VPN/隧道, 网桥/虚拟, 其他) with search & bridge/virtual filter.
   - Right editor: Hero card (status, Connect/Disconnect, 2-step armed Delete with 4s disarm, link speed from `/sys/class/net/<dev>/speed`) + 5 tabs (`常规`, `IPv4`, `IPv6`, `介质 / 认证`, `实时状态`), footer Reset / Save & Apply, and `NewConnectionDialog` (Ethernet, Wi-Fi, PPPoE, Bridge, WireGuard/OpenVPN import).

5. **`clarity-monitor` (`io.clarity.Monitor`, `FLAGS_NONE`)**
   - Single-instance task manager & resource monitor with 3 tabs (`进程`, lazily built `性能监控`, lazily built `系统服务`), 4 KPI cards (CPU, 内存, GPU, 网络/进程), refresh cycle (`2s`/`5s`/`1s`/`已暂停`).
   - Dedicated `clarity-gatherer` thread with `Arc<(Mutex<GathererControl>, Condvar)>`, Wayland `gdk::ToplevelState::SUSPENDED | MINIMIZED` + `is_visible()` auto-pause, tab-aware lazy collection.
   - Direct `/proc` + `/sys/class/hwmon` + `/sys/class/drm` reading; `(pid, starttime)` metadata cache; selective `/proc/<pid>/statm` for multi-process subtrees only; parent rows show aggregated subtree CPU%, threads, and `sum(private) + max(shared)` PSS-accurate memory; role badges; post-order ancestor-safe subtree kill with single batched `pkexec kill` fallback.
   - Reusable `ProcRow` GObject pool (`glib::ObjectSubclass` with `"changed"` signal emitted after dropping `RefMut`, `SignalHandlerId` disconnected on `unbind`).
   - Lazy `libloading::Library::new("libnvidia-ml.so.1")` strictly owned by gatherer thread, initialized ONLY on Performance tab AND when PCI `power/runtime_status != "suspended"`.
   - 5 panic-free Cairo `SparkChart` area graphs + per-core progress bars; `systemd` user & failed services viewer with Start/Stop/Restart (`pkexec` for system units).

6. **`clarity-settings` (`io.clarity.Settings`, `HANDLES_COMMAND_LINE`)**
   - CLI: `--page <key>` / `--page=<key>` switching to any of the 17 pages (`about`, `network`, `bluetooth`, `appearance`, `wallpaper`, `dock`, `apps`, `autostart`, `displays`, `power`, `notifications`, `sound`, `keyboard`, `shortcuts`, `touchpad`, `fonts`, `language`).
   - 6 grouped macOS-badge sidebar categories + lazy-built 17-page `Stack` + live sidebar search.
   - Full `qs -c clarity-shell ipc call ...` integration with atomic `settings.json` fallback writer.
   - Safe `"python3"` + timeout helper bridge for `clarity-desktop-helper`, `clarity-autostart-helper`, `clarity-keybinds-helper`.
   - Sound page: output/input device cards, bus badges, multi-port jack chips, default switch + live stream migration (`pactl move-*`), synthesized 48kHz stereo WAV test tone (unique temp file + RAII unlink), RAII `ManagedChild` + `PR_SET_PDEATHSIG(SIGTERM)` for `pactl subscribe` and `parecord` live mic level meter (active ONLY on Sound page and stopped cleanly on page switch / window close).
   - Shortcuts page: capture-phase inline & modal key recorder (`gdk_event_to_hypr_combo`), live held-modifier preview, conflict detection + force override, enable/reset/add/remove.

7. **Build, Installer, Tests & CI Integration**
   - `install.sh`: Add Rust + GTK4/Adw/VTE devel deps (Arch/Fedora), ensure `$HOME/.cargo/bin` in `PATH`, build Cargo workspace once in `step_deploy_apps` (skipping under `DRY_RUN=true` while preserving planned `[dry-run] install ...` lines), deploy ELF binaries from `apps/target/release/clarity-*`.
   - `tests/check.sh`: Replace the 5 `py_compile` checks with Cargo workspace build/test & ELF executable verification.
   - `.github/workflows/clarity-wm-ci.yml`: Install Rust + GTK4/Adw/VTE devel deps and run strict (no `|| true`) `cargo check` and `cargo test`.
   - `.gitignore`: Add `apps/target/`, `target/`, `docx/runs/`.
   - Remove the 5 legacy Python app scripts and `apps/*/__pycache__` while preserving all `.desktop` and `.svg` assets.

### Explicit Non-Goals

- Rewriting `scripts/clarity-desktop-helper`, `scripts/clarity-autostart-helper`, `scripts/clarity-keybinds-helper`, or `scripts/pkg` (they remain CLI helper scripts invoked on demand, not GUI desktop apps).
- Rewriting `quickshell/` (QML) or `plugins/clarity-wm/` (C++ Hyprland plugin).
- Changing `APP_ID`s, window rules in `hypr/hyprland.lua`, or QML IPC signatures.

---

## 3. Acceptance Scenarios & Convergence Gates

1. **Gate 1 — Locked Workspace Build & Unit Tests**: `cd apps && cargo build --release --locked && cargo test --workspace --locked` succeeds with exit code 0 and zero unused-dependency warnings.
2. **Gate 2 — Pure Native ELF Binaries**: `file apps/target/release/clarity-{term,files,network,monitor,settings}` reports `ELF 64-bit LSB ... executable` for all 5 apps; zero Python scripts remain under `apps/clarity-*/`.
3. **Gate 3 — CLI & Safety Smoke**:
   - `clarity-term -e echo -n ok` parses trailing flags without error; `clarity-network --unknown-flag --help` exits cleanly without crash.
   - Static audit confirms all 14 `docx/AUDIT.md` guardrails (`A-01`..`A-14`) hold.
4. **Gate 4 — Installer, Regression Suite & CI**:
   - `./tests/check.sh` passes 100% (including installer `--dry-run` / `--update` unit tests).
   - `./install.sh --skip-deps --yes --only deploy_apps` deploys all 5 native Rust ELF binaries to `~/.local/bin/clarity-*`.
5. **Gate 5 — Live Desktop Verification**: Running `clarity-term` / `clarity-files` / `clarity-monitor` / `clarity-network` / `clarity-settings` on the live Hyprland desktop shows native Rust processes (not `python3`) in `ps`, with working CSD chrome, live theme sync, and `FileManager1` D-Bus service.
