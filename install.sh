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
WITH_NMCLI_SUDO=false
AUTOSTART_HYPRLAND=true
RESUME=false
RETRY_FAILED=false
RESET_STATE=false
LIST_STEPS=false
SHOW_STATUS=false
FROM_STEP=""
ONLY_STEPS=""
AUTO_RETRIES=0
CMD_KEY="SUPER"
WALLPAPER=""
MIRROR_MODE="auto"
TS="$(date +%Y%m%d_%H%M%S)"

STATE_DIR="${CLARITY_STATE_DIR:-${XDG_STATE_HOME:-$HOME/.local/state}/clarity-shell}"
SNAPSHOT_FILE="$STATE_DIR/install-snapshot.state"
LOG_DIR="${CLARITY_LOG_DIR:-$STATE_DIR/logs}"
LAST_LOG_FILE="$STATE_DIR/last-error.log"

declare -A STEP_STATUS=()
declare -A STEP_TIME=()
declare -A STEP_EXIT=()
declare -A STEP_ERR_SUMMARY=()
SNAPSHOT_OVERALL=""
SNAPSHOT_UPDATED_AT=""
SNAPSHOT_COMMIT=""
SNAPSHOT_FINGERPRINT=""
SNAPSHOT_LAST_FAILED=""
SNAPSHOT_LAST_ERR_LINE=""
SNAPSHOT_LAST_ERR_FUNC=""
SNAPSHOT_LAST_ERR_CMD=""
SNAPSHOT_LAST_ERR_CODE=""
SNAPSHOT_LAST_ERR_MSG=""
SNAPSHOT_LAST_LOG=""
CURRENT_STEP_ID=""

HYPR_MIN="0.57.0"
QS_MIN="0.3.2"

# Chinese package mirrors, in preference order. Arch Linux and Fedora have
# separate trees; the first reachable mirror wins, the rest are fallbacks.
ARCH_CN_MIRRORS=(
    https://mirrors.tuna.tsinghua.edu.cn/archlinux
    https://mirrors.ustc.edu.cn/archlinux
    https://mirrors.aliyun.com/archlinux
    https://mirrors.huaweicloud.com/archlinux
    https://mirrors.bfsu.edu.cn/archlinux
)
FEDORA_CN_MIRRORS=(
    https://mirrors.tuna.tsinghua.edu.cn/fedora
    https://mirrors.ustc.edu.cn/fedora
    https://mirrors.aliyun.com/fedora
    https://repo.huaweicloud.com/fedora
    https://mirrors.bfsu.edu.cn/fedora
)
CN_MIRROR=""
CN_MIRRORS_REACHED=()

# Test hooks: the real paths are the defaults.
PACMAN_CONF_FILE="${CLARITY_PACMAN_CONF:-/etc/pacman.conf}"
PACMAN_MIRRORLIST_FILE="${CLARITY_PACMAN_MIRRORLIST:-/etc/pacman.d/mirrorlist}"
YUM_REPOS_DIR="${CLARITY_YUM_REPOS_DIR:-/etc/yum.repos.d}"
# Fedora 45 ships its vendor repository files here; older Fedora used
# /etc/yum.repos.d. The installer checks both.
DNF_VENDOR_REPOS_DIR="${CLARITY_DNF_VENDOR_REPOS_DIR:-/usr/share/dnf5/repos.d}"
DNF_CONF_FILE="${CLARITY_DNF_CONF:-/etc/dnf/dnf.conf}"

TMP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/clarity-install.XXXXXX")" \
    || { printf '%s\n' "Cannot create a temporary directory." >&2; exit 1; }
cleanup() {
    [[ -n "${TMP_DIR:-}" && -d "$TMP_DIR" ]] && rm -rf -- "$TMP_DIR"
}
trap cleanup EXIT

log()  { printf '\033[1;34m[Clarity]\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33m[Clarity]\033[0m %s\n' "$*" >&2; }
err()  { printf '\033[1;31m[Clarity]\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[1;31m[Clarity]\033[0m %s\n' "$*" >&2; exit 1; }

usage() {
    cat <<'EOF'
Usage: ./install.sh [OPTIONS]

Options:
  --dry-run              Print planned actions; change nothing.
  --yes, -y              Do not ask for confirmation.
  --skip-deps            Do not install packages (dependencies must already exist).
  --user-only            Deploy configs and build the user plugin only; do not
                         touch packages, services, udev, keyd, sudoers
                         or restart the running shell.
  --skip-version-check   Do not require Hyprland >= 0.57 / Quickshell >= 0.3.2.
  --mirror MODE          Package mirror: auto (default; Chinese mirrors first,
                         official fallback), cn (same, with an explicit warning
                         if no Chinese mirror answers), or official (system
                         repository configuration only).
  --cmd-key SUPER|ALT    Primary modifier (default: SUPER; use ALT on a PC keyboard).
  --wallpaper PATH       Absolute path to a wallpaper image. Defaults to the first
                         image in ~/.config/hypr/wallpapers if one exists.
  --with-keyd            Install optional keyd macOS text-navigation configs
                         (Arch only; not packaged in Fedora).
  --with-nmcli-sudo      Allow the current user to run nmcli/rfkill as root with
                         NOPASSWD sudo as a fallback when Polkit/uaccess denies
                         network edits or Bluetooth rfkill.
  --no-autostart         Do not configure tty1 auto-login or automatic Hyprland
                         launch in shell login profiles.
  --resume               Resume from the last completion snapshot, skipping
                         steps already marked done.
  --retry-failed         Resume starting at the last failed step (fails if no
                         failed step is recorded in the snapshot).
  --from STEP            Start execution from STEP onward (skip earlier steps).
  --only S1,S2,...       Run only the comma-separated step ID(s) (partial retry).
  --update               Fast incremental deploy via installer: skip package
                         install, re-deploy Hyprland/Quickshell/apps/helpers,
                         and reload the live session.
  --retries N            Automatically retry a failed step up to N times before
                         prompting or aborting (default: 0).
  --reset-state          Clear the saved installation snapshot before running.
  --list-steps           List all installation step IDs with snapshot status.
  --status               Show the current installation snapshot & last error.
  -h, --help             Show this help.
EOF
}

