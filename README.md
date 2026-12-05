# Clarity Shell v4.3

A Windows-style single taskbar combined with macOS-like visuals and shortcuts,
running as a [Quickshell](https://quickshell.org/) desktop shell on
[Hyprland](https://hyprland.org/).

Clarity replaces waybar, swaync, hypridle, nm-applet, blueman and the old
tiling workflow with one QML process and a click-to-focus floating window
manager (overlapping floating windows raise in Z-order on click): a
workspace-isolated Windows-style dock (click an app to launch, focus,
minimize or restore windows on the active workspace, with hover previews and
minimize slots), a Spotlight launcher, a Control Center with session logout, a
full Settings window, notification center, tray overflow, clipboard history,
screenshot overlay, lock screen and a NetworkManager/iwd/PPPoE editor.

## Supported systems

| | Status |
|---|---|
| Arch Linux | **Runtime-tested** with Hyprland **0.57.2**, Quickshell **0.3.2**, Qt **6.12.1** |
| Fedora 44/45 | **Runtime-tested in a Fedora 45 QEMU VM** (installer and shell; virtual Wi-Fi/Bluetooth, no physical radios): Hyprland **0.57.2** and Quickshell **0.3.2** from the [`pm4rcin/Hyprland`](https://copr.fedorainfracloud.org/coprs/pm4rcin/Hyprland/) COPR, Qt **6.11.2** |

Only Arch Linux (and Arch-based distributions with `pacman`) and Fedora are
supported by the installer. Other distributions are rejected.

**Version floor:** Hyprland **≥ 0.57** (the config is native Lua) and
Quickshell **≥ 0.3.2**. Fedora's official `quickshell` is a 0.2.1 git snapshot
and is too old; the installer enables the COPR above on purpose. Enabling a
third-party COPR is a trust decision — review it before running the installer
unattended.

## One-click install

```bash
git clone https://github.com/xthintain/clarity-shell.git
cd clarity-shell

# optional: see exactly what would happen
./install.sh --dry-run

# install (asks for confirmation, then uses sudo for packages/services)
./install.sh
```

The installer:

1. Checks the distribution, architecture, disk space, required tools and sudo,
   then probes Chinese package mirrors (TUNA, USTC, Aliyun, Huawei Cloud, BFSU)
   and uses the first reachable one.
2. Installs dependencies with `pacman` or `dnf` (enabling the Fedora COPR). On
   Fedora it first installs the matching plugin package (`dnf5-plugins` on
   DNF5, `dnf-plugins-core` on DNF4). If a Chinese mirror fails mid-install,
   it retries with the system repository configuration.
3. Verifies Hyprland ≥ 0.57 and Quickshell ≥ 0.3.2, and checks that all
   required Quickshell QML modules exist.
4. Backs up existing configs, moves an old `hyprland.conf` aside (Hyprland
   prefers it over `hyprland.lua`), and deploys `~/.config/hypr` and
   `~/.config/quickshell/clarity-shell`.
5. Builds `clarity-wm.so` (native in-place `CWindow::setHidden` minimize,
   resizable geometry maximize, and `hyprctl clarity` IPC) against the installed
   Hyprland headers and installs it to `~/.local/lib/clarity-wm.so`.
6. Enables NetworkManager, Bluetooth, UPower, power-profiles-daemon, PipeWire
   and WirePlumber; retires conflicting notification bars/daemons.
7. Optionally sets up hyprbars via `hyprpm` (kitty title bar). This requires
   running the installer from inside a live Hyprland session; otherwise it is
   skipped with a warning.
8. Generates `hyprpaper.conf` for the current monitors when a wallpaper is
   available, then reloads/starts the shell.

### Options

```text
--dry-run            Print planned actions; change nothing
--yes, -y            Do not ask for confirmation
--skip-deps          Packages already installed
--user-only          Deploy configs + build the user plugin only (skips
                     packages, services, udev, keyd, hyprbars, sudoers and
                     restarting a running shell)
--skip-version-check Bypass the Hyprland/Quickshell version gate
--mirror auto|cn|official
                     Package mirror: auto (default; Chinese mirrors first,
                     official fallback), cn (same probe and official fallback,
                     with a warning when no Chinese mirror answers), or
                     official (system repositories only)
--cmd-key SUPER|ALT  Primary modifier (default SUPER; ALT for PC keyboards)
--wallpaper PATH     Absolute wallpaper path (else existing config or first
                     image in ~/.config/hypr/wallpapers)
--with-keyd          Optional keyd text-navigation configs (Arch only;
                     [alt] word-jump conflicts with --cmd-key ALT)
--with-nmcli-sudo    Narrowed ALL=(root) NOPASSWD sudoers fallback for
                     nmcli/rfkill if Polkit/uaccess denies network or
                     Bluetooth changes
--no-hyprbars        Skip the optional hyprpm/hyprbars plugin
```

### Package mirrors

`--mirror auto` (the default) probes Tsinghua TUNA, USTC, Aliyun, Huawei Cloud
and BFSU for the current distribution and uses the first reachable mirror for
`pacman`/`dnf`. If that mirror fails during the install, the installer retries
with the system repository configuration, so the official mirrors are always
the fallback. On Arch derivatives whose mirrorlist does not point to upstream
Arch repositories (such as Manjaro or Garuda), the installer keeps the system
repositories instead of substituting upstream Arch mirrors.

Mirror configuration is temporary: Arch uses a generated `pacman.conf` and
mirrorlist under `/tmp`, and Fedora uses a generated `dnf.conf`/`reposdir`
under `/tmp` (rewriting only the primary repository section and leaving
debuginfo/source sections untouched). The system files (`/etc/pacman.conf`,
`/etc/pacman.d/mirrorlist`, `/etc/yum.repos.d`) are not modified. Fedora
44/45 ships its vendor repository files under `/usr/share/dnf5/repos.d`;
the installer reads both that directory and `/etc/yum.repos.d`.

Two sources have no Chinese mirror and stay official: the
`pm4rcin/Hyprland` COPR (Hyprland, Quickshell and
`xdg-desktop-portal-hyprland`) and the GitHub repository that `hyprpm` clones
for hyprbars. `--mirror official` disables the Chinese probe entirely;
`--mirror cn` probes Chinese mirrors the same way as `auto` and falls back to
the system repositories with a warning if no Chinese mirror answers.

## Dependencies

The installer installs everything below. The table is also the compatibility
reference if you prefer to install packages yourself.

| Purpose | Arch Linux | Fedora |
|---|---|---|
| Compositor + plugin headers | `hyprland`, `hyprpm` | `hyprland`, `hyprland-devel` (COPR) |
| Hyprland GUI dialogs | `hyprland-guiutils` | `hyprland-guiutils` (COPR) |
| Shell | `quickshell` | `quickshell` (COPR) |
| Wallpaper / lock / night light | `hyprpaper`, `hyprlock`, `hyprsunset` | same (COPR) |
| Terminal / file manager | `kitty`, `thunar` | `kitty`, `Thunar` |
| Screenshots | `grim`, `wl-clipboard`, `imagemagick`, `libnotify` | `grim`, `wl-clipboard`, `ImageMagick`, `libnotify` |
| Clipboard history | `cliphist`, `wl-clipboard` | `cliphist`, `wl-clipboard` |
| Audio | `pipewire`, `pipewire-pulse`, `wireplumber` | `pipewire`, `pipewire-pulseaudio`, `wireplumber` |
| Network / Bluetooth / PPPoE | `networkmanager`, `wpa_supplicant`, `bluez`, `bluez-utils`, `linux-firmware` | `NetworkManager`, `NetworkManager-wifi`, `NetworkManager-ppp`, `wpa_supplicant`, `linux-firmware`, `bluez` |
| JSON / D-Bus / installer helpers | `jq`, `curl` (`dbus` in base) | `jq`, `curl`, `dbus-tools` |
| Enable the Fedora COPR | — | `dnf5-plugins` (DNF5) or `dnf-plugins-core` (DNF4) |
| Power / brightness | `upower`, `power-profiles-daemon`, `brightnessctl` | same (`tuned-ppd` also supported via D-Bus) |
| Input method | `fcitx5`, `fcitx5-configtool` | same |
| Fonts | `inter-font`, `ttf-jetbrains-mono-nerd`, `noto-fonts-cjk` | `rsms-inter-fonts`, `jetbrains-mono-fonts`, `google-noto-sans-cjk-fonts` |
| PAM (lock screen) | `pam` | `pam` |
| Portal | `xdg-desktop-portal-hyprland` | `xdg-desktop-portal-hyprland` (COPR) |
| Plugin build | `cmake`, `ninja`, `meson`, `cpio`, `pkgconf`, `git`, `gcc`, `make`, `pixman`, `libdrm`, `pango`, `libinput`, `systemd-libs`, `wayland`, `libxkbcommon` | `cmake`, `ninja-build`, `meson`, `cpio`, `pkgconf-pkg-config`, `git`, `gcc-c++`, `make`, `pixman-devel`, `libdrm-devel`, `pango-devel`, `libinput-devel`, `systemd-devel`, `wayland-devel`, `libxkbcommon-devel` |
| Optional | `keyd`, `vicinae-bin` (AUR), `snipaste` | not packaged |

`vicinae` is only the fallback for <kbd>⌘⇧Space</kbd>; the main launcher
(<kbd>⌘Space</kbd>) is built in. `snipaste-clipboard.service` is optional and
started only if present.

## After installation

- **Log out and back in.** The Lua config, `hyprpm` plugins and the
  `clarity-wm` plugin load at compositor start. A `hyprctl reload` picks
  up most config changes but does not re-run the autostart block. If you ran
  with `--user-only`, restart any running `quickshell` instance so it picks up
  the new QML directory.
- **Wallpaper:** put an image in `~/.config/hypr/wallpapers/` and pick it in
  **Settings → Wallpaper**, or rerun with `--wallpaper /path/image.png`. No
  image is bundled.
- **Input method:** `fcitx5` is started, but its keyboard layout/hotkey
  configuration is personal and is **not** in this repository. Configure it
  with `fcitx5-configtool`.
- **Network editing & Bluetooth:** the Settings adapter/PPPoE pages and
  Bluetooth toggle call `nmcli`/`rfkill` directly first (working out of the
  box on local desktop sessions via Polkit and systemd `uaccess` ACLs) and
  only fall back to `sudo -n` if permission is denied. If editing IP/DNS or
  unblocking Bluetooth fails in your session, rerun the installer with
  `--with-nmcli-sudo` (adds a narrowed `ALL=(root) NOPASSWD` rule limited to
  those two binaries).
- **Hyprland upgrades:** `clarity-wm` automatically follows Hyprland updates
  via `~/.local/bin/clarity-wm-ensure.sh` (runs at session start and via
  `systemd --user` `clarity-wm-rebuild.path` / Arch pacman hook) as well as
  root `hyprpm.toml` (`hyprpm add https://github.com/xthintain/clarity-shell`).
  You can also rebuild manually with `~/.local/bin/clarity-wm-ensure.sh --force`.

Verify the shell:

```bash
qs -c clarity-shell ipc call core ping     # -> pong
```

## Shortcuts

`cmd` is <kbd>Super</kbd> by default; pass `--cmd-key ALT` for a PC keyboard.

| Shortcut | Action |
|---|---|
| `cmd + Space` | Clarity launcher |
| `cmd + Shift + Space` | Vicinae (optional fallback launcher) |
| `cmd + Return` | kitty |
| `cmd + E` | Clarity Finder |
| `cmd + ,` | Settings |
| `cmd + N` | notification history center |
| `cmd + Q` | close window |
| `cmd + M` / `cmd + Shift + M` | minimize / restore last minimized window on active workspace |
| `ctrl + cmd + F` | maximize keeping the dock |
| `ctrl + cmd + Shift + F` | true fullscreen |
| `cmd + Option + ←/→/↑/↓` | Aero Snap (left / right / maximize / restore) |
| `cmd + Tab` / `cmd + Shift + Tab` | workspace-isolated window switcher (next / prev) |
| `cmd + 1…4`, `ctrl + ←/→` | workspaces |
| `cmd + Shift + 3` | screenshot to clipboard |
| `cmd + Shift + 4` | region screenshot overlay |
| `cmd + Shift + V` | clipboard history |
| `ctrl + cmd + Q` | Clarity lock screen |
| `ctrl + cmd + Shift + Q` | hyprlock fallback |
| `Ctrl + Alt + Delete` | log out to SDDM |

The Control Center’s bottom **Log Out** button uses the same IPC action as
`Ctrl + Alt + Delete`.

`cmd+C/V/X/Z/A/S/F/T/W` are translated to Ctrl/Shift for terminal-safe editing.
A single Shift tap toggles the fcitx5 input method (configured in fcitx5, not
in this repo).

## Repository layout

```text
install.sh                         Arch/Fedora installer
hyprpm.toml                        hyprpm manifest for clarity-wm
plugins/clarity-wm/                unified native WM plugin (floating, titlebars, Aero Snap, XWayland drag, IPC)
scripts/clarity-wm-ensure.sh       self-healing builder & loader for Hyprland upgrades
hypr/hyprland.lua                  Hyprland 0.57+ Lua configuration
hypr/hyprlock.conf                 hyprlock fallback lockscreen
hypr/scripts/touchpad-toggle.sh    model-independent touchpad toggle (Fn+F8)
quickshell/                        the entire Clarity Shell QML tree
keyd/                              optional keyd configs (Arch only)
system/                            udev rule + systemd/pacman auto-rebuild hooks
tests/check.sh                     static/runtime dependency checks
```

## Notes and known limits

- Fedora support depends on the third-party `pm4rcin/Hyprland` COPR because
  Fedora's official repositories do not ship Hyprland, and their Quickshell is
  older than 0.3.2. Package names, versions (Hyprland 0.57.2, Quickshell 0.3.2,
  hyprpm in the main package, headers in `hyprland-devel`) and build
  dependencies were checked against the COPR metadata; the Fedora path was
  exercised in a Fedora 45 QEMU VM (installer, Hyprland and Clarity Shell).
  Wi-Fi and Bluetooth were tested with `virt_wifi` and `btvirt` virtual
  adapters, not physical radios.
- `keyd` is not packaged in Fedora; the `--with-keyd` option is Arch-only.
- `clarity-wm` includes a built-in native titlebar decoration (`CClarityTitlebar`)
  for non-CSD windows (`kitty`, `foot`, `Alacritty`, `ghostty`), replacing the
  external `hyprbars` dependency.
- The lock screen uses Quickshell's PAM module; PAM is standard on both
  distributions, but only Arch has been exercised on this hardware.
- The theme is opinionated about fonts (`Inter`, `JetBrains Mono`, Noto CJK)
  and colours (dark/light/warm Liquid Obsidian palettes in `Theme.qml`).

## License

MIT — see [LICENSE](LICENSE).
