#!/usr/bin/env bash
# clarity-wm-ensure.sh — Self-healing builder & loader for clarity-wm.so.
#
# Tracks the installed Hyprland version/commit against ~/.local/lib/clarity-wm.stamp.
# Whenever Hyprland upgrades (via dnf, pacman, or manual build), this script
# automatically recompiles clarity-wm.so from ~/.local/share/clarity-wm/src before
# loading it into Hyprland, so users never lose WM features after an update.
#
# Usage:
#   clarity-wm-ensure.sh                 # Rebuild if needed, then load into Hyprland
#   clarity-wm-ensure.sh --rebuild-only  # Rebuild if needed (for systemd/pacman hooks)
#   clarity-wm-ensure.sh --force         # Force rebuild regardless of stamp
set -euo pipefail

REBUILD_ONLY=false
FORCE=false
for arg in "$@"; do
    case "$arg" in
        --rebuild-only) REBUILD_ONLY=true ;;
        --force)        FORCE=true ;;
    esac
done

DATA_HOME="${XDG_DATA_HOME:-$HOME/.local/share}"
SRC_DIR="$DATA_HOME/clarity-wm/src"
LIB_DIR="$HOME/.local/lib"
SO_PATH="$LIB_DIR/clarity-wm.so"
STAMP_PATH="$LIB_DIR/clarity-wm.stamp"
LOCK_FILE="${XDG_RUNTIME_DIR:-/tmp}/clarity-wm-build.lock"

current_hypr_stamp() {
    local commit="" pkgver="" bin_mtime=""
    if command -v hyprctl >/dev/null 2>&1 && [[ -n "${HYPRLAND_INSTANCE_SIGNATURE:-}" ]]; then
        commit="$(hyprctl version -j 2>/dev/null | sed -n 's/.*"commit"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' | head -n 1 || true)"
    fi
    if [[ -z "$commit" ]] && command -v Hyprland >/dev/null 2>&1; then
        commit="$(Hyprland --version 2>/dev/null | sed -n 's/.*at commit \([0-9a-fA-F]*\).*/\1/p' | head -n 1 || true)"
    fi
    if command -v pkg-config >/dev/null 2>&1; then
        pkgver="$(pkg-config --modversion hyprland 2>/dev/null || true)"
    fi
    if [[ -x /usr/bin/Hyprland ]]; then
        bin_mtime="$(stat -c '%Y:%s' /usr/bin/Hyprland 2>/dev/null || true)"
    fi
    printf '%s|%s|%s\n' "$commit" "$pkgver" "$bin_mtime"
}

rebuild_plugin() {
    local want_stamp="$1"
    if [[ ! -f "$SRC_DIR/Makefile" ]]; then
        return 1
    fi
    if ! command -v g++ >/dev/null 2>&1 || ! command -v make >/dev/null 2>&1; then
        return 1
    fi
    if ! pkg-config --exists hyprland 2>/dev/null; then
        return 1
    fi

    mkdir -p "$LIB_DIR"
    local build_dir
    build_dir="$(mktemp -d "${TMPDIR:-/tmp}/clarity-wm-build.XXXXXX")"
    trap 'rm -rf -- "$build_dir"' RETURN

    cp -r "$SRC_DIR"/. "$build_dir/"
    if make -C "$build_dir" clean >/dev/null 2>&1 \
        && make -C "$build_dir" all -j"$(nproc 2>/dev/null || echo 2)" >/dev/null 2>&1; then
        install -Dm755 "$build_dir/clarity-wm.so" "$SO_PATH"
        printf '%s\n' "$want_stamp" > "$STAMP_PATH"
        return 0
    fi
    return 1
}

BUILD_RC=0
(
    flock -w 60 9 || exit 0

    want_stamp="$(current_hypr_stamp)"
    have_stamp=""
    [[ -f "$STAMP_PATH" ]] && have_stamp="$(cat "$STAMP_PATH" 2>/dev/null || true)"

    if [[ "$FORCE" == "true" || ! -f "$SO_PATH" || "$want_stamp" != "$have_stamp" ]]; then
        rebuild_plugin "$want_stamp" || exit 1
    fi
) 9>"$LOCK_FILE" || BUILD_RC=$?

if [[ "$REBUILD_ONLY" == "true" ]]; then
    exit "$BUILD_RC"
fi

if [[ -n "${HYPRLAND_INSTANCE_SIGNATURE:-}" ]] && command -v hyprctl >/dev/null 2>&1 && [[ -f "$SO_PATH" ]]; then
    if ! hyprctl clarity ping 2>/dev/null | grep -q "clarity-wm"; then
        hyprctl plugin load "$SO_PATH" >/dev/null 2>&1 || true
    fi
fi
