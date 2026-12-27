# Clarity Shell

[![CI](https://github.com/xthintain/clarity-shell/actions/workflows/clarity-wm-ci.yml/badge.svg)](https://github.com/xthintain/clarity-shell/actions/workflows/clarity-wm-ci.yml)
![Version](https://img.shields.io/badge/version-0.4.0--alpha-3b82f6)
![Hyprland](https://img.shields.io/badge/Hyprland-%E2%89%A5%200.57.0-00d9ff)
![Quickshell](https://img.shields.io/badge/Quickshell-%E2%89%A5%200.3.2-6366f1)
![Platforms](https://img.shields.io/badge/platform-Arch%20Linux%20%7C%20Fedora%2044%2F45-1793d1)
[![License: MIT](https://img.shields.io/badge/license-MIT-22c55e)](LICENSE)

A Windows-style single bottom taskbar paired with macOS-inspired visuals and shortcuts, built as a unified [Quickshell](https://quickshell.org/) desktop shell, native C++ [Hyprland](https://hyprland.org/) window-manager plugin (`clarity-wm`), and native GTK4/Libadwaita Wayland CSD application suite.

Clarity replaces `waybar`, `swaync`, `hypridle`, `hyprlock`, `nm-applet`, `blueman`, and tiling-first defaults with a single QML shell process and a click-to-focus floating-first desktop experience.

---

## Table of Contents

- [Features](#features)
- [Compatibility & Version Matrix](#compatibility--version-matrix)
- [Quick Start](#quick-start)
- [Native Applications](#native-applications)
- [Keyboard Shortcuts](#keyboard-shortcuts)
- [Dependencies](#dependencies)
- [Post-Install & Verification](#post-install--verification)
- [Repository Layout](#repository-layout)
- [Notes & Known Limitations](#notes--known-limitations)
- [License](#license)

---

## Features

- **Unified Bottom Dock & Aero Peek**: Workspace-isolated single taskbar with click-to-launch/focus/minimize/restore, hover thumbnail previews, full source-size live Aero Peek overlay, dedicated vector battery gauge, crisp anchored tray overflow popup, and one-click task manager launcher.
- **Complete Shell Overlay Suite**: Built-in Spotlight launcher, Control Center (with Dark / Light / Warm Liquid Obsidian theme switcher, audio, power profiles, Bluetooth/Wi-Fi, DND, lock & logout), Notification Center, Clipboard History, frozen-frame Region Screenshot overlay, full Settings window (including NetworkManager / iwd / PPPoE editors), hardware OSD (volume, mic, screen/keyboard brightness, power profile, rfkill, camera), and adaptive stage-scheduled Idle Policy engine.
- **Boot Login Gate & Fast Cold-Boot**: `WlSessionLock` (`ext-session-lock-v1`) + PAM lock screen engages on frame 1 at cold boot (via `CLARITY_LOCK_ON_START=1` and a per-boot `tmpfs` marker cleared on logout) with suspend/reboot/poweroff controls; parallelized `hyprland.start`, non-activating `PowerProfiles` D-Bus detection, and `LazyLoader` popups keep cold startup under 1 second.
- **Native Floating WM Plugin (`clarity-wm`)**: Click-to-focus Z-order raising, hide-in-place minimize (`CWindow::setHidden`), resizable geometry maximize keeping the Dock visible, Windows-style Aero Snap (keyboard step & drag-edge preview), XWayland move/resize support, built-in macOS-style titlebars for non-CSD terminals, async per-class geometry memory, and self-healing auto-rebuild across Hyprland upgrades.
- **Native Wayland CSD Apps**: `clarity-term`, `clarity-files`, `clarity-network`, `clarity-monitor`, and `clarity-settings` — all standalone Rust ELF executables built on GTK4 + Libadwaita (+ VTE4 for the terminal) with `GSK_RENDERER=cairo`, real-time 3-theme sync (`settings.json`), macOS traffic lights, and zero portal deadlock overhead.

---

## Compatibility & Version Matrix

### Component Versions & Minimum Requirements

| Component | Version / Floor | Notes |
| :--- | :--- | :--- |
| **Clarity Shell / `clarity-wm`** | `0.4.0-alpha` | Pre-release (SemVer); native C++ plugin built against installed Hyprland headers |
| **Hyprland** | `>= 0.57.0` | Required for native Lua configuration (`hyprland.lua`) and plugin ABI |
| **Quickshell** | `>= 0.3.2` | Required for full Wayland/PAM/PipeWire/UPower/MPRIS/Networking/Bluetooth QML modules |
| **Qt 6** | `>= 6.11.0` | Verified on `6.11.2` (Fedora 44) and `6.12.1` (Arch Linux) |
| **GTK 4 / Libadwaita / VTE** | GTK `>= 4.22`, Adw `>= 1.9`, VTE `3.91` | Required for the five Rust native apps (`clarity-term`, `clarity-files`, `clarity-network`, `clarity-monitor`, `clarity-settings`) |
| **Rust toolchain** | `rustc` / `cargo` `>= 1.92` (edition 2024) | Compiles the `apps/` Cargo workspace into standalone native ELF binaries (`--release --locked`) |

### Supported & Verified Distributions

| Distribution | Support Status | Verified Stack | Verification Scope |
| :--- | :--- | :--- | :--- |
| **Arch Linux** *(and `pacman`-based derivatives)* | Verified | Hyprland `0.57.2` · Quickshell `0.3.2` · Qt `6.12.1` | End-to-end `./install.sh --yes` (`pacman -Syu`), live 3D VirGL QEMU desktop cold boot, PAM boot lockscreen, `clarity-wm` + pacman hook, native apps |
| **Fedora 44 / 45** | Verified | Hyprland `0.57.2` · Quickshell `0.3.2` · Qt `6.11.2` *(via [`pm4rcin/Hyprland`](https://copr.fedorainfracloud.org/coprs/pm4rcin/Hyprland/) COPR)* | Bare-metal laptop hardware (Fedora 44) & fresh 3D VirGL QEMU desktop VM: installer, live desktop cold boot, PAM boot lockscreen, hardware Fn keys, native apps |

> [!NOTE]
> Only Arch Linux (and `pacman`-based derivatives) and Fedora are supported by `install.sh`; other distributions exit with an explicit error.
> Fedora's official repositories do not ship Hyprland `>= 0.57.0` or Quickshell `>= 0.3.2`, so `install.sh` enables the third-party [`pm4rcin/Hyprland`](https://copr.fedorainfracloud.org/coprs/pm4rcin/Hyprland/) COPR. Review it before running unattended.

---

## Quick Start

```bash
git clone https://github.com/xthintain/clarity-shell.git
cd clarity-shell

# Preview planned changes without modifying the system
./install.sh --dry-run

# Full installation (prompts for confirmation; uses sudo for packages and services)
./install.sh
```

### What `install.sh` Does

1. Validates distro, architecture, disk space, core utilities, and `sudo`; probes Chinese package mirrors (`TUNA`, `USTC`, `Aliyun`, `Huawei Cloud`, `BFSU`) with automatic official fallback.
2. Installs dependencies via `pacman -Syu --needed --noconfirm` (Arch) or `dnf` + `pm4rcin/Hyprland` COPR (Fedora).
3. Enforces version floors (`Hyprland >= 0.57.0`, `Quickshell >= 0.3.2`) and verifies all required Quickshell QML modules.
4. Backs up existing configs, moves legacy `hyprland.conf` aside, and deploys `~/.config/hypr`, `~/.config/quickshell/clarity-shell`, and GTK CSD button layout (`appmenu:minimize,maximize,close`).
5. Compiles the Rust workspace once (`cargo build --release --locked`) and installs the five native ELF apps `clarity-term`, `clarity-files`, `clarity-network`, `clarity-monitor`, and `clarity-settings` (with `.desktop` entries, SVG icons, `inode/directory` default MIME binding, and user-level `org.freedesktop.FileManager1` D-Bus service).
6. Compiles `clarity-wm.so` against installed Hyprland headers (`~/.local/lib/clarity-wm.so`) and installs automatic rebuild hooks (`systemd --user` path unit + Arch pacman hook).
7. Enables NetworkManager, Bluetooth, UPower, `power-profiles-daemon`, PipeWire, and WirePlumber; retires conflicting legacy bars/notification daemons (`waybar`, `swaync`, `hypridle`, `dunst`, `mako`, `nm-applet`, `blueman`).
8. Generates `hyprpaper.conf` when a wallpaper is available and reloads/restarts Clarity Shell if run inside an active Hyprland session.

### Installer Options

| Option | Default | Description |
| :--- | :--- | :--- |
| `--dry-run` | `false` | Print planned actions without modifying files, packages, or services |
| `--yes`, `-y` | `false` | Skip interactive confirmation prompt |
| `--skip-deps` | `false` | Skip package installation (assumes dependencies are already present) |
| `--user-only` | `false` | Deploy user configs/apps and build `clarity-wm.so` only (skips packages, services, udev, `keyd`, sudoers, and shell restart) |
| `--skip-version-check` | `false` | Bypass the `Hyprland >= 0.57.0` / `Quickshell >= 0.3.2` version check |
| `--mirror <mode>` | `auto` | Mirror policy: `auto` (China mirrors first, official fallback), `cn` (same with warning if unreachable), or `official` (system repos only) |
| `--cmd-key <key>` | `SUPER` | Primary modifier key: `SUPER` (default) or `ALT` (for standard PC keyboards) |
| `--wallpaper <path>` | *(auto)* | Absolute path to a wallpaper image (falls back to existing config or first image in `~/.config/hypr/wallpapers`) |
| `--with-keyd` | `false` | Install optional `keyd` macOS text-navigation configs (Arch only; `[alt]` word-jump conflicts with `--cmd-key ALT`) |
| `--with-nmcli-sudo` | `false` | Add a narrowed `NOPASSWD` sudoers rule limited to `nmcli` and `rfkill` as fallback if Polkit/`uaccess` denies edits |
| `--no-hyprbars` | *(unused)* | Reserved compatibility flag to skip optional `hyprbars` |

### Package Mirrors

- Temporary mirror configs are created under `/tmp` (`pacman.conf` / `dnf.conf`) without modifying `/etc/pacman.conf`, `/etc/pacman.d/mirrorlist`, or `/etc/yum.repos.d`.
- On Arch derivatives whose mirrorlist does not point to upstream Arch (e.g. Manjaro, Garuda), upstream Arch mirrors are never substituted.
- On Fedora 44/45, both `/etc/yum.repos.d` and `/usr/share/dnf5/repos.d` are read; the `pm4rcin/Hyprland` COPR always stays official.

---

## Native Applications

All five bundled apps are standalone native ELF executables compiled from Rust (GTK4 + Libadwaita, plus VTE4 for the terminal) on Cairo (`GSK_RENDERER=cairo`, `ADW_DISABLE_PORTAL=1`, `GDK_DEBUG=no-portals`) for lean memory (~75–145 MiB PSS), fast cold startup (~0.25s), and instant live theme synchronization with Clarity Shell's `dark` / `light` / `warm` palettes. No Python interpreter is spawned to run any of the five desktop apps:

| App | Binary / Desktop ID | Highlights |
| :--- | :--- | :--- |
| **Clarity Files** | `clarity-files` (`io.clarity.Files`) | Default system file manager (`inode/directory` + `org.freedesktop.FileManager1`), virtualized Grid/List views, async image thumbnails, resizable sidebar, Quick Access pins, LFU Recent Directories (top 5), effective user POSIX permissions (`rwx` / readable text toggle) |
| **Clarity Terminal** | `clarity-term` (`io.clarity.Terminal`) | Multi-tab VTE 3.91 native Wayland CSD terminal, inherits `~/.config/kitty/kitty.conf`, SSH badge, macOS traffic lights, JetBrains Mono fallback chain |
| **Clarity Monitor** | `clarity-monitor` (`io.clarity.Monitor`) | Low-overhead `/proc` + `hwmon` + lazy runtime `libnvidia-ml.so.1` (via `libloading`) process, performance, and `systemd` services manager with tab-aware lazy sampling and minimize auto-pause |
| **Clarity Network** | `clarity-network` (`io.clarity.Network`) | Draggable Wayland CSD NetworkManager connection editor (replaces frameless `nm-connection-editor`): Ethernet, Wi-Fi, PPPoE, Bridge, WireGuard/OpenVPN import, IPv4/IPv6 & live link diagnostics |
| **Clarity Settings** | `clarity-settings` (`io.clarity.Settings`) | 17-page macOS-style Settings app with 6 grouped sidebar categories, live search, `qs` IPC + atomic `settings.json` fallback, PipeWire sound/device controls, and capture-phase shortcut recorder |

---

## Keyboard Shortcuts

`cmd` defaults to <kbd>Super</kbd> (override with `--cmd-key ALT`).

### Apps & Shell Overlays

| Shortcut | Action |
| :--- | :--- |
| <kbd>cmd</kbd> + <kbd>Space</kbd> | Clarity Spotlight launcher |
| <kbd>cmd</kbd> + <kbd>Shift</kbd> + <kbd>Space</kbd> | Vicinae launcher (optional fallback) |
| <kbd>cmd</kbd> + <kbd>Return</kbd> | Clarity Terminal (`clarity-term`) |
| <kbd>cmd</kbd> + <kbd>E</kbd> | Clarity Files (`clarity-files`) |
| <kbd>Ctrl</kbd> + <kbd>Shift</kbd> + <kbd>Esc</kbd> / <kbd>cmd</kbd> + <kbd>Esc</kbd> | Clarity Task Manager (`clarity-monitor`) |
| <kbd>cmd</kbd> + <kbd>,</kbd> | Clarity Settings |
| <kbd>cmd</kbd> + <kbd>N</kbd> | Notification Center |
| <kbd>cmd</kbd> + <kbd>Shift</kbd> + <kbd>V</kbd> | Clipboard History |

### Window Management & Workspaces

| Shortcut | Action |
| :--- | :--- |
| <kbd>cmd</kbd> + <kbd>Q</kbd> | Close active Clarity overlay/panel first, otherwise close active window |
| <kbd>cmd</kbd> + <kbd>M</kbd> / <kbd>cmd</kbd> + <kbd>Shift</kbd> + <kbd>M</kbd> | Minimize active window in place / restore last minimized window on active workspace |
| <kbd>Ctrl</kbd> + <kbd>cmd</kbd> + <kbd>F</kbd> | Resizable maximize keeping bottom Dock visible |
| <kbd>Ctrl</kbd> + <kbd>cmd</kbd> + <kbd>Shift</kbd> + <kbd>F</kbd> | True fullscreen |
| <kbd>cmd</kbd> + <kbd>←</kbd> / <kbd>→</kbd> / <kbd>↑</kbd> / <kbd>↓</kbd> | Windows-style Aero Snap step (halves, quarters, maximize, restore/minimize) |
| <kbd>cmd</kbd> + <kbd>Alt</kbd> + <kbd>←</kbd> / <kbd>→</kbd> / <kbd>↑</kbd> / <kbd>↓</kbd> | Direct Aero Snap (left / right / maximize / restore) |
| <kbd>cmd</kbd> + <kbd>Tab</kbd> / <kbd>cmd</kbd> + <kbd>Shift</kbd> + <kbd>Tab</kbd> | Workspace-isolated window switcher (next / prev) |
| <kbd>cmd</kbd> + <kbd>1</kbd>…<kbd>4</kbd>, <kbd>Ctrl</kbd> + <kbd>←</kbd> / <kbd>→</kbd> | Switch workspaces (Spaces) |
| <kbd>cmd</kbd> + Left/Right Drag | Move / resize floating window |

### Screenshots, Lock & Session

| Shortcut | Action |
| :--- | :--- |
| <kbd>cmd</kbd> + <kbd>Shift</kbd> + <kbd>3</kbd> / <kbd>Shift</kbd> + <kbd>Print</kbd> | Full screenshot to clipboard |
| <kbd>cmd</kbd> + <kbd>Shift</kbd> + <kbd>4</kbd> / <kbd>Print</kbd> | Region screenshot overlay (<kbd>Super</kbd> + <kbd>S</kbd> saves to file) |
| <kbd>Super</kbd> + <kbd>L</kbd> / <kbd>Ctrl</kbd> + <kbd>cmd</kbd> + <kbd>Q</kbd> | Clarity Lock Screen |
| <kbd>Ctrl</kbd> + <kbd>cmd</kbd> + <kbd>Shift</kbd> + <kbd>Q</kbd> | `hyprlock` fallback lock screen |
| <kbd>Ctrl</kbd> + <kbd>Alt</kbd> + <kbd>Delete</kbd> | Log out (clears boot-unlock marker and exits Hyprland) |

### Editing & Hardware Keys

- **Terminal-safe macOS editing**: <kbd>cmd</kbd> + <kbd>C</kbd>/<kbd>V</kbd>/<kbd>X</kbd>/<kbd>Z</kbd>/<kbd>A</kbd>/<kbd>S</kbd>/<kbd>F</kbd>/<kbd>T</kbd>/<kbd>W</kbd> translate cleanly without hijacking <kbd>Ctrl</kbd> + <kbd>C</kbd>.
- **Full laptop `XF86*` Fn row**: Volume, mute, mic mute, MPRIS/`playerctl` media transport, display brightness, keyboard backlight, touchpad toggle (`Fn+F8`/`Fn+F10`), refresh-rate cycle, wireless/airplane & camera switch status OSD, and quick-launch keys work out of the box (including while locked where appropriate).

---

## Dependencies

Installed automatically by `install.sh`:

| Category | Arch Linux | Fedora 44 / 45 |
| :--- | :--- | :--- |
| **Compositor & Headers** | `hyprland`, `hyprpm`, `hyprland-guiutils` | `hyprland`, `hyprland-devel`, `hyprland-guiutils` *(COPR)* |
| **Desktop Shell** | `quickshell` | `quickshell` *(COPR)* |
| **Wallpaper / Lock / Night Light** | `hyprpaper`, `hyprlock`, `hyprsunset` | `hyprpaper`, `hyprlock`, `hyprsunset` *(COPR)* |
| **Native App Toolkit (Rust)** | `rust`, `gtk4`, `libadwaita`, `vte4`, `python`, `python-gobject`, `python-cairo` | `cargo`, `rustc`, `gtk4-devel`, `libadwaita-devel`, `vte291-gtk4-devel`, `cairo-devel`, `glib2-devel`, `gdk-pixbuf2-devel`, `python3`, `python3-gobject`, `python3-cairo` |
| **Fallback Terminal & Files** | `kitty`, `thunar` | `kitty`, `Thunar` |
| **Screenshots & Clipboard** | `grim`, `wl-clipboard`, `cliphist`, `imagemagick`, `libnotify` | `grim`, `wl-clipboard`, `cliphist`, `ImageMagick`, `libnotify` |
| **Audio & Media** | `pipewire`, `pipewire-pulse`, `wireplumber`, `playerctl` | `pipewire`, `pipewire-pulseaudio`, `wireplumber`, `playerctl` |
| **Network & Bluetooth** | `networkmanager`, `wpa_supplicant`, `bluez`, `bluez-utils`, `linux-firmware` | `NetworkManager`, `NetworkManager-wifi`, `NetworkManager-ppp`, `wpa_supplicant`, `bluez`, `linux-firmware` |
| **Power & Brightness** | `upower`, `power-profiles-daemon`, `brightnessctl` | `upower`, `power-profiles-daemon` *(or `tuned-ppd`)*, `brightnessctl` |
| **Input Method & Fonts** | `fcitx5`, `fcitx5-configtool`, `inter-font`, `ttf-jetbrains-mono-nerd`, `noto-fonts-cjk`, `noto-fonts-emoji` | `fcitx5`, `fcitx5-configtool`, `rsms-inter-fonts`, `jetbrains-mono-fonts`, `google-noto-sans-cjk-fonts`, `google-noto-color-emoji-fonts`, `default-fonts-core-emoji` |
| **Utilities, PAM & Portal** | `jq`, `curl`, `pam`, `xdg-desktop-portal-hyprland` | `jq`, `curl`, `dbus-tools`, `dnf5-plugins`/`dnf-plugins-core`, `pam`, `xdg-desktop-portal-hyprland` *(COPR)* |
| **Plugin Build Toolchain** | `cmake`, `ninja`, `meson`, `cpio`, `pkgconf`, `git`, `gcc`, `make`, `pixman`, `libdrm`, `pango`, `libinput`, `systemd-libs`, `wayland`, `libxkbcommon` | `cmake`, `ninja-build`, `meson`, `cpio`, `pkgconf-pkg-config`, `git`, `gcc-c++`, `make`, `pixman-devel`, `libdrm-devel`, `pango-devel`, `libinput-devel`, `systemd-devel`, `wayland-devel`, `libxkbcommon-devel` |
| **Optional** | `keyd`, `vicinae-bin` (AUR), `snipaste` | *(not packaged)* |

---

## Post-Install & Verification

1. **Log out and back in** so Hyprland loads `hyprland.lua`, `clarity-wm.so`, and the full Wayland + input-method environment cleanly.
2. **Set a wallpaper**: place images in `~/.config/hypr/wallpapers/` and pick one in **Settings → Wallpaper**, or run `./install.sh --skip-deps --wallpaper /path/to/image.png`.
3. **Configure input methods**: `fcitx5` starts automatically; configure personal IME tables/hotkeys with `fcitx5-configtool`.
4. **Verify health**:

```bash
qs -c clarity-shell ipc call core ping   # -> pong
hyprctl clarity ping                     # -> clarity-wm 0.4.0-alpha
./tests/check.sh                         # -> All checks passed.
```

---

## Repository Layout

```text
.
├── install.sh                         # Arch & Fedora one-click installer
├── hyprpm.toml                        # hyprpm manifest for clarity-wm
├── apps/
│   ├── Cargo.toml / Cargo.lock        # Rust workspace (clarity-common + 5 native apps)
│   ├── clarity-common/                # Shared env, theme, UI, subprocess & formatting crate
│   ├── clarity-files/                 # Native Wayland CSD file manager (FileManager1)
│   ├── clarity-monitor/               # Native Wayland CSD task & resource manager
│   ├── clarity-network/               # Native Wayland CSD network connection manager
│   ├── clarity-settings/              # Native Wayland CSD 17-page Settings app
│   └── clarity-term/                  # Native Wayland CSD VTE terminal
├── plugins/clarity-wm/                # Unified C++ Hyprland WM plugin (0.4.0-alpha)
├── scripts/clarity-wm-ensure.sh       # Self-healing ABI check, rebuild & loader
├── hypr/
│   ├── hyprland.lua                   # Hyprland 0.57+ native Lua configuration
│   ├── hyprlock.conf                  # Fallback hyprlock configuration
│   └── scripts/touchpad-toggle.sh     # Model-independent touchpad toggle
├── quickshell/                        # Complete Clarity Shell QML desktop tree
├── keyd/                              # Optional keyd macOS editing rules (Arch only)
├── system/                            # Lenovo udev rule + systemd/pacman rebuild hooks
├── tests/check.sh                     # Version, syntax, shellcheck & installer unit tests
└── .github/workflows/clarity-wm-ci.yml# CI build & validation workflow
```

---

## Notes & Known Limitations

- **Fedora third-party COPR**: Fedora support relies on `pm4rcin/Hyprland` until official Fedora repositories ship Hyprland `>= 0.57.0` and Quickshell `>= 0.3.2`.
- **Hyprland upgrades**: `clarity-wm` automatically rebuilds against new Hyprland headers at session start (`clarity-wm-ensure.sh`), via `systemd --user` `clarity-wm-rebuild.path`, and via `/etc/pacman.d/hooks/clarity-wm-rebuild.hook` on Arch. Manual force-rebuild: `~/.local/bin/clarity-wm-ensure.sh --force`.
- **Network / Bluetooth permissions**: Adapter edits and Bluetooth toggles try `nmcli`/`rfkill` directly via Polkit/`uaccess` first; rerun with `--with-nmcli-sudo` only if your session denies unprivileged changes.
- **`keyd` support**: `--with-keyd` is Arch-only because `keyd` is not in Fedora's official repositories.

---

## License

MIT — see [LICENSE](LICENSE).
