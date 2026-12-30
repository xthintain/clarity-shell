-- ============================================================================
-- Clarity Shell v4.3 — Hyprland Native Lua Config (Hyprland 0.57+)
-- Architecture: Floating-First Z-Order Stacking + Click-to-Focus + Native CSD (- □ ×) + macOS Keys
-- ============================================================================

-- Mac keyboard: keep "SUPER" (⌘). Standard PC keyboard: switch to "ALT" if desired.
local cmd      = "SUPER"
local home     = os.getenv("HOME") or ""
local terminal = (home ~= "") and (home .. "/.local/bin/clarity-term") or "clarity-term"
local monitor  = (home ~= "") and (home .. "/.local/bin/clarity-monitor") or "clarity-monitor"
local launcher = "vicinae toggle"
local files    = (home ~= "") and (home .. "/.local/bin/clarity-files") or "clarity-files"
local settings = (home ~= "") and (home .. "/.local/bin/clarity-settings") or "clarity-settings"

local function shell_quote(s)
    return "'" .. tostring(s):gsub("'", "'\\''") .. "'"
end

local function safe_call(label, fn, ...)
    local ok, err = pcall(fn, ...)
    if not ok then
        print(string.format("[clarity-hypr] %s failed: %s", label, tostring(err)))
    end
    return ok
end

local function load_dropin(name)
    if home == "" then return end
    local path = home .. "/.config/hypr/" .. name
    local f = io.open(path, "r")
    if not f then return end
    f:close()
    safe_call("dropin:" .. name, dofile, path)
end