parse_args() {
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --dry-run) DRY_RUN=true; shift ;;
            --yes|-y) ASSUME_YES=true; shift ;;
            --skip-deps) SKIP_DEPS=true; shift ;;
            --user-only) USER_ONLY=true; SKIP_DEPS=true; shift ;;
            --skip-version-check) SKIP_VERSION_CHECK=true; shift ;;
            --mirror)
                [[ $# -ge 2 ]] || die "--mirror requires a value (auto, cn or official)"
                MIRROR_MODE="$2"; shift 2 ;;
            --cmd-key)
                [[ $# -ge 2 ]] || die "--cmd-key requires a value (SUPER or ALT)"
                CMD_KEY="$2"; shift 2 ;;
            --wallpaper)
                [[ $# -ge 2 ]] || die "--wallpaper requires an absolute file path"
                WALLPAPER="$2"; shift 2 ;;
            --with-keyd) WITH_KEYD=true; shift ;;
            --with-nmcli-sudo) WITH_NMCLI_SUDO=true; shift ;;
            --no-autostart) AUTOSTART_HYPRLAND=false; shift ;;
            --resume) RESUME=true; shift ;;
            --retry-failed) RETRY_FAILED=true; RESUME=true; shift ;;
            --from)
                [[ $# -ge 2 ]] || die "--from requires a step ID (try --list-steps)"
                FROM_STEP="$2"; shift 2 ;;
            --only)
                [[ $# -ge 2 ]] || die "--only requires comma-separated step ID(s) (try --list-steps)"
                ONLY_STEPS="$2"; shift 2 ;;
            --update)
                SKIP_DEPS=true
                ASSUME_YES=true
                ONLY_STEPS="deploy_hypr,deploy_quickshell,deploy_apps,deploy_helpers,reload_session"
                shift ;;
            --retries)
                [[ $# -ge 2 ]] || die "--retries requires a non-negative integer"
                AUTO_RETRIES="$2"; shift 2 ;;
            --reset-state) RESET_STATE=true; shift ;;
            --list-steps) LIST_STEPS=true; shift ;;
            --status) SHOW_STATUS=true; shift ;;
            --no-hyprbars) shift ;; # Legacy no-op: native clarity-wm.so replaced hyprbars.
            -h|--help) usage; exit 0 ;;
            *) die "Unknown option: $1 (try --help)" ;;
        esac
    done

    case "$CMD_KEY" in SUPER|ALT) ;; *) die "--cmd-key must be SUPER or ALT" ;; esac
    case "$MIRROR_MODE" in auto|cn|official) ;; *) die "--mirror must be auto, cn or official" ;; esac
    if [[ -n "$WALLPAPER" && "$WALLPAPER" != /* ]]; then
        die "--wallpaper must be an absolute path"
    fi
    if [[ ! "$AUTO_RETRIES" =~ ^[0-9]+$ ]]; then
        die "--retries must be a non-negative integer (got: $AUTO_RETRIES)"
    fi
    if [[ -n "$FROM_STEP" && -n "$ONLY_STEPS" ]]; then
        die "--from and --only cannot be used together"
    fi
}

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
    local f="$1" src="${2:-}"
    if [[ -e "$f" || -L "$f" ]]; then
        if [[ -n "$src" && -f "$f" && ! -L "$f" && -f "$src" ]] && cmp -s "$f" "$src"; then
            log "Unchanged $f; skipping backup."
            return 0
        fi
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
DISTRO_ID=""
VERSION_ID=""

detect_distro() {
    local osr="${CLARITY_OS_RELEASE:-/etc/os-release}"
    [[ -r "$osr" ]] || die "$osr not found; unsupported system."
    ID=""
    ID_LIKE=""
    PRETTY_NAME=""
    VERSION_ID=""
    FAMILY=""
    DISTRO_ID=""
    # shellcheck disable=SC1090
    . "$osr"
    VERSION_ID="${VERSION_ID:-}"
    local id="${ID:-}" like=" ${ID_LIKE:-} "
    DISTRO_ID="$id"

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
    log "Detected ${PRETTY_NAME:-$id} (family: $FAMILY, id: ${DISTRO_ID:-unknown})"
}

arch_uses_upstream_mirrors() {
    # Pure Arch Linux always uses upstream Arch mirrors.
    [[ "$DISTRO_ID" == "arch" ]] && return 0

    # For Arch derivatives (e.g. Manjaro, Garuda, EndeavourOS), inspect the
    # active mirrorlist and only allow upstream Arch mirrors if it clearly
    # points to upstream Arch repositories rather than a derivative tree.
    [[ -r "$PACMAN_MIRRORLIST_FILE" ]] || return 1
    if grep -Eiq '^[[:space:]]*Server[[:space:]]*=.*(manjaro|garuda|artix|blackarch|steamos|archlinuxarm|archlinux32)' "$PACMAN_MIRRORLIST_FILE"; then
        return 1
    fi
    # $repo and $arch are literal pacman variables in mirrorlist entries.
    # shellcheck disable=SC2016
    if grep -Eq '^[[:space:]]*Server[[:space:]]*=.*(archlinux|geo\.mirror\.pkgbuild\.com).*/\$repo/os/\$arch' "$PACMAN_MIRRORLIST_FILE"; then
        return 0
    fi
    return 1
}

# ---------------------------------------------------------------------------
# environment check and mirror selection
# ---------------------------------------------------------------------------
have_curl() {
    command -v curl >/dev/null 2>&1
}

probe_url() {
    # A HEAD request is enough to prove the mirror serves the repository.
    curl -fsIL --connect-timeout 3 --max-time 6 -o /dev/null "$1" >/dev/null 2>&1
}

select_mirror() {
    CN_MIRROR=""
    CN_MIRRORS_REACHED=()

    if [[ "$MIRROR_MODE" == "official" ]]; then
        log "Package mirror: official (system repository configuration)."
        return 0
    fi
    if [[ "$SKIP_DEPS" == "true" ]]; then
        log "Package installation skipped; mirror selection skipped."
        return 0
    fi
    if [[ "$MIRROR_MODE" == "cn" ]]; then
        log "Package mirror mode: China (official fallback enabled)."
    else
        log "Package mirror mode: auto (China first, official fallback)."
    fi
    if ! have_curl; then
        warn "curl not found; cannot probe Chinese mirrors; using the system repositories."
        return 0
    fi

    local base ver arch
    arch="$(uname -m)"
    if [[ "$FAMILY" == "arch" ]]; then
        if ! arch_uses_upstream_mirrors; then
            warn "Distribution '${DISTRO_ID:-unknown}' is an Arch derivative without upstream Arch mirrors; keeping system repositories."
            return 0
        fi
        if [[ "$arch" != "x86_64" ]]; then
            warn "Arch Linux $arch is not covered by the official Arch mirrors; using the system repositories."
            return 0
        fi
        for base in "${ARCH_CN_MIRRORS[@]}"; do
            if probe_url "$base/core/os/$arch/core.db"; then
                CN_MIRRORS_REACHED+=("$base")
                [[ -z "$CN_MIRROR" ]] && CN_MIRROR="$base"
                log "Chinese mirror reachable: $base"
            fi
        done
    else
        ver="$VERSION_ID"
        if [[ ! "$ver" =~ ^[0-9]+$ ]]; then
            warn "Cannot determine a numeric Fedora release; using the system repositories."
            return 0
        fi
        for base in "${FEDORA_CN_MIRRORS[@]}"; do
            if probe_url "$base/releases/$ver/Everything/$arch/os/repodata/repomd.xml" \
                    && probe_url "$base/updates/$ver/Everything/$arch/repodata/repomd.xml"; then
                CN_MIRRORS_REACHED+=("$base")
                [[ -z "$CN_MIRROR" ]] && CN_MIRROR="$base"
                log "Chinese mirror reachable: $base"
                # One Fedora mirror is enough; the install falls back to the
                # system repositories if that mirror misbehaves.
                break
            fi
        done
    fi

    if [[ -z "$CN_MIRROR" ]]; then
        warn "No Chinese mirror is reachable; falling back to the system repositories."
    else
        log "Package mirror: $CN_MIRROR (official fallback if it fails)."
    fi
}

check_sudo() {
    if [[ "$DRY_RUN" == "true" ]]; then
        log "Dry-run: sudo check skipped."
        return 0
    fi
    if [[ "$USER_ONLY" == "true" ]]; then
        return 0
    fi
    command -v sudo >/dev/null 2>&1 || die "sudo is required."
    if sudo -n true 2>/dev/null; then
        log "Passwordless sudo available."
    elif [[ -t 0 ]]; then
        log "Requesting sudo for package, service and udev changes."
        sudo -v || die "sudo is required to install packages and enable services."
    else
        die "sudo needs a password but no terminal is available; run from a terminal or configure NOPASSWD."
    fi
}

check_environment() {
    local arch free_home free_var t missing=()
    arch="$(uname -m)"
    log "Environment: ${PRETTY_NAME:-$FAMILY}, kernel $(uname -r), $arch"
    [[ -w "$HOME" ]] || die "$HOME is not writable."

    for t in awk sed grep sort find mktemp df; do
        command -v "$t" >/dev/null 2>&1 || missing+=("$t")
    done
    (( ${#missing[@]} == 0 )) || die "Missing required tools: ${missing[*]}"

    if [[ "$FAMILY" == "arch" ]]; then
        command -v pacman >/dev/null 2>&1 || die "pacman not found."
        [[ -r "$PACMAN_CONF_FILE" ]] \
            || warn "Cannot read $PACMAN_CONF_FILE; the Chinese pacman mirror cannot be applied."
    else
        command -v dnf >/dev/null 2>&1 || die "dnf not found."
    fi
    command -v systemctl >/dev/null 2>&1 \
        || warn "systemctl not found; service setup may fail."

    free_home="$(df -Pk "$HOME" 2>/dev/null | awk 'NR==2 {print $4}' || true)"
    if [[ "$free_home" =~ ^[0-9]+$ ]] && (( free_home < 2097152 )); then
        warn "Only $((free_home / 1024)) MiB free under $HOME; the Rust apps and plugin build may need at least 2 GiB."
    fi
    if [[ "$SKIP_DEPS" != "true" ]]; then
        free_var="$(df -Pk /var/cache 2>/dev/null | awk 'NR==2 {print $4}' || true)"
        if [[ "$free_var" =~ ^[0-9]+$ ]] && (( free_var < 1048576 )); then
            warn "Only $((free_var / 1024)) MiB free under /var/cache; package downloads may fail."
        fi
    fi
    if [[ "$FAMILY" == "fedora" && ! "$VERSION_ID" =~ ^[0-9]+$ ]]; then
        warn "Fedora VERSION_ID='$VERSION_ID' is not numeric; Chinese mirror probing will be skipped."
    fi

    select_mirror
    check_sudo
}

# ---------------------------------------------------------------------------
# dependency installation
# ---------------------------------------------------------------------------
# power-profiles-daemon conflicts with tuned-ppd (Fedora Workstation 41+
# default) and TLP. tuned-ppd serves the same PowerProfiles D-Bus API, so the
# shell works unchanged; only install PPD when no other provider is present.
ppd_conflict_installed() {
    local p
    if [[ "$FAMILY" == "fedora" ]]; then
        for p in tuned-ppd tlp; do
            rpm -q "$p" >/dev/null 2>&1 && { printf '%s\n' "$p"; return 0; }
        done
    else
        for p in tuned-ppd tlp; do
            pacman -Qq "$p" >/dev/null 2>&1 && { printf '%s\n' "$p"; return 0; }
        done
    fi
    return 1
}

ppd_package_wanted() {
    ! ppd_conflict_installed >/dev/null
}

# Fail before touching the system (no -Syu / dnf upgrade) when the platform
# cannot run Clarity Shell. --skip-version-check overrides the version gates.
preflight_platform() {
    if [[ -e "${CLARITY_OSTREE_MARKER:-/run/ostree-booted}" ]]; then
        die "Image-based (rpm-ostree) system detected (Silverblue/Kinoite/Bazzite...). dnf cannot modify /usr here; this installer is not supported on it."
    fi
    local conflict
    if conflict="$(ppd_conflict_installed)"; then
        log "$conflict provides power profiles; skipping power-profiles-daemon (same D-Bus API)."
    fi
    [[ "$SKIP_VERSION_CHECK" == "true" || "$SKIP_DEPS" == "true" ]] && return 0

    if [[ "$FAMILY" == "fedora" ]]; then
        local major="${VERSION_ID%%.*}"
        if [[ "$major" =~ ^[0-9]+$ ]] && (( major < 44 )); then
            die "Fedora $VERSION_ID is not supported: the pm4rcin/Hyprland COPR (Hyprland >= $HYPR_MIN, Quickshell >= $QS_MIN) targets Fedora 44/45. Upgrade Fedora first, or rerun with --skip-version-check."
        fi
        return 0
    fi

    # Arch family: check what the repositories offer *before* a full -Syu.
    command -v pacman >/dev/null 2>&1 || return 0
    local pkg min repo_ver
    for pkg in hyprland quickshell; do
        [[ "$pkg" == "hyprland" ]] && min="$HYPR_MIN" || min="$QS_MIN"
        repo_ver="$(LC_ALL=C pacman -Si "$pkg" 2>/dev/null | awk -F': *' '/^Version/{print $2; exit}' || true)"
        repo_ver="${repo_ver#*:}"
        repo_ver="${repo_ver%%-*}"
        if [[ -z "$repo_ver" ]]; then
            warn "pacman has no '$pkg' in its sync databases; it must come from another source (AUR?)."
            continue
        fi
        ver_ge "$repo_ver" "$min" \
            || die "Repository $pkg is $repo_ver but Clarity Shell needs >= $min (${PRETTY_NAME:-$DISTRO_ID} lags upstream). Nothing was changed. Rerun with --skip-version-check to force."
    done
}

arch_packages() {
    local pkgs=(
        hyprland hyprpm hyprpaper hyprlock hyprsunset hyprland-guiutils
        quickshell
        kitty thunar gtk4 libadwaita vte4 python-gobject python-cairo
        grim wl-clipboard cliphist imagemagick libnotify squashfs-tools
        jq brightnessctl playerctl curl
        pipewire pipewire-pulse wireplumber
        networkmanager wpa_supplicant bluez bluez-utils linux-firmware
        upower
        fcitx5 fcitx5-configtool fcitx5-chinese-addons fcitx5-gtk fcitx5-qt
        hyprpolkitagent
        inter-font ttf-jetbrains-mono-nerd noto-fonts-cjk noto-fonts-emoji
        pam
        cmake ninja meson cpio pkgconf git gcc make rust
        pixman libdrm pango libinput systemd-libs wayland libxkbcommon
        xdg-desktop-portal-hyprland xdg-desktop-portal-gtk xdg-utils
    )
    ppd_package_wanted && pkgs+=(power-profiles-daemon)
    [[ "$WITH_KEYD" == "true" ]] && pkgs+=(keyd)
    printf '%s\n' "${pkgs[@]}"
}

fedora_packages() {
    local pkgs=(
        hyprland hyprland-devel hyprpaper hyprlock hyprsunset hyprland-guiutils
        quickshell
        kitty Thunar gtk4 libadwaita vte291-gtk4 python3 python3-gobject python3-cairo
        cargo rustc gtk4-devel libadwaita-devel vte291-gtk4-devel cairo-devel glib2-devel gdk-pixbuf2-devel
        grim wl-clipboard cliphist ImageMagick libnotify squashfs-tools
        jq brightnessctl playerctl curl dbus-tools
        pipewire pipewire-pulseaudio wireplumber
        NetworkManager NetworkManager-wifi NetworkManager-ppp wpa_supplicant linux-firmware bluez
        upower
        fcitx5 fcitx5-configtool fcitx5-chinese-addons fcitx5-gtk3 fcitx5-gtk4 fcitx5-qt6
        hyprpolkitagent
        rsms-inter-fonts jetbrains-mono-fonts google-noto-sans-cjk-fonts google-noto-color-emoji-fonts default-fonts-core-emoji
        pam
        cmake ninja-build meson cpio pkgconf-pkg-config git gcc-c++ make
        pixman-devel libdrm-devel pango-devel libinput-devel systemd-devel
        wayland-devel libxkbcommon-devel
        xdg-desktop-portal-hyprland xdg-desktop-portal-gtk xdg-utils
        rpm-build alien bsdtar dpkg fakeroot ruby ruby-devel zstd
    )
    ppd_package_wanted && pkgs+=(power-profiles-daemon)
    printf '%s\n' "${pkgs[@]}"
}

arch_make_pacman_config() {
    # Build a temporary pacman.conf whose mirrorlist points at the Chinese
    # mirrors. The system configuration is never modified.
    local conf="$TMP_DIR/pacman.conf"
    local mirrorlist="$TMP_DIR/mirrorlist"
    local esc base

    if ! arch_uses_upstream_mirrors; then
        warn "Refusing to apply upstream Arch Chinese mirrors on '${DISTRO_ID:-unknown}'; using the system configuration."
        return 1
    fi
    [[ -r "$PACMAN_CONF_FILE" ]] \
        || { warn "Cannot read $PACMAN_CONF_FILE."; return 1; }
    grep -Eq '^[[:space:]]*Include[[:space:]]*=[[:space:]]*/etc/pacman\.d/mirrorlist' \
        "$PACMAN_CONF_FILE" \
        || { warn "$PACMAN_CONF_FILE has no active /etc/pacman.d/mirrorlist include; using the system configuration."; return 1; }
    (( ${#CN_MIRRORS_REACHED[@]} > 0 )) || return 1

    {
        printf '## Generated by Clarity Shell install.sh — Chinese mirrors\n'
        printf '## The system configuration is not modified.\n'
        for base in "${CN_MIRRORS_REACHED[@]}"; do
            # $repo and $arch are pacman variables, not shell variables.
            # shellcheck disable=SC2016
            printf 'Server = %s/$repo/os/$arch\n' "$base"
        done
    } > "$mirrorlist"

    esc="$(printf '%s' "$mirrorlist" | sed 's/[&|]/\\&/g')"
    sed "s|/etc/pacman.d/mirrorlist|$esc|g" "$PACMAN_CONF_FILE" > "$conf"
    grep -qF "$mirrorlist" "$conf" \
        || { warn "Could not rewrite the pacman configuration."; return 1; }
    printf '%s\n' "$conf"
}

install_deps_arch() {
    mapfile -t pkgs < <(arch_packages)
    log "Syncing package databases and installing packages with pacman (-Syu)."

    local conf=""
    if [[ "$MIRROR_MODE" != "official" && ${#CN_MIRRORS_REACHED[@]} -gt 0 ]]; then
        conf="$(arch_make_pacman_config || true)"
    fi

    if [[ "$DRY_RUN" == "true" ]]; then
        if [[ -n "$conf" ]]; then
            log "[dry-run] Would download packages from Chinese mirrors:"
            printf '  %s\n' "${CN_MIRRORS_REACHED[@]}"
            run sudo pacman --config "$conf" -Syu --needed --noconfirm "${pkgs[@]}"
        else
            run sudo pacman -Syu --needed --noconfirm "${pkgs[@]}"
        fi
        return 0
    fi
    if [[ -n "$conf" ]]; then
        log "Downloading packages through the Chinese mirrors."
        if run sudo pacman --config "$conf" -Syu --needed --noconfirm "${pkgs[@]}"; then
            return 0
        fi
        warn "Chinese-mirror install failed; retrying with the system repository configuration."
    fi
    run sudo pacman -Syu --needed --noconfirm "${pkgs[@]}"
}

fedora_rewrite_repo() {
    # Turn the first [section] of a Fedora .repo file into a baseurl-only
    # Chinese-mirror section, leaving debuginfo/source sections untouched.
    local file="$1" baseurl="$2" tmp
    [[ -r "$file" ]] || return 1
    tmp="$(mktemp "${TMP_DIR:-/tmp}/repo.XXXXXX")" || return 1
    if ! CLARITY_BASEURL="$baseurl" awk '
        BEGIN {
            baseurl = ENVIRON["CLARITY_BASEURL"]
            sec = 0
            in_first = 0
            has_baseurl = 0
            buf_n = 0
        }
        function flush_first(    i) {
            if (buf_n == 0) return
            print buf[1]
            if (!has_baseurl) {
                print "baseurl=" baseurl
            }
            for (i = 2; i <= buf_n; i++) {
                print buf[i]
            }
            buf_n = 0
            in_first = 0
        }
        /^\[[^]]+\][[:space:]]*$/ {
            sec++
            if (sec == 1) {
                in_first = 1
                buf[++buf_n] = $0
                next
            } else if (in_first) {
                flush_first()
            }
        }
        {
            if (in_first) {
                if ($0 ~ /^[[:space:]]*(metalink|mirrorlist)[[:space:]]*=/) {
                    buf[++buf_n] = "# disabled by Clarity Shell (Chinese mirror): " $0
                } else if ($0 ~ /^[[:space:]]*#?[[:space:]]*baseurl[[:space:]]*=/) {
                    if (!has_baseurl) {
                        buf[++buf_n] = "baseurl=" baseurl
                        has_baseurl = 1
                    } else {
                        buf[++buf_n] = "# disabled by Clarity Shell (duplicate baseurl): " $0
                    }
                } else {
                    buf[++buf_n] = $0
                }
            } else {
                print
            }
        }
        END {
            if (in_first) flush_first()
        }
    ' "$file" > "$tmp"; then
        rm -f "$tmp"
        return 1
    fi
    mv -f "$tmp" "$file"
    grep -Eq '^[[:space:]]*baseurl[[:space:]]*=' "$file"
}

fedora_repo_source() {
    # Print the first readable repository file for a given name.
    local name="$1" dir
    for dir in "$YUM_REPOS_DIR" "$DNF_VENDOR_REPOS_DIR"; do
        if [[ -r "$dir/$name" ]]; then
            printf '%s\n' "$dir/$name"
            return 0
        fi
    done
    return 1
}

fedora_make_dnf_config() {
    # Build a temporary dnf.conf + reposdir. Only fedora.repo and
    # fedora-updates.repo are rewritten; all other repositories (including
    # the COPR) are copied later unchanged.
    local dir="$TMP_DIR/yum.repos.d"
    local conf="$TMP_DIR/dnf.conf"
    local src path baseurl

    [[ -n "$CN_MIRROR" ]] || return 1
    mkdir -p "$dir"
    for src in fedora.repo fedora-updates.repo; do
        path="$(fedora_repo_source "$src" || true)"
        [[ -n "$path" ]] \
            || { warn "Cannot find $src in $YUM_REPOS_DIR or $DNF_VENDOR_REPOS_DIR; using the system repositories."; return 1; }
        cp -f "$path" "$dir/$src"
    done

    baseurl="$CN_MIRROR/releases/\$releasever/Everything/\$basearch/os/"
    fedora_rewrite_repo "$dir/fedora.repo" "$baseurl" || return 1
    baseurl="$CN_MIRROR/updates/\$releasever/Everything/\$basearch/"
    fedora_rewrite_repo "$dir/fedora-updates.repo" "$baseurl" || return 1

    if [[ -r "$DNF_CONF_FILE" ]]; then
        cp -f "$DNF_CONF_FILE" "$conf"
    else
        printf '[main]\n' > "$conf"
    fi
    sed -i '/^[[:space:]]*reposdir[[:space:]]*=/d' "$conf"
    if grep -q '^\[main\]' "$conf"; then
        sed -i "/^\[main\]/a reposdir=$dir" "$conf"
    else
        printf '\n[main]\nreposdir=%s\n' "$dir" >> "$conf"
    fi
    printf '%s\n' "$conf"
}

fedora_add_copr_repo() {
    # The COPR has no Chinese mirror; keep its official repository definition.
    local dir="$TMP_DIR/yum.repos.d" src
    [[ -d "$dir" ]] || return 1
    src="$(grep -l 'pm4rcin/Hyprland' "$YUM_REPOS_DIR"/*.repo "$DNF_VENDOR_REPOS_DIR"/*.repo 2>/dev/null | head -n1 || true)"
    [[ -n "$src" ]] || { warn "COPR repository file not found in $YUM_REPOS_DIR or $DNF_VENDOR_REPOS_DIR."; return 1; }
    cp -f "$src" "$dir/"
    log "COPR repository copied into the temporary dnf config (official COPR; no Chinese mirror)."
}

fedora_disable_conflicting_coprs() {
    # Scan $YUM_REPOS_DIR for other enabled Hyprland/Quickshell COPRs
    # (e.g. ashbuk:Hyprland-Fedora, solopasha:hyprland) and disable them so
    # they do not conflict with pm4rcin/Hyprland.
    [[ -d "$YUM_REPOS_DIR" ]] || return 0
    local repo base lower
    for repo in "$YUM_REPOS_DIR"/*.repo; do
        [[ -f "$repo" ]] || continue
        base="$(basename -- "$repo")"
        lower="${base,,}"
        # Only inspect COPR repo files.
        if [[ "$lower" != *copr* ]] && ! grep -Eiq 'copr\.fedorainfracloud\.org|copr:' "$repo" 2>/dev/null; then
            continue
        fi
        # Skip our target COPR.
        if [[ "$lower" == *pm4rcin*hyprland* ]] || grep -Eiq 'pm4rcin[:/-]hyprland' "$repo" 2>/dev/null; then
            continue
        fi
        # Only match Hyprland or Quickshell COPRs.
        if [[ "$lower" != *hyprland* && "$lower" != *quickshell* ]] \
                && ! grep -Eiq 'hyprland|quickshell' "$repo" 2>/dev/null; then
            continue
        fi
        # Skip already-disabled repos.
        if grep -Eiq '^[[:space:]]*enabled[[:space:]]*=' "$repo" 2>/dev/null \
                && ! grep -Eiq '^[[:space:]]*enabled[[:space:]]*=[[:space:]]*(1|true|yes)[[:space:]]*$' "$repo" 2>/dev/null; then
            continue
        fi
        warn "Conflicting enabled Hyprland/Quickshell COPR detected: $repo"
        warn "Disabling $base so pm4rcin/Hyprland provides consistent Hyprland/Quickshell packages."
        if grep -Eiq '^[[:space:]]*enabled[[:space:]]*=' "$repo" 2>/dev/null; then
            as_root sed -i -E 's/^[[:space:]]*enabled[[:space:]]*=.*/enabled=0/' "$repo"
        else
            as_root sed -i '/^\[/a enabled=0' "$repo"
        fi
    done
}

install_deps_fedora() {
    (( ${VERSION_ID%%.*} >= 44 )) 2>/dev/null \
        || warn "Fedora $VERSION_ID: the COPR is tested on Fedora 44/45."
    log "Enabling the Hyprland/Quickshell COPR: pm4rcin/Hyprland"
    log "  (third-party repository: https://copr.fedorainfracloud.org/coprs/pm4rcin/Hyprland/)"

    local conf="" plugin_pkg="dnf-plugins-core"
    local copr_upgrade_pkgs=(
        hyprland hyprland-devel hyprpaper hyprlock hyprsunset
        hyprland-guiutils xdg-desktop-portal-hyprland quickshell
    )
    if dnf --version 2>/dev/null | grep -q '^dnf5 '; then
        plugin_pkg="dnf5-plugins"
    fi
    log "dnf plugin package: $plugin_pkg"

    if [[ "$MIRROR_MODE" != "official" && -n "$CN_MIRROR" ]]; then
        conf="$(fedora_make_dnf_config || true)"
    fi

    if [[ "$DRY_RUN" == "true" ]]; then
        mapfile -t pkgs < <(fedora_packages)
        fedora_disable_conflicting_coprs
        if [[ -n "$conf" ]]; then
            log "[dry-run] Would download Fedora packages from: $CN_MIRROR"
            log "[dry-run] The COPR repo file would be added to the temporary config after 'dnf copr enable'."
            run sudo dnf --config="$conf" install -y "$plugin_pkg"
            run sudo dnf copr enable -y pm4rcin/Hyprland
            run sudo dnf --config="$conf" install -y "${pkgs[@]}"
            run sudo dnf --config="$conf" upgrade -y "${copr_upgrade_pkgs[@]}"
        else
            run sudo dnf install -y "$plugin_pkg"
            run sudo dnf copr enable -y pm4rcin/Hyprland
            run sudo dnf install -y "${pkgs[@]}"
            run sudo dnf upgrade -y "${copr_upgrade_pkgs[@]}"
        fi
        return 0
    fi

    if [[ -n "$conf" ]]; then
        log "Downloading Fedora packages through the Chinese mirror."
        if ! run sudo dnf --config="$conf" install -y "$plugin_pkg"; then
            warn "Chinese-mirror $plugin_pkg install failed; retrying with system repositories."
            conf=""
        fi
    fi
    if [[ -z "$conf" ]]; then
        run sudo dnf install -y "$plugin_pkg"
    fi

    fedora_disable_conflicting_coprs
    as_root dnf copr enable -y pm4rcin/Hyprland

    if [[ -n "$conf" ]] && ! fedora_add_copr_repo; then
        warn "Could not include the COPR in the temporary dnf config; using system repositories."
        conf=""
    fi

    mapfile -t pkgs < <(fedora_packages)
    log "Installing packages with dnf."
    if [[ -n "$conf" ]]; then
        if run sudo dnf --config="$conf" install -y "${pkgs[@]}"; then
            :
        else
            warn "Chinese-mirror install failed; retrying with the system repository configuration."
            conf=""
        fi
    fi
    if [[ -z "$conf" ]]; then
        run sudo dnf install -y "${pkgs[@]}"
    fi

    # The COPR carries Quickshell >= 0.3.2 and Hyprland >= 0.57 (with hyprpm
    # included); make sure older official or third-party COPR packages are
    # actually upgraded instead of skipped by 'dnf install'.
    if [[ -n "$conf" ]]; then
        if ! run sudo dnf --config="$conf" upgrade -y "${copr_upgrade_pkgs[@]}"; then
            warn "Chinese-mirror Hyprland/Quickshell upgrade failed; retrying with system repositories."
            try_root dnf upgrade -y "${copr_upgrade_pkgs[@]}"
        fi
    else
        try_root dnf upgrade -y "${copr_upgrade_pkgs[@]}"
    fi
    if [[ "$WITH_KEYD" == "true" ]]; then
        warn "keyd is not packaged in Fedora; skipping its optional configs."
    fi
    install_fpm_gem
}

find_installed_fpm() {
    local cand
    for cand in "$HOME/.local/bin/fpm" "$HOME/bin/fpm" "$HOME"/.local/share/gem/ruby/*/bin/fpm; do
        if [[ -x "$cand" ]]; then
            printf '%s\n' "$cand"
            return 0
        fi
    done
    command -v fpm 2>/dev/null || return 1
}

install_fpm_gem() {
    local existing
    existing="$(find_installed_fpm || true)"
    if [[ -n "$existing" ]]; then
        log "fpm already installed: $existing"
        return 0
    fi
    if ! command -v gem >/dev/null 2>&1; then
        warn "gem not found; skipping fpm installation (pkg will fall back to alien for .deb)."
        return 0
    fi
    if [[ "$DRY_RUN" == "true" ]]; then
        printf '  [dry-run] gem install --user-install --no-document fpm (via Chinese RubyGems mirror)\n'
        return 0
    fi

    local gem_mirrors=(
        "https://mirrors.aliyun.com/rubygems/"
        "https://mirrors.tuna.tsinghua.edu.cn/rubygems/"
        "https://gems.ruby-china.com/"
    )
    local gm installed="false"
    if [[ "$MIRROR_MODE" != "official" ]]; then
        for gm in "${gem_mirrors[@]}"; do
            if have_curl && ! probe_url "${gm}specs.4.8.gz"; then
                continue
            fi
            log "Installing fpm via Chinese RubyGems mirror: $gm"
            if gem install --user-install --no-document --clear-sources --source "$gm" fpm; then
                installed="true"
                break
            fi
        done
    fi
    if [[ "$installed" != "true" ]]; then
        log "Installing fpm from default RubyGems source."
        gem install --user-install --no-document fpm || warn "fpm installation failed; pkg will fall back to alien for .deb."
    fi
}

# ---------------------------------------------------------------------------
# version checks
# ---------------------------------------------------------------------------
check_versions() {
    [[ "$SKIP_VERSION_CHECK" == "true" ]] && { warn "Version check skipped."; return; }

    local hypr_ver qs_ver
    if command -v Hyprland >/dev/null 2>&1; then
        hypr_ver="$(Hyprland --version 2>/dev/null | awk '/^Hyprland /{print $2; exit}' || true)"
    fi
    if command -v qs >/dev/null 2>&1; then
        qs_ver="$(qs --version 2>/dev/null | awk '/^Quickshell /{print $2; exit}' || true)"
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
# native clarity-wm plugin build + auto-rebuild hooks
# ---------------------------------------------------------------------------
build_wm_plugin() {
    local src="$SCRIPT_DIR/plugins/clarity-wm"
    local data_src="${XDG_DATA_HOME:-$HOME/.local/share}/clarity-wm/src"
    local ensure_dst="$HOME/.local/bin/clarity-wm-ensure.sh"
    local out="$HOME/.local/lib/clarity-wm.so"

    # Stage plugin source tree + self-healing ensure script so future Hyprland
    # upgrades can recompile clarity-wm.so automatically without the git repo.
    run mkdir -p "$data_src" "$HOME/.local/bin" "$HOME/.local/lib"
    if [[ "$DRY_RUN" == "true" ]]; then
        printf '  [dry-run] sync %s -> %s\n' "$src" "$data_src"
        printf '  [dry-run] install %s -> %s\n' "$SCRIPT_DIR/scripts/clarity-wm-ensure.sh" "$ensure_dst"
    else
        rm -rf "$data_src"
        mkdir -p "$data_src"
        cp -r "$src/Makefile" "$src/src" "$data_src/"
        rm -f "$data_src"/src/*.o "$data_src/clarity-wm.so"
        install -Dm755 "$SCRIPT_DIR/scripts/clarity-wm-ensure.sh" "$ensure_dst"
    fi

    if ! pkg-config --exists hyprland 2>/dev/null; then
        warn "pkg-config cannot find Hyprland headers; skipping clarity-wm build."
        warn "Arch: install 'hyprland'. Fedora: install 'hyprland-devel'."
        return
    fi
    command -v make >/dev/null 2>&1 || { warn "make not found; skipping clarity-wm build."; return; }

    log "Building clarity-wm against $(pkg-config --modversion hyprland)."
    if [[ "$DRY_RUN" == "true" ]]; then
        run "$ensure_dst" --rebuild-only --force
        return
    fi
    if "$ensure_dst" --rebuild-only --force && [[ -f "$out" ]]; then
        log "Installed $out (with auto-rebuild stamp)"
        if [[ -f "$HOME/.local/lib/clarity-minimize.so" ]]; then
            rm -f "$HOME/.local/lib/clarity-minimize.so"
            log "Removed legacy ~/.local/lib/clarity-minimize.so (superseded by clarity-wm.so)."
        fi
    else
        warn "clarity-wm failed to build; native WM features stay unavailable."
    fi
}

install_wm_rebuild_hooks() {
    local user_unit_dir="$HOME/.config/systemd/user"
    run mkdir -p "$user_unit_dir"
    run cp -f "$SCRIPT_DIR/system/clarity-wm-rebuild.path" "$user_unit_dir/clarity-wm-rebuild.path"
    run cp -f "$SCRIPT_DIR/system/clarity-wm-rebuild.service" "$user_unit_dir/clarity-wm-rebuild.service"
    if command -v systemctl >/dev/null 2>&1; then
        try systemctl --user daemon-reload
        try systemctl --user enable --now clarity-wm-rebuild.path
    fi

    if [[ "$FAMILY" == "arch" ]]; then
        log "Installing Arch pacman hook for automatic clarity-wm rebuilds"
        run sudo install -Dm644 "$SCRIPT_DIR/system/clarity-wm-rebuild.hook" \
            /etc/pacman.d/hooks/clarity-wm-rebuild.hook
    fi
}

# ---------------------------------------------------------------------------
# configuration deployment
# ---------------------------------------------------------------------------
HYPR_DIR="$HOME/.config/hypr"
QS_DIR="$HOME/.config/quickshell/clarity-shell"

configure_terminal_shell() {
    # Ensure kitty / clarity-term launch fish when fish is installed, unless the
    # user already configured an explicit `shell ...` line in kitty.conf.
    local conf="${CLARITY_KITTY_CONF:-${XDG_CONFIG_HOME:-$HOME/.config}/kitty/kitty.conf}"
    local fish_bin="${CLARITY_FISH_BIN:-$(command -v fish 2>/dev/null || true)}"
    [[ -n "$fish_bin" ]] || return 0

    if [[ -f "$conf" ]] && grep -Eq '^[[:space:]]*shell[[:space:]]+' "$conf"; then
        log "Keeping existing shell setting in $conf"
        return 0
    fi
    if [[ "$DRY_RUN" == "true" ]]; then
        printf '  [dry-run] ensure shell %s in %s\n' "$fish_bin" "$conf"
        return 0
    fi
    mkdir -p "$(dirname "$conf")"
    if [[ -f "$conf" && -s "$conf" ]]; then
        printf '\nshell %s\n' "$fish_bin" >> "$conf"
    else
        printf 'shell %s\n' "$fish_bin" > "$conf"
    fi
    log "Configured terminal default shell in $conf -> $fish_bin"
}

deploy_clarity_term() {
    local bin_src="$SCRIPT_DIR/apps/target/release/clarity-term"
    local desk_src="$SCRIPT_DIR/apps/clarity-term/io.clarity.Terminal.desktop"
    local icon_src="$SCRIPT_DIR/apps/clarity-term/io.clarity.Terminal.svg"
    if [[ "$DRY_RUN" != "true" && ! -f "$bin_src" ]]; then
        err "Missing compiled binary $bin_src; run cargo build --release --locked."
        return 1
    fi
    log "Installing Clarity Terminal to $HOME/.local/bin/clarity-term"
    run mkdir -p "$HOME/.local/bin" "$HOME/.local/share/applications" "$HOME/.local/share/icons/hicolor/scalable/apps"
    run install -Dm755 "$bin_src" "$HOME/.local/bin/clarity-term"
    if [[ -f "$desk_src" ]]; then
        run install -Dm644 "$desk_src" "$HOME/.local/share/applications/io.clarity.Terminal.desktop"
    fi
    if [[ -f "$icon_src" ]]; then
        run install -Dm644 "$icon_src" "$HOME/.local/share/icons/hicolor/scalable/apps/io.clarity.Terminal.svg"
        if command -v gtk-update-icon-cache >/dev/null 2>&1; then
            run gtk-update-icon-cache -f -t "$HOME/.local/share/icons/hicolor" >/dev/null 2>&1 || true
        fi
    fi
    configure_terminal_shell
}

deploy_clarity_monitor() {
    local bin_src="$SCRIPT_DIR/apps/target/release/clarity-monitor"
    local desk_src="$SCRIPT_DIR/apps/clarity-monitor/io.clarity.Monitor.desktop"
    local icon_src="$SCRIPT_DIR/apps/clarity-monitor/io.clarity.Monitor.svg"
    if [[ "$DRY_RUN" != "true" && ! -f "$bin_src" ]]; then
        err "Missing compiled binary $bin_src; run cargo build --release --locked."
        return 1
    fi
    log "Installing Clarity Monitor to $HOME/.local/bin/clarity-monitor"
    run mkdir -p "$HOME/.local/bin" "$HOME/.local/share/applications" "$HOME/.local/share/icons/hicolor/scalable/apps"
    run install -Dm755 "$bin_src" "$HOME/.local/bin/clarity-monitor"
    if [[ -f "$desk_src" ]]; then
        run install -Dm644 "$desk_src" "$HOME/.local/share/applications/io.clarity.Monitor.desktop"
    fi
    if [[ -f "$icon_src" ]]; then
        run install -Dm644 "$icon_src" "$HOME/.local/share/icons/hicolor/scalable/apps/io.clarity.Monitor.svg"
        if command -v gtk-update-icon-cache >/dev/null 2>&1; then
            run gtk-update-icon-cache -f -t "$HOME/.local/share/icons/hicolor" >/dev/null 2>&1 || true
        fi
    fi
}

deploy_clarity_files() {
    local bin_src="$SCRIPT_DIR/apps/target/release/clarity-files"
    local desk_src="$SCRIPT_DIR/apps/clarity-files/io.clarity.Files.desktop"
    local icon_src="$SCRIPT_DIR/apps/clarity-files/io.clarity.Files.svg"
    local bin_dst="$HOME/.local/bin/clarity-files"
    local desk_dst="$HOME/.local/share/applications/io.clarity.Files.desktop"
    if [[ "$DRY_RUN" != "true" && ! -f "$bin_src" ]]; then
        err "Missing compiled binary $bin_src; run cargo build --release --locked."
        return 1
    fi
    log "Installing Clarity Files to $bin_dst"
    run mkdir -p "$HOME/.local/bin" "$HOME/.local/share/applications" \
        "$HOME/.local/share/icons/hicolor/scalable/apps"
    run install -Dm755 "$bin_src" "$bin_dst"
    if [[ -f "$desk_src" ]]; then
        if [[ "$DRY_RUN" == "true" ]]; then
            printf '  [dry-run] install %s (Exec=%s %%U) -> %s\n' "$desk_src" "$bin_dst" "$desk_dst"
        else
            # Write the absolute Exec/TryExec path so callers with a sanitized
            # PATH (portals, Chrome, Electron, systemd services) always find it.
            awk -v bin="$bin_dst" '
                /^Exec=/ { print "Exec=" bin " %U"; print "TryExec=" bin; next }
                /^TryExec=/ { next }
                { print }
            ' "$desk_src" > "$TMP_DIR/io.clarity.Files.desktop"
            install -Dm644 "$TMP_DIR/io.clarity.Files.desktop" "$desk_dst"
            rm -f "$TMP_DIR/io.clarity.Files.desktop"
        fi
        if command -v update-desktop-database >/dev/null 2>&1; then
            run update-desktop-database "$HOME/.local/share/applications" >/dev/null 2>&1 || true
        fi
    fi
    if [[ -f "$icon_src" ]]; then
        run install -Dm644 "$icon_src" "$HOME/.local/share/icons/hicolor/scalable/apps/io.clarity.Files.svg"
        if command -v gtk-update-icon-cache >/dev/null 2>&1; then
            run gtk-update-icon-cache -f -t "$HOME/.local/share/icons/hicolor" >/dev/null 2>&1 || true
        fi
    fi
}

upsert_mimeapps_default() {
    # Set KEY=VAL under [Default Applications] in a mimeapps.list file without
    # disturbing any other MIME associations or sections.
    local file="$1" key="$2" val="$3"
    if [[ "$DRY_RUN" == "true" ]]; then
        printf '  [dry-run] set %s=%s in %s\n' "$key" "$val" "$file"
        return 0
    fi
    mkdir -p "$(dirname "$file")"
    local tmp="$TMP_DIR/mimeapps.$$"
    if [[ -f "$file" ]]; then
        awk -v k="$key" -v v="$val" '
            BEGIN { in_def = 0; seen_def = 0; wrote = 0 }
            /^[[:space:]]*\[/ {
                if (in_def && !wrote) { print k "=" v; wrote = 1 }
                in_def = ($0 ~ /^[[:space:]]*\[Default Applications\][[:space:]]*$/)
                if (in_def) seen_def = 1
                print
                next
            }
            in_def && index($0, k "=") == 1 {
                if (!wrote) { print k "=" v; wrote = 1 }
                next
            }
            { print }
            END {
                if (in_def && !wrote) { print k "=" v; wrote = 1 }
                else if (!seen_def) { print ""; print "[Default Applications]"; print k "=" v }
            }
        ' "$file" > "$tmp"
    else
        printf '[Default Applications]\n%s=%s\n' "$key" "$val" > "$tmp"
    fi
    mv -f "$tmp" "$file"
}

configure_default_file_manager() {
    local desktop_id="io.clarity.Files.desktop"
    local bin_dst="$HOME/.local/bin/clarity-files"
    local cfg_home="${XDG_CONFIG_HOME:-$HOME/.config}"
    local mimeapps="${CLARITY_MIMEAPPS_FILE:-$cfg_home/mimeapps.list}"
    local legacy_mimeapps="$HOME/.local/share/applications/mimeapps.list"
    local dbus_dir="${CLARITY_DBUS_SERVICES_DIR:-$HOME/.local/share/dbus-1/services}"
    local dbus_svc="$dbus_dir/org.freedesktop.FileManager1.service"

    log "Setting Clarity Files ($desktop_id) as the default file manager"

    # 1. XDG MIME associations (xdg-mime + gio + direct mimeapps.list)
    if [[ -z "${CLARITY_MIMEAPPS_FILE:-}" ]]; then
        if command -v xdg-mime >/dev/null 2>&1; then
            run xdg-mime default "$desktop_id" inode/directory >/dev/null 2>&1 || true
        fi
        if command -v gio >/dev/null 2>&1; then
            run gio mime inode/directory "$desktop_id" >/dev/null 2>&1 || true
        fi
    fi
    upsert_mimeapps_default "$mimeapps" "inode/directory" "$desktop_id"
    upsert_mimeapps_default "$mimeapps" "x-scheme-handler/file" "$desktop_id"
    if [[ -z "${CLARITY_MIMEAPPS_FILE:-}" && -f "$legacy_mimeapps" ]]; then
        upsert_mimeapps_default "$legacy_mimeapps" "inode/directory" "$desktop_id"
        upsert_mimeapps_default "$legacy_mimeapps" "x-scheme-handler/file" "$desktop_id"
    fi

    # 2. User-level org.freedesktop.FileManager1 D-Bus service so "Show in
    #    Folder" from browsers, Electron apps, IDEs, and portals opens Clarity
    #    Files instead of Thunar.
    if [[ "$DRY_RUN" == "true" ]]; then
        printf '  [dry-run] write %s\n' "$dbus_svc"
    else
        mkdir -p "$dbus_dir"
        cat > "$dbus_svc" <<EOF
[D-BUS Service]
Name=org.freedesktop.FileManager1
Exec=$bin_dst --dbus-service
EOF
    fi

    if [[ -z "${CLARITY_MIMEAPPS_FILE:-}" ]]; then
        if command -v systemctl >/dev/null 2>&1 && systemctl --user list-units >/dev/null 2>&1; then
            if systemctl --user list-unit-files thunar.service 2>/dev/null | grep -q '^thunar\.service[[:space:]]'; then
                log "Masking legacy thunar.service so it cannot hijack org.freedesktop.FileManager1"
                try systemctl --user mask --now thunar.service
            else
                systemctl --user stop thunar.service >/dev/null 2>&1 || true
            fi
        fi
        if command -v busctl >/dev/null 2>&1; then
            busctl --user call org.freedesktop.DBus /org/freedesktop/DBus org.freedesktop.DBus ReloadConfig >/dev/null 2>&1 || true
        fi

        # 3. XFCE helper config (when exo-open / xfce4 helpers are present)
        local xfce_helpers="$cfg_home/xfce4/helpers.rc"
        if [[ -f "$xfce_helpers" ]] || command -v exo-open >/dev/null 2>&1; then
            if [[ "$DRY_RUN" == "true" ]]; then
                printf '  [dry-run] set FileManager=clarity-files in %s\n' "$xfce_helpers"
            else
                mkdir -p "$(dirname "$xfce_helpers")"
                if [[ -f "$xfce_helpers" ]] && grep -Eq '^[[:space:]]*FileManager=' "$xfce_helpers"; then
                    sed 's/^[[:space:]]*FileManager=.*/FileManager=clarity-files/' "$xfce_helpers" > "$TMP_DIR/helpers.rc"
                    mv -f "$TMP_DIR/helpers.rc" "$xfce_helpers"
                else
                    printf 'FileManager=clarity-files\n' >> "$xfce_helpers"
                fi
            fi
        fi

        if command -v update-desktop-database >/dev/null 2>&1 && [[ -d "$HOME/.local/share/applications" ]]; then
            run update-desktop-database "$HOME/.local/share/applications" >/dev/null 2>&1 || true
        fi
    fi
}

deploy_clarity_network() {
    local bin_src="$SCRIPT_DIR/apps/target/release/clarity-network"
    local desk_src="$SCRIPT_DIR/apps/clarity-network/io.clarity.Network.desktop"
    local icon_src="$SCRIPT_DIR/apps/clarity-network/io.clarity.Network.svg"
    if [[ "$DRY_RUN" != "true" && ! -f "$bin_src" ]]; then
        err "Missing compiled binary $bin_src; run cargo build --release --locked."
        return 1
    fi
    log "Installing Clarity Network to $HOME/.local/bin/clarity-network"
    run mkdir -p "$HOME/.local/bin" "$HOME/.local/share/applications" \
        "$HOME/.local/share/icons/hicolor/scalable/apps"
    run install -Dm755 "$bin_src" "$HOME/.local/bin/clarity-network"
    # Shadow legacy frameless GTK3 nm-connection-editor on PATH so tray menus
    # (e.g. nm-applet -> Edit Connections) open Clarity Network's draggable CSD UI.
    run ln -sfn "$HOME/.local/bin/clarity-network" "$HOME/.local/bin/nm-connection-editor"
    if [[ -f "$desk_src" ]]; then
        run install -Dm644 "$desk_src" "$HOME/.local/share/applications/io.clarity.Network.desktop"
        if command -v update-desktop-database >/dev/null 2>&1; then
            run update-desktop-database "$HOME/.local/share/applications" >/dev/null 2>&1 || true
        fi
    fi
    if [[ -f "$icon_src" ]]; then
        run install -Dm644 "$icon_src" "$HOME/.local/share/icons/hicolor/scalable/apps/io.clarity.Network.svg"
        if command -v gtk-update-icon-cache >/dev/null 2>&1; then
            run gtk-update-icon-cache -f -t "$HOME/.local/share/icons/hicolor" >/dev/null 2>&1 || true
        fi
    fi
}

deploy_desktop_helper() {
    local bin_src="$SCRIPT_DIR/scripts/clarity-desktop-helper"
    [[ -f "$bin_src" ]] || return
    log "Installing Clarity Desktop App helper to $HOME/.local/bin/clarity-desktop-helper"
    run mkdir -p "$HOME/.local/bin"
    run install -Dm755 "$bin_src" "$HOME/.local/bin/clarity-desktop-helper"
}

deploy_app_launch_helper() {
    local bin_src="$SCRIPT_DIR/scripts/clarity-app-launch"
    [[ -f "$bin_src" ]] || return
    log "Installing Clarity App Launch helper to $HOME/.local/bin/clarity-app-launch"
    run mkdir -p "$HOME/.local/bin"
    run install -Dm755 "$bin_src" "$HOME/.local/bin/clarity-app-launch"
}

deploy_clarity_settings() {
    local bin_src="$SCRIPT_DIR/apps/target/release/clarity-settings"
    local desk_src="$SCRIPT_DIR/apps/clarity-settings/io.clarity.Settings.desktop"
    local icon_src="$SCRIPT_DIR/apps/clarity-settings/io.clarity.Settings.svg"
    local bin_dst="$HOME/.local/bin/clarity-settings"
    local desk_dst="$HOME/.local/share/applications/io.clarity.Settings.desktop"
    if [[ "$DRY_RUN" != "true" && ! -f "$bin_src" ]]; then
        err "Missing compiled binary $bin_src; run cargo build --release --locked."
        return 1
    fi
    log "Installing Clarity Settings to $bin_dst"
    run mkdir -p "$HOME/.local/bin" "$HOME/.local/share/applications" \
        "$HOME/.local/share/icons/hicolor/scalable/apps"
    run install -Dm755 "$bin_src" "$bin_dst"
    if [[ -f "$desk_src" ]]; then
        if [[ "$DRY_RUN" == "true" ]]; then
            printf '  [dry-run] install %s (Exec=%s) -> %s\n' "$desk_src" "$bin_dst" "$desk_dst"
        else
            awk -v bin="$bin_dst" '
                /^Exec=/ { print "Exec=" bin; print "TryExec=" bin; next }
                /^TryExec=/ { next }
                { print }
            ' "$desk_src" > "$TMP_DIR/io.clarity.Settings.desktop"
            install -Dm644 "$TMP_DIR/io.clarity.Settings.desktop" "$desk_dst"
            rm -f "$TMP_DIR/io.clarity.Settings.desktop"
        fi
        if command -v update-desktop-database >/dev/null 2>&1; then
            run update-desktop-database "$HOME/.local/share/applications" >/dev/null 2>&1 || true
        fi
    fi
    if [[ -f "$icon_src" ]]; then
        run install -Dm644 "$icon_src" "$HOME/.local/share/icons/hicolor/scalable/apps/io.clarity.Settings.svg"
        if command -v gtk-update-icon-cache >/dev/null 2>&1; then
            run gtk-update-icon-cache -f -t "$HOME/.local/share/icons/hicolor" >/dev/null 2>&1 || true
        fi
    fi
    local kb_helper="$SCRIPT_DIR/scripts/clarity-keybinds-helper"
    if [[ -f "$kb_helper" ]]; then
        log "Installing Clarity Keybinds helper to $HOME/.local/bin/clarity-keybinds-helper"
        run install -Dm755 "$kb_helper" "$HOME/.local/bin/clarity-keybinds-helper"
    fi
}

deploy_autostart_manager() {
    local helper_src="$SCRIPT_DIR/scripts/clarity-autostart-helper"
    local target_src="$SCRIPT_DIR/system/clarity-session.target"
    local cfg_home="${XDG_CONFIG_HOME:-$HOME/.config}"
    local unit_dir="$cfg_home/systemd/user"
    if [[ -f "$helper_src" ]]; then
        log "Installing Clarity Autostart helper to $HOME/.local/bin/clarity-autostart-helper"
        run mkdir -p "$HOME/.local/bin"
        run install -Dm755 "$helper_src" "$HOME/.local/bin/clarity-autostart-helper"
    fi
    if [[ -f "$target_src" ]]; then
        log "Installing clarity-session.target to $unit_dir/clarity-session.target"
        run mkdir -p "$unit_dir"
        run install -Dm644 "$target_src" "$unit_dir/clarity-session.target"
    fi
}

deploy_updater() {
    local updater_src="$SCRIPT_DIR/scripts/clarity-updater"
    local service_src="$SCRIPT_DIR/system/clarity-update-check.service"
    local timer_src="$SCRIPT_DIR/system/clarity-update-check.timer"
    local cfg_home="${XDG_CONFIG_HOME:-$HOME/.config}"
    local unit_dir="$cfg_home/systemd/user"
    if [[ -f "$updater_src" ]]; then
        log "Installing Clarity Updater to $HOME/.local/bin/clarity-updater"
        run mkdir -p "$HOME/.local/bin"
        run install -Dm755 "$updater_src" "$HOME/.local/bin/clarity-updater"
    fi
    if [[ -f "$service_src" ]]; then
        log "Installing clarity-update-check.service to $unit_dir/clarity-update-check.service"
        run mkdir -p "$unit_dir"
        run install -Dm644 "$service_src" "$unit_dir/clarity-update-check.service"
    fi
    if [[ -f "$timer_src" ]]; then
        log "Installing clarity-update-check.timer to $unit_dir/clarity-update-check.timer"
        run mkdir -p "$unit_dir"
        run install -Dm644 "$timer_src" "$unit_dir/clarity-update-check.timer"
    fi
    if [[ "$DRY_RUN" != "true" && -x "$HOME/.local/bin/clarity-updater" ]] && command -v python3 >/dev/null 2>&1; then
        "$HOME/.local/bin/clarity-updater" init-config --merge >/dev/null 2>&1 || true
    fi
}

deploy_pkg_manager() {
    local pkg_src="$SCRIPT_DIR/scripts/pkg"
    [[ -f "$pkg_src" ]] || return
    log "Installing Clarity pkg (dnf + deb/Arch converter wrapper) to $HOME/.local/bin/pkg"
    run mkdir -p "$HOME/.local/bin"
    run install -Dm755 "$pkg_src" "$HOME/.local/bin/pkg"
    local fpm_bin
    fpm_bin="$(find_installed_fpm || true)"
    if [[ -n "$fpm_bin" && "$fpm_bin" != "$HOME/.local/bin/fpm" ]]; then
        run ln -sfn "$fpm_bin" "$HOME/.local/bin/fpm"
    fi
}

activate_autostart_session() {
    command -v systemctl >/dev/null 2>&1 || return 0
    if ! systemctl --user list-units >/dev/null 2>&1; then
        warn "systemctl --user is unreachable; clarity-session.target will start at next login."
        return 0
    fi
    try systemctl --user daemon-reload
    if [[ -n "${HYPRLAND_INSTANCE_SIGNATURE:-}" && -n "${WAYLAND_DISPLAY:-}" ]]; then
        export XDG_CURRENT_DESKTOP="Hyprland"
        export XDG_SESSION_TYPE="wayland"
        if command -v dbus-update-activation-environment >/dev/null 2>&1; then
            try dbus-update-activation-environment --systemd WAYLAND_DISPLAY XDG_CURRENT_DESKTOP XDG_SESSION_TYPE HYPRLAND_INSTANCE_SIGNATURE DISPLAY PATH
        fi
        try systemctl --user import-environment WAYLAND_DISPLAY XDG_CURRENT_DESKTOP XDG_SESSION_TYPE HYPRLAND_INSTANCE_SIGNATURE DISPLAY PATH
    fi
    local unit_dir="${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user"
    if [[ -f "$unit_dir/clarity-update-check.timer" ]]; then
        log "Enabling clarity-update-check.timer (daily background update check)"
        try systemctl --user enable --now clarity-update-check.timer
    fi
    if [[ -n "${HYPRLAND_INSTANCE_SIGNATURE:-}" && -n "${WAYLAND_DISPLAY:-}" ]]; then
        log "Starting clarity-session.target (pulls graphical-session.target and xdg-desktop-autostart.target)"
        try systemctl --user start --no-block clarity-session.target
    fi
}

deploy_hypr() {
    resolve_live_hyprland_env
    log "Deploying Hyprland configuration to $HYPR_DIR"
    run mkdir -p "$HYPR_DIR/scripts"

    local rendered_lua="$TMP_DIR/hyprland.lua"
    sed "s/^local cmd      = \"SUPER\"/local cmd      = \"$CMD_KEY\"/" \
        "$SCRIPT_DIR/hypr/hyprland.lua" > "$rendered_lua"
    grep -q "local cmd      = \"$CMD_KEY\"" "$rendered_lua" \
        || warn "Could not set --cmd-key $CMD_KEY in hyprland.lua; keeping SUPER."

    # Hyprland prefers hyprland.conf when both files exist. Move an old
    # hyprlang config aside so the Lua config is the active one.
    backup_file "$HYPR_DIR/hyprland.conf"
    backup_file "$HYPR_DIR/hyprland.lua" "$rendered_lua"
    backup_file "$HYPR_DIR/hyprlock.conf" "$SCRIPT_DIR/hypr/hyprlock.conf"
    backup_file "$HYPR_DIR/hyprpaper.conf"

    if [[ "$DRY_RUN" == "true" ]]; then
        printf '  [dry-run] install %s (cmd=%s) -> %s\n' "$SCRIPT_DIR/hypr/hyprland.lua" "$CMD_KEY" "$HYPR_DIR/hyprland.lua"
    else
        cp -f "$rendered_lua" "$HYPR_DIR/hyprland.lua"
    fi

    run cp -f "$SCRIPT_DIR/hypr/hyprlock.conf" "$HYPR_DIR/hyprlock.conf"
    run cp -f "$SCRIPT_DIR/hypr/scripts/touchpad-toggle.sh" "$HYPR_DIR/scripts/touchpad-toggle.sh"
    run chmod 755 "$HYPR_DIR/scripts/touchpad-toggle.sh"
    run cp -f "$SCRIPT_DIR/hypr/scripts/refresh-cycle.sh" "$HYPR_DIR/scripts/refresh-cycle.sh"
    run chmod 755 "$HYPR_DIR/scripts/refresh-cycle.sh"

    deploy_hypr_hardware_overrides
    deploy_wallpaper
    configure_csd_buttons
}

# Detect GPU vendor / virtualization / system keyboard layout and write small
# drop-in files (~/.config/hypr/gpu.lua, input.lua) that hyprland.lua loads
# last. User-authored files (without the auto-generated header) are preserved.
deploy_hypr_hardware_overrides() {
    local drm_root="${CLARITY_DRM_SYSFS:-/sys/class/drm}"
    local gpu_file="$HYPR_DIR/gpu.lua"
    local virt=""
    if [[ -n "${CLARITY_VIRT_OVERRIDE+x}" ]]; then
        virt="$CLARITY_VIRT_OVERRIDE"
    elif command -v systemd-detect-virt >/dev/null 2>&1; then
        virt="$(systemd-detect-virt 2>/dev/null || true)"
        [[ "$virt" == "none" ]] && virt=""
    fi

    local has_nvidia=false has_amd=false has_intel=false vf v
    for vf in "$drm_root"/card*/device/vendor; do
        [[ -r "$vf" ]] || continue
        v="$(tr '[:upper:]' '[:lower:]' < "$vf" 2>/dev/null | tr -d '[:space:]')"
        case "$v" in
            0x10de) has_nvidia=true ;;
            0x1002) has_amd=true ;;
            0x8086) has_intel=true ;;
        esac
    done

    local gpu_content=""
    if [[ -n "$virt" ]]; then
        gpu_content="-- clarity-auto-generated (vm: ${virt})
-- Disable blur, shadows and xray in virtualized environments for smooth rendering.
hl.config({
    decoration = {
        dim_inactive = false,
        shadow = { enabled = false },
        blur = { enabled = false },
    },
    render = { direct_scanout = 0 },
})
hl.layer_rule({
    name = \"clarity-vm-no-blur\",
    match = { namespace = \"clarity-.*\" },
    blur = false,
    xray = false,
})
"
    elif [[ "$has_nvidia" == "true" ]]; then
        gpu_content="-- clarity-auto-generated (gpu: nvidia)
-- NVIDIA Wayland environment & compositor safeguards.
hl.env(\"LIBVA_DRIVER_NAME\", \"nvidia\")
hl.env(\"__GLX_VENDOR_LIBRARY_NAME\", \"nvidia\")
hl.env(\"GBM_BACKEND\", \"nvidia-drm\")
hl.env(\"NVD_BACKEND\", \"direct\")
hl.config({
    cursor = { no_hardware_cursors = 2 },
    render = { direct_scanout = 0 },
})
"
    elif [[ "$has_amd" == "true" && "$has_intel" == "false" ]]; then
        gpu_content="-- clarity-auto-generated (gpu: amd)
-- Use hardware cursors on AMD (software cursor workaround is Intel-only).
hl.config({
    cursor = { no_hardware_cursors = 2 },
})
"
    fi

    if [[ -n "$gpu_content" ]]; then
        if [[ ! -e "$gpu_file" ]] || head -n 1 "$gpu_file" 2>/dev/null | grep -q '^-- clarity-auto-generated'; then
            if [[ "$DRY_RUN" == "true" ]]; then
                log "[dry-run] Would write hardware profile to $gpu_file"
            else
                printf '%s' "$gpu_content" > "$gpu_file"
                log "Wrote hardware GPU/VM profile: $gpu_file"
            fi
        fi
    fi

    # Preserve non-US X11 keyboard layout if the system already configured one.
    local input_file="$HYPR_DIR/input.lua"
    if [[ ! -e "$input_file" ]]; then
        local kb=""
        if [[ -n "${CLARITY_KB_LAYOUT_OVERRIDE+x}" ]]; then
            kb="$CLARITY_KB_LAYOUT_OVERRIDE"
        elif command -v localectl >/dev/null 2>&1; then
            kb="$(localectl status 2>/dev/null | awk -F': *' '/X11 Layout:/{print $2; exit}' | tr -d '[:space:]')"
        fi
        if [[ -n "$kb" && "$kb" != "us" && "$kb" != "(unset)" && "$kb" != "n/a" && "$kb" =~ ^[A-Za-z0-9,_+-]+$ ]]; then
            if [[ "$DRY_RUN" == "true" ]]; then
                log "[dry-run] Would write keyboard layout ($kb) to $input_file"
            else
                printf -- '-- clarity-auto-generated (kb_layout: %s)\nhl.config({ input = { kb_layout = "%s" } })\n' \
                    "$kb" "$kb" > "$input_file"
                log "Preserved system keyboard layout '$kb' in $input_file"
            fi
        fi
    fi
}

configure_csd_buttons() {
    # Fedora/GNOME defaults org.gnome.desktop.wm.preferences button-layout to
    # 'appmenu:close', hiding minimize/maximize CSD buttons in Wayland apps
    # (Chrome, Electron, Firefox, GTK3/4). Ensure – □ × are always enabled.
    local layout="appmenu:minimize,maximize,close"
    if command -v gsettings >/dev/null 2>&1; then
        try gsettings set org.gnome.desktop.wm.preferences button-layout "$layout"
    fi
    local ini
    for ini in "$HOME/.config/gtk-3.0/settings.ini" "$HOME/.config/gtk-4.0/settings.ini"; do
        if [[ "$DRY_RUN" == "true" ]]; then
            printf '  [dry-run] ensure gtk-decoration-layout=%s in %s\n' "$layout" "$ini"
            continue
        fi
        mkdir -p "$(dirname "$ini")"
        if [[ ! -f "$ini" ]]; then
            printf '[Settings]\ngtk-decoration-layout=%s\n' "$layout" > "$ini"
        elif grep -q '^gtk-decoration-layout=' "$ini"; then
            sed -i "s|^gtk-decoration-layout=.*|gtk-decoration-layout=$layout|" "$ini"
        elif grep -q '^\[Settings\]' "$ini"; then
            printf 'gtk-decoration-layout=%s\n' "$layout" >> "$ini"
        else
            printf '\n[Settings]\ngtk-decoration-layout=%s\n' "$layout" >> "$ini"
        fi
    done
}

deploy_wallpaper() {
    local wall_dir="$HYPR_DIR/wallpapers"
    local conf="$HYPR_DIR/hyprpaper.conf"
    local wall="$WALLPAPER"

    run mkdir -p "$wall_dir"

    if [[ -z "$wall" ]]; then
        # Keep the wallpaper already configured (the original was moved to
        # .bak.$TS by deploy_hypr before this runs). Supports both hyprpaper
        # 0.8+ `path = ...` blocks and legacy `wallpaper = MON,PATH` lines.
        local f cand
        for f in "$conf" "$conf.bak.$TS"; do
            [[ -f "$f" ]] || continue
            cand="$(awk '
                /^[[:space:]]*#/ { next }
                /^[[:space:]]*path[[:space:]]*=/ {
                    sub(/^[[:space:]]*path[[:space:]]*=[[:space:]]*/, "")
                    sub(/[[:space:]]*$/, "")
                    if (length($0) > 0) { print; exit }
                }
                /^[[:space:]]*wallpaper[[:space:]]*=.*,/ {
                    sub(/^[[:space:]]*wallpaper[[:space:]]*=[^,]*,[[:space:]]*/, "")
                    sub(/^(contain|tile|cover):/, "")
                    sub(/[[:space:]]*$/, "")
                    if (length($0) > 0) { print; exit }
                }
            ' "$f")"
            cand="${cand#\"}"
            cand="${cand%\"}"
            cand="${cand#\'}"
            cand="${cand%\'}"
            if [[ "$cand" == \~/* ]]; then
                cand="$HOME/${cand#\~/}"
            elif [[ "$cand" == \~ ]]; then
                cand="$HOME"
            fi
            if [[ -n "$cand" && -f "$cand" ]]; then
                wall="$cand"
                break
            fi
        done
    fi
    if [[ -z "$wall" ]]; then
        wall="$(find "$wall_dir" -maxdepth 1 -type f \
            \( -iname '*.png' -o -iname '*.jpg' -o -iname '*.jpeg' -o -iname '*.webp' \) \
            2>/dev/null | sort | head -n1 || true)"
    fi

    local monitors=()
    if command -v hyprctl >/dev/null 2>&1 && [[ -n "${HYPRLAND_INSTANCE_SIGNATURE:-}" ]]; then
        mapfile -t monitors < <(hyprctl monitors -j 2>/dev/null | jq -r '.[].name' 2>/dev/null || true)
    fi

    if [[ "$DRY_RUN" == "true" ]]; then
        printf '  [dry-run] write %s (wallpaper: %s, monitors: %s)\n' \
            "$conf" "${wall:-none}" "${monitors[*]:-wildcard}"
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
        elif [[ -n "$wall" ]]; then
            # Non-Hyprland session: preserve existing wallpaper { ... } blocks
            # when --wallpaper was not explicitly overridden, otherwise write a
            # wildcard monitor block so the wallpaper still loads at login.
            if [[ -z "$WALLPAPER" && -f "$conf.bak.$TS" ]] \
                    && grep -Eq '^[[:space:]]*wallpaper[[:space:]]*\{' "$conf.bak.$TS"; then
                awk '
                    /^[[:space:]]*wallpaper[[:space:]]*\{/ { in_blk = 1; printf "\n" }
                    in_blk { print }
                    in_blk && /\}/ { in_blk = 0 }
                ' "$conf.bak.$TS"
            else
                printf '\nwallpaper {\n    monitor =\n    path = %s\n    fit_mode = cover\n}\n' "$wall"
            fi
        fi
    } > "$conf"

    if [[ -n "$wall" && -n "${HYPRLAND_INSTANCE_SIGNATURE:-}" ]] \
            && command -v hyprctl >/dev/null 2>&1 \
            && pgrep -u "$USER" -x hyprpaper >/dev/null 2>&1; then
        local m
        if (( ${#monitors[@]} > 0 )); then
            for m in "${monitors[@]}"; do
                hyprctl hyprpaper wallpaper "${m},${wall}" >/dev/null 2>&1 || true
            done
        else
            hyprctl hyprpaper wallpaper ",${wall}" >/dev/null 2>&1 || true
        fi
        log "Applied wallpaper to running hyprpaper: $wall"
    fi

    if [[ -z "$wall" ]]; then
        warn "No wallpaper found. Put an image in $wall_dir and pick it in Settings."
    elif (( ${#monitors[@]} == 0 )); then
        log "No running Hyprland monitor list; wrote fallback wallpaper config for $wall."
    fi
}

deploy_quickshell() {
    log "Deploying Quickshell configuration to $QS_DIR"
    if [[ -d "$QS_DIR" && ! -L "$QS_DIR" ]] && diff -rq "$SCRIPT_DIR/quickshell" "$QS_DIR" >/dev/null 2>&1; then
        log "Unchanged $QS_DIR; skipping backup and copy."
        return 0
    fi
    if [[ -e "$QS_DIR" || -L "$QS_DIR" ]]; then
        log "Backing up existing $QS_DIR -> $QS_DIR.bak.$TS"
        run mv -f "$QS_DIR" "$QS_DIR.bak.$TS"
    fi
    run mkdir -p "$QS_DIR"
    run cp -a "$SCRIPT_DIR/quickshell/." "$QS_DIR/"

    # Keep at most the 3 most recent Quickshell backups so incremental updates
    # never accumulate stale backup directories.
    if [[ "$DRY_RUN" != "true" ]]; then
        local qs_parent qs_base baks=() idx
        qs_parent="$(dirname "$QS_DIR")"
        qs_base="$(basename "$QS_DIR")"
        mapfile -t baks < <(find "$qs_parent" -maxdepth 1 -name "${qs_base}.bak.*" 2>/dev/null | sort -r || true)
        if (( ${#baks[@]} > 3 )); then
            for (( idx = 3; idx < ${#baks[@]}; idx++ )); do
                rm -rf -- "${baks[$idx]}"
            done
        fi
    fi
}

configure_gtk_decorations() {
    # Wayland GTK/Chromium/Electron apps read gtk-decoration-layout from
    # settings.ini when no XSETTINGS daemon is running (gsettings alone is
    # often ignored on Fedora). Preserve any layout the user already chose.
    local cfg_root="${CLARITY_GTK_CONFIG_DIR:-${XDG_CONFIG_HOME:-$HOME/.config}}"
    local layout="appmenu:minimize,maximize,close"
    local ver dir ini tmp

    log "Configuring GTK window buttons (minimize/maximize/close)"
    for ver in gtk-3.0 gtk-4.0; do
        dir="$cfg_root/$ver"
        ini="$dir/settings.ini"
        if [[ -f "$ini" ]] && grep -Eq '^[[:space:]]*gtk-decoration-layout[[:space:]]*=' "$ini"; then
            log "Keeping the existing gtk-decoration-layout in $ini"
            continue
        fi
        if [[ "$DRY_RUN" == "true" ]]; then
            printf '  [dry-run] set gtk-decoration-layout=%s in %s\n' "$layout" "$ini"
            continue
        fi
        mkdir -p "$dir"
        if [[ -f "$ini" ]] && grep -Eq '^[[:space:]]*\[Settings\][[:space:]]*$' "$ini"; then
            tmp="$TMP_DIR/${ver}-settings.ini"
            awk -v line="gtk-decoration-layout=$layout" '
                { print }
                !inserted && /^[[:space:]]*\[Settings\][[:space:]]*$/ {
                    print line
                    inserted = 1
                }
            ' "$ini" > "$tmp"
            mv -f "$tmp" "$ini"
        else
            local need_nl=false
            [[ -f "$ini" && -s "$ini" ]] && need_nl=true
            {
                [[ "$need_nl" == "true" ]] && printf '\n'
                printf '[Settings]\ngtk-decoration-layout=%s\n' "$layout"
            } >> "$ini"
        fi
    done
}

upsert_profile_autostart() {
    # Prepend an idempotent Clarity Shell Hyprland tty1 autostart block at the
    # top of a login profile file (before any `. ~/.bashrc` that might exec an
    # interactive subshell like fish).
    local target="$1" block="$2"
    local start_mark="# >>> Clarity Shell Hyprland autostart >>>"
    local end_mark="# <<< Clarity Shell Hyprland autostart <<<"

    if [[ "$DRY_RUN" == "true" ]]; then
        printf '  [dry-run] update Hyprland tty1 autostart block in %s\n' "$target"
        return 0
    fi

    mkdir -p "$(dirname "$target")"
    local existing="" tmp="$TMP_DIR/profile-autostart.$$"
    if [[ -f "$target" ]]; then
        existing="$(awk -v s="$start_mark" -v e="$end_mark" '
            $0 == s { skip = 1; next }
            $0 == e { skip = 0; next }
            !skip { print }
        ' "$target")"
        # Trim leading blank lines left behind by a previous block.
        existing="$(printf '%s\n' "$existing" | awk 'NF { found = 1 } found { print }')"
    fi

    {
        printf '%s\n' "$block"
        if [[ -n "$existing" ]]; then
            printf '\n%s\n' "$existing"
        fi
    } > "$tmp"
    mv -f "$tmp" "$target"
}

configure_hyprland_autostart() {
    [[ "$AUTOSTART_HYPRLAND" == "true" ]] || return 0
    local home_dir="${CLARITY_PROFILE_HOME:-$HOME}"
    local login_shell="${CLARITY_LOGIN_SHELL:-}"
    if [[ -z "$login_shell" ]] && command -v getent >/dev/null 2>&1; then
        login_shell="$(getent passwd "$(id -un)" 2>/dev/null | cut -d: -f7 || true)"
    fi
    [[ -n "$login_shell" ]] || login_shell="${SHELL:-/bin/bash}"

    local posix_block
    posix_block="$(cat <<'EOF'
# >>> Clarity Shell Hyprland autostart >>>
if [ -z "${WAYLAND_DISPLAY:-}" ] && [ -z "${DISPLAY:-}" ] && [ -z "${SSH_CONNECTION:-}" ] && [ "${XDG_VTNR:-}" = "1" ]; then
    export PATH="$HOME/.local/bin:$PATH"
    if command -v start-hyprland >/dev/null 2>&1; then
        exec start-hyprland
    elif command -v Hyprland >/dev/null 2>&1; then
        exec Hyprland
    fi
fi
# <<< Clarity Shell Hyprland autostart <<<
EOF
)"

    log "Configuring tty1 automatic Hyprland launch in login profile"
    upsert_profile_autostart "$home_dir/.bash_profile" "$posix_block"

    if [[ "$login_shell" == */zsh || -f "$home_dir/.zprofile" ]]; then
        upsert_profile_autostart "$home_dir/.zprofile" "$posix_block"
    fi

    if [[ "$login_shell" == */fish ]]; then
        local fish_block
        fish_block="$(cat <<'EOF'
# >>> Clarity Shell Hyprland autostart >>>
if status is-login; and test -z "$WAYLAND_DISPLAY" -a -z "$DISPLAY" -a -z "$SSH_CONNECTION" -a "$XDG_VTNR" = "1"
    fish_add_path -p "$HOME/.local/bin"
    if type -q start-hyprland
        exec start-hyprland
    else if type -q Hyprland
        exec Hyprland
    end
end
# <<< Clarity Shell Hyprland autostart <<<
EOF
)"
        upsert_profile_autostart "$home_dir/.config/fish/config.fish" "$fish_block"
    fi
}

configure_tty1_autologin() {
    [[ "$AUTOSTART_HYPRLAND" == "true" ]] || return 0
    local dropin_dir="${CLARITY_AUTOLOGIN_DIR:-/etc/systemd/system/getty@tty1.service.d}"
    local dropin_file="$dropin_dir/clarity-autologin.conf"
    local user="${CLARITY_AUTOLOGIN_USER:-$(id -un)}"
    local agetty_bin=""

    # Skip when a display manager is already enabled so tty1 does not conflict.
    if [[ -z "${CLARITY_AUTOLOGIN_DIR:-}" ]] && command -v systemctl >/dev/null 2>&1; then
        local dm
        for dm in sddm.service gdm.service lightdm.service greetd.service ly.service lxdm.service xdm.service; do
            if systemctl is-enabled "$dm" >/dev/null 2>&1; then
                log "Display manager $dm is enabled; skipping getty@tty1 autologin (tty1 profile launch is still configured)."
                return 0
            fi
        done
    fi

    agetty_bin="$(command -v agetty 2>/dev/null || true)"
    if [[ -z "$agetty_bin" ]]; then
        local p
        for p in /usr/sbin/agetty /usr/bin/agetty /sbin/agetty; do
            [[ -x "$p" ]] && { agetty_bin="$p"; break; }
        done
    fi
    [[ -n "$agetty_bin" ]] || agetty_bin="/usr/sbin/agetty"

    log "Configuring getty@tty1 autologin for $user (protected by Clarity Boot LockScreen)"
    if [[ "$DRY_RUN" == "true" ]]; then
        printf '  [dry-run] write %s (agetty=%s, user=%s)\n' "$dropin_file" "$agetty_bin" "$user"
        return 0
    fi

    local tmp="$TMP_DIR/clarity-autologin.conf"
    cat > "$tmp" <<EOF
# Managed by Clarity Shell install.sh
# Auto-login on tty1 so boot lands directly in Hyprland with Clarity Shell's
# frame-1 WlSessionLock PAM LockScreen gate (CLARITY_LOCK_ON_START=1).
[Service]
ExecStart=
ExecStart=-${agetty_bin} --noreset --noclear --autologin ${user} - \${TERM}
EOF

    if [[ -n "${CLARITY_AUTOLOGIN_DIR:-}" ]]; then
        mkdir -p "$dropin_dir"
        install -m 644 "$tmp" "$dropin_file"
    else
        as_root mkdir -p "$dropin_dir"
        as_root install -m 644 "$tmp" "$dropin_file"
        if command -v systemctl >/dev/null 2>&1; then
            try_root systemctl daemon-reload
            try_root systemctl enable getty@tty1.service
        fi
    fi
    rm -f "$tmp"
}

deploy_keyd() {
    [[ "$WITH_KEYD" == "true" ]] || return 0
    [[ "$FAMILY" == "fedora" ]] && { warn "Skipping keyd on Fedora (not packaged)."; return 0; }

    log "Installing optional keyd configs."
    as_root mkdir -p /etc/keyd
    if [[ -e /etc/keyd/default.conf || -L /etc/keyd/default.conf ]]; then
        if [[ -f /etc/keyd/default.conf && ! -L /etc/keyd/default.conf ]] \
                && cmp -s /etc/keyd/default.conf "$SCRIPT_DIR/keyd/default.conf"; then
            log "Unchanged /etc/keyd/default.conf; skipping backup."
        else
            log "Backing up /etc/keyd/default.conf -> /etc/keyd/default.conf.bak.$TS"
            as_root mv -f /etc/keyd/default.conf "/etc/keyd/default.conf.bak.$TS"
        fi
    fi
    as_root cp -f "$SCRIPT_DIR/keyd/default.conf" /etc/keyd/default.conf

    run mkdir -p "$HOME/.config/keyd"
    backup_file "$HOME/.config/keyd/app.conf" "$SCRIPT_DIR/keyd/app.conf"
    run cp -f "$SCRIPT_DIR/keyd/app.conf" "$HOME/.config/keyd/app.conf"

    try_root systemctl enable keyd
    try_root systemctl reload-or-restart keyd

    if [[ "$CMD_KEY" == "ALT" ]]; then
        warn "keyd default.conf enables [alt] word-jump (Alt+Left/Right -> Ctrl+Left/Right), which may conflict with --cmd-key ALT. Edit /etc/keyd/default.conf if needed."
    else
        log "keyd note: /etc/keyd/default.conf enables [alt] word-jump by default (conflicts if you later switch to --cmd-key ALT)."
    fi
    log "keyd note: ~/.config/keyd/app.conf requires adding your user to the 'keyd' group and running 'keyd-application-mapper' in your session."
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
        log "Would write /etc/sudoers.d/clarity-nmcli: $user ALL=(root) NOPASSWD: $cmds"
        return 0
    fi
    [[ -n "$visudo_bin" ]] || { warn "visudo not found; skipping nmcli sudoers rule."; return 0; }

    tmp="$TMP_DIR/clarity-nmcli.sudoers"
    printf '%s ALL=(root) NOPASSWD: %s\n' "$user" "$cmds" > "$tmp"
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
    try_root udevadm trigger --subsystem-match=input --action=change
}

deploy_pam_lock() {
    local pam_dir="${CLARITY_PAM_DIR:-/etc/pam.d}"
    local dst="$pam_dir/clarity-lock"
    [[ -d "$pam_dir" ]] || return 0
    if [[ -f "$pam_dir/system-auth" ]]; then
        log "Installing PAM lock profile to $dst (system-auth)"
        as_root install -Dm644 "$SCRIPT_DIR/system/clarity-lock.pam" "$dst"
    elif [[ -f "$pam_dir/common-auth" ]]; then
        log "Installing PAM lock profile to $dst (common-auth)"
        if [[ "$DRY_RUN" == "true" ]]; then
            printf '  [dry-run] write @include common-auth -> %s\n' "$dst"
        else
            printf '#%%PAM-1.0\n@include common-auth\n' | as_root tee "$dst" >/dev/null
            as_root chmod 644 "$dst"
        fi
    fi
}

# ---------------------------------------------------------------------------
# services and legacy conflict cleanup
# ---------------------------------------------------------------------------
enable_services() {
    local u
    for u in NetworkManager bluetooth upower power-profiles-daemon tuned-ppd; do
        if systemctl list-unit-files "$u.service" >/dev/null 2>&1; then
            try_root systemctl enable --now "$u.service"
        fi
    done
    # NetworkManager only loads NetworkManager-wifi and its plugins at start.
    # If it was already running before the package list was installed (common
    # on a desktop), enable --now leaves the adapter as NMDeviceGeneric with
    # NM-PLUGIN-MISSING, and the shell reports no Wi-Fi device. Restart it
    # after installation so a newly installed plugin is picked up.
    for u in NetworkManager bluetooth; do
        if systemctl list-unit-files "$u.service" >/dev/null 2>&1; then
            try_root systemctl try-restart "$u.service"
        fi
    done
    for u in pipewire pipewire-pulse wireplumber; do
        if systemctl --user list-unit-files "$u.service" >/dev/null 2>&1; then
            try systemctl --user enable --now "$u.service"
        fi
    done
    if systemctl --user list-unit-files hyprpolkitagent.service >/dev/null 2>&1; then
        try systemctl --user enable hyprpolkitagent.service
    fi
}

retire_legacy_services() {
    # Clarity owns notifications, the tray, the idle policy and the lock
    # screen. A second owner of org.freedesktop.Notifications sends toasts to
    # the wrong place; a live bar/idle daemon fights the QML shell.
    local legacy=(swaync waybar hypridle nm-applet blueman-applet blueman-tray dunst mako)
    local name pid
    for name in "${legacy[@]}"; do
        pid="$(pgrep -u "$USER" -x "$name" 2>/dev/null | tr '\n' ' ' || true)"
        if [[ -n "$pid" ]]; then
            log "Stopping legacy ${name} (pid ${pid% }); Clarity provides this now."
            run pkill -u "$USER" -x "$name" || true
        fi
    done

    local entry user_entry
    for entry in "${legacy[@]}" blueman; do
        user_entry="$HOME/.config/autostart/${entry}.desktop"
        if [[ -f "$user_entry" ]] \
                && ! grep -Eq '^[[:space:]]*Hidden[[:space:]]*=[[:space:]]*true[[:space:]]*$' "$user_entry"; then
            log "Disabling autostart for ${entry}"
            run mv "$user_entry" "${user_entry}.clarity-disabled"
        fi
    done

    # Mask system-wide /etc/xdg/autostart entries via user Hidden=true overrides.
    local xdg_legacy=(nm-applet blueman swaync dunst mako waybar hypridle)
    local override
    for entry in "${xdg_legacy[@]}"; do
        if [[ -f "/etc/xdg/autostart/${entry}.desktop" ]]; then
            override="$HOME/.config/autostart/${entry}.desktop"
            if [[ -f "$override" ]] \
                    && grep -Eq '^[[:space:]]*Hidden[[:space:]]*=[[:space:]]*true[[:space:]]*$' "$override"; then
                continue
            fi
            log "Masking system autostart /etc/xdg/autostart/${entry}.desktop via $override"
            run mkdir -p "$HOME/.config/autostart"
            if [[ "$DRY_RUN" == "true" ]]; then
                printf '  [dry-run] write %s (Hidden=true)\n' "$override"
            else
                printf '[Desktop Entry]\nType=Application\nName=%s\nHidden=true\n' "$entry" > "$override"
            fi
        fi
    done

    local unit
    if command -v systemctl >/dev/null 2>&1 && systemctl --user list-units >/dev/null 2>&1; then
        for unit in waybar.service hypridle.service swaync.service dunst.service mako.service \
                    blueman-applet.service xfce4-notifyd.service; do
            if systemctl --user list-unit-files "$unit" 2>/dev/null | grep -q "^${unit}[[:space:]]"; then
                log "Masking legacy user unit ${unit} (blocks D-Bus auto-activation)"
                try systemctl --user mask --now "$unit"
            fi
        done
    else
        warn "systemctl --user is unreachable; cannot mask legacy user units (waybar, hypridle, swaync, dunst, mako, blueman-applet, xfce4-notifyd)."
        warn "Rerun from a logged-in desktop session or mask any conflicting units manually."
    fi

    # Warn about non-systemd D-Bus org.freedesktop.Notifications providers that
    # systemd masking cannot stop from auto-activating.
    local dbus_dir="/usr/share/dbus-1/services"
    local svc
    if [[ -d "$dbus_dir" ]]; then
        while IFS= read -r svc; do
            [[ -n "$svc" ]] || continue
            if ! grep -Eq '^[[:space:]]*SystemdService[[:space:]]*=' "$svc" 2>/dev/null; then
                warn "Non-systemd D-Bus notification service found: $svc"
                warn "  It may compete with Clarity Shell for org.freedesktop.Notifications; remove or override it if toasts go missing."
            fi
        done < <(grep -rlE '^[[:space:]]*Name[[:space:]]*=[[:space:]]*org\.freedesktop\.Notifications[[:space:]]*$' "$dbus_dir" 2>/dev/null || true)
    fi
}

# ---------------------------------------------------------------------------
# legacy plugin/watchdog retirement and clarity-wm hot-reload
# ---------------------------------------------------------------------------
HYPR_RUNNING_VER=""
HYPR_DISK_VER=""

hyprland_matches_running() {
    # Compare .abiHash // .commit between the running Hyprland session and the
    # installed binary on disk. Returns 0 on match (or if check is unavailable)
    # and 1 on mismatch, setting HYPR_RUNNING_VER / HYPR_DISK_VER.
    HYPR_RUNNING_VER=""
    HYPR_DISK_VER=""
    [[ -n "${HYPRLAND_INSTANCE_SIGNATURE:-}" ]] || return 0
    command -v hyprctl >/dev/null 2>&1 || return 0
    command -v Hyprland >/dev/null 2>&1 || return 0
    command -v jq >/dev/null 2>&1 || return 0

    local running_json disk_json running_id disk_id
    running_json="$(hyprctl version -j 2>/dev/null || true)"
    disk_json="$(Hyprland --version-json 2>/dev/null || true)"
    [[ -n "$running_json" && -n "$disk_json" ]] || return 0

    running_id="$(printf '%s' "$running_json" | jq -r '((.abiHash // "") | select(length > 0)) // ((.commit // "") | select(length > 0)) // empty' 2>/dev/null || true)"
    disk_id="$(printf '%s' "$disk_json" | jq -r '((.abiHash // "") | select(length > 0)) // ((.commit // "") | select(length > 0)) // empty' 2>/dev/null || true)"
    if [[ -n "$running_id" && -n "$disk_id" && "$running_id" != "$disk_id" ]]; then
        HYPR_RUNNING_VER="$(printf '%s' "$running_json" | jq -r '.version // "unknown"' 2>/dev/null || echo "unknown")"
        HYPR_DISK_VER="$(printf '%s' "$disk_json" | jq -r '.version // "unknown"' 2>/dev/null || echo "unknown")"
        return 1
    fi
    return 0
}

find_legacy_watchdog_pids() {
    local pid cmd
    local candidates=()
    mapfile -t candidates < <(pgrep -u "$USER" -f 'clarity-shell-watchdog\.sh' 2>/dev/null || true)
    for pid in "${candidates[@]}"; do
        [[ -n "$pid" && "$pid" != "$$" ]] || continue
        cmd="$(tr '\0' ' ' < "/proc/$pid/cmdline" 2>/dev/null || true)"
        [[ "$cmd" == *"clarity-shell-watchdog.sh"* ]] || continue
        [[ "$cmd" == *"install.sh"* ]] && continue
        printf '%s\n' "$pid"
    done
}

retire_legacy_wm_and_watchdog() {
    # Stop legacy clarity-shell-watchdog.sh from older branches so start_shell()
    # does not race with it and spawn duplicate quickshell instances.
    local wd_pids=()
    mapfile -t wd_pids < <(find_legacy_watchdog_pids)
    if (( ${#wd_pids[@]} > 0 )); then
        log "Stopping legacy clarity-shell-watchdog.sh (pids: ${wd_pids[*]})."
        if [[ "$DRY_RUN" == "true" ]]; then
            run kill -TERM "${wd_pids[@]}"
        else
            kill -TERM "${wd_pids[@]}" 2>/dev/null || true
        fi
    fi
    if [[ -f "$HYPR_DIR/scripts/clarity-shell-watchdog.sh" ]]; then
        log "Removing legacy $HYPR_DIR/scripts/clarity-shell-watchdog.sh"
        run rm -f "$HYPR_DIR/scripts/clarity-shell-watchdog.sh"
    fi

    # Disable legacy hyprbars in hyprpm (superseded by native clarity-wm.so
    # titlebars) so `hyprpm reload -n` at login will not load a second bar.
    local hyprpm_bin
    hyprpm_bin="$(command -v hyprpm || true)"
    if [[ -n "$hyprpm_bin" ]] && "$hyprpm_bin" list 2>/dev/null | grep -A1 'Plugin hyprbars' | grep -q 'enabled:.*true'; then
        log "Disabling legacy hyprbars plugin in hyprpm (superseded by clarity-wm.so)."
        try "$hyprpm_bin" disable hyprbars
    fi

    # Unload legacy clarity-minimize.so / hyprbars.so from the live Hyprland
    # session before loading clarity-wm.so.
    if [[ -n "${HYPRLAND_INSTANCE_SIGNATURE:-}" ]] && command -v hyprctl >/dev/null 2>&1; then
        local loaded
        loaded="$(hyprctl plugin list 2>/dev/null || true)"
        if grep -q 'clarity-minimize' <<<"$loaded"; then
            log "Unloading legacy clarity-minimize plugin from Hyprland."
            try hyprctl plugin unload "$HOME/.local/lib/clarity-minimize.so"
        fi
        if grep -q 'hyprbars' <<<"$loaded"; then
            local hb_user hb_so
            hb_user="$(id -un)"
            hb_so="/var/cache/hyprpm/${hb_user}/hyprland-plugins/hyprbars.so"
            if [[ -f "$hb_so" ]]; then
                log "Unloading legacy hyprbars plugin from Hyprland."
                try hyprctl plugin unload "$hb_so"
            fi
        fi
    fi
}

# Validate (or auto-discover) the live Hyprland socket so running install.sh
# from SSH or a stale shell never restarts quickshell with a dead signature.
resolve_live_hyprland_env() {
    local rt="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"
    [[ -d "$rt" ]] || return 0

    if [[ -n "${HYPRLAND_INSTANCE_SIGNATURE:-}" && ! -S "$rt/hypr/$HYPRLAND_INSTANCE_SIGNATURE/.socket.sock" ]]; then
        warn "HYPRLAND_INSTANCE_SIGNATURE ($HYPRLAND_INSTANCE_SIGNATURE) has no live socket; searching for active session."
        unset HYPRLAND_INSTANCE_SIGNATURE
    fi

    if [[ -z "${HYPRLAND_INSTANCE_SIGNATURE:-}" ]]; then
        local sock sig
        sock="$(find "$rt/hypr" -mindepth 2 -maxdepth 2 -type s -name '.socket.sock' -printf '%T@ %p\n' 2>/dev/null | sort -nr | head -n 1 | cut -d' ' -f2- || true)"
        if [[ -n "$sock" && -S "$sock" ]]; then
            export XDG_RUNTIME_DIR="$rt"
            sig="$(basename "$(dirname "$sock")")"
            export HYPRLAND_INSTANCE_SIGNATURE="$sig"
        fi
    fi

    if [[ -n "${HYPRLAND_INSTANCE_SIGNATURE:-}" && -z "${WAYLAND_DISPLAY:-}" ]]; then
        local wd wd_name
        wd="$(find "$rt" -maxdepth 1 -type s -name 'wayland-[0-9]*' -printf '%T@ %p\n' 2>/dev/null | sort -nr | head -n 1 | cut -d' ' -f2- || true)"
        if [[ -n "$wd" && -S "$wd" ]]; then
            wd_name="$(basename "$wd")"
            export WAYLAND_DISPLAY="$wd_name"
        fi
    fi

    if [[ -n "${HYPRLAND_INSTANCE_SIGNATURE:-}" && -z "${DISPLAY:-}" ]]; then
        local xs xname
        xs="$(find /tmp/.X11-unix -maxdepth 1 -type s -user "$(id -u)" -name 'X[0-9]*' 2>/dev/null | sort | head -n 1 || true)"
        if [[ -n "$xs" && -S "$xs" ]]; then
            xname="$(basename "$xs")"
            export DISPLAY=":${xname#X}"
        fi
    fi

    if [[ -n "${HYPRLAND_INSTANCE_SIGNATURE:-}" && -n "${WAYLAND_DISPLAY:-}" ]]; then
        export XDG_CURRENT_DESKTOP="Hyprland"
        export XDG_SESSION_TYPE="wayland"
    fi
}

# Load (or hot-reload) clarity-wm.so into the running Hyprland session when the
# on-disk binary ABI matches the running compositor.
ensure_wm_plugin_loaded() {
    local out="$HOME/.local/lib/clarity-wm.so"
    local stamp="${XDG_STATE_HOME:-$HOME/.local/state}/clarity/clarity-wm.loaded.sha256"
    local ensure_bin="$HOME/.local/bin/clarity-wm-ensure.sh"
    [[ -f "$out" ]] || return 0
    [[ -n "${HYPRLAND_INSTANCE_SIGNATURE:-}" ]] || return 0
    command -v hyprctl >/dev/null 2>&1 || return 0

    if [[ "$DRY_RUN" == "true" ]]; then
        log "Would load/reload clarity-wm from $out via $ensure_bin --reload"
        return 0
    fi
    if ! hyprland_matches_running; then
        warn "Running Hyprland (${HYPR_RUNNING_VER:-unknown}) ABI/commit differs from installed Hyprland (${HYPR_DISK_VER:-unknown}); skipping hot-load of clarity-wm."
        warn "Log out and back in to load the newly built plugin under Hyprland ${HYPR_DISK_VER:-new}."
        return 0
    fi
    local cur_hash="" prev_hash=""
    if command -v sha256sum >/dev/null 2>&1; then
        cur_hash="$(sha256sum "$out" | awk '{print $1}')"
        [[ -f "$stamp" ]] && prev_hash="$(cat "$stamp" 2>/dev/null || true)"
    fi
    if [[ -n "$cur_hash" && "$cur_hash" == "$prev_hash" ]] \
        && hyprctl clarity ping 2>/dev/null | grep -q 'clarity-wm'; then
        log "clarity-wm already loaded and unchanged; skipping plugin reload."
        return 0
    fi
    if [[ ! -x "$ensure_bin" && -x "$SCRIPT_DIR/scripts/clarity-wm-ensure.sh" ]]; then
        ensure_bin="$SCRIPT_DIR/scripts/clarity-wm-ensure.sh"
    fi
    if [[ -x "$ensure_bin" ]]; then
        log "Loading/reloading clarity-wm via $ensure_bin --reload"
        if ! "$ensure_bin" --reload; then
            warn "clarity-wm-ensure.sh --reload reported failure for $out"
        fi
        return 0
    fi
    if hyprctl plugin list 2>/dev/null | grep -q 'clarity-wm'; then
        log "Reloading clarity-wm from $out"
        try hyprctl plugin unload "$out"
    else
        log "Loading clarity-wm from $out"
    fi
    try hyprctl plugin load "$out"
    if [[ -n "$cur_hash" ]] && hyprctl clarity ping 2>/dev/null | grep -q 'clarity-wm'; then
        mkdir -p "$(dirname "$stamp")"
        printf '%s\n' "$cur_hash" > "$stamp"
    fi
}

# ---------------------------------------------------------------------------
# start / reload
# ---------------------------------------------------------------------------
find_clarity_shell_pids() {
    local pid cmd
    local candidates=()
    mapfile -t candidates < <(
        {
            pgrep -u "$USER" -x quickshell 2>/dev/null || true
            pgrep -u "$USER" -x qs 2>/dev/null || true
        } | sort -u
    )
    for pid in "${candidates[@]}"; do
        [[ -n "$pid" && "$pid" != "$$" ]] || continue
        cmd="$(tr '\0' ' ' < "/proc/$pid/cmdline" 2>/dev/null || true)"
        # Exclude transient IPC client invocations (`qs ... ipc ...`).
        [[ "$cmd" == *" ipc "* ]] && continue
        if [[ "$cmd" == *"clarity-shell"* || "$cmd" == *"$QS_DIR"* ]]; then
            printf '%s\n' "$pid"
        fi
    done
}

start_shell() {
    if [[ -z "${WAYLAND_DISPLAY:-}" || -z "${HYPRLAND_INSTANCE_SIGNATURE:-}" ]]; then
        log "Not inside a Hyprland session; the shell will start at next login."
        return 0
    fi
    try hyprctl reload

    local pids=()
    mapfile -t pids < <(find_clarity_shell_pids)

    if (( ${#pids[@]} > 0 )) && command -v qs >/dev/null 2>&1; then
        local lock_st=""
        lock_st="$(qs -c clarity-shell ipc call lock status 2>/dev/null || true)"
        if [[ "$lock_st" == "locked" ]]; then
            warn "Screen is currently locked; skipping Clarity Shell restart to protect WlSessionLock."
            warn "Unlock the session and run './install.sh --only reload_session --yes --skip-deps' to reload."
            return 0
        fi
    fi

    if (( ${#pids[@]} > 0 )); then
        # deploy_quickshell() moves the old $QS_DIR aside and creates a new
        # directory inode, which detaches an already-running quickshell's
        # file watcher. Restart cleanly so the live shell always reads the
        # newly deployed QML tree.
        log "Restarting Clarity Shell against the newly deployed QML tree (stopping pids: ${pids[*]})."
        if [[ "$DRY_RUN" == "true" ]]; then
            run kill -TERM "${pids[@]}"
        else
            kill -TERM "${pids[@]}" 2>/dev/null || true
            local i p alive=()
            for (( i = 0; i < 30; i++ )); do
                alive=()
                for p in "${pids[@]}"; do
                    kill -0 "$p" 2>/dev/null && alive+=("$p")
                done
                (( ${#alive[@]} == 0 )) && break
                sleep 0.1
            done
            if (( ${#alive[@]} > 0 )); then
                warn "Clarity Shell did not exit within 3s (pids: ${alive[*]}); sending SIGKILL."
                kill -KILL "${alive[@]}" 2>/dev/null || true
                sleep 0.1
            fi
        fi
    else
        log "Starting Clarity Shell."
    fi
    # Launch via Hyprland's compositor dispatcher so quickshell always inherits
    # the real graphical session environment (DISPLAY, ELECTRON_OZONE_PLATFORM_HINT,
    # GDK_BACKEND, QT_QPA_PLATFORM, fcitx5 IM vars, XDG_SESSION_TYPE=wayland)
    # even when install.sh is invoked from an SSH shell.
    local qs_entry="$QS_DIR/shell.qml"
    local qs_shell_q qs_lua_q
    qs_shell_q="'${qs_entry//\'/\'\\\'\'}'"
    qs_lua_q="quickshell -p ${qs_shell_q}"
    qs_lua_q="${qs_lua_q//\\/\\\\}"
    qs_lua_q="${qs_lua_q//\"/\\\"}"
    if [[ "$DRY_RUN" == "true" ]]; then
        run hyprctl dispatch "hl.dsp.exec_cmd(\"${qs_lua_q}\")"
    elif command -v hyprctl >/dev/null 2>&1 \
            && hyprctl dispatch "hl.dsp.exec_cmd(\"${qs_lua_q}\")" >/dev/null 2>&1; then
        log "Started Clarity Shell inside Hyprland session."
    else
        setsid quickshell -p "$qs_entry" </dev/null >/dev/null 2>&1 &
    fi
}

# ---------------------------------------------------------------------------
# step registry, completion snapshots, diagnostics & local retry
# ---------------------------------------------------------------------------
# Ordered installation steps: "step_id|function_name|description"
INSTALL_STEPS=(
    "install_deps|step_install_deps|安装系统依赖包"
    "check_versions|step_check_versions|检查 Hyprland/Quickshell 版本与 QML 模块"
    "deploy_hypr|deploy_hypr|部署 Hyprland 配置、壁纸与窗口按钮"
    "deploy_quickshell|deploy_quickshell|部署 Quickshell 配置与面板"
    "configure_gtk|configure_gtk_decorations|配置 GTK3/GTK4 窗口装饰按钮"
    "configure_autostart_profile|configure_hyprland_autostart|配置登录 profile 自动启动 Hyprland"
    "deploy_apps|step_deploy_apps|安装 Clarity 原生应用与默认文件管理器"
    "deploy_helpers|step_deploy_helpers|安装 desktop/autostart/pkg 辅助工具与 session target"
    "configure_system_extras|step_configure_system_extras|配置实时环境、udev、keyd、sudoers、tty1 自动登录及清理旧插件"
    "build_wm_plugin|build_wm_plugin|编译并安装 clarity-wm.so 插件"
    "activate_services|step_activate_services|启用系统/用户服务、clarity-session.target 与重建钩子"
    "reload_session|step_reload_session|加载 clarity-wm 插件并启动 Clarity Shell"
)

step_install_deps() {
    if [[ "$FAMILY" == "arch" ]]; then
        install_deps_arch
    else
        install_deps_fedora
    fi
}

step_check_versions() {
    check_versions
    check_qml_modules
}

build_clarity_apps() {
    export PATH="$HOME/.cargo/bin:$PATH"
    local manifest="$SCRIPT_DIR/apps/Cargo.toml"
    if [[ "$DRY_RUN" == "true" ]]; then
        printf '  [dry-run] cargo build --manifest-path %s --target-dir %s --release --locked\n' \
            "$manifest" "$SCRIPT_DIR/apps/target"
        return 0
    fi
    command -v cargo >/dev/null 2>&1 \
        || die "cargo not found; install Rust or add \$HOME/.cargo/bin to PATH."
    log "Building Clarity native Rust applications (release, locked)."
    cargo build --manifest-path "$manifest" --target-dir "$SCRIPT_DIR/apps/target" --release --locked
}

step_deploy_apps() {
    build_clarity_apps
    deploy_clarity_term
    deploy_clarity_monitor
    deploy_clarity_files
    configure_default_file_manager
    deploy_clarity_network
    deploy_clarity_settings
}

step_deploy_helpers() {
    deploy_desktop_helper
    deploy_app_launch_helper
    deploy_autostart_manager
    deploy_updater
    deploy_pkg_manager
}

step_configure_system_extras() {
    resolve_live_hyprland_env
    deploy_keyd
    deploy_udev_rule
    deploy_pam_lock
    configure_nmcli_sudo
    configure_tty1_autologin
    retire_legacy_wm_and_watchdog
}

step_activate_services() {
    enable_services
    retire_legacy_services
    activate_autostart_session
    install_wm_rebuild_hooks
}

step_reload_session() {
    resolve_live_hyprland_env
    ensure_wm_plugin_loaded
    start_shell
}

step_exists() {
    local target="$1" entry sid
    for entry in "${INSTALL_STEPS[@]}"; do
        sid="${entry%%|*}"
        [[ "$sid" == "$target" ]] && return 0
    done
    return 1
}

step_desc() {
    local target="$1" entry sid rest
    for entry in "${INSTALL_STEPS[@]}"; do
        sid="${entry%%|*}"
        if [[ "$sid" == "$target" ]]; then
            rest="${entry#*|}"
            printf '%s' "${rest#*|}"
            return 0
        fi
    done
    printf '%s' "$target"
}

step_is_applicable() {
    local sid="$1"
    case "$sid" in
        install_deps)
            [[ "$SKIP_DEPS" != "true" ]]
            ;;
        configure_system_extras|activate_services|reload_session)
            [[ "$USER_ONLY" != "true" ]]
            ;;
        *)
            return 0
            ;;
    esac
}

snapshot_fingerprint() {
    printf 'user_only=%s|skip_deps=%s|cmd_key=%s|with_keyd=%s|with_nmcli_sudo=%s|autostart=%s' \
        "$USER_ONLY" "$SKIP_DEPS" "$CMD_KEY" "$WITH_KEYD" "$WITH_NMCLI_SUDO" "$AUTOSTART_HYPRLAND"
}

repo_commit() {
    git -C "$SCRIPT_DIR" rev-parse --short HEAD 2>/dev/null || printf 'unknown'
}

snapshot_clear_memory() {
    STEP_STATUS=()
    STEP_TIME=()
    STEP_EXIT=()
    STEP_ERR_SUMMARY=()
    SNAPSHOT_OVERALL=""
    SNAPSHOT_UPDATED_AT=""
    SNAPSHOT_COMMIT=""
    SNAPSHOT_FINGERPRINT=""
    SNAPSHOT_LAST_FAILED=""
    SNAPSHOT_LAST_ERR_LINE=""
    SNAPSHOT_LAST_ERR_FUNC=""
    SNAPSHOT_LAST_ERR_CMD=""
    SNAPSHOT_LAST_ERR_CODE=""
    SNAPSHOT_LAST_ERR_MSG=""
    SNAPSHOT_LAST_LOG=""
}

snapshot_load() {
    snapshot_clear_memory
    [[ -f "$SNAPSHOT_FILE" ]] || return 1
    local line key val sid st ts code msg
    while IFS= read -r line || [[ -n "$line" ]]; do
        [[ -z "$line" || "$line" == \#* ]] && continue
        if [[ "$line" == STEP\|* ]]; then
            IFS='|' read -r _ sid st ts code msg <<<"$line"
            [[ -n "$sid" ]] || continue
            STEP_STATUS["$sid"]="$st"
            STEP_TIME["$sid"]="$ts"
            STEP_EXIT["$sid"]="$code"
            STEP_ERR_SUMMARY["$sid"]="$msg"
        elif [[ "$line" == *=* ]]; then
            key="${line%%=*}"
            val="${line#*=}"
            case "$key" in
                OVERALL) SNAPSHOT_OVERALL="$val" ;;
                UPDATED_AT) SNAPSHOT_UPDATED_AT="$val" ;;
                COMMIT) SNAPSHOT_COMMIT="$val" ;;
                FINGERPRINT) SNAPSHOT_FINGERPRINT="$val" ;;
                LAST_FAILED_STEP) SNAPSHOT_LAST_FAILED="$val" ;;
                LAST_ERROR_LINE) SNAPSHOT_LAST_ERR_LINE="$val" ;;
                LAST_ERROR_FUNC) SNAPSHOT_LAST_ERR_FUNC="$val" ;;
                LAST_ERROR_CMD) SNAPSHOT_LAST_ERR_CMD="$val" ;;
                LAST_ERROR_CODE) SNAPSHOT_LAST_ERR_CODE="$val" ;;
                LAST_ERROR_MSG) SNAPSHOT_LAST_ERR_MSG="$val" ;;
                LAST_LOG) SNAPSHOT_LAST_LOG="$val" ;;
            esac
        fi
    done < "$SNAPSHOT_FILE"
    return 0
}

snapshot_save() {
    [[ "$DRY_RUN" == "true" ]] && return 0
    mkdir -p "$STATE_DIR"
    local tmp_snap="$STATE_DIR/.install-snapshot.tmp.$$"
    local now commit fp entry sid st ts code msg
    now="$(date -Iseconds)"
    commit="$(repo_commit)"
    fp="$(snapshot_fingerprint)"
    SNAPSHOT_UPDATED_AT="$now"
    SNAPSHOT_COMMIT="$commit"
    SNAPSHOT_FINGERPRINT="$fp"
    {
        printf '# Clarity Shell installation completion snapshot\n'
        printf 'VERSION=1\n'
        printf 'OVERALL=%s\n' "${SNAPSHOT_OVERALL:-in_progress}"
        printf 'UPDATED_AT=%s\n' "$now"
        printf 'COMMIT=%s\n' "$commit"
        printf 'FINGERPRINT=%s\n' "$fp"
        printf 'LAST_FAILED_STEP=%s\n' "${SNAPSHOT_LAST_FAILED:-}"
        printf 'LAST_ERROR_LINE=%s\n' "${SNAPSHOT_LAST_ERR_LINE:-}"
        printf 'LAST_ERROR_FUNC=%s\n' "${SNAPSHOT_LAST_ERR_FUNC:-}"
        printf 'LAST_ERROR_CMD=%s\n' "${SNAPSHOT_LAST_ERR_CMD//$'\n'/ }"
        printf 'LAST_ERROR_CODE=%s\n' "${SNAPSHOT_LAST_ERR_CODE:-}"
        printf 'LAST_ERROR_MSG=%s\n' "${SNAPSHOT_LAST_ERR_MSG//$'\n'/ }"
        printf 'LAST_LOG=%s\n' "${SNAPSHOT_LAST_LOG:-}"
        for entry in "${INSTALL_STEPS[@]}"; do
            sid="${entry%%|*}"
            st="${STEP_STATUS[$sid]:-}"
            [[ -n "$st" ]] || continue
            ts="${STEP_TIME[$sid]:-}"
            code="${STEP_EXIT[$sid]:-0}"
            msg="${STEP_ERR_SUMMARY[$sid]:-}"
            msg="${msg//|/\/}"
            msg="${msg//$'\n'/ }"
            printf 'STEP|%s|%s|%s|%s|%s\n' "$sid" "$st" "$ts" "$code" "$msg"
        done
    } > "$tmp_snap"
    mv -f "$tmp_snap" "$SNAPSHOT_FILE"
}

snapshot_reset() {
    snapshot_clear_memory
    if [[ "$DRY_RUN" == "true" ]]; then
        log "[dry-run] Would clear snapshot: $SNAPSHOT_FILE"
        return 0
    fi
    rm -f "$SNAPSHOT_FILE"
}

format_resume_cmd() {
    local mode="${1:-resume}" step_arg="${2:-}"
    local cmd="./install.sh"
    [[ "$USER_ONLY" == "true" ]] && cmd+=" --user-only"
    [[ "$SKIP_DEPS" == "true" && "$USER_ONLY" != "true" ]] && cmd+=" --skip-deps"
    [[ "$SKIP_VERSION_CHECK" == "true" ]] && cmd+=" --skip-version-check"
    [[ "$CMD_KEY" != "SUPER" ]] && cmd+=" --cmd-key $CMD_KEY"
    [[ "$MIRROR_MODE" != "auto" ]] && cmd+=" --mirror $MIRROR_MODE"
    [[ -n "$WALLPAPER" ]] && cmd+=" --wallpaper $(printf '%q' "$WALLPAPER")"
    [[ "$WITH_KEYD" == "true" ]] && cmd+=" --with-keyd"
    [[ "$WITH_NMCLI_SUDO" == "true" ]] && cmd+=" --with-nmcli-sudo"
    [[ "$AUTOSTART_HYPRLAND" == "false" ]] && cmd+=" --no-autostart"
    case "$mode" in
        resume) cmd+=" --resume" ;;
        only) cmd+=" --only $step_arg" ;;
        from) cmd+=" --from $step_arg" ;;
    esac
    printf '%s' "$cmd"
}

print_steps_status() {
    local has_snap=false
    if snapshot_load; then
        has_snap=true
    fi
    printf '\nClarity Shell 安装步骤与快照状态:\n'
    if [[ "$has_snap" == "true" ]]; then
        printf '  快照文件: %s\n' "$SNAPSHOT_FILE"
        printf '  总体状态: %s  (更新时间: %s, Commit: %s)\n' \
            "${SNAPSHOT_OVERALL:-unknown}" "${SNAPSHOT_UPDATED_AT:-unknown}" "${SNAPSHOT_COMMIT:-unknown}"
    else
        printf '  快照文件: (暂无记录 — %s)\n' "$SNAPSHOT_FILE"
    fi
    printf '\n'
    local idx=0 entry sid rest desc st badge ts
    for entry in "${INSTALL_STEPS[@]}"; do
        idx=$((idx + 1))
        sid="${entry%%|*}"
        rest="${entry#*|}"
        desc="${rest#*|}"
        st="${STEP_STATUS[$sid]:-pending}"
        ts="${STEP_TIME[$sid]:-}"
        case "$st" in
            done)    badge=$'\033[1;32m[DONE   ]\033[0m' ;;
            failed)  badge=$'\033[1;31m[FAILED ]\033[0m' ;;
            skipped) badge=$'\033[1;33m[SKIPPED]\033[0m' ;;
            *)       badge=$'\033[0;90m[PENDING]\033[0m' ;;
        esac
        printf '  %2d. %s %-28s %s%s\n' \
            "$idx" "$badge" "$sid" "$desc" "${ts:+ ($ts)}"
    done
    if [[ -n "$SNAPSHOT_LAST_FAILED" ]]; then
        printf '\n最近一次失败详情:\n'
        printf '  失败步骤: %s (%s)\n' "$SNAPSHOT_LAST_FAILED" "$(step_desc "$SNAPSHOT_LAST_FAILED")"
        [[ -n "$SNAPSHOT_LAST_ERR_CODE" ]] && printf '  退出码:   %s\n' "$SNAPSHOT_LAST_ERR_CODE"
        [[ -n "$SNAPSHOT_LAST_ERR_FUNC" ]] && printf '  位置:     %s() 第 %s 行\n' "$SNAPSHOT_LAST_ERR_FUNC" "${SNAPSHOT_LAST_ERR_LINE:-?}"
        [[ -n "$SNAPSHOT_LAST_ERR_CMD" ]] && printf '  命令:     %s\n' "$SNAPSHOT_LAST_ERR_CMD"
        [[ -n "$SNAPSHOT_LAST_ERR_MSG" ]] && printf '  原因:     %s\n' "$SNAPSHOT_LAST_ERR_MSG"
        [[ -n "$SNAPSHOT_LAST_LOG" ]] && printf '  日志:     %s\n' "$SNAPSHOT_LAST_LOG"
        printf '\n快速恢复命令:\n'
        printf '  继续未完成部分: %s\n' "$(format_resume_cmd resume)"
        printf '  仅重试失败步骤: %s\n' "$(format_resume_cmd only "$SNAPSHOT_LAST_FAILED")"
    fi
    printf '\n'
}

print_step_error_report() {
    local sid="$1" desc="$2" rc="$3" func="$4" line="$5" cmd="$6" msg="$7" step_log="$8"
    {
        printf '\n\033[1;31m========================================================================\033[0m\n'
        printf '\033[1;31m[Clarity] 步骤执行失败: %s (%s)\033[0m\n' "$sid" "$desc"
        printf '  退出码: %s\n' "$rc"
        if [[ -n "$func" || -n "$line" ]]; then
            printf '  位置:   %s() 第 %s 行\n' "${func:-main}" "${line:-?}"
        fi
        if [[ -n "$cmd" && "$cmd" != "die" ]]; then
            printf '  命令:   %s\n' "$cmd"
        fi
        if [[ -n "$msg" ]]; then
            printf '  原因:   %s\n' "$msg"
        fi
        if [[ -n "$step_log" && -f "$step_log" ]]; then
            printf '  日志:   %s\n' "$step_log"
        fi
        if [[ "$DRY_RUN" != "true" ]]; then
            printf '  快照:   %s\n' "$SNAPSHOT_FILE"
        fi
        if [[ -n "$step_log" && -s "$step_log" ]]; then
            printf '\033[1;33m--- 错误输出摘要 (最后 10 行) ---\033[0m\n'
            grep -v '^[[:space:]]*$' "$step_log" | tail -n 10 | sed 's/^/  | /' || true
        fi
        printf '\033[1;31m========================================================================\033[0m\n'
    } >&2
}

execute_step_attempt() {
    local sid="$1" fn="$2" step_log="$3" meta_file="$4" env_file="$5"
    rm -f "$meta_file" "$env_file"

    if [[ "$DRY_RUN" == "true" ]]; then
        "$fn"
        return $?
    fi

    mkdir -p "$LOG_DIR"
    local rc=0
    set +e
    (
        set -Eeuo pipefail
        _step_meta="$meta_file"
        # shellcheck disable=SC2329 # invoked indirectly via die() and ERR trap
        _step_write_meta() {
            local code="$1" ln="$2" fn_name="$3" cmd_str="$4" err_msg="${5:-}"
            [[ -f "$_step_meta" ]] && return 0
            {
                printf 'CODE=%s\n' "$code"
                printf 'LINE=%s\n' "$ln"
                printf 'FUNC=%s\n' "$fn_name"
                printf 'CMD=%s\n' "${cmd_str//$'\n'/ }"
                printf 'MSG=%s\n' "${err_msg//$'\n'/ }"
            } > "$_step_meta"
        }
        # shellcheck disable=SC2329 # shadows outer die() for dynamic "$fn" calls
        die() {
            local err_msg="$*"
            local caller_fn="${FUNCNAME[1]:-main}"
            local caller_ln="${BASH_LINENO[0]:-0}"
            _step_write_meta 1 "$caller_ln" "$caller_fn" "die" "$err_msg"
            printf '\033[1;31m[Clarity]\033[0m %s\n' "$err_msg" >&2
            exit 1
        }
        # shellcheck disable=SC2329 # invoked indirectly via ERR trap below
        _step_on_err() {
            local err_rc=$?
            local ln="${1:-0}" fn_name="${2:-main}" cmd_str="${3:-unknown}"
            _step_write_meta "$err_rc" "$ln" "$fn_name" "$cmd_str" ""
        }
        trap '_step_on_err "$LINENO" "${FUNCNAME[0]:-main}" "$BASH_COMMAND"' ERR

        local _fn_rc=0
        "$fn" || _fn_rc=$?
        if (( _fn_rc != 0 )); then
            _step_write_meta "$_fn_rc" "$LINENO" "$fn" "$fn" ""
            exit "$_fn_rc"
        fi

        {
            local _v
            for _v in XDG_RUNTIME_DIR HYPRLAND_INSTANCE_SIGNATURE WAYLAND_DISPLAY DISPLAY XDG_CURRENT_DESKTOP XDG_SESSION_TYPE CN_MIRROR; do
                if [[ -n "${!_v:-}" ]]; then
                    printf 'export %s=%q\n' "$_v" "${!_v}"
                fi
            done
        } > "$env_file"
    ) 2>&1 | tee "$step_log"
    rc="${PIPESTATUS[0]}"
    set -e

    if [[ "$rc" -eq 0 && -f "$env_file" ]]; then
        # shellcheck disable=SC1090
        source "$env_file"
    fi
    return "$rc"
}

run_step() {
    local sid="$1" fn="$2" desc="$3" step_idx="$4" step_total="$5"
    CURRENT_STEP_ID="$sid"

    local step_log="$LOG_DIR/step-${sid}.log"
    local meta_file="$TMP_DIR/step-${sid}.meta"
    local env_file="$TMP_DIR/step-${sid}.env"
    local attempt=0 rc=0
    local err_code err_line err_func err_cmd err_msg line_kv k v now

    while true; do
        attempt=$((attempt + 1))
        if [[ "$attempt" -eq 1 ]]; then
            log "[$step_idx/$step_total] 开始步骤: $sid — $desc"
        else
            log "[$step_idx/$step_total] 重试步骤 (第 $attempt 次): $sid — $desc"
        fi

        if execute_step_attempt "$sid" "$fn" "$step_log" "$meta_file" "$env_file"; then
            now="$(date -Iseconds)"
            STEP_STATUS["$sid"]="done"
            STEP_TIME["$sid"]="$now"
            STEP_EXIT["$sid"]="0"
            STEP_ERR_SUMMARY["$sid"]=""
            if [[ "$SNAPSHOT_LAST_FAILED" == "$sid" ]]; then
                SNAPSHOT_LAST_FAILED=""
                SNAPSHOT_LAST_ERR_LINE=""
                SNAPSHOT_LAST_ERR_FUNC=""
                SNAPSHOT_LAST_ERR_CMD=""
                SNAPSHOT_LAST_ERR_CODE=""
                SNAPSHOT_LAST_ERR_MSG=""
                SNAPSHOT_LAST_LOG=""
            fi
            snapshot_save
            log "[$step_idx/$step_total] 完成步骤: $sid"
            CURRENT_STEP_ID=""
            return 0
        else
            rc=$?
        fi

        err_code="$rc"
        err_line=""
        err_func="$fn"
        err_cmd=""
        err_msg=""
        if [[ -f "$meta_file" ]]; then
            while IFS= read -r line_kv || [[ -n "$line_kv" ]]; do
                k="${line_kv%%=*}"
                v="${line_kv#*=}"
                case "$k" in
                    CODE) err_code="$v" ;;
                    LINE) err_line="$v" ;;
                    FUNC) err_func="$v" ;;
                    CMD)  err_cmd="$v" ;;
                    MSG)  err_msg="$v" ;;
                esac
            done < "$meta_file"
        fi
        if [[ -z "$err_msg" && -f "$step_log" ]]; then
            err_msg="$(grep -v '^[[:space:]]*$' "$step_log" | tail -n 1 || true)"
        fi
        if [[ "$DRY_RUN" != "true" && -f "$step_log" ]]; then
            cp -f "$step_log" "$LAST_LOG_FILE" 2>/dev/null || true
        fi

        now="$(date -Iseconds)"
        SNAPSHOT_OVERALL="failed"
        STEP_STATUS["$sid"]="failed"
        STEP_TIME["$sid"]="$now"
        STEP_EXIT["$sid"]="$err_code"
        STEP_ERR_SUMMARY["$sid"]="${err_msg:-exit $err_code}"
        SNAPSHOT_LAST_FAILED="$sid"
        SNAPSHOT_LAST_ERR_LINE="$err_line"
        SNAPSHOT_LAST_ERR_FUNC="$err_func"
        SNAPSHOT_LAST_ERR_CMD="$err_cmd"
        SNAPSHOT_LAST_ERR_CODE="$err_code"
        SNAPSHOT_LAST_ERR_MSG="$err_msg"
        SNAPSHOT_LAST_LOG="$step_log"
        snapshot_save

        print_step_error_report "$sid" "$desc" "$err_code" "$err_func" "$err_line" "$err_cmd" "$err_msg" "$step_log"

        # Automatic retries if requested via --retries N
        if (( attempt <= AUTO_RETRIES )); then
            warn "将在 2 秒后自动重试步骤 '$sid' ($attempt/$AUTO_RETRIES)..."
            sleep 2
            continue
        fi

        # Interactive local retry prompt when running attached to a TTY
        if [[ -t 0 && "$ASSUME_YES" != "true" && "$DRY_RUN" != "true" ]]; then
            local choice=""
            printf '局部处理操作: [r] 重试当前步骤  [s] 跳过并继续  [q] 退出并保留快照 (默认 r): ' >&2
            read -r choice || choice="q"
            case "${choice:-r}" in
                r|R)
                    continue
                    ;;
                s|S)
                    warn "已跳过失败步骤 '$sid'（快照中标记为 skipped）。"
                    STEP_STATUS["$sid"]="skipped"
                    STEP_TIME["$sid"]="$(date -Iseconds)"
                    SNAPSHOT_OVERALL="in_progress"
                    snapshot_save
                    CURRENT_STEP_ID=""
                    return 0
                    ;;
                *)
                    printf '\n已保留完成快照。修复问题后可执行:\n' >&2
                    printf '  继续未完成部分: %s\n' "$(format_resume_cmd resume)" >&2
                    printf '  仅重试当前步骤: %s\n' "$(format_resume_cmd only "$sid")" >&2
                    printf '  查看快照状态:   ./install.sh --status\n\n' >&2
                    CURRENT_STEP_ID=""
                    return "$err_code"
                    ;;
            esac
        fi

        printf '\n已保留完成快照。修复问题后可执行:\n' >&2
        printf '  继续未完成部分: %s\n' "$(format_resume_cmd resume)" >&2
        printf '  仅重试当前步骤: %s\n' "$(format_resume_cmd only "$sid")" >&2
        printf '  查看快照状态:   ./install.sh --status\n\n' >&2
        CURRENT_STEP_ID=""
        return "$err_code"
    done
}

