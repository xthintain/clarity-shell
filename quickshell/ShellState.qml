// ShellState.qml — cross-panel UI state with mutual exclusion (singleton).
pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io

// Root is an Item (not QtObject) so the FileView below can be a declared
// child: only Item's `data` default property accepts child objects.
Item {
    id: state
    width: 0
    height: 0

    // ScreenInfo matching Hyprland's currently focused monitor (falls back to
    // the first available screen). Popovers, OSD and toasts bind to this so
    // they appear on whichever monitor the user is working on, and geometry
    // math (`screen.width` / `height`) is accurate on frame 1.
    readonly property var focusedScreen: {
        var screens = Quickshell.screens;
        if (!screens || screens.length === 0)
            return null;
        var mon = Hyprland.focusedMonitor;
        if (mon && mon.name) {
            for (var i = 0; i < screens.length; i++) {
                if (screens[i] && screens[i].name === mon.name)
                    return screens[i];
            }
        }
        return screens[0];
    }

    // Optional screen override set when a Dock trigger opens a popover so
    // dock-clicked menus appear above the clicked Dock, while hotkey/IPC
    // opens follow `focusedScreen`. Cleared automatically when all popovers
    // close or if the screen is unplugged.
    property var _anchorScreen: null
    readonly property var popoverScreen: state.liveScreen(state._anchorScreen)

    // Return `screenObj` if it is still attached to the session, otherwise
    // fall back to the focused monitor. Protects Dock/Tray popups across
    // monitor hotplug/unplug so they never hold a dangling ScreenInfo.
    function liveScreen(screenObj) {
        if (screenObj) {
            var screens = Quickshell.screens;
            if (screens) {
                for (var i = 0; i < screens.length; i++) {
                    if (screens[i] === screenObj)
                        return screenObj;
                }
            }
        }
        return state.focusedScreen;
    }

    property bool controlCenterOpen: false
    property bool trayOpen: false
    property bool dndEnabled: false
    property bool notificationCenterOpen: false
    property bool locked: false
    property bool audioOpen: false
    property bool networkOpen: false
    property bool powerOpen: false
    property bool clipboardOpen: false
    property bool launcherOpen: false
    property bool settingsOpen: false

    // Legacy flag kept for settings.json compatibility. Finder and Settings
    // are native xdg-toplevel apps (clarity-files / clarity-settings) now, so
    // they move, stack, Alt-Tab and minimise like every other window.
    property bool finderOpen: false

    // ---- user preferences (mirrored into PersistentProperties by shell.qml) --
    property int dockIconSize: 32        // 20..48
    property int toastCount: 4           // 1..10 cards in the notification stack
    property bool use24h: true           // clock format in the dock / lock screen
    property string uiFont: "Inter"      // interface font family
    property string monoFont: "JetBrains Mono"
    property string cjkFont: ""          // CJK fallback font family ("" = system default)
    property string wallpaperPath: ""    // last wallpaper picked in Settings
    property string wallpaperDir: ""     // custom wallpaper directory ("" = default)
    property string finderPath: ""       // last directory browsed in Finder
    property string finderView: "grid"   // Finder view mode: "grid" | "list"
    property bool finderShowHidden: false
    property int keyRepeatRate: 25       // keys/sec
    property int keyRepeatDelay: 600     // ms before repeat starts
    property bool hasCustomKeyRepeat: false
    property string kbLayout: ""         // XKB keyboard layout ("" = compositor default)
    property bool hasCustomTouchpad: false
    property bool touchpadNaturalScroll: true
    property bool touchpadTapToClick: true
    property bool touchpadDisableWhileTyping: true
    property real pointerSensitivity: 0.0
    // Idle & sleep policy (seconds; 0 disables that stage)
    property bool idleEnabled: true
    property int idleDimTimeout: 1650
    property int idleLockTimeout: 1770
    property int idleDpmsTimeout: 1800
    property int idleSuspendTimeout: 3270
    property bool idleSuspendOnAc: false
    // JSON array of dock entries; "" = never customized (DockState defaults).
    property string pinnedDockApps: ""

    // ---- app update status (watched from clarity-updater state cache) ------
    property int pendingUpdatesCount: 0
    property string updatesCheckedAt: ""
    readonly property string _updatesStatusPath: {
        var xdg = String(Quickshell.env("XDG_STATE_HOME") || "").trim().replace(/\/+$/, "");
        if (xdg !== "")
            return xdg + "/clarity/updates-status.json";
        var home = String(Quickshell.env("HOME") || "").trim().replace(/\/+$/, "");
        if (home !== "")
            return home + "/.local/state/clarity/updates-status.json";
        return "";
    }

    function _parseUpdatesStatus(raw) {
        try {
            var text = String(raw || "").trim();
            if (text === "") {
                state.pendingUpdatesCount = 0;
                state.updatesCheckedAt = "";
                return;
            }
            var data = JSON.parse(text);
            if (!data || typeof data !== "object") {
                state.pendingUpdatesCount = 0;
                state.updatesCheckedAt = "";
                return;
            }
            var rawCount = data.pendingCount;
            var count = 0;
            if (typeof rawCount === "number" && isFinite(rawCount)
                    && Math.floor(rawCount) === rawCount && rawCount >= 0) {
                count = rawCount;
            } else if (typeof rawCount === "string" && /^\d+$/.test(rawCount.trim())) {
                count = parseInt(rawCount.trim(), 10);
            }
            state.pendingUpdatesCount = count;
            state.updatesCheckedAt = data.checkedAt ? String(data.checkedAt) : "";
        } catch (e) {
            console.warn("ShellState: failed to parse updates-status.json:", e);
        }
    }

    FileView {
        id: updatesFile
        path: state._updatesStatusPath
        watchChanges: true
        printErrors: false
        preload: true
        onLoaded: state._parseUpdatesStatus(updatesFile.text())
        onFileChanged: updatesFile.reload()
        onLoadFailed: function (error) {
            if (error === FileViewError.FileNotFound) {
                state.pendingUpdatesCount = 0;
                state.updatesCheckedAt = "";
                return;
            }
            console.warn("ShellState: transient updates-status.json load error:",
                FileViewError.toString(error), "— preserving prior status");
        }
    }

    // Recovery reload in case updates-status.json is created after boot or
    // replaced via atomic rename.
    Timer {
        id: updatesReloadTimer
        interval: 60000
        running: state._updatesStatusPath !== ""
        repeat: true
        onTriggered: updatesFile.reload()
    }

    // Emitted before an explicit shell reload so shell.qml flushes any debounced
    // settings write to disk synchronously before the QML tree tears down.
    signal flushSettingsRequested()
    signal touchpadBatchRequested(var batch)

    // True whenever any dismissible overlay popover is visible (used by MenuCatcher).
    readonly property bool anyPopoverOpen:
        controlCenterOpen || trayOpen || notificationCenterOpen
        || audioOpen || networkOpen || powerOpen
        || clipboardOpen || launcherOpen

    onAnyPopoverOpenChanged: {
        if (!anyPopoverOpen)
            state._anchorScreen = null;
    }

    function closeAll() {
        controlCenterOpen = false;
        trayOpen = false;
        notificationCenterOpen = false;
        audioOpen = false;
        networkOpen = false;
        powerOpen = false;
        clipboardOpen = false;
        launcherOpen = false;
        settingsOpen = false;
        _anchorScreen = null;
        TrayMenuState.closeMenu();
        DockState.closeMenu();
    }

    function openOnly(panelKey, screenObj) {
        var prevAnchor = state._anchorScreen;
        var wasAny = state.anyPopoverOpen;
        closeAll();
        if (screenObj !== undefined && screenObj !== null)
            state._anchorScreen = screenObj;
        else if (wasAny && prevAnchor)
            state._anchorScreen = prevAnchor;

        if (panelKey === "controlCenter")      controlCenterOpen = true;
        else if (panelKey === "tray")          trayOpen = true;
        else if (panelKey === "notifications") notificationCenterOpen = true;
        else if (panelKey === "audio")         audioOpen = true;
        else if (panelKey === "network")       networkOpen = true;
        else if (panelKey === "power")         powerOpen = true;
        else if (panelKey === "clipboard")     clipboardOpen = true;
        else if (panelKey === "launcher")      launcherOpen = true;
        else if (panelKey === "settings")      launchNativeApp("clarity-settings", []);
    }

    // Prefer ~/.local/bin/<bin>, fall back to PATH (e.g. /usr/bin), and
    // surface a notification instead of failing silently if absent.
    function launchNativeApp(bin, args) {
        var name = String(bin || "").trim();
        if (name === "")
            return;
        var argv = [
            "sh", "-c",
            "bin=\"$1\"; shift; "
            + "if [ -n \"${HOME:-}\" ] && [ -x \"$HOME/.local/bin/$bin\" ]; then exec \"$HOME/.local/bin/$bin\" \"$@\"; fi; "
            + "if command -v \"$bin\" >/dev/null 2>&1; then exec \"$bin\" \"$@\"; fi; "
            + "command -v notify-send >/dev/null 2>&1 && notify-send -u normal 'Clarity Shell' \"未找到应用：$bin\"; exit 127",
            "_", name
        ];
        for (var i = 0; i < (args || []).length; i++)
            argv.push(String(args[i]));
        Quickshell.execDetached(argv);
    }

    function toggleOnly(panelKey, screenObj) {
        if (panelKey === "settings") {
            // Native clarity-settings window manages its own lifecycle; always
            // delegate to openOnly() so settingsOpen never acts as a fake toggle.
            openOnly("settings", screenObj);
            return;
        }
        var wasOpen = false;
        if (panelKey === "controlCenter")      wasOpen = controlCenterOpen;
        else if (panelKey === "tray")          wasOpen = trayOpen;
        else if (panelKey === "notifications") wasOpen = notificationCenterOpen;
        else if (panelKey === "audio")         wasOpen = audioOpen;
        else if (panelKey === "network")       wasOpen = networkOpen;
        else if (panelKey === "power")         wasOpen = powerOpen;
        else if (panelKey === "clipboard")     wasOpen = clipboardOpen;
        else if (panelKey === "launcher")      wasOpen = launcherOpen;

        if (wasOpen)
            closeAll();
        else
            openOnly(panelKey, screenObj);
    }
}
