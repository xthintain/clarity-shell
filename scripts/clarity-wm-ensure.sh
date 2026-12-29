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
#   clarity-wm-ensure.sh --no-notify        # Suppress desktop notifications (also CLARITY_NO_NOTIFY=1)
set -euo pipefail

REBUILD_ONLY=false
WAIT_PKG=false
FORCE=false
RELOAD=false
RELOAD_IF_REBUILT=false
NO_NOTIFY=false
if [[ "${CLARITY_NO_NOTIFY:-0}" == "1" ]]; then
    NO_NOTIFY=true
fi
for arg in "$@"; do
    case "$arg" in
        --rebuild-only)      REBUILD_ONLY=true ;;
        --wait-pkg)          WAIT_PKG=true ;;
        --force)             FORCE=true ;;
        --reload)            RELOAD=true ;;
        --reload-if-rebuilt) RELOAD_IF_REBUILT=true ;;
        --no-notify)         NO_NOTIFY=true ;;
    esac
done

DATA_HOME="${XDG_DATA_HOME:-$HOME/.local/share}"
STATE_HOME="${XDG_STATE_HOME:-$HOME/.local/state}"
SRC_DIR="$DATA_HOME/clarity-wm/src"
LIB_DIR="$HOME/.local/lib"
SO_PATH="$LIB_DIR/clarity-wm.so"
SO_STAGED="$SO_PATH.new.$$"
SO_BAK="$SO_PATH.bak"
STAMP_PATH="$LIB_DIR/clarity-wm.stamp"
LOADED_SHA_PATH="$STATE_HOME/clarity/clarity-wm.loaded.sha256"
BUILD_LOG="$STATE_HOME/clarity/clarity-wm-build.log"
LOAD_LOG="$STATE_HOME/clarity/clarity-wm-load.log"
UID_NUM="$(id -u)"
if [[ -n "${XDG_RUNTIME_DIR:-}" ]]; then
    LOCK_FILE="${XDG_RUNTIME_DIR}/clarity-wm-build.lock"
    RELOAD_MARKER="${XDG_RUNTIME_DIR}/clarity-wm-reload.pending"
    RELOAD_STATE="${XDG_RUNTIME_DIR}/clarity-wm-reload.state.tsv"
else
    LOCK_FILE="/tmp/clarity-wm-build-${UID_NUM}.lock"
    RELOAD_MARKER="/tmp/clarity-wm-reload-${UID_NUM}.pending"
    RELOAD_STATE="/tmp/clarity-wm-reload-${UID_NUM}.state.tsv"
fi
VERSION_H="/usr/include/hyprland/src/version.h"
PLUGIN_API_H="/usr/include/hyprland/src/plugins/PluginAPI.hpp"

STATUS_EMITTED=false
RELOAD_MARKER_CREATED=false
REMOVE_RELOAD_STATE_ON_EXIT=false
ROLLBACK_OK=false
SHA_DIFF_RELOAD=false
BUILD_DIR=""
ALERT_SENT=false

log_load() {
    mkdir -p "$(dirname "$LOAD_LOG")"
    printf '[%s] %s\n' "$(date -Is 2>/dev/null || date)" "$*" >> "$LOAD_LOG"
}

emit_status() {
    local status="$1"
    if [[ "$STATUS_EMITTED" == "false" ]]; then
        STATUS_EMITTED=true
        printf 'CLARITY_WM_STATUS=%s\n' "$status"
    fi
}

notify_send_safe() {
    local urgency="$1" title="$2" body="$3"
    if [[ "$NO_NOTIFY" == "true" ]]; then
        return 0
    fi
    if [[ -n "${WAYLAND_DISPLAY:-}${DISPLAY:-}" ]] && command -v notify-send >/dev/null 2>&1; then
        notify-send -u "$urgency" -a "Clarity WM" "$title" "$body" >/dev/null 2>&1 9>&- || true
    fi
}

notify_failure_once() {
    local title="$1" body="$2"
    if [[ "$ALERT_SENT" == "false" ]]; then
        ALERT_SENT=true
        notify_send_safe critical "$title" "$body"
    fi
}

create_reload_marker() {
    mkdir -p "$(dirname "$RELOAD_MARKER")"
    local tmp_marker="${RELOAD_MARKER}.tmp.$$"
    printf '%s %s\n' "$(date +%s)" "$$" > "$tmp_marker"
    mv -f -- "$tmp_marker" "$RELOAD_MARKER"
    RELOAD_MARKER_CREATED=true
}

