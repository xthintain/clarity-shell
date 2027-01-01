#!/usr/bin/env bash
# Static and runtime dependency checks for Clarity Shell.
# Run from anywhere: ./tests/check.sh
set -uo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
FAIL=0
HEADLESS="${CLARITY_CHECK_HEADLESS:-false}"

# rustup installs cargo/rustc under ~/.cargo/bin; make sure it is discoverable.
if [[ -d "$HOME/.cargo/bin" ]]; then
    PATH="$HOME/.cargo/bin:$PATH"
    export PATH
fi

pass() { printf '  [PASS] %s\n' "$*"; }
fail() { printf '  [FAIL] %s\n' "$*"; FAIL=1; }
skip() { printf '  [SKIP] %s\n' "$*"; }

ver_ge() {
    [[ "$(printf '%s\n%s\n' "$2" "$1" | sort -V | head -n1)" == "$2" ]]
}

echo "1. Versions"
if [[ "$HEADLESS" == "true" ]]; then
    skip "Hyprland and Quickshell version checks skipped (CLARITY_CHECK_HEADLESS=true)"
elif command -v Hyprland >/dev/null 2>&1; then
    v="$(Hyprland --version 2>/dev/null | awk '/^Hyprland /{print $2; exit}')"
    if ver_ge "${v:-0}" "0.57.0"; then pass "Hyprland $v (>= 0.57)"; else fail "Hyprland ${v:-unknown} < 0.57"; fi
else
    fail "Hyprland not found"
fi
if [[ "$HEADLESS" == "true" ]]; then
    skip "Quickshell version check skipped (CLARITY_CHECK_HEADLESS=true)"
elif command -v qs >/dev/null 2>&1; then
    v="$(qs --version 2>/dev/null | awk '/^Quickshell /{print $2; exit}')"
    if ver_ge "${v:-0}" "0.3.2"; then pass "Quickshell $v (>= 0.3.2)"; else fail "Quickshell ${v:-unknown} < 0.3.2"; fi
else
    fail "qs (Quickshell) not found"
fi

echo "2. Quickshell QML modules"
QMLROOT=""
for d in /usr/lib/qt6/qml /usr/lib64/qt6/qml; do
    [[ -d "$d/Quickshell" ]] && { QMLROOT="$d"; break; }
done
if [[ "$HEADLESS" == "true" ]]; then
    skip "Quickshell QML module checks skipped (CLARITY_CHECK_HEADLESS=true)"
elif [[ -z "$QMLROOT" ]]; then
    fail "Quickshell QML directory not found under /usr/lib*/qt6/qml"
