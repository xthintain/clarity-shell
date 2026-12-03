# Clarity Shell v4.3

A Windows-style single taskbar combined with macOS-like visuals and shortcuts,
running as a [Quickshell](https://quickshell.org/) desktop shell on
[Hyprland](https://hyprland.org/).

Clarity replaces waybar, swaync, hypridle, nm-applet, blueman and the old
tiling workflow with one QML process: a floating dock with hover previews and
minimize slots, a Spotlight launcher, a Control Center with session logout, a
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
5. Builds `clarity-minimize.so` against the installed Hyprland headers and
   installs it to `~/.local/lib/clarity-minimize.so`.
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
--user-only          Deploy configs + build the plugin only
--skip-version-check Bypass the Hyprland/Quickshell version gate
--mirror auto|cn|official
                     Package mirror: auto (default; Chinese mirrors first,
                     official fallback), cn (same, with a warning when no
                     Chinese mirror answers), or official (system repositories
                     only)
--cmd-key SUPER|ALT  Primary modifier (default SUPER; ALT for PC keyboards)
--wallpaper PATH     Absolute wallpaper path (else first image in
                     ~/.config/hypr/wallpapers)
--with-keyd          Optional keyd text-navigation configs (Arch only)
--with-nmcli-sudo    NOPASSWD sudoers rule for nmcli/rfkill, so the
                     Settings network editor can save profiles
--no-hyprbars        Skip the optional hyprpm/hyprbars plugin
```

### Package mirrors

`--mirror auto` (the default) probes Tsinghua TUNA, USTC, Aliyun, Huawei Cloud
and BFSU for the current distribution and uses the first reachable mirror for
`pacman`/`dnf`. If that mirror fails during the install, the installer retries
with the system repository configuration, so the official mirrors are always
the fallback.

Mirror configuration is temporary: Arch uses a generated `pacman.conf` and
mirrorlist under `/tmp`, and Fedora uses a generated `dnf.conf`/`reposdir`
under `/tmp`. The system files (`/etc/pacman.conf`,
`/etc/pacman.d/mirrorlist`, `/etc/yum.repos.d`) are not modified. Fedora
44/45 ships its vendor repository files under `/usr/share/dnf5/repos.d`;
the installer reads both that directory and `/etc/yum.repos.d`.

Two sources have no Chinese mirror and stay official: the
`pm4rcin/Hyprland` COPR (Hyprland, Quickshell and
`xdg-desktop-portal-hyprland`) and the GitHub repository that `hyprpm` clones
for hyprbars. `--mirror official` disables the Chinese probe entirely;
`--mirror cn` behaves like `auto` but emits an explicit warning if no Chinese
mirror answers.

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
| Network / Bluetooth | `networkmanager`, `wpa_supplicant`, `bluez`, `bluez-utils`, `linux-firmware` | `NetworkManager`, `NetworkManager-wifi`, `wpa_supplicant`, `linux-firmware`, `bluez` |
| Installer / mirror probe | `curl` | `curl` |
| Enable the Fedora COPR | — | `dnf5-plugins` (DNF5) or `dnf-plugins-core` (DNF4) |
| Power / brightness | `upower`, `power-profiles-daemon`, `brightnessctl` | same |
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
  `clarity-minimize` plugin load at compositor start. A `hyprctl reload` picks
  up most config changes but does not re-run the autostart block.
- **Wallpaper:** put an image in `~/.config/hypr/wallpapers/` and pick it in
  **Settings → Wallpaper**, or rerun with `--wallpaper /path/image.png`. No
  image is bundled.
- **Input method:** `fcitx5` is started, but its keyboard layout/hotkey
  configuration is personal and is **not** in this repository. Configure it
  with `fcitx5-configtool`.
- **Network editing:** the Settings adapter/PPPoE pages write with
  `sudo -n nmcli` and toggle Bluetooth with `sudo -n rfkill`. Either run the
  installer with `--with-nmcli-sudo` (adds a rule limited to those two
  binaries), or use a polkit authentication agent. Reads and the Wi-Fi panel
  work without this.
- **Hyprland upgrades:** rebuild the plugin (`make -C
  hypr/clarity-minimize-plugin && install -Dm755
  hypr/clarity-minimize-plugin/clarity-minimize.so
  ~/.local/lib/clarity-minimize.so`) after a Hyprland upgrade. The plugin
  refuses to load on an API-hash mismatch instead of crashing.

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
| `cmd + Q` | close window |
| `cmd + M` / `cmd + Shift + M` | minimize / restore (`special:minimized`) |
| `ctrl + cmd + F` | maximize keeping the dock |
| `ctrl + cmd + Shift + F` | true fullscreen |
| `cmd + Tab` | window switcher |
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
hypr/hyprland.lua                  Hyprland 0.57 Lua configuration
hypr/hyprlock.conf                 hyprlock fallback lockscreen
hypr/scripts/touchpad-toggle.sh    model-independent touchpad toggle (Fn+F8)
hypr/clarity-minimize-plugin/      CSD minimize → special:minimized plugin
quickshell/                        the entire Clarity Shell QML tree
keyd/                              optional keyd configs (Arch only)
system/99-ideapad-keyboard.rules   optional Lenovo Fn-key udev rule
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
- hyprbars is built by `hyprpm` from the upstream `hyprland-plugins`
  repository. If that step fails, the shell still works; only kitty's custom
  title bar is missing.
- The lock screen uses Quickshell's PAM module; PAM is standard on both
  distributions, but only Arch has been exercised on this hardware.
- The theme is opinionated about fonts (`Inter`, `JetBrains Mono`, Noto CJK)
  and colours (dark/light/warm Liquid Obsidian palettes in `Theme.qml`).

## License

MIT — see [LICENSE](LICENSE).
