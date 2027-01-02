#!/bin/sh
# refresh-cycle.sh — cycle the focused monitor through the refresh rates it
# offers at its current resolution (Fn+R / XF86RefreshRateToggle).
# Hyprland's Lua config removed `hyprctl keyword`, so the new mode is applied
# with `hyprctl eval "hl.monitor({...})"`, keeping position, scale, transform, and VRR.
command -v hyprctl >/dev/null 2>&1 || exit 0
command -v jq >/dev/null 2>&1 || exit 0

notify() { command -v notify-send >/dev/null 2>&1 && notify-send -u low -i video-display "Display" "$1"; }

info=$(hyprctl monitors -j 2>/dev/null | jq -c 'first(.[] | select(.focused == true)) // empty')
[ -n "$info" ] || exit 0

mon=$(printf '%s' "$info" | jq -r '.name // "" | explode | map(select(. >= 32 and . != 127)) | implode')
[ -n "$mon" ] || exit 0
mon_lua=$(printf '%s' "$info" | jq -r '.name // "" | explode | map(select(. >= 32 and . != 127)) | implode | @json')
w=$(printf '%s' "$info" | jq -r '.width')
h=$(printf '%s' "$info" | jq -r '.height')
x=$(printf '%s' "$info" | jq -r '.x')
y=$(printf '%s' "$info" | jq -r '.y')
scale=$(printf '%s' "$info" | jq -r '.scale')
transform=$(printf '%s' "$info" | jq -r '.transform // 0')
case "$transform" in
    [0-7]) ;;
    *) transform=0 ;;
esac
vrr=$(printf '%s' "$info" | jq -r '
    if (.vrr | type) == "boolean" then (if .vrr then "1" else "0" end)
    elif (.vrr | type) == "number" then (.vrr | floor | tostring)
    else "" end')
case "$vrr" in
    [0-3]) ;;
    *) vrr="" ;;
esac