else
    missing=()
    for m in Quickshell.Io Quickshell.Wayland Quickshell.Hyprland \
             Quickshell.Services.Pam Quickshell.Services.Pipewire \
             Quickshell.Services.UPower Quickshell.Services.Mpris \
             Quickshell.Services.Notifications Quickshell.Services.SystemTray \
             Quickshell.Bluetooth Quickshell.Networking; do
        [[ -e "$QMLROOT/${m//./\/}" ]] || missing+=("$m")
    done
    if (( ${#missing[@]} )); then
        fail "missing modules: ${missing[*]}"
    else
        pass "all required modules present in $QMLROOT"
    fi
fi

echo "3. Commands"
if [[ "$HEADLESS" == "true" ]]; then
    skip "desktop command checks skipped (CLARITY_CHECK_HEADLESS=true)"
else
    for c in hyprctl hyprpm hyprpaper hyprlock hyprsunset kitty thunar grim wl-copy wl-paste \
             cliphist jq brightnessctl magick fcitx5 notify-send \
             dbus-update-activation-environment dbus-monitor nmcli xdg-open; do
        if command -v "$c" >/dev/null 2>&1; then
            pass "$c"
        else
            fail "$c not found"
        fi
    done
fi

UT_DIR="$(mktemp -d "${TMPDIR:-/tmp}/clarity-check-ut.XXXXXX")"
trap '[[ -n "${UT_DIR:-}" && -d "$UT_DIR" ]] && rm -rf -- "$UT_DIR"' EXIT

echo "4. Syntax"
if bash -n "$ROOT/install.sh"; then pass "install.sh (bash -n)"; else fail "install.sh syntax"; fi
if bash -n "$ROOT/scripts/clarity-wm-ensure.sh"; then pass "clarity-wm-ensure.sh (bash -n)"; else fail "clarity-wm-ensure.sh syntax"; fi
if sh -n "$ROOT/hypr/scripts/touchpad-toggle.sh"; then pass "touchpad-toggle.sh (sh -n)"; else fail "touchpad-toggle.sh syntax"; fi
if [[ -f "$ROOT/apps/Cargo.toml" && -f "$ROOT/apps/Cargo.lock" ]]; then
    pass "Rust workspace manifest & lockfile present"
else
    fail "missing apps/Cargo.toml or apps/Cargo.lock"
fi
legacy_py_scripts=()
for app in clarity-term clarity-files clarity-network clarity-monitor clarity-settings; do
    if [[ -e "$ROOT/apps/$app/$app" ]]; then
        legacy_py_scripts+=("apps/$app/$app")
    fi
    if [[ -d "$ROOT/apps/$app/__pycache__" ]]; then
        legacy_py_scripts+=("apps/$app/__pycache__")
    fi
done
if (( ${#legacy_py_scripts[@]} == 0 )); then
    pass "no legacy Python app scripts or __pycache__ under apps/clarity-*"
else
    fail "legacy Python app artifacts remain: ${legacy_py_scripts[*]}"
fi
if command -v cargo >/dev/null 2>&1; then
    if cargo check --manifest-path "$ROOT/apps/Cargo.toml" --workspace --locked; then
        pass "Rust workspace cargo check --locked"
    else
        fail "Rust workspace cargo check --locked"
    fi
    if cargo test --manifest-path "$ROOT/apps/Cargo.toml" --workspace --locked; then
        pass "Rust workspace cargo test --locked"
    else
        fail "Rust workspace cargo test --locked"
    fi
else
    skip "cargo not installed (Rust workspace check & tests)"
fi
for app in clarity-term clarity-files clarity-network clarity-monitor clarity-settings; do
    bin="$ROOT/apps/target/release/$app"
    if [[ -f "$bin" ]]; then
        if file -b "$bin" | grep -q 'ELF.*executable'; then
            pass "$app release binary is an ELF executable"
        else
            fail "$app release binary is not an ELF executable"
        fi
    else
        skip "$app release binary not built"
    fi
done
net_bin="$ROOT/apps/target/release/clarity-network"
if [[ -f "$net_bin" ]]; then
    if WAYLAND_DISPLAY= DISPLAY= "$net_bin" --unknown-flag --help >/dev/null 2>&1; then
        pass "clarity-network --unknown-flag --help exits 0"
    else
        fail "clarity-network --unknown-flag --help did not exit 0"
    fi
else
    skip "clarity-network smoke check (release binary not built)"
fi
if python3 -m py_compile "$ROOT/scripts/clarity-desktop-helper" 2>/dev/null; then pass "clarity-desktop-helper (python3 py_compile)"; else fail "clarity-desktop-helper syntax"; fi
if python3 -m py_compile "$ROOT/scripts/clarity-app-launch" 2>/dev/null; then pass "clarity-app-launch (python3 py_compile)"; else fail "clarity-app-launch syntax"; fi
if python3 -m py_compile "$ROOT/scripts/clarity-autostart-helper" 2>/dev/null; then pass "clarity-autostart-helper (python3 py_compile)"; else fail "clarity-autostart-helper syntax"; fi
if python3 -m py_compile "$ROOT/scripts/clarity-keybinds-helper" 2>/dev/null; then pass "clarity-keybinds-helper (python3 py_compile)"; else fail "clarity-keybinds-helper syntax"; fi
if python3 -m py_compile "$ROOT/scripts/pkg" 2>/dev/null; then pass "pkg (python3 py_compile)"; else fail "pkg syntax"; fi
if PYTHONPYCACHEPREFIX="$UT_DIR/pycache" python3 -m py_compile "$ROOT/scripts/clarity-updater" 2>/dev/null; then pass "clarity-updater (python3 py_compile)"; else fail "clarity-updater syntax"; fi
if [[ -f "$ROOT/system/clarity-session.target" ]]; then pass "clarity-session.target present"; else fail "missing system/clarity-session.target"; fi
if [[ -f "$ROOT/system/clarity-update-check.service" && -f "$ROOT/system/clarity-update-check.timer" ]]; then
    if python3 - "$ROOT/system/clarity-update-check.service" "$ROOT/system/clarity-update-check.timer" <<'PYEOF'
import configparser, sys
from pathlib import Path

svc_p, tmr_p = Path(sys.argv[1]), Path(sys.argv[2])
svc = configparser.ConfigParser(interpolation=None)
svc.read(svc_p, encoding="utf-8")
assert svc.has_section("Unit") and svc.has_section("Service"), "service missing [Unit]/[Service]"
assert svc.get("Service", "Type") == "oneshot", svc.get("Service", "Type", fallback="")
assert "clarity-updater" in svc.get("Service", "ExecStart", fallback=""), "service ExecStart missing clarity-updater"

tmr = configparser.ConfigParser(interpolation=None)
tmr.read(tmr_p, encoding="utf-8")
assert tmr.has_section("Unit") and tmr.has_section("Timer") and tmr.has_section("Install"), "timer missing sections"
assert tmr.has_option("Timer", "OnCalendar"), "timer missing OnCalendar"
assert tmr.get("Install", "WantedBy", fallback="") == "timers.target", "timer WantedBy != timers.target"
PYEOF
    then
        pass "clarity-update-check.{service,timer} present and valid INI"
    else
        fail "clarity-update-check.{service,timer} invalid structure"
    fi
else
    fail "missing system/clarity-update-check.service or .timer"
fi
if [[ -f "$ROOT/hyprpm.toml" && -f "$ROOT/plugins/clarity-wm/Makefile" ]]; then
    pass "clarity-wm hyprpm manifest & plugin Makefile present"
else
    fail "missing hyprpm.toml or plugins/clarity-wm/Makefile"
fi
if ! grep -Eq 'persistent_size[[:space:]]*=[[:space:]]*true' "$ROOT/hypr/hyprland.lua"; then
    pass "hyprland.lua delegates window size memory to clarity-wm (no persistent_size = true conflict)"
else
    fail "hyprland.lua still enables persistent_size = true (conflicts with clarity-wm GeomMemory)"
fi
if command -v luac >/dev/null 2>&1; then
    if luac -p "$ROOT/hypr/hyprland.lua"; then pass "hyprland.lua (luac -p)"; else fail "hyprland.lua syntax"; fi
else
    skip "luac not installed"
fi
if command -v lua >/dev/null 2>&1; then
    if CLARITY_LUA="$ROOT/hypr/hyprland.lua" \
       CLARITY_OUTER="$UT_DIR/start-outer.sh" \
       CLARITY_INNER="$UT_DIR/start-inner.sh" \
       lua -e '
        local start_cb, exec_arg
        local noop = function() end
        local dsp_mt = { __index = function() return function() return {} end end }
        local dsp = setmetatable({ window = setmetatable({}, dsp_mt), workspace = setmetatable({}, dsp_mt) }, dsp_mt)
        hl = {
            monitor = noop, env = noop, config = noop, curve = noop, animation = noop,
            window_rule = noop, layer_rule = noop, bind = noop, timer = noop, dispatch = noop,
            dsp = dsp, get_windows = function() return {} end, get_active_window = function() return nil end,
            on = function(ev, fn) if ev == "hyprland.start" then start_cb = fn end end,
            exec_cmd = function(cmd) exec_arg = cmd end,
        }
        dofile(os.getenv("CLARITY_LUA"))
        assert(type(start_cb) == "function", "missing hyprland.start handler")
        start_cb()
        assert(type(exec_arg) == "string" and #exec_arg > 0, "hyprland.start emitted no exec_cmd")
        local out_outer = assert(io.open(os.getenv("CLARITY_OUTER"), "w"))
        out_outer:write(exec_arg, "\n")
        out_outer:close()
        local q = string.char(39)
        local inner = exec_arg:match("^sh %-c " .. q .. "(.*)" .. q .. "$")
        if inner then
            inner = inner:gsub(q .. "\\" .. q .. q, q)
            local out_inner = assert(io.open(os.getenv("CLARITY_INNER"), "w"))
            out_inner:write(inner, "\n")
            out_inner:close()
        end
    ' \
    && sh -n "$UT_DIR/start-outer.sh" \
    && { [[ ! -f "$UT_DIR/start-inner.sh" ]] || sh -n "$UT_DIR/start-inner.sh"; }; then
        pass "hyprland.start shell command (sh -n)"
    else
        fail "hyprland.start shell command syntax"
    fi
else
    skip "lua not installed"
fi
if command -v shellcheck >/dev/null 2>&1; then
    if shellcheck -x "$ROOT/install.sh" "$ROOT/scripts/clarity-wm-ensure.sh" "$ROOT/hypr/scripts/touchpad-toggle.sh"; then
        pass "shellcheck"
    else
        fail "shellcheck"
    fi
else
    skip "shellcheck not installed"
fi

echo "5. Portability"
if grep -RIn --exclude='*.bak.*' --exclude='*.so' --exclude='*.o' '/home/' \
        "$ROOT/quickshell" "$ROOT/hypr" "$ROOT/keyd" "$ROOT/plugins" "$ROOT/scripts" >/dev/null 2>&1; then
    fail "hard-coded /home/ path found:"
    grep -RIn --exclude='*.bak.*' --exclude='*.so' --exclude='*.o' '/home/' \
        "$ROOT/quickshell" "$ROOT/hypr" "$ROOT/keyd" "$ROOT/plugins" "$ROOT/scripts" | head -5
else
    pass "no hard-coded /home/ paths in deployed files"
fi

echo "6. Installer unit tests"

# 6a. detect_distro (Arch, Manjaro, Fedora)
ut_detect_distro() {
    local osr="$1" expect_family="$2" expect_id="$3" expect_ver="${4:-}"
    (
        # shellcheck disable=SC2030
        export CLARITY_OS_RELEASE="$osr"
        # shellcheck disable=SC1091
        source "$ROOT/install.sh"
        detect_distro >/dev/null 2>&1
        [[ "$FAMILY" == "$expect_family" && "$DISTRO_ID" == "$expect_id" ]] \
            && { [[ -z "$expect_ver" ]] || [[ "$VERSION_ID" == "$expect_ver" ]]; }
    )
}

printf 'ID=arch\nPRETTY_NAME="Arch Linux"\n' > "$UT_DIR/os-arch"
if ut_detect_distro "$UT_DIR/os-arch" arch arch; then
    pass "detect_distro: Arch"
else
    fail "detect_distro: Arch"
fi

printf 'ID=manjaro\nID_LIKE=arch\nPRETTY_NAME="Manjaro Linux"\n' > "$UT_DIR/os-manjaro"
if ut_detect_distro "$UT_DIR/os-manjaro" arch manjaro; then
    pass "detect_distro: Manjaro"
else
    fail "detect_distro: Manjaro"
fi

printf 'ID=fedora\nVERSION_ID=45\nPRETTY_NAME="Fedora Linux 45"\n' > "$UT_DIR/os-fedora"
if ut_detect_distro "$UT_DIR/os-fedora" fedora fedora 45; then
    pass "detect_distro: Fedora"
else
    fail "detect_distro: Fedora"
fi

# 6a2. preflight_platform (ostree, Fedora < 44, tuned-ppd conflict)
if (
    # shellcheck disable=SC1091
    source "$ROOT/install.sh"
    touch "$UT_DIR/ostree-booted"
    # 1. ostree rejected (subshell catches die()'s exit 1)
    if ( CLARITY_OSTREE_MARKER="$UT_DIR/ostree-booted" FAMILY=fedora VERSION_ID=44 preflight_platform ) >/dev/null 2>&1; then
        exit 1
    fi
    # 2. Fedora 43 rejected unless --skip-version-check
    if ( CLARITY_OSTREE_MARKER="$UT_DIR/no-ostree" FAMILY=fedora VERSION_ID=43 SKIP_DEPS=false SKIP_VERSION_CHECK=false preflight_platform ) >/dev/null 2>&1; then
        exit 1
    fi
    ( CLARITY_OSTREE_MARKER="$UT_DIR/no-ostree" FAMILY=fedora VERSION_ID=43 SKIP_DEPS=false SKIP_VERSION_CHECK=true preflight_platform ) >/dev/null 2>&1 || exit 1
    # 3. tuned-ppd suppresses power-profiles-daemon in fedora_packages
    FAMILY=fedora
    rpm() { [[ "$1" == "-q" && "$2" == "tuned-ppd" ]]; }
    if fedora_packages | grep -qx 'power-profiles-daemon'; then
        exit 1
    fi
    # 4. without conflict, power-profiles-daemon is included
    rpm() { return 1; }
    fedora_packages | grep -qx 'power-profiles-daemon' || exit 1
    # 5. fcitx5 IME, polkit agent, and gtk portal present on both distros
    fedora_packages | grep -qx 'fcitx5-chinese-addons' || exit 1
    fedora_packages | grep -qx 'hyprpolkitagent' || exit 1
    fedora_packages | grep -qx 'xdg-desktop-portal-gtk' || exit 1
    FAMILY=arch
    pacman() { return 1; }
    arch_packages | grep -qx 'fcitx5-chinese-addons' || exit 1
    arch_packages | grep -qx 'hyprpolkitagent' || exit 1
    arch_packages | grep -qx 'xdg-desktop-portal-gtk' || exit 1
    arch_packages | grep -qx 'power-profiles-daemon' || exit 1
    pacman() { [[ "$1" == "-Qq" && "$2" == "tuned-ppd" ]]; }
    if arch_packages | grep -qx 'power-profiles-daemon'; then
        exit 1
    fi
); then
    pass "preflight_platform: ostree gate, Fedora < 44 gate, tuned-ppd exclusion, and IME/polkit/portal pkgs"
else
    fail "preflight_platform: ostree gate, Fedora < 44 gate, tuned-ppd exclusion, and IME/polkit/portal pkgs"
fi

# 6a3. deploy_hypr_hardware_overrides (VM, NVIDIA, AMD, user-owned preservation, kb_layout)
if (
    # shellcheck disable=SC1091
    source "$ROOT/install.sh"
    DRY_RUN=false
    # 1. VM disables blur/shadow/xray
    HYPR_DIR="$UT_DIR/hw-vm"; mkdir -p "$HYPR_DIR"
    CLARITY_VIRT_OVERRIDE="kvm" CLARITY_DRM_SYSFS="$UT_DIR/no-drm" CLARITY_KB_LAYOUT_OVERRIDE="us" \
        deploy_hypr_hardware_overrides >/dev/null 2>&1
    grep -q 'blur = { enabled = false }' "$HYPR_DIR/gpu.lua" || exit 1
    grep -q 'xray = false' "$HYPR_DIR/gpu.lua" || exit 1
    [[ ! -e "$HYPR_DIR/input.lua" ]] || exit 1
    # 2. NVIDIA sets env + no_hardware_cursors = 2 + direct_scanout = 0
    HYPR_DIR="$UT_DIR/hw-nv"; mkdir -p "$HYPR_DIR" "$UT_DIR/drm-nv/card0/device"
    printf '0x10de\n' > "$UT_DIR/drm-nv/card0/device/vendor"
    CLARITY_VIRT_OVERRIDE="" CLARITY_DRM_SYSFS="$UT_DIR/drm-nv" CLARITY_KB_LAYOUT_OVERRIDE="de" \
        deploy_hypr_hardware_overrides >/dev/null 2>&1
    grep -q 'LIBVA_DRIVER_NAME.*nvidia' "$HYPR_DIR/gpu.lua" || exit 1
    grep -q 'no_hardware_cursors = 2' "$HYPR_DIR/gpu.lua" || exit 1
    grep -q 'kb_layout = "de"' "$HYPR_DIR/input.lua" || exit 1
    # 3. AMD (without Intel) sets no_hardware_cursors = 2; user-edited gpu.lua is preserved
    HYPR_DIR="$UT_DIR/hw-amd"; mkdir -p "$HYPR_DIR" "$UT_DIR/drm-amd/card0/device"
    printf '0x1002\n' > "$UT_DIR/drm-amd/card0/device/vendor"
    CLARITY_VIRT_OVERRIDE="" CLARITY_DRM_SYSFS="$UT_DIR/drm-amd" CLARITY_KB_LAYOUT_OVERRIDE="us" \
        deploy_hypr_hardware_overrides >/dev/null 2>&1
    grep -q 'no_hardware_cursors = 2' "$HYPR_DIR/gpu.lua" || exit 1
    printf -- '-- user custom\n' > "$HYPR_DIR/gpu.lua"
    CLARITY_VIRT_OVERRIDE="kvm" CLARITY_DRM_SYSFS="$UT_DIR/drm-amd" CLARITY_KB_LAYOUT_OVERRIDE="us" \
        deploy_hypr_hardware_overrides >/dev/null 2>&1
    grep -q '^-- user custom$' "$HYPR_DIR/gpu.lua" || exit 1
); then
    pass "deploy_hypr_hardware_overrides: VM/NVIDIA/AMD profiles, kb_layout, and user override preservation"
else
    fail "deploy_hypr_hardware_overrides: VM/NVIDIA/AMD profiles, kb_layout, and user override preservation"
fi

# 6a4. deploy_pam_lock (system-auth & common-auth)
if (
    # shellcheck disable=SC1091
    source "$ROOT/install.sh"
    DRY_RUN=false
    as_root() { "$@"; }
    # system-auth (Fedora / Arch)
    p1="$UT_DIR/pam-sys"; mkdir -p "$p1"; touch "$p1/system-auth"
    CLARITY_PAM_DIR="$p1" deploy_pam_lock >/dev/null 2>&1
    grep -q 'include.*system-auth' "$p1/clarity-lock" || exit 1
    # common-auth (Debian / Ubuntu)
    p2="$UT_DIR/pam-deb"; mkdir -p "$p2"; touch "$p2/common-auth"
    CLARITY_PAM_DIR="$p2" deploy_pam_lock >/dev/null 2>&1
    grep -q '@include common-auth' "$p2/clarity-lock" || exit 1
); then
    pass "deploy_pam_lock: installs system-auth and common-auth PAM lock profiles"
else
    fail "deploy_pam_lock: installs system-auth and common-auth PAM lock profiles"
fi

# 6b. fedora_rewrite_repo: metalink only (inserts baseurl cleanly after [section])
cat > "$UT_DIR/metalink-only.repo" <<'EOF'
[fedora]
name=Fedora $releasever - $basearch
metalink=https://mirrors.fedoraproject.org/metalink?repo=fedora-$releasever&arch=$basearch
enabled=1
EOF
if (
    # shellcheck disable=SC1091
    source "$ROOT/install.sh"
    # shellcheck disable=SC2016
    url='https://mirrors.tuna.tsinghua.edu.cn/fedora/releases/$releasever/Everything/$basearch/os/'
    fedora_rewrite_repo "$UT_DIR/metalink-only.repo" "$url" >/dev/null 2>&1
    line1="$(sed -n '1p' "$UT_DIR/metalink-only.repo")"
    line2="$(sed -n '2p' "$UT_DIR/metalink-only.repo")"
    [[ "$line1" == "[fedora]" ]] \
        && [[ "$line2" == "baseurl=$url" ]] \
        && ! grep -Eq '^[[:space:]]*metalink[[:space:]]*=' "$UT_DIR/metalink-only.repo"
); then
    pass "fedora_rewrite_repo: metalink only"
else
    fail "fedora_rewrite_repo: metalink only"
fi

# 6c. fedora_rewrite_repo: commented baseurl with whitespace + mirrorlist
cat > "$UT_DIR/commented-baseurl.repo" <<'EOF'
[updates]
name=Fedora $releasever - Updates
# baseurl = http://download.example/pub/fedora/linux/updates/$releasever/Everything/$basearch/
mirrorlist=https://mirrors.fedoraproject.org/mirrorlist?repo=updates-$releasever
enabled=1
EOF
if (
    # shellcheck disable=SC1091
    source "$ROOT/install.sh"
    # shellcheck disable=SC2016
    url='https://mirrors.tuna.tsinghua.edu.cn/fedora/updates/$releasever/Everything/$basearch/'
    fedora_rewrite_repo "$UT_DIR/commented-baseurl.repo" "$url" >/dev/null 2>&1
    grep -Fxq "baseurl=$url" "$UT_DIR/commented-baseurl.repo" \
        && ! grep -Eq '^[[:space:]]*mirrorlist[[:space:]]*=' "$UT_DIR/commented-baseurl.repo"
); then
    pass "fedora_rewrite_repo: commented baseurl + mirrorlist"
else
    fail "fedora_rewrite_repo: commented baseurl + mirrorlist"
fi

# 6d. fedora_rewrite_repo: multi-section debuginfo/source preservation
cat > "$UT_DIR/multi-section.repo" <<'EOF'
[fedora]
name=Fedora $releasever - $basearch
#baseurl=http://download.example/pub/fedora/linux/releases/$releasever/Everything/$basearch/os/
metalink=https://mirrors.fedoraproject.org/metalink?repo=fedora-$releasever&arch=$basearch
enabled=1

[fedora-debuginfo]
name=Fedora $releasever - Debug
#baseurl=http://download.example/pub/fedora/linux/releases/$releasever/Everything/$basearch/debug/tree/
metalink=https://mirrors.fedoraproject.org/metalink?repo=fedora-debug-$releasever&arch=$basearch
enabled=0

[fedora-source]
name=Fedora $releasever - Source
metalink=https://mirrors.fedoraproject.org/metalink?repo=fedora-source-$releasever&arch=$basearch
enabled=0
EOF
if (
    # shellcheck disable=SC1091
    source "$ROOT/install.sh"
    # shellcheck disable=SC2016
    url='https://mirrors.tuna.tsinghua.edu.cn/fedora/releases/$releasever/Everything/$basearch/os/'
    fedora_rewrite_repo "$UT_DIR/multi-section.repo" "$url" >/dev/null 2>&1
    # First section rewritten; debuginfo and source sections preserved intact.
    baseurl_count="$(grep -Ec '^[[:space:]]*baseurl[[:space:]]*=' "$UT_DIR/multi-section.repo")"
    # shellcheck disable=SC2016
    [[ "$baseurl_count" -eq 1 ]] \
        && grep -Fxq "baseurl=$url" "$UT_DIR/multi-section.repo" \
        && grep -Fq 'metalink=https://mirrors.fedoraproject.org/metalink?repo=fedora-debug-$releasever&arch=$basearch' "$UT_DIR/multi-section.repo" \
        && grep -Fq '#baseurl=http://download.example/pub/fedora/linux/releases/$releasever/Everything/$basearch/debug/tree/' "$UT_DIR/multi-section.repo" \
        && grep -Fq 'metalink=https://mirrors.fedoraproject.org/metalink?repo=fedora-source-$releasever&arch=$basearch' "$UT_DIR/multi-section.repo"
); then
    pass "fedora_rewrite_repo: multi-section debuginfo/source preserved"
else
    fail "fedora_rewrite_repo: multi-section debuginfo/source preserved"
fi

# 6e. arch_make_pacman_config: Arch allowed, Manjaro refused
cat > "$UT_DIR/pacman.conf" <<'EOF'
[options]
HoldPkg = pacman glibc

[core]
Include = /etc/pacman.d/mirrorlist

[extra]
Include = /etc/pacman.d/mirrorlist
EOF
cat > "$UT_DIR/manjaro-mirrorlist" <<'EOF'
Server = https://mirrors.example.org/manjaro/stable/$repo/$arch
EOF

if (
    CLARITY_PACMAN_CONF="$UT_DIR/pacman.conf"
    export CLARITY_PACMAN_CONF
    # shellcheck disable=SC1091
    source "$ROOT/install.sh"
    # shellcheck disable=SC2034
    DISTRO_ID="arch"
    # shellcheck disable=SC2034
    CN_MIRRORS_REACHED=(https://mirrors.tuna.tsinghua.edu.cn/archlinux)
    conf="$(arch_make_pacman_config 2>/dev/null)"
    # shellcheck disable=SC2016
    [[ -r "$conf" ]] \
        && grep -Fq "$TMP_DIR/mirrorlist" "$conf" \
        && grep -Fq 'Server = https://mirrors.tuna.tsinghua.edu.cn/archlinux/$repo/os/$arch' "$TMP_DIR/mirrorlist" \
        && grep -Fq '/etc/pacman.d/mirrorlist' "$UT_DIR/pacman.conf"
); then
    pass "arch_make_pacman_config: Arch generates temporary config"
else
    fail "arch_make_pacman_config: Arch generates temporary config"
fi

if (
    CLARITY_PACMAN_CONF="$UT_DIR/pacman.conf"
    CLARITY_PACMAN_MIRRORLIST="$UT_DIR/manjaro-mirrorlist"
    export CLARITY_PACMAN_CONF CLARITY_PACMAN_MIRRORLIST
    # shellcheck disable=SC1091
    source "$ROOT/install.sh"
    # shellcheck disable=SC2034
    DISTRO_ID="manjaro"
    # shellcheck disable=SC2034
    CN_MIRRORS_REACHED=(https://mirrors.tuna.tsinghua.edu.cn/archlinux)
    ! arch_make_pacman_config >/dev/null 2>&1
); then
    pass "arch_make_pacman_config: refuses upstream Arch mirrors on Manjaro"
else
    fail "arch_make_pacman_config: refuses upstream Arch mirrors on Manjaro"
fi

# 6f. configure_gtk_decorations: creates, inserts into [Settings], and preserves user choice
mkdir -p "$UT_DIR/gtk/gtk-3.0" "$UT_DIR/gtk/gtk-4.0"
cat > "$UT_DIR/gtk/gtk-3.0/settings.ini" <<'EOF'
[Settings]
gtk-application-prefer-dark-theme=1
EOF
cat > "$UT_DIR/gtk/gtk-4.0/settings.ini" <<'EOF'
[Settings]
gtk-decoration-layout=close:
EOF
if (
    export CLARITY_GTK_CONFIG_DIR="$UT_DIR/gtk"
    # shellcheck disable=SC1091
    source "$ROOT/install.sh"
    configure_gtk_decorations >/dev/null 2>&1
    grep -Fxq 'gtk-decoration-layout=appmenu:minimize,maximize,close' "$UT_DIR/gtk/gtk-3.0/settings.ini" \
        && grep -Fxq 'gtk-application-prefer-dark-theme=1' "$UT_DIR/gtk/gtk-3.0/settings.ini" \
        && grep -Fxq 'gtk-decoration-layout=close:' "$UT_DIR/gtk/gtk-4.0/settings.ini" \
        && ! grep -Fxq 'gtk-decoration-layout=appmenu:minimize,maximize,close' "$UT_DIR/gtk/gtk-4.0/settings.ini"
); then
    pass "configure_gtk_decorations: inserts under [Settings] and preserves existing layout"
else
    fail "configure_gtk_decorations: inserts under [Settings] and preserves existing layout"
fi

mkdir -p "$UT_DIR/gtk-empty"
if (
    export CLARITY_GTK_CONFIG_DIR="$UT_DIR/gtk-empty"
    # shellcheck disable=SC1091
    source "$ROOT/install.sh"
    configure_gtk_decorations >/dev/null 2>&1
    grep -Fxq '[Settings]' "$UT_DIR/gtk-empty/gtk-3.0/settings.ini" \
        && grep -Fxq 'gtk-decoration-layout=appmenu:minimize,maximize,close' "$UT_DIR/gtk-empty/gtk-3.0/settings.ini" \
        && grep -Fxq '[Settings]' "$UT_DIR/gtk-empty/gtk-4.0/settings.ini" \
        && grep -Fxq 'gtk-decoration-layout=appmenu:minimize,maximize,close' "$UT_DIR/gtk-empty/gtk-4.0/settings.ini"
); then
    pass "configure_gtk_decorations: initializes missing gtk-3.0 and gtk-4.0 settings.ini"
else
    fail "configure_gtk_decorations: initializes missing gtk-3.0 and gtk-4.0 settings.ini"
fi

# 6g. configure_hyprland_autostart: prepends before .bashrc and stays idempotent
mkdir -p "$UT_DIR/home-bash"
cat > "$UT_DIR/home-bash/.bash_profile" <<'EOF'
if [ -f ~/.bashrc ]; then
    . ~/.bashrc
fi
EOF
if (
    export CLARITY_PROFILE_HOME="$UT_DIR/home-bash"
    export CLARITY_LOGIN_SHELL="/bin/bash"
    # shellcheck disable=SC1091
    source "$ROOT/install.sh"
    configure_hyprland_autostart >/dev/null 2>&1
    configure_hyprland_autostart >/dev/null 2>&1
    start_count="$(grep -Fxc '# >>> Clarity Shell Hyprland autostart >>>' "$UT_DIR/home-bash/.bash_profile")"
    first_line="$(sed -n '1p' "$UT_DIR/home-bash/.bash_profile")"
    [[ "$start_count" -eq 1 ]] \
        && [[ "$first_line" == '# >>> Clarity Shell Hyprland autostart >>>' ]] \
        && grep -Fq 'exec start-hyprland' "$UT_DIR/home-bash/.bash_profile" \
        && grep -Fq '. ~/.bashrc' "$UT_DIR/home-bash/.bash_profile" \
        && bash -n "$UT_DIR/home-bash/.bash_profile"
); then
    pass "configure_hyprland_autostart: prepends idempotently before .bashrc"
else
    fail "configure_hyprland_autostart: prepends idempotently before .bashrc"
fi

# 6h. configure_tty1_autologin: writes valid systemd drop-in with literal ${TERM}
if (
    export CLARITY_AUTOLOGIN_DIR="$UT_DIR/getty-dropin"
    export CLARITY_AUTOLOGIN_USER="alice"
    # shellcheck disable=SC1091
    source "$ROOT/install.sh"
    configure_tty1_autologin >/dev/null 2>&1
    f="$UT_DIR/getty-dropin/clarity-autologin.conf"
    # shellcheck disable=SC2016
    [[ -f "$f" ]] \
        && grep -Fxq 'ExecStart=' "$f" \
        && grep -Fq -- '--autologin alice - ${TERM}' "$f"
); then
    pass "configure_tty1_autologin: writes systemd drop-in with --autologin and literal \${TERM}"
else
    fail "configure_tty1_autologin: writes systemd drop-in with --autologin and literal \${TERM}"
fi

# 6i. clarity-desktop-helper: carves PNG logo from ELF, copies binary to target dir, creates & removes .desktop
if python3 - "$ROOT/scripts/clarity-desktop-helper" "$UT_DIR/desktop-ut" <<'PYEOF'
import json, os, struct, subprocess, sys, zlib
from pathlib import Path

helper, base = Path(sys.argv[1]), Path(sys.argv[2])
fake_home = base / "home"
dl_dir = fake_home / "Downloads"
target_dir = fake_home / "MyApps"
dl_dir.mkdir(parents=True, exist_ok=True)

def make_png(w: int, h: int) -> bytes:
    def chunk(ctype: bytes, data: bytes) -> bytes:
        return struct.pack(">I", len(data)) + ctype + data + struct.pack(">I", zlib.crc32(ctype + data) & 0xFFFFFFFF)
    ihdr = struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0)
    raw = b"".join(b"\x00" + b"\x0a\x84\xff" * w for _ in range(h))
    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", ihdr) + chunk(b"IDAT", zlib.compress(raw)) + chunk(b"IEND", b"")

# Build synthetic ELF binary with an embedded 128x128 PNG logo
png_bytes = make_png(128, 128)
fake_elf = dl_dir / "DemoTool-1.0-x86_64"
fake_elf.write_bytes(b"\x7fELF" + b"\x00" * 60 + png_bytes + b"\x00" * 32)

env = {
    **os.environ,
    "HOME": str(fake_home),
    "XDG_DATA_HOME": str(fake_home / ".local" / "share"),
    "XDG_CACHE_HOME": str(fake_home / ".cache"),
}

def run_json(*args: str) -> dict:
    p = subprocess.run([sys.executable, str(helper), *args], env=env, capture_output=True, text=True, check=True)
    return json.loads(p.stdout)

ins = run_json("inspect", str(fake_elf))
assert ins["ok"] and ins["binaryKind"] == "elf", ins
assert ins["selectedIcon"].endswith(".png") and Path(ins["selectedIcon"]).read_bytes() == png_bytes, ins

inst = run_json(
    "install",
    "--source", str(fake_elf),
    "--target-dir", str(target_dir),
    "--name", "Demo Tool",
    "--icon-path", ins["selectedIcon"],
)
entry = inst["entry"]
copied_bin = Path(entry["binaryPath"])
desktop_file = Path(entry["desktopPath"])
icon_file = Path(entry["iconPath"])
assert copied_bin.parent == target_dir.resolve() and copied_bin.is_file() and os.access(copied_bin, os.X_OK)
assert desktop_file.is_file() and icon_file.is_file() and icon_file.read_bytes() == png_bytes
text = desktop_file.read_text("utf-8")
assert f"Exec={copied_bin}" in text and "X-Clarity-Managed=true" in text

listed = run_json("list")
assert any(e["desktopPath"] == str(desktop_file) for e in listed["entries"])

# Duplicate check: second install without --overwrite must be rejected with duplicate=True
dup_proc = subprocess.run(
    [sys.executable, str(helper), "install", "--source", str(fake_elf), "--target-dir", str(target_dir), "--name", "Demo Tool"],
    env=env, capture_output=True, text=True, check=False,
)
assert dup_proc.returncode == 2, dup_proc.stdout
dup_res = json.loads(dup_proc.stdout)
assert dup_res.get("ok") is False and dup_res.get("duplicate") is True and len(dup_res.get("conflicts", [])) >= 1, dup_res

# Duplicate name check even with a different slug
dup_name = subprocess.run(
    [sys.executable, str(helper), "install", "--source", str(fake_elf), "--target-dir", str(target_dir), "--name", "Demo Tool", "--slug", "demo-tool-2"],
    env=env, capture_output=True, text=True, check=False,
)
assert dup_name.returncode == 2 and json.loads(dup_name.stdout).get("duplicate") is True

# Explicit --overwrite succeeds cleanly
ov = run_json("install", "--source", str(fake_elf), "--target-dir", str(target_dir), "--name", "Demo Tool", "--overwrite")
assert ov["ok"] is True

rm = run_json("remove", "--desktop-path", str(desktop_file), "--delete-binary")
assert rm["ok"] and rm["removedBinary"] is True
assert not desktop_file.exists() and not copied_bin.exists() and not icon_file.exists()
PYEOF
then
    pass "clarity-desktop-helper: carves ELF PNG logo, copies binary, creates and removes .desktop"
else
    fail "clarity-desktop-helper: carves ELF PNG logo, copies binary, creates and removes .desktop"
fi

# 6j. configure_default_file_manager: sets inode/directory + FileManager1 while preserving other MIME defaults
cat > "$UT_DIR/mimeapps.list" <<'EOF'
[Default Applications]
text/html=google-chrome.desktop
inode/directory=thunar.desktop

[Added Associations]
text/html=google-chrome.desktop;
EOF
if (
    export CLARITY_MIMEAPPS_FILE="$UT_DIR/mimeapps.list"
    export CLARITY_DBUS_SERVICES_DIR="$UT_DIR/dbus-services"
    # shellcheck disable=SC1091
    source "$ROOT/install.sh"
    configure_default_file_manager >/dev/null 2>&1
    grep -Fxq 'inode/directory=io.clarity.Files.desktop' "$UT_DIR/mimeapps.list" \
        && grep -Fxq 'x-scheme-handler/file=io.clarity.Files.desktop' "$UT_DIR/mimeapps.list" \
        && grep -Fxq 'text/html=google-chrome.desktop' "$UT_DIR/mimeapps.list" \
        && ! grep -Fxq 'inode/directory=thunar.desktop' "$UT_DIR/mimeapps.list" \
        && grep -Fxq 'Name=org.freedesktop.FileManager1' "$UT_DIR/dbus-services/org.freedesktop.FileManager1.service" \
        && grep -Fq 'clarity-files --dbus-service' "$UT_DIR/dbus-services/org.freedesktop.FileManager1.service"
); then
    pass "configure_default_file_manager: updates mimeapps.list and FileManager1 D-Bus service"
else
    fail "configure_default_file_manager: updates mimeapps.list and FileManager1 D-Bus service"
fi

# 6k. clarity-autostart-helper: adds/lists/toggles/removes managed systemd & XDG autostart entries
if python3 - "$ROOT/scripts/clarity-autostart-helper" "$UT_DIR/autostart-ut" <<'PYEOF'
import json, os, subprocess, sys
from pathlib import Path

helper, base = Path(sys.argv[1]), Path(sys.argv[2])
cfg_home = base / "config"
data_home = base / "share"
autostart_dir = cfg_home / "autostart"
autostart_dir.mkdir(parents=True, exist_ok=True)
data_home.mkdir(parents=True, exist_ok=True)

# Seed a synthetic user XDG autostart entry
xdg_file = autostart_dir / "SampleTray.desktop"
xdg_file.write_text(
    "[Desktop Entry]\nType=Application\nName=Sample Tray\nExec=/usr/bin/true --tray\nIcon=applications-system\n",
    encoding="utf-8",
)

env = {
    **os.environ,
    "HOME": str(base),
    "XDG_CONFIG_HOME": str(cfg_home),
    "XDG_DATA_HOME": str(data_home),
    "CLARITY_NO_SYSTEMCTL": "1",
    "CLARITY_SKIP_SYS_AUTOSTART": "1",
}

def run_json(*args: str) -> dict:
    p = subprocess.run([sys.executable, str(helper), *args], env=env, capture_output=True, text=True, check=True)
    return json.loads(p.stdout)

added = run_json(
    "add",
    "--name", "Test Sync",
    "--exec", "/usr/bin/true --flag",
    "--delay", "5",
    "--restart",
)
assert added["ok"] is True and added["unit"] == "clarity-autostart-test-sync.service", added
unit_file = Path(added["path"])
assert unit_file.is_file(), unit_file
unit_text = unit_file.read_text("utf-8")
assert "WantedBy=clarity-session.target" in unit_text, unit_text
assert "Restart=on-failure" in unit_text, unit_text
assert "StartLimitIntervalSec=30" in unit_text and "StartLimitBurst=5" in unit_text, unit_text
assert "sleep 5" in unit_text, unit_text
wants_link = cfg_home / "systemd" / "user" / "clarity-session.target.wants" / "clarity-autostart-test-sync.service"
assert wants_link.is_symlink(), wants_link

# Adding a non-executable local binary automatically grants +x (prevents 203/EXEC restart loops)
non_exec = base / "non-exec-app"
non_exec.write_text("#!/bin/sh\nexit 0\n", encoding="utf-8")
os.chmod(non_exec, 0o644)
assert not os.access(non_exec, os.X_OK)
added_nx = run_json("add", "--name", "Auto Chmod App", "--exec", str(non_exec), "--restart")
assert added_nx["ok"] is True and os.access(non_exec, os.X_OK), added_nx
run_json("remove", "--kind", "managed", "--id", added_nx["unit"])

listed = run_json("list")
apps = [a for a in listed["items"] if a.get("group") == "autostart"]
managed_items = [a for a in apps if a["kind"] == "managed" and a["unit"] == "clarity-autostart-test-sync.service"]
xdg_items = [a for a in apps if a["kind"] == "xdg" and a["id"] == "SampleTray.desktop"]
assert len(managed_items) == 1 and managed_items[0]["enabled"] is True and managed_items[0]["delay"] == 5, managed_items
assert len(xdg_items) == 1 and xdg_items[0]["enabled"] is True, xdg_items

# Toggle XDG off and back on
run_json("toggle", "--kind", "xdg", "--id", "SampleTray.desktop", "--enabled", "false")
txt_off = xdg_file.read_text("utf-8")
assert "Hidden=true" in txt_off and "X-GNOME-Autostart-enabled=false" in txt_off, txt_off
listed_off = run_json("list")
xdg_off = [a for a in listed_off["items"] if a["kind"] == "xdg" and a["id"] == "SampleTray.desktop"][0]
assert xdg_off["enabled"] is False, xdg_off

run_json("toggle", "--kind", "xdg", "--id", "SampleTray.desktop", "--enabled", "true")
txt_on = xdg_file.read_text("utf-8")
assert "Hidden=false" in txt_on and "X-GNOME-Autostart-enabled=true" in txt_on, txt_on

# Toggle managed off and remove
run_json("toggle", "--kind", "managed", "--id", "clarity-autostart-test-sync.service", "--enabled", "false")
assert not wants_link.exists() and not wants_link.is_symlink()

rm = run_json("remove", "--kind", "managed", "--id", "clarity-autostart-test-sync.service")
assert rm["ok"] is True and not unit_file.exists(), rm
PYEOF
then
    pass "clarity-autostart-helper: adds, lists, toggles and removes managed systemd & XDG autostart entries"
else
    fail "clarity-autostart-helper: adds, lists, toggles and removes managed systemd & XDG autostart entries"
fi

# 6l. clarity-desktop-helper: inspects & installs Electron .tar.gz with app.asar logo extraction
if python3 - "$ROOT/scripts/clarity-desktop-helper" "$UT_DIR/tar-desktop-ut" <<'PYEOF'
import io, json, os, struct, subprocess, sys, tarfile, zlib
from pathlib import Path

helper, base = Path(sys.argv[1]), Path(sys.argv[2])
fake_home = base / "home"
dl_dir = fake_home / "Downloads"
apps_target = fake_home / "Applications"
dl_dir.mkdir(parents=True, exist_ok=True)

def make_png(w: int, h: int, rgb: bytes) -> bytes:
    def chunk(ctype: bytes, data: bytes) -> bytes:
        return struct.pack(">I", len(data)) + ctype + data + struct.pack(">I", zlib.crc32(ctype + data) & 0xFFFFFFFF)
    ihdr = struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0)
    raw = b"".join(b"\x00" + rgb * w for _ in range(h))
    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", ihdr) + chunk(b"IDAT", zlib.compress(raw)) + chunk(b"IEND", b"")

def make_asar(files_dict: dict[str, bytes]) -> bytes:
    payload = bytearray()
    tree: dict[str, dict] = {}
    for fname, data in files_dict.items():
        tree[fname] = {"size": len(data), "offset": str(len(payload))}
        payload.extend(data)
    hdr_json = json.dumps({"files": tree}).encode("utf-8")
    pad = (4 - (len(hdr_json) % 4)) % 4
    hdr_padded = hdr_json + b"\x00" * pad
    string_pickle = struct.pack("<I", len(hdr_json)) + hdr_padded
    outer_pickle = struct.pack("<I", len(string_pickle)) + string_pickle
    return struct.pack("<II", 4, len(outer_pickle)) + outer_pickle + bytes(payload)

icon_png = make_png(256, 256, b"\x5b\x9b\xf8")
tray_png = make_png(32, 32, b"\xff\xff\xff")
pkg_json = json.dumps({
    "name": "nebula-studio",
    "productName": "Nebula Studio",
    "description": "Synthetic Electron Tarball App",
}).encode("utf-8")
asar_bytes = make_asar({
    "icon.png": icon_png,
    "trayTemplate.png": tray_png,
    "package.json": pkg_json,
})

tar_path = dl_dir / "NebulaStudio-1.0-x64.tar.gz"
with tarfile.open(tar_path, "w:gz") as tf:
    def add_bytes(arcname: str, data: bytes, mode: int = 0o644) -> None:
        ti = tarfile.TarInfo(name=arcname)
        ti.size = len(data)
        ti.mode = mode
        tf.addfile(ti, io.BytesIO(data))
    add_bytes("NebulaStudio-x64/nebula-studio", b"\x7fELF" + b"\x00" * 64, 0o755)
    add_bytes("NebulaStudio-x64/chrome-sandbox", b"\x7fELF" + b"\x00" * 32, 0o755)
    add_bytes("NebulaStudio-x64/resources/app.asar", asar_bytes, 0o644)

env = {
    **os.environ,
    "HOME": str(fake_home),
    "XDG_DATA_HOME": str(fake_home / ".local" / "share"),
    "XDG_CACHE_HOME": str(fake_home / ".cache"),
}

def run_json(*args: str) -> dict:
    p = subprocess.run([sys.executable, str(helper), *args], env=env, capture_output=True, text=True, check=True)
    return json.loads(p.stdout)

scan = run_json("scan-downloads")
assert any(i["path"] == str(tar_path.resolve()) and i["kind"] == "archive" for i in scan["items"]), scan

ins = run_json("inspect", str(tar_path))
assert ins["ok"] and ins["binaryKind"] == "archive", ins
assert ins["name"] == "Nebula Studio" and ins["archiveExec"] == "nebula-studio", ins
assert ins["selectedIcon"].endswith(".png") and Path(ins["selectedIcon"]).read_bytes() == icon_png, ins

inst = run_json(
    "install",
    "--source", str(tar_path),
    "--target-dir", str(apps_target),
    "--copy-mode", "archive",
    "--archive-exec", ins["archiveExec"],
    "--name", ins["name"],
    "--slug", ins["slug"],
    "--icon-path", ins["selectedIcon"],
)
entry = inst["entry"]
dst_bin = Path(entry["binaryPath"])
dst_root = Path(entry["installedRoot"])
desktop_file = Path(entry["desktopPath"])
icon_file = Path(entry["iconPath"])
assert dst_root.is_dir() and dst_bin.is_file() and os.access(dst_bin, os.X_OK), entry
assert (dst_root / "resources" / "app.asar").is_file()
assert desktop_file.is_file() and icon_file.read_bytes() == icon_png

rm = run_json("remove", "--desktop-path", str(desktop_file), "--delete-binary")
assert rm["ok"] and rm["removedBinary"] is True
assert not desktop_file.exists() and not dst_root.exists() and not icon_file.exists()
PYEOF
then
    pass "clarity-desktop-helper: inspects, extracts app.asar logo, installs and removes .tar.gz app"
else
    fail "clarity-desktop-helper: inspects, extracts app.asar logo, installs and removes .tar.gz app"
fi

# 6m. pkg: converts real .deb and Arch .pkg.tar.zst into valid .rpm via fpm
if command -v rpmbuild >/dev/null 2>&1 && { command -v fpm >/dev/null 2>&1 || [[ -x "$HOME/bin/fpm" ]] || [[ -x "$HOME/.local/bin/fpm" ]]; }; then
    if python3 - "$ROOT/scripts/pkg" "$UT_DIR/pkg-ut" <<'PYEOF'
import os, shutil, subprocess, sys
from pathlib import Path

pkg_bin, base = Path(sys.argv[1]), Path(sys.argv[2])
src_dir = base / "src" / "usr" / "bin"
out_dir = base / "out"
src_dir.mkdir(parents=True, exist_ok=True)
out_dir.mkdir(parents=True, exist_ok=True)

demo = src_dir / "clarity-pkg-ut-bin"
demo.write_text("#!/bin/sh\necho ok\n", encoding="utf-8")
demo.chmod(0o755)

env = {
    **os.environ,
    "PATH": f"{Path.home() / '.local' / 'bin'}:{Path.home() / 'bin'}:{os.environ.get('PATH', '')}",
    "XDG_CACHE_HOME": str(base / "cache"),
}
fpm = shutil.which("fpm", path=env["PATH"])
assert fpm, "fpm not found on PATH"

deb_in = base / "demo_1.0.0_amd64.deb"
arch_in = base / "demo-1.0.0-1-x86_64.pkg.tar.zst"
subprocess.run([fpm, "-s", "dir", "-t", "deb", "-n", "clarity-pkg-ut", "-v", "1.0.0", "-a", "x86_64", "-C", str(base / "src"), "-p", str(deb_in), "usr/bin/clarity-pkg-ut-bin"], env=env, check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
subprocess.run([fpm, "-s", "dir", "-t", "pacman", "-n", "clarity-pkg-ut", "-v", "1.0.0", "-a", "x86_64", "--pacman-compression", "zstd", "-C", str(base / "src"), "-p", str(arch_in), "usr/bin/clarity-pkg-ut-bin"], env=env, check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)

rpm_from_deb = out_dir / "from-deb.rpm"
rpm_from_arch = out_dir / "from-arch.rpm"
subprocess.run([sys.executable, str(pkg_bin), "convert", str(deb_in), "-o", str(rpm_from_deb)], env=env, check=True, stdout=subprocess.DEVNULL)
subprocess.run([sys.executable, str(pkg_bin), "convert", str(arch_in), "-o", str(rpm_from_arch)], env=env, check=True, stdout=subprocess.DEVNULL)

for r in (rpm_from_deb, rpm_from_arch):
    assert r.is_file() and r.stat().st_size > 0, r
    ql = subprocess.run(["rpm", "-qlp", str(r)], capture_output=True, text=True, check=True).stdout
    assert "/usr/bin/clarity-pkg-ut-bin" in ql, ql
PYEOF
    then
        pass "pkg: converts .deb and Arch .pkg.tar.zst to valid .rpm via fpm"
    else
        fail "pkg: converts .deb and Arch .pkg.tar.zst to valid .rpm via fpm"
    fi
else
    skip "pkg conversion test (fpm or rpmbuild not installed)"
fi

# 6n. install.sh: completion snapshot, accurate error diagnostics, auto-retry, and fast resume
if (
    export CLARITY_STATE_DIR="$UT_DIR/install-state-ut"
    export CLARITY_LOG_DIR="$UT_DIR/install-state-ut/logs"
    # shellcheck disable=SC1091
    source "$ROOT/install.sh"
    ASSUME_YES=true
    DRY_RUN=false

    # Define 3 lightweight synthetic steps to exercise success -> failure -> resume -> auto-retry
    _ut_trace="$UT_DIR/install-state-ut/trace.log"
    mkdir -p "$CLARITY_STATE_DIR"
    ut_step_a() { echo "step_a_ran" >> "$_ut_trace"; }
    ut_step_b() {
        echo "step_b_ran" >> "$_ut_trace"
        if [[ ! -f "$UT_DIR/install-state-ut/allow-b" ]]; then
            die "simulated config permission failure"
        fi
    }
    ut_step_c() {
        echo "step_c_ran" >> "$_ut_trace"
        if [[ ! -f "$UT_DIR/install-state-ut/allow-c" ]]; then
            touch "$UT_DIR/install-state-ut/allow-c"
            false
        fi
    }
    INSTALL_STEPS=(
        "step_a|ut_step_a|Synthetic step A"
        "step_b|ut_step_b|Synthetic step B"
        "step_c|ut_step_c|Synthetic step C"
    )

    # First run: step_a succeeds, step_b fails with explicit die() diagnostics
    run_step "step_a" "ut_step_a" "Synthetic step A" 1 3 >/dev/null
    err_out="$UT_DIR/install-state-ut/b-err.txt"
    if run_step "step_b" "ut_step_b" "Synthetic step B" 2 3 >"$err_out" 2>&1; then
        exit 1
    fi

    # Verify accurate error report & snapshot persistence
    grep -Fq "step_b" "$err_out"
    grep -Fq "simulated config permission failure" "$err_out"
    grep -Fq "ut_step_b()" "$err_out"
    [[ -f "$SNAPSHOT_FILE" && -f "$LAST_LOG_FILE" ]]
    grep -Fq "OVERALL=failed" "$SNAPSHOT_FILE"
    grep -Fq "LAST_FAILED_STEP=step_b" "$SNAPSHOT_FILE"
    grep -Fq "STEP|step_a|done|" "$SNAPSHOT_FILE"
    grep -Fq "STEP|step_b|failed|" "$SNAPSHOT_FILE"

    # Reload snapshot in a clean memory state and verify resume skips step_a and finishes step_b
    snapshot_load
    [[ "${STEP_STATUS[step_a]}" == "done" && "${STEP_STATUS[step_b]}" == "failed" ]]
    touch "$UT_DIR/install-state-ut/allow-b"
    run_step "step_b" "ut_step_b" "Synthetic step B" 2 3 >/dev/null

    # Exercise --retries 1 recovering a transient command failure (false -> exit 1) on attempt 2
    AUTO_RETRIES=1
    run_step "step_c" "ut_step_c" "Synthetic step C" 3 3 >/dev/null 2>&1
    SNAPSHOT_OVERALL="completed"
    snapshot_save

    # Verify final snapshot & trace counts (step_a ran once, step_b ran twice, step_c retried once -> ran twice)
    [[ "$(grep -c '^step_a_ran$' "$_ut_trace")" -eq 1 ]]
    [[ "$(grep -c '^step_b_ran$' "$_ut_trace")" -eq 2 ]]
    [[ "$(grep -c '^step_c_ran$' "$_ut_trace")" -eq 2 ]]
    grep -Fq "OVERALL=completed" "$SNAPSHOT_FILE"
    grep -Fq "STEP|step_b|done|" "$SNAPSHOT_FILE"
    grep -Fq "STEP|step_c|done|" "$SNAPSHOT_FILE"
); then
    pass "install.sh: completion snapshot, error diagnostics, local auto-retry, and resume"
else
    fail "install.sh: completion snapshot, error diagnostics, local auto-retry, and resume"
fi

# 6o. install.sh CLI: --list-steps, --status, --dry-run --only
if (
    export CLARITY_STATE_DIR="$UT_DIR/install-cli-ut"
    out_list="$(TMPDIR="$UT_DIR" "$ROOT/install.sh" --list-steps)"
    out_status="$(TMPDIR="$UT_DIR" "$ROOT/install.sh" --status)"
    out_only="$(TMPDIR="$UT_DIR" "$ROOT/install.sh" --dry-run --user-only --only deploy_hypr --yes)"
    grep -Fq "build_wm_plugin" <<<"$out_list" \
        && grep -Fq "Clarity Shell 安装步骤与快照状态" <<<"$out_status" \
        && grep -Fq "部署 Hyprland" <<<"$out_only"
); then
    pass "install.sh CLI: --list-steps, --status, and --dry-run --only"
else
    fail "install.sh CLI: --list-steps, --status, and --dry-run --only"
fi

# 6p. clarity-keybinds-helper: lists, overrides, detects conflicts, writes valid Lua, adds/removes custom shortcuts
if python3 - "$ROOT/scripts/clarity-keybinds-helper" "$UT_DIR/keybinds-ut" <<'PYEOF'
import json, os, shutil, subprocess, sys
from pathlib import Path

helper, base = Path(sys.argv[1]), Path(sys.argv[2])
cfg = base / "config"
cfg.mkdir(parents=True, exist_ok=True)
env = {**os.environ, "XDG_CONFIG_HOME": str(cfg), "CLARITY_NO_HYPRCTL": "1"}

def run_json(*args: str, expect_rc: int = 0) -> dict:
    p = subprocess.run([sys.executable, str(helper), *args], env=env, capture_output=True, text=True, check=False)
    assert p.returncode == expect_rc, (p.returncode, p.stdout, p.stderr)
    return json.loads(p.stdout)

lst = run_json("list")
assert lst["ok"] and lst["stats"]["total"] >= 40, lst["stats"]
assert lst["stats"]["conflicts"] == 0, lst["stats"]
assert any(x["id"] == "lock_screen_win" and x["combo"] == "SUPER + L" and x["enabled"] is True for x in lst["items"]), lst["items"]

# Override built-in terminal shortcut and verify Lua file generation
res = run_json("set", "--id", "terminal", "--combo", "SUPER + SHIFT + Return")
assert res["ok"] and res["combo"] == "SUPER + SHIFT + Return", res
lua_file = cfg / "hypr" / "clarity-keybinds.lua"
assert lua_file.is_file(), lua_file
lua_txt = lua_file.read_text("utf-8")
assert '["terminal"]' in lua_txt and 'SUPER + SHIFT + Return' in lua_txt, lua_txt
if shutil.which("luac"):
    subprocess.run(["luac", "-p", str(lua_file)], check=True)

# Conflict detection rejects duplicate combo without --force
conf = run_json("set", "--id", "files", "--combo", "SUPER + SHIFT + Return", expect_rc=2)
assert conf["ok"] is False and conf["conflict"] is True, conf

# Add, toggle, and remove custom shortcut
added = run_json("add", "--name", "My Note", "--combo", "CTRL + ALT + N", "--exec", "clarity-term")
cid = added["item"]["id"]
assert added["ok"] and cid.startswith("custom-"), added
run_json("toggle", "--id", cid, "--enabled", "false")
after_tog = run_json("list")
c_item = [x for x in after_tog["items"] if x["id"] == cid][0]
assert c_item["enabled"] is False, c_item
run_json("remove", "--id", cid)
run_json("reset", "--all")
final = run_json("list")
assert final["stats"]["modified"] == 0 and final["stats"]["custom"] == 0, final["stats"]
PYEOF
then
    pass "clarity-keybinds-helper: overrides, conflict check, valid Lua output, custom add/remove, reset"
else
    fail "clarity-keybinds-helper: overrides, conflict check, valid Lua output, custom add/remove, reset"
fi

# 6q. install.sh: configure_terminal_shell, idempotent deploy_quickshell, and --update dry-run
if (
    export CLARITY_STATE_DIR="$UT_DIR/install-upd-ut"
    export CLARITY_KITTY_CONF="$UT_DIR/install-upd-ut/kitty/kitty.conf"
    export CLARITY_FISH_BIN="/usr/bin/fish"
    # shellcheck disable=SC1091
    source "$ROOT/install.sh"
    DRY_RUN=false

    # 1. configure_terminal_shell writes fish when missing and preserves custom shell
    configure_terminal_shell >/dev/null
    grep -Fxq "shell /usr/bin/fish" "$CLARITY_KITTY_CONF"
    printf 'shell /bin/zsh\nfont_size 12\n' > "$CLARITY_KITTY_CONF"
    configure_terminal_shell >/dev/null
    grep -Fxq "shell /bin/zsh" "$CLARITY_KITTY_CONF"
    ! grep -Fq "/usr/bin/fish" "$CLARITY_KITTY_CONF"

    # 2. deploy_quickshell skips backup when unchanged and prunes backups to <= 3
    QS_DIR="$UT_DIR/install-upd-ut/quickshell/clarity-shell"
    TS="20260101_000001"
    deploy_quickshell >/dev/null
    TS="20260101_000002"
    deploy_quickshell >/dev/null
    [[ ! -e "${QS_DIR}.bak.20260101_000002" ]]
    for ts in 20260101_000003 20260101_000004 20260101_000005 20260101_000006; do
        printf '// drift %s\n' "$ts" >> "$QS_DIR/shell.qml"
        TS="$ts"
        deploy_quickshell >/dev/null
    done
    bak_count="$(find "$(dirname "$QS_DIR")" -maxdepth 1 -name 'clarity-shell.bak.*' | wc -l)"
    [[ "$bak_count" -eq 3 ]]

    # 3. --update --dry-run plans the exact incremental deploy steps
    out_upd="$(TMPDIR="$UT_DIR" "$ROOT/install.sh" --update --dry-run)"
    grep -Fq "deploy_hypr" <<<"$out_upd" \
        && grep -Fq "deploy_quickshell" <<<"$out_upd" \
        && grep -Fq "deploy_apps" <<<"$out_upd" \
        && grep -Fq "deploy_helpers" <<<"$out_upd" \
        && grep -Fq "reload_session" <<<"$out_upd"
); then
    pass "install.sh: configure_terminal_shell, idempotent deploy_quickshell, and --update"
else
    fail "install.sh: configure_terminal_shell, idempotent deploy_quickshell, and --update"
fi

# 6r. clarity-app-launch: Exec parsing, symlink exe resolution, failure reporting, stale lock safety
if python3 - "$ROOT/scripts/clarity-app-launch" "$UT_DIR/app-launch-ut" <<'PY'
import importlib.machinery
import importlib.util
import json
import os
import socket
import subprocess
import sys
from pathlib import Path

script_path = sys.argv[1]
base = Path(sys.argv[2])
base.mkdir(parents=True, exist_ok=True)
data_home = base / "data"
apps_dir = data_home / "applications"
apps_dir.mkdir(parents=True, exist_ok=True)
cfg_home = base / "config"
cfg_home.mkdir(parents=True, exist_ok=True)
bin_dir = base / "bin"
bin_dir.mkdir(parents=True, exist_ok=True)

# Mock real binary + symlink chain (mirrors antigravity -> antigravity-app)
real_bin = bin_dir / "mock-foo-app"
real_bin.write_text("#!/bin/sh\nsleep 0\n")
real_bin.chmod(0o755)
sym_bin = bin_dir / "mock-foo"
sym_bin.symlink_to(real_bin)

fail_bin = bin_dir / "mock-fail"
fail_bin.write_text("#!/bin/sh\necho 'boom: bad flag' >&2\nexit 7\n")
fail_bin.chmod(0o755)

# User .desktop files
(apps_dir / "mock-foo.desktop").write_text(
    f"[Desktop Entry]\nType=Application\nName=Mock Foo\nExec=env FOO_ENV=1 {sym_bin} %U\n"
    f"Icon=mock-foo\nStartupWMClass=MockFoo\n"
)
(apps_dir / "mock-fail.desktop").write_text(
    f"[Desktop Entry]\nType=Application\nName=Mock Fail\nExec={fail_bin} %F\nIcon=mock-fail\n"
)

# Also add a PWA-like wrapper sharing real_bin; resolve-running must prefer mock-foo.desktop
(apps_dir / "a-mock-foo-pwa.desktop").write_text(
    f"[Desktop Entry]\nType=Application\nName=Mock Foo PWA\nExec={sym_bin} --app-id=abc --profile-directory=Default\n"
)

# Mock hyprctl returning a running sleep-like binary mapped to a renamed class
mock_hyprctl = bin_dir / "hyprctl"
unique_sleep = bin_dir / "clarity-ut-sleep-app"
unique_sleep.write_bytes(Path("/bin/sleep").read_bytes())
unique_sleep.chmod(0o755)
unique_link = bin_dir / "clarity-ut-sleep"
unique_link.symlink_to(unique_sleep)
(apps_dir / "clarity-ut-sleep.desktop").write_text(
    f"[Desktop Entry]\nType=Application\nName=UT Sleep\nExec={unique_link} %U\nIcon=ut-sleep\nStartupWMClass=UtSleep\n"
)
(apps_dir / "a-clarity-ut-sleep-pwa.desktop").write_text(
    f"[Desktop Entry]\nType=Application\nName=UT Sleep PWA\nExec={unique_link} --app-id=xyz\nIcon=ut-pwa\n"
)
sleep_proc = subprocess.Popen([str(unique_sleep), "30"])
try:
    mock_hyprctl.write_text(
        f"#!/bin/sh\necho '[{{\"class\":\"clarity-ut-sleep-app\",\"pid\":{sleep_proc.pid}}}]'\n"
    )
    mock_hyprctl.chmod(0o755)

    env = dict(os.environ)
    env["XDG_DATA_HOME"] = str(data_home)
    env["XDG_DATA_DIRS"] = ""
    env["XDG_CONFIG_HOME"] = str(cfg_home)
    env["PATH"] = f"{bin_dir}:{env.get('PATH', '')}"

    # Set env in-process for direct module helper checks
    os.environ["XDG_DATA_HOME"] = str(data_home)
    os.environ["XDG_DATA_DIRS"] = ""
    os.environ["XDG_CONFIG_HOME"] = str(cfg_home)

    # 1. Exec parsing with env prefix + %U stripped
    loader = importlib.machinery.SourceFileLoader("clarity_app_launch_ut", script_path)
    spec = importlib.util.spec_from_loader(loader.name, loader)
    mod = importlib.util.module_from_spec(spec)
    loader.exec_module(mod)
    entries = [e for e in mod.load_desktop_entries() if e["id"] == "mock-foo"]
    argv, extra_env = mod.parse_exec_command(entries[0])
    assert argv == [str(sym_bin)], f"unexpected argv: {argv}"
    assert extra_env == {"FOO_ENV": "1"}, f"unexpected env: {extra_env}"

    # 2. Electron "-app" suffix fallback in find_desktop_entry
    assert mod.find_desktop_entry("mock-foo-app", entries) is not None

    # 3. resolve-running follows symlinks and prefers primary entry over PWA
    r = subprocess.run([script_path, "resolve-running"], env=env, capture_output=True, text=True, check=True)
    res = json.loads(r.stdout)
    assert res["ok"] is True
    hit = res["byClass"].get("clarity-ut-sleep-app")
    assert hit and hit["desktopId"] == "clarity-ut-sleep", f"unexpected resolve-running: {res}"

    # 4. launch reports non-zero exit + stderr
    r2 = subprocess.run([script_path, "launch", "--desktop-id", "mock-fail", "--wait-ms", "1500"], env=env, capture_output=True, text=True)
    assert r2.returncode == 1
    res2 = json.loads(r2.stdout)
    assert res2["ok"] is False and res2["code"] == 7 and "boom: bad flag" in res2["error"], f"unexpected launch fail: {res2}"

    # 5. stale Chromium SingletonLock detection + safe unlock-lock
    stale_dir = cfg_home / "fake-chrome"
    stale_dir.mkdir()
    (stale_dir / "SingletonLock").symlink_to("other-host-999999")
    (stale_dir / "SingletonCookie").symlink_to("12345")
    (stale_dir / "SingletonSocket").symlink_to("/tmp/nonexistent-sock")
    detected = mod._find_stale_lock_for_error(
        "ERROR: The profile appears to be in use by another Google Chrome process (999999) on another computer (other-host)."
    )
    assert detected and detected["profileDir"] == str(stale_dir), f"unexpected stale lock detection: {detected}"

    r3 = subprocess.run([script_path, "unlock-lock", "--profile-dir", str(stale_dir)], env=env, capture_output=True, text=True, check=True)
    assert json.loads(r3.stdout)["ok"] is True
    assert not (stale_dir / "SingletonLock").is_symlink()

    live_dir = cfg_home / "live-chrome"
    live_dir.mkdir()
    (live_dir / "SingletonLock").symlink_to(f"{socket.gethostname()}-{os.getpid()}")
    r4 = subprocess.run([script_path, "unlock-lock", "--profile-dir", str(live_dir)], env=env, capture_output=True, text=True)
    assert r4.returncode == 1 and (live_dir / "SingletonLock").is_symlink()

    outside = base / "outside"
    outside.mkdir()
    (outside / "SingletonLock").symlink_to("other-host-1")
    r5 = subprocess.run([script_path, "unlock-lock", "--profile-dir", str(outside)], env=env, capture_output=True, text=True)
    assert r5.returncode == 1 and (outside / "SingletonLock").is_symlink()
finally:
    sleep_proc.terminate()
    sleep_proc.wait(timeout=5)
PY
then
    pass "clarity-app-launch: Exec parsing, exe resolution, failure reporting, and safe unlock-lock"
else
    fail "clarity-app-launch: Exec parsing, exe resolution, failure reporting, and safe unlock-lock"
fi

# 6s. install.sh: main() propagates non-zero run_step exit status (T003-03)
if (
    set -euo pipefail
    rc=0
    (
        export CLARITY_STATE_DIR="$UT_DIR/install-exit-ut"
        export CLARITY_LOG_DIR="$UT_DIR/install-exit-ut/logs"
        # shellcheck disable=SC1091
        source "$ROOT/install.sh"
        DRY_RUN=false
        ASSUME_YES=true
        detect_distro() { FAMILY=arch; DISTRO_ID=arch; PRETTY_NAME="Arch Linux"; }
        preflight_platform() { return 0; }
        check_environment() { return 0; }
        ut_fail_step() { return 42; }
        INSTALL_STEPS=("fail_step|ut_fail_step|Synthetic failing step")
        main --yes --only fail_step >/dev/null 2>&1
    ) || rc=$?
    [[ "$rc" -eq 42 ]] \
        && grep -Fq "OVERALL=failed" "$UT_DIR/install-exit-ut/install-snapshot.state" \
        && grep -Fq "STEP|fail_step|failed|" "$UT_DIR/install-exit-ut/install-snapshot.state"
); then
    pass "install.sh: main() propagates non-zero run_step exit status"
else
    fail "install.sh: main() propagates non-zero run_step exit status"
fi

# 6t. install.sh: preflight_platform handles pacman -Si non-zero under set -euo pipefail (T003-04)
if (
    set -euo pipefail
    mkdir -p "$UT_DIR/preflight-bin"
    cat > "$UT_DIR/preflight-bin/pacman" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == "-Si" ]]; then
    exit 1
fi
exit 1
EOF
    chmod +x "$UT_DIR/preflight-bin/pacman"
    export PATH="$UT_DIR/preflight-bin:$PATH"
    # shellcheck disable=SC1091
    source "$ROOT/install.sh"
    FAMILY=arch
    DISTRO_ID=arch
    DISTRO_LIKE=arch
    SKIP_VERSION_CHECK=false
    SKIP_DEPS=false
    err_log="$UT_DIR/preflight-stderr.log"
    CLARITY_OSTREE_MARKER="$UT_DIR/no-ostree" preflight_platform 2>"$err_log"
    grep -Fq "pacman has no 'hyprland'" "$err_log" \
        && grep -Fq "pacman has no 'quickshell'" "$err_log"
); then
    pass "install.sh: preflight_platform warns and returns 0 when pacman -Si exits non-zero"
else
    fail "install.sh: preflight_platform warns and returns 0 when pacman -Si exits non-zero"
fi

# 6u. clarity-desktop-helper: tar escape rejection, harmless ./ dir acceptance, dst_bin pre-validation, and dir overlap rejection (T003-02, T003-07)
if PYTHONDONTWRITEBYTECODE=1 python3 - "$ROOT/scripts/clarity-desktop-helper" "$UT_DIR/desktop-sec-ut" <<'PYEOF'
import importlib.machinery, importlib.util, io, json, os, subprocess, sys, tarfile
from pathlib import Path

sys.dont_write_bytecode = True
helper, base = Path(sys.argv[1]), Path(sys.argv[2])
fake_home = base / "home"
apps_target = fake_home / "Applications"
dl_dir = fake_home / "Downloads"
dl_dir.mkdir(parents=True, exist_ok=True)
apps_target.mkdir(parents=True, exist_ok=True)

env = {
    **os.environ,
    "HOME": str(fake_home),
    "XDG_DATA_HOME": str(fake_home / ".local" / "share"),
    "XDG_CACHE_HOME": str(fake_home / ".cache"),
    "PYTHONDONTWRITEBYTECODE": "1",
}

loader = importlib.machinery.SourceFileLoader("clarity_desktop_helper_ut", str(helper))
spec = importlib.util.spec_from_loader(loader.name, loader)
mod = importlib.util.module_from_spec(spec)
loader.exec_module(mod)

def make_tar(path: Path, entries: list[tuple]) -> Path:
    with tarfile.open(path, "w:gz") as tf:
        for entry in entries:
            kind, name = entry[0], entry[1]
            ti = tarfile.TarInfo(name=name)
            if kind == "file":
                data = entry[2]
                ti.size = len(data)
                ti.mode = entry[3] if len(entry) > 3 else 0o644
                tf.addfile(ti, io.BytesIO(data))
            elif kind == "dir":
                ti.type = tarfile.DIRTYPE
                ti.mode = 0o755
                tf.addfile(ti)
            elif kind == "sym":
                ti.type = tarfile.SYMTYPE
                ti.linkname = entry[2]
                tf.addfile(ti)
            elif kind == "fifo":
                ti.type = tarfile.FIFOTYPE
                ti.mode = 0o644
                tf.addfile(ti)
    return path

elf_bytes = b"\x7fELF" + b"\x00" * 64
outside_marker = base / "outside-evil.txt"

# 1. Malicious archives must be rejected without writing outside staging_dir
bad_cases = {
    "escape-sym": [
        ("file", "pkg/app", elf_bytes, 0o755),
        ("sym", "pkg/escape", "../../outside-evil.txt"),
    ],
    "chained-sym": [
        ("file", "pkg/app", elf_bytes, 0o755),
        ("sym", "pkg/link1", "sub"),
        ("sym", "pkg/sub/link2", "../../../outside-evil.txt"),
    ],
    "dotdot": [
        ("file", "pkg/../evil", elf_bytes, 0o755),
    ],
    "fifo": [
        ("file", "pkg/app", elf_bytes, 0o755),
        ("fifo", "pkg/pipe"),
    ],
    "newline": [
        ("file", "pkg/bad\nname", elf_bytes, 0o755),
    ],
    "nondir-dot": [
        ("file", "./", elf_bytes, 0o755),
        ("file", "pkg/app", elf_bytes, 0o755),
    ],
}

for label, entries in bad_cases.items():
    arc = make_tar(dl_dir / f"{label}.tar.gz", entries)
    staging = base / f"stage-{label}"
    staging.mkdir(parents=True, exist_ok=True)
    ok, err = mod.extract_archive_full(arc, mod.list_tar_members(arc), staging)
    assert not ok and err, f"{label} should have been rejected by extract_archive_full"
    assert not outside_marker.exists(), f"{label} wrote outside staging dir"
    proc = subprocess.run(
        [sys.executable, str(helper), "install", "--source", str(arc),
         "--target-dir", str(apps_target), "--copy-mode", "archive",
         "--name", f"Bad {label}", "--slug", f"bad-{label}", "--overwrite"],
        env=env, capture_output=True, text=True, check=False,
    )
    assert proc.returncode != 0, f"{label} install should have failed: {proc.stdout}"
    assert not outside_marker.exists(), f"{label} install wrote outside target"

# 2. Harmless root directory entries ('.' and './') must be accepted
dot_tar = make_tar(dl_dir / "DotRoot-1.0.tar.gz", [
    ("dir", "."),
    ("dir", "./"),
    ("dir", "./dotapp"),
    ("file", "./dotapp/dotapp", elf_bytes, 0o755),
])
dot_stage = base / "stage-dot-ok"
dot_stage.mkdir(parents=True, exist_ok=True)
ok_dot, err_dot = mod.extract_archive_full(dot_tar, mod.list_tar_members(dot_tar), dot_stage)
assert ok_dot and (dot_stage / "dotapp" / "dotapp").is_file(), err_dot

inst_ok = subprocess.run(
    [sys.executable, str(helper), "install", "--source", str(dot_tar),
     "--target-dir", str(apps_target), "--copy-mode", "archive",
     "--archive-exec", "dotapp", "--name", "Dot App", "--slug", "dotapp"],
    env=env, capture_output=True, text=True, check=True,
)
inst_json = json.loads(inst_ok.stdout)
assert inst_json["ok"] is True, inst_json
dst_root = Path(inst_json["entry"]["installedRoot"])
assert (dst_root / "dotapp").is_file()

# 3. dst_bin pre-validation: failed --overwrite must preserve existing dst_root sentinel (T003-07)
sentinel = dst_root / "keep.txt"
sentinel.write_text("preserve-me", encoding="utf-8")
for bad_exec in ("does-not-exist", "../escape"):
    fail_ov = subprocess.run(
        [sys.executable, str(helper), "install", "--source", str(dot_tar),
         "--target-dir", str(apps_target), "--copy-mode", "archive",
         "--archive-exec", bad_exec, "--name", "Dot App", "--slug", "dotapp", "--overwrite"],
        env=env, capture_output=True, text=True, check=False,
    )
    assert fail_ov.returncode != 0, f"expected failure for --archive-exec {bad_exec}: {fail_ov.stdout}"
    assert sentinel.is_file() and sentinel.read_text("utf-8") == "preserve-me", f"sentinel lost for {bad_exec}"

# 4. dir mode ancestor/descendant overlap rejection (T003-07)
overlap_root = fake_home / "OverlapApps"
outer_dir = overlap_root / "outer"
inner_dir = outer_dir / "inner"
inner_dir.mkdir(parents=True, exist_ok=True)
outer_bin = outer_dir / "outer-bin"
inner_bin = inner_dir / "inner-bin"
outer_bin.write_bytes(elf_bytes)
inner_bin.write_bytes(elf_bytes)
outer_keep = outer_dir / "keep-outer.txt"
outer_keep.write_text("outer-intact", encoding="utf-8")

# dst_root (OverlapApps/outer) is ancestor of src_parent (OverlapApps/outer/inner)
ov_anc = subprocess.run(
    [sys.executable, str(helper), "install", "--source", str(inner_bin),
     "--target-dir", str(overlap_root), "--copy-mode", "dir",
     "--name", "Outer", "--slug", "outer", "--overwrite"],
    env=env, capture_output=True, text=True, check=False,
)
assert ov_anc.returncode != 0, f"ancestor overlap should fail: {ov_anc.stdout}"
assert outer_keep.read_text("utf-8") == "outer-intact"

# dst_root (OverlapApps/outer/nested) is descendant of src_parent (OverlapApps/outer)
ov_desc = subprocess.run(
    [sys.executable, str(helper), "install", "--source", str(outer_bin),
     "--target-dir", str(outer_dir), "--copy-mode", "dir",
     "--name", "Nested", "--slug", "nested", "--overwrite"],
    env=env, capture_output=True, text=True, check=False,
)
assert ov_desc.returncode != 0, f"descendant overlap should fail: {ov_desc.stdout}"
assert outer_keep.read_text("utf-8") == "outer-intact"
PYEOF
then
    pass "clarity-desktop-helper: rejects tar escapes/specials, accepts ./ dir, preserves dst_root, rejects dir overlap"
else
    fail "clarity-desktop-helper: rejects tar escapes/specials, accepts ./ dir, preserves dst_root, rejects dir overlap"
fi

# 6v. clarity-autostart-helper: newline injection rejection & ExecStart= escaping (T003-06)
if PYTHONDONTWRITEBYTECODE=1 python3 - "$ROOT/scripts/clarity-autostart-helper" "$UT_DIR/autostart-sec-ut" <<'PYEOF'
import json, os, subprocess, sys
from pathlib import Path

helper, base = Path(sys.argv[1]), Path(sys.argv[2])
cfg_home = base / "config"
data_home = base / "share"
systemd_dir = cfg_home / "systemd" / "user"
cfg_home.mkdir(parents=True, exist_ok=True)
data_home.mkdir(parents=True, exist_ok=True)

env = {
    **os.environ,
    "HOME": str(base),
    "XDG_CONFIG_HOME": str(cfg_home),
    "XDG_DATA_HOME": str(data_home),
    "CLARITY_NO_SYSTEMCTL": "1",
    "CLARITY_SKIP_SYS_AUTOSTART": "1",
    "PYTHONDONTWRITEBYTECODE": "1",
}

# 1. Control-char / newline injection rejected across header and exec fields
for field, val in (
    ("--name", "Evil\nExecStart=/bin/evil"),
    ("--comment", "Note\nExecStart=/bin/evil"),
    ("--icon", "icon\nExecStart=/bin/evil"),
    ("--exec", "/bin/echo ok\nExecStart=/bin/evil"),
):
    args = [sys.executable, str(helper), "add", "--name", "Safe", "--exec", "/bin/echo ok", "--slug", "inj-test"]
    if field in ("--name", "--exec"):
        idx = args.index(field)
        args[idx + 1] = val
    else:
        args.extend([field, val])
    p = subprocess.run(args, env=env, capture_output=True, text=True, check=False)
    assert p.returncode != 0, f"{field} injection should fail: {p.stdout}"
    assert not systemd_dir.exists() or not any(systemd_dir.glob("*.service")), f"{field} wrote a unit file!"

# 2. '%' and '$' escaped properly inside ExecStart= without raw newlines
p_esc = subprocess.run(
    [sys.executable, str(helper), "add", "--name", "Escape Test", "--slug", "esc-test",
     "--exec", "/bin/echo 100% $HOME"],
    env=env, capture_output=True, text=True, check=True,
)
res = json.loads(p_esc.stdout)
assert res["ok"] is True, res
unit_text = Path(res["path"]).read_text("utf-8")
exec_lines = [ln for ln in unit_text.splitlines() if ln.startswith("ExecStart=")]
assert len(exec_lines) == 1, unit_text
exec_line = exec_lines[0]
assert "100%%" in exec_line and "$$HOME" in exec_line, exec_line
# Ensure no unescaped single '%' or '$' remains in ExecStart=
stripped = exec_line.replace("%%", "").replace("$$", "")
assert "%" not in stripped and "$" not in stripped, exec_line
PYEOF
then
    pass "clarity-autostart-helper: rejects newline injection and escapes %/$ in ExecStart="
else
    fail "clarity-autostart-helper: rejects newline injection and escapes %/$ in ExecStart="
fi

# 6w. ClipboardState.looksSensitive: JWT, Bearer, credentialed URL, and secret query params (T001-05)
if command -v node >/dev/null 2>&1; then
    if node - "$ROOT/quickshell/ClipboardState.qml" <<'JSEOF'
const fs = require("fs");
const assert = require("assert");

const src = fs.readFileSync(process.argv[2], "utf8");
const m = src.match(/^([ \t]*)function looksSensitive\(text\)\s*\{[\s\S]*?^\1\}/m);
assert.ok(m, "could not extract looksSensitive() from ClipboardState.qml");
const fn = new Function(`${m[0]}\nreturn looksSensitive;`)();

const cases = [
  ["eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJzdWIiOiIxMjM0NTY3ODkwIiwibmFtZSI6IkpvaG4gRG9lIiwiaWF0IjoxNTE2MjM5MDIyfQ.SflKxwRJSMeKKF2QT4fwpMeJf36POk6yJV_adQssw5c", true],
  ["Bearer eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxIn0.abc123def456", true],
  ["https://alice:s3cr3tPass@example.com/path", true],
  ["https://example.com/callback?token=abcdef123456", true],
  ["https://example.com/docs/getting-started", false],
];

for (const [input, expected] of cases) {
  const actual = fn(input);
  assert.strictEqual(actual, expected, `looksSensitive(${JSON.stringify(input)}) => ${actual}, expected ${expected}`);
}
JSEOF
    then
        pass "ClipboardState.looksSensitive: detects JWT, Bearer, credentialed URL, and secret query params"
    else
        fail "ClipboardState.looksSensitive: detects JWT, Bearer, credentialed URL, and secret query params"
    fi
else
    skip "ClipboardState.looksSensitive test (node not installed)"
fi

# 6x. clarity-updater: version comparison, adapter parsing, security guards, policies, and init-config --merge
if PYTHONDONTWRITEBYTECODE=1 python3 - "$ROOT/scripts/clarity-updater" "$UT_DIR/updater-ut" <<'PYEOF'
import hashlib, importlib.machinery, importlib.util, io, json, os, shutil, struct, subprocess, sys, urllib.request
from pathlib import Path
from unittest import mock

sys.dont_write_bytecode = True
updater_path, base = Path(sys.argv[1]), Path(sys.argv[2])
base.mkdir(parents=True, exist_ok=True)

loader = importlib.machinery.SourceFileLoader("clarity_updater_ut", str(updater_path))
spec = importlib.util.spec_from_loader(loader.name, loader)
mod = importlib.util.module_from_spec(spec)
sys.modules[loader.name] = mod
loader.exec_module(mod)

# 1. Version comparison
assert mod.compare_versions("1.19.0+65", "1.19.1") == -1
assert mod.compare_versions("2.41.1", "2.43.0") == -1
assert mod.compare_versions("0.9.6+2026121510", "0.9.7") == -1
assert mod.compare_versions("2.6.0-1", "2.6.0") == 0
assert mod.compare_versions("v0.9.7", "0.9.7") == 0
assert mod.compare_versions("1.0.0-rc1", "1.0.0") == -1
assert mod.compare_versions("2.43.0", "2.41.1") == 1

# Isolate XDG & updater paths inside UT_DIR
fake_home = base / "home"
cfg_path = base / "config" / "updates.json"
state_dir = base / "state"
cache_dir = base / "cache"
fake_home.mkdir(parents=True, exist_ok=True)
cfg_path.parent.mkdir(parents=True, exist_ok=True)
state_dir.mkdir(parents=True, exist_ok=True)
cache_dir.mkdir(parents=True, exist_ok=True)

iso_env = {
    "HOME": str(fake_home),
    "XDG_CONFIG_HOME": str(base / "xdg-cfg"),
    "XDG_DATA_HOME": str(base / "xdg-data"),
    "XDG_STATE_HOME": str(base / "xdg-state"),
    "XDG_CACHE_HOME": str(base / "xdg-cache"),
    "CLARITY_UPDATER_CONFIG": str(cfg_path),
    "CLARITY_UPDATER_STATE_DIR": str(state_dir),
    "CLARITY_UPDATER_CACHE_DIR": str(cache_dir),
    "PYTHONDONTWRITEBYTECODE": "1",
}

def make_asar(asar_path: Path, pkg_json: dict) -> None:
    payload = json.dumps(pkg_json).encode("utf-8")
    header = {"files": {"package.json": {"size": len(payload), "offset": "0"}}}
    hdr_bytes = json.dumps(header).encode("utf-8")
    pad = (4 - (len(hdr_bytes) % 4)) % 4
    hdr_padded = hdr_bytes + b"\x00" * pad
    # ASAR pickle header: p0=4, header_pickle_size, p2=4+len(hdr_padded), json_len
    header_pickle_size = 8 + len(hdr_padded)
    prefix = struct.pack("<IIII", 4, header_pickle_size, 4 + len(hdr_padded), len(hdr_bytes))
    asar_path.parent.mkdir(parents=True, exist_ok=True)
    asar_path.write_bytes(prefix + hdr_padded + payload)

with mock.patch.dict(os.environ, iso_env, clear=False):
    # 2a. antigravity-hub adapter + synthetic app.asar (ignores decoy Electron `version` file)
    ag_root = fake_home / "Applications" / "antigravity"
    make_asar(ag_root / "resources" / "app.asar", {"name": "antigravity", "version": "2.41.1"})
    (ag_root / "version").write_text("44.9.1\n", encoding="utf-8")
    assert mod.read_asar_version(ag_root) == "2.41.1"
    ag_app = {
        "id": "antigravity",
        "name": "Antigravity",
        "group": "user-app",
        "adapter": "antigravity-hub",
        "policy": "auto-stage",
        "slug": "antigravity",
        "install_root": str(ag_root),
    }
    assert mod.detect_installed_version(ag_app) == "2.41.1"
    ag_item = mod._base_item(ag_app)
    ag_releases = [
        {"version": "2.41.1", "execution_id": "111111"},
        {"version": "2.43.0", "execution_id": "999888"},
        {"version": "2.42.0", "execution_id": "555444"},
    ]
    with mock.patch.object(mod, "_fetch_https_json", return_value=ag_releases):
        res_ag = mod._check_antigravity_hub(ag_app, ag_item)
    assert res_ag["status"] == "update-available", res_ag
    assert res_ag["currentVersion"] == "2.41.1", res_ag
    assert res_ag["latestVersion"] == "2.43.0", res_ag
    assert res_ag["downloadUrl"] == (
        "https://storage.googleapis.com/antigravity-public/antigravity-hub/"
        "2.43.0-999888/linux-x64/Antigravity.tar.gz"
    ), res_ag

    # 2b. github-release adapter: asset_regex matching + sha256: digest extraction
    good_sha = "a" * 64
    gh_fixture = {
        "tag_name": "v0.9.7",
        "assets": [
            {
                "name": "FlClash-0.9.7-macos-arm64.dmg",
                "browser_download_url": "https://github.com/concord-net/FlClash/releases/download/v0.9.7/FlClash-0.9.7-macos-arm64.dmg",
                "digest": "sha256:" + ("b" * 64),
            },
            {
                "name": "FlClash-0.9.7-linux-amd64.rpm",
                "browser_download_url": "https://github.com/concord-net/FlClash/releases/download/v0.9.7/FlClash-0.9.7-linux-amd64.rpm",
                "digest": "sha256:" + good_sha.upper(),
            },
        ],
    }
    gh_app = {
        "id": "flclash",
        "name": "FlClash",
        "group": "rpm-app",
        "adapter": "github-release",
        "policy": "check-only",
        "repo": "concord-net/FlClash",
        "asset_regex": r"^FlClash-.*-linux-amd64\.rpm$",
        "rpm_name": "FlClash",
    }
    with mock.patch.object(mod, "query_rpm_version", return_value="0.9.6+2026121510-1.fc45"):
        gh_item = mod._base_item(gh_app)
    with mock.patch.object(mod, "_fetch_https_json", return_value=gh_fixture):
        res_gh = mod._check_github_release(gh_app, gh_item)
    assert res_gh["status"] == "update-available", res_gh
    assert res_gh["latestVersion"] == "v0.9.7", res_gh
    assert res_gh["downloadUrl"].endswith("FlClash-0.9.7-linux-amd64.rpm"), res_gh
    assert res_gh["sha256"] == good_sha, res_gh

    # 2c. http-manifest adapter
    hm_sha = "c" * 64
    hm_app = {
        "id": "demo-http",
        "name": "Demo HTTP",
        "group": "user-app",
        "adapter": "http-manifest",
        "policy": "check-only",
        "manifest_url": "https://example.invalid/manifest.json",
    }
    hm_item = mod._base_item(hm_app)
    hm_item["currentVersion"] = "1.0.0"
    with mock.patch.object(
        mod,
        "_fetch_https_json",
        return_value={
            "version": "1.2.0",
            "url": "https://example.invalid/demo-1.2.0.tar.gz",
            "sha256": f"sha256:{hm_sha}",
        },
    ):
        res_hm = mod._check_http_manifest(hm_app, hm_item)
    assert res_hm["status"] == "update-available", res_hm
    assert res_hm["latestVersion"] == "1.2.0", res_hm
    assert res_hm["downloadUrl"] == "https://example.invalid/demo-1.2.0.tar.gz", res_hm
    assert res_hm["sha256"] == hm_sha, res_hm

    # 2d. dnf5 check-upgrade parser + _check_system_pkg
    dnf_sample = """
Last metadata expiration check: 0:12:34 ago.
Obsoleting Packages
google-chrome-stable.x86_64   159.0.1-1       google-chrome
mesa-dri-drivers.x86_64       26.0.1-2.fc45   updates
some-lib.noarch               1.2.3-4.fc45    updates
Security: kernel-core-6.18.1
"""
    parsed_dnf = mod._parse_dnf_upgrades(dnf_sample)
    assert parsed_dnf == [
        ("google-chrome-stable", "159.0.1-1"),
        ("mesa-dri-drivers", "26.0.1-2.fc45"),
        ("some-lib", "1.2.3-4.fc45"),
    ], parsed_dnf

    sys_app = {"id": "system", "name": "系统软件包", "group": "system", "adapter": "system-pkg", "policy": "check-only"}
    sys_item = mod._base_item(sys_app)
    fake_proc = subprocess.CompletedProcess(["dnf5", "check-upgrade", "--quiet"], 100, stdout=dnf_sample, stderr="")
    with (
        mock.patch.object(mod, "_detect_system_pkg_manager", return_value="dnf5"),
        mock.patch.object(subprocess, "run", return_value=fake_proc),
        mock.patch.object(mod, "query_rpm_version", side_effect=lambda name: "158.0.0-1" if name == "google-chrome-stable" else ""),
    ):
        res_sys = mod._check_system_pkg(sys_app, sys_item)
    assert res_sys["status"] == "update-available" and res_sys["canUpgrade"] is True, res_sys
    assert res_sys["currentVersion"] == "3 个待更新", res_sys
    assert "google-chrome-stable 158.0.0 → 159.0.1" in res_sys["detail"], res_sys

    # 2e. local-downloads adapter
    dl_dir = base / "downloads"
    dl_dir.mkdir(parents=True, exist_ok=True)
    (dl_dir / "mytool-1.0.0.tar.gz").write_bytes(b"old")
    newest_dl = dl_dir / "mytool-2.1.0.tar.gz"
    newest_dl.write_bytes(b"new")
    (dl_dir / "other-9.9.9.tar.gz").write_bytes(b"unrelated")
    ld_app = {
        "id": "mytool",
        "name": "MyTool",
        "group": "user-app",
        "adapter": "local-downloads",
        "policy": "check-only",
        "slug": "mytool",
        "downloads_dir": str(dl_dir),
    }
    ld_item = mod._base_item(ld_app)
    ld_item["currentVersion"] = "1.5.0"
    res_ld = mod._check_local_downloads(ld_app, ld_item, {"downloads_dir": str(dl_dir)})
    assert res_ld["status"] == "update-available", res_ld
    assert res_ld["latestVersion"] == "2.1.0", res_ld
    assert res_ld["downloadUrl"] == str(newest_dl), res_ld

    # 3. Download integrity guards
    for bad_url in ("http://example.invalid/app.tar.gz", "file:///etc/passwd", "ftp://example.invalid/app.tar.gz"):
        try:
            mod.download_verified(bad_url, cache_dir=cache_dir)
        except ValueError:
            pass
        else:
            raise AssertionError(f"download_verified should reject {bad_url}")

    # Redirect downgrade to http:// must also be rejected
    redir_handler = mod._HttpsOnlyRedirectHandler()
    req_https = urllib.request.Request("https://example.invalid/start")
    try:
        redir_handler.redirect_request(req_https, None, 302, "Found", {}, "http://evil.invalid/payload")
    except ValueError:
        pass
    else:
        raise AssertionError("_HttpsOnlyRedirectHandler must reject http:// redirect")

    class _FakeResp:
        def __init__(self, data: bytes, url: str = "https://example.invalid/pkg.tar.gz"):
            self._buf = io.BytesIO(data)
            self._url = url
            self.headers = {"Content-Length": str(len(data))}
        def read(self, n: int = -1) -> bytes:
            return self._buf.read(n)
        def geturl(self) -> str:
            return self._url
        def close(self) -> None:
            pass
        def __enter__(self):
            return self
        def __exit__(self, *args):
            return False

    payload_bytes = b"verified-clarity-archive-content"
    payload_sha = hashlib.sha256(payload_bytes).hexdigest()
    wrong_sha = "0" * 64

    with mock.patch.object(mod, "_open_https", return_value=_FakeResp(payload_bytes)):
        ok_path, ok_sha = mod.download_verified(
            "https://example.invalid/pkg.tar.gz",
            expected_sha256=payload_sha,
            cache_dir=cache_dir,
        )
    assert ok_path.is_file() and ok_path.read_bytes() == payload_bytes and ok_sha == payload_sha
    ok_path.unlink()

    with mock.patch.object(mod, "_open_https", return_value=_FakeResp(payload_bytes)):
        try:
            mod.download_verified(
                "https://example.invalid/pkg.tar.gz",
                expected_sha256=wrong_sha,
                cache_dir=cache_dir,
            )
        except ValueError as exc:
            assert "SHA256 mismatch" in str(exc), exc
        else:
            raise AssertionError("download_verified should reject SHA256 mismatch")
    assert not list(cache_dir.glob("clarity-dl-*")), "temp file must be deleted on SHA256 mismatch"

    # 4. Policy enforcement: pin, check-only, auto-stage
    pinned_app = {
        "id": "pinned-app",
        "name": "Pinned App",
        "group": "user-app",
        "adapter": "http-manifest",
        "policy": "pin",
        "manifest_url": "https://example.invalid/pinned.json",
    }
    with mock.patch.object(mod, "_fetch_https_json", side_effect=AssertionError("pin must skip network")):
        pin_res = mod.check_one_app(pinned_app, {})
    assert pin_res["status"] == "pinned" and pin_res["canUpgrade"] is False, pin_res

    def run_cmd_check_json(apps: list[dict], *, auto_stage: bool):
        mod.save_config({"version": 1, "downloads_dir": str(dl_dir), "apps": apps})
        buf = io.StringIO()
        args = mod.build_parser().parse_args(["check", "--quiet", *(["--auto-stage"] if auto_stage else [])])
        orig_stdout = sys.stdout
        try:
            sys.stdout = buf
            try:
                mod.cmd_check(args)
            except SystemExit as se:
                assert se.code == 0, se.code
        finally:
            sys.stdout = orig_stdout
        return json.loads(buf.getvalue())

    co_app = {
        "id": "co-app",
        "name": "Check Only App",
        "group": "user-app",
        "adapter": "local-downloads",
        "policy": "check-only",
        "slug": "mytool",
        "downloads_dir": str(dl_dir),
    }
    as_app = {
        "id": "as-app",
        "name": "Auto Stage App",
        "group": "user-app",
        "adapter": "local-downloads",
        "policy": "auto-stage",
        "slug": "mytool",
        "downloads_dir": str(dl_dir),
    }
    sys_as_app = {
        "id": "system",
        "name": "System",
        "group": "system",
        "adapter": "system-pkg",
        "policy": "auto-stage",
    }
    rpm_as_app = {
        "id": "flclash",
        "name": "FlClash",
        "group": "rpm-app",
        "adapter": "github-release",
        "policy": "auto-stage",
        "repo": "concord-net/FlClash",
        "rpm_name": "FlClash",
    }

    stage_calls: list[str] = []
    def fake_stage(app, archive_path, new_ver):
        stage_calls.append(f"{app['id']}:{new_ver}")
        return {"ok": True, "newVersion": new_ver}

    with (
        mock.patch.object(mod, "detect_installed_version", return_value="1.0.0"),
        mock.patch.object(mod, "_stage_user_app_from_archive", side_effect=fake_stage),
        mock.patch.object(mod, "_send_notification"),
    ):
        chk_co = run_cmd_check_json([co_app], auto_stage=True)
        co_item = chk_co["items"][0]
        assert co_item["status"] == "update-available", co_item
        assert stage_calls == [], f"check-only must never stage: {stage_calls}"

        chk_as = run_cmd_check_json([as_app, sys_as_app, rpm_as_app], auto_stage=True)
        by_id = {it["id"]: it for it in chk_as["items"]}
        assert by_id["as-app"]["status"] == "staged", by_id["as-app"]
        assert stage_calls == ["as-app:2.1.0"], f"only user-app auto-stage may stage: {stage_calls}"

    # 5. init-config --merge preserves existing pin policy and existing entries
    merge_cfg_path = base / "merge" / "updates.json"
    merge_cfg_path.parent.mkdir(parents=True, exist_ok=True)
    merge_cfg_path.write_text(
        json.dumps({
            "version": 1,
            "apps": [
                {
                    "id": "antigravity",
                    "name": "Antigravity",
                    "group": "user-app",
                    "adapter": "antigravity-hub",
                    "policy": "pin",
                    "slug": "antigravity",
                    "install_root": str(ag_root),
                }
            ],
        }),
        encoding="utf-8",
    )
    cli_env = {**os.environ, **iso_env, "CLARITY_UPDATER_CONFIG": str(merge_cfg_path)}
    init_proc = subprocess.run(
        [sys.executable, str(updater_path), "init-config", "--merge"],
        env=cli_env,
        capture_output=True,
        text=True,
        check=True,
    )
    init_res = json.loads(init_proc.stdout)
    assert init_res["ok"] is True, init_res
    merged_apps = {a["id"]: a for a in init_res["config"]["apps"]}
    assert merged_apps["antigravity"]["policy"] == "pin", merged_apps["antigravity"]
    # Also test via module without overwriting pin even when file exists
    loaded_merged = json.loads(merge_cfg_path.read_text(encoding="utf-8"))
    assert next(a for a in loaded_merged["apps"] if a["id"] == "antigravity")["policy"] == "pin"
PYEOF
then
    pass "clarity-updater: version compare, adapters, HTTPS/SHA256 guards, policies, and init-config --merge"
else
    fail "clarity-updater: version compare, adapters, HTTPS/SHA256 guards, policies, and init-config --merge"
fi

# 6y. clarity-desktop-helper stage-archive -> clarity-app-launch auto-apply -> rollback lifecycle
if PYTHONDONTWRITEBYTECODE=1 python3 - "$ROOT/scripts/clarity-desktop-helper" "$ROOT/scripts/clarity-app-launch" "$UT_DIR/updater-lifecycle-ut" <<'PYEOF'
import io, json, os, subprocess, sys, tarfile
from pathlib import Path

sys.dont_write_bytecode = True
helper, launcher, base = Path(sys.argv[1]), Path(sys.argv[2]), Path(sys.argv[3])
fake_home = base / "home"
apps_dir = fake_home / "Applications"
dl_dir = fake_home / "Downloads"
dl_dir.mkdir(parents=True, exist_ok=True)
marker_file = fake_home / "launched-version.txt"

env = {
    **os.environ,
    "HOME": str(fake_home),
    "XDG_DATA_HOME": str(fake_home / ".local" / "share"),
    "XDG_DATA_DIRS": str(fake_home / ".local" / "share"),
    "XDG_CACHE_HOME": str(fake_home / ".cache"),
    "XDG_CONFIG_HOME": str(fake_home / ".config"),
    "CLARITY_DESKTOP_HELPER": str(helper),
    "PYTHONDONTWRITEBYTECODE": "1",
}

def make_app_tar(tar_path: Path, ver: str) -> None:
    script = f"#!/bin/sh\nprintf '%s\\n' '{ver}' > '{marker_file}'\nexit 0\n".encode("utf-8")
    ver_bytes = f"{ver}\n".encode("utf-8")
    with tarfile.open(tar_path, "w:gz") as tf:
        d = tarfile.TarInfo("demo-pkg")
        d.type = tarfile.DIRTYPE
        d.mode = 0o755
        tf.addfile(d)

        ti_bin = tarfile.TarInfo("demo-pkg/demo-upd")
        ti_bin.size = len(script)
        ti_bin.mode = 0o755
        tf.addfile(ti_bin, io.BytesIO(script))

        ti_ver = tarfile.TarInfo("demo-pkg/app-ver.txt")
        ti_ver.size = len(ver_bytes)
        ti_ver.mode = 0o644
        tf.addfile(ti_ver, io.BytesIO(ver_bytes))

def make_evil_tar(tar_path: Path) -> None:
    data = b"pwned"
    with tarfile.open(tar_path, "w:gz") as tf:
        ti = tarfile.TarInfo("../escape.txt")
        ti.size = len(data)
        ti.mode = 0o644
        tf.addfile(ti, io.BytesIO(data))

def desktop_entry_section(path: Path) -> dict[str, str]:
    out = {}
    in_entry = False
    for line in path.read_text(encoding="utf-8").splitlines():
        s = line.strip()
        if s.startswith("[") and s.endswith("]"):
            in_entry = (s == "[Desktop Entry]")
            continue
        if in_entry and "=" in line and not s.startswith("#"):
            k, v = line.split("=", 1)
            out[k.strip()] = v.strip()
    return out

def run_helper(*args: str, check: bool = True) -> subprocess.CompletedProcess:
    return subprocess.run([sys.executable, str(helper), *args], env=env, capture_output=True, text=True, check=check)

v1_tar = dl_dir / "demo-upd-1.0.0.tar.gz"
v2_tar = dl_dir / "demo-upd-2.0.0.tar.gz"
evil_tar = dl_dir / "demo-upd-evil.tar.gz"
make_app_tar(v1_tar, "1.0.0")
make_app_tar(v2_tar, "2.0.0")
make_evil_tar(evil_tar)

# 1. Install v1.0.0 with updater metadata flags
inst = json.loads(run_helper(
    "install",
    "--source", str(v1_tar),
    "--target-dir", str(apps_dir),
    "--name", "Demo Updater App",
    "--slug", "demo-upd",
    "--app-version", "1.0.0",
    "--update-kind", "http-manifest",
    "--update-source", "https://example.invalid/manifest.json",
).stdout)
assert inst["ok"] is True, inst
installed_root = Path(inst["entry"]["installedRoot"])
desktop_path = Path(inst["entry"]["desktopPath"])
assert (installed_root / "app-ver.txt").read_text("utf-8").strip() == "1.0.0"
de1 = desktop_entry_section(desktop_path)
assert de1.get("X-Clarity-Version") == "1.0.0", de1
assert de1.get("X-Clarity-Update-Kind") == "http-manifest", de1
assert de1.get("X-Clarity-Update-Source") == "https://example.invalid/manifest.json", de1

# 2. Malicious escaping tar rejected; live app and parent untouched
evil_proc = run_helper("stage-archive", "--slug", "demo-upd", "--archive", str(evil_tar), "--new-version", "9.9.9", check=False)
assert evil_proc.returncode != 0, evil_proc.stdout
evil_res = json.loads(evil_proc.stdout)
assert evil_res.get("ok") is False, evil_res
assert not Path(f"{installed_root}.staged").exists()
assert not (apps_dir / "escape.txt").exists()
assert not (fake_home / "escape.txt").exists()
assert (installed_root / "app-ver.txt").read_text("utf-8").strip() == "1.0.0"

# 3. Valid v2.0.0 tar stages cleanly
stage_res = json.loads(run_helper(
    "stage-archive", "--slug", "demo-upd", "--archive", str(v2_tar), "--new-version", "2.0.0"
).stdout)
assert stage_res["ok"] is True and stage_res["newVersion"] == "2.0.0", stage_res
assert Path(f"{installed_root}.staged").is_dir()
assert Path(f"{installed_root}.staged.meta.json").is_file()
lst = json.loads(run_helper("list").stdout)
entry_lst = next(e for e in lst["entries"] if e["slug"] == "demo-upd")
assert entry_lst["hasStaged"] is True and entry_lst["stagedVersion"] == "2.0.0", entry_lst

# 4. clarity-app-launch auto-applies .staged before launching
launch_proc = subprocess.run(
    [sys.executable, str(launcher), "launch", "--desktop-id", "clarity-app-demo-upd", "--wait-ms", "2000"],
    env=env,
    capture_output=True,
    text=True,
    check=True,
)
launch_res = json.loads(launch_proc.stdout)
assert launch_res["ok"] is True, launch_res
assert marker_file.read_text("utf-8").strip() == "2.0.0", "launch must execute auto-applied v2.0.0"
assert not Path(f"{installed_root}.staged").exists()
assert not Path(f"{installed_root}.staged.meta.json").exists()
assert (installed_root / "app-ver.txt").read_text("utf-8").strip() == "2.0.0"
bak_path = Path(f"{installed_root}.bak-1.0.0")
assert bak_path.is_dir() and (bak_path / "app-ver.txt").read_text("utf-8").strip() == "1.0.0"
de2 = desktop_entry_section(desktop_path)
assert de2.get("X-Clarity-Version") == "2.0.0", de2

# 5. Rollback restores v1.0.0 and updates X-Clarity-Version inside [Desktop Entry]
rb_res = json.loads(run_helper("rollback", "--slug", "demo-upd").stdout)
assert rb_res["ok"] is True and rb_res["version"] == "1.0.0", rb_res
assert (installed_root / "app-ver.txt").read_text("utf-8").strip() == "1.0.0"
de3 = desktop_entry_section(desktop_path)
assert de3.get("X-Clarity-Version") == "1.0.0", de3
PYEOF
then
    pass "clarity-desktop-helper + clarity-app-launch: stage-archive, traversal guard, auto-apply on launch, and rollback"
else
    fail "clarity-desktop-helper + clarity-app-launch: stage-archive, traversal guard, auto-apply on launch, and rollback"
fi

# 6z. install.sh deploy_updater respects DRY_RUN=true and installs cleanly in tempdir
if (
    # shellcheck disable=SC1091
    source "$ROOT/install.sh"
    export PYTHONDONTWRITEBYTECODE=1
    # 1. DRY_RUN=true writes nothing
    HOME="$UT_DIR/upd-dry-home"
    XDG_CONFIG_HOME="$HOME/.config"
    XDG_DATA_HOME="$HOME/.local/share"
    XDG_STATE_HOME="$HOME/.local/state"
    XDG_CACHE_HOME="$HOME/.cache"
    export HOME XDG_CONFIG_HOME XDG_DATA_HOME XDG_STATE_HOME XDG_CACHE_HOME
    DRY_RUN=true
    deploy_updater >/dev/null 2>&1
    [[ ! -e "$HOME/.local/bin/clarity-updater" ]] || exit 1
    [[ ! -e "$XDG_CONFIG_HOME/systemd/user/clarity-update-check.service" ]] || exit 1
    [[ ! -e "$XDG_CONFIG_HOME/systemd/user/clarity-update-check.timer" ]] || exit 1
    # 2. DRY_RUN=false installs updater binary (+x) and systemd units cleanly in tempdir
    HOME="$UT_DIR/upd-real-home"
    XDG_CONFIG_HOME="$HOME/.config"
    XDG_DATA_HOME="$HOME/.local/share"
    XDG_STATE_HOME="$HOME/.local/state"
    XDG_CACHE_HOME="$HOME/.cache"
    CLARITY_UPDATER_CONFIG="$XDG_CONFIG_HOME/clarity/updates.json"
    export HOME XDG_CONFIG_HOME XDG_DATA_HOME XDG_STATE_HOME XDG_CACHE_HOME CLARITY_UPDATER_CONFIG
    DRY_RUN=false
    deploy_updater >/dev/null 2>&1
    [[ -x "$HOME/.local/bin/clarity-updater" ]] || exit 1
    [[ -f "$XDG_CONFIG_HOME/systemd/user/clarity-update-check.service" ]] || exit 1
    [[ -f "$XDG_CONFIG_HOME/systemd/user/clarity-update-check.timer" ]] || exit 1
    [[ -f "$CLARITY_UPDATER_CONFIG" ]] || exit 1
); then
    pass "install.sh deploy_updater: installs updater + systemd units cleanly and respects DRY_RUN=true"
else
    fail "install.sh deploy_updater: installs updater + systemd units cleanly and respects DRY_RUN=true"
fi

# 6za. clarity-desktop-helper: AppImage ELF32/ELF64 decoy-hsqs/superblock & boundary scans, .desktop Icon= variants, carving non-inversion, symlinked/XML-comment/corrupt .DirIcon, WebP/JPEG dims, app.asar fallback & traversal guard, ISO listing/conflict/wildcard guards, multi-frame/corrupt .ico, and temp/cache cleanup
if PYTHONDONTWRITEBYTECODE=1 python3 - "$ROOT/scripts/clarity-desktop-helper" "$UT_DIR/appimage-ico-ut" <<'PYEOF'
import contextlib, importlib.machinery, importlib.util, io, json, os, shutil, struct, subprocess, sys, tarfile, tempfile, zlib
from pathlib import Path

sys.dont_write_bytecode = True
helper, base = Path(sys.argv[1]), Path(sys.argv[2])
fake_home = base / "home"
dl_dir = fake_home / "Downloads"
target_dir = fake_home / "Applications"
scoped_tmp = base / "tmp"
preview_cache_root = fake_home / ".cache" / "clarity" / "desktop-icon-preview"
dl_dir.mkdir(parents=True, exist_ok=True)
target_dir.mkdir(parents=True, exist_ok=True)
scoped_tmp.mkdir(parents=True, exist_ok=True)
preview_cache_root.mkdir(parents=True, exist_ok=True)

loader = importlib.machinery.SourceFileLoader("clarity_desktop_helper_ai_ut", str(helper))
spec = importlib.util.spec_from_loader(loader.name, loader)
mod = importlib.util.module_from_spec(spec)
loader.exec_module(mod)

env = {
    **os.environ,
    "HOME": str(fake_home),
    "XDG_DATA_HOME": str(fake_home / ".local" / "share"),
    "XDG_CACHE_HOME": str(fake_home / ".cache"),
    "TMPDIR": str(scoped_tmp),
    "PYTHONDONTWRITEBYTECODE": "1",
}

@contextlib.contextmanager
def scoped_tmpdir(tmp_path: Path):
    prev_env = os.environ.get("TMPDIR")
    prev_tempdir = tempfile.tempdir
    os.environ["TMPDIR"] = str(tmp_path)
    tempfile.tempdir = None
    try:
        yield
    finally:
        if prev_env is None:
            os.environ.pop("TMPDIR", None)
        else:
            os.environ["TMPDIR"] = prev_env
        tempfile.tempdir = prev_tempdir

def assert_no_leftover_tmp(tmp_path: Path) -> None:
    prefixes = (
        "clarity-appimage-*",
        "clarity-img-conv-*",
        "clarity-icon-conv-*",
        "clarity-adj-conv-*",
        "clarity-asar-conv-*",
        "clarity-tar-inspect-*",
    )
    leftovers = [p for pat in prefixes for p in tmp_path.glob(pat)]
    assert not leftovers, f"leftover temp dirs: {leftovers}"

def assert_no_preview_orphans(cache_root: Path) -> None:
    if not cache_root.exists():
        return
    patterns = ("adj-*", "asar-raw-*", "asar-conv-*", "tar-conv-*")
    orphans = [p for pat in patterns for p in cache_root.rglob(pat)]
    assert not orphans, f"orphaned preview cache files: {orphans}"

def make_png(w: int, h: int, rgb: bytes) -> bytes:
    def chunk(ctype: bytes, data: bytes) -> bytes:
        return struct.pack(">I", len(data)) + ctype + data + struct.pack(">I", zlib.crc32(ctype + data) & 0xFFFFFFFF)
    ihdr = struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0)
    raw = b"".join(b"\x00" + rgb * w for _ in range(h))
    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", ihdr) + chunk(b"IDAT", zlib.compress(raw)) + chunk(b"IEND", b"")

def make_asar(files_dict: dict[str, bytes]) -> bytes:
    payload = bytearray()
    tree: dict[str, dict] = {}
    for fname, data in files_dict.items():
        tree[fname] = {"size": len(data), "offset": str(len(payload))}
        payload.extend(data)
    hdr_json = json.dumps({"files": tree}).encode("utf-8")
    pad = (4 - (len(hdr_json) % 4)) % 4
    hdr_padded = hdr_json + b"\x00" * pad
    string_pickle = struct.pack("<I", len(hdr_json)) + hdr_padded
    outer_pickle = struct.pack("<I", len(string_pickle)) + string_pickle
    return struct.pack("<II", 4, len(outer_pickle)) + outer_pickle + bytes(payload)

def make_asar_raw_tree(tree: dict, payload: bytes = b"") -> bytes:
    hdr_json = json.dumps({"files": tree}).encode("utf-8")
    pad = (4 - (len(hdr_json) % 4)) % 4
    hdr_padded = hdr_json + b"\x00" * pad
    string_pickle = struct.pack("<I", len(hdr_json)) + hdr_padded
    outer_pickle = struct.pack("<I", len(string_pickle)) + string_pickle
    return struct.pack("<II", 4, len(outer_pickle)) + outer_pickle + payload

def make_elf64_stub(stub_size: int = 4096, decoy_offset: int | None = None, decoy_bytes: bytes = b"") -> bytes:
    assert stub_size >= 64 + 56 + 64
    e_phentsize = 56
    e_shentsize = 64
    e_phoff = 64
    e_shoff = stub_size - e_shentsize
    ehdr = bytearray(64)
    ehdr[0:4] = b"\x7fELF"
    ehdr[4] = 2  # ELFCLASS64
    ehdr[5] = 1  # ELFDATA2LSB
    ehdr[6] = 1  # EV_CURRENT
    ehdr[8:11] = b"AI\x02"
    struct.pack_into("<H", ehdr, 16, 2)        # ET_EXEC
    struct.pack_into("<H", ehdr, 18, 62)       # EM_X86_64
    struct.pack_into("<I", ehdr, 20, 1)        # EV_CURRENT
    struct.pack_into("<Q", ehdr, 32, e_phoff)
    struct.pack_into("<Q", ehdr, 40, e_shoff)
    struct.pack_into("<H", ehdr, 52, 64)       # e_ehsize
    struct.pack_into("<H", ehdr, 54, e_phentsize)
    struct.pack_into("<H", ehdr, 56, 1)        # e_phnum
    struct.pack_into("<H", ehdr, 58, e_shentsize)
    struct.pack_into("<H", ehdr, 60, 1)        # e_shnum
    buf = bytearray(stub_size)
    buf[0:64] = ehdr
    struct.pack_into("<I", buf, e_phoff + 0, 1)        # PT_LOAD
    struct.pack_into("<I", buf, e_phoff + 4, 5)        # PF_R | PF_X
    struct.pack_into("<Q", buf, e_phoff + 8, 0)        # p_offset
    struct.pack_into("<Q", buf, e_phoff + 32, e_shoff) # p_filesz
    if decoy_offset is not None and decoy_bytes:
        buf[decoy_offset : decoy_offset + len(decoy_bytes)] = decoy_bytes
    return bytes(buf)

def make_elf32_stub(stub_size: int = 4096, decoy_offset: int | None = None, decoy_bytes: bytes = b"") -> bytes:
    assert stub_size >= 52 + 32 + 40
    e_phentsize = 32
    e_shentsize = 40
    e_phoff = 52
    e_shoff = stub_size - e_shentsize
    ehdr = bytearray(52)
    ehdr[0:4] = b"\x7fELF"
    ehdr[4] = 1  # ELFCLASS32
    ehdr[5] = 1  # ELFDATA2LSB
    ehdr[6] = 1  # EV_CURRENT
    ehdr[8:11] = b"AI\x02"
    struct.pack_into("<H", ehdr, 16, 2)        # ET_EXEC
    struct.pack_into("<H", ehdr, 18, 3)        # EM_386
    struct.pack_into("<I", ehdr, 20, 1)        # EV_CURRENT
    struct.pack_into("<I", ehdr, 28, e_phoff)
    struct.pack_into("<I", ehdr, 32, e_shoff)
    struct.pack_into("<H", ehdr, 40, 52)       # e_ehsize
    struct.pack_into("<H", ehdr, 42, e_phentsize)
    struct.pack_into("<H", ehdr, 44, 1)        # e_phnum
    struct.pack_into("<H", ehdr, 46, e_shentsize)
    struct.pack_into("<H", ehdr, 48, 1)        # e_shnum
    buf = bytearray(stub_size)
    buf[0:52] = ehdr
    struct.pack_into("<I", buf, e_phoff + 0, 1)        # PT_LOAD
    struct.pack_into("<I", buf, e_phoff + 4, 0)        # p_offset
    struct.pack_into("<I", buf, e_phoff + 16, e_shoff) # p_filesz
    if decoy_offset is not None and decoy_bytes:
        buf[decoy_offset : decoy_offset + len(decoy_bytes)] = decoy_bytes
    return bytes(buf)

def make_sqfs_sb(
    magic: bytes = b"hsqs",
    inodes: int = 2,
    block_size: int = 131072,
    block_log: int | None = None,
    comp: int = 1,
    no_ids: int = 1,
    major: int = 4,
    minor: int = 0,
    bytes_used: int = 256,
) -> bytes:
    endian = "<" if magic == b"hsqs" else ">"
    sb = bytearray(96)
    sb[0:4] = magic
    struct.pack_into(endian + "I", sb, 4, inodes)
    struct.pack_into(endian + "I", sb, 12, block_size)
    struct.pack_into(endian + "H", sb, 20, comp)
    struct.pack_into(endian + "H", sb, 22, (block_size.bit_length() - 1) if block_log is None else block_log)
    struct.pack_into(endian + "H", sb, 26, no_ids)
    struct.pack_into(endian + "HH", sb, 28, major, minor)
    struct.pack_into(endian + "Q", sb, 40, bytes_used)
    return bytes(sb)

def make_dib_32(w: int, h: int, bgra: bytes) -> bytes:
    hdr = struct.pack("<IIIHHIIIIII", 40, w, h * 2, 1, 32, 0, w * h * 4, 0, 0, 0, 0)
    xor_mask = bgra * (w * h)
    and_row = ((w + 31) // 32) * 4
    return hdr + xor_mask + (b"\x00" * (and_row * h))

def make_ico(frames: list[tuple[int, int, int, bytes]]) -> bytes:
    count = len(frames)
    header = struct.pack("<HHH", 0, 1, count)
    offset = 6 + count * 16
    entries = bytearray()
    payload = bytearray()
    for w, h, bpp, data in frames:
        bw = 0 if w >= 256 else w
        bh = 0 if h >= 256 else h
        entries.extend(struct.pack("<BBBBHHII", bw, bh, 0, 0, 1, bpp, len(data), offset))
        payload.extend(data)
        offset += len(data)
    return header + bytes(entries) + bytes(payload)

def run_json(*args: str) -> dict:
    p = subprocess.run([sys.executable, str(helper), *args], env=env, capture_output=True, text=True, check=True)
    return json.loads(p.stdout)

# --- Case 1: ELF64/ELF32 decoy `hsqs`, overlapping `hsqsh`, boundary-straddling & SquashFS 4.0 validation (R1-10) ---
decoy_bad_ver = make_sqfs_sb(major=3, minor=0, bytes_used=128)
decoy_bad_bs = make_sqfs_sb(block_size=12345, block_log=13, bytes_used=128)
decoy_bad_used = make_sqfs_sb(bytes_used=999999)
valid_sqfs_le = make_sqfs_sb(magic=b"hsqs", bytes_used=256)
valid_sqfs_be = make_sqfs_sb(magic=b"sqsh", bytes_used=256)

assert not mod._is_valid_squashfs_superblock(decoy_bad_ver, 512, 8192)
assert not mod._is_valid_squashfs_superblock(decoy_bad_bs, 512, 8192)
assert not mod._is_valid_squashfs_superblock(decoy_bad_used, 512, 8192)
assert mod._is_valid_squashfs_superblock(valid_sqfs_le, 4096, 4352)
assert mod._is_valid_squashfs_superblock(valid_sqfs_be, 4096, 4352)

stub_decoy = make_elf64_stub(stub_size=4096, decoy_offset=512, decoy_bytes=decoy_bad_ver)
decoy_img = base / "decoy.AppImage"
decoy_img.write_bytes(stub_decoy + valid_sqfs_le + b"\x00" * 160)
assert mod._elf_candidate_offsets(decoy_img)[0] == 4096
assert mod.find_squashfs_offset(decoy_img) == 4096

# Padded offset (not equal to sh_end/ph_end) must skip earlier decoy during chunk scan
padded_img = base / "decoy-padded.AppImage"
padded_img.write_bytes(stub_decoy + b"\x00" * 128 + decoy_bad_bs + b"\x00" * 32 + valid_sqfs_le + b"\x00" * 160)
assert mod.find_squashfs_offset(padded_img) == 4096 + 256

# ELF32 stub (EI_CLASS = 1) exact end offset & find_squashfs_offset()
stub_elf32 = make_elf32_stub(stub_size=4096, decoy_offset=512, decoy_bytes=decoy_bad_ver)
elf32_img = base / "elf32.AppImage"
elf32_img.write_bytes(stub_elf32 + valid_sqfs_le + b"\x00" * 160)
assert mod._elf_candidate_offsets(elf32_img)[0] == 4096, mod._elf_candidate_offsets(elf32_img)
assert mod.find_squashfs_offset(elf32_img) == 4096

# Overlapping `b"hsqsh"` where `b"hsqs"` at pos is a decoy and `b"sqsh"` at pos+1 is valid BE superblock
overlap_img = base / "overlap-hsqsh.bin"
overlap_buf = b"\x00" * 16 + b"h" + valid_sqfs_be + b"\x00" * 160
overlap_img.write_bytes(overlap_buf)
assert overlap_buf[16:21] == b"hsqsh"
assert not mod._is_valid_squashfs_superblock(overlap_buf[16:112], 16, len(overlap_buf))
with overlap_img.open("rb") as f:
    assert mod._scan_squashfs_range(f, 0, len(overlap_buf), len(overlap_buf)) == 17

# Boundary-straddling superblock starting at end - 40 inside a file larger than end
straddle_img = base / "straddle.bin"
straddle_end = 512
straddle_off = straddle_end - 40
straddle_buf = b"\x00" * straddle_off + valid_sqfs_le + b"\x00" * 200
straddle_img.write_bytes(straddle_buf)
with straddle_img.open("rb") as f:
    assert mod._scan_squashfs_range(f, 0, straddle_end, len(straddle_buf)) == straddle_off

# --- Case 2: .desktop Icon= variants unit test (R1-04) ---
reg_variants = {
    "usr/share/icons/hicolor/256x256/apps/com.example.App.png": 2048,
    "usr/share/icons/hicolor/256x256/apps/com.example.png": 2048,
    "my-app.png": 1024,
    "resources/custom-icon.png": 1536,
    "resources/other.png": 1536,
}
rdns_targets = mod._collect_appimage_icon_targets(reg_variants, {}, {"Icon": "com.example.App"}, "other")
assert rdns_targets and rdns_targets[0][0] == "usr/share/icons/hicolor/256x256/apps/com.example.App.png", rdns_targets
assert rdns_targets[0][1] >= 480, rdns_targets
dot_targets = mod._collect_appimage_icon_targets(reg_variants, {}, {"Icon": "./my-app"}, "other")
assert dot_targets and dot_targets[0][0] == "my-app.png", dot_targets
rel_targets = mod._collect_appimage_icon_targets(reg_variants, {}, {"Icon": "resources/custom-icon.png"}, "other")
assert rel_targets and rel_targets[0][0] == "resources/custom-icon.png", rel_targets
rel_ext_targets = mod._collect_appimage_icon_targets(reg_variants, {}, {"Icon": "./resources/custom-icon"}, "other")
assert rel_ext_targets and rel_ext_targets[0][0] == "resources/custom-icon.png", rel_ext_targets

# --- Case 3: AppImage symlinked .DirIcon, .desktop variants, carving non-inversion, corrupt .DirIcon -> app.asar fallback (R1-02, R1-03, R1-04) ---
mksquashfs = shutil.which("mksquashfs")
unsquashfs = shutil.which("unsquashfs")
if mksquashfs and unsquashfs:
    # 3a. AppImage with symlinked .DirIcon + .desktop + bracketed icon + runtime noise
    appdir1 = base / "appdir1"
    (appdir1 / "usr" / "share" / "icons" / "hicolor" / "512x512" / "apps").mkdir(parents=True)
    (appdir1 / "resources" / "runtime").mkdir(parents=True)
    demo_png_512 = make_png(512, 512, b"\x11\x77\xdd")
    noise_png_32 = make_png(32, 32, b"\xaa\x22\x22")
    bracket_png_128 = make_png(128, 128, b"\x22\xcc\x66")
    (appdir1 / "demo.desktop").write_text(
        "[Desktop Entry]\n"
        "Type=Application\n"
        "Name=Demo App\n"
        "Icon=demo-app\n"
        "StartupWMClass=demo-app\n"
        "Categories=Development;\n"
        "Exec=demo-app\n",
        encoding="utf-8",
    )
    (appdir1 / "usr" / "share" / "icons" / "hicolor" / "512x512" / "apps" / "demo-app.png").write_bytes(demo_png_512)
    os.symlink("usr/share/icons/hicolor/512x512/apps/demo-app.png", appdir1 / ".DirIcon")
    (appdir1 / "resources" / "runtime" / "noise_32.png").write_bytes(noise_png_32)
    (appdir1 / "weird[1].png").write_bytes(bracket_png_128)

    sqfs1 = base / "app1.sqfs"
    subprocess.run([mksquashfs, str(appdir1), str(sqfs1), "-noappend", "-quiet", "-no-progress"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, check=True)
    appimage1 = dl_dir / "DemoApp-1.0-x86_64.AppImage"
    appimage1.write_bytes(make_elf64_stub(4096, decoy_offset=512, decoy_bytes=decoy_bad_ver) + sqfs1.read_bytes())

    ins1 = run_json("inspect", str(appimage1))
    assert ins1["ok"] is True and ins1["binaryKind"] == "appimage", ins1
    assert ins1["name"] == "Demo App", ins1
    assert ins1["wmClass"] == "demo-app", ins1
    assert ins1["category"] == "Development", ins1
    assert Path(ins1["selectedIcon"]).read_bytes() == demo_png_512, ins1
    sel1 = next(c for c in ins1["candidates"] if c["path"] == ins1["selectedIcon"])
    assert sel1["source"] == "appimage" and sel1["width"] == 512 and sel1["height"] == 512, sel1
    assert any(Path(c["path"]).read_bytes() == bracket_png_128 for c in ins1["candidates"]), ins1["candidates"]
    assert not any(c["width"] == 32 and c["height"] == 32 and c["source"] == "appimage" for c in ins1["candidates"]), ins1["candidates"]

    # 3b. AppImage with no .DirIcon/root/usr/share/icons -> falls back to resources/app.asar
    appdir2 = base / "appdir2"
    (appdir2 / "resources").mkdir(parents=True)
    asar_png = make_png(256, 256, b"\x55\x33\xee")
    pkg_json = json.dumps({
        "name": "asar-fallback-app",
        "productName": "Asar Fallback App",
        "description": "AppImage asar fallback test",
    }).encode("utf-8")
    (appdir2 / "resources" / "app.asar").write_bytes(make_asar({"icon.png": asar_png, "package.json": pkg_json}))

    sqfs2 = base / "app2.sqfs"
    subprocess.run([mksquashfs, str(appdir2), str(sqfs2), "-noappend", "-quiet", "-no-progress"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, check=True)
    appimage2 = dl_dir / "AsarFallback-1.0-x86_64.AppImage"
    appimage2.write_bytes(make_elf64_stub(4096, decoy_offset=512, decoy_bytes=decoy_bad_bs) + sqfs2.read_bytes())

    ins2 = run_json("inspect", str(appimage2))
    assert ins2["ok"] is True and ins2["binaryKind"] == "appimage", ins2
    assert ins2["name"] == "Asar Fallback App", ins2
    assert Path(ins2["selectedIcon"]).read_bytes() == asar_png, ins2
    sel2 = next(c for c in ins2["candidates"] if c["path"] == ins2["selectedIcon"])
    assert sel2["source"] != "generated", sel2

    # 3c. End-to-end .desktop Icon= variants: reverse-DNS, leading ./, and relative path outside usr/share/{icons,pixmaps}
    icon_variant_cases = [
        ("rdns", "com.example.App", "usr/share/icons/hicolor/256x256/apps/com.example.App.png", make_png(256, 256, b"\x12\x34\x56")),
        ("dotslash", "./my-app", "my-app.png", make_png(128, 128, b"\x65\x43\x21")),
        ("relpath", "resources/custom-icon.png", "resources/custom-icon.png", make_png(192, 192, b"\x22\x88\x44")),
    ]
    for tag, icon_val, icon_rel, icon_bytes in icon_variant_cases:
        ad = base / f"appdir-var-{tag}"
        ip = ad / icon_rel
        ip.parent.mkdir(parents=True, exist_ok=True)
        ip.write_bytes(icon_bytes)
        (ad / f"{tag}.desktop").write_text(
            f"[Desktop Entry]\nType=Application\nName=Var {tag}\nIcon={icon_val}\nExec=var-{tag}\n",
            encoding="utf-8",
        )
        sq = base / f"var-{tag}.sqfs"
        subprocess.run([mksquashfs, str(ad), str(sq), "-noappend", "-quiet", "-no-progress"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, check=True)
        ai = dl_dir / f"Var{tag}-1.0-x86_64.AppImage"
        ai.write_bytes(make_elf64_stub(4096) + sq.read_bytes())
        ins_v = run_json("inspect", str(ai))
        assert ins_v["ok"] is True and Path(ins_v["selectedIcon"]).read_bytes() == icon_bytes, (tag, ins_v)

    # 3d. Compact AppImage (<= 160 MiB) with valid .DirIcon + embedded <svg> must NOT invert score via Step 3 carving (R1-03)
    appdir_compact = base / "appdir-compact"
    appdir_compact.mkdir(parents=True)
    diricon_compact = make_png(128, 128, b"\x00\xaa\x55")
    (appdir_compact / ".DirIcon").write_bytes(diricon_compact)
    embedded_svg = b'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 128 128"><rect width="128" height="128" fill="#f00"/></svg>'
    sqfs_compact = base / "compact.sqfs"
    subprocess.run([mksquashfs, str(appdir_compact), str(sqfs_compact), "-noappend", "-quiet", "-no-progress"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, check=True)
    appimage_compact = dl_dir / "CompactNoInvert-1.0-x86_64.AppImage"
    appimage_compact.write_bytes(make_elf64_stub(4096, decoy_offset=512, decoy_bytes=embedded_svg) + sqfs_compact.read_bytes())
    ins_compact = run_json("inspect", str(appimage_compact))
    assert ins_compact["ok"] is True and Path(ins_compact["selectedIcon"]).read_bytes() == diricon_compact, ins_compact
    assert not any(c["source"] == "embedded-svg" for c in ins_compact["candidates"]), ins_compact["candidates"]

    # 3e. Corrupt .DirIcon (garbage bytes >= 32B) must be rejected and fall back to resources/app.asar (R1-02)
    appdir_corrupt = base / "appdir-corrupt-diricon"
    (appdir_corrupt / "resources").mkdir(parents=True)
    (appdir_corrupt / ".DirIcon").write_bytes(b"NOT_AN_IMAGE_GARBAGE_BYTES_1234567890" * 3)
    corrupt_fallback_png = make_png(256, 256, b"\xee\x77\x11")
    corrupt_pkg = json.dumps({"name": "corrupt-diricon-app", "productName": "Corrupt DirIcon App"}).encode("utf-8")
    (appdir_corrupt / "resources" / "app.asar").write_bytes(make_asar({"icon.png": corrupt_fallback_png, "package.json": corrupt_pkg}))
    sqfs_corrupt = base / "corrupt-diricon.sqfs"
    subprocess.run([mksquashfs, str(appdir_corrupt), str(sqfs_corrupt), "-noappend", "-quiet", "-no-progress"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, check=True)
    appimage_corrupt = dl_dir / "CorruptDirIcon-1.0-x86_64.AppImage"
    appimage_corrupt.write_bytes(make_elf64_stub(4096) + sqfs_corrupt.read_bytes())
    ins_corrupt = run_json("inspect", str(appimage_corrupt))
    assert ins_corrupt["ok"] is True and ins_corrupt["name"] == "Corrupt DirIcon App", ins_corrupt
    assert Path(ins_corrupt["selectedIcon"]).read_bytes() == corrupt_fallback_png, ins_corrupt
    sel_corrupt = next(c for c in ins_corrupt["candidates"] if c["path"] == ins_corrupt["selectedIcon"])
    assert sel_corrupt["source"] == "electron-asar", sel_corrupt
else:
    missing_sq = [t for t in ("mksquashfs", "unsquashfs") if not shutil.which(t)]
    print(f"INFO: skipping SquashFS AppImage end-to-end subtests (missing: {', '.join(missing_sq)})")

# --- Case 4: Symlink escape, loop & duplicate-conflict guards across listing parsers (R1-14) ---
lls_sample = "\n".join([
    "-rw-r--r-- root/root 2048 2026-01-01 12:00 /usr/share/icons/app.png",
    "-rw-r--r-- root/root 1024 2026-01-01 12:00 /weird[1].png",
    "-rw-r--r-- root/root 512 2026-01-01 12:00 /../evil.png",
    "-rw-r--r-- root/root 256 2026-01-01 12:00 /dup.png",
    "lrwxrwxrwx root/root 16 2026-01-01 12:00 /dup.png -> /etc/passwd",
    "lrwxrwxrwx root/root 16 2026-01-01 12:00 /esc -> ../../etc/passwd",
    "lrwxrwxrwx root/root 16 2026-01-01 12:00 /sub/esc -> ../../etc/passwd",
    "lrwxrwxrwx root/root 1 2026-01-01 12:00 /a -> b",
    "lrwxrwxrwx root/root 1 2026-01-01 12:00 /b -> a",
    "lrwxrwxrwx root/root 20 2026-01-01 12:00 /dir/link1 -> ../usr/share/icons/app.png",
    "lrwxrwxrwx root/root 24 2026-01-01 12:00 /rootlink -> /usr/share/icons/app.png",
    "lrwxrwxrwx root/root 8 2026-01-01 12:00 /chain -> dir/link1",
])
reg_files, symlinks = mod._parse_squashfs_lls(lls_sample)
assert "usr/share/icons/app.png" in reg_files and "weird[1].png" in reg_files
assert "dup.png" not in reg_files and "dup.png" not in symlinks
assert not any(".." in p for p in reg_files)
assert mod._resolve_appimage_target("a/../../etc/passwd", reg_files, symlinks) is None
assert mod._resolve_appimage_target("esc", reg_files, symlinks) is None
assert mod._resolve_appimage_target("sub/esc", reg_files, symlinks) is None
assert mod._resolve_appimage_target("a", reg_files, symlinks) is None
assert mod._resolve_appimage_target("b", reg_files, symlinks) is None
assert mod._resolve_appimage_target("dir/link1", reg_files, symlinks) == "usr/share/icons/app.png"
assert mod._resolve_appimage_target("chain", reg_files, symlinks) == "usr/share/icons/app.png"
assert mod._resolve_appimage_target("rootlink", reg_files, symlinks) == "usr/share/icons/app.png"

bsdtar_sample = "\n".join([
    "-rw-r--r--  1 root root 1024 Jan  1 12:00 usr/share/icons/ok.png",
    "-rw-r--r--  1 root root 1024 Jan  1 12:00 usr/share/icons/conflict.png",
    "lrwxrwxrwx  1 root root   11 Jan  1 12:00 usr/share/icons/conflict.png -> /etc/passwd",
])
bt_reg, bt_sym = mod._parse_bsdtar_listing(bsdtar_sample)
assert "usr/share/icons/ok.png" in bt_reg
assert "usr/share/icons/conflict.png" not in bt_reg and "usr/share/icons/conflict.png" not in bt_sym

sevenz_sample = (
    "Path = usr/share/icons/ok.png\nFolder = -\nSize = 1024\n\n"
    "Path = usr/share/icons/conflict.png\nFolder = -\nSize = 1024\n\n"
    "Path = usr/share/icons/conflict.png\nFolder = -\nSize = 11\nSymbolic Link = /etc/passwd\n"
)
sz_reg, sz_sym = mod._parse_7z_slt_listing(sevenz_sample)
assert "usr/share/icons/ok.png" in sz_reg
assert "usr/share/icons/conflict.png" not in sz_reg and "usr/share/icons/conflict.png" not in sz_sym

# --- Case 5: Type 1 ISO9660 AppImage extraction wildcard guard & UTF-8 filenames (R1-01, R1-12, R2-01, R2-06) ---
assert mod._escape_bsdtar_glob("weird[1].png") == r"weird\[1\].png"
mkiso = shutil.which("genisoimage") or shutil.which("mkisofs")
bsdtar_bin = shutil.which("bsdtar")
sevenz_bin = shutil.which("7z")
if mkiso and (bsdtar_bin or sevenz_bin):
    iso_src = base / "iso-appdir"
    (iso_src / "resources").mkdir(parents=True)
    iso_diricon_png = make_png(128, 128, b"\x44\x66\xee")
    iso_bracket_png = make_png(128, 128, b"\x33\xaa\x99")
    iso_decoy_png = make_png(128, 128, b"\xdd\x22\x11")
    (iso_src / "resources" / "weird[1].png").write_bytes(iso_bracket_png)
    (iso_src / "resources" / "weird1.png").write_bytes(iso_decoy_png)
    (iso_src / ".DirIcon").write_bytes(iso_diricon_png)
    (iso_src / "iso-app.desktop").write_text(
        "[Desktop Entry]\nType=Application\nName=ISO App\nIcon=resources/weird[1].png\nExec=iso-app\n",
        encoding="utf-8",
    )
    iso_path = base / "type1.AppImage"
    subprocess.run(
        [mkiso, "-quiet", "-R", "-J", "-o", str(iso_path), str(iso_src)],
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
        check=True,
    )
    assert mod._is_type1_iso_appimage(iso_path)
    with scoped_tmpdir(scoped_tmp):
        iso_out = base / "iso-out"
        iso_out.mkdir(parents=True)
        iso_tmp = Path(tempfile.mkdtemp(prefix="clarity-appimage-"))
        try:
            iso_cands, iso_meta = mod._extract_appimage_iso(iso_path, iso_out, iso_tmp)
            assert not (iso_tmp / "iso-root" / "resources" / "weird1.png").exists(), "weird1.png decoy was extracted via bsdtar"
        finally:
            shutil.rmtree(iso_tmp, ignore_errors=True)
        assert iso_meta.get("Name") == "ISO App", iso_meta
        iso_cand_bytes = [Path(c["path"]).read_bytes() for c in iso_cands]
        assert iso_bracket_png in iso_cand_bytes, iso_cands
        assert iso_diricon_png in iso_cand_bytes, iso_cands
        assert iso_decoy_png not in iso_cand_bytes, iso_cands
        assert_no_leftover_tmp(scoped_tmp)

    iso_utf8_src = base / "iso-utf8-appdir"
    iso_utf8_src.mkdir(parents=True)
    iso_utf8_png = make_png(128, 128, b"\x77\x44\xcc")
    (iso_utf8_src / "应用.png").write_bytes(iso_utf8_png)
    (iso_utf8_src / "应用.desktop").write_text(
        "[Desktop Entry]\nType=Application\nName=应用测试\nIcon=应用.png\nExec=utf8-app\n",
        encoding="utf-8",
    )
    iso_utf8_path = base / "type1-utf8.AppImage"
    subprocess.run(
        [mkiso, "-quiet", "-R", "-J", "-input-charset", "utf-8", "-o", str(iso_utf8_path), str(iso_utf8_src)],
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
        check=True,
    )
    assert mod._is_type1_iso_appimage(iso_utf8_path)
    with scoped_tmpdir(scoped_tmp):
        iso_utf8_out = base / "iso-utf8-out"
        iso_utf8_out.mkdir(parents=True)
        iso_utf8_tmp = Path(tempfile.mkdtemp(prefix="clarity-appimage-"))
        try:
            iso_utf8_cands, iso_utf8_meta = mod._extract_appimage_iso(iso_utf8_path, iso_utf8_out, iso_utf8_tmp)
        finally:
            shutil.rmtree(iso_utf8_tmp, ignore_errors=True)
        assert iso_utf8_meta.get("Name") == "应用测试", iso_utf8_meta
        assert any(Path(c["path"]).read_bytes() == iso_utf8_png for c in iso_utf8_cands), iso_utf8_cands
        assert_no_leftover_tmp(scoped_tmp)

    # Also exercise 7z branch explicitly when both bsdtar and 7z are available
    if bsdtar_bin and sevenz_bin:
        orig_which = mod.shutil.which
        mod.shutil.which = lambda cmd, *a, **kw: None if cmd == "bsdtar" else orig_which(cmd, *a, **kw)
        try:
            with scoped_tmpdir(scoped_tmp):
                iso_out7 = base / "iso-out-7z"
                iso_out7.mkdir(parents=True)
                iso_tmp7 = Path(tempfile.mkdtemp(prefix="clarity-appimage-"))
                try:
                    iso_cands7, iso_meta7 = mod._extract_appimage_iso(iso_path, iso_out7, iso_tmp7)
                    assert not (iso_tmp7 / "iso-root" / "resources" / "weird1.png").exists(), "weird1.png decoy was extracted via 7z"
                finally:
                    shutil.rmtree(iso_tmp7, ignore_errors=True)
                assert iso_meta7.get("Name") == "ISO App", iso_meta7
                iso_cand7_bytes = [Path(c["path"]).read_bytes() for c in iso_cands7]
                assert iso_bracket_png in iso_cand7_bytes, iso_cands7
                assert iso_diricon_png in iso_cand7_bytes, iso_cands7
                assert iso_decoy_png not in iso_cand7_bytes, iso_cands7
                assert_no_leftover_tmp(scoped_tmp)

            with scoped_tmpdir(scoped_tmp):
                iso_utf8_out7 = base / "iso-utf8-out-7z"
                iso_utf8_out7.mkdir(parents=True)
                iso_utf8_tmp7 = Path(tempfile.mkdtemp(prefix="clarity-appimage-"))
                try:
                    iso_utf8_cands7, iso_utf8_meta7 = mod._extract_appimage_iso(iso_utf8_path, iso_utf8_out7, iso_utf8_tmp7)
                finally:
                    shutil.rmtree(iso_utf8_tmp7, ignore_errors=True)
                assert iso_utf8_meta7.get("Name") == "应用测试", iso_utf8_meta7
                assert any(Path(c["path"]).read_bytes() == iso_utf8_png for c in iso_utf8_cands7), iso_utf8_cands7
                assert_no_leftover_tmp(scoped_tmp)
        finally:
            mod.shutil.which = orig_which
else:
    print(f"INFO: skipping Type 1 ISO extraction subtest (mkiso={bool(mkiso)}, bsdtar={bool(bsdtar_bin)}, 7z={bool(sevenz_bin)})")

# --- Case 6: Extensionless .DirIcon (BOM + XML comment SVG, corrupt, ICO), WebP/JPEG dims (R1-02, R1-05) ---
svg_diricon = base / "svg-dir" / ".DirIcon"
svg_diricon.parent.mkdir(parents=True, exist_ok=True)
svg_diricon.write_text(
    '<?xml version="1.0" encoding="UTF-8"?>\n'
    '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 64 64"><circle cx="32" cy="32" r="28"/></svg>\n',
    encoding="utf-8",
)
assert mod.image_dims(svg_diricon) == (64, 64, "svg"), mod.image_dims(svg_diricon)

svg_comment_diricon = base / "svg-comment-dir" / ".DirIcon"
svg_comment_diricon.parent.mkdir(parents=True, exist_ok=True)
svg_comment_diricon.write_bytes(
    b"\xef\xbb\xbf<!-- license header -->\n"
    b'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 64 64"><circle cx="32" cy="32" r="28"/></svg>\n'
)
assert mod.image_dims(svg_comment_diricon) == (64, 64, "svg"), mod.image_dims(svg_comment_diricon)

svg_doctype_diricon = base / "svg-doctype-dir" / ".DirIcon"
svg_doctype_diricon.parent.mkdir(parents=True, exist_ok=True)
svg_doctype_diricon.write_text(
    '<!DOCTYPE svg [ <!-- [note] --> <!ENTITY rb "]"> <!ENTITY gt \'>\'> ]><svg width="48" height="64"></svg>',
    encoding="utf-8",
)
assert mod.image_dims(svg_doctype_diricon) == (48, 64, "svg"), mod.image_dims(svg_doctype_diricon)

corrupt_diricon = base / "corrupt-dir" / ".DirIcon"
corrupt_diricon.parent.mkdir(parents=True, exist_ok=True)
corrupt_diricon.write_bytes(b"definitely not an image file payload")
assert mod.image_dims(corrupt_diricon) == (0, 0, "unknown"), mod.image_dims(corrupt_diricon)

corrupt_svg = base / "corrupt.svg"
corrupt_svg.write_text("not really an svg <!-- unterminated", encoding="utf-8")
assert mod.image_dims(corrupt_svg) == (0, 0, "unknown"), mod.image_dims(corrupt_svg)

corrupt_png = base / "corrupt.png"
corrupt_png.write_bytes(b"\x89PNG\r\n\x1a\n" + struct.pack(">I", 13) + b"NOPE" + struct.pack(">II", 64, 64) + b"\x00" * 16)
assert mod.image_dims(corrupt_png) == (0, 0, "unknown"), mod.image_dims(corrupt_png)

webp_vp8x = base / "sample-vp8x.webp"
webp_vp8x.write_bytes(
    b"RIFF" + struct.pack("<I", 22) + b"WEBP"
    + b"VP8X" + struct.pack("<I", 10) + b"\x00\x00\x00\x00"
    + (80 - 1).to_bytes(3, "little") + (60 - 1).to_bytes(3, "little")
)
assert mod.image_dims(webp_vp8x) == (80, 60, "webp"), mod.image_dims(webp_vp8x)

webp_vp8l = base / "sample-vp8l.webp"
vp8l_bits = (48 - 1) | ((32 - 1) << 14)
vp8l_bytes = (
    b"RIFF" + struct.pack("<I", 17) + b"WEBP"
    + b"VP8L" + struct.pack("<I", 5) + b"\x2f" + struct.pack("<I", vp8l_bits)
)
assert len(vp8l_bytes) == 25, len(vp8l_bytes)
webp_vp8l.write_bytes(vp8l_bytes)
assert mod.image_dims(webp_vp8l) == (48, 32, "webp"), mod.image_dims(webp_vp8l)

webp_vp8l_trunc = base / "sample-vp8l-trunc.webp"
webp_vp8l_trunc.write_bytes(vp8l_bytes[:24])
assert mod.image_dims(webp_vp8l_trunc) == (0, 0, "unknown"), mod.image_dims(webp_vp8l_trunc)

jpeg_sof0 = base / "sample-sof0.jpg"
jpeg_sof0.write_bytes(
    b"\xff\xd8\xff\xc0\x00\x11\x08" + struct.pack(">HH", 72, 96)
    + b"\x03\x01\x11\x00\x02\x11\x01\x03\x11\x01\xff\xd9"
)
assert mod.image_dims(jpeg_sof0) == (96, 72, "jpg"), mod.image_dims(jpeg_sof0)

jpeg_corrupt = base / "corrupt-header.jpg"
jpeg_corrupt.write_bytes(b"\xff\xd8\xffGARBAGE")
assert mod.image_dims(jpeg_corrupt) == (0, 0, "unknown"), mod.image_dims(jpeg_corrupt)

jpeg_app1_padded = base / "app1-padded.jpg"
jpeg_app1_padded.write_bytes(
    b"\xff\xd8"
    + b"\xff\xe1" + struct.pack(">H", 65534) + (b"\x00" * 65532)
    + b"\xff\xc0\x00\x11\x08" + struct.pack(">HH", 72, 96)
    + b"\x03\x01\x11\x00\x02\x11\x01\x03\x11\x01\xff\xd9"
)
assert mod.image_dims(jpeg_app1_padded) == (128, 128, "jpg"), mod.image_dims(jpeg_app1_padded)

# --- Case 7: Multi-frame .ico, corrupt ICO rejection & DIB-after-corrupt-frame conversion (R1-11, R1-07) ---
png_16 = make_png(16, 16, b"\xff\x00\x00")
png_256 = make_png(256, 256, b"\x00\x88\xff")
multi_png_ico = make_ico([(16, 16, 32, png_16), (256, 256, 32, png_256)])
ico_path = base / "multi.ico"
ico_path.write_bytes(multi_png_ico)
ico_diricon = base / "ico-dir" / ".DirIcon"
ico_diricon.parent.mkdir(parents=True, exist_ok=True)
ico_diricon.write_bytes(multi_png_ico)

conv_out = base / "conv-out"
assert mod.image_dims(ico_path) == (256, 256, "ico"), mod.image_dims(ico_path)
assert mod.image_dims(ico_diricon) == (256, 256, "ico"), mod.image_dims(ico_diricon)
out_ico = mod.convert_to_png_if_needed(ico_path, conv_out, "from-ico")
assert out_ico is not None and mod.image_dims(out_ico) == (256, 256, "png") and out_ico.read_bytes() == png_256
out_diricon = mod.convert_to_png_if_needed(ico_diricon, conv_out, "from-diricon")
assert out_diricon is not None and mod.image_dims(out_diricon) == (256, 256, "png") and out_diricon.read_bytes() == png_256

# Corrupt non-DIB/non-PNG ICO payload must be rejected
bad_ico_payload = b"GARBAGE_NOT_DIB_OR_PNG" * 4
bad_ico_path = base / "corrupt.ico"
bad_ico_bytes = struct.pack("<HHH", 0, 1, 1) + struct.pack("<BBBBHHII", 64, 64, 0, 0, 1, 32, len(bad_ico_payload), 22) + bad_ico_payload
bad_ico_path.write_bytes(bad_ico_bytes)
assert mod._select_best_ico_frame(bad_ico_bytes) is None
assert mod.image_dims(bad_ico_path) == (0, 0, "unknown")
with scoped_tmpdir(scoped_tmp):
    assert mod.convert_to_png_if_needed(bad_ico_path, conv_out, "from-corrupt") is None
    assert_no_leftover_tmp(scoped_tmp)

if shutil.which("magick") or shutil.which("convert"):
    dib_16 = make_dib_32(16, 16, b"\x00\x00\xff\xff")
    dib_64 = make_dib_32(64, 64, b"\xff\x88\x00\xff")
    dib_ico_bytes = make_ico([(16, 16, 32, dib_16), (64, 64, 32, dib_64)])
    bracket_dib = base / "bad[name]"
    bracket_dib.write_bytes(dib_ico_bytes)
    assert mod.image_dims(bracket_dib) == (64, 64, "ico"), mod.image_dims(bracket_dib)
    with scoped_tmpdir(scoped_tmp):
        out_dib = mod.convert_to_png_if_needed(bracket_dib, conv_out, "from-dib")
        assert_no_leftover_tmp(scoped_tmp)
    assert out_dib is not None and mod.image_dims(out_dib) == (64, 64, "png"), out_dib

    # 2-entry ICO where entry 0 is corrupt/truncated and entry 1 is a valid 64x64 DIB (repackaged as 1-frame .ico)
    corrupt_entry0 = struct.pack("<BBBBHHII", 32, 32, 0, 0, 1, 32, 8, 38)
    valid_entry1 = struct.pack("<BBBBHHII", 64, 64, 0, 0, 1, 32, len(dib_64), 38)
    corrupt_then_dib = struct.pack("<HHH", 0, 1, 2) + corrupt_entry0 + valid_entry1 + dib_64
    best_dib = mod._select_best_ico_frame(corrupt_then_dib)
    assert best_dib is not None and best_dib[0] == 1 and best_dib[1:4] == (64, 64, False), best_dib
    assert struct.unpack("<HHH", best_dib[4][:6]) == (0, 1, 1)
    corrupt_then_dib_path = base / "corrupt-then-dib.ico"
    corrupt_then_dib_path.write_bytes(corrupt_then_dib)
    with scoped_tmpdir(scoped_tmp):
        out_cdib = mod.convert_to_png_if_needed(corrupt_then_dib_path, conv_out, "from-corrupt-dib")
        assert_no_leftover_tmp(scoped_tmp)
    assert out_cdib is not None and mod.image_dims(out_cdib) == (64, 64, "png"), out_cdib

    # Non-truncated corrupt non-DIB/non-PNG entry 0 followed by valid 64x64 DIB (no scene-index drift)
    garbage_frame = b"X" * 64
    bad_full_entry0 = struct.pack("<BBBBHHII", 32, 32, 0, 0, 1, 32, len(garbage_frame), 38)
    good_after_entry1 = struct.pack("<BBBBHHII", 64, 64, 0, 0, 1, 32, len(dib_64), 38 + len(garbage_frame))
    garbage_then_dib = struct.pack("<HHH", 0, 1, 2) + bad_full_entry0 + good_after_entry1 + garbage_frame + dib_64
    garbage_then_dib_path = base / "garbage-then-dib.ico"
    garbage_then_dib_path.write_bytes(garbage_then_dib)
    with scoped_tmpdir(scoped_tmp):
        out_gdib = mod.convert_to_png_if_needed(garbage_then_dib_path, conv_out, "from-garbage-dib")
        assert_no_leftover_tmp(scoped_tmp)
    assert out_gdib is not None and mod.image_dims(out_gdib) == (64, 64, "png"), out_gdib
else:
    print("INFO: skipping DIB ICO ImageMagick conversion subtests (missing: magick/convert)")

# --- Case 8: app.asar unpacked traversal & symlink escape guard (R1-08) ---
asar_guard_dir = base / "asar-guard"
(asar_guard_dir / "resources").mkdir(parents=True)
outside_png = make_png(128, 128, b"\xff\x00\xaa")
(asar_guard_dir / "outside.png").write_bytes(outside_png)
unpacked_dir = asar_guard_dir / "resources" / "app.asar.unpacked"
unpacked_dir.mkdir(parents=True)
os.symlink(str(asar_guard_dir / "outside.png"), unpacked_dir / "escape.png")
asar_trav_path = asar_guard_dir / "resources" / "app.asar"
asar_trav_path.write_bytes(make_asar_raw_tree({
    "../outside.png": {"size": len(outside_png), "unpacked": True},
    "escape.png": {"size": len(outside_png), "unpacked": True},
}))
with scoped_tmpdir(scoped_tmp):
    trav_cands, _trav_meta = mod.extract_from_asar(asar_trav_path, "trav-app", preview_cache_root / "asar-guard")
    assert_no_leftover_tmp(scoped_tmp)
assert not trav_cands, trav_cands

# Also reject symlinked app.asar.unpacked directory itself
asar_symdir = base / "asar-symdir"
(asar_symdir / "resources").mkdir(parents=True)
real_secret_dir = asar_symdir / "real-secret"
real_secret_dir.mkdir(parents=True)
(real_secret_dir / "icon.png").write_bytes(outside_png)
os.symlink(str(real_secret_dir), asar_symdir / "resources" / "app.asar.unpacked")
asar_symdir_path = asar_symdir / "resources" / "app.asar"
asar_symdir_path.write_bytes(make_asar_raw_tree({"icon.png": {"size": len(outside_png), "unpacked": True}}))
with scoped_tmpdir(scoped_tmp):
    symdir_cands, _symdir_meta = mod.extract_from_asar(asar_symdir_path, "symdir-app", preview_cache_root / "asar-symdir")
    assert_no_leftover_tmp(scoped_tmp)
assert not symdir_cands, symdir_cands

# --- Case 9: Preview cache orphan check (adj-*, asar-raw-*, asar-conv-*, tar-conv-*) & failure-path cleanup (R1-13) ---
direct_cache = preview_cache_root / "orphan-check"
direct_cache.mkdir(parents=True, exist_ok=True)
adj_app_dir = base / "adj-app"
adj_app_dir.mkdir(parents=True)
adj_bin = adj_app_dir / "adjapp"
adj_bin.write_bytes(b"\x7fELF" + b"\x00" * 32)
(adj_app_dir / "adjapp.ico").write_bytes(multi_png_ico)
asar_ico_path = base / "orphan-test.asar"
asar_ico_path.write_bytes(make_asar({"icon.ico": multi_png_ico}))
tar_ico_path = base / "orphan-test.tar.gz"
with tarfile.open(tar_ico_path, "w:gz") as tf:
    ti = tarfile.TarInfo("orphan-app/icon.ico")
    ti.size = len(multi_png_ico)
    tf.addfile(ti, io.BytesIO(multi_png_ico))
with scoped_tmpdir(scoped_tmp):
    adj_cands = mod.extract_adjacent_icons(adj_bin, "adjapp", direct_cache)
    asar_cands, _ = mod.extract_from_asar(asar_ico_path, "orphan", direct_cache)
    tar_ins = mod.inspect_archive(tar_ico_path, "Tar 压缩包 (.tar.gz)", direct_cache)
    # Failure-path inspect (nonexistent/corrupt AppImage)
    corrupt_ai = base / "broken.AppImage"
    corrupt_ai.write_bytes(b"\x7fELF" + b"\x00" * 100)
    mod.extract_from_appimage(corrupt_ai, direct_cache)
    assert_no_leftover_tmp(scoped_tmp)
assert adj_cands and asar_cands and tar_ins["ok"] is True
assert_no_preview_orphans(preview_cache_root)

# --- Case 10: cmd_install() .ico conversion, corrupt JPEG rejection & temp-dir/cache cleanup ---
fake_bin = dl_dir / "IcoInstallApp-1.0-x86_64"
fake_bin.write_bytes(b"\x7fELF" + b"\x00" * 64)
inst = run_json(
    "install",
    "--source", str(fake_bin),
    "--target-dir", str(target_dir),
    "--name", "Ico Install App",
    "--slug", "ico-install-app",
    "--icon-path", str(ico_path),
)
assert inst["ok"] is True, inst
icon_dst = fake_home / ".local" / "share" / "icons" / "hicolor" / "256x256" / "apps" / "clarity-app-ico-install-app.png"
assert icon_dst.is_file() and mod.image_dims(icon_dst) == (256, 256, "png") and icon_dst.read_bytes() == png_256
assert_no_leftover_tmp(scoped_tmp)
assert_no_preview_orphans(preview_cache_root)

fake_bad_jpg_bin = dl_dir / "BadJpgApp-1.0-x86_64"
fake_bad_jpg_bin.write_bytes(b"\x7fELF" + b"\x00" * 64)
inst_bad_jpg = run_json(
    "install",
    "--source", str(fake_bad_jpg_bin),
    "--target-dir", str(target_dir),
    "--name", "Bad Jpg App",
    "--slug", "bad-jpg-app",
    "--icon-path", str(jpeg_corrupt),
)
assert inst_bad_jpg["ok"] is True, inst_bad_jpg
bad_jpg_icon_dst = fake_home / ".local" / "share" / "icons" / "hicolor" / "256x256" / "apps" / "clarity-app-bad-jpg-app.png"
assert not bad_jpg_icon_dst.exists(), f"corrupt JPEG unexpectedly installed as {bad_jpg_icon_dst}"
bad_jpg_desktop = fake_home / ".local" / "share" / "applications" / "clarity-app-bad-jpg-app.desktop"
bad_jpg_meta = mod.parse_desktop_file(bad_jpg_desktop)
assert bad_jpg_meta.get("X-Clarity-Installed-Icon", "") == "", bad_jpg_meta
assert bad_jpg_meta.get("Icon", "") != str(jpeg_corrupt.resolve()), bad_jpg_meta
assert_no_leftover_tmp(scoped_tmp)
assert_no_preview_orphans(preview_cache_root)
PYEOF
then
    pass "clarity-desktop-helper: AppImage ELF32/ELF64/boundary scans, .desktop variants, carving non-inversion, XML-comment/corrupt .DirIcon, WebP/JPEG dims, ISO/asar guards, .ico fixes, and temp/cache cleanup"
else
    fail "clarity-desktop-helper: AppImage ELF32/ELF64/boundary scans, .desktop variants, carving non-inversion, XML-comment/corrupt .DirIcon, WebP/JPEG dims, ISO/asar guards, .ico fixes, and temp/cache cleanup"
fi

echo
if (( FAIL )); then
    echo "Some checks failed."
    exit 1
fi
echo "All checks passed."
