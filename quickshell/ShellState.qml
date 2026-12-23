// ShellState.qml — cross-panel UI state with mutual exclusion (singleton).
pragma Singleton
import QtQuick
import Quickshell

QtObject {
    id: state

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
    property int dockIconSize: 32        // 24..40
    property int toastCount: 4           // 2..8 cards in the notification stack
    property bool use24h: true           // clock format in the dock / lock screen
    property string uiFont: "Inter"      // interface font family
    property string monoFont: "JetBrains Mono"
    property string wallpaperPath: ""    // last wallpaper picked in Settings
    property string finderPath: ""       // last directory browsed in Finder
    property string finderView: "grid"   // Finder view mode: "grid" | "list"
    property bool finderShowHidden: false
    property int keyRepeatRate: 25       // keys/sec
    property int keyRepeatDelay: 600     // ms before repeat starts
    property bool hasCustomKeyRepeat: false
    // Idle & sleep policy (seconds; 0 disables that stage)
    property bool idleEnabled: true
    property int idleDimTimeout: 1650
    property int idleLockTimeout: 1770
    property int idleDpmsTimeout: 1800
    property int idleSuspendTimeout: 3270
    property bool idleSuspendOnAc: false
    // JSON array of dock entries; "" = never customized (DockState defaults).
    property string pinnedDockApps: ""

    // Emitted before an explicit shell reload so shell.qml flushes any debounced
    // settings write to disk synchronously before the QML tree tears down.
    signal flushSettingsRequested()

    // True whenever any dismissible overlay popover is visible (used by MenuCatcher).
    readonly property bool anyPopoverOpen:
        controlCenterOpen || trayOpen || notificationCenterOpen
        || audioOpen || networkOpen || powerOpen
        || clipboardOpen || launcherOpen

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
        TrayMenuState.closeMenu();
        DockState.closeMenu();
    }

    function openOnly(panelKey) {
        closeAll();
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

    function launchNativeApp(bin, args) {
        var h = String(Quickshell.env("HOME") || "");
        var argv = [h !== "" ? (h + "/.local/bin/" + bin) : bin];
        for (var i = 0; i < (args || []).length; i++)
            argv.push(String(args[i]));
        Quickshell.execDetached(argv);
    }

    function toggleOnly(panelKey) {
        var wasOpen = false;
        if (panelKey === "controlCenter")      wasOpen = controlCenterOpen;
        else if (panelKey === "tray")          wasOpen = trayOpen;
        else if (panelKey === "notifications") wasOpen = notificationCenterOpen;
        else if (panelKey === "audio")         wasOpen = audioOpen;
        else if (panelKey === "network")       wasOpen = networkOpen;
        else if (panelKey === "power")         wasOpen = powerOpen;
        else if (panelKey === "clipboard")     wasOpen = clipboardOpen;
        else if (panelKey === "launcher")      wasOpen = launcherOpen;
        else if (panelKey === "settings")      wasOpen = settingsOpen;

        if (wasOpen)
            closeAll();
        else
            openOnly(panelKey);
    }
}
