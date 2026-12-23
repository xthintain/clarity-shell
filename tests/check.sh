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
if [[ -f "$ROOT/system/clarity-session.target" ]]; then pass "clarity-session.target present"; else fail "missing system/clarity-session.target"; fi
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

echo
if (( FAIL )); then
    echo "Some checks failed."
    exit 1
fi
echo "All checks passed."
