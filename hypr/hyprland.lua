-- ============================================================================
-- Clarity Shell v4.3 — Hyprland Native Lua Config (Hyprland 0.57+)
-- Architecture: Floating-First Z-Order Stacking + Click-to-Focus + Native CSD (- □ ×) + macOS Keys
-- ============================================================================

-- Mac keyboard: keep "SUPER" (⌘). Standard PC keyboard: switch to "ALT" if desired.
local cmd      = "SUPER"
local home     = os.getenv("HOME") or ""
local terminal = "kitty"
local launcher = "vicinae toggle"
local files    = "thunar"

local function shell_quote(s)
    return "'" .. tostring(s):gsub("'", "'\\''") .. "'"
end

local tpScript = (home ~= "") and (home .. "/.config/hypr/scripts/touchpad-toggle.sh") or nil

-- --- Monitor ----------------------------------------------------------------
-- Keep native 1x scaling by default: "auto" picks 1.5x fractional scaling on
-- 15.6" 1080p laptops, shrinking logical space to 1280x720, enlarging the Dock,
-- and blurring XWayland/Electron apps.
hl.monitor({
    output = "",
    mode = "preferred",
    position = "auto",
    scale = 1,
})

-- --- Autostart (true exec-once semantics via hyprland.start; won't re-run on reload) ---
-- Run a single ordered init sequence so:
--   1. D-Bus and systemd --user receive the full Wayland + IM environment first,
--   2. hyprpm reload finishes before loading clarity-wm.so and before
--      quickshell syncs hyprbars theme colors,
--   3. hyprpaper, fcitx5, clipboard watchers, and touchpad state are started
--      before quickshell launches (and touchpad --apply runs exactly once).
hl.on("hyprland.start", function()
    local steps = {
        "dbus-update-activation-environment --systemd WAYLAND_DISPLAY XDG_CURRENT_DESKTOP XDG_SESSION_TYPE HYPRLAND_INSTANCE_SIGNATURE DISPLAY INPUT_METHOD XMODIFIERS QT_IM_MODULE GTK_IM_MODULE >/dev/null 2>&1 || true",
        "hyprpm reload -n >/dev/null 2>&1 || true",
    }
    if home ~= "" then
        steps[#steps + 1] = "hyprctl plugin load " .. shell_quote(home .. "/.local/lib/clarity-wm.so") .. " >/dev/null 2>&1 || true"
    end
    steps[#steps + 1] = "hyprpaper >/dev/null 2>&1 &"
    steps[#steps + 1] = "fcitx5 -d --replace >/dev/null 2>&1 &"
    steps[#steps + 1] = "wl-paste --type text --watch cliphist store >/dev/null 2>&1 &"
    steps[#steps + 1] = "systemctl --user start --no-block snipaste-clipboard.service >/dev/null 2>&1 || true"
    if tpScript then
        steps[#steps + 1] = "sh " .. shell_quote(tpScript) .. " --apply >/dev/null 2>&1 || true"
    end
    if home ~= "" then
        steps[#steps + 1] = "exec quickshell -p " .. shell_quote(home .. "/.config/quickshell/clarity-shell/shell.qml")
    end
    -- Join with newlines, NOT "; ": backgrounded lines end with "&", and "&;"
    -- is a POSIX sh syntax error that aborts the entire startup sequence.
    hl.exec_cmd("sh -c " .. shell_quote(table.concat(steps, "\n")))
end)

-- --- Environment ------------------------------------------------------------
-- fcitx5 input method. On Wayland the compositor reads these and propagates
-- them; XMODIFIERS is what XWayland apps use to find the input method.
-- NOTE: env changes only take effect on a full Hyprland restart, not reload.
hl.env("INPUT_METHOD", "fcitx5")
hl.env("XMODIFIERS", "@im=fcitx5")
hl.env("QT_IM_MODULE", "fcitx5")
hl.env("GTK_IM_MODULE", "fcitx5")
hl.env("XCURSOR_SIZE", "24")
hl.env("HYPRCURSOR_SIZE", "24")
hl.env("QT_QPA_PLATFORM", "wayland;xcb")
hl.env("GDK_BACKEND", "wayland,x11")
-- Run Electron/Chromium apps (VS Code, Antigravity, etc.) natively on Wayland
-- so CSD titlebar drag (xdg_toplevel.move) and crisp HiDPI text work; Hyprland's
-- XWayland backend does not implement _NET_WM_MOVERESIZE titlebar drags.
hl.env("ELECTRON_OZONE_PLATFORM_HINT", "auto")

-- --- Core Compositor Configuration ------------------------------------------
hl.config({
    general = {
        gaps_in = 6,
        gaps_out = 10,
        border_size = 1,
        ["col.active_border"] = { colors = { "rgba(5b9bf8b8)", "rgba(ffffff28)" }, angle = 45 },
        ["col.inactive_border"] = "rgba(ffffff14)",
        resize_on_border = true,
        extend_border_grab_area = 14,
        hover_icon_on_border = true,
        allow_tearing = false,
        layout = "dwindle",
        snap = {
            enabled = true,
            window_gap = 12,
            monitor_gap = 10,
            border_overlap = false,
        },
    },
    decoration = {
        rounding = 14,
        rounding_power = 3.0,
        active_opacity = 1.0,
        inactive_opacity = 1.0,
        dim_inactive = true,
        dim_strength = 0.06,
        shadow = {
            enabled = true,
            range = 36,
            render_power = 3,
            offset = { 0, 12 },
            color = "rgba(00000088)",
            color_inactive = "rgba(00000050)",
        },
        blur = {
            enabled = true,
            size = 6,
            passes = 2,
            new_optimizations = true,
            xray = true,
            vibrancy = 0.20,
            noise = 0.015,
            popups = false,
            popups_ignorealpha = 0.25,
        },
    },
    input = {
        kb_layout = "us",
        -- Click-to-focus: pointer hover/scroll follows the cursor, but
        -- keyboard focus only changes on explicit click or window switch so
        -- moving the mouse never steals typing input.
        follow_mouse = 2,
        mouse_refocus = false,
        float_switch_override_focus = 0,
        sensitivity = 0,
        touchpad = {
            natural_scroll = true,
            tap_to_click = true,
        },
    },
    -- Never teleport the pointer when a window is focused/activated (dock
    -- click, notification, app request). Taskbar/Dock clicks on Windows and
    -- macOS leave the pointer exactly where it is.
    cursor = {
        no_warps = true,
    },
    misc = {
        force_default_wallpaper = 0,
        disable_hyprland_logo = true,
        disable_splash_rendering = true,
        animate_mouse_windowdragging = true,
        animate_manual_resizes = true,
        -- Wayland activation (e.g. clicking a dock icon calls
        -- Toplevel.activate()) must focus the window without a focuswindow
        -- dispatch, because that dispatcher warps the pointer to the window
        -- centre. macOS/Windows taskbar clicks never move the pointer.
        focus_on_activate = true,
        -- Leave fullscreen/maximized handling to raise_active_window below:
        -- true fullscreen (2) is unset when another window activates, while
        -- background maximized windows (1) stay maximized under floating dialogs.
        on_focus_under_fullscreen = 0,
        mouse_move_focuses_monitor = false,
        mouse_move_enables_dpms = true,
        key_press_enables_dpms = true,
    },
})

-- --- Animations (Apple-style Spring + Smooth Ease) --------------------------
hl.curve("mac_spring", { type = "spring", mass = 1, stiffness = 85, damping = 14.4 })
hl.curve("mac_ease",   { type = "bezier", points = { { 0.16, 1.0 }, { 0.30, 1.0 } } })
hl.curve("mac_soft",   { type = "bezier", points = { { 0.25, 0.10 }, { 0.25, 1.0 } } })

-- Every leaf is declared explicitly: an undeclared leaf inherits `global`,
-- which is what made window drag/move feel steppy before.
hl.animation({ leaf = "global",        enabled = true, speed = 10.0, bezier = "mac_ease" })
hl.animation({ leaf = "windows",       enabled = true, speed = 4.5,  spring = "mac_spring", style = "popin 94%" })
hl.animation({ leaf = "windowsIn",     enabled = true, speed = 4.5,  spring = "mac_spring", style = "popin 94%" })
hl.animation({ leaf = "windowsOut",    enabled = true, speed = 3.5,  bezier = "mac_ease",   style = "popin 94%" })
hl.animation({ leaf = "windowsMove",   enabled = true, speed = 4.2,  spring = "mac_spring" })
hl.animation({ leaf = "border",        enabled = true, speed = 5.0,  bezier = "mac_ease" })
hl.animation({ leaf = "borderangle",   enabled = true, speed = 8.0,  bezier = "mac_ease" })
hl.animation({ leaf = "fade",          enabled = true, speed = 3.5,  bezier = "mac_ease" })
hl.animation({ leaf = "fadeIn",        enabled = true, speed = 3.5,  bezier = "mac_ease" })
hl.animation({ leaf = "fadeOut",       enabled = true, speed = 3.5,  bezier = "mac_ease" })
hl.animation({ leaf = "workspaces",    enabled = true, speed = 4.5,  bezier = "mac_ease",   style = "slidefade 18%" })
hl.animation({ leaf = "layers",        enabled = true, speed = 3.2,  spring = "mac_spring", style = "slide" })
hl.animation({ leaf = "layersIn",      enabled = true, speed = 3.2,  spring = "mac_spring", style = "slide" })
hl.animation({ leaf = "layersOut",     enabled = true, speed = 3.0,  bezier = "mac_ease",   style = "slide" })
hl.animation({ leaf = "fadeLayersIn",  enabled = true, speed = 3.0,  bezier = "mac_ease" })
hl.animation({ leaf = "fadeLayersOut", enabled = true, speed = 3.0,  bezier = "mac_ease" })
hl.animation({ leaf = "zoomFactor",    enabled = true, speed = 6.0,  bezier = "mac_ease" })

-- ============================================================================
-- Window & Layer Rules: Floating-First (macOS / Windows Z-Order Stacking)
-- IMPORTANT: Intentionally NO `suppress_event = "maximize"` so CSD □ works!
-- ============================================================================
-- 1. Global floating default size & centered placement (responsive to any monitor!)
--    Excludes IME candidate popups, Polkit agents, Snipaste, PiP, modals,
--    already-floating popups/dialogs, and empty-class XWayland windows so tiny
--    popups and dialogs are never stretched to 72% x 78%.
--    max_size reserves 72px vertically so floating windows never hide under the bottom Dock.
hl.window_rule({
    name = "clarity-floating-first",
    match = {
        class = "negative:^(fcitx|fcitx5|ibus-ui-gtk3|polkit-gnome-authentication-agent-1|org\\.kde\\.polkit-kde-authentication-agent-1|hyprpolkitagent|[Ss]nipaste|)$",
        title = "negative:^(Picture-in-Picture|Picture in picture)$",
        modal = false,
        float = false,
    },
    float = true,
    size = { "monitor_w * 0.72", "monitor_h * 0.78" },
    min_size = { 420, 300 },
    max_size = { "monitor_w - 24", "monitor_h - 72" },
    center = true,
    persistent_size = true,
})

-- Empty class/title XWayland popups (e.g. WeChat/Steam/Electron menus & tooltips):
-- preserve natural size, disable blur/shadow/animation, and never steal focus.
hl.window_rule({
    name = "clarity-xwayland-popup",
    match = {
        xwayland = true,
        class = "^$",
        title = "^$",
    },
    no_focus = true,
    no_blur = true,
    no_shadow = true,
    no_anim = true,
})

-- IME candidate popups (fcitx5 / ibus): preserve natural size & cursor anchor,
-- disable blur/shadow/rounding/animation/border, and never steal focus.
hl.window_rule({
    name = "clarity-ime-popup",
    match = { class = "^(fcitx|fcitx5|ibus-ui-gtk3)$" },
    float = true,
    no_blur = true,
    no_shadow = true,
    no_anim = true,
    no_focus = true,
    border_size = 0,
    rounding = 0,
})

-- 2. Terminals (kitty / ghostty / foot / Alacritty):
--    Fixes kitty always opening maximized by forcing fullscreen_state = "0 0",
--    disabling persistent_size, and assigning a crisp centered 54% x 58% default size.
hl.window_rule({
    name = "clarity-terminal-default",
    match = { class = "^(kitty|com\\.mitchellh\\.ghostty|foot|Alacritty)$" },
    float = true,
    size = { "monitor_w * 0.54", "monitor_h * 0.58" },
    center = true,
    fullscreen_state = "0 0",
    persistent_size = false,
    opacity = "0.88 override 0.84 override 1.0 override",
})

-- 3. Compact utility & dialog windows (Settings / Audio / Network / File pickers)
hl.window_rule({
    name = "clarity-utility-size",
    match = { class = "^(org\\.pulseaudio\\.pavucontrol|pavucontrol|nm-connection-editor|blueman-manager|xdg-desktop-portal-gtk)$" },
    float = true,
    size = { 760, 540 },
    center = true,
})

-- ============================================================================
-- Unified Z-Order Stacking (macOS / Windows raise-on-focus behavior)
-- In Hyprland, floating windows always render above tiled windows, and focusing
-- a floating window (e.g. via Dock or Cmd+Tab) does not raise it automatically.
-- Ensuring every normal window lives in the floating layer, clearing true
-- fullscreen occlusion from other windows on the same workspace, and calling
-- alter_zorder("top") on every activation keeps the active window reliably on top.
-- ============================================================================
local IGNORED_POPUP_CLASSES = {
    ["fcitx"] = true,
    ["fcitx5"] = true,
    ["ibus-ui-gtk3"] = true,
    ["polkit-gnome-authentication-agent-1"] = true,
    ["org.kde.polkit-kde-authentication-agent-1"] = true,
    ["hyprpolkitagent"] = true,
    ["snipaste"] = true,
    ["Snipaste"] = true,
}

local function is_ignored_popup(w)
    if not w then return true end
    local cls = w.class or ""
    if cls == "" then return true end
    return IGNORED_POPUP_CLASSES[cls] == true
end

local function ensure_window_floating(w)
    if is_ignored_popup(w) or w.floating or w.fullscreen ~= 0 then return end
    hl.dispatch(hl.dsp.window.float({ action = "enable", window = w }))
end

local function raise_active_window(w)
    if is_ignored_popup(w) then return end
    ensure_window_floating(w)
    local ws = w.workspace
    if ws and not ws.special then
        for _, other in ipairs(hl.get_windows()) do
            if other and other.address ~= w.address
               and other.workspace and other.workspace.id == ws.id
               and other.fullscreen == 2 then
                hl.dispatch(hl.dsp.window.fullscreen({ mode = "fullscreen", action = "unset", window = other }))
            end
        end
    end
    hl.dispatch(hl.dsp.window.alter_zorder({ mode = "top", window = w }))
end

hl.on("window.active", function(w)
    pcall(raise_active_window, w)
end)

-- Windows that entered fullscreen while tiled remain tiled on exit unless
-- re-normalized here.
hl.on("window.fullscreen", function(w)
    pcall(function()
        if w and w.fullscreen == 0 then
            ensure_window_floating(w)
        end
    end)
end)

-- Normalize any pre-existing tiled windows on config load/reload so no window
-- remains trapped beneath floating windows in Hyprland's tiled layer.
pcall(function()
    for _, w in ipairs(hl.get_windows()) do
        pcall(ensure_window_floating, w)
    end
    local active = hl.get_active_window()
    if active then
        pcall(raise_active_window, active)
    end
end)

-- ============================================================================
-- Window size memory (disk-backed, per app class)
-- The rules above only remember sizes for the running compositor: Hyprland's
-- built-in `persistent_size` is an in-memory map keyed by class+title, so it
-- is lost on logout and misses browsers (a title is one tab's name). This
-- keeps the last user-chosen size (and, when safe, position) per class in
-- ~/.local/state/clarity/window-sizes.tsv and re-applies it when the same app
-- opens again, including after a full Hyprland restart.
-- ============================================================================
local xdg_state       = os.getenv("XDG_STATE_HOME")
local size_state_base = (xdg_state and xdg_state ~= "") and xdg_state
    or ((home ~= "") and (home .. "/.local/state") or nil)
local size_state_dir  = size_state_base and (size_state_base .. "/clarity") or nil
local size_state_path = size_state_dir and (size_state_dir .. "/window-sizes.tsv") or nil
if size_state_dir then
    os.execute("mkdir -p " .. shell_quote(size_state_dir))
end

local SIZE_MEMORY_EXCLUDED_CLASSES = {
    ["kitty"] = true,
    ["com.mitchellh.ghostty"] = true,
    ["foot"] = true,
    ["Alacritty"] = true,
    ["pavucontrol"] = true,
    ["org.pulseaudio.pavucontrol"] = true,
    ["nm-connection-editor"] = true,
    ["blueman-manager"] = true,
    ["xdg-desktop-portal-gtk"] = true,
    ["polkit-gnome-authentication-agent-1"] = true,
    ["org.kde.polkit-kde-authentication-agent-1"] = true,
    ["hyprpolkitagent"] = true,
}

local function sanitize_tsv_field(s)
    if type(s) ~= "string" then return "" end
    return (s:gsub("[\t\r\n]", ""))
end

local function is_size_memory_excluded(w)
    if is_ignored_popup(w) then return true end
    if w.fullscreen ~= 0 or w.pinned then return true end
    local cls = sanitize_tsv_field(w.class)
    if cls == "" or SIZE_MEMORY_EXCLUDED_CLASSES[cls] then return true end
    local title = w.title or ""
    if title == "Picture-in-Picture" or title == "Picture in picture" then
        return true
    end
    return false
end

local function monitor_logical_size(mon)
    if not mon or not mon.width or not mon.height then return nil, nil end
    local scale = mon.scale
    if not scale or scale <= 0 then scale = 1 end
    local mw = math.floor(mon.width / scale)
    local mh = math.floor(mon.height / scale)
    local tr = mon.transform or 0
    if (tr % 2) == 1 then
        mw, mh = mh, mw
    end
    return mw, mh
end

local function size_memory_read()
    local entries = {}
    if not size_state_path then return entries end
    local f = io.open(size_state_path, "r")
    if not f then return entries end
    for line in f:lines() do
        local cls, w, h, x, y, mon = line:match("^([^\t]+)\t(%d+)\t(%d+)\t([^\t]*)\t([^\t]*)\t([^\t]*)$")
        if cls and cls ~= "" then
            entries[cls] = {
                w = tonumber(w), h = tonumber(h),
                x = (x ~= "" and tonumber(x)) or nil,
                y = (y ~= "" and tonumber(y)) or nil,
                mon = (mon ~= "" and mon) or nil,
            }
        end
    end
    f:close()
    return entries
end

local function size_memory_write(entries)
    if not size_state_path then return end
    local tmp_path = size_state_path .. ".tmp"
    local f = io.open(tmp_path, "w")
    if not f then return end
    for cls, e in pairs(entries) do
        local safe_cls = sanitize_tsv_field(cls)
        local safe_mon = sanitize_tsv_field(e.mon or "")
        if safe_cls ~= "" and e.w and e.h then
            f:write(string.format("%s\t%d\t%d\t%s\t%s\t%s\n", safe_cls, math.floor(e.w), math.floor(e.h),
                e.x and tostring(math.floor(e.x)) or "",
                e.y and tostring(math.floor(e.y)) or "",
                safe_mon))
        end
    end
    f:close()
    os.rename(tmp_path, size_state_path)
end

local size_memory = size_memory_read()

local function size_memory_capture(w, defer_write)
    if is_size_memory_excluded(w) or not w.floating then return false end
    local ws = w.workspace
    if ws and ws.special then return false end
    local cls = sanitize_tsv_field(w.class)
    if cls == "" then return false end
    local e = { w = w.size and w.size.x, h = w.size and w.size.y }
    local mon = w.monitor
    if mon then
        local mw, mh = monitor_logical_size(mon)
        -- Do not overwrite the user's normal floating geometry with a
        -- geometry-maximized workarea box.
        if mw and mh and e.w and e.h and e.w >= mw - 24 and e.h >= mh - 90 then
            return false
        end
        e.mon = sanitize_tsv_field(mon.name or "")
        if e.mon == "" then e.mon = nil end
        if w.at then
            e.x, e.y = w.at.x, w.at.y
        end
    end
    if e.w and e.h and e.w >= 120 and e.h >= 80 then
        local prev = size_memory[cls]
        if not prev or prev.w ~= e.w or prev.h ~= e.h
           or prev.x ~= e.x or prev.y ~= e.y or prev.mon ~= e.mon then
            size_memory[cls] = e
            if not defer_write then
                size_memory_write(size_memory)
            end
            return true
        end
    end
    return false
end

-- Capture on both paths: `close` sees a valid PHLWINDOW, `destroy` also
-- catches a client that crashes or is killed without closing gracefully.
hl.on("window.close",   function(w) pcall(size_memory_capture, w, false) end)
hl.on("window.destroy", function(w) pcall(size_memory_capture, w, false) end)

-- Logout does not go through a client close, and Hyprland's cleanup path
-- clears windows without emitting destroy, so snapshot open windows
-- periodically. Collect dirty state across all windows and perform at most
-- one atomic write per tick.
hl.timer(function()
    local dirty = false
    for _, w in ipairs(hl.get_windows()) do
        local ok, changed = pcall(size_memory_capture, w, true)
        if ok and changed then
            dirty = true
        end
    end
    if dirty then
        pcall(size_memory_write, size_memory)
    end
end, { timeout = 15000, type = "repeat" })

hl.on("window.open", function(w)
    pcall(function()
        if is_ignored_popup(w) then return end
        ensure_window_floating(w)
        if not is_size_memory_excluded(w) then
            local cls = sanitize_tsv_field(w.class)
            local e = (cls ~= "") and size_memory[cls] or nil
            if e then
                local mon = w.monitor
                if mon then
                    local mw, mh = monitor_logical_size(mon)
                    local ww, wh = e.w, e.h
                    if mw and mh then
                        if mw > 24 then ww = math.min(ww, mw - 24) end
                        if mh > 72 then wh = math.min(wh, mh - 72) end
                    end
                    hl.dispatch(hl.dsp.window.resize({ x = ww, y = wh, window = w }))
                    local ws = w.workspace
                    if e.x and e.y and e.mon and mon.name and e.mon == mon.name
                       and not (ws and ws.special) and mon.x and mon.y and mw and mh then
                        -- Only restore the saved origin on the same monitor within logical bounds.
                        if e.x >= mon.x - 40 and e.y >= mon.y - 40
                           and e.x <= mon.x + mw - 80
                           and e.y <= mon.y + mh - 80 then
                            hl.dispatch(hl.dsp.window.move({ x = e.x, y = e.y, window = w }))
                        end
                    end
                end
            end
        end
        hl.dispatch(hl.dsp.window.alter_zorder({ mode = "top", window = w }))
    end)
end)

hl.layer_rule({
    name = "clarity-shell-glass",
    match = { namespace = "clarity-.*" },
    blur = true,
    ignore_alpha = 0.25,
    xray = true,
})

hl.layer_rule({
    name = "clarity-launcher-glass",
    match = { namespace = "vicinae" },
    blur = true,
    ignore_alpha = 0.25,
})

-- Context menus and the tray overflow popup must be there instantly: no
-- slide-in, no resize animation. The shell maps them at their final geometry,
-- so the compositor's layer animation is the only thing left that slides.
hl.layer_rule({
    name = "clarity-menus-no-anim",
    match = { namespace = "^clarity-(tray-menu|tray-submenu|tray-popup|dock-menu)$" },
    no_anim = true,
})

-- Finder and Settings are windows, not menus: they must be on screen the
-- instant the shortcut fires. Without this the compositor's layersIn slide
-- plays for ~0.4s, which reads as input lag on ⌘, / ⌘E.
hl.layer_rule({
    name = "clarity-settings-drag",
    match = { namespace = "^clarity-settings-drag$" },
    blur = false,
    no_anim = true,
})

hl.layer_rule({
    name = "clarity-windows-no-anim",
    match = { namespace = "^clarity-(settings|finder|switcher)$" },
    no_anim = true,
})

-- The frozen screenshot overlay is opaque and full-screen: blurring what is
-- behind it is wasted GPU work on every damage event while dragging.
hl.layer_rule({
    name = "clarity-screenshot-clean",
    match = { namespace = "^clarity-screenshot$" },
    blur = false,
    no_anim = true,
})

-- ============================================================================
-- Window title bars (hyprbars)
-- Hyprland draws no server-side decorations, and kitty cannot draw its own
-- decorations here (Hyprland advertises xdg-decoration server-side, which
-- makes kitty skip CSD), so a kitty window had no surface to grab and could
-- only be moved with SUPER+drag. hyprbars (installed with hyprpm: update /
-- add hyprwm/hyprland-plugins / enable hyprbars) draws a real title bar.
-- It is opt-in: every class gets no_bar, kitty re-enables it, so GTK/Electron
-- apps keep their own CSD title bar instead of getting a second one.
-- ============================================================================
if hl.plugin and hl.plugin.hyprbars then
    pcall(function()
        hl.config({
            plugin = {
                hyprbars = {
                    bar_height = 24,
                    bar_blur = true,
                    bar_color = "rgba(141822d9)",
                    ["col.text"] = "rgba(e8eef7ff)",
                    bar_text_font = "Inter",
                    bar_text_size = 11,
                    bar_text_weight = "medium",
                    bar_text_align = "center",
                    bar_buttons_alignment = "left",
                    bar_padding = 10,
                    bar_button_padding = 6,
                    bar_part_of_window = true,
                    inactive_button_color = "rgba(8a8f98ff)",
                    on_double_click = "hyprctl clarity maximize",
                },
            },
        })

        -- Buttons are rendered in config order (left to right when the alignment
        -- is left): close, minimize, maximize — macOS traffic lights.
        hl.plugin.hyprbars.add_button({
            bg_color = "rgb(ff5f57)", fg_color = "rgb(4a0d0a)", size = 11, icon = "×",
            action = "hyprctl dispatch 'hl.dsp.window.close()'",
        })
        hl.plugin.hyprbars.add_button({
            bg_color = "rgb(febc2e)", fg_color = "rgb(4a3504)", size = 11, icon = "–",
            action = "sh -c 'cls=$(hyprctl activewindow -j 2>/dev/null | jq -r \".class // empty\" 2>/dev/null); hyprctl clarity minimize >/dev/null 2>&1; [ -n \"$cls\" ] && qs -c clarity-shell ipc call dock bounceClass \"$cls\" >/dev/null 2>&1 || true'",
        })
        hl.plugin.hyprbars.add_button({
            bg_color = "rgb(28c840)", fg_color = "rgb(064012)", size = 11, icon = "□",
            action = "hyprctl clarity maximize",
        })

        hl.window_rule({
            name = "hyprbars-optin",
            match = { class = ".*" },
            ["hyprbars:no_bar"] = 1,
        })
        hl.window_rule({
            name = "hyprbars-kitty-only",
            match = { class = "^(kitty)$" },
            ["hyprbars:no_bar"] = 0,
        })
    end)
end

-- ============================================================================
-- macOS Shortcut Suite
-- ============================================================================
-- SUPER+Space is the Clarity launcher (DesktopEntries); vicinae stays on
-- SUPER+SHIFT+Space as a fallback backend.
hl.bind(cmd .. " + Space", hl.dsp.exec_cmd("qs -c clarity-shell ipc call launcher toggle"), { description = "Clarity Spotlight launcher" })
hl.bind(cmd .. " + SHIFT + Space", hl.dsp.exec_cmd(launcher), { description = "Vicinae launcher (fallback)" })
hl.bind(cmd .. " + Return", hl.dsp.exec_cmd(terminal), { description = "Open Terminal" })
hl.bind(cmd .. " + E",      hl.dsp.exec_cmd("qs -c clarity-shell ipc call finder toggle"), { description = "Clarity Finder" })

-- ⌘ , : Clarity settings window (macOS System Settings placement).
hl.bind(cmd .. " + comma", hl.dsp.exec_cmd("qs -c clarity-shell ipc call settings toggle"), { description = "Clarity settings" })

-- ⌘ + N : Notification history center (Clarity Shell v4)
hl.bind(cmd .. " + N", hl.dsp.exec_cmd("qs -c clarity-shell ipc call nc toggle"), { description = "Notification history" })

-- ⌘ + Q : Graceful Close (matches CSD ×)
hl.bind(cmd .. " + Q", hl.dsp.window.close(), { description = "Close active window" })

-- ⌘ + M : Minimize active window in place via clarity-wm (CWindow::setHidden),
-- then bounce its Dock icon. Never moves the window to special:minimized.
hl.bind(cmd .. " + M", function()
    local win = hl.get_active_window()
    if not win then return end
    local cls = win.class or ""
    if hl.plugin and hl.plugin.clarity and hl.plugin.clarity.minimize then
        pcall(hl.plugin.clarity.minimize)
    else
        hl.dispatch(hl.dsp.exec_cmd("hyprctl clarity minimize"))
    end
    if cls ~= "" then
        hl.dispatch(hl.dsp.exec_cmd("qs -c clarity-shell ipc call dock bounceClass " .. shell_quote(cls)))
    end
end, { description = "Minimize active window to Dock" })

-- ⌘ + Shift + M : Restore last minimized window on the active workspace
hl.bind(cmd .. " + SHIFT + M", function()
    if hl.plugin and hl.plugin.clarity and hl.plugin.clarity.restore_last then
        pcall(hl.plugin.clarity.restore_last)
    else
        hl.dispatch(hl.dsp.exec_cmd("hyprctl clarity restore-last"))
    end
end, { description = "Restore last minimized window" })

-- ⌃ + ⌘ + F : Resizable geometry maximize keeping bottom Dock visible (matches CSD □)
hl.bind("CTRL + " .. cmd .. " + F", function()
    if hl.plugin and hl.plugin.clarity and hl.plugin.clarity.maximize then
        pcall(hl.plugin.clarity.maximize)
    else
        hl.dispatch(hl.dsp.exec_cmd("hyprctl clarity maximize"))
    end
end, { description = "Maximize window (resizable, keep Dock)" })

-- ⌃ + ⌘ + Shift + F : True Fullscreen
hl.bind("CTRL + " .. cmd .. " + SHIFT + F", hl.dsp.window.fullscreen({ mode = "fullscreen", action = "toggle" }), {
    description = "True Fullscreen",
})

-- ⌘ + Tab : Clarity window switcher (thumbnail grid over toplevels).
-- Hold ⌘ and tap Tab to advance; Return focuses; Esc cancels.
hl.bind(cmd .. " + Tab", hl.dsp.exec_cmd("qs -c clarity-shell ipc call switcher next"), {
    description = "Clarity window switcher (next)",
})
hl.bind(cmd .. " + SHIFT + Tab", hl.dsp.exec_cmd("qs -c clarity-shell ipc call switcher prev"), {
    description = "Clarity window switcher (prev)",
})

-- ⌃ + ← / → : macOS Spaces (workspaces on current monitor)
hl.bind("CTRL + Left",  hl.dsp.focus({ workspace = "m-1" }), { description = "Previous Space" })
hl.bind("CTRL + Right", hl.dsp.focus({ workspace = "m+1" }), { description = "Next Space" })

for i = 1, 4 do
    hl.bind(cmd .. " + " .. tostring(i), hl.dsp.focus({ workspace = tostring(i) }), {
        description = "Switch to Space " .. tostring(i),
    })
end

-- ⌘ + Shift + 3 / 4 : macOS Screenshots
hl.bind(cmd .. " + SHIFT + 3", hl.dsp.exec_cmd("grim - | wl-copy"), { description = "Full screenshot to clipboard" })
-- Region screenshots go through the Clarity overlay (frozen frame + drag +
-- size label) instead of bare slurp; SUPER+S inside the overlay saves a file.
hl.bind(cmd .. " + SHIFT + 4", hl.dsp.exec_cmd("qs -c clarity-shell ipc call screenshot start"), { description = "Region screenshot (Clarity overlay)" })

-- ⌘ + Shift + V : Clarity clipboard history panel
hl.bind(cmd .. " + SHIFT + V", hl.dsp.exec_cmd("qs -c clarity-shell ipc call clipboard toggle"), { description = "Clipboard history" })

-- ⌃ + ⌘ + Q : Lock Screen
hl.bind("CTRL + " .. cmd .. " + Q", hl.dsp.exec_cmd("qs -c clarity-shell ipc call lock lock"), { description = "Clarity lock screen" })
-- Fallback if the QML shell is not running: hyprlock still locks the session.
hl.bind("CTRL + " .. cmd .. " + SHIFT + Q", hl.dsp.exec_cmd("hyprlock --grace 2"), { description = "hyprlock (fallback lock screen)" })

-- Session: log out to SDDM. The Control Center's bottom "Log Out" button
-- uses the same IPC action, so the UI and the shortcut cannot drift apart.
hl.bind("CTRL + ALT + Delete", hl.dsp.exec_cmd("qs -c clarity-shell ipc call session logout"), { description = "Log out" })

-- Mouse Drag & Resize
hl.bind(cmd .. " + mouse:272", hl.dsp.window.drag(),   { mouse = true, description = "Move/drag window" })
hl.bind(cmd .. " + mouse:273", hl.dsp.window.resize(), { mouse = true, description = "Resize window" })

-- --- macOS In-App Editing Shortcuts (Terminal-Safe, preserves Ctrl+C) -------
hl.bind(cmd .. " + C", hl.dsp.send_shortcut({ mods = "CTRL",  key = "INSERT" }), { repeating = true })
hl.bind(cmd .. " + V", hl.dsp.send_shortcut({ mods = "SHIFT", key = "INSERT" }), { repeating = true })
hl.bind(cmd .. " + X", hl.dsp.send_shortcut({ mods = "CTRL",  key = "X" }),      { repeating = true })
hl.bind(cmd .. " + Z", hl.dsp.send_shortcut({ mods = "CTRL",  key = "Z" }),      { repeating = true })
hl.bind(cmd .. " + SHIFT + Z", hl.dsp.send_shortcut({ mods = "CTRL SHIFT", key = "Z" }), { repeating = true })
hl.bind(cmd .. " + A", hl.dsp.send_shortcut({ mods = "CTRL",  key = "A" }),      { repeating = true })
hl.bind(cmd .. " + S", hl.dsp.send_shortcut({ mods = "CTRL",  key = "S" }),      { repeating = true })
hl.bind(cmd .. " + F", hl.dsp.send_shortcut({ mods = "CTRL",  key = "F" }),      { repeating = true })
hl.bind(cmd .. " + T", hl.dsp.send_shortcut({ mods = "CTRL",  key = "T" }),      { repeating = true })
hl.bind(cmd .. " + W", hl.dsp.send_shortcut({ mods = "CTRL",  key = "W" }),      { repeating = true })

-- Media & Brightness Keys
hl.bind("XF86AudioRaiseVolume",  hl.dsp.exec_cmd("qs -c clarity-shell ipc call osd volumeUp"), { repeating = true, locked = true })
hl.bind("XF86AudioLowerVolume",  hl.dsp.exec_cmd("qs -c clarity-shell ipc call osd volumeDown"),        { repeating = true, locked = true })
hl.bind("XF86AudioMute",         hl.dsp.exec_cmd("qs -c clarity-shell ipc call osd mute"),         { locked = true })
hl.bind("XF86MonBrightnessUp",   hl.dsp.exec_cmd("qs -c clarity-shell ipc call osd brightnessUp"),                            { repeating = true, locked = true })
hl.bind("XF86MonBrightnessDown", hl.dsp.exec_cmd("qs -c clarity-shell ipc call osd brightnessDown"),                            { repeating = true, locked = true })

-- ============================================================================
-- Touchpad toggle (Fn+F8)
-- ideapad_laptop emits KEY_TOUCHPAD_TOGGLE, which xkb maps to
-- XF86TouchpadToggle; system/99-ideapad-keyboard.rules promotes the
-- "Ideapad extra buttons" device to ID_INPUT_KEYBOARD so the event reaches
-- the compositor at all.
--
-- A touchpad usually exposes two evdev nodes ("Touchpad" absolute + "Mouse"
-- relative pointer); disabling only the Touchpad node leaves the pointer
-- moving, so the script toggles both. It discovers the actual device names
-- from `hyprctl devices -j`, so it is not tied to one laptop model.
-- Hyprland has no readable per-device enabled flag, so the last state lives
-- in ${XDG_CACHE_HOME:-~/.cache}/hypr_touchpad_state and is re-applied once
-- during the ordered hyprland.start init sequence (a cold boot creates the
-- pad enabled while the file may still say "off").
-- ============================================================================
-- The toggle itself lives in a script so the Clarity Settings panel can run
-- exactly the same logic (Fn+F8 and the settings switch stay in sync).
if tpScript then
    hl.bind("XF86TouchpadToggle", hl.dsp.exec_cmd("sh " .. shell_quote(tpScript)), { locked = true })
end