remove_reload_marker() {
    if [[ "$RELOAD_MARKER_CREATED" == "true" ]]; then
        rm -f -- "$RELOAD_MARKER"
        RELOAD_MARKER_CREATED=false
    fi
}

cleanup_on_exit() {
    if [[ -n "${BUILD_DIR:-}" ]]; then
        rm -rf -- "$BUILD_DIR"
        BUILD_DIR=""
    fi
    rm -f -- "$SO_STAGED"
    if [[ "$REMOVE_RELOAD_STATE_ON_EXIT" == "true" || "$RELOAD_MARKER_CREATED" == "true" ]]; then
        rm -f -- "$RELOAD_STATE"
    fi
    remove_reload_marker
}

on_signal() {
    exit "$1"
}
trap 'on_signal 143' TERM
trap 'on_signal 130' INT
trap cleanup_on_exit EXIT

pkg_manager_busy() {
    if command -v pgrep >/dev/null 2>&1; then
        if pgrep -x 'dnf|dnf5|rpm|pacman|yay|paru|apt|apt-get|dpkg|rpm-ostree|zypper' >/dev/null 2>&1; then
            return 0
        fi
        if pgrep -f '[p]ython[^ ]* (/usr/bin/)?(dnf|dnf-3)( |$)' >/dev/null 2>&1; then
            return 0
        fi
    fi
    if [[ -e /var/lib/pacman/db.lck ]]; then
        return 0
    fi
    return 1
}

wait_for_pkg_manager() {
    local waited=0 max_wait=180
    while (( waited < max_wait )); do
        if pkg_manager_busy; then
            sleep 2
            waited=$((waited + 2))
            continue
        fi
        # Short settle pause so companion -devel packages finish unpacking
        # if a path unit fired right between two RPMs.
        sleep 2
        if pkg_manager_busy; then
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
        json="$(hyprctl version -j 2>/dev/null 9>&- || true)"
        if [[ -n "$json" ]]; then
            extract_json_id "$json"
        fi
    fi
}

current_hypr_stamp() {
    # Always prefer the on-disk Hyprland binary and headers (what g++ compiles
    # against), not hyprctl version (which reflects an older running session
    # mid-upgrade). Include version.h, PluginAPI.hpp, and companion library
    # pkg-config versions so an independent -devel update cannot masquerade as
    # up to date.
    local id="" pkgver="" bin_mtime="" hypr_bin="" hdr_mtime="missing" api_mtime="missing" hdr_vers="" dep_vers=""
    id="$(disk_hypr_id)"
    if [[ -z "$id" ]]; then
        id="$(running_hypr_id)"
    fi
    if command -v pkg-config >/dev/null 2>&1; then
        pkgver="$(pkg-config --modversion hyprland 2>/dev/null || true)"
        local dep dv
        for dep in aquamarine hyprutils hyprgraphics hyprcursor hyprlang; do
            dv="$(pkg-config --modversion "$dep" 2>/dev/null || true)"
            [[ -n "$dep_vers" ]] && dep_vers+=","
            dep_vers+="${dep}=${dv:-missing}"
        done
    fi
    hypr_bin="$(command -v Hyprland 2>/dev/null || echo /usr/bin/Hyprland)"
    if [[ -x "$hypr_bin" ]]; then
        bin_mtime="$(stat -c '%Y:%s' "$hypr_bin" 2>/dev/null || true)"
    fi
    if [[ -r "$VERSION_H" ]]; then
        hdr_mtime="$(stat -c '%Y:%s' "$VERSION_H" 2>/dev/null || echo missing)"
        hdr_vers="aq=$(extract_header_ver AQUAMARINE_VERSION),hu=$(extract_header_ver HYPRUTILS_VERSION),hg=$(extract_header_ver HYPRGRAPHICS_VERSION),hc=$(extract_header_ver HYPRCURSOR_VERSION),hlg=$(extract_header_ver HYPRLANG_VERSION)"
    fi
    if [[ -r "$PLUGIN_API_H" ]]; then
        api_mtime="$(stat -c '%Y:%s' "$PLUGIN_API_H" 2>/dev/null || echo missing)"
    fi
    printf '%s|%s|%s|%s|%s|%s|%s\n' "$id" "$pkgver" "$bin_mtime" "$hdr_mtime" "$api_mtime" "$hdr_vers" "$dep_vers"
}

