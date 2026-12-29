#!/usr/bin/env bash
# clarity-wm-ensure.sh — Self-healing builder & loader for clarity-wm.so.
#
# Tracks the installed Hyprland version/commit against ~/.local/lib/clarity-wm.stamp.
# Whenever Hyprland upgrades (via dnf, pacman, or manual build), this script
# automatically recompiles clarity-wm.so from ~/.local/share/clarity-wm/src before
# loading it into Hyprland, so users never lose WM features after an update.
#
# Usage:
#   clarity-wm-ensure.sh                    # Rebuild if needed, then load into Hyprland
#   clarity-wm-ensure.sh --reload           # Rebuild if needed, then unload+load into Hyprland
#   clarity-wm-ensure.sh --reload-if-rebuilt # Rebuild if needed; reload live only if rebuilt or missing
#   clarity-wm-ensure.sh --rebuild-only     # Rebuild if needed (for systemd/pacman hooks)
#   clarity-wm-ensure.sh --wait-pkg         # Wait for active pkg transaction before checking/rebuilding
#   clarity-wm-ensure.sh --force            # Force rebuild regardless of stamp
set -euo pipefail

REBUILD_ONLY=false
WAIT_PKG=false
FORCE=false
RELOAD=false
RELOAD_IF_REBUILT=false
for arg in "$@"; do
    case "$arg" in
        --rebuild-only)      REBUILD_ONLY=true ;;
        --wait-pkg)          WAIT_PKG=true ;;
        --force)             FORCE=true ;;
        --reload)            RELOAD=true ;;
        --reload-if-rebuilt) RELOAD_IF_REBUILT=true ;;
    esac
done

DATA_HOME="${XDG_DATA_HOME:-$HOME/.local/share}"
STATE_HOME="${XDG_STATE_HOME:-$HOME/.local/state}"
SRC_DIR="$DATA_HOME/clarity-wm/src"
LIB_DIR="$HOME/.local/lib"
SO_PATH="$LIB_DIR/clarity-wm.so"
STAMP_PATH="$LIB_DIR/clarity-wm.stamp"
BUILD_LOG="$STATE_HOME/clarity/clarity-wm-build.log"
LOAD_LOG="$STATE_HOME/clarity/clarity-wm-load.log"
LOCK_FILE="${XDG_RUNTIME_DIR:-/tmp}/clarity-wm-build.lock"
VERSION_H="/usr/include/hyprland/src/version.h"

log_load() {
    mkdir -p "$(dirname "$LOAD_LOG")"
    printf '[%s] %s\n' "$(date -Is 2>/dev/null || date)" "$*" >> "$LOAD_LOG"
}

wait_for_pkg_manager() {
    command -v pgrep >/dev/null 2>&1 || return 0
    local waited=0 max_wait=180
    while (( waited < max_wait )); do
        if pgrep -x 'dnf|dnf5|rpm|pacman|yay|paru|apt|apt-get|dpkg' >/dev/null 2>&1; then
            sleep 2
            waited=$((waited + 2))
            continue
        fi
        # Short settle pause so companion -devel packages finish unpacking
        # if a path unit fired right between two RPMs.
        sleep 2
        if pgrep -x 'dnf|dnf5|rpm|pacman|yay|paru|apt|apt-get|dpkg' >/dev/null 2>&1; then
            waited=$((waited + 2))
            continue
        fi
        break
    done
}

extract_json_id() {
    local json="$1" id=""
    id="$(printf '%s' "$json" | sed -n 's/.*"abiHash"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' | head -n 1 || true)"
    if [[ -z "$id" ]]; then
        id="$(printf '%s' "$json" | sed -n 's/.*"commit"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' | head -n 1 || true)"
    fi
    printf '%s' "$id"
}

extract_header_ver() {
    local macro="$1"
    [[ -r "$VERSION_H" ]] || return 0
    sed -n "s/^[[:space:]]*#define[[:space:]]\+${macro}[[:space:]]\+\"\([^\"]*\)\".*/\1/p" "$VERSION_H" | head -n 1 || true
}

disk_hypr_id() {
    local id="" json=""
    if command -v Hyprland >/dev/null 2>&1; then
        json="$(Hyprland --version-json 2>/dev/null || true)"
        if [[ -n "$json" ]]; then
            id="$(extract_json_id "$json")"
        fi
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
    # Always prefer the on-disk Hyprland binary and headers (what g++ compiles
    # against), not hyprctl version (which reflects an older running session
    # mid-upgrade). Include version.h metadata and companion library versions
    # so a mid-transaction rebuild against stale headers cannot masquerade as
    # up to date.
    local id="" pkgver="" bin_mtime="" hypr_bin="" hdr_mtime="missing" hdr_vers=""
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
    if [[ -r "$VERSION_H" ]]; then
        hdr_mtime="$(stat -c '%Y:%s' "$VERSION_H" 2>/dev/null || echo missing)"
        hdr_vers="aq=$(extract_header_ver AQUAMARINE_VERSION),hu=$(extract_header_ver HYPRUTILS_VERSION),hg=$(extract_header_ver HYPRGRAPHICS_VERSION),hc=$(extract_header_ver HYPRCURSOR_VERSION),hlg=$(extract_header_ver HYPRLANG_VERSION)"
    fi
    printf '%s|%s|%s|%s|%s\n' "$id" "$pkgver" "$bin_mtime" "$hdr_mtime" "$hdr_vers"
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
    local attempt stamp_before stamp_after build_dir
    for attempt in 1 2; do
        stamp_before="$(current_hypr_stamp)"
        if [[ -n "$want_stamp" && "$attempt" -eq 1 ]]; then
            stamp_before="$want_stamp"
        fi
        build_dir="$(mktemp -d "${TMPDIR:-/tmp}/clarity-wm-build.XXXXXX")"

        cp -r "$SRC_DIR"/. "$build_dir/"
        if make -C "$build_dir" clean >"$BUILD_LOG" 2>&1 \
            && make -C "$build_dir" all -j"$(nproc 2>/dev/null || echo 2)" >>"$BUILD_LOG" 2>&1; then
            stamp_after="$(current_hypr_stamp)"
            if [[ "$stamp_after" != "$stamp_before" ]]; then
                rm -rf -- "$build_dir"
                log_load "headers/binary changed during build (attempt $attempt); retrying"
                want_stamp="$stamp_after"
                continue
            fi
            install -Dm755 "$build_dir/clarity-wm.so" "$SO_PATH"
            printf '%s\n' "$stamp_after" > "$STAMP_PATH"
            rm -rf -- "$build_dir"
            return 0
        fi
        rm -rf -- "$build_dir"
        tail -n 25 "$BUILD_LOG" >&2 || true
        if [[ -n "${WAYLAND_DISPLAY:-}${DISPLAY:-}" ]] && command -v notify-send >/dev/null 2>&1; then
            notify-send -u critical -a "Clarity WM" \
                "clarity-wm rebuild failed" \
                "Hyprland API may have changed. Check $BUILD_LOG" >/dev/null 2>&1 || true
        fi
        return 1
    done
    log_load "headers/binary kept changing during rebuild; leaving stamp unwritten"
    return 1
}

