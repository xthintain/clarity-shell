// Ipc.qml — Clarity Shell v4 IPC control plane.
// Exposes idempotent targets so Hyprland binds and scripts can drive panels:
//   qs -c clarity-shell ipc call <target> <fn>
// Targets: core / cc / tray / dnd / dock
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.Mpris
import Quickshell.Services.Pipewire
import "."

Item {
    id: ipcRoot

    readonly property bool allowTestUnlock: Quickshell.env("CLARITY_ALLOW_TEST_UNLOCK") === "1"

    function _parseFiniteNumber(s) {
        var t = String(s === undefined || s === null ? "" : s).trim();
        if (t === "")
            return NaN;
        var n = Number(t);
        return isFinite(n) ? n : NaN;
    }

    function _parseStrictInt(s) {
        var t = String(s === undefined || s === null ? "" : s).trim();
        if (!/^[+-]?\d+$/.test(t))
            return NaN;
        var n = parseInt(t, 10);
        return isFinite(n) ? n : NaN;
    }

    function _parseStrictBool(s) {
        var t = String(s === undefined || s === null ? "" : s).trim();
        if (t === "true" || t === "1")
            return true;
        if (t === "false" || t === "0")
            return false;
        return null;
    }

    function _normalizeKbLayout(raw) {
        var text = String(raw === undefined || raw === null ? "" : raw).trim();
        if (text === "")
            return "";
        var parts = text.split(",");
        var out = [];
        for (var i = 0; i < parts.length; i++) {
            var seg = parts[i].trim();
            if (seg === "")
                continue;
            if (!/^[A-Za-z0-9_+-]+$/.test(seg))
                return null;
            out.push(seg);
        }
        if (out.length === 0)
            return null;
        return out.join(",");
    }

    // Format pactl output like wpctl ("Volume: 0.XX [MUTED]") so the OSD
    // parser works on both WirePlumber (wpctl) and PulseAudio/pipewire-pulse (pactl).
    function _pactlRead(kind) {
        var target = (kind === "source") ? "@DEFAULT_SOURCE@" : "@DEFAULT_SINK@";
        var gvol = (kind === "source") ? "get-source-volume" : "get-sink-volume";
        var gmute = (kind === "source") ? "get-source-mute" : "get-sink-mute";
        return "p=$(pactl " + gvol + " " + target + " 2>/dev/null | grep -o '[0-9]\\+%' | head -n1 | tr -d '%'); "
            + "m=$(pactl " + gmute + " " + target + " 2>/dev/null | grep -qi yes && echo ' [MUTED]' || true); "
            + "[ -n \"$p\" ] && awk -v p=\"$p\" -v m=\"$m\" 'BEGIN{printf \"Volume: %.2f%s\\n\", p/100, m}'";
    }

    function _volumeUpCmd() {
        return "if command -v wpctl >/dev/null 2>&1; then "
            + "wpctl set-mute @DEFAULT_AUDIO_SINK@ 0 && wpctl set-volume -l 1.0 @DEFAULT_AUDIO_SINK@ 5%+ && wpctl get-volume @DEFAULT_AUDIO_SINK@; "
            + "elif command -v pactl >/dev/null 2>&1; then "
            + "pactl set-sink-mute @DEFAULT_SINK@ 0 && "
            + "cur=$(pactl get-sink-volume @DEFAULT_SINK@ 2>/dev/null | grep -o '[0-9]\\+%' | head -n1 | tr -d '%'); "
            + "if [ -n \"$cur\" ]; then next=$((cur + 5)); [ \"$next\" -gt 100 ] && next=100; "
            + "pactl set-sink-volume @DEFAULT_SINK@ \"${next}%\"; fi && " + ipcRoot._pactlRead("sink") + "; fi";
    }

    function _volumeDownCmd() {
        return "if command -v wpctl >/dev/null 2>&1; then "
            + "wpctl set-volume @DEFAULT_AUDIO_SINK@ 5%- && wpctl get-volume @DEFAULT_AUDIO_SINK@; "
            + "elif command -v pactl >/dev/null 2>&1; then "
            + "pactl set-sink-volume @DEFAULT_SINK@ -5% && " + ipcRoot._pactlRead("sink") + "; fi";
    }

    // ---- core: liveness probe + reload --------------------------------
    IpcHandler {
        target: "core"

        function ping(): string {
            return "pong";
        }

        // Hard reload, as specified by the design tag: the whole QML tree is
        // rebuilt and retained state (PersistentProperties, keepOnReload) is
        // discarded. Refused while the session is locked (P0-3).
        function reload(): void {
            if (LockState.locked) {
                console.warn("Ipc core.reload refused while locked");
                return;
            }
            ShellState.flushSettingsRequested();
            Quickshell.reload(true);
        }

        function reloadSoft(): void {
            if (LockState.locked) {
                console.warn("Ipc core.reloadSoft refused while locked");
                return;
            }
            ShellState.flushSettingsRequested();
            Quickshell.reload(false);
        }

        // Kept as an alias so earlier scripts / docs keep working.
        function reloadHard(): void {
            if (LockState.locked) {
                console.warn("Ipc core.reloadHard refused while locked");
                return;
            }
            ShellState.flushSettingsRequested();
            Quickshell.reload(true);
        }

        // Closes the topmost open Clarity Shell layer-shell overlay or window
        // (Settings, Finder, Launcher, Clipboard, Control Center, menus, etc.)
        // so SUPER+Q closes Clarity UI before falling through to killactive.
        function closeActiveOverlay(): string {
            if (LockState.locked)
                return "locked";
            if (ScreenshotState.active) {
                ScreenshotState.cancel();
                return "closed";
            }
            if (SwitcherState.open) {
                SwitcherState.closeSwitcher();
                return "closed";
            }
            if (TrayMenuState.menuVisible || TrayMenuState.openItem !== null) {
                TrayMenuState.closeMenu();
                return "closed";
            }
            if (DockState.menuKey !== "") {
                DockState.closeMenu();
                return "closed";
            }
            if (ShellState.anyPopoverOpen) {
                ShellState.controlCenterOpen = false;
                ShellState.trayOpen = false;
                ShellState.notificationCenterOpen = false;
                ShellState.audioOpen = false;
                ShellState.networkOpen = false;
                ShellState.powerOpen = false;
                ShellState.clipboardOpen = false;
                ShellState.launcherOpen = false;
                return "closed";
            }
            return "none";
        }

        function version(): string {
            return "clarity-v4-p0";
        }
    }

    // ---- appearance -----------------------------------------------------
    // qs -c clarity-shell ipc call theme set light|warm|dark
    IpcHandler {
        target: "theme"

        function set(name: string): string {
            var v = String(name || "").toLowerCase();
            if (Theme.palettes[v] === undefined)
                return "unknown:" + v;
            Theme.variant = v;
            return "theme:" + v;
        }

        function get(): string {
            return Theme.variant;
        }

        function next(): string {
            var order = ["dark", "light", "warm"];
            var i = order.indexOf(Theme.variant);
            var v = order[(i + 1) % order.length];
            Theme.variant = v;
            return "theme:" + v;
        }
    }

    // ---- settings (native clarity-settings independent window + pref bridge)
    IpcHandler {
        target: "settings"

        function _launchNative(page: string): void {
            ShellState.closeAll();
            var argv = [];
            if (page && String(page).trim() !== "")
                argv.push("--page", String(page).trim());
            ShellState.launchNativeApp("clarity-settings", argv);
        }

        function toggle(): void {
            _launchNative("");
        }

        function open(): void {
            _launchNative("");
        }

        function openPage(page: string): void {
            _launchNative(page);
        }

        function close(): void {
            ShellState.settingsOpen = false;
            Quickshell.execDetached(["hyprctl", "dispatch", "hl.dsp.window.close({window=\"class:^io\\\\.clarity\\\\.Settings$\"})"]);
        }

        // Live preference bridge used by clarity-settings so ShellState / Theme
        // update instantaneously and persist atomically to settings.json.
        function applyPref(key: string, rawVal: string): string {
            var k = String(key || "").trim();
            var v = String(rawVal || "");
            if (k === "themeVariant") {
                var tv = v.toLowerCase();
                if (Theme.palettes[tv] === undefined)
                    return "invalid-theme";
                Theme.variant = tv;
                return "ok";
            }
            if (k === "dndEnabled") {
                var dnd = ipcRoot._parseStrictBool(v);
                if (dnd === null) return "invalid";
                ShellState.dndEnabled = dnd;
                return "ok";
            }
            if (k === "use24h") {
                var u24 = ipcRoot._parseStrictBool(v);
                if (u24 === null) return "invalid";
                ShellState.use24h = u24;
                return "ok";
            }
            if (k === "dockIconSize") {
                var ds = ipcRoot._parseFiniteNumber(v);
                if (isNaN(ds)) return "invalid";
                ShellState.dockIconSize = Math.max(20, Math.min(48, Math.round(ds)));
                return "ok";
            }
            if (k === "toastCount") {
                var tc = ipcRoot._parseFiniteNumber(v);
                if (isNaN(tc)) return "invalid";
                ShellState.toastCount = Math.max(1, Math.min(10, Math.round(tc)));
                return "ok";
            }
            if (k === "uiFont") {
                var uf = v.trim();
                if (uf === "")
                    return "invalid";
                ShellState.uiFont = uf;
                return "ok";
            }
            if (k === "monoFont") {
                var mf = v.trim();
                if (mf === "")
                    return "invalid";
                ShellState.monoFont = mf;
                return "ok";
            }
            if (k === "cjkFont") {
                ShellState.cjkFont = v.trim();
                return "ok";
            }
            if (k === "wallpaperPath") {
                ShellState.wallpaperPath = v;
                return "ok";
            }
            if (k === "wallpaperDir") {
                ShellState.wallpaperDir = v.trim();
                return "ok";
            }
            if (k === "kbLayout") {
                var kb = ipcRoot._normalizeKbLayout(v);
                if (kb === null)
                    return "invalid";
                ShellState.kbLayout = kb;
                return "ok";
            }
            if (k === "touchpadNaturalScroll") {
                var nat = ipcRoot._parseStrictBool(v);
                if (nat === null) return "invalid";
                ShellState.touchpadNaturalScroll = nat;
                ShellState.hasCustomTouchpad = true;
                return "ok";
            }
            if (k === "touchpadTapToClick") {
                var tap = ipcRoot._parseStrictBool(v);
                if (tap === null) return "invalid";
                ShellState.touchpadTapToClick = tap;
                ShellState.hasCustomTouchpad = true;
                return "ok";
            }
            if (k === "touchpadDisableWhileTyping") {
                var dwt = ipcRoot._parseStrictBool(v);
                if (dwt === null) return "invalid";
                ShellState.touchpadDisableWhileTyping = dwt;
                ShellState.hasCustomTouchpad = true;
                return "ok";
            }
            if (k === "pointerSensitivity") {
                var ps = ipcRoot._parseFiniteNumber(v);
                if (isNaN(ps)) return "invalid";
                ShellState.pointerSensitivity = Math.round(Math.max(-1.0, Math.min(1.0, ps)) * 100) / 100;
                ShellState.hasCustomTouchpad = true;
                return "ok";
            }
            if (k === "keyRepeatRate") {
                var rr = ipcRoot._parseFiniteNumber(v);
                if (isNaN(rr)) return "invalid";
                ShellState.keyRepeatRate = Math.max(10, Math.min(80, Math.round(rr)));
                ShellState.hasCustomKeyRepeat = true;
                return "ok";
            }
            if (k === "keyRepeatDelay") {
                var rd = ipcRoot._parseFiniteNumber(v);
                if (isNaN(rd)) return "invalid";
                ShellState.keyRepeatDelay = Math.max(100, Math.min(1000, Math.round(rd)));
                ShellState.hasCustomKeyRepeat = true;
                return "ok";
            }
            if (k === "idleEnabled") {
                var ie = ipcRoot._parseStrictBool(v);
                if (ie === null) return "invalid";
                ShellState.idleEnabled = ie;
                return "ok";
            }
            if (k === "idleSuspendOnAc") {
                var isac = ipcRoot._parseStrictBool(v);
                if (isac === null) return "invalid";
                ShellState.idleSuspendOnAc = isac;
                return "ok";
            }
            if (k === "idleDimTimeout" || k === "idleLockTimeout"
                    || k === "idleDpmsTimeout" || k === "idleSuspendTimeout") {
                var secs = ipcRoot._parseFiniteNumber(v);
                if (isNaN(secs)) return "invalid";
                var clamped = Math.max(0, Math.min(86400, Math.round(secs)));
                if (k === "idleDimTimeout") ShellState.idleDimTimeout = clamped;
                else if (k === "idleLockTimeout") ShellState.idleLockTimeout = clamped;
                else if (k === "idleDpmsTimeout") ShellState.idleDpmsTimeout = clamped;
                else ShellState.idleSuspendTimeout = clamped;
                return "ok";
            }
            return "unknown-key:" + k;
        }

        function applyTouchpad(rawJson: string): string {
            var obj = null;
            try {
                obj = JSON.parse(String(rawJson === undefined || rawJson === null ? "" : rawJson));
            } catch (e) {
                return "invalid";
            }
            if (!obj || typeof obj !== "object" || Array.isArray(obj))
                return "invalid";
            var keys = Object.keys(obj);
            if (keys.length === 0)
                return "invalid";
            var clean = {};
            for (var i = 0; i < keys.length; i++) {
                var key = keys[i];
                if (key === "touchpadNaturalScroll"
                        || key === "touchpadTapToClick"
                        || key === "touchpadDisableWhileTyping") {
                    if (typeof obj[key] !== "boolean")
                        return "invalid";
                    clean[key] = obj[key];
                } else if (key === "pointerSensitivity") {
                    if (typeof obj[key] !== "number" || !isFinite(obj[key]))
                        return "invalid";
                    clean[key] = Math.round(Math.max(-1.0, Math.min(1.0, obj[key])) * 100) / 100;
                } else {
                    return "invalid";
                }
            }
            ShellState.touchpadBatchRequested(clean);
            return "ok";
        }

        function pinApp(name: string, desktopId: string, binaryPath: string, iconPath: string, wmClass: string): bool {
            var id = String(desktopId || "").trim();
            if (id === "")
                return false;
            var iconSrc = "";
            var ip = String(iconPath || "").trim();
            if (ip !== "") {
                var parts = ip.split("/");
                for (var i = 0; i < parts.length; i++)
                    parts[i] = encodeURIComponent(parts[i]);
                iconSrc = "file://" + parts.join("/");
            }
            return DockState.pinApp({
                name: String(name || id),
                appId: id,
                cmd: String(binaryPath || id),
                icon: id,
                iconSource: iconSrc,
                match: wmClass && String(wmClass).trim() !== "" ? [String(wmClass).trim(), id] : [id]
            });
        }
    }

    // ---- finder (macOS-style file manager) -------------------------------
    IpcHandler {
        target: "finder"

        // Finder is the native clarity-files window (real xdg-toplevel).
        function toggle(): void {
            ShellState.closeAll();
            ShellState.launchNativeApp("clarity-files", []);
        }

        function open(): void {
            ShellState.closeAll();
            ShellState.launchNativeApp("clarity-files", []);
        }

        function close(): void {
            Quickshell.execDetached(["hyprctl", "dispatch", "hl.dsp.window.close({window=\"class:^io\\\\.clarity\\\\.Files$\"})"]);
        }

        // qs ipc call finder cd /path/to/dir
        function cd(path: string): void {
            if (path !== "") {
                ShellState.finderPath = path;
                ShellState.closeAll();
                ShellState.launchNativeApp("clarity-files", [path]);
            }
        }
    }

    // ---- control center ------------------------------------------------
    IpcHandler {
        target: "cc"

        function toggle(): void {
            ShellState.toggleOnly("controlCenter");
        }

        function open(): void {
            ShellState.openOnly("controlCenter");
        }

        function close(): void {
            ShellState.controlCenterOpen = false;
        }
    }

    // ---- system tray ----------------------------------------------------
    IpcHandler {
        target: "tray"

        function toggle(): void {
            ShellState.toggleOnly("tray");
        }

        function open(): void {
            ShellState.openOnly("tray");
        }

        function close(): void {
            ShellState.trayOpen = false;
        }

        function isOpen(): string {
            return ShellState.trayOpen ? "open" : "closed";
        }

        function count(): string {
            return String(TrayState.count);
        }

        function icons(): string {
            return TrayState.icons();
        }

        function inlineCount(): string {
            return String(TrayState.inlineItems.length);
        }

        function overflowCount(): string {
            return String(TrayState.overflowItems.length);
        }

        function state(): string {
            return TrayState.snapshot();
        }

        function activate(index: string): void {
            var i = ipcRoot._parseStrictInt(index);
            if (isNaN(i) || i < 0 || i >= TrayState.count)
                return;
            TrayState.activate(TrayState.allItems[i]);
        }

        // ---- DBusMenu probes ---------------------------------------------
        function menuState(): string {
            return TrayMenuState.snapshot();
        }

        function menuProbe(index: string): string {
            var i = ipcRoot._parseStrictInt(index);
            if (isNaN(i) || i < 0 || i >= TrayState.count)
                return JSON.stringify({ error: "bad index" });
            TrayMenuState.setProbe(TrayState.allItems[i]);
            return JSON.stringify({ probing: TrayMenuState.probeItem
                ? (TrayMenuState.probeItem.id || TrayMenuState.probeItem.title || "?") : "none" });
        }

        function menuEntries(): string {
            return TrayMenuState.entriesJson();
        }

        function menuOpen(index: string): void {
            var i = ipcRoot._parseStrictInt(index);
            if (isNaN(i) || i < 0 || i >= TrayState.count)
                return;
            // Same code path a right click takes; the anchor position is the
            // dock's bottom-right so the popup lands in a plausible place.
            TrayMenuState.openMenu(TrayState.allItems[i], 1700, 1140);
        }

        function menuClose(): void {
            TrayMenuState.closeMenu();
        }

        // Drives TrayMenuState.trigger() on an entry matched by its label, so
        // the D-Bus `triggered` write-back can be proven without a pointer.
        function menuTriggerText(index: string, text: string): string {
            var i = ipcRoot._parseStrictInt(index);
            if (isNaN(i) || i < 0 || i >= TrayState.count)
                return "bad-index";
            TrayMenuState.setProbe(TrayState.allItems[i]);
            var list = TrayMenuState.probeEntries;
            for (var k = 0; k < list.length; k++) {
                if ((list[k].text || "") === text) {
                    TrayMenuState.trigger(list[k]);
                    return "triggered:" + text;
                }
            }
            return "not-found:" + text + " (probe has " + list.length + " entries)";
        }

        function hasMenuCount(): string {
            var n = 0;
            for (var i = 0; i < TrayState.count; i++)
                if (TrayState.allItems[i].hasMenu)
                    n++;
            return String(n);
        }
    }

    // ---- clipboard history ----------------------------------------------
    IpcHandler {
        target: "clipboard"

        function toggle(): void {
            if (ShellState.clipboardOpen) {
                ShellState.clipboardOpen = false;
            } else {
                ClipboardState.refresh();
                ShellState.openOnly("clipboard");
            }
        }

        function open(): void {
            ClipboardState.refresh();
            ShellState.openOnly("clipboard");
        }

        function close(): void {
            ShellState.clipboardOpen = false;
        }

        function isOpen(): string {
            return ShellState.clipboardOpen ? "open" : "closed";
        }

        function count(): string {
            return String(ClipboardState.count);
        }

        function filteredCount(): string {
            return String(ClipboardState.filteredCount);
        }

        function state(): string {
            return ClipboardState.snapshot();
        }

        function filter(text: string): string {
            ClipboardState.setQuery(text);
            return String(ClipboardState.filteredCount);
        }

        function copy(index: string): string {
            var i = ipcRoot._parseStrictInt(index);
            if (isNaN(i) || i < 0)
                return "bad-index";
            return ClipboardState.copy(i) ? "copied" : "bad-index";
        }

        // Copies the currently highlighted row (what Return does in the panel).
        function copySelected(): string {
            return ClipboardState.copy(ClipboardState.selectedIndex) ? "copied" : "bad-index";
        }

        function select(index: string): string {
            var i = ipcRoot._parseStrictInt(index);
            if (isNaN(i) || i < 0)
                return "bad-index";
            return String(ClipboardState.selectIndex(i));
        }

        function move(delta: string): string {
            var d = ipcRoot._parseStrictInt(delta);
            if (isNaN(d))
                return "bad-delta";
            return String(ClipboardState.moveSelection(d));
        }

        function remove(index: string): string {
            var i = ipcRoot._parseStrictInt(index);
            if (isNaN(i) || i < 0)
                return "bad-index";
            return ClipboardState.remove(i) ? "removed" : "bad-index";
        }

        function wipe(): void {
            ClipboardState.wipe();
        }

        function refresh(): void {
            ClipboardState.refresh();
        }
    }

    // ---- screenshot overlay ---------------------------------------------
    IpcHandler {
        target: "screenshot"

        function start(): void {
            ScreenshotState.start();
        }

        function cancel(): void {
            ScreenshotState.cancel();
        }

        function state(): string {
            return ScreenshotState.snapshot();
        }

        function select(x: string, y: string, w: string, h: string): string {
            var nx = ipcRoot._parseFiniteNumber(x);
            var ny = ipcRoot._parseFiniteNumber(y);
            var nw = ipcRoot._parseFiniteNumber(w);
            var nh = ipcRoot._parseFiniteNumber(h);
            if (isNaN(nx) || isNaN(ny) || isNaN(nw) || isNaN(nh)
                || nx < 0 || ny < 0 || nw < 0 || nh < 0)
                return JSON.stringify({ error: "invalid-coords" });
            ScreenshotState.setSelection(nx, ny, nw, nh);
            return ScreenshotState.snapshot();
        }

        function confirm(mode: string): string {
            ScreenshotState.confirm(mode === "save" ? "save" : "copy");
            return "confirm:" + mode;
        }
    }

    // ---- launcher --------------------------------------------------------
    IpcHandler {
        target: "launcher"

        function toggle(): void {
            ShellState.toggleOnly("launcher");
        }

        function open(): void {
            ShellState.openOnly("launcher");
        }

        function close(): void {
            ShellState.launcherOpen = false;
        }

        function isOpen(): string {
            return ShellState.launcherOpen ? "open" : "closed";
        }

        function count(): string {
            return String(LauncherState.count);
        }

        function state(): string {
            return LauncherState.snapshot();
        }

        function query(text: string): string {
            LauncherState.setQuery(text);
            return String(LauncherState.filteredCount);
        }

        function move(delta: string): string {
            var d = ipcRoot._parseStrictInt(delta);
            if (isNaN(d))
                return "bad-delta";
            LauncherState.moveSelection(d);
            return String(LauncherState.selectedIndex);
        }

        function activate(index: string): string {
            if (index === undefined || index === null || String(index).trim() === "")
                return LauncherState.activate(undefined) ? "launched" : "failed";
            var i = ipcRoot._parseStrictInt(index);
            if (isNaN(i) || i < 0)
                return "bad-index";
            return LauncherState.activate(i) ? "launched" : "failed";
        }

        function run(): string {
            return LauncherState.runCommand() ? "ran" : "empty";
        }
    }

    // ---- window switcher ------------------------------------------------
    IpcHandler {
        target: "switcher"

        function open(): string {
            return SwitcherState.openSwitcher() ? "open" : "no-windows";
        }

        function close(): void {
            SwitcherState.closeSwitcher();
        }

        function isOpen(): string {
            return SwitcherState.open ? "open" : "closed";
        }

        function count(): string {
            return String(SwitcherState.count);
        }

        function state(): string {
            return SwitcherState.snapshot();
        }

        function move(delta: string): string {
            var d = ipcRoot._parseStrictInt(delta);
            if (isNaN(d))
                return "bad-delta";
            SwitcherState.moveSelection(d);
            return String(SwitcherState.selectedIndex);
        }

        function activate(index: string): string {
            if (index === undefined || index === null || String(index).trim() === "")
                return SwitcherState.activate(undefined) ? "activated" : "failed";
            var i = ipcRoot._parseStrictInt(index);
            if (isNaN(i) || i < 0)
                return "bad-index";
            return SwitcherState.activate(i) ? "activated" : "failed";
        }

        // Held-SUPER+Tab cycling: first press opens, later presses advance.
        function next(): string {
            if (!SwitcherState.open)
                SwitcherState.openSwitcher(false);
            else
                SwitcherState.moveSelection(1);
            return SwitcherState.open ? String(SwitcherState.selectedIndex) : "no-windows";
        }

        function prev(): string {
            if (!SwitcherState.open)
                SwitcherState.openSwitcher(true);
            else
                SwitcherState.moveSelection(-1);
            return SwitcherState.open ? String(SwitcherState.selectedIndex) : "no-windows";
        }
    }

    // ---- do-not-disturb -------------------------------------------------
    IpcHandler {
        target: "dnd"

        function toggle(): void {
            ShellState.dndEnabled = !ShellState.dndEnabled;
        }

        function on(): void {
            ShellState.dndEnabled = true;
        }

        function off(): void {
            ShellState.dndEnabled = false;
        }

        function status(): string {
            return ShellState.dndEnabled ? "on" : "off";
        }
    }

    // ---- notifications --------------------------------------------------
    IpcHandler {
        target: "notif"

        function count(): string {
            return String(NotificationStore.count());
        }

        // Number of queued toasts folded behind the "+N more" chip.
        function overflow(): string {
            return String(NotificationStore.overflowCount);
        }

        function state(): string {
            return JSON.stringify({
                queued: NotificationStore.toasts.length,
                visible: NotificationStore.visibleToasts.length,
                overflow: NotificationStore.overflowCount,
                history: NotificationStore.history.length,
                unread: NotificationStore.unreadCount
            });
        }

        function clear(): void {
            NotificationStore.clear();
        }

        function dismissLast(): void {
            NotificationStore.dismissLast();
        }

        function historySize(): string {
            return String(NotificationStore.history.length);
        }

        function clearHistory(): void {
            NotificationStore.clearHistory();
        }

        function unread(): string {
            return String(NotificationStore.unreadCount);
        }

        function markRead(): void {
            NotificationStore.markRead();
        }

        function reply(key: string, text: string): string {
            return NotificationStore.replyTo(key, text) ? "ok" : "no-live-target";
        }

        function dismissEntry(key: string): void {
            NotificationStore.dismissEntry(key);
        }

        function groups(): string {
            return String(NotificationStore.groups().length);
        }
    }

    // ---- notification history center ------------------------------------
    IpcHandler {
        target: "nc"

        function toggle(): void {
            ShellState.toggleOnly("notifications");
        }

        function open(): void {
            ShellState.openOnly("notifications");
        }

        function close(): void {
            ShellState.notificationCenterOpen = false;
        }

        function isOpen(): string {
            return ShellState.notificationCenterOpen ? "open" : "closed";
        }

        // Delegate to LockState so lock state cannot diverge from WlSessionLock.
        // Never allow unlocking via nc.
        function lock(): void {
            LockState.lock();
        }

        function lockState(): string {
            return LockState.locked ? "locked" : "unlocked";
        }
    }

    // ---- OSD: hardware-key feedback -------------------------------------
    // Serialized queue: every request carries its own `kind`, preventing
    // interleaved volume/brightness presses from mis-parsing stdout, and only
    // displays the OSD when exit code === 0 with a valid parsed value.
    Item {
        id: osdRunner
        visible: false
        width: 0
        height: 0

        property string activeKind: ""
        property var queue: []

        Process {
            id: osdProc
            stdout: StdioCollector { id: osdOut }
            stderr: StdioCollector { id: osdErr }

            onExited: function (code) {
                var kind = osdRunner.activeKind;
                var out = osdOut.text;
                osdRunner.activeKind = "";
                if (code === 0 && kind !== "")
                    osdRunner.finish(kind, out);
                osdRunner._drain();
            }
        }

        function _drain() {
            if (osdProc.running || osdRunner.queue.length === 0)
                return;
            var next = osdRunner.queue.shift();
            osdRunner.activeKind = next.kind;
            osdProc.exec(["sh", "-c", next.cmd]);
        }

        function run(kind, shellCmd) {
            if (osdRunner.queue.length >= 6)
                osdRunner.queue.shift();
            osdRunner.queue.push({ kind: kind, cmd: shellCmd });
            osdRunner._drain();
        }

        function finish(kind, text) {
            var t = String(text === undefined || text === null ? "" : text).trim();
            if (t === "")
                return;

            if (kind === "brightness" || kind === "kbd") {
                // brightnessctl -m info -> device,class,cur,pct%,max
                var parts = t.split(",");
                var pct = NaN;
                for (var i = 0; i < parts.length; i++) {
                    var seg = parts[i].trim();
                    if (seg.charAt(seg.length - 1) === "%") {
                        var parsed = Number(seg.slice(0, -1));
                        if (isFinite(parsed))
                            pct = parsed;
                        break;
                    }
                }
                if (isNaN(pct) || !isFinite(pct) || pct < 0 || pct > 100)
                    return;
                if (kind === "kbd")
                    OsdState.show("kbd", pct / 100.0, "Keyboard Light", pct <= 0, pct <= 0 ? "OFF" : (Math.round(pct) + "%"));
                else
                    OsdState.show("brightness", pct / 100.0, "Brightness", false);
                return;
            }

            if (kind === "rfkill") {
                var blocked = (t === "blocked");
                OsdState.show("rfkill", blocked ? 0.0 : 1.0,
                    blocked ? "Airplane Mode" : "Wireless Enabled",
                    blocked, blocked ? "ON" : "OFF");
                return;
            }

            if (kind === "camera") {
                var off = (t === "off");
                OsdState.show("camera", off ? 0.0 : 1.0,
                    off ? "Camera Disabled" : "Camera Enabled",
                    off, off ? "OFF" : "ON");
                return;
            }

            var m = /Volume:\s*([0-9]+(?:\.[0-9]+)?)/.exec(t);
            if (!m)
                return;
            var v = Number(m[1]);
            if (isNaN(v) || !isFinite(v) || v < 0)
                return;
            var muted = t.indexOf("[MUTED]") >= 0;

            if (kind === "mic")
                OsdState.show("mic", v, muted ? "Microphone muted" : "Microphone", muted);
            else
                OsdState.show("volume", v, muted ? "Volume muted" : "Volume", muted);
        }
    }

    IpcHandler {
        target: "osd"

        // Liveness probe. Every target answers `ping` so scripts and binds can
        // check the shell without side effects.
        function ping(): string {
            return "pong";
        }

        function volumeUp(): void {
            osdRunner.run("volume", ipcRoot._volumeUpCmd());
        }

        function volumeDown(): void {
            osdRunner.run("volume", ipcRoot._volumeDownCmd());
        }

        function mute(): void {
            osdRunner.run("volume",
                "if command -v wpctl >/dev/null 2>&1; then "
                + "wpctl set-mute @DEFAULT_AUDIO_SINK@ toggle && wpctl get-volume @DEFAULT_AUDIO_SINK@; "
                + "elif command -v pactl >/dev/null 2>&1; then "
                + "pactl set-sink-mute @DEFAULT_SINK@ toggle && " + ipcRoot._pactlRead("sink") + "; fi");
        }

        function micMute(): void {
            osdRunner.run("mic",
                "if command -v wpctl >/dev/null 2>&1; then "
                + "wpctl set-mute @DEFAULT_AUDIO_SOURCE@ toggle && wpctl get-volume @DEFAULT_AUDIO_SOURCE@; "
                + "elif command -v pactl >/dev/null 2>&1; then "
                + "pactl set-source-mute @DEFAULT_SOURCE@ toggle && " + ipcRoot._pactlRead("source") + "; fi");
        }

        function brightnessUp(): void {
            osdRunner.run("brightness",
                "brightnessctl -c backlight set 5%+ >/dev/null 2>&1 && brightnessctl -c backlight -m info");
        }

        function brightnessDown(): void {
            osdRunner.run("brightness",
                "brightnessctl -c backlight -n 1 set 5%- >/dev/null 2>&1 && brightnessctl -c backlight -m info");
        }

        function kbdBrightnessUp(): void {
            osdRunner.run("kbd",
                "brightnessctl -d '*::kbd_backlight' set +1 >/dev/null 2>&1 && brightnessctl -d '*::kbd_backlight' -m info");
        }

        function kbdBrightnessDown(): void {
            osdRunner.run("kbd",
                "brightnessctl -d '*::kbd_backlight' set 1- >/dev/null 2>&1 && brightnessctl -d '*::kbd_backlight' -m info");
        }

        function kbdBrightnessToggle(): void {
            osdRunner.run("kbd",
                "cur=$(brightnessctl -d '*::kbd_backlight' g 2>/dev/null || echo 0); "
                + "max=$(brightnessctl -d '*::kbd_backlight' m 2>/dev/null || echo 0); "
                + "[ \"$max\" -gt 0 ] || exit 0; "
                + "if [ \"$cur\" -ge \"$max\" ]; then next=0; else next=$((cur + 1)); fi; "
                + "brightnessctl -d '*::kbd_backlight' set \"$next\" >/dev/null 2>&1 && brightnessctl -d '*::kbd_backlight' -m info");
        }

        function rfkillStatus(): void {
            // Delay briefly so kernel rfkill finishes toggling before reading state.
            // Check wifi + bluetooth (not wifi alone) so BT-only hosts still report accurately.
            osdRunner.run("rfkill",
                "sleep 0.12; out=$(rfkill list wifi bluetooth 2>/dev/null); [ -n \"$out\" ] || exit 0; "
                + "if printf '%s\\n' \"$out\" | grep -q 'Soft blocked: yes'; then echo blocked; else echo unblocked; fi");
        }

        function cameraStatus(): void {
            // Only IdeaPad exposes this sysfs switch; exit silently elsewhere
            // so unrelated hardware never gets a misleading "Camera Enabled" OSD.
            osdRunner.run("camera",
                "sleep 0.08; f=/sys/bus/platform/drivers/ideapad_acpi/VPC2004:00/camera_power; "
                + "[ -r \"$f\" ] || exit 0; "
                + "if [ \"$(cat \"$f\" 2>/dev/null)\" = '0' ]; then echo off; else echo on; fi");
        }

        function state(): string {
            return JSON.stringify({
                kind: OsdState.kind,
                value: OsdState.value,
                muted: OsdState.muted,
                visible: OsdState.shown
            });
        }

        function hide(): void {
            OsdState.hide();
        }
    }

    // ---- power: battery / profile / brightness ---------------------------
    IpcHandler {
        target: "power"

        function state(): string {
            return PowerState.snapshot();
        }

        function profile(): string {
            return PowerState.profileName();
        }

        function setProfile(name: string): void {
            PowerBus.setProfile(name);
        }

        function cycleProfile(): void {
            PowerBus.cycleProfile();
        }

        function brightness(): string {
            return String(Math.round(PowerState.brightness * 100));
        }

        function setBrightness(v: string): void {
            var n = ipcRoot._parseFiniteNumber(v);
            if (isNaN(n) || n < 0 || n > 1)
                return;
            PowerBus.setBrightness(n);
        }

        function lastOutput(): string {
            return PowerBus.lastOutput;
        }

        function toggle(): void {
            ShellState.toggleOnly("power");
        }

        function open(): void {
            ShellState.openOnly("power");
        }

        function close(): void {
            ShellState.powerOpen = false;
        }

        function isOpen(): string {
            return ShellState.powerOpen ? "open" : "closed";
        }
    }

    // ---- session: logout / power actions ---------------------------------
    IpcHandler {
        target: "session"

        function actions(): string {
            return SessionState.actions();
        }

        function logout(): void {
            ShellState.closeAll();
            SessionState.logout();
        }

        function reboot(): void {
            ShellState.closeAll();
            SessionState.reboot();
        }

        function poweroff(): void {
            ShellState.closeAll();
            SessionState.poweroff();
        }

        function suspend(): void {
            ShellState.closeAll();
            SessionState.suspend();
        }

        function lock(): void {
            ShellState.closeAll();
            LockState.lock();
        }
    }

    // ---- network + bluetooth ---------------------------------------------
    IpcHandler {
        target: "net"

        function state(): string {
            return NetState.snapshot();
        }

        function wifiStatus(): string {
            if (!NetState.hasWifi)
                return "noadapter";
            return NetState.wifiEnabled ? "on" : "off";
        }

        function wifiOn(): void {
            NetBus.wifiOn();
        }

        function wifiOff(): void {
            NetBus.wifiOff();
        }

        function networks(): string {
            return String(NetState.networks().length);
        }

        function wifiScan(on: string): void {
            NetBus.wifiScan(on === "on" || on === "true" || on === "1");
        }

        function ssid(): string {
            return NetState.currentSsid();
        }

        function connect(name: string): void {
            NetBus.connect(name);
        }

        function connectOpen(ssid: string): void {
            NetBus.connectOpen(ssid);
        }

        function connectPsk(name: string, psk: string): void {
            NetBus.connectPsk(name, psk);
        }

        function connectHidden(ssid: string, psk: string): void {
            NetBus.connectHidden(ssid, psk);
        }

        function disconnectWifi(): void {
            NetBus.disconnectWifi();
        }

        // Alias matching the design tag's wording (`net disconnect`).
        function disconnect(): void {
            NetBus.disconnectWifi();
        }

        function btStatus(): string {
            if (!NetState.hasBt)
                return "noadapter";
            return NetState.btEnabled ? "on" : "off";
        }

        function btPower(on: string): void {
            NetBus.btPower(on === "on" || on === "true" || on === "1");
        }

        function btScan(on: string): void {
            NetBus.btScan(on === "on" || on === "true" || on === "1");
        }

        function btDevices(): string {
            return String(NetState.btDevices().length);
        }

        function forget(name: string): void {
            NetBus.forget(name);
        }

        function btConnect(mac: string): void {
            NetBus.btConnect(mac);
        }

        function btPair(mac: string): void {
            NetBus.btPair(mac);
        }

        function btPairAndConnect(mac: string): void {
            NetBus.btPairAndConnect(mac);
        }

        function btDisconnect(mac: string): void {
            NetBus.btDisconnect(mac);
        }

        function lastOutput(): string {
            return NetBus.lastOutput;
        }

        function toggle(): void {
            ShellState.toggleOnly("network");
        }

        function open(): void {
            ShellState.openOnly("network");
        }

        function close(): void {
            ShellState.networkOpen = false;
        }

        function isOpen(): string {
            return ShellState.networkOpen ? "open" : "closed";
        }
    }

    // ---- audio panel (PipeWire) -----------------------------------------
    IpcHandler {
        target: "audio"

        function state(): string {
            return AudioState.snapshot();
        }

        function volumeUp(): void {
            osdRunner.run("volume", ipcRoot._volumeUpCmd());
        }

        function volumeDown(): void {
            osdRunner.run("volume", ipcRoot._volumeDownCmd());
        }

        function mute(): void {
            AudioBus.toggleSinkMute();
        }

        function micMute(): void {
            AudioBus.toggleSourceMute();
        }

        function setVolume(v: string): void {
            var n = ipcRoot._parseFiniteNumber(v);
            if (isNaN(n) || n < 0)
                return;
            AudioBus.setSinkVolume(n);
        }

        function setStreamVolume(id: string, v: string): void {
            var nid = ipcRoot._parseStrictInt(id);
            var nv = ipcRoot._parseFiniteNumber(v);
            if (isNaN(nid) || nid <= 0 || isNaN(nv) || nv < 0)
                return;
            AudioBus.setStreamVolume(nid, nv);
        }

        function setDefaultSink(id: string): void {
            var nid = ipcRoot._parseStrictInt(id);
            if (isNaN(nid) || nid <= 0)
                return;
            AudioBus.setDefaultSink(nid);
        }

        function setDefaultSource(id: string): void {
            var nid = ipcRoot._parseStrictInt(id);
            if (isNaN(nid) || nid <= 0)
                return;
            AudioBus.setDefaultSource(nid);
        }

        function listSinks(): string {
            return JSON.stringify(AudioState.sinkList);
        }

        function listSources(): string {
            return JSON.stringify(AudioState.sourceList);
        }

        function streams(): string {
            return String(AudioState.streams().length);
        }

        function sinks(): string {
            return String(AudioState.sinks().length);
        }

        function sources(): string {
            return String(AudioState.sources().length);
        }

        function toggle(): void {
            ShellState.toggleOnly("audio");
        }

        function open(): void {
            ShellState.openOnly("audio");
        }

        function close(): void {
            ShellState.audioOpen = false;
        }

        function isOpen(): string {
            return ShellState.audioOpen ? "open" : "closed";
        }
    }

    // ---- media transport (MPRIS) ----------------------------------------
    IpcHandler {
        target: "media"

        function players(): string {
            var list = Mpris.players.values;
            return String(list ? list.length : 0);
        }

        function status(): string {
            var list = Mpris.players.values;
            if (!list || list.length === 0)
                return "none";
            for (var i = 0; i < list.length; i++) {
                if (list[i] && list[i].isPlaying)
                    return list[i].identity + ":playing";
            }
            if (!list[0])
                return "none";
            return list[0].identity + ":" + (list[0].isPlaying ? "playing" : "paused");
        }

        function toggle(): void {
            var list = Mpris.players.values;
            if (!list || list.length === 0)
                return;
            for (var i = 0; i < list.length; i++) {
                if (list[i] && list[i].isPlaying) {
                    list[i].togglePlaying();
                    return;
                }
            }
            if (list[0] && list[0].canTogglePlaying)
                list[0].togglePlaying();
        }

        // Same selection order as panels/MediaCard.qml: the playing player
        // first, then the first controllable one, then list[0]. Picking list[0]
        // blindly would drive a different player than the card displays when
        // several MPRIS clients exist.
        function _activePlayer() {
            var list = Mpris.players.values;
            if (!list || list.length === 0)
                return null;
            for (var i = 0; i < list.length; i++) {
                if (list[i] && list[i].isPlaying)
                    return list[i];
            }
            for (var j = 0; j < list.length; j++) {
                if (list[j] && list[j].canControl)
                    return list[j];
            }
            return list[0] || null;
        }

        function next(): string {
            var p = _activePlayer();
            if (!p || !p.canGoNext)
                return "unavailable";
            p.next();
            return "ok";
        }

        function previous(): string {
            var p = _activePlayer();
            if (!p || !p.canGoPrevious)
                return "unavailable";
            p.previous();
            return "ok";
        }
    }

    // ---- session lock ----------------------------------------------------
    IpcHandler {
        target: "lock"

        function lock(): void {
            LockState.lock();
        }

        // Strictly gated behind CLARITY_ALLOW_TEST_UNLOCK=1 (P0-3).
        function unlock(): string {
            if (!ipcRoot.allowTestUnlock)
                return "forbidden";
            LockState.unlock();
            return "unlocked";
        }

        function status(): string {
            return LockState.locked ? "locked" : "unlocked";
        }

        function state(): string {
            return LockState.snapshot();
        }

        function submit(password: string): string {
            LockState.password = password;
            return LockState.submit() ? "submitted" : "rejected";
        }

        function reset(): void {
            LockState.reset();
        }

        // Strictly gated behind CLARITY_ALLOW_TEST_UNLOCK=1 and refused while locked (P0-3).
        function pamConfig(name: string, dir: string): string {
            if (!ipcRoot.allowTestUnlock || LockState.locked)
                return "forbidden";
            return LockState.setPamService(name, dir);
        }
    }

    // ---- idle policy -----------------------------------------------------
    IpcHandler {
        target: "idle"

        function state(): string {
            return IdleState.snapshot();
        }

        function enable(): void {
            ShellState.idleEnabled = true;
            IdleState.enabled = true;
        }

        function disable(): void {
            ShellState.idleEnabled = false;
            IdleState.enabled = false;
        }

        function configure(dim: string, lock: string, dpms: string, suspend: string): string {
            var nd = ipcRoot._parseFiniteNumber(dim);
            var nl = ipcRoot._parseFiniteNumber(lock);
            var np = ipcRoot._parseFiniteNumber(dpms);
            var ns = ipcRoot._parseFiniteNumber(suspend);
            if (isNaN(nd) || isNaN(nl) || isNaN(np) || isNaN(ns))
                return "invalid-args";
            if (nd >= 0) ShellState.idleDimTimeout = Math.max(0, Math.min(86400, Math.round(nd)));
            if (nl >= 0) ShellState.idleLockTimeout = Math.max(0, Math.min(86400, Math.round(nl)));
            if (np >= 0) ShellState.idleDpmsTimeout = Math.max(0, Math.min(86400, Math.round(np)));
            if (ns >= 0) ShellState.idleSuspendTimeout = Math.max(0, Math.min(86400, Math.round(ns)));
            return IdleState.configure(nd, nl, np, ns);
        }

        function stage(name: string, on: string): string {
            return IdleState.setStageEnabled(name, on === "true" || on === "1") ? "ok" : "unknown-stage";
        }

        function wake(): void {
            IdleState.wake();
        }

        function suspendOnAc(on: string): string {
            var val = (on === "true" || on === "1");
            ShellState.idleSuspendOnAc = val;
            return IdleState.setSuspendOnAc(val) ? "on" : "off";
        }
    }

    // ---- dock running indicators / preview -------------------------------
    IpcHandler {
        target: "dock"

        function state(): string {
            return DockState.snapshot();
        }

        function running(name: string): string {
            var app = DockState.appByName(name);
            return DockState.isRunning(app) ? "running" : "not-running";
        }

        function windows(name: string): string {
            var app = DockState.appByName(name);
            return String(DockState.windowsFor(app).length);
        }

        function dynamicState(): string {
            var names = [];
            for (var i = 0; i < DockState.unpinnedRunningApps.length; i++)
                names.push(DockState.unpinnedRunningApps[i].name + "/" + DockState.unpinnedRunningApps[i].appId);
            var hasPinned = DockState.pinnedApps && DockState.pinnedApps.length > 0;
            return JSON.stringify({
                dynamic: names,
                minimized: DockState.minimizedClients,
                clarityWmAvailable: DockState.clarityWmAvailable,
                lastRestoreCmd: DockState.lastRestoreCmd,
                pinnedMin: hasPinned ? (DockState.minimizedFor(DockState.pinnedApps[0]) !== null) : false
            });
        }

        function windowsState(name: string): string {
            var app = DockState.appByName(name);
            var w = DockState.windowsFor(app);
            var out = [];
            for (var i = 0; i < w.length; i++) {
                out.push({
                    appId: w[i].appId || "",
                    title: w[i].title || "",
                    minimized: !!w[i].minimized,
                    activated: !!w[i].activated
                });
            }
            return JSON.stringify(out);
        }

        function preview(name: string): string {
            var app = DockState.appByName(name);
            var w = DockState.windowsFor(app);
            if (w.length === 0)
                return "no-windows";
            DockState.requestPreview(name, 960);
            return String(w.length);
        }

        function clearPreview(): void {
            DockState.clearPreview();
        }

        function peek(name: string): string {
            var app = DockState.appByName(name);
            var w = DockState.windowsFor(app);
            if (w.length === 0)
                return "no-windows";
            DockState.startPeek(w[0]);
            return JSON.stringify({
                title: DockState.peekTitle,
                x: DockState.peekX,
                y: DockState.peekY,
                width: DockState.peekW,
                height: DockState.peekH
            });
        }

        function clearPeek(): void {
            DockState.clearPeek();
        }

        function activate(name: string): string {
            var app = DockState.appByName(name);
            if (!app)
                return "unknown-app";
            return DockState.activateApp(app) ? "activated" : "no-windows";
        }

        function openMenu(name: string, x: string, y: string): string {
            var px = ipcRoot._parseFiniteNumber(x);
            var py = ipcRoot._parseFiniteNumber(y);
            if (isNaN(px)) px = 960;
            if (isNaN(py)) py = 1160;
            return DockState.openMenu(name, px, py) ? "open" : "unknown-app";
        }

        function closeMenu(): void {
            DockState.closeMenu();
        }

        function menuItems(name: string): string {
            return JSON.stringify(DockState.menuItems(name));
        }

        function menuAction(key: string): string {
            return DockState.runMenuAction(key) ? "ok" : "failed";
        }

        function minimize(name: string): string {
            var app = DockState.appByName(name);
            if (!app)
                return "unknown-app";
            return DockState.minimizeAll(app, DockState.activeWorkspaceId()) ? "minimized" : "failed";
        }

        function restoreLastOnActiveWs(): string {
            return DockState.restoreLastOnActiveWs() ? "restored" : "none";
        }

        function quit(name: string): string {
            var app = DockState.appByName(name);
            if (!app)
                return "unknown-app";
            return DockState.quitApp(app) ? "quitting" : "failed";
        }

        function closeWindow(addr: string): string {
            return DockState.closeWindow(addr, null) ? "closing" : "failed";
        }

        function bounce(name: string): string {
            DockState.bounce(name);
            return "bouncing";
        }

        function bounceClass(cls: string): string {
            return DockState.bounceForClass(cls) ? "bouncing" : "unknown-class";
        }
    }
}