STAGED_STAMP=""
rebuild_plugin() {
    local want_stamp="$1"
    STAGED_STAMP=""
    if [[ ! -f "$SRC_DIR/Makefile" ]]; then
        log_load "rebuild aborted: missing Makefile in $SRC_DIR"
        return 1
    fi
    if ! command -v g++ >/dev/null 2>&1 || ! command -v make >/dev/null 2>&1; then
        log_load "rebuild aborted: g++ or make missing"
        return 1
    fi
    if ! pkg-config --exists hyprland 2>/dev/null; then
        log_load "rebuild aborted: pkg-config cannot find hyprland"
        return 1
    fi

    mkdir -p "$LIB_DIR" "$(dirname "$BUILD_LOG")"
    local attempt stamp_before stamp_after

    for attempt in 1 2; do
        if [[ "$attempt" -eq 1 && -n "$want_stamp" ]]; then
            stamp_before="$want_stamp"
        else
            stamp_before="$(current_hypr_stamp)"
        fi
        BUILD_DIR="$(mktemp -d "${TMPDIR:-/tmp}/clarity-wm-build.XXXXXX")"

        cp -r "$SRC_DIR"/. "$BUILD_DIR/"
        if make -C "$BUILD_DIR" clean >"$BUILD_LOG" 2>&1 9>&- \
            && make -C "$BUILD_DIR" all -j"$(nproc 2>/dev/null || echo 2)" >>"$BUILD_LOG" 2>&1 9>&-; then
            stamp_after="$(current_hypr_stamp)"
            if [[ "$stamp_after" != "$stamp_before" ]]; then
                rm -rf -- "$BUILD_DIR"
                BUILD_DIR=""
                if [[ "$attempt" -eq 1 ]]; then
                    log_load "headers/binary changed during build (attempt 1); retrying"
                else
                    log_load "headers/binary race persisted during build (attempt 2); aborting without stamping"
                fi
                want_stamp="$stamp_after"
                continue
            fi
            rm -f -- "$SO_STAGED"
            install -Dm755 "$BUILD_DIR/clarity-wm.so" "$SO_STAGED"
            STAGED_STAMP="$stamp_after"
            rm -rf -- "$BUILD_DIR"
            BUILD_DIR=""
            return 0
        fi
        rm -rf -- "$BUILD_DIR"
        BUILD_DIR=""
        tail -n 25 "$BUILD_LOG" >&2 || true
        log_load "rebuild failed on attempt $attempt; see $BUILD_LOG"
        notify_failure_once \
            "clarity-wm rebuild failed" \
            "Hyprland API may have changed. Check $BUILD_LOG"
        return 1
    done
    log_load "headers/binary kept changing during rebuild; leaving stamp unwritten"
    notify_failure_once \
        "clarity-wm rebuild failed" \
        "Hyprland headers/binary changed repeatedly during build. Check $BUILD_LOG"
    return 1
}

commit_staged_so() {
    if [[ -f "$SO_STAGED" ]]; then
        mkdir -p "$LIB_DIR"
        if [[ "$SHA_DIFF_RELOAD" == "false" && -f "$SO_PATH" && ! -f "$SO_BAK" ]]; then
            cp -f -- "$SO_PATH" "$SO_BAK"
        fi
        mv -f -- "$SO_STAGED" "$SO_PATH"
        chmod 755 "$SO_PATH"
        if [[ -n "$STAGED_STAMP" ]]; then
            printf '%s\n' "$STAGED_STAMP" > "$STAMP_PATH"
        fi
    fi
}

so_sha256() {
    local target="$1"
    if command -v sha256sum >/dev/null 2>&1 && [[ -f "$target" ]]; then
        sha256sum "$target" | awk '{print $1}'
    fi
}

write_loaded_sha() {
    local h=""
    h="$(so_sha256 "$SO_PATH" || true)"
    if [[ -n "$h" ]]; then
        mkdir -p "$(dirname "$LOADED_SHA_PATH")"
        printf '%s\n' "$h" > "$LOADED_SHA_PATH"
    fi
}

loaded_sha_differs() {
    [[ -f "$LOADED_SHA_PATH" ]] || return 1
    local target="$SO_PATH"
    [[ -f "$SO_STAGED" ]] && target="$SO_STAGED"
    local cur="" prev=""
    cur="$(so_sha256 "$target" || true)"
    prev="$(cat "$LOADED_SHA_PATH" 2>/dev/null || true)"
    [[ -n "$cur" && -n "$prev" && "$cur" != "$prev" ]]
}

