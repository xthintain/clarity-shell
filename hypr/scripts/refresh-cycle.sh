#!/bin/sh
# refresh-cycle.sh — cycle the focused monitor through the refresh rates it
# offers at its current resolution (Fn+R / XF86RefreshRateToggle).
# Hyprland's Lua config removed `hyprctl keyword`, so the new mode is applied
# with `hyprctl eval "hl.monitor({...})"`, keeping position and scale.
command -v hyprctl >/dev/null 2>&1 || exit 0
command -v jq >/dev/null 2>&1 || exit 0

notify() { command -v notify-send >/dev/null 2>&1 && notify-send -u low -i video-display "Display" "$1"; }

info=$(hyprctl monitors -j 2>/dev/null | jq -c 'first(.[] | select(.focused == true)) // empty')
[ -n "$info" ] || exit 0

mon=$(printf '%s' "$info" | jq -r '.name')
w=$(printf '%s' "$info" | jq -r '.width')
h=$(printf '%s' "$info" | jq -r '.height')
x=$(printf '%s' "$info" | jq -r '.x')
y=$(printf '%s' "$info" | jq -r '.y')
scale=$(printf '%s' "$info" | jq -r '.scale')
cur=$(printf '%s' "$info" | jq -r '.refreshRate | round')

rates=$(printf '%s' "$info" | jq -r --arg res "${w}x${h}@" \
    '.availableModes[] | select(startswith($res)) | sub("^.*@"; "") | sub("Hz$"; "")' \
    | awk '{ r = int($1 + 0.5); if (!(r in seen)) { seen[r] = 1; print $1 } }' | sort -n)

count=$(printf '%s\n' "$rates" | grep -c .)
if [ "$count" -le 1 ]; then
    notify "${w}x${h} @ ${cur} Hz"
    exit 0
fi

next=$(printf '%s\n' "$rates" | awk -v c="$cur" '
    NR == 1 { first = $1 }
    found   { print $1; done = 1; exit }
    int($1 + 0.5) == c { found = 1 }
    END { if (!done) print first }')
[ -n "$next" ] || exit 0

# Lua string literals: monitor names are [A-Za-z0-9-] so plain quoting is safe.
if hyprctl eval "hl.monitor({output=\"$mon\", mode=\"${w}x${h}@${next}\", position=\"${x}x${y}\", scale=$scale})" >/dev/null 2>&1; then
    notify "Refresh rate: $(printf '%.0f' "$next") Hz"
fi