local tpScript = (home ~= "") and (home .. "/.config/hypr/scripts/touchpad-toggle.sh") or nil
local refreshScript = (home ~= "") and (home .. "/.config/hypr/scripts/refresh-cycle.sh") or nil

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
-- Fast parallel cold-boot sequence:
--   1. Export Wayland + IM env to D-Bus/systemd --user immediately (~20ms),
--   2. Start hyprpaper and non-blocking background daemons/plugins in parallel
--      so hyprpm / clarity-wm-ensure / touchpad-toggle never delay the shell,
--   3. Launch quickshell IMMEDIATELY with CLARITY_LOCK_ON_START=1 whenever the
--      per-boot tmpfs marker ($XDG_RUNTIME_DIR/clarity-boot-unlocked) is absent,
--      engaging the Clarity LockScreen as a boot login gate on frame 1.
hl.on("hyprland.start", function()
    local bg = {
        "gsettings set org.gnome.desktop.wm.preferences button-layout 'appmenu:minimize,maximize,close' >/dev/null 2>&1 || true",
    }
    if home ~= "" then
        local state_dir = shell_quote(home .. "/.local/state/clarity")
        local load_log = shell_quote(home .. "/.local/state/clarity/clarity-wm-load.log")
        local ensure_bin = shell_quote(home .. "/.local/bin/clarity-wm-ensure.sh")
        local plugin_so = shell_quote(home .. "/.local/lib/clarity-wm.so")
        bg[#bg + 1] = "mkdir -p " .. state_dir .. " >/dev/null 2>&1 || true"
        bg[#bg + 1] = "if [ -f " .. load_log .. " ]; then "
            .. "_log_sz=$(wc -c <" .. load_log .. " 2>/dev/null || echo 0); "
            .. "if [ \"${_log_sz:-0}\" -gt 262144 ]; then "
            .. "tail -c 131072 " .. load_log .. " >" .. load_log .. ".tmp 2>/dev/null && mv -f " .. load_log .. ".tmp " .. load_log .. " || rm -f " .. load_log .. ".tmp 2>/dev/null || true; "
            .. "fi; fi"
        bg[#bg + 1] = "printf '%s [hyprland.start] clarity-wm bootstrap\\n' \"$(date -Is 2>/dev/null || date)\" >>" .. load_log .. " 2>/dev/null || true"
        bg[#bg + 1] = "if [ -x " .. ensure_bin .. " ]; then "
            .. ensure_bin .. " --wait-pkg 2>&1 | while IFS= read -r _line || [ -n \"$_line\" ]; do printf '%s %s\\n' \"$(date -Is 2>/dev/null || date)\" \"$_line\"; done >>" .. load_log
            .. " || true; else "
            .. "hyprctl plugin load " .. plugin_so .. " 2>&1 | while IFS= read -r _line || [ -n \"$_line\" ]; do printf '%s %s\\n' \"$(date -Is 2>/dev/null || date)\" \"$_line\"; done >>" .. load_log
            .. " || true; fi"
    end
    bg[#bg + 1] = "(if command -v hyprpm >/dev/null 2>&1 && hyprpm list 2>/dev/null | grep -q 'enabled:.*true'; then hyprpm reload -n >/dev/null 2>&1 || true; fi) &"
    bg[#bg + 1] = "fcitx5 -d --replace >/dev/null 2>&1 &"
    bg[#bg + 1] = "wl-paste --type text --watch cliphist store >/dev/null 2>&1 &"
    bg[#bg + 1] = "systemctl --user start --no-block snipaste-clipboard.service >/dev/null 2>&1 || true"
    -- Polkit authentication agent (pkexec, Flatpak system installs, NM secrets).
    bg[#bg + 1] = "systemctl --user start --no-block hyprpolkitagent.service >/dev/null 2>&1 || true"
    if tpScript then
        bg[#bg + 1] = "sh " .. shell_quote(tpScript) .. " --apply >/dev/null 2>&1 || true"
    end

    local steps = {
        "dbus-update-activation-environment --systemd WAYLAND_DISPLAY XDG_CURRENT_DESKTOP XDG_SESSION_TYPE HYPRLAND_INSTANCE_SIGNATURE DISPLAY INPUT_METHOD XMODIFIERS QT_IM_MODULE QT_IM_MODULES ELECTRON_OZONE_PLATFORM_HINT PATH >/dev/null 2>&1 || true",
        -- Drop a GTK_IM_MODULE left in the user manager by older Clarity builds.
        "systemctl --user unset-environment GTK_IM_MODULE >/dev/null 2>&1 || true",
        "systemctl --user import-environment WAYLAND_DISPLAY XDG_CURRENT_DESKTOP XDG_SESSION_TYPE HYPRLAND_INSTANCE_SIGNATURE DISPLAY PATH >/dev/null 2>&1 || true",
        -- Bring graphical-session.target up *before* anything talks to D-Bus:
        -- xdg-desktop-portal is Requisite=graphical-session.target, so if
        -- Quickshell (Qt) activates the portal first, that start fails and
        -- apps launched in the first second get no portal. Resetting first
        -- clears any stale target left behind after a compositor crash.
        "systemctl --user stop clarity-session.target >/dev/null 2>&1 || true",
        "timeout 5 systemctl --user start clarity-session.target >/dev/null 2>&1 || true",
        "hyprpaper >/dev/null 2>&1 &",
        "(\n" .. table.concat(bg, "\n") .. "\n) >/dev/null 2>&1 &",
    }
    if home ~= "" then
        steps[#steps + 1] = "CLARITY_BOOT_MARKER=\"${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/clarity-boot-unlocked\""
        steps[#steps + 1] = "if [ ! -f \"$CLARITY_BOOT_MARKER\" ]; then export CLARITY_LOCK_ON_START=1; fi"
        steps[#steps + 1] = "exec quickshell -p " .. shell_quote(home .. "/.config/quickshell/clarity-shell/shell.qml")
    end
    -- Join with newlines, NOT "; ": backgrounded lines end with "&", and "&;"
    -- is a POSIX sh syntax error that aborts the entire startup sequence.
    hl.exec_cmd("sh -c " .. shell_quote(table.concat(steps, "\n")))
end)

-- --- Environment ------------------------------------------------------------
-- fcitx5 input method, per the fcitx5 Wayland guide for Hyprland:
--   * GTK_IM_MODULE is deliberately NOT set: native Wayland GTK3/GTK4 apps use
--     text-input-v3 (setting it forces the legacy IM module, breaks candidate
--     placement and triggers fcitx5's Wayland diagnose warning). XWayland GTK
--     apps fall back to XIM through XMODIFIERS.
--   * Qt >= 6.7 tries the Wayland protocol first, then the fcitx plugin;
--     QT_IM_MODULE stays for Qt5 apps.
--   * XMODIFIERS is what XWayland apps (WeChat, Steam...) use.
-- NOTE: env changes only take effect on a full Hyprland restart, not reload.
hl.env("INPUT_METHOD", "fcitx")
hl.env("XMODIFIERS", "@im=fcitx")
hl.env("QT_IM_MODULE", "fcitx")
hl.env("QT_IM_MODULES", "wayland;fcitx;ibus")
hl.env("XCURSOR_THEME", "Adwaita")
hl.env("XCURSOR_SIZE", "24")
hl.env("HYPRCURSOR_SIZE", "24")
hl.env("QT_QPA_PLATFORM", "wayland;xcb")
hl.env("GDK_BACKEND", "wayland,x11,*")
-- Run Electron/Chromium apps (VS Code, Antigravity, etc.) natively on Wayland
-- so CSD titlebar drag (xdg_toplevel.move) and crisp HiDPI text work; Hyprland's
-- XWayland backend does not implement _NET_WM_MOVERESIZE titlebar drags.
hl.env("ELECTRON_OZONE_PLATFORM_HINT", "auto")

-- --- Core Compositor Configuration ------------------------------------------
-- Guarded with pcall so a renamed option in a future Hyprland release logs a
-- message instead of aborting the script before keybinds are registered.
safe_call("hl.config", hl.config, {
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
            -- Keep xray off on regular windows to avoid Hyprland 0.57 stencil/blur
            -- flicker on floating windows with titlebar decorations (layer-shell
            -- glass panels still opt into xray via clarity-shell-glass below).
            xray = false,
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
    -- Use software-composited cursors (`no_hardware_cursors = 1`) so Intel
    -- i915/xe DRM hardware cursor planes cannot vanish after DPMS wake or idle
    -- modesets (where clicks keep working but the arrow disappears until a
    -- layer-shell menu re-commits a cursor surface).
    cursor = {
        no_warps = true,
        no_hardware_cursors = 1,
        inactive_timeout = 0,
        hide_on_key_press = false,
        hide_on_touch = false,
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
        allow_session_lock_restore = true,
    },
    render = {
        -- Auto direct scanout for fullscreen games/video to bypass full GPU
        -- compositing while keeping regular desktop windows composited.
        direct_scanout = 2,
    },
})

-- --- Animations (Apple-style Spring + Smooth Ease) --------------------------
safe_call("animations", function()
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
-- Use clean opaque `slide` (not `slidefade`): `slidefade` temporarily lowers
-- every window's alpha < 1.0 during the transition, triggering full-screen
-- multi-pass Kawase blur on all windows simultaneously when blur.xray = false.
hl.animation({ leaf = "workspaces",    enabled = true, speed = 3.2,  bezier = "mac_ease",   style = "slide" })
hl.animation({ leaf = "layers",        enabled = true, speed = 3.2,  spring = "mac_spring", style = "slide" })
hl.animation({ leaf = "layersIn",      enabled = true, speed = 3.2,  spring = "mac_spring", style = "slide" })
hl.animation({ leaf = "layersOut",     enabled = true, speed = 3.0,  bezier = "mac_ease",   style = "slide" })
hl.animation({ leaf = "fadeLayersIn",  enabled = true, speed = 3.0,  bezier = "mac_ease" })
hl.animation({ leaf = "fadeLayersOut", enabled = true, speed = 3.0,  bezier = "mac_ease" })
hl.animation({ leaf = "zoomFactor",    enabled = true, speed = 6.0,  bezier = "mac_ease" })
end)

local function safe_window_rule(spec)
    safe_call("window_rule:" .. tostring(spec.name or "?"), hl.window_rule, spec)
end

local function safe_layer_rule(spec)
    safe_call("layer_rule:" .. tostring(spec.name or "?"), hl.layer_rule, spec)
end

-- ============================================================================
-- Window & Layer Rules: Floating-First (macOS / Windows Z-Order Stacking)
-- IMPORTANT: Intentionally NO `suppress_event = "maximize"` so CSD □ works!
-- ============================================================================
-- 1. Global floating default size & centered placement (responsive to any monitor!)
--    Excludes IME candidate popups, Polkit agents, Snipaste, PiP, modals,
--    already-floating popups/dialogs, and empty-class XWayland windows so tiny
--    popups and dialogs are never stretched to 72% x 78%.
--    max_size reserves 72px vertically so floating windows never hide under the bottom Dock.
safe_window_rule({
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
    -- Disabled so Hyprland's naive (initialClass, initialTitle) size memory
    -- never fights clarity-wm GeomMemory or leaks login/dialog sizes into main windows.
    persistent_size = false,
})

-- Wayland apps that omit xdg_toplevel.set_app_id (empty class, non-empty title)
-- must still float so they are not trapped beneath floating windows in the tiled layer.
safe_window_rule({
    name = "clarity-floating-empty-class",
    match = {
        class = "^$",
        title = "negative:^(|Picture-in-Picture|Picture in picture)$",
        xwayland = false,
        modal = false,
        float = false,
    },
    float = true,
    size = { "monitor_w * 0.72", "monitor_h * 0.78" },
    min_size = { 420, 300 },
    max_size = { "monitor_w - 24", "monitor_h - 72" },
    center = true,
    persistent_size = false,
})

-- XWayland apps that omit WM_CLASS (empty class, non-empty title — e.g.
-- WeChatAppEx mini programs) must float instead of tiling in dwindle, while
-- preserving their natural requested size and leaving anonymous empty-title
-- popups (clarity-xwayland-popup) untouched.
safe_window_rule({
    name = "clarity-floating-empty-class-xwayland",
    match = {
        class = "^$",
        title = "negative:^(|Picture-in-Picture|Picture in picture)$",
        xwayland = true,
        modal = false,
        float = false,
    },
    float = true,
    max_size = { "monitor_w - 24", "monitor_h - 72" },
    center = true,
    persistent_size = false,
})

-- Empty class/title XWayland popups (e.g. WeChat/Steam/Electron menus & tooltips):
-- preserve natural size, disable blur/shadow/animation, and never steal focus.
safe_window_rule({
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
safe_window_rule({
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

-- Opaque Electron/Chromium CSD apps draw transparent shadow padding when
-- unmaximized; disable compositor blur behind them so no grey blurred outer
-- shell shows outside the window frame.
safe_window_rule({
    name = "clarity-csd-no-blur",
    match = {
        class = "^(antigravity-app|google-chrome|chromium|chromium-browser|brave-browser|microsoft-edge|[Cc]ode|winc)$",
    },
    no_blur = true,
})

-- 2. Dedicated Clarity Terminal (native GTK4+VTE4 Wayland CSD — zero flicker)
safe_window_rule({
    name = "clarity-term-default",
    match = { class = "^io\\.clarity\\.Terminal$" },
    float = true,
    size = { "monitor_w * 0.56", "monitor_h * 0.60" },
    center = true,
    fullscreen_state = "0 0",
    persistent_size = false,
})

-- 2a. Clarity Task Manager & Resource Monitor (native GTK4+Adw Wayland CSD)
safe_window_rule({
    name = "clarity-monitor-default",
    match = { class = "^io\\.clarity\\.Monitor$" },
    float = true,
    size = { "monitor_w * 0.64", "monitor_h * 0.70" },
    center = true,
    fullscreen_state = "0 0",
    persistent_size = false,
})

-- 2b. Clarity Files (native GTK4+Adw Wayland CSD file manager)
safe_window_rule({
    name = "clarity-files-default",
    match = { class = "^io\\.clarity\\.Files$" },
    float = true,
    size = { "monitor_w * 0.68", "monitor_h * 0.74" },
    center = true,
    fullscreen_state = "0 0",
    persistent_size = false,
})

-- 2c. Clarity Network (native GTK4+Adw Wayland CSD network connection manager)
safe_window_rule({
    name = "clarity-network-default",
    match = { class = "^io\\.clarity\\.Network$" },
    float = true,
    size = { "monitor_w * 0.60", "monitor_h * 0.68" },
    center = true,
    fullscreen_state = "0 0",
    persistent_size = false,
})

-- 2d. Clarity Settings (native GTK4+Adw Wayland CSD system settings)
safe_window_rule({
    name = "clarity-settings-default",
    match = { class = "^io\\.clarity\\.Settings$" },
    float = true,
    size = { "monitor_w * 0.62", "monitor_h * 0.72" },
    center = true,
    fullscreen_state = "0 0",
    persistent_size = false,
})

-- 2b. Legacy/external terminals (kitty / ghostty / foot / Alacritty):
--    Fixes kitty always opening maximized by forcing fullscreen_state = "0 0",
--    disabling persistent_size, and assigning a crisp centered 54% x 58% default size.
safe_window_rule({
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
safe_window_rule({
    name = "clarity-utility-size",
    match = { class = "^(org\\.pulseaudio\\.pavucontrol|pavucontrol|nm-connection-editor|blueman-manager|xdg-desktop-portal-gtk)$" },
    float = true,
    size = { 760, 540 },
    center = true,
})

-- ============================================================================
-- Native WM Engine (plugins/clarity-wm -> ~/.local/lib/clarity-wm.so)
-- Floating-first Z-order raising, workspace isolation, hide-in-place minimize,
-- resizable geometry maximize, native titlebars (kitty/foot/Alacritty/ghostty),
-- Aero Snap edge tiling with preview, XWayland _NET_WM_MOVERESIZE dragging, and
-- disk-backed window geometry memory are all handled natively in clarity-wm.so.
-- ============================================================================

safe_layer_rule({
    name = "clarity-shell-glass",
    match = { namespace = "clarity-.*" },
    blur = true,
    ignore_alpha = 0.25,
    xray = true,
})

safe_layer_rule({
    name = "clarity-launcher-glass",
    match = { namespace = "vicinae" },
    blur = true,
    ignore_alpha = 0.25,
})

-- Centred popovers (Spotlight launcher, clipboard history) must not use the
-- global edge `slide`: it drags them ~400px down from the top screen edge.
-- Pop in place from 92% instead, like macOS Spotlight.
safe_layer_rule({
    name = "clarity-centered-popin",
    match = { namespace = "^clarity-(launcher|clipboard)$" },
    animation = "popin 92%",
})

-- Context menus and the tray overflow popup must be there instantly: no
-- slide-in, no resize animation. The shell maps them at their final geometry,
-- so the compositor's layer animation is the only thing left that slides.
safe_layer_rule({
    name = "clarity-menus-no-anim",
    match = { namespace = "^clarity-(tray-menu|tray-submenu|tray-popup|dock-menu|dock-preview)$" },
    no_anim = true,
    blur = false,
})

-- Full source-size Aero Peek preview when hovering a DockPreview card:
-- instant appear/disappear with zero blur overhead.
safe_layer_rule({
    name = "clarity-dock-peek",
    match = { namespace = "^clarity-dock-peek$" },
    blur = false,
    no_anim = true,
})

-- The window switcher must be on screen the instant the shortcut fires.
-- (Finder / Settings are native xdg-toplevel apps and use window animations.)
safe_layer_rule({
    name = "clarity-windows-no-anim",
    match = { namespace = "^clarity-switcher$" },
    no_anim = true,
})

-- The frozen screenshot overlay is opaque and full-screen: blurring what is
-- behind it is wasted GPU work on every damage event while dragging.
safe_layer_rule({
    name = "clarity-screenshot-clean",
    match = { namespace = "^clarity-screenshot$" },
    blur = false,
    no_anim = true,
})

-- ============================================================================
-- macOS Shortcut Suite (with user override layer: ~/.config/hypr/clarity-keybinds.lua)
-- ============================================================================
local _kb_overrides = {}
local _kb_custom = {}
if home ~= "" then
    local _kb_ok, _kb_data = pcall(dofile, home .. "/.config/hypr/clarity-keybinds.lua")
    if _kb_ok and type(_kb_data) == "table" then
        if type(_kb_data.overrides) == "table" then _kb_overrides = _kb_data.overrides end
        if type(_kb_data.custom) == "table" then _kb_custom = _kb_data.custom end
    end
end

local function bind_entry(id, default_combo, action, opts)
    local ov = _kb_overrides[id]
    if type(ov) == "table" then
        if ov.enabled == false then
            return
        end
        if type(ov.combo) == "string" and ov.combo ~= "" then
            default_combo = ov.combo
        end
    end
    safe_call("bind:" .. tostring(id), hl.bind, default_combo, action, opts)
end

-- SUPER+Space is the Clarity launcher (DesktopEntries); vicinae stays on
-- SUPER+SHIFT+Space as a fallback backend.
bind_entry("launcher",          cmd .. " + Space",         hl.dsp.exec_cmd("qs -c clarity-shell ipc call launcher toggle"), { description = "Clarity Spotlight launcher" })
bind_entry("launcher_fallback", cmd .. " + SHIFT + Space", hl.dsp.exec_cmd(launcher), { description = "Vicinae launcher (fallback)" })
bind_entry("terminal",          cmd .. " + Return",        hl.dsp.exec_cmd(terminal), { description = "Open Terminal" })
bind_entry("task_manager_ctrl", "CTRL + SHIFT + Escape",   hl.dsp.exec_cmd(monitor),  { description = "Clarity Task Manager" })
bind_entry("task_manager",      cmd .. " + Escape",        hl.dsp.exec_cmd(monitor),  { description = "Clarity Task Manager" })
bind_entry("files",             cmd .. " + E",             hl.dsp.exec_cmd(files),    { description = "Clarity Files" })

-- ⌘ , : Clarity settings native independent window (macOS System Settings shortcut).
bind_entry("settings", cmd .. " + comma", hl.dsp.exec_cmd(settings), { description = "Clarity Settings" })

-- ⌘ + N : Notification history center (Clarity Shell v4)
bind_entry("notifications", cmd .. " + N", hl.dsp.exec_cmd("qs -c clarity-shell ipc call nc toggle"), { description = "Notification history" })

-- ⌘ + Q : Graceful Close — dismiss open Clarity Shell panel/overlay first
-- (Settings, Finder, Launcher, Clipboard, Control Center, etc.), otherwise
-- close the active application window (matches CSD ×).
bind_entry("close_window", cmd .. " + Q", hl.dsp.exec_cmd(
    "sh -c 'res=$(qs -c clarity-shell ipc call core closeActiveOverlay 2>/dev/null); "
    .. "case \"$res\" in closed|locked) exit 0 ;; esac; "
    .. "hyprctl dispatch \"hl.dsp.window.close()\"'"
), { description = "Close active Clarity panel or window" })

-- ⌘ + M : Minimize active window in place via clarity-wm (CWindow::setHidden),
-- then bounce its Dock icon. Never moves the window to special:minimized.
bind_entry("minimize", cmd .. " + M", function()
    local win = hl.get_active_window()
    if not win then return end
    local cls = win.class or ""
    local ok, did = false, false
    if hl.plugin and hl.plugin.clarity and hl.plugin.clarity.minimize then
        ok, did = pcall(hl.plugin.clarity.minimize)
    end
    if ok then
        if did and cls ~= "" then
            hl.dispatch(hl.dsp.exec_cmd("qs -c clarity-shell ipc call dock bounceClass " .. shell_quote(cls)))
        end
    else
        local cmd_str = "hyprctl clarity minimize"
        if cls ~= "" then
            cmd_str = "sh -c " .. shell_quote(
                "res=$(hyprctl clarity minimize 2>/dev/null) && [ \"$res\" = \"ok\" ] && qs -c clarity-shell ipc call dock bounceClass "
                .. shell_quote(cls) .. " >/dev/null 2>&1 || true"
            )
        end
        hl.dispatch(hl.dsp.exec_cmd(cmd_str))
    end
end, { description = "Minimize active window to Dock" })

-- ⌘ + Shift + M : Restore last minimized window on the active workspace
bind_entry("restore_minimized", cmd .. " + SHIFT + M", function()
    local ok = false
    if hl.plugin and hl.plugin.clarity and hl.plugin.clarity.restore_last then
        ok = pcall(hl.plugin.clarity.restore_last)
    end
    if not ok then
        hl.dispatch(hl.dsp.exec_cmd("hyprctl clarity restore-last"))
    end
end, { description = "Restore last minimized window" })

-- ⌃ + ⌘ + F : Resizable geometry maximize keeping bottom Dock visible (matches CSD □)
bind_entry("maximize", "CTRL + " .. cmd .. " + F", function()
    local ok = false
    if hl.plugin and hl.plugin.clarity and hl.plugin.clarity.maximize then
        ok = pcall(hl.plugin.clarity.maximize)
    end
    if not ok then
        hl.dispatch(hl.dsp.exec_cmd("hyprctl clarity maximize"))
    end
end, { description = "Maximize window (resizable, keep Dock)" })

-- ⌃ + ⌘ + Shift + F : True Fullscreen
bind_entry("fullscreen", "CTRL + " .. cmd .. " + SHIFT + F", hl.dsp.window.fullscreen({ mode = "fullscreen", action = "toggle" }), {
    description = "True Fullscreen",
})

-- ⌘ + Arrow : Windows-style Aero Snap state machine (left/right split,
-- quarter snap on left/right + up/down, maximize on up, restore/minimize on down)
local function bind_snap_step(id, key, fn_name, dir, desc)
    bind_entry(id, cmd .. " + " .. key, function()
        local ok = false
        if hl.plugin and hl.plugin.clarity and hl.plugin.clarity[fn_name] then
            ok = pcall(hl.plugin.clarity[fn_name])
        end
        if not ok then
            hl.dispatch(hl.dsp.exec_cmd("hyprctl clarity snap step " .. dir))
        end
    end, { description = desc })
end
bind_snap_step("snap_left",  "Left",  "snap_left",  "left",  "Snap window left / restore from right")
bind_snap_step("snap_right", "Right", "snap_right", "right", "Snap window right / restore from left")
bind_snap_step("snap_up",    "Up",    "snap_up",    "up",    "Maximize or quarter-snap up")
bind_snap_step("snap_down",  "Down",  "snap_down",  "down",  "Quarter-snap down, restore, or minimize")

-- ⌘ + Option + Arrow : Direct Aero Snap (left / right / maximize / restore)
-- Note: clarity-wm exposes step functions as Lua APIs; direct snap uses
-- `hyprctl clarity snap <zone>` as fallback until dedicated Lua bindings exist.
local function bind_snap_direct(id, key, zone, desc)
    bind_entry(id, cmd .. " + ALT + " .. key, function()
        local ok = false
        if hl.plugin and hl.plugin.clarity and hl.plugin.clarity["snap_direct_" .. zone] then
            ok = pcall(hl.plugin.clarity["snap_direct_" .. zone])
        end
        if not ok then
            hl.dispatch(hl.dsp.exec_cmd("hyprctl clarity snap " .. zone))
        end
    end, { description = desc })
end
bind_snap_direct("snap_direct_left",  "Left",  "left",    "Snap window left half")
bind_snap_direct("snap_direct_right", "Right", "right",   "Snap window right half")
bind_snap_direct("snap_direct_up",    "Up",    "top",     "Snap window maximized")
bind_snap_direct("snap_direct_down",  "Down",  "restore", "Restore snapped window")

-- ⌘ + Tab : Clarity window switcher (thumbnail grid over toplevels).
-- Hold ⌘ and tap Tab to advance; Return focuses; Esc cancels.
bind_entry("switcher_next", cmd .. " + Tab", hl.dsp.exec_cmd("qs -c clarity-shell ipc call switcher next"), {
    description = "Clarity window switcher (next)",
})
bind_entry("switcher_prev", cmd .. " + SHIFT + Tab", hl.dsp.exec_cmd("qs -c clarity-shell ipc call switcher prev"), {
    description = "Clarity window switcher (prev)",
})

-- ⌃ + ← / → : macOS Spaces (workspaces on current monitor)
bind_entry("space_prev", "CTRL + Left",  hl.dsp.focus({ workspace = "m-1" }), { description = "Previous Space" })
bind_entry("space_next", "CTRL + Right", hl.dsp.focus({ workspace = "m+1" }), { description = "Next Space" })

for i = 1, 4 do
    bind_entry("space_" .. tostring(i), cmd .. " + " .. tostring(i), hl.dsp.focus({ workspace = tostring(i) }), {
        description = "Switch to Space " .. tostring(i),
    })
end

-- ⌘ + Shift + 3 / 4 : macOS Screenshots
bind_entry("screenshot_full",   cmd .. " + SHIFT + 3", hl.dsp.exec_cmd("grim - | wl-copy"), { description = "Full screenshot to clipboard" })
-- Region screenshots go through the Clarity overlay (frozen frame + drag +
-- size label) instead of bare slurp; SUPER+S inside the overlay saves a file.
bind_entry("screenshot_region", cmd .. " + SHIFT + 4", hl.dsp.exec_cmd("qs -c clarity-shell ipc call screenshot start"), { description = "Region screenshot (Clarity overlay)" })

-- ⌘ + Shift + V : Clarity clipboard history panel
bind_entry("clipboard", cmd .. " + SHIFT + V", hl.dsp.exec_cmd("qs -c clarity-shell ipc call clipboard toggle"), { description = "Clipboard history" })

-- Win + L / ⌃ + ⌘ + Q : Lock Screen
bind_entry("lock_screen_win", "SUPER + L",                        hl.dsp.exec_cmd("qs -c clarity-shell ipc call lock lock"), { description = "Clarity lock screen (Win+L)" })
bind_entry("lock_screen",     "CTRL + " .. cmd .. " + Q",         hl.dsp.exec_cmd("qs -c clarity-shell ipc call lock lock"), { description = "Clarity lock screen" })
-- Fallback if the QML shell is not running: hyprlock still locks the session.
bind_entry("lock_fallback", "CTRL + " .. cmd .. " + SHIFT + Q", hl.dsp.exec_cmd("hyprlock --grace 2"), { description = "hyprlock (fallback lock screen)" })

-- Session: log out to SDDM. The Control Center's bottom "Log Out" button
-- uses the same IPC action, so the UI and the shortcut cannot drift apart.
bind_entry("logout", "CTRL + ALT + Delete", hl.dsp.exec_cmd("qs -c clarity-shell ipc call session logout"), { description = "Log out" })

-- Mouse Drag & Resize
hl.bind(cmd .. " + mouse:272", hl.dsp.window.drag(),   { mouse = true, description = "Move/drag window" })
hl.bind(cmd .. " + mouse:273", hl.dsp.window.resize(), { mouse = true, description = "Resize window" })

-- --- macOS In-App Editing Shortcuts (Terminal-Safe, preserves Ctrl+C) -------
bind_entry("edit_copy",       cmd .. " + C",         hl.dsp.send_shortcut({ mods = "CTRL",  key = "INSERT" }),     { repeating = true, description = "Copy (macOS style)" })
bind_entry("edit_paste",      cmd .. " + V",         hl.dsp.send_shortcut({ mods = "SHIFT", key = "INSERT" }),     { repeating = true, description = "Paste (macOS style)" })
bind_entry("edit_cut",        cmd .. " + X",         hl.dsp.send_shortcut({ mods = "CTRL",  key = "X" }),          { repeating = true, description = "Cut" })
bind_entry("edit_undo",       cmd .. " + Z",         hl.dsp.send_shortcut({ mods = "CTRL",  key = "Z" }),          { repeating = true, description = "Undo" })
bind_entry("edit_redo",       cmd .. " + SHIFT + Z", hl.dsp.send_shortcut({ mods = "CTRL SHIFT", key = "Z" }),     { repeating = true, description = "Redo" })
bind_entry("edit_select_all", cmd .. " + A",         hl.dsp.send_shortcut({ mods = "CTRL",  key = "A" }),          { repeating = true, description = "Select All" })
bind_entry("edit_save",       cmd .. " + S",         hl.dsp.send_shortcut({ mods = "CTRL",  key = "S" }),          { repeating = true, description = "Save" })
bind_entry("edit_find",       cmd .. " + F",         hl.dsp.send_shortcut({ mods = "CTRL",  key = "F" }),          { repeating = true, description = "Find" })
bind_entry("edit_new_tab",    cmd .. " + T",         hl.dsp.send_shortcut({ mods = "CTRL",  key = "T" }),          { repeating = true, description = "New Tab" })
bind_entry("edit_close_tab",  cmd .. " + W",         hl.dsp.send_shortcut({ mods = "CTRL",  key = "W" }),          { repeating = true, description = "Close Tab" })

-- ============================================================================
-- Fn / Hardware / Media Function Keys
-- Covers standard laptop Fn rows (Lenovo Legion/IdeaPad, ThinkPad, etc.) and
-- external keyboards (Consumer Control / System Control).
-- ============================================================================

-- Audio Volume & Microphone Mute (Fn+F1~F4)
bind_entry("vol_up",   "XF86AudioRaiseVolume", hl.dsp.exec_cmd("qs -c clarity-shell ipc call osd volumeUp"),   { repeating = true, locked = true, description = "Volume up" })
bind_entry("vol_down", "XF86AudioLowerVolume", hl.dsp.exec_cmd("qs -c clarity-shell ipc call osd volumeDown"), { repeating = true, locked = true, description = "Volume down" })
bind_entry("vol_mute", "XF86AudioMute",        hl.dsp.exec_cmd("qs -c clarity-shell ipc call osd mute"),       { locked = true, description = "Toggle mute" })
bind_entry("mic_mute", "XF86AudioMicMute",     hl.dsp.exec_cmd("qs -c clarity-shell ipc call osd micMute"),    { locked = true, description = "Toggle microphone mute" })

-- Media Transport (playerctl with Clarity MPRIS IPC fallback)
bind_entry("media_play",  "XF86AudioPlay",  hl.dsp.exec_cmd("sh -c 'playerctl play-pause 2>/dev/null || qs -c clarity-shell ipc call media toggle'"),   { locked = true, description = "Media play/pause" })
bind_entry("media_pause", "XF86AudioPause", hl.dsp.exec_cmd("sh -c 'playerctl pause 2>/dev/null || qs -c clarity-shell ipc call media toggle'"),        { locked = true, description = "Media pause" })
bind_entry("media_next",  "XF86AudioNext",  hl.dsp.exec_cmd("sh -c 'playerctl next 2>/dev/null || qs -c clarity-shell ipc call media next'"),           { locked = true, description = "Media next track" })
bind_entry("media_prev",  "XF86AudioPrev",  hl.dsp.exec_cmd("sh -c 'playerctl previous 2>/dev/null || qs -c clarity-shell ipc call media previous'"),   { locked = true, description = "Media previous track" })
bind_entry("media_stop",  "XF86AudioStop",  hl.dsp.exec_cmd("playerctl stop"),                                                                           { locked = true, description = "Media stop" })

-- Display Brightness (Fn+F5 / Fn+F6)
bind_entry("bright_up",   "XF86MonBrightnessUp",   hl.dsp.exec_cmd("qs -c clarity-shell ipc call osd brightnessUp"),   { repeating = true, locked = true, description = "Brightness up" })
bind_entry("bright_down", "XF86MonBrightnessDown", hl.dsp.exec_cmd("qs -c clarity-shell ipc call osd brightnessDown"), { repeating = true, locked = true, description = "Brightness down" })

-- Keyboard Backlight (Fn+Space / external kbd backlight keys)
bind_entry("kbd_bright_up",     "XF86KbdBrightnessUp",   hl.dsp.exec_cmd("qs -c clarity-shell ipc call osd kbdBrightnessUp"),     { repeating = true, locked = true, description = "Keyboard backlight up" })
bind_entry("kbd_bright_down",   "XF86KbdBrightnessDown", hl.dsp.exec_cmd("qs -c clarity-shell ipc call osd kbdBrightnessDown"),   { repeating = true, locked = true, description = "Keyboard backlight down" })
bind_entry("kbd_bright_toggle", "XF86KbdLightOnOff",     hl.dsp.exec_cmd("qs -c clarity-shell ipc call osd kbdBrightnessToggle"), { locked = true, description = "Cycle keyboard backlight" })

-- Screenshot (Print / Fn+Print / Selective Screenshot)
bind_entry("print_region",    "Print",                   hl.dsp.exec_cmd("qs -c clarity-shell ipc call screenshot start"), { description = "Region screenshot (Clarity overlay)" })
bind_entry("print_full",      "SHIFT + Print",           hl.dsp.exec_cmd("grim - | wl-copy"),                              { description = "Full screenshot to clipboard" })
bind_entry("print_selective", "XF86SelectiveScreenshot", hl.dsp.exec_cmd("qs -c clarity-shell ipc call screenshot start"), { description = "Selective screenshot (Clarity overlay)" })

-- Display Output & Refresh Rate (Fn+F7 / Fn+R)
bind_entry("fn_display", "XF86Display", hl.dsp.exec_cmd("qs -c clarity-shell ipc call settings toggle"), { description = "Display / System settings" })
-- Logic lives in scripts/refresh-cycle.sh (`hyprctl keyword` is gone under the
-- Lua config; the script applies the mode through `hyprctl eval hl.monitor`).
if refreshScript then
    bind_entry("fn_refresh", "XF86RefreshRateToggle", hl.dsp.exec_cmd("sh " .. shell_quote(refreshScript)),
        { locked = true, description = "Cycle monitor refresh rate" })
end

-- Wireless Airplane Mode & Camera Hardware Switches (kernel toggles hardware;
-- Clarity reads the resulting state and displays OSD without double-toggling).
bind_entry("fn_rfkill", "XF86RFKill", hl.dsp.exec_cmd("qs -c clarity-shell ipc call osd rfkillStatus"), { locked = true, description = "Airplane mode status OSD" })
bind_entry("fn_wlan",   "XF86WLAN",   hl.dsp.exec_cmd("qs -c clarity-shell ipc call osd rfkillStatus"), { locked = true, description = "Wireless status OSD" })
bind_entry("fn_webcam", "XF86WebCam", hl.dsp.exec_cmd("qs -c clarity-shell ipc call osd cameraStatus"), { locked = true, description = "Camera hardware switch OSD" })

-- Lock, Settings, Control Center, Power, Search, Files, Calculator
bind_entry("fn_lock",       "XF86ScreenSaver", hl.dsp.exec_cmd("qs -c clarity-shell ipc call lock lock"),     { locked = true, description = "Lock screen" })
bind_entry("fn_settings",   "XF86Tools",       hl.dsp.exec_cmd(settings),                                       { description = "Clarity Settings" })
bind_entry("fn_cc",         "XF86Launch1",     hl.dsp.exec_cmd("qs -c clarity-shell ipc call cc toggle"),       { description = "Control Center" })
bind_entry("fn_power1",     "XF86Launch2",     hl.dsp.exec_cmd("qs -c clarity-shell ipc call power toggle"),    { description = "Power panel" })
bind_entry("fn_power2",     "XF86Launch3",     hl.dsp.exec_cmd("qs -c clarity-shell ipc call power toggle"),    { description = "Power panel" })
bind_entry("fn_favorites",  "XF86Favorites",   hl.dsp.exec_cmd("qs -c clarity-shell ipc call power toggle"),    { description = "Power panel" })
bind_entry("fn_search",     "XF86Search",      hl.dsp.exec_cmd("qs -c clarity-shell ipc call launcher toggle"), { description = "Clarity Spotlight launcher" })
bind_entry("fn_explorer",   "XF86Explorer",    hl.dsp.exec_cmd(files),                                        { description = "Clarity Files" })
bind_entry("fn_mycomputer", "XF86MyComputer",  hl.dsp.exec_cmd(files),                                        { description = "Clarity Files" })
bind_entry("fn_calculator", "XF86Calculator",  hl.dsp.exec_cmd(
    "sh -c 'for c in gnome-calculator kcalc qalculate-gtk galculator speedcrunch; do "
    .. "if command -v \"$c\" >/dev/null 2>&1; then exec \"$c\"; fi; done; "
    .. "qs -c clarity-shell ipc call launcher toggle'"
), { description = "Calculator (or launcher fallback)" })

-- ============================================================================
-- Touchpad toggle (Fn+F8 / Fn+F10)
-- ideapad_laptop emits KEY_TOUCHPAD_TOGGLE (or ON/OFF), which xkb maps to
-- XF86TouchpadToggle / XF86TouchpadOn / XF86TouchpadOff;
-- system/99-ideapad-keyboard.rules promotes "Ideapad extra buttons" to
-- ID_INPUT_KEYBOARD so the event reaches the compositor at all.
-- ============================================================================
if tpScript then
    bind_entry("fn_tp_toggle", "XF86TouchpadToggle", hl.dsp.exec_cmd("sh " .. shell_quote(tpScript)),           { locked = true, description = "Toggle touchpad" })
    bind_entry("fn_tp_on",     "XF86TouchpadOn",     hl.dsp.exec_cmd("sh " .. shell_quote(tpScript) .. " --on"),  { locked = true, description = "Enable touchpad" })
    bind_entry("fn_tp_off",    "XF86TouchpadOff",    hl.dsp.exec_cmd("sh " .. shell_quote(tpScript) .. " --off"), { locked = true, description = "Disable touchpad" })
end

-- User-defined custom shortcuts managed via Clarity Settings (Shortcuts page)
for _, item in ipairs(_kb_custom) do
    if type(item) == "table" and item.enabled ~= false
            and type(item.combo) == "string" and item.combo ~= ""
            and type(item.exec) == "string" and item.exec ~= "" then
        safe_call("custom_bind:" .. item.combo, hl.bind, item.combo, hl.dsp.exec_cmd(item.exec), {
            description = (type(item.name) == "string" and item.name ~= "") and item.name or item.exec,
        })
    end
end

-- Optional hardware & user drop-in overrides (auto-generated by install.sh
-- or authored by the user; loaded last so they take precedence cleanly).
load_dropin("gpu.lua")
load_dropin("monitors.lua")
load_dropin("input.lua")
