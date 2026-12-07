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
        kitty thunar gtk4 libadwaita vte4 python-gobject python-cairo
        grim wl-clipboard cliphist imagemagick libnotify
        jq brightnessctl playerctl curl
        pipewire pipewire-pulse wireplumber
        networkmanager wpa_supplicant bluez bluez-utils linux-firmware
        upower power-profiles-daemon
        fcitx5 fcitx5-configtool
        inter-font ttf-jetbrains-mono-nerd noto-fonts-cjk
        pam
        cmake ninja meson cpio pkgconf git gcc make
        pixman libdrm pango libinput systemd-libs wayland libxkbcommon
        xdg-desktop-portal-hyprland xdg-utils
    )
    [[ "$WITH_KEYD" == "true" ]] && pkgs+=(keyd)
    printf '%s\n' "${pkgs[@]}"
}

fedora_packages() {
    local pkgs=(
        hyprland hyprland-devel hyprpaper hyprlock hyprsunset hyprland-guiutils
        quickshell
        kitty Thunar gtk4 libadwaita vte291-gtk4 python3-gobject python3-cairo
        grim wl-clipboard cliphist ImageMagick libnotify
        jq brightnessctl playerctl curl dbus-tools
        pipewire pipewire-pulseaudio wireplumber
        NetworkManager NetworkManager-wifi NetworkManager-ppp wpa_supplicant linux-firmware bluez
        upower power-profiles-daemon
        fcitx5 fcitx5-configtool
        rsms-inter-fonts jetbrains-mono-fonts google-noto-sans-cjk-fonts
        pam
        cmake ninja-build meson cpio pkgconf-pkg-config git gcc-c++ make
        pixman-devel libdrm-devel pango-devel libinput-devel systemd-devel
        wayland-devel libxkbcommon-devel
        xdg-desktop-portal-hyprland xdg-utils
        rpm-build alien bsdtar dpkg fakeroot ruby ruby-devel zstd
    )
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

deploy_clarity_term() {
    local bin_src="$SCRIPT_DIR/apps/clarity-term/clarity-term"
    local desk_src="$SCRIPT_DIR/apps/clarity-term/io.clarity.Terminal.desktop"
    local icon_src="$SCRIPT_DIR/apps/clarity-term/io.clarity.Terminal.svg"
    [[ -f "$bin_src" ]] || return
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
}

deploy_clarity_monitor() {
    local bin_src="$SCRIPT_DIR/apps/clarity-monitor/clarity-monitor"
    local desk_src="$SCRIPT_DIR/apps/clarity-monitor/io.clarity.Monitor.desktop"
    local icon_src="$SCRIPT_DIR/apps/clarity-monitor/io.clarity.Monitor.svg"
    [[ -f "$bin_src" ]] || return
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
    local bin_src="$SCRIPT_DIR/apps/clarity-files/clarity-files"
    local desk_src="$SCRIPT_DIR/apps/clarity-files/io.clarity.Files.desktop"
    local icon_src="$SCRIPT_DIR/apps/clarity-files/io.clarity.Files.svg"
    local bin_dst="$HOME/.local/bin/clarity-files"
    local desk_dst="$HOME/.local/share/applications/io.clarity.Files.desktop"
    [[ -f "$bin_src" ]] || return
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
    local bin_src="$SCRIPT_DIR/apps/clarity-network/clarity-network"
    local desk_src="$SCRIPT_DIR/apps/clarity-network/io.clarity.Network.desktop"
    local icon_src="$SCRIPT_DIR/apps/clarity-network/io.clarity.Network.svg"
    [[ -f "$bin_src" ]] || return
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

deploy_clarity_settings() {
    local bin_src="$SCRIPT_DIR/apps/clarity-settings/clarity-settings"
    local desk_src="$SCRIPT_DIR/apps/clarity-settings/io.clarity.Settings.desktop"
    local icon_src="$SCRIPT_DIR/apps/clarity-settings/io.clarity.Settings.svg"
    local bin_dst="$HOME/.local/bin/clarity-settings"
    local desk_dst="$HOME/.local/share/applications/io.clarity.Settings.desktop"
    [[ -f "$bin_src" ]] || return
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
        log "Starting clarity-session.target (pulls graphical-session.target and xdg-desktop-autostart.target)"
        try systemctl --user start --no-block clarity-session.target
    fi
}

deploy_hypr() {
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

    deploy_wallpaper
    configure_csd_buttons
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
    if [[ -e "$QS_DIR" || -L "$QS_DIR" ]]; then
        log "Backing up existing $QS_DIR -> $QS_DIR.bak.$TS"
        run mv -f "$QS_DIR" "$QS_DIR.bak.$TS"
    fi
    run mkdir -p "$QS_DIR"
    run cp -a "$SCRIPT_DIR/quickshell/." "$QS_DIR/"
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
            {
                [[ -f "$ini" && -s "$ini" ]] && printf '\n'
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
            local hb_so="/var/cache/hyprpm/$(id -un)/hyprland-plugins/hyprbars.so"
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
        local sock
        sock="$(ls -t "$rt"/hypr/*/.socket.sock 2>/dev/null | head -n 1 || true)"
        if [[ -n "$sock" && -S "$sock" ]]; then
            export XDG_RUNTIME_DIR="$rt"
            export HYPRLAND_INSTANCE_SIGNATURE="$(basename "$(dirname "$sock")")"
        fi
    fi

    if [[ -n "${HYPRLAND_INSTANCE_SIGNATURE:-}" && -z "${WAYLAND_DISPLAY:-}" ]]; then
        local wd
        wd="$(ls -t "$rt"/wayland-[0-9]* 2>/dev/null | grep -v '\.lock$' | head -n 1 || true)"
        if [[ -n "$wd" && -S "$wd" ]]; then
            export WAYLAND_DISPLAY="$(basename "$wd")"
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
    [[ -f "$out" ]] || return 0
    [[ -n "${HYPRLAND_INSTANCE_SIGNATURE:-}" ]] || return 0
    command -v hyprctl >/dev/null 2>&1 || return 0

    if [[ "$DRY_RUN" == "true" ]]; then
        log "Would load/reload clarity-wm from $out"
        return 0
    fi
    if ! hyprland_matches_running; then
        warn "Running Hyprland (${HYPR_RUNNING_VER:-unknown}) ABI/commit differs from installed Hyprland (${HYPR_DISK_VER:-unknown}); skipping hot-load of clarity-wm."
        warn "Log out and back in to load the newly built plugin under Hyprland ${HYPR_DISK_VER:-new}."
        return 0
    fi
    if hyprctl plugin list 2>/dev/null | grep -q 'clarity-wm'; then
        log "Reloading clarity-wm from $out"
        try hyprctl plugin unload "$out"
    else
        log "Loading clarity-wm from $out"
    fi
    try hyprctl plugin load "$out"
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
# main
# ---------------------------------------------------------------------------
main() {
    parse_args "$@"
    [[ "${EUID}" -ne 0 ]] || die "Run this script as your desktop user, not with sudo. It calls sudo where needed."

    if [[ "$USER_ONLY" == "true" ]]; then
        [[ "$WITH_KEYD" == "true" ]] && warn "--user-only ignores --with-keyd (root changes are skipped)."
        [[ "$WITH_NMCLI_SUDO" == "true" ]] && warn "--user-only ignores --with-nmcli-sudo (root changes are skipped)."
    fi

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
    configure_gtk_decorations
    configure_hyprland_autostart
    deploy_clarity_term
    deploy_clarity_monitor
    deploy_clarity_files
    configure_default_file_manager
    deploy_clarity_network
    deploy_desktop_helper
    deploy_clarity_settings
    deploy_autostart_manager
    deploy_pkg_manager
    if [[ "$USER_ONLY" != "true" ]]; then
        resolve_live_hyprland_env
        deploy_keyd
        deploy_udev_rule
        configure_nmcli_sudo
        configure_tty1_autologin
        retire_legacy_wm_and_watchdog
    fi

    build_wm_plugin
    if [[ "$USER_ONLY" != "true" ]]; then
        enable_services
        retire_legacy_services
        activate_autostart_session
        install_wm_rebuild_hooks
        ensure_wm_plugin_loaded
        start_shell
    else
        log "User-only mode: services, udev, keyd, rebuild hooks and shell start skipped."
        warn "If Clarity Shell is currently running, restart it to load the newly deployed QML tree."
    fi

    log "Done."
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

Verify with:
  qs -c clarity-shell ipc call core ping     # should print pong
EOF
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
    main "$@"
fi