# Prefer numeric VRR mode from monitors.lua so modes 2/3 are not downgraded to 1.
monitors_lua="${XDG_CONFIG_HOME:-$HOME/.config}/hypr/monitors.lua"
if [ -r "$monitors_lua" ] && command -v awk >/dev/null 2>&1; then
    lua_vrr=$(TARGET_MON="$mon" awk '
        function long_bracket_level(s, pos,    len, j, eqs) {
            len = length(s)
            if (substr(s, pos, 1) != "[") return -1
            j = pos + 1
            eqs = 0
            while (j <= len && substr(s, j, 1) == "=") {
                eqs++
                j++
            }
            if (j <= len && substr(s, j, 1) == "[") return eqs
            return -1
        }

        # Returns index of first char after matching ]=*], or 0 if unterminated.
        function skip_long_bracket(s, pos, level,    len, k, closer, start, idx) {
            len = length(s)
            closer = "]"
            for (k = 0; k < level; k++) closer = closer "="
            closer = closer "]"
            start = pos + level + 2
            if (start > len) return 0
            idx = index(substr(s, start), closer)
            if (idx == 0) return 0
            return start + idx + length(closer) - 1
        }

        # Returns index of first char after closing quote (or newline if unescaped), or len + 1 at EOF.
        function skip_short_string(s, pos, q,    len, i, ch, esc) {
            len = length(s)
            esc = 0
            for (i = pos + 1; i <= len; i++) {
                ch = substr(s, i, 1)
                if (esc) {
                    esc = 0
                } else if (ch == "\\") {
                    esc = 1
                } else if (ch == q) {
                    return i + 1
                } else if (ch == "\n") {
                    return i
                }
            }
            return len + 1
        }

        # Skips Lua comments and whitespace starting at pos; returns next index.
        function skip_ws_and_comments(s, pos,    len, ch, lvl, nextp) {
            len = length(s)
            while (pos <= len) {
                ch = substr(s, pos, 1)
                if (ch == " " || ch == "\t" || ch == "\r" || ch == "\n" || ch == "\f" || ch == "\v") {
                    pos++
                } else if (ch == "-" && substr(s, pos + 1, 1) == "-") {
                    lvl = long_bracket_level(s, pos + 2)
                    if (lvl >= 0) {
                        nextp = skip_long_bracket(s, pos + 2, lvl)
                        if (nextp == 0) return len + 1
                        pos = nextp
                    } else {
                        pos += 2
                        while (pos <= len && substr(s, pos, 1) != "\n") pos++
                    }
                } else {
                    break
                }
            }
            return pos
        }

        function parse_lua_str(s, pos, q,    i, len, ch, val, esc) {
            len = length(s)
            val = ""
            esc = 0
            for (i = pos + 1; i <= len; i++) {
                ch = substr(s, i, 1)
                if (esc) {
                    if (ch == "\\" || ch == q) val = val ch
                    else val = val "\\" ch
                    esc = 0
                } else if (ch == "\\") {
                    esc = 1
                } else if (ch == q) {
                    return i SUBSEP val
                } else {
                    val = val ch
                }
            }
            return 0 SUBSEP ""
        }

        function check_block(b,    i, len, ch, lvl, nextp, res, parts, endp, sval, clean, out_match, brace_depth, rest, seg, d) {
            len = length(b)
            clean = ""
            out_match = 0
            brace_depth = 0
            i = 1
            while (i <= len) {
                ch = substr(b, i, 1)
                if (ch == "-" && substr(b, i + 1, 1) == "-") {
                    lvl = long_bracket_level(b, i + 2)
                    if (lvl >= 0) {
                        nextp = skip_long_bracket(b, i + 2, lvl)
                        if (nextp == 0) return
                        i = nextp
                    } else {
                        i += 2
                        while (i <= len && substr(b, i, 1) != "\n") i++
                    }
                    if (brace_depth == 1) clean = clean " "
                } else if (ch == "\"" || ch == "\047") {
                    if (brace_depth == 1) {
                        res = parse_lua_str(b, i, ch)
                        split(res, parts, SUBSEP)
                        endp = parts[1] + 0
                        sval = parts[2]
                        if (endp == 0) return
                        if (clean ~ /(^|[^A-Za-z0-9_.])output[[:space:]]*=[[:space:]]*$/) {
                            out_match = (sval == target)
                        }
                        clean = clean ch ch
                        i = endp + 1
                    } else {
                        i = skip_short_string(b, i, ch)
                    }
                } else if (ch == "[" && (lvl = long_bracket_level(b, i)) >= 0) {
                    nextp = skip_long_bracket(b, i, lvl)
                    if (nextp == 0) return
                    if (brace_depth == 1) {
                        if (clean ~ /(^|[^A-Za-z0-9_.])output[[:space:]]*=[[:space:]]*$/) {
                            sval = substr(b, i + lvl + 2, nextp - (i + lvl + 2) - (lvl + 2))
                            if (substr(sval, 1, 2) == "\r\n") sval = substr(sval, 3)
                            else if (substr(sval, 1, 1) == "\n") sval = substr(sval, 2)
                            out_match = (sval == target)
                        }
                        clean = clean "\"\""
                    }
                    i = nextp
                } else if (ch == "{") {
                    brace_depth++
                    if (brace_depth == 1) {
                        clean = clean ch
                    } else {
                        clean = clean " "
                    }
                    i++
                } else if (ch == "}") {
                    if (brace_depth == 1) {
                        clean = clean ch
                    }
                    if (brace_depth > 0) {
                        brace_depth--
                    }
                    i++
                } else {
                    if (brace_depth == 1) {
                        clean = clean ch
                    }
                    i++
                }
            }
            if (!out_match) return
            rest = clean
            while (match(rest, /(^|[^A-Za-z0-9_.])vrr[[:space:]]*=[[:space:]]*[0-3]([^A-Za-z0-9_]|$)/)) {
                seg = substr(rest, RSTART, RLENGTH)
                sub(/^.*=[[:space:]]*/, "", seg)
                d = substr(seg, 1, 1)
                found_vrr = d
                rest = substr(rest, RSTART + RLENGTH)
            }
        }

        BEGIN {
            target = ENVIRON["TARGET_MON"]
            found_vrr = ""
            raw = ""
        }
        {
            raw = raw $0 "\n"
        }
        END {
            len = length(raw)
            i = 1
            while (i <= len) {
                ch = substr(raw, i, 1)
                if (ch == "-" && substr(raw, i + 1, 1) == "-") {
                    lvl = long_bracket_level(raw, i + 2)
                    if (lvl >= 0) {
                        nextp = skip_long_bracket(raw, i + 2, lvl)
                        if (nextp == 0) break
                        i = nextp
                    } else {
                        i += 2
                        while (i <= len && substr(raw, i, 1) != "\n") i++
                    }
                } else if (ch == "\"" || ch == "\047") {
                    i = skip_short_string(raw, i, ch)
                } else if (ch == "[" && (lvl = long_bracket_level(raw, i)) >= 0) {
                    nextp = skip_long_bracket(raw, i, lvl)
                    if (nextp == 0) break
                    i = nextp
                } else if (ch == "h" && substr(raw, i, 10) == "hl.monitor" &&
                           (i == 1 || substr(raw, i - 1, 1) !~ /[A-Za-z0-9_.]/) &&
                           substr(raw, i + 10, 1) !~ /[A-Za-z0-9_.]/) {
                    open_idx = skip_ws_and_comments(raw, i + 10)
                    if (open_idx <= len && substr(raw, open_idx, 1) == "(") {
                        depth = 1
                        j = open_idx + 1
                        while (j <= len && depth > 0) {
                            c = substr(raw, j, 1)
                            if (c == "-" && substr(raw, j + 1, 1) == "-") {
                                lvl = long_bracket_level(raw, j + 2)
                                if (lvl >= 0) {
                                    nextp = skip_long_bracket(raw, j + 2, lvl)
                                    if (nextp == 0) { j = len + 1; break }
                                    j = nextp
                                } else {
                                    j += 2
                                    while (j <= len && substr(raw, j, 1) != "\n") j++
                                }
                            } else if (c == "\"" || c == "\047") {
                                j = skip_short_string(raw, j, c)
                            } else if (c == "[" && (lvl = long_bracket_level(raw, j)) >= 0) {
                                nextp = skip_long_bracket(raw, j, lvl)
                                if (nextp == 0) { j = len + 1; break }
                                j = nextp
                            } else if (c == "(") {
                                depth++
                                j++
                            } else if (c == ")") {
                                depth--
                                j++
                            } else {
                                j++
                            }
                        }
                        if (depth == 0) {
                            block = substr(raw, open_idx + 1, j - open_idx - 2)
                            check_block(block)
                            i = j
                        } else {
                            break
                        }
                    } else {
                        i += 10
                    }
                } else {
                    i++
                }
            }
            if (found_vrr != "") print found_vrr
        }
    ' "$monitors_lua")
    case "$lua_vrr" in
        [0-3]) vrr="$lua_vrr" ;;
    esac
fi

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

lua_args="output=${mon_lua}, mode=\"${w}x${h}@${next}\", position=\"${x}x${y}\", scale=${scale}, transform=${transform}"
if [ -n "$vrr" ]; then
    lua_args="${lua_args}, vrr=${vrr}"
fi

if hyprctl eval "hl.monitor({${lua_args}})" >/dev/null 2>&1; then
    notify "Refresh rate: $(printf '%.0f' "$next") Hz"
fi
