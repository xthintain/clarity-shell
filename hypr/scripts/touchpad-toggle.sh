#!/bin/sh
# Toggle the touchpad and remember the state.
#
# Shared by the Fn+F8 bind in hyprland.lua and by the Clarity Settings panel.
# Hyprland has no readable per-device enabled flag, so the last state is kept
# in ${XDG_CACHE_HOME:-~/.cache}/hypr_touchpad_state and re-applied at config
# load (`--apply`), because a cold boot brings the pad up enabled.
#
# Device discovery is model-independent: a touchpad usually exposes two evdev
# nodes, "...-touchpad" (absolute) and "...-mouse" (relative pointer). Both
# must be disabled or the pointer keeps moving. Names come from
# `hyprctl devices -j`; external USB mice do not contain "touchpad" and are
# left alone.

STATE="${XDG_CACHE_HOME:-$HOME/.cache}/hypr_touchpad_state"
MODE="${1:-toggle}"

command -v hyprctl >/dev/null 2>&1 || exit 0
command -v jq >/dev/null 2>&1 || exit 0

set_dev() {
    hyprctl eval "hl.device({name=\"$1\",enabled=$2})" >/dev/null 2>&1 || true
}

collect_devices() {
    hyprctl devices -j 2>/dev/null \
        | jq -r '.mice[]?.name' \
        | grep -i 'touchpad' || true

    # Pair every "-touchpad" node with its "-mouse" sibling. Done in awk so
    # names containing spaces stay intact.
    hyprctl devices -j 2>/dev/null \
        | jq -r '.mice[]?.name' \
        | grep -i -- '-touchpad$' \
        | sed 's/-touchpad$/-mouse/' || true
}

DEVICES="$(collect_devices)"
[ -z "$DEVICES" ] && exit 0

if [ "$MODE" = "--apply" ]; then
    # Only a saved "off" needs re-applying; boot already enables the pad.
    [ "$(cat "$STATE" 2>/dev/null)" = "off" ] || exit 0
    enabled=false
    announce=false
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

printf '%s\n' "$DEVICES" | while IFS= read -r dev; do
    [ -n "$dev" ] && set_dev "$dev" "$enabled"
done

if [ "$announce" = "true" ]; then
    printf '%s\n' "$new_state" > "$STATE"
    if command -v notify-send >/dev/null 2>&1; then
        notify-send -u low -i input-touchpad "Touchpad" "$message" || true
    fi
fi

exit 0
