#!/bin/sh
# Toggle the touchpad and remember the state.
#
# Shared by the Fn+F8 bind in hyprland.lua and by the Clarity Settings panel.
# Hyprland has no readable per-device enabled flag, so the last state is kept
# in ${XDG_CACHE_HOME:-~/.cache}/hypr_touchpad_state and re-applied at startup
# (`--apply`), because a cold boot brings the pad up enabled.
#
# Device discovery is model-independent: a touchpad usually exposes two evdev
# nodes, "...-touchpad" (absolute) and "...-mouse" (relative pointer). Both
# must be disabled or the pointer keeps moving. Names come from
# `hyprctl devices -j`; sibling "-mouse" nodes are included only when actually
# present, and external USB mice without "touchpad" are left alone.

STATE_DIR="${XDG_CACHE_HOME:-$HOME/.cache}"
STATE="$STATE_DIR/hypr_touchpad_state"
MODE="${1:-toggle}"

command -v hyprctl >/dev/null 2>&1 || exit 0
command -v jq >/dev/null 2>&1 || exit 0

set_dev() {
    hyprctl eval "hl.device({name=$1,enabled=$2})" >/dev/null 2>&1 || true
}

collect_devices() {
    # Single jq pipeline: case-insensitive touchpad match, verified sibling
    # "-mouse" lookup (preserving actual device casing), dedup, and @json
    # quoting safe for Lua string literals.
    hyprctl devices -j 2>/dev/null | jq -r '
        [ .mice[]?.name | select(type == "string") ] as $all
        | ( $all | map({ key: ascii_downcase, value: . }) | from_entries ) as $by_lower
        | [
            $all[]
            | select(test("touchpad"; "i"))
            | .,
              (
                select(test("-touchpad$"; "i"))
                | sub("-touchpad$"; "-mouse"; "i")
                | ascii_downcase
                | $by_lower[.]
                | select(. != null)
              )
          ]
        | unique[]
        | @json
    ' 2>/dev/null || true
}

DEVICES="$(collect_devices)"
[ -z "$DEVICES" ] && exit 0

if [ "$MODE" = "--apply" ]; then
    # Only a saved "off" needs re-applying; boot already enables the pad.
    [ "$(cat "$STATE" 2>/dev/null)" = "off" ] || exit 0
    enabled=false
    announce=false
elif [ "$MODE" = "--on" ]; then
    enabled=true
    new_state=on
    message="Touchpad enabled"
    announce=true
elif [ "$MODE" = "--off" ]; then
    enabled=false
    new_state=off
    message="Touchpad disabled"
    announce=true
else
    if [ "$(cat "$STATE" 2>/dev/null)" = "off" ]; then
        enabled=true
        new_state=on
        message="Touchpad enabled"
    else
        enabled=false
        new_state=off
        message="Touchpad disabled"
    fi
    announce=true
fi

printf '%s\n' "$DEVICES" | while IFS= read -r dev_json; do
    [ -n "$dev_json" ] && set_dev "$dev_json" "$enabled"
done

if [ "$announce" = "true" ]; then
    mkdir -p "$STATE_DIR"
    printf '%s\n' "$new_state" > "$STATE"
    if command -v notify-send >/dev/null 2>&1; then
        notify-send -u low -i input-touchpad "Touchpad" "$message" || true
    fi
fi

exit 0