plugin_is_loaded() {
    hyprctl plugin list 2>/dev/null 9>&- | grep -q "clarity-wm"
}

plugin_pings() {
    hyprctl clarity ping 2>/dev/null 9>&- | grep -q "clarity-wm"
}

unload_plugin_checked() {
    create_reload_marker
    local unload_out=""
    unload_out="$(hyprctl plugin unload "$SO_PATH" 2>&1 9>&- || true)"
    if plugin_is_loaded; then
        log_load "plugin unload failed for $SO_PATH: ${unload_out:-still listed}"
        printf '%s\n' "${unload_out:-plugin unload failed}" >&2
        return 1
    fi
    return 0
}

try_load_plugin() {
    local load_out=""
    load_out="$(hyprctl plugin load "$SO_PATH" 2>&1 9>&- || true)"
    if plugin_pings; then
        return 0
    fi
    log_load "plugin load failed for $SO_PATH: ${load_out:-no output}"
    printf '%s\n' "${load_out:-plugin load failed}" >&2
    return 1
}

rollback_on_load_failure() {
    ROLLBACK_OK=false
    if [[ -f "$SO_BAK" ]]; then
        log_load "rolling back $SO_PATH from $SO_BAK"
        mv -f -- "$SO_BAK" "$SO_PATH"
        if [[ "$REBUILT" == "true" || "$RETRY_REBUILT" == "true" ]]; then
            if [[ -n "$SAVED_PREV_STAMP" ]]; then
                printf '%s\n' "$SAVED_PREV_STAMP" > "$STAMP_PATH"
            else
                rm -f -- "$STAMP_PATH"
            fi
        fi
        if try_load_plugin; then
            log_load "rollback load succeeded for restored $SO_PATH"
            write_loaded_sha
            ROLLBACK_OK=true
        else
            log_load "rollback load also failed for $SO_PATH"
        fi
    fi
    remove_reload_marker
}

if [[ "$WAIT_PKG" == "true" ]]; then
    wait_for_pkg_manager
fi

mkdir -p "$(dirname "$LOAD_LOG")" "$(dirname "$LOCK_FILE")"
if ! exec 9>"$LOCK_FILE"; then
    log_load "failed to open lock file $LOCK_FILE"
    emit_status "failed"
    exit 1
fi
if ! flock -w 60 9; then
    log_load "lock timeout waiting for $LOCK_FILE"
    emit_status "lock-timeout"
    exit 75
fi

# Clear any leftover backup from a previous interrupted run before proceeding.
rm -f -- "$SO_BAK"

want_stamp="$(current_hypr_stamp)"
have_stamp=""
if [[ -f "$STAMP_PATH" ]]; then
    have_stamp="$(cat "$STAMP_PATH" 2>/dev/null || true)"
fi
SAVED_PREV_STAMP="$have_stamp"

REBUILT=false
RETRY_REBUILT=false
if [[ "$FORCE" == "true" || ! -f "$SO_PATH" || "$want_stamp" != "$have_stamp" ]]; then
    BUILD_RC=0
    rebuild_plugin "$want_stamp" || BUILD_RC=$?
    if [[ "$BUILD_RC" -ne 0 ]]; then
        rm -f -- "$SO_STAGED"
        emit_status "failed"
        exit "$BUILD_RC"
    fi
    REBUILT=true
fi

if [[ "$REBUILD_ONLY" == "true" ]]; then
    if [[ "$REBUILT" == "true" ]]; then
        commit_staged_so
        rm -f -- "$SO_BAK"
    fi
    emit_status "skipped"
    exit 0
fi

HYPR_SOCK="${XDG_RUNTIME_DIR:-/tmp}/hypr/${HYPRLAND_INSTANCE_SIGNATURE:-}/.socket.sock"
if [[ -z "${HYPRLAND_INSTANCE_SIGNATURE:-}" || ! -S "$HYPR_SOCK" ]] \
    || ! command -v hyprctl >/dev/null 2>&1 \
    || [[ ! -f "$SO_PATH" && ! -f "$SO_STAGED" ]]; then
    if [[ "$REBUILT" == "true" ]]; then
        commit_staged_so
        rm -f -- "$SO_BAK"
    fi
    emit_status "skipped"
    exit 0
