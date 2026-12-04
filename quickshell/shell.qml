// shell.qml — Clarity Shell v4 entry point.
// This file is ONLY a container: it instantiates surfaces, nothing else.
// Layout, colours and state live in panels/ and the Theme/Motion singletons.
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.Notifications
import "."

ShellRoot {
    id: root

    // ---- Persistence mirror ------------------------------------------------
    // PersistentProperties survives file-watch reload and soft reload. It
    // cannot itself be the ShellState singleton (a singleton whose root is a
    // PersistentProperties cannot declare extra properties), so this block
    // mirrors the fields:
    //   ShellState -> persist  via one-way Bindings (auto-save on change)
    //   persist -> ShellState  via onLoaded / onReloaded (restore)
    PersistentProperties {
        id: persist
        reloadableId: "clarity-shell-state"
        property bool controlCenterOpen: false
        property bool trayOpen: false
        property bool dndEnabled: false
        property bool notificationCenterOpen: false
        property bool audioOpen: false
        property bool networkOpen: false
        property bool powerOpen: false
        property bool clipboardOpen: false
        property bool launcherOpen: false
        property bool settingsOpen: false
        property bool finderOpen: false
        // Session lock must survive a soft reload: WlSessionLock is a
        // Reloadable, but its `locked` state is plain QML state otherwise.
        property bool locked: false
        // Appearance variant: dark / light / warm (see Theme.palettes).
        property string themeVariant: "dark"
        // Settings panel preferences.
        property int dockIconSize: 32
        property int toastCount: 4
        property bool use24h: true
        property string uiFont: "Inter"
        property string monoFont: "JetBrains Mono"
        property string wallpaperPath: ""
        property string finderPath: ""
        property string finderView: "grid"
        property bool finderShowHidden: false
        property int keyRepeatRate: 25
        property int keyRepeatDelay: 600
        // Full dock pinned list (JSON); "" keeps DockState's built-in set.
        property string pinnedDockApps: ""

        onLoaded:   root.applyPersisted()
        onReloaded: root.applyPersisted()
    }

    Binding { target: persist; property: "controlCenterOpen";       value: ShellState.controlCenterOpen }
    Binding { target: persist; property: "trayOpen";                value: ShellState.trayOpen }
    Binding { target: persist; property: "dndEnabled";              value: ShellState.dndEnabled }
    Binding { target: persist; property: "notificationCenterOpen";  value: ShellState.notificationCenterOpen }
    Binding { target: persist; property: "audioOpen";               value: ShellState.audioOpen }
    Binding { target: persist; property: "networkOpen";             value: ShellState.networkOpen }
    Binding { target: persist; property: "powerOpen";               value: ShellState.powerOpen }
    Binding { target: persist; property: "clipboardOpen";           value: ShellState.clipboardOpen }
    Binding { target: persist; property: "launcherOpen";            value: ShellState.launcherOpen }
    Binding { target: persist; property: "settingsOpen";            value: ShellState.settingsOpen }
    Binding { target: persist; property: "finderOpen";              value: ShellState.finderOpen }
    Binding { target: persist; property: "locked";                  value: LockState.locked }
    Binding { target: persist; property: "themeVariant";            value: Theme.variant }
    Binding { target: persist; property: "dockIconSize";            value: ShellState.dockIconSize }
    Binding { target: persist; property: "toastCount";              value: ShellState.toastCount }
    Binding { target: persist; property: "use24h";                  value: ShellState.use24h }
    Binding { target: persist; property: "uiFont";                  value: ShellState.uiFont }
    Binding { target: persist; property: "monoFont";                value: ShellState.monoFont }
    Binding { target: persist; property: "wallpaperPath";           value: ShellState.wallpaperPath }
    Binding { target: persist; property: "finderPath";              value: ShellState.finderPath }
    Binding { target: persist; property: "finderView";              value: ShellState.finderView }
    Binding { target: persist; property: "finderShowHidden";        value: ShellState.finderShowHidden }
    Binding { target: persist; property: "keyRepeatRate";           value: ShellState.keyRepeatRate }
    Binding { target: persist; property: "keyRepeatDelay";          value: ShellState.keyRepeatDelay }
    Binding { target: persist; property: "pinnedDockApps";          value: ShellState.pinnedDockApps }

    // Settings -> live UI. Theme.dockIconSize drives every dock metric;
    // NotificationStore.maxToasts is how many cards the stack draws.
    Binding { target: Theme;              property: "dockIconSize"; value: ShellState.dockIconSize }
    Binding { target: NotificationStore;  property: "maxToasts";    value: ShellState.toastCount }
    Binding { target: Theme;              property: "fontFamily";   value: ShellState.uiFont }
    Binding { target: Theme;              property: "monoFamily";   value: ShellState.monoFont }

    function applyPersisted() {
        ShellState.controlCenterOpen       = persist.controlCenterOpen;
        ShellState.trayOpen                = persist.trayOpen;
        ShellState.dndEnabled              = persist.dndEnabled;
        ShellState.notificationCenterOpen  = persist.notificationCenterOpen;
        ShellState.audioOpen               = persist.audioOpen;
        ShellState.networkOpen             = persist.networkOpen;
        ShellState.powerOpen               = persist.powerOpen;
        ShellState.clipboardOpen           = persist.clipboardOpen;
        ShellState.launcherOpen            = persist.launcherOpen;
        ShellState.settingsOpen            = persist.settingsOpen;
        ShellState.finderOpen              = persist.finderOpen;
        ShellState.finderPath              = persist.finderPath;
        ShellState.finderView              = persist.finderView === "list" ? "list" : "grid";
        ShellState.finderShowHidden        = persist.finderShowHidden;
        // Restore the lock after a reload: without this a soft reload while
        // locked would drop the lock surface and leave the session open.
        if (persist.locked && !LockState.locked)
            LockState.lock();
        // Restore the saved appearance (ignore anything not in the palette set).
        if (Theme.palettes[persist.themeVariant] !== undefined)
            Theme.variant = persist.themeVariant;
        ShellState.dockIconSize = Math.max(20, Math.min(48, persist.dockIconSize));
        ShellState.toastCount   = Math.max(1, Math.min(10, persist.toastCount));
        ShellState.use24h       = persist.use24h;
        if (persist.uiFont !== "")   ShellState.uiFont = persist.uiFont;
        if (persist.monoFont !== "") ShellState.monoFont = persist.monoFont;
        ShellState.wallpaperPath = persist.wallpaperPath;
        ShellState.keyRepeatRate  = Math.max(10, Math.min(80, persist.keyRepeatRate));
        ShellState.keyRepeatDelay = Math.max(100, Math.min(1000, persist.keyRepeatDelay));
        ShellState.pinnedDockApps = persist.pinnedDockApps;
        // Restore compositor-side preferences once the saved values are in.
        root.applyWallpaper();
        root.applyKeyRepeat();
    }

    // Re-apply a wallpaper picked in Settings (hyprpaper IPC, every monitor).
    function applyWallpaper() {
        if (ShellState.wallpaperPath === "")
            return;
        Quickshell.execDetached(["sh", "-c",
            "for m in $(hyprctl monitors -j | jq -r '.[].name'); do "
            + "hyprctl hyprpaper wallpaper \"$m,$1\" >/dev/null 2>&1; done",
            "_", ShellState.wallpaperPath]);
    }

    // Keyboard repeat is a compositor setting; keep it in sync at startup.
    function applyKeyRepeat() {
        Quickshell.execDetached(["hyprctl", "eval",
            "hl.config({input={repeat_rate=" + ShellState.keyRepeatRate
            + ",repeat_delay=" + ShellState.keyRepeatDelay + "}})"]);
    }

    // ---- kitty frame follows the terminal theme -----------------------------
    // The frame is drawn by hyprbars in the compositor, so the shell pushes the
    // background/foreground parsed from kitty.conf (KittyTheme) through the Lua
    // config API (0.57 rejects `hyprctl keyword plugin:…` as unknown).
    // set_title(nil) damages every bar, so open windows repaint immediately.
    function syncBarTheme() {
        Quickshell.execDetached(["hyprctl", "eval",
            "if hl.plugin and hl.plugin.hyprbars then "
            + "hl.config({plugin={hyprbars={bar_color=\"" + KittyTheme.barColor +
            "\", [\"col.text\"]=\"" + KittyTheme.barText + "\"}}}); "
            + "pcall(function() hl.plugin.hyprbars.set_title(\"class:kitty\") end) end"]);
    }

    Component.onCompleted: root.syncBarTheme()

    Connections {
        target: KittyTheme
        function onGenerationChanged() { root.syncBarTheme(); }
    }

    // ---- Notification server -----------------------------------------------
    // Owns org.freedesktop.Notifications (replaces swaync). keepOnReload keeps
    // the tracked notification list alive across a soft reload.
    NotificationServer {
        id: notifications

        keepOnReload: true
        persistenceSupported: true
        bodySupported: true
        bodyMarkupSupported: false
        imageSupported: true
        actionsSupported: true
        actionIconsSupported: false
        // Required for sendInlineReply() (WeChat / Telegram / Discord).
        inlineReplySupported: true

        onNotification: function (ntf) {
            NotificationStore.add(ntf);
        }
    }

    // Every panel is a separate layer surface; shell.qml just mounts them.
    Dock {}
    ControlCenter {}
    Notifications {}
    NotificationCenter {}
    Osd {}
    MediaCard {}
    AudioPanel {}
    NetworkPanel {}
    PowerPanel {}
    TrayPopup {}
    TrayMenuPopup {}
    TraySubmenuPopup {}
    ClipboardPanel {}
    ScreenshotOverlay {}
    Launcher {}
    Switcher {}
    LockScreen {}
    DockPreview {}
    MenuCatcher {}
    DockMenu {}
    SettingsPanel {}
    Finder {}
    SettingsDragLayer {}

    // Idle policy engine. IdleState is a *singleton* (pragma Singleton), so it
    // cannot be instantiated as a child object -- but QML singletons are only
    // created on first reference. Binding it to a property here forces the
    // creation at startup, so the IdleMonitor / 1s ticker are live from boot
    // instead of waiting for the first `qs ipc call idle ...`.
    readonly property var idleEngine: IdleState

    // IPC control plane (qs ipc call <target> <fn>)
    Ipc {}
}