try_load_plugin() {
    local load_out=""
    load_out="$(hyprctl plugin load "$SO_PATH" 2>&1 || true)"
    if hyprctl clarity ping 2>/dev/null | grep -q "clarity-wm"; then
        return 0
    fi
    log_load "plugin load failed for $SO_PATH: ${load_out:-no output}"
    printf '%s\n' "${load_out:-plugin load failed}" >&2
    return 1
}

if [[ "$WAIT_PKG" == "true" ]]; then
    wait_for_pkg_manager
fi

REBUILT=false
BUILD_RC=0
(
    flock -w 60 9 || exit 0

    want_stamp="$(current_hypr_stamp)"
    have_stamp=""
    if [[ -f "$STAMP_PATH" ]]; then
        have_stamp="$(cat "$STAMP_PATH" 2>/dev/null || true)"
    fi

    if [[ "$FORCE" == "true" || ! -f "$SO_PATH" || "$want_stamp" != "$have_stamp" ]]; then
        rebuild_plugin "$want_stamp" || exit 1
        exit 10
    fi
) 9>"$LOCK_FILE" || BUILD_RC=$?

if [[ "$BUILD_RC" -eq 10 ]]; then
    REBUILT=true
    BUILD_RC=0
fi

if [[ "$REBUILD_ONLY" == "true" ]]; then
    exit "$BUILD_RC"
fi

if [[ -n "${HYPRLAND_INSTANCE_SIGNATURE:-}" ]] && command -v hyprctl >/dev/null 2>&1 && [[ -f "$SO_PATH" ]]; then
    disk_id="$(disk_hypr_id)"
    run_id="$(running_hypr_id)"
    if [[ -n "$disk_id" && -n "$run_id" && "$disk_id" != "$run_id" ]]; then
        log_load "skip load: disk Hyprland ($disk_id) != running ($run_id)"
        if [[ "$REBUILT" == "true" && -n "${WAYLAND_DISPLAY:-}${DISPLAY:-}" ]] && command -v notify-send >/dev/null 2>&1; then
            notify-send -u normal -a "Clarity WM" \
                "Hyprland 已更新，clarity-wm 已就绪" \
                "已为新版本重新编译插件，注销并重新登录后生效。" >/dev/null 2>&1 || true
        fi
        exit 0
    fi
    if [[ "$RELOAD" == "true" || ( "$RELOAD_IF_REBUILT" == "true" && "$REBUILT" == "true" ) ]]; then
        if hyprctl plugin list 2>/dev/null | grep -q "clarity-wm"; then
            hyprctl plugin unload "$SO_PATH" >/dev/null 2>&1 || true
        fi
    fi
    if ! hyprctl clarity ping 2>/dev/null | grep -q "clarity-wm"; then
        if ! try_load_plugin; then
            # Self-heal if the existing .so was stale/mismatched despite matching stamp
            if [[ "$REBUILT" == "false" ]]; then
                log_load "attempting automatic force-rebuild after load failure"
                RETRY_RC=0
                (
                    flock -w 60 9 || exit 1
                    rebuild_plugin "$(current_hypr_stamp)" || exit 1
                ) 9>"$LOCK_FILE" || RETRY_RC=$?
                if [[ "$RETRY_RC" -eq 0 ]] && try_load_plugin; then
                    log_load "recovered after force-rebuild"
                    exit 0
                fi
            fi
            if [[ -n "${WAYLAND_DISPLAY:-}${DISPLAY:-}" ]] && command -v notify-send >/dev/null 2>&1; then
                notify-send -u critical -a "Clarity WM" \
                    "clarity-wm failed to load" \
                    "Maximize/minimize/snap disabled. Check $LOAD_LOG" >/dev/null 2>&1 || true
            fi
            exit 1
        fi
        if [[ "$REBUILT" == "true" && "$RELOAD_IF_REBUILT" == "true" && -n "${WAYLAND_DISPLAY:-}${DISPLAY:-}" ]] && command -v notify-send >/dev/null 2>&1; then
            notify-send -u normal -a "Clarity WM" \
                "clarity-wm 已自动接管并重载" \
                "已根据更新后的 Hyprland 环境完成重编与热加载。" >/dev/null 2>&1 || true
        fi
    fi
fi
