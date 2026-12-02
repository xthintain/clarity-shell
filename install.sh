#!/usr/bin/env bash
# =============================================================================
# Clarity Shell v4.3 — one-click installer for Arch Linux and Fedora
#
# Supported:
#   - Arch Linux (and Arch-based distributions with pacman)
#   - Fedora 44/45 (Hyprland + Quickshell from the pm4rcin/Hyprland COPR)
#
# Requirements: Hyprland >= 0.57, Quickshell >= 0.3.2.
# The Hyprland configuration is Lua (hyprland.lua); the old hyprlang file is
# not installed and an existing ~/.config/hypr/hyprland.conf is moved aside.
# =============================================================================
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
DRY_RUN=false
ASSUME_YES=false
SKIP_DEPS=false
SKIP_VERSION_CHECK=false
USER_ONLY=false
WITH_KEYD=false
WITH_HYPRBARS=true
WITH_NMCLI_SUDO=false
CMD_KEY="SUPER"
WALLPAPER=""
TS="$(date +%Y%m%d_%H%M%S)"

HYPR_MIN="0.57.0"
QS_MIN="0.3.2"

log()  { printf '\033[1;34m[Clarity]\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33m[Clarity]\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[1;31m[Clarity]\033[0m %s\n' "$*" >&2; exit 1; }

usage() {
    cat <<'EOF'
Usage: ./install.sh [OPTIONS]

Options:
  --dry-run              Print planned actions; change nothing.
  --yes, -y              Do not ask for confirmation.
  --skip-deps            Do not install packages (dependencies must already exist).
  --user-only            Deploy configs and build the user plugin only; do not
                         touch packages, services, udev, keyd or hyprbars.
  --skip-version-check   Do not require Hyprland >= 0.57 / Quickshell >= 0.3.2.
  --cmd-key SUPER|ALT    Primary modifier (default: SUPER; use ALT on a PC keyboard).
  --wallpaper PATH       Absolute path to a wallpaper image. Defaults to the first
                         image in ~/.config/hypr/wallpapers if one exists.
  --with-keyd            Install optional keyd macOS text-navigation configs
                         (Arch only; not packaged in Fedora).
  --with-nmcli-sudo      Allow the current user to run nmcli/rfkill with
                         NOPASSWD sudo so the network editor can write profiles.
  --no-hyprbars          Skip the optional hyprpm/hyprbars title-bar plugin.
  -h, --help             Show this help.
EOF
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --dry-run) DRY_RUN=true; shift ;;
        --yes|-y) ASSUME_YES=true; shift ;;
        --skip-deps) SKIP_DEPS=true; shift ;;
        --user-only) USER_ONLY=true; SKIP_DEPS=true; shift ;;
        --skip-version-check) SKIP_VERSION_CHECK=true; shift ;;
        --cmd-key) CMD_KEY="${2:-}"; shift 2 ;;
        --wallpaper) WALLPAPER="${2:-}"; shift 2 ;;
        --with-keyd) WITH_KEYD=true; shift ;;
        --with-nmcli-sudo) WITH_NMCLI_SUDO=true; shift ;;
        --no-hyprbars) WITH_HYPRBARS=false; shift ;;
        -h|--help) usage; exit 0 ;;
        *) die "Unknown option: $1 (try --help)" ;;
    esac
done

