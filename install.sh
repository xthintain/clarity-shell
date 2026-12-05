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
MIRROR_MODE="auto"
TS="$(date +%Y%m%d_%H%M%S)"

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
  --mirror MODE          Package mirror: auto (default; Chinese mirrors first,
                         official fallback), cn (same, with an explicit warning
                         if no Chinese mirror answers), or official (system
                         repository configuration only).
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
        --mirror) MIRROR_MODE="${2:-}"; shift 2 ;;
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
case "$MIRROR_MODE" in auto|cn|official) ;; *) die "--mirror must be auto, cn or official" ;; esac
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
    if [[ "$free_home" =~ ^[0-9]+$ ]] && (( free_home < 1048576 )); then
        warn "Only $((free_home / 1024)) MiB free under $HOME; the plugin build may need more."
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
arch_packages() {
    local pkgs=(
        hyprland hyprpm hyprpaper hyprlock hyprsunset hyprland-guiutils
        quickshell
        kitty thunar
        grim wl-clipboard cliphist imagemagick libnotify
        jq brightnessctl curl
        pipewire pipewire-pulse wireplumber
        networkmanager wpa_supplicant bluez bluez-utils linux-firmware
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
        hyprland hyprland-devel hyprpaper hyprlock hyprsunset hyprland-guiutils
        quickshell
        kitty Thunar
        grim wl-clipboard cliphist ImageMagick libnotify
        jq brightnessctl curl
        pipewire pipewire-pulseaudio wireplumber
        NetworkManager NetworkManager-wifi wpa_supplicant linux-firmware bluez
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

arch_make_pacman_config() {
    # Build a temporary pacman.conf whose mirrorlist points at the Chinese
    # mirrors. The system configuration is never modified.
    local conf="$TMP_DIR/pacman.conf"
    local mirrorlist="$TMP_DIR/mirrorlist"
    local esc base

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
    log "Installing packages with pacman (run 'pacman -Syu' first on a stale system)."

    local conf=""
    if [[ "$MIRROR_MODE" != "official" && ${#CN_MIRRORS_REACHED[@]} -gt 0 ]]; then
        conf="$(arch_make_pacman_config || true)"
    fi

    if [[ "$DRY_RUN" == "true" ]]; then
        if [[ -n "$conf" ]]; then
            log "[dry-run] Would download packages from Chinese mirrors:"
            printf '  %s\n' "${CN_MIRRORS_REACHED[@]}"
            run sudo pacman --config "$conf" -S --needed --noconfirm "${pkgs[@]}"
        else
            run sudo pacman -S --needed --noconfirm "${pkgs[@]}"
        fi
        return 0
    fi
    if [[ -n "$conf" ]]; then
        log "Downloading packages through the Chinese mirrors."
        if run sudo pacman --config "$conf" -S --needed --noconfirm "${pkgs[@]}"; then
            return 0
        fi
        warn "Chinese-mirror install failed; retrying with the system repository configuration."
    fi
    run sudo pacman -S --needed --noconfirm "${pkgs[@]}"
}

fedora_rewrite_repo() {
    # Turn a Fedora .repo file into a baseurl-only Chinese-mirror file.
    local file="$1" baseurl="$2"
    [[ -r "$file" ]] || return 1
    sed -i -E \
        -e 's|^[[:space:]]*metalink[[:space:]]*=.*|# metalink disabled by Clarity Shell (Chinese mirror)|' \
        -e "s|^[[:space:]]*#?baseurl[[:space:]]*=.*|baseurl=$baseurl|" \
        "$file"
    if ! grep -Eq '^[[:space:]]*baseurl[[:space:]]*=' "$file"; then
        # No baseurl line existed; insert one after the first section header.
        sed -i "0,/^\[/s//&\nbaseurl=$baseurl/" "$file"
    fi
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

install_deps_fedora() {
    (( ${VERSION_ID%%.*} >= 44 )) 2>/dev/null \
        || warn "Fedora $VERSION_ID: the COPR is tested on Fedora 44/45."
    log "Enabling the Hyprland/Quickshell COPR: pm4rcin/Hyprland"
    log "  (third-party repository: https://copr.fedorainfracloud.org/coprs/pm4rcin/Hyprland/)"

    local conf="" plugin_pkg="dnf-plugins-core"
    if dnf --version 2>/dev/null | grep -q '^dnf5 '; then
        plugin_pkg="dnf5-plugins"
    fi
    log "dnf plugin package: $plugin_pkg"

    if [[ "$MIRROR_MODE" != "official" && -n "$CN_MIRROR" ]]; then
        conf="$(fedora_make_dnf_config || true)"
    fi

    if [[ "$DRY_RUN" == "true" ]]; then
        mapfile -t pkgs < <(fedora_packages)
        if [[ -n "$conf" ]]; then
            log "[dry-run] Would download Fedora packages from: $CN_MIRROR"
            log "[dry-run] The COPR repo file would be added to the temporary config after 'dnf copr enable'."
            run sudo dnf --config="$conf" install -y "$plugin_pkg"
            run sudo dnf copr enable -y pm4rcin/Hyprland
            run sudo dnf --config="$conf" install -y "${pkgs[@]}"
            run sudo dnf --config="$conf" upgrade -y hyprland hyprland-devel quickshell
        else
            run sudo dnf install -y "$plugin_pkg"
            run sudo dnf copr enable -y pm4rcin/Hyprland
            run sudo dnf install -y "${pkgs[@]}"
            run sudo dnf upgrade -y hyprland hyprland-devel quickshell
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
        if ! run sudo dnf --config="$conf" upgrade -y hyprland hyprland-devel quickshell; then
            warn "Chinese-mirror Hyprland/Quickshell upgrade failed; retrying with system repositories."
            try_root dnf upgrade -y hyprland hyprland-devel quickshell
        fi
    else
        try_root dnf upgrade -y hyprland hyprland-devel quickshell
    fi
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
        if systemctl --user list-unit-files "$unit" >/dev/null 2>&1 \
                && systemctl --user list-unit-files "$unit" 2>/dev/null | grep -q "^${unit}[[:space:]]"; then
            log "Masking legacy user unit ${unit} (blocks D-Bus auto-activation)"
            try systemctl --user mask --now "$unit"
        fi
    done
}

# ---------------------------------------------------------------------------
# optional hyprbars (via hyprpm)
# ---------------------------------------------------------------------------
setup_hyprbars() {
    [[ "$WITH_HYPRBARS" == "true" ]] || return 0
    if [[ -z "${HYPRLAND_INSTANCE_SIGNATURE:-}" && "$DRY_RUN" != "true" ]]; then
        warn "Not inside a running Hyprland session; skipping hyprbars (hyprpm needs a live session)."
        warn "Log in to Hyprland and rerun the installer to enable hyprbars."
        return 0
    fi
    local hyprpm_bin
    hyprpm_bin="$(command -v hyprpm || true)"
    if [[ -z "$hyprpm_bin" ]]; then
        warn "hyprpm not found; skipping hyprbars (kitty will have no custom title bar)."
        return 0
    fi
    if [[ "$DRY_RUN" != "true" ]] && command -v hyprctl >/dev/null 2>&1 \
            && command -v Hyprland >/dev/null 2>&1 && command -v jq >/dev/null 2>&1; then
        local running_commit disk_commit running_ver disk_ver
        running_commit="$(hyprctl version -j 2>/dev/null | jq -r '.commit // empty' || true)"
        disk_commit="$(Hyprland --version-json 2>/dev/null | jq -r '.commit // empty' || true)"
        if [[ -n "$running_commit" && -n "$disk_commit" && "$running_commit" != "$disk_commit" ]]; then
            running_ver="$(hyprctl version -j 2>/dev/null | jq -r '.version // "unknown"' || true)"
            disk_ver="$(Hyprland --version-json 2>/dev/null | jq -r '.version // "unknown"' || true)"
            warn "Running Hyprland ($running_ver) differs from installed Hyprland ($disk_ver); skipping hyprbars."
            warn "Log out and back in to start Hyprland $disk_ver, then rerun './install.sh --skip-deps' to enable hyprbars."
            return 0
        fi
    fi
    if [[ "$DRY_RUN" != "true" ]] && ! "$hyprpm_bin" --help >/dev/null 2>&1; then
        if [[ "$hyprpm_bin" != "/usr/bin/hyprpm" && -x /usr/bin/hyprpm ]] \
                && /usr/bin/hyprpm --help >/dev/null 2>&1; then
            warn "$hyprpm_bin failed to run (stale local build?); falling back to /usr/bin/hyprpm."
            hyprpm_bin="/usr/bin/hyprpm"
        else
            warn "$hyprpm_bin cannot execute (missing shared libraries?); skipping hyprbars."
            warn "Remove stale manual builds under /usr/local/bin and ensure your distro hyprland/hyprpm package is up to date."
            return 0
        fi
    fi
    log "Setting up hyprbars via $hyprpm_bin (this can take a few minutes)…"
    try "$hyprpm_bin" update
    if "$hyprpm_bin" list 2>/dev/null | grep -q 'hyprland-plugins'; then
        log "hyprland-plugins is already registered with hyprpm."
    elif [[ "$DRY_RUN" == "true" ]]; then
        run "$hyprpm_bin" add https://github.com/hyprwm/hyprland-plugins
    else
        # hyprpm asks for a trust confirmation on the first add. This is an
        # unattended installer, so answer the prompt explicitly.
        printf 'y\ny\n' | "$hyprpm_bin" add https://github.com/hyprwm/hyprland-plugins \
            || warn "Command failed (ignored): $hyprpm_bin add https://github.com/hyprwm/hyprland-plugins"
    fi
    if "$hyprpm_bin" list 2>/dev/null | grep -A1 'Plugin hyprbars' | grep -q 'enabled:.*true'; then
        log "hyprbars is already enabled."
    else
        try "$hyprpm_bin" enable hyprbars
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

    if pgrep -x quickshell >/dev/null 2>&1; then
        # deploy_quickshell() moves the old $QS_DIR aside and creates a new
        # directory inode, which detaches an already-running quickshell's
        # file watcher. Restart cleanly so the live shell always reads the
        # newly deployed QML tree.
        log "Restarting Clarity Shell against the newly deployed QML tree."
        run pkill -x quickshell || true
        [[ "$DRY_RUN" == "true" ]] || sleep 0.3
    else
        log "Starting Clarity Shell."
    fi
    if [[ "$DRY_RUN" == "true" ]]; then
        run setsid quickshell -p "$QS_DIR/shell.qml"
    else
        setsid quickshell -p "$QS_DIR/shell.qml" >/dev/null 2>&1 &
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
    fi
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

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
    main "$@"
fi
