#!/usr/bin/env bash
# Static and runtime dependency checks for Clarity Shell.
# Run from anywhere: ./tests/check.sh
set -uo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
FAIL=0

pass() { printf '  [PASS] %s\n' "$*"; }
fail() { printf '  [FAIL] %s\n' "$*"; FAIL=1; }
skip() { printf '  [SKIP] %s\n' "$*"; }

ver_ge() {
    [[ "$(printf '%s\n%s\n' "$2" "$1" | sort -V | head -n1)" == "$2" ]]
}

echo "1. Versions"
if command -v Hyprland >/dev/null 2>&1; then
    v="$(Hyprland --version 2>/dev/null | awk '/^Hyprland /{print $2; exit}')"
    if ver_ge "${v:-0}" "0.57.0"; then pass "Hyprland $v (>= 0.57)"; else fail "Hyprland ${v:-unknown} < 0.57"; fi
else
    fail "Hyprland not found"
fi
if command -v qs >/dev/null 2>&1; then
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
if [[ -z "$QMLROOT" ]]; then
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
for c in hyprctl hyprpm hyprpaper hyprlock kitty thunar grim wl-copy wl-paste \
         cliphist jq brightnessctl magick fcitx5 notify-send; do
    if command -v "$c" >/dev/null 2>&1; then
        pass "$c"
    else
        fail "$c not found"
    fi
done

echo "4. Syntax"
if bash -n "$ROOT/install.sh"; then pass "install.sh (bash -n)"; else fail "install.sh syntax"; fi
if sh -n "$ROOT/hypr/scripts/touchpad-toggle.sh"; then pass "touchpad-toggle.sh (sh -n)"; else fail "touchpad-toggle.sh syntax"; fi
if command -v luac >/dev/null 2>&1; then
    if luac -p "$ROOT/hypr/hyprland.lua"; then pass "hyprland.lua (luac -p)"; else fail "hyprland.lua syntax"; fi
else
    skip "luac not installed"
fi
if command -v shellcheck >/dev/null 2>&1; then
    if shellcheck -x "$ROOT/install.sh" "$ROOT/hypr/scripts/touchpad-toggle.sh"; then
        pass "shellcheck"
    else
        fail "shellcheck"
    fi
else
    skip "shellcheck not installed"
fi

echo "5. Portability"
if grep -RIn --exclude='*.bak.*' --exclude='clarity-minimize.so' '/home/' \
        "$ROOT/quickshell" "$ROOT/hypr" "$ROOT/keyd" >/dev/null 2>&1; then
    fail "hard-coded /home/ path found:"
    grep -RIn --exclude='*.bak.*' --exclude='clarity-minimize.so' '/home/' \
        "$ROOT/quickshell" "$ROOT/hypr" "$ROOT/keyd" | head -5
else
    pass "no hard-coded /home/ paths in deployed files"
fi

echo
if (( FAIL )); then
    echo "Some checks failed."
    exit 1
fi
echo "All checks passed."