fi

disk_id="$(disk_hypr_id)"
run_id="$(running_hypr_id)"
if [[ -n "$disk_id" && -n "$run_id" && "$disk_id" != "$run_id" ]]; then
    if [[ "$REBUILT" == "true" ]]; then
        commit_staged_so
        rm -f -- "$SO_BAK"
    fi
    log_load "skip load: disk Hyprland ($disk_id) != running ($run_id)"
    if [[ "$REBUILT" == "true" ]]; then
        notify_send_safe normal \
            "Hyprland 已更新，clarity-wm 已就绪" \
            "已为新版本重新编译插件，注销并重新登录后生效。"
    fi
    emit_status "relogin-required"
    exit 0
fi

NEED_RELOAD=false
SHA_DIFF_RELOAD=false
if [[ "$RELOAD" == "true" ]]; then
    NEED_RELOAD=true
elif [[ "$RELOAD_IF_REBUILT" == "true" ]]; then
    if [[ "$REBUILT" == "true" ]]; then
        NEED_RELOAD=true
    elif loaded_sha_differs; then
        NEED_RELOAD=true
        SHA_DIFF_RELOAD=true
    fi
fi

DID_UNLOAD=false
if [[ "$NEED_RELOAD" == "true" ]] && plugin_is_loaded; then
    if ! unload_plugin_checked; then
        remove_reload_marker
        rm -f -- "$SO_STAGED"
        notify_failure_once \
            "clarity-wm failed to unload" \
            "Could not unload existing plugin. Check $LOAD_LOG"
        emit_status "failed"
        exit 1
    fi
    DID_UNLOAD=true
fi

if [[ "$REBUILT" == "true" ]]; then
    commit_staged_so
fi

if [[ "$NEED_RELOAD" == "false" ]] && plugin_pings; then
    rm -f -- "$SO_BAK"
    if [[ "$REBUILT" == "true" ]]; then
        log_load "rebuilt $SO_PATH on disk while older plugin remains loaded; not updating $LOADED_SHA_PATH"
        emit_status "skipped"
        exit 0
    fi
    if [[ ! -f "$LOADED_SHA_PATH" ]]; then
        write_loaded_sha
    fi
    emit_status "up-to-date"
    exit 0
fi

if [[ "$REBUILT" == "false" && "$SHA_DIFF_RELOAD" == "false" && -f "$SO_PATH" && ! -f "$SO_BAK" ]]; then
    cp -f -- "$SO_PATH" "$SO_BAK"
fi

if ! try_load_plugin; then
    # Self-heal if the existing .so was stale/mismatched despite matching stamp
    if [[ "$REBUILT" == "false" ]]; then
        log_load "attempting automatic force-rebuild after load failure"
        if rebuild_plugin "$(current_hypr_stamp)"; then
            RETRY_REBUILT=true
            commit_staged_so
            if try_load_plugin; then
                log_load "recovered after force-rebuild"
                rm -f -- "$SO_BAK"
                remove_reload_marker
                write_loaded_sha
                if [[ "$RELOAD_IF_REBUILT" == "true" ]]; then
                    notify_send_safe normal \
                        "clarity-wm 已自动接管并重载" \
                        "已根据更新后的 Hyprland 环境完成重编与热加载。"
                fi
                emit_status "reloaded"
                exit 0
            fi
        fi
    fi
    rollback_on_load_failure
    if [[ "$ROLLBACK_OK" == "true" ]]; then
        notify_failure_once \
            "clarity-wm load failed (rolled back)" \
            "New build failed to load; previous plugin restored. Check $LOAD_LOG"
    else
        REMOVE_RELOAD_STATE_ON_EXIT=true
        notify_failure_once \
            "clarity-wm failed to load" \
            "Maximize/minimize/snap disabled. Check $LOAD_LOG"
    fi
    emit_status "failed"
    exit 1
fi

rm -f -- "$SO_BAK"
remove_reload_marker
write_loaded_sha
if [[ ( "$REBUILT" == "true" || "$RETRY_REBUILT" == "true" || "$SHA_DIFF_RELOAD" == "true" ) && "$RELOAD_IF_REBUILT" == "true" ]]; then
    notify_send_safe normal \
        "clarity-wm 已自动接管并重载" \
        "已根据更新后的 Hyprland 环境完成重编与热加载。"
fi
emit_status "reloaded"
exit 0