case "$CMD_KEY" in SUPER|ALT) ;; *) die "--cmd-key must be SUPER or ALT" ;; esac
[[ -n "$WALLPAPER" && "$WALLPAPER" != /* ]] && die "--wallpaper must be an absolute path"

# ---------------------------------------------------------------------------
# helpers
# ---------------------------------------------------------------------------
run() {
    if [[ "$DRY_RUN" == "true" ]]; then
        printf '  [dry-run]'; printf ' %q' "$@"; printf '\n'
    else
        "$@"
    fi
}

try() {
    if [[ "$DRY_RUN" == "true" ]]; then
        run "$@"
    else
        "$@" || warn "Command failed (ignored): $*"
    fi
}

as_root() {
    run sudo "$@"
}

try_root() {
    if [[ "$DRY_RUN" == "true" ]]; then
        run sudo "$@"
    else
        sudo "$@" || warn "Command failed (ignored): sudo $*"
    fi
}

backup_file() {
    local f="$1"
    if [[ -e "$f" ]]; then
        log "Backing up $f -> $f.bak.$TS"
        run mv -f "$f" "$f.bak.$TS"
    fi
}

ver_ge() {
    # ver_ge INSTALLED REQUIRED
    [[ "$(printf '%s\n%s\n' "$2" "$1" | sort -V | head -n1)" == "$2" ]]
}

# ---------------------------------------------------------------------------
# distribution detection
# ---------------------------------------------------------------------------
FAMILY=""
VERSION_ID=""

detect_distro() {
    local osr="${CLARITY_OS_RELEASE:-/etc/os-release}"
    [[ -r "$osr" ]] || die "$osr not found; unsupported system."
    # shellcheck disable=SC1090
    . "$osr"
    VERSION_ID="${VERSION_ID:-}"
    local id="${ID:-}" like=" ${ID_LIKE:-} "

    case "$id" in
        arch) FAMILY=arch ;;
        fedora) FAMILY=fedora ;;
        *)
            case "$like" in
                *" arch "*) FAMILY=arch ;;
                *" fedora "*) FAMILY=fedora ;;
                *) die "Unsupported distribution '${id:-unknown}'. This installer supports Arch Linux and Fedora only." ;;
            esac
            ;;
    esac
    log "Detected ${PRETTY_NAME:-$id} (family: $FAMILY)"
}

# ---------------------------------------------------------------------------
# dependency installation
# ---------------------------------------------------------------------------
arch_packages() {
    local pkgs=(
        hyprland hyprpm hyprpaper hyprlock hyprsunset
        quickshell
        kitty thunar
        grim wl-clipboard cliphist imagemagick libnotify
        jq brightnessctl
        pipewire pipewire-pulse wireplumber
        networkmanager bluez bluez-utils
        upower power-profiles-daemon
        fcitx5 fcitx5-configtool
        inter-font ttf-jetbrains-mono-nerd noto-fonts-cjk
        pam
        cmake ninja meson cpio pkgconf git gcc make
        pixman libdrm pango libinput systemd-libs wayland libxkbcommon
        xdg-desktop-portal-hyprland
    )
    [[ "$WITH_KEYD" == "true" ]] && pkgs+=(keyd)
    printf '%s\n' "${pkgs[@]}"
}

fedora_packages() {
    local pkgs=(
        hyprland hyprland-devel hyprpaper hyprlock hyprsunset
        quickshell
        kitty Thunar
        grim wl-clipboard cliphist ImageMagick libnotify
        jq brightnessctl
        pipewire pipewire-pulseaudio wireplumber
        NetworkManager bluez
        upower power-profiles-daemon
        fcitx5 fcitx5-configtool
        rsms-inter-fonts jetbrains-mono-fonts google-noto-sans-cjk-fonts
        pam
        cmake ninja-build meson cpio pkgconf-pkg-config git gcc-c++ make
        pixman-devel libdrm-devel pango-devel libinput-devel systemd-devel
        wayland-devel libxkbcommon-devel
        xdg-desktop-portal-hyprland
    )
    printf '%s\n' "${pkgs[@]}"
}

install_deps_arch() {
    log "Installing packages with pacman (run 'pacman -Syu' first on a stale system)."
    mapfile -t pkgs < <(arch_packages)
    as_root pacman -S --needed --noconfirm "${pkgs[@]}"
}

install_deps_fedora() {
    (( ${VERSION_ID%%.*} >= 44 )) 2>/dev/null \
        || warn "Fedora $VERSION_ID: the COPR is tested on Fedora 44/45."
    log "Enabling the Hyprland/Quickshell COPR: pm4rcin/Hyprland"
    log "  (third-party repository: https://copr.fedorainfracloud.org/coprs/pm4rcin/Hyprland/)"
    as_root dnf install -y dnf-plugins-core
    as_root dnf copr enable -y pm4rcin/Hyprland
    mapfile -t pkgs < <(fedora_packages)
    log "Installing packages with dnf."
    as_root dnf install -y "${pkgs[@]}"
    # The COPR carries Quickshell 0.3.2; make sure an older official package
    # (0.2.1 snapshot) is actually upgraded.
    try_root dnf upgrade -y quickshell
    if [[ "$WITH_KEYD" == "true" ]]; then
        warn "keyd is not packaged in Fedora; skipping its optional configs."
    fi
}

# ---------------------------------------------------------------------------
# version checks
# ---------------------------------------------------------------------------
check_versions() {
    [[ "$SKIP_VERSION_CHECK" == "true" ]] && { warn "Version check skipped."; return; }

    local hypr_ver qs_ver
    if command -v Hyprland >/dev/null 2>&1; then
        hypr_ver="$(Hyprland --version 2>/dev/null | awk '/^Hyprland /{print $2; exit}')"
    fi
    if command -v qs >/dev/null 2>&1; then
        qs_ver="$(qs --version 2>/dev/null | awk '/^Quickshell /{print $2; exit}')"
    fi

    if [[ -z "${hypr_ver:-}" || -z "${qs_ver:-}" ]]; then
        if [[ "$DRY_RUN" == "true" ]]; then
            warn "Dry-run: Hyprland/Quickshell not installed; would require >= $HYPR_MIN / $QS_MIN."
            return
        fi
        [[ -n "${hypr_ver:-}" ]] || die "Hyprland not found. Install Hyprland >= $HYPR_MIN first."
        die "Quickshell (qs) not found. Install Quickshell >= $QS_MIN first."
    fi

    ver_ge "$hypr_ver" "$HYPR_MIN" \
        || die "Hyprland $hypr_ver is too old; Clarity Shell needs >= $HYPR_MIN (Lua config)."
    ver_ge "$qs_ver" "$QS_MIN" \
        || die "Quickshell $qs_ver is too old; Clarity Shell needs >= $QS_MIN."

    log "Hyprland $hypr_ver, Quickshell $qs_ver — OK."
}

check_qml_modules() {
    local root=""
    for d in /usr/lib/qt6/qml /usr/lib64/qt6/qml; do
        [[ -d "$d/Quickshell" ]] && { root="$d"; break; }
    done
    [[ -n "$root" ]] || { warn "Quickshell QML modules not found under /usr/lib*/qt6/qml."; return; }

    local missing=()
    local m
    for m in Quickshell Quickshell.Io Quickshell.Wayland Quickshell.Hyprland \
             Quickshell.Services.Pam Quickshell.Services.Pipewire \
             Quickshell.Services.UPower Quickshell.Services.Mpris \
             Quickshell.Services.Notifications Quickshell.Services.SystemTray \
             Quickshell.Bluetooth Quickshell.Networking; do
        [[ -e "$root/${m//./\/}" ]] || missing+=("$m")
    done
    if (( ${#missing[@]} > 0 )); then
        warn "Missing Quickshell QML modules: ${missing[*]}"
        warn "Install the full Quickshell package (Fedora: pm4rcin/Hyprland COPR)."
    else
        log "All required Quickshell QML modules are present."
    fi
}

# ---------------------------------------------------------------------------
# optional plugin build
# ---------------------------------------------------------------------------
build_minimize_plugin() {
    local src="$SCRIPT_DIR/hypr/clarity-minimize-plugin"
    local out="$HOME/.local/lib/clarity-minimize.so"

    if ! pkg-config --exists hyprland 2>/dev/null; then
        warn "pkg-config cannot find Hyprland headers; skipping clarity-minimize."
        warn "Arch: install 'hyprland'. Fedora: install 'hyprland-devel'."
        return
    fi
    command -v make >/dev/null 2>&1 || { warn "make not found; skipping clarity-minimize."; return; }

    log "Building clarity-minimize against $(pkg-config --modversion hyprland)."
    if [[ "$DRY_RUN" == "true" ]]; then
        run make -C "$src" clean all
        run install -Dm755 "$src/clarity-minimize.so" "$out"
        return
    fi
    if make -C "$src" clean all; then
        install -Dm755 "$src/clarity-minimize.so" "$out"
        log "Installed $out"
    else
        warn "clarity-minimize failed to build; CSD minimize buttons stay unavailable."
        warn "⌘M, the dock menu and hyprbars still minimize normally."
    fi
}

# ---------------------------------------------------------------------------
# configuration deployment
# ---------------------------------------------------------------------------
HYPR_DIR="$HOME/.config/hypr"
QS_DIR="$HOME/.config/quickshell/clarity-shell"

deploy_hypr() {
    log "Deploying Hyprland configuration to $HYPR_DIR"
    run mkdir -p "$HYPR_DIR/scripts"

    # Hyprland prefers hyprland.conf when both files exist. Move an old
    # hyprlang config aside so the Lua config is the active one.
    if [[ -f "$HYPR_DIR/hyprland.conf" ]]; then
        backup_file "$HYPR_DIR/hyprland.conf"
    fi
    backup_file "$HYPR_DIR/hyprland.lua"
    backup_file "$HYPR_DIR/hyprlock.conf"
    backup_file "$HYPR_DIR/hyprpaper.conf"

    if [[ "$DRY_RUN" == "true" ]]; then
        printf '  [dry-run] sed ... %s > %s\n' "$SCRIPT_DIR/hypr/hyprland.lua" "$HYPR_DIR/hyprland.lua"
    else
        sed "s/^local cmd      = \"SUPER\"/local cmd      = \"$CMD_KEY\"/" \
            "$SCRIPT_DIR/hypr/hyprland.lua" > "$HYPR_DIR/hyprland.lua"
        grep -q "local cmd      = \"$CMD_KEY\"" "$HYPR_DIR/hyprland.lua" \
            || warn "Could not set --cmd-key $CMD_KEY in hyprland.lua; keeping SUPER."
    fi

    run cp -f "$SCRIPT_DIR/hypr/hyprlock.conf" "$HYPR_DIR/hyprlock.conf"
    run cp -f "$SCRIPT_DIR/hypr/scripts/touchpad-toggle.sh" "$HYPR_DIR/scripts/touchpad-toggle.sh"
    run chmod 755 "$HYPR_DIR/scripts/touchpad-toggle.sh"

    deploy_wallpaper
}

deploy_wallpaper() {
    local wall_dir="$HYPR_DIR/wallpapers"
    local conf="$HYPR_DIR/hyprpaper.conf"
    local wall="$WALLPAPER"

    run mkdir -p "$wall_dir"

    if [[ -z "$wall" && "$DRY_RUN" != "true" ]]; then
        # Keep the wallpaper already configured (the original was moved to
        # .bak.$TS by deploy_hypr before this runs).
        local f cand
        for f in "$conf" "$conf.bak.$TS"; do
            [[ -f "$f" ]] || continue
            cand="$(sed -n 's/^[[:space:]]*path[[:space:]]*=[[:space:]]*//p' "$f" | head -n1)"
            if [[ -n "$cand" && -f "$cand" ]]; then
                wall="$cand"
                break
            fi
        done
    fi
    if [[ -z "$wall" && "$DRY_RUN" != "true" ]]; then
        wall="$(find "$wall_dir" -maxdepth 1 -type f \
            \( -iname '*.png' -o -iname '*.jpg' -o -iname '*.jpeg' -o -iname '*.webp' \) \
            2>/dev/null | sort | head -n1 || true)"
    fi

    local monitors=()
    if command -v hyprctl >/dev/null 2>&1 && [[ -n "${WAYLAND_DISPLAY:-}" ]]; then
        mapfile -t monitors < <(hyprctl monitors -j 2>/dev/null | jq -r '.[].name' 2>/dev/null || true)
    fi

    if [[ "$DRY_RUN" == "true" ]]; then
        printf '  [dry-run] write %s (wallpaper: %s, monitors: %s)\n' \
            "$conf" "${wall:-none}" "${monitors[*]:-none}"
        return
    fi

    {
        echo "# Generated by Clarity Shell install.sh"
        echo "# Edit here, or pick a wallpaper in Settings (writes via hyprctl)."
        echo "splash = false"
        echo "ipc = on"
        if [[ -n "$wall" && ${#monitors[@]} -gt 0 ]]; then
            local m
            for m in "${monitors[@]}"; do
                printf '\nwallpaper {\n    monitor = %s\n    path = %s\n    fit_mode = cover\n}\n' "$m" "$wall"
            done
        fi
    } > "$conf"

    if [[ -z "$wall" ]]; then
        warn "No wallpaper found. Put an image in $wall_dir and pick it in Settings."
    elif (( ${#monitors[@]} == 0 )); then
        warn "No running Hyprland monitor list; set the wallpaper after login in Settings."
    fi
}

deploy_quickshell() {
    log "Deploying Quickshell configuration to $QS_DIR"
    if [[ -e "$QS_DIR" ]]; then
        log "Backing up existing $QS_DIR -> $QS_DIR.bak.$TS"
        run mv -f "$QS_DIR" "$QS_DIR.bak.$TS"
    fi
    run mkdir -p "$QS_DIR"
    run cp -a "$SCRIPT_DIR/quickshell/." "$QS_DIR/"
}

deploy_keyd() {
    [[ "$WITH_KEYD" == "true" ]] || return 0
    [[ "$FAMILY" == "fedora" ]] && { warn "Skipping keyd on Fedora (not packaged)."; return 0; }

    log "Installing optional keyd configs."
    as_root mkdir -p /etc/keyd
    as_root cp -f "$SCRIPT_DIR/keyd/default.conf" /etc/keyd/default.conf
    run mkdir -p "$HOME/.config/keyd"
    run cp -f "$SCRIPT_DIR/keyd/app.conf" "$HOME/.config/keyd/app.conf"
    try_root systemctl enable --now keyd
}

configure_nmcli_sudo() {
    [[ "$WITH_NMCLI_SUDO" == "true" ]] || return 0
    local user nmcli rfkill cmds tmp visudo_bin
    user="$(id -un)"
    nmcli="$(command -v nmcli || echo /usr/bin/nmcli)"
    rfkill="$(command -v rfkill || true)"
    if [[ -z "$rfkill" ]]; then
        for p in /usr/sbin/rfkill /sbin/rfkill /usr/bin/rfkill; do
            [[ -x "$p" ]] && { rfkill="$p"; break; }
        done
    fi
    visudo_bin="$(command -v visudo || true)"
    if [[ -z "$visudo_bin" ]]; then
        for p in /usr/sbin/visudo /sbin/visudo /usr/bin/visudo; do
            [[ -x "$p" ]] && { visudo_bin="$p"; break; }
        done
    fi
    cmds="$nmcli"
    [[ -n "$rfkill" ]] && cmds="$cmds, $rfkill"

    if [[ "$DRY_RUN" == "true" ]]; then
        log "Would write /etc/sudoers.d/clarity-nmcli: $user ALL=(ALL) NOPASSWD: $cmds"
        return 0
    fi
    [[ -n "$visudo_bin" ]] || { warn "visudo not found; skipping nmcli sudoers rule."; return 0; }

    tmp="$(mktemp)"
    printf '%s ALL=(ALL) NOPASSWD: %s\n' "$user" "$cmds" > "$tmp"
    if "$visudo_bin" -cf "$tmp" >/dev/null 2>&1; then
        as_root install -m 440 "$tmp" /etc/sudoers.d/clarity-nmcli
        log "Installed /etc/sudoers.d/clarity-nmcli (nmcli/rfkill only)."
    else
        warn "Generated sudoers rule failed validation; not installed."
    fi
    rm -f "$tmp"
}

deploy_udev_rule() {
    # The rule only matches a device named "Ideapad extra buttons", so it is
    # harmless elsewhere. Install it on Lenovo machines for Fn+F8.
    if ! grep -qi 'lenovo' /sys/class/dmi/id/sys_vendor 2>/dev/null; then
        return 0
    fi
    log "Installing the Lenovo Ideapad keyboard udev rule."
    as_root cp -f "$SCRIPT_DIR/system/99-ideapad-keyboard.rules" /etc/udev/rules.d/99-ideapad-keyboard.rules
    try_root udevadm control --reload-rules
}

# ---------------------------------------------------------------------------
# services and legacy conflict cleanup
# ---------------------------------------------------------------------------
enable_services() {
    local u
    for u in NetworkManager bluetooth upower power-profiles-daemon; do
        if systemctl list-unit-files "$u.service" >/dev/null 2>&1; then
            try_root systemctl enable --now "$u.service"
        fi
    done
    for u in pipewire pipewire-pulse wireplumber; do
        if systemctl --user list-unit-files "$u.service" >/dev/null 2>&1; then
            try systemctl --user enable --now "$u.service"
        fi
    done
}

retire_legacy_services() {
    # Clarity owns notifications, the tray, the idle policy and the lock
    # screen. A second owner of org.freedesktop.Notifications sends toasts to
    # the wrong place; a live bar/idle daemon fights the QML shell.
    local legacy=(swaync waybar hypridle nm-applet blueman-applet blueman-tray dunst mako)
    local name pid
    for name in "${legacy[@]}"; do
        pid="$(pgrep -x "$name" 2>/dev/null | tr '\n' ' ' || true)"
        if [[ -n "$pid" ]]; then
            log "Stopping legacy ${name} (pid ${pid% }); Clarity provides this now."
            run pkill -x "$name" || true
        fi
    done

    local entry
    for entry in "${legacy[@]}"; do
        if [[ -f "$HOME/.config/autostart/${entry}.desktop" ]]; then
            log "Disabling autostart for ${entry}"
            run mv "$HOME/.config/autostart/${entry}.desktop" \
                "$HOME/.config/autostart/${entry}.desktop.clarity-disabled"
        fi
    done

    local unit
    for unit in waybar.service hypridle.service swaync.service dunst.service mako.service; do
        if systemctl --user is-enabled "$unit" >/dev/null 2>&1; then
            log "Disabling user unit ${unit}"
            try systemctl --user disable --now "$unit"
        fi
    done
}

# ---------------------------------------------------------------------------
# optional hyprbars (via hyprpm)
# ---------------------------------------------------------------------------
setup_hyprbars() {
    [[ "$WITH_HYPRBARS" == "true" ]] || return 0
    if ! command -v hyprpm >/dev/null 2>&1; then
        warn "hyprpm not found; skipping hyprbars (kitty will have no custom title bar)."
        return 0
    fi
    log "Setting up hyprbars via hyprpm (this can take a few minutes)…"
    try hyprpm update
    if hyprpm list 2>/dev/null | grep -q 'hyprland-plugins'; then
        log "hyprland-plugins is already registered with hyprpm."
    else
        try hyprpm add https://github.com/hyprwm/hyprland-plugins
    fi
    if hyprpm list 2>/dev/null | grep -A1 'Plugin hyprbars' | grep -q 'enabled:.*true'; then
        log "hyprbars is already enabled."
    else
        try hyprpm enable hyprbars
    fi
}

# hyprpm ensures its own plugin load state by unloading plugins it does not
# manage, which includes clarity-minimize. Reload it after hyprpm runs so CSD
# minimize keeps working in the current session too.
ensure_minimize_plugin_loaded() {
    local out="$HOME/.local/lib/clarity-minimize.so"
    [[ -f "$out" ]] || return 0
    [[ -n "${HYPRLAND_INSTANCE_SIGNATURE:-}" ]] || return 0
    command -v hyprctl >/dev/null 2>&1 || return 0

    if [[ "$DRY_RUN" == "true" ]]; then
        log "Would ensure clarity-minimize is loaded from $out"
        return 0
    fi
    if hyprctl plugin list 2>/dev/null | grep -q 'clarity-minimize'; then
        log "clarity-minimize is loaded."
        return 0
    fi
    log "Loading clarity-minimize from $out"
    try hyprctl plugin load "$out"
}

# ---------------------------------------------------------------------------
# start / reload
# ---------------------------------------------------------------------------
start_shell() {
    if [[ -z "${WAYLAND_DISPLAY:-}" || -z "${HYPRLAND_INSTANCE_SIGNATURE:-}" ]]; then
        log "Not inside a Hyprland session; the shell will start at next login."
        return 0
    fi
    try hyprctl reload

    if command -v qs >/dev/null 2>&1 \
            && qs -c clarity-shell ipc call core ping >/dev/null 2>&1; then
        log "Reloading the running Clarity Shell."
        try qs -c clarity-shell ipc call core reloadSoft
    else
        log "Starting Clarity Shell."
        if [[ "$DRY_RUN" == "true" ]]; then
            run setsid quickshell -p "$QS_DIR/shell.qml"
        else
            setsid quickshell -p "$QS_DIR/shell.qml" >/dev/null 2>&1 &
        fi
    fi
}

# ---------------------------------------------------------------------------
# main
# ---------------------------------------------------------------------------
main() {
    [[ "${EUID}" -ne 0 ]] || die "Run this script as your desktop user, not with sudo. It calls sudo where needed."

    detect_distro
    if [[ "$SKIP_DEPS" == "true" ]]; then
        warn "Skipping package installation (--skip-deps)."
    elif [[ "$DRY_RUN" == "true" ]]; then
        :
    fi
    if [[ "$DRY_RUN" != "true" && "$USER_ONLY" != "true" ]]; then
        command -v sudo >/dev/null 2>&1 || die "sudo is required."
        if sudo -n true 2>/dev/null; then
            log "Passwordless sudo available."
        elif [[ -t 0 ]]; then
            log "Requesting sudo for package, service and udev changes."
            sudo -v || die "sudo is required to install packages and enable services."
        else
            die "sudo needs a password but no terminal is available; run from a terminal or configure NOPASSWD."
        fi
    fi

    if [[ -n "$WALLPAPER" && ! -f "$WALLPAPER" ]]; then
        die "Wallpaper not found: $WALLPAPER"
    fi

    if [[ "$DRY_RUN" != "true" && "$ASSUME_YES" != "true" ]]; then
        [[ -t 0 ]] || die "No interactive terminal; rerun with --yes."
        printf '\nInstall Clarity Shell for %s? [y/N] ' "${PRETTY_NAME:-$FAMILY}"
        read -r answer
        [[ "$answer" =~ ^[Yy]$ ]] || { log "Cancelled."; exit 0; }
    fi

    if [[ "$SKIP_DEPS" != "true" ]]; then
        if [[ "$FAMILY" == "arch" ]]; then install_deps_arch; else install_deps_fedora; fi
    fi

    check_versions
    check_qml_modules

    deploy_hypr
    deploy_quickshell
    if [[ "$USER_ONLY" != "true" ]]; then
        deploy_keyd
        deploy_udev_rule
        configure_nmcli_sudo
    fi

    build_minimize_plugin
    if [[ "$USER_ONLY" != "true" ]]; then
        enable_services
        retire_legacy_services
        setup_hyprbars
        ensure_minimize_plugin_loaded
        start_shell
    else
        log "User-only mode: services, udev, keyd, hyprbars and shell start skipped."
    fi

    log "Done."
    cat <<EOF

Next steps:
  - Log out and back in for a clean Hyprland/Lua session (plugins and the
    compositor's config load only at session start).
  - Put a wallpaper in ~/.config/hypr/wallpapers and choose it in Settings,
    or rerun with --wallpaper /path/to/image.png.
  - Network adapter edits use 'sudo -n nmcli'. Rerun with --with-nmcli-sudo
    (a NOPASSWD rule limited to nmcli/rfkill) if editing IP/DNS fails.
  - Fedora: Hyprland and Quickshell come from the pm4rcin/Hyprland COPR.
  - keyd is optional and Arch-only: rerun with --with-keyd.

Verify with:
  qs -c clarity-shell ipc call core ping     # should print pong
EOF
}

main "$@"
