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
#   clarity-wm-ensure.sh --reload        # Rebuild if needed, then unload+load into Hyprland
#   clarity-wm-ensure.sh --rebuild-only  # Rebuild if needed (for systemd/pacman hooks)
#   clarity-wm-ensure.sh --force         # Force rebuild regardless of stamp
set -euo pipefail

REBUILD_ONLY=false
FORCE=false
RELOAD=false
for arg in "$@"; do
    case "$arg" in
        --rebuild-only) REBUILD_ONLY=true ;;
        --force)        FORCE=true ;;
        --reload)       RELOAD=true ;;
    esac
done

DATA_HOME="${XDG_DATA_HOME:-$HOME/.local/share}"
STATE_HOME="${XDG_STATE_HOME:-$HOME/.local/state}"
SRC_DIR="$DATA_HOME/clarity-wm/src"
LIB_DIR="$HOME/.local/lib"
SO_PATH="$LIB_DIR/clarity-wm.so"
STAMP_PATH="$LIB_DIR/clarity-wm.stamp"
BUILD_LOG="$STATE_HOME/clarity/clarity-wm-build.log"
LOCK_FILE="${XDG_RUNTIME_DIR:-/tmp}/clarity-wm-build.lock"

extract_json_id() {
    local json="$1" id=""
    id="$(printf '%s' "$json" | sed -n 's/.*"abiHash"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' | head -n 1 || true)"
    if [[ -z "$id" ]]; then
        id="$(printf '%s' "$json" | sed -n 's/.*"commit"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' | head -n 1 || true)"
    fi
    printf '%s' "$id"
}

disk_hypr_id() {
    local id="" json=""
    if command -v Hyprland >/dev/null 2>&1; then
        json="$(Hyprland --version-json 2>/dev/null || true)"
        [[ -n "$json" ]] && id="$(extract_json_id "$json")"
        if [[ -z "$id" ]]; then
            id="$(Hyprland --version 2>/dev/null | sed -n 's/.*at commit \([0-9a-fA-F]*\).*/\1/p' | head -n 1 || true)"
        fi
    fi
    printf '%s' "$id"
}

running_hypr_id() {
    local json=""
    if command -v hyprctl >/dev/null 2>&1 && [[ -n "${HYPRLAND_INSTANCE_SIGNATURE:-}" ]]; then
        json="$(hyprctl version -j 2>/dev/null || true)"
        [[ -n "$json" ]] && extract_json_id "$json"
    fi
}

current_hypr_stamp() {
    # Always prefer the on-disk Hyprland binary/headers (what g++ compiles against),
    # not hyprctl version (which reflects an older running session mid-upgrade).
    local id="" pkgver="" bin_mtime="" hypr_bin=""
    id="$(disk_hypr_id)"
    if [[ -z "$id" ]]; then
        id="$(running_hypr_id)"
    fi
    if command -v pkg-config >/dev/null 2>&1; then
        pkgver="$(pkg-config --modversion hyprland 2>/dev/null || true)"
    fi
    hypr_bin="$(command -v Hyprland 2>/dev/null || echo /usr/bin/Hyprland)"
    if [[ -x "$hypr_bin" ]]; then
        bin_mtime="$(stat -c '%Y:%s' "$hypr_bin" 2>/dev/null || true)"
    fi
    printf '%s|%s|%s\n' "$id" "$pkgver" "$bin_mtime"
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

    mkdir -p "$LIB_DIR" "$(dirname "$BUILD_LOG")"
    local build_dir
    build_dir="$(mktemp -d "${TMPDIR:-/tmp}/clarity-wm-build.XXXXXX")"
    trap 'rm -rf -- "$build_dir"' RETURN

    cp -r "$SRC_DIR"/. "$build_dir/"
    if make -C "$build_dir" clean >"$BUILD_LOG" 2>&1 \
        && make -C "$build_dir" all -j"$(nproc 2>/dev/null || echo 2)" >>"$BUILD_LOG" 2>&1; then
        install -Dm755 "$build_dir/clarity-wm.so" "$SO_PATH"
        printf '%s\n' "$want_stamp" > "$STAMP_PATH"
        return 0
    fi
    tail -n 25 "$BUILD_LOG" >&2 || true
    if [[ -n "${WAYLAND_DISPLAY:-}${DISPLAY:-}" ]] && command -v notify-send >/dev/null 2>&1; then
        notify-send -u critical -a "Clarity WM" \
            "clarity-wm rebuild failed" \
            "Hyprland API may have changed. Check $BUILD_LOG" >/dev/null 2>&1 || true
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
    disk_id="$(disk_hypr_id)"
    run_id="$(running_hypr_id)"
    if [[ -n "$disk_id" && -n "$run_id" && "$disk_id" != "$run_id" ]]; then
        exit 0
    fi
    if [[ "$RELOAD" == "true" ]] && hyprctl plugin list 2>/dev/null | grep -q "clarity-wm"; then
        hyprctl plugin unload "$SO_PATH" >/dev/null 2>&1 || true
    fi
    if ! hyprctl clarity ping 2>/dev/null | grep -q "clarity-wm"; then
        hyprctl plugin load "$SO_PATH" >/dev/null 2>&1 || true
    fi
fi