on_interrupt() {
    printf '\n' >&2
    warn "安装被中断${CURRENT_STEP_ID:+ (当前步骤: $CURRENT_STEP_ID)}，已完成步骤的快照已保留。"
    if [[ "$DRY_RUN" != "true" ]]; then
        SNAPSHOT_OVERALL="interrupted"
        snapshot_save
        printf '下次可运行以下命令从中断处快速继续:\n  %s\n' "$(format_resume_cmd resume)" >&2
    fi
    exit 130
}

# ---------------------------------------------------------------------------
# main
# ---------------------------------------------------------------------------
main() {
    parse_args "$@"

    if [[ "$LIST_STEPS" == "true" || "$SHOW_STATUS" == "true" ]]; then
        print_steps_status
        exit 0
    fi

    [[ "${EUID}" -ne 0 ]] || die "Run this script as your desktop user, not with sudo. It calls sudo where needed."

    # Validate --from / --only step IDs upfront before doing any work
    local -A only_map=()
    if [[ -n "$FROM_STEP" ]]; then
        step_exists "$FROM_STEP" || die "Unknown step for --from: '$FROM_STEP' (run ./install.sh --list-steps)"
    fi
    if [[ -n "$ONLY_STEPS" ]]; then
        local _old_ifs="$IFS" _s
        IFS=','
        read -r -a _only_arr <<<"$ONLY_STEPS"
        IFS="$_old_ifs"
        for _s in "${_only_arr[@]}"; do
            [[ -n "$_s" ]] || continue
            step_exists "$_s" || die "Unknown step for --only: '$_s' (run ./install.sh --list-steps)"
            only_map["$_s"]=1
        done
        [[ "${#only_map[@]}" -gt 0 ]] || die "--only requires at least one valid step ID"
    fi

    if [[ "$USER_ONLY" == "true" ]]; then
        [[ "$WITH_KEYD" == "true" ]] && warn "--user-only ignores --with-keyd (root changes are skipped)."
        [[ "$WITH_NMCLI_SUDO" == "true" ]] && warn "--user-only ignores --with-nmcli-sudo (root changes are skipped)."
    fi

    # Snapshot / resume initialization
    local has_prev_snap=false
    if [[ "$RESET_STATE" == "true" ]]; then
        log "已清除旧的安装快照 (--reset-state)。"
        snapshot_reset
    elif snapshot_load; then
        has_prev_snap=true
    fi

    if [[ "$RETRY_FAILED" == "true" ]]; then
        if [[ "$has_prev_snap" != "true" || -z "$SNAPSHOT_LAST_FAILED" ]]; then
            die "未在快照中找到失败步骤 (--retry-failed)。可运行 ./install.sh --status 查看状态。"
        fi
        log "将从上次失败步骤 '$SNAPSHOT_LAST_FAILED' 开始继续恢复..."
    elif [[ "$RESUME" == "true" ]]; then
        if [[ "$has_prev_snap" == "true" ]]; then
            local cur_fp
            cur_fp="$(snapshot_fingerprint)"
            if [[ -n "$SNAPSHOT_FINGERPRINT" && "$SNAPSHOT_FINGERPRINT" != "$cur_fp" ]]; then
                warn "当前安装参数与快照记录不一致，仍按 --resume 跳过已标记 done 的步骤（如需重跑全部步骤请加 --reset-state）。"
            fi
            log "已加载完成快照 ($SNAPSHOT_FILE)，将跳过已完成的步骤。"
        else
            warn "未找到历史快照，将从头开始执行并记录新快照。"
        fi
    elif [[ -z "$ONLY_STEPS" && -z "$FROM_STEP" && "$has_prev_snap" == "true" && "$SNAPSHOT_OVERALL" != "completed" ]]; then
        # Incomplete snapshot detected from a previous failed/interrupted run
        local done_cnt=0 total_app=0 _e _sid
        for _e in "${INSTALL_STEPS[@]}"; do
            _sid="${_e%%|*}"
            step_is_applicable "$_sid" || continue
            total_app=$((total_app + 1))
            [[ "${STEP_STATUS[$_sid]:-}" == "done" ]] && done_cnt=$((done_cnt + 1))
        done
        if (( done_cnt > 0 )); then
            warn "检测到上次未完成的安装快照（已完成 ${done_cnt}/${total_app} 步${SNAPSHOT_LAST_FAILED:+，失败于: $SNAPSHOT_LAST_FAILED}）。"
            if [[ -t 0 && "$ASSUME_YES" != "true" && "$DRY_RUN" != "true" ]]; then
                local resume_ans=""
                printf '是否从快照继续（跳过已完成步骤）? [Y/n] '
                read -r resume_ans
                if [[ -z "$resume_ans" || "$resume_ans" =~ ^[Yy]$ ]]; then
                    RESUME=true
                else
                    snapshot_reset
                fi
            else
                warn "当前为非交互模式，默认全量执行；如需跳过已完成步骤请加上 --resume。"
                snapshot_reset
            fi
        else
            snapshot_reset
        fi
    elif [[ -z "$ONLY_STEPS" && -z "$FROM_STEP" ]]; then
        # Starting a fresh full run after a previously completed snapshot
        snapshot_reset
    fi

    detect_distro
    if [[ "$SKIP_DEPS" == "true" ]]; then
        warn "Skipping package installation (--skip-deps)."
    fi
    preflight_platform
    check_environment

    if [[ -n "$WALLPAPER" && ! -f "$WALLPAPER" ]]; then
        die "Wallpaper not found: $WALLPAPER"
    fi

    if [[ "$DRY_RUN" != "true" && "$ASSUME_YES" != "true" ]]; then
        [[ -t 0 ]] || die "No interactive terminal; rerun with --yes."
        printf '\nInstall Clarity Shell for %s? [y/N] ' "${PRETTY_NAME:-$FAMILY}"
        read -r answer
        [[ "$answer" =~ ^[Yy]$ ]] || { log "Cancelled."; exit 0; }
    fi

    # Build the concrete execution plan for this run
    local -a plan_entries=()
    local reached_from=false
    [[ -z "$FROM_STEP" ]] && reached_from=true
    local entry sid fn desc
    for entry in "${INSTALL_STEPS[@]}"; do
        sid="${entry%%|*}"
        if [[ -n "$ONLY_STEPS" ]]; then
            [[ -n "${only_map[$sid]:-}" ]] || continue
        else
            if [[ "$reached_from" != "true" ]]; then
                if [[ "$sid" == "$FROM_STEP" ]]; then
                    reached_from=true
                else
                    continue
                fi
            fi
            step_is_applicable "$sid" || continue
        fi
        plan_entries+=("$entry")
    done

    local total_steps="${#plan_entries[@]}"
    [[ "$total_steps" -gt 0 ]] || die "No applicable steps selected."

    trap on_interrupt INT TERM
    SNAPSHOT_OVERALL="in_progress"
    snapshot_save

    local step_idx=0 skipped_done=0 executed_cnt=0 rest
    for entry in "${plan_entries[@]}"; do
        step_idx=$((step_idx + 1))
        sid="${entry%%|*}"
        rest="${entry#*|}"
        fn="${rest%%|*}"
        desc="${rest#*|}"

        if [[ "$RESUME" == "true" && -z "$ONLY_STEPS" && "${STEP_STATUS[$sid]:-}" == "done" ]]; then
            log "[$step_idx/$total_steps] 跳过已完成步骤 (来自快照): $sid — $desc"
            skipped_done=$((skipped_done + 1))
            continue
        fi

        executed_cnt=$((executed_cnt + 1))
        local rc=0
        run_step "$sid" "$fn" "$desc" "$step_idx" "$total_steps" || rc=$?
        if (( rc != 0 )); then
            exit "$rc"
        fi
    done

    trap - INT TERM

    # Mark snapshot completed if no step remains failed
    local has_any_failed=false
    for entry in "${INSTALL_STEPS[@]}"; do
        sid="${entry%%|*}"
        if [[ "${STEP_STATUS[$sid]:-}" == "failed" ]]; then
            has_any_failed=true
            break
        fi
    done
    if [[ "$has_any_failed" == "false" ]]; then
        SNAPSHOT_OVERALL="completed"
        SNAPSHOT_LAST_FAILED=""
    fi
    snapshot_save

    if [[ "$USER_ONLY" == "true" && -z "$ONLY_STEPS" ]]; then
        log "User-only mode: services, udev, keyd, rebuild hooks and shell start skipped."
        warn "If Clarity Shell is currently running, restart it to load the newly deployed QML tree."
    fi

    log "Done. (本次执行 ${executed_cnt} 步，跳过快照已完成 ${skipped_done} 步)"
    cat <<EOF

Next steps:
  - Log out and back in for a clean Hyprland/Lua session (plugins and the
    compositor's config load only at session start).
  - Put a wallpaper in ~/.config/hypr/wallpapers and choose it in Settings,
    or rerun with --wallpaper /path/to/image.png.
  - Network adapter edits try nmcli/rfkill directly (via Polkit / uaccess) and
    fall back to 'sudo -n'. Rerun with --with-nmcli-sudo if editing IP/DNS or
    toggling Bluetooth fails in your session.
  - Fedora: Hyprland and Quickshell come from the pm4rcin/Hyprland COPR.
  - keyd is optional and Arch-only: rerun with --with-keyd.
  - Check installation snapshot anytime with: ./install.sh --status

Verify with:
  qs -c clarity-shell ipc call core ping     # should print pong
EOF
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
    main "$@"
fi
