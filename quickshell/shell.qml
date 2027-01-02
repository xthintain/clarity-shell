// shell.qml — Clarity Shell v4 entry point.
// This file is ONLY a container: it instantiates surfaces, nothing else.
// Layout, colours and state live in panels/ and the Theme/Motion singletons.
import QtQuick
import Quickshell
import Quickshell.Hyprland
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
        property string cjkFont: ""
        property string wallpaperPath: ""
        property string wallpaperDir: ""
        property string finderPath: ""
        property string finderView: "grid"
        property bool finderShowHidden: false
        property int keyRepeatRate: 25
        property int keyRepeatDelay: 600
        property bool hasCustomKeyRepeat: false
        property string kbLayout: ""
        property bool hasCustomTouchpad: false
        property bool touchpadNaturalScroll: true
        property bool touchpadTapToClick: true
        property bool touchpadDisableWhileTyping: true
        property real pointerSensitivity: 0.0
        property bool idleEnabled: true
        property int idleDimTimeout: 1650
        property int idleLockTimeout: 1770
        property int idleDpmsTimeout: 1800
        property int idleSuspendTimeout: 3270
        property bool idleSuspendOnAc: false
        // Full dock pinned list (JSON); "" keeps DockState's built-in set.
        property string pinnedDockApps: ""

        onLoaded:   { root.applyPersisted(false); root._persistReady = true; }
        onReloaded: { root.applyPersisted(true);  root._persistReady = true; }
    }

    property bool _persistReady: false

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
    Binding { target: persist; property: "locked";                  value: LockState.locked; when: root._persistReady }
    Binding { target: persist; property: "themeVariant";            value: Theme.variant }
    Binding { target: persist; property: "dockIconSize";            value: ShellState.dockIconSize }
    Binding { target: persist; property: "toastCount";              value: ShellState.toastCount }
    Binding { target: persist; property: "use24h";                  value: ShellState.use24h }
    Binding { target: persist; property: "uiFont";                  value: ShellState.uiFont }
    Binding { target: persist; property: "monoFont";                value: ShellState.monoFont }
    Binding { target: persist; property: "cjkFont";                 value: ShellState.cjkFont }
    Binding { target: persist; property: "wallpaperPath";           value: ShellState.wallpaperPath }
    Binding { target: persist; property: "wallpaperDir";            value: ShellState.wallpaperDir }
    Binding { target: persist; property: "finderPath";              value: ShellState.finderPath }
    Binding { target: persist; property: "finderView";              value: ShellState.finderView }
    Binding { target: persist; property: "finderShowHidden";        value: ShellState.finderShowHidden }
    Binding { target: persist; property: "keyRepeatRate";           value: ShellState.keyRepeatRate }
    Binding { target: persist; property: "keyRepeatDelay";          value: ShellState.keyRepeatDelay }
    Binding { target: persist; property: "hasCustomKeyRepeat";      value: ShellState.hasCustomKeyRepeat }
    Binding { target: persist; property: "kbLayout";                value: ShellState.kbLayout }
    Binding { target: persist; property: "hasCustomTouchpad";       value: ShellState.hasCustomTouchpad }
    Binding { target: persist; property: "touchpadNaturalScroll";   value: ShellState.touchpadNaturalScroll }
    Binding { target: persist; property: "touchpadTapToClick";      value: ShellState.touchpadTapToClick }
    Binding { target: persist; property: "touchpadDisableWhileTyping"; value: ShellState.touchpadDisableWhileTyping }
    Binding { target: persist; property: "pointerSensitivity";      value: ShellState.pointerSensitivity }
    Binding { target: persist; property: "idleEnabled";             value: ShellState.idleEnabled }
    Binding { target: persist; property: "idleDimTimeout";          value: ShellState.idleDimTimeout }
    Binding { target: persist; property: "idleLockTimeout";         value: ShellState.idleLockTimeout }
    Binding { target: persist; property: "idleDpmsTimeout";         value: ShellState.idleDpmsTimeout }
    Binding { target: persist; property: "idleSuspendTimeout";      value: ShellState.idleSuspendTimeout }
    Binding { target: persist; property: "idleSuspendOnAc";         value: ShellState.idleSuspendOnAc }
    Binding { target: persist; property: "pinnedDockApps";          value: ShellState.pinnedDockApps }

    // Settings -> live UI. Theme.dockIconSize drives every dock metric;
    // NotificationStore.maxToasts is how many cards the stack draws.
    Binding { target: Theme;              property: "dockIconSize"; value: ShellState.dockIconSize }
    Binding { target: NotificationStore;  property: "maxToasts";    value: ShellState.toastCount }
    Binding { target: Theme;              property: "fontFamily";   value: ShellState.uiFont }
    Binding { target: Theme;              property: "monoFamily";   value: ShellState.monoFont }

    // ---- Disk persistence (${XDG_CONFIG_HOME:-~/.config}/clarity-shell/settings.json) ----
    readonly property string homeDir: String(Quickshell.env("HOME") || "")
    readonly property string configBase: {
        var xdg = String(Quickshell.env("XDG_CONFIG_HOME") || "");
        if (xdg !== "")
            return xdg;
        return root.homeDir !== "" ? (root.homeDir + "/.config") : "/tmp";
    }
    readonly property string settingsDir: root.configBase + "/clarity-shell"
    readonly property string settingsPath: root.settingsDir + "/settings.json"

    property bool _restoringSettings: false
    property bool _diskLoaded: false
    property bool _reloaded: false
    property bool _settingsSaveDirty: false
    property string _pendingSettingsJson: ""

    FileView {
        id: settingsFile
        path: root.settingsPath
        printErrors: false
        preload: true
        onLoaded: root.loadSettingsFromDisk(settingsFile.text())
        onLoadFailed: {
            root._diskLoaded = true;
        }
    }

    Timer {
        id: settingsSaveTimer
        interval: 150
        repeat: false
        onTriggered: root.flushSettingsSave()
    }

    Process {
        id: settingsWriter
        stdinEnabled: true
        command: ["sh", "-c",
            "mkdir -p \"$1\" || exit 1; "
            + "IFS= read -r data || exit 1; "
            + "tmp=\"$2.tmp.$$\"; "
            + "trap 'rm -f \"$tmp\"' EXIT; "
            + "trap 'exit 130' INT; trap 'exit 143' TERM; trap 'exit 129' HUP; "
            + "if command -v flock >/dev/null 2>&1; then "
            + "  exec 9>\"$2.lock\" || exit 1; "
            + "  flock -x 9 || exit 1; "
            + "fi; "
            + "printf '%s\\n' \"$data\" > \"$tmp\" && mv -f \"$tmp\" \"$2\"",
            "_", root.settingsDir, root.settingsPath]
        onStarted: settingsWriter.write(root._pendingSettingsJson + "\n")
        onExited: function (code) {
            if (code !== 0)
                console.warn("settings.json save failed with exit", code);
            if (root._settingsSaveDirty) {
                root._settingsSaveDirty = false;
                root.flushSettingsSave();
            }
        }
    }

    function buildSettingsPayload() {
        return JSON.stringify({
            themeVariant: Theme.variant,
            dndEnabled: ShellState.dndEnabled,
            dockIconSize: ShellState.dockIconSize,
            toastCount: ShellState.toastCount,
            use24h: ShellState.use24h,
            uiFont: ShellState.uiFont,
            monoFont: ShellState.monoFont,
            cjkFont: ShellState.cjkFont,
            wallpaperPath: ShellState.wallpaperPath,
            wallpaperDir: ShellState.wallpaperDir,
            finderPath: ShellState.finderPath,
            finderView: ShellState.finderView,
            finderShowHidden: ShellState.finderShowHidden,
            keyRepeatRate: ShellState.keyRepeatRate,
            keyRepeatDelay: ShellState.keyRepeatDelay,
            hasCustomKeyRepeat: ShellState.hasCustomKeyRepeat,
            kbLayout: ShellState.kbLayout,
            hasCustomTouchpad: ShellState.hasCustomTouchpad,
            touchpadNaturalScroll: ShellState.touchpadNaturalScroll,
            touchpadTapToClick: ShellState.touchpadTapToClick,
            touchpadDisableWhileTyping: ShellState.touchpadDisableWhileTyping,
            pointerSensitivity: ShellState.pointerSensitivity,
            idleEnabled: ShellState.idleEnabled,
            idleDimTimeout: ShellState.idleDimTimeout,
            idleLockTimeout: ShellState.idleLockTimeout,
            idleDpmsTimeout: ShellState.idleDpmsTimeout,
            idleSuspendTimeout: ShellState.idleSuspendTimeout,
            idleSuspendOnAc: ShellState.idleSuspendOnAc,
            pinnedDockApps: ShellState.pinnedDockApps
        });
    }

    function scheduleSettingsSave() {
        if (root._restoringSettings || !root._diskLoaded)
            return;
        settingsSaveTimer.restart();
    }

    function saveSettingsNow() {
        if (root._restoringSettings || !root._diskLoaded)
            return;
        settingsSaveTimer.stop();
        root.flushSettingsSave();
    }

    function flushSettingsSave() {
        var payload = root.buildSettingsPayload();
        if (settingsWriter.running) {
            root._settingsSaveDirty = true;
            return;
        }
        root._pendingSettingsJson = payload;
        settingsWriter.running = true;
    }

    // Detached atomic write used right before a reload or teardown so a pending
    // save cannot be aborted when the QML tree shuts down.
    function flushSettingsDetached() {
        if (!root._diskLoaded)
            return;
        settingsSaveTimer.stop();
        var payload = root.buildSettingsPayload();
        Quickshell.execDetached(["sh", "-c",
            "mkdir -p \"$1\" || exit 1; "
            + "tmp=\"$2.tmp.$$\"; "
            + "trap 'rm -f \"$tmp\"' EXIT; "
            + "trap 'exit 130' INT; trap 'exit 143' TERM; trap 'exit 129' HUP; "
            + "if command -v flock >/dev/null 2>&1; then "
            + "  exec 9>\"$2.lock\" || exit 1; "
            + "  flock -x 9 || exit 1; "
            + "fi; "
            + "printf '%s\\n' \"$3\" > \"$tmp\" && mv -f \"$tmp\" \"$2\"",
            "_", root.settingsDir, root.settingsPath, payload]);
    }

    function loadSettingsFromDisk(text) {
        if (root._reloaded) {
            root._diskLoaded = true;
            return;
        }
        var data = null;
        try {
            data = JSON.parse(String(text || ""));
        } catch (e) {
            root._diskLoaded = true;
            return;
        }
        if (!data || typeof data !== "object") {
            root._diskLoaded = true;
            return;
        }

        root._restoringSettings = true;
        if (typeof data.themeVariant === "string" && Theme.palettes[data.themeVariant] !== undefined)
            Theme.variant = data.themeVariant;
        if (typeof data.dndEnabled === "boolean")
            ShellState.dndEnabled = data.dndEnabled;
        if (typeof data.dockIconSize === "number" && isFinite(data.dockIconSize))
            ShellState.dockIconSize = Math.max(20, Math.min(48, Math.round(data.dockIconSize)));
        if (typeof data.toastCount === "number" && isFinite(data.toastCount))
            ShellState.toastCount = Math.max(1, Math.min(10, Math.round(data.toastCount)));
        if (typeof data.use24h === "boolean")
            ShellState.use24h = data.use24h;
        if (typeof data.uiFont === "string" && data.uiFont !== "")
            ShellState.uiFont = data.uiFont;
        if (typeof data.monoFont === "string" && data.monoFont !== "")
            ShellState.monoFont = data.monoFont;
        if (typeof data.cjkFont === "string")
            ShellState.cjkFont = data.cjkFont.trim();
        if (typeof data.wallpaperPath === "string")
            ShellState.wallpaperPath = data.wallpaperPath;
        if (typeof data.wallpaperDir === "string")
            ShellState.wallpaperDir = data.wallpaperDir.trim();
        if (typeof data.finderPath === "string")
            ShellState.finderPath = data.finderPath;
        if (data.finderView === "list" || data.finderView === "grid")
            ShellState.finderView = data.finderView;
        if (typeof data.finderShowHidden === "boolean")
            ShellState.finderShowHidden = data.finderShowHidden;
        if (typeof data.keyRepeatRate === "number" && isFinite(data.keyRepeatRate))
            ShellState.keyRepeatRate = Math.max(10, Math.min(80, Math.round(data.keyRepeatRate)));
        if (typeof data.keyRepeatDelay === "number" && isFinite(data.keyRepeatDelay))
            ShellState.keyRepeatDelay = Math.max(100, Math.min(1000, Math.round(data.keyRepeatDelay)));
        if (typeof data.hasCustomKeyRepeat === "boolean")
            ShellState.hasCustomKeyRepeat = data.hasCustomKeyRepeat;
        if (typeof data.kbLayout === "string") {
            ShellState.kbLayout = root._normalizeKbLayout(data.kbLayout);
        }
        if (typeof data.hasCustomTouchpad === "boolean")
            ShellState.hasCustomTouchpad = data.hasCustomTouchpad;
        if (typeof data.touchpadNaturalScroll === "boolean")
            ShellState.touchpadNaturalScroll = data.touchpadNaturalScroll;
        if (typeof data.touchpadTapToClick === "boolean")
            ShellState.touchpadTapToClick = data.touchpadTapToClick;
        if (typeof data.touchpadDisableWhileTyping === "boolean")
            ShellState.touchpadDisableWhileTyping = data.touchpadDisableWhileTyping;
        if (typeof data.pointerSensitivity === "number" && isFinite(data.pointerSensitivity))
            ShellState.pointerSensitivity = Math.round(Math.max(-1.0, Math.min(1.0, data.pointerSensitivity)) * 100) / 100;
        if (typeof data.idleEnabled === "boolean")
            ShellState.idleEnabled = data.idleEnabled;
        if (typeof data.idleDimTimeout === "number" && isFinite(data.idleDimTimeout))
            ShellState.idleDimTimeout = Math.max(0, Math.min(86400, Math.round(data.idleDimTimeout)));
        if (typeof data.idleLockTimeout === "number" && isFinite(data.idleLockTimeout))
            ShellState.idleLockTimeout = Math.max(0, Math.min(86400, Math.round(data.idleLockTimeout)));
        if (typeof data.idleDpmsTimeout === "number" && isFinite(data.idleDpmsTimeout))
            ShellState.idleDpmsTimeout = Math.max(0, Math.min(86400, Math.round(data.idleDpmsTimeout)));
        if (typeof data.idleSuspendTimeout === "number" && isFinite(data.idleSuspendTimeout))
            ShellState.idleSuspendTimeout = Math.max(0, Math.min(86400, Math.round(data.idleSuspendTimeout)));
        if (typeof data.idleSuspendOnAc === "boolean")
            ShellState.idleSuspendOnAc = data.idleSuspendOnAc;
        if (typeof data.pinnedDockApps === "string")
            ShellState.pinnedDockApps = data.pinnedDockApps;
        root._restoringSettings = false;
        root._diskLoaded = true;

        root.applyIdlePolicy();
        root.applyWallpaper();
        if (ShellState.hasCustomKeyRepeat)
            root.applyKeyRepeat();
        if (ShellState.kbLayout !== "")
            root.applyKbLayout();
        if (ShellState.hasCustomTouchpad)
            root.applyTouchpadPrefs();
        root.syncBarTheme();
    }

    Connections {
        target: Theme
        function onVariantChanged() { root.saveSettingsNow(); }
    }

    Connections {
        target: ShellState
        function onDndEnabledChanged()       { root.saveSettingsNow(); }
        function onDockIconSizeChanged()     { root.scheduleSettingsSave(); }
        function onToastCountChanged()       { root.scheduleSettingsSave(); }
        function onUse24hChanged()           { root.saveSettingsNow(); }
        function onUiFontChanged()           { root.saveSettingsNow(); }
        function onMonoFontChanged()         { root.saveSettingsNow(); }
        function onCjkFontChanged()          { root.saveSettingsNow(); }
        function onWallpaperPathChanged()    { root.saveSettingsNow(); }
        function onWallpaperDirChanged()     { root.saveSettingsNow(); }
        function onFinderPathChanged()       { root.saveSettingsNow(); }
        function onFinderViewChanged()       { root.saveSettingsNow(); }
        function onFinderShowHiddenChanged() { root.saveSettingsNow(); }
        function onPinnedDockAppsChanged()   { root.saveSettingsNow(); }
        function onIdleEnabledChanged()      { root.applyIdlePolicy(); root.saveSettingsNow(); }
        function onIdleDimTimeoutChanged()   { root.applyIdlePolicy(); root.saveSettingsNow(); }
        function onIdleLockTimeoutChanged()  { root.applyIdlePolicy(); root.saveSettingsNow(); }
        function onIdleDpmsTimeoutChanged()  { root.applyIdlePolicy(); root.saveSettingsNow(); }
        function onIdleSuspendTimeoutChanged() { root.applyIdlePolicy(); root.saveSettingsNow(); }
        function onIdleSuspendOnAcChanged()  { root.applyIdlePolicy(); root.saveSettingsNow(); }
        function onKeyRepeatRateChanged() {
            if (!root._restoringSettings && root._diskLoaded) {
                ShellState.hasCustomKeyRepeat = true;
                keyRepeatApplyTimer.restart();
            }
            root.scheduleSettingsSave();
        }
        function onKeyRepeatDelayChanged() {
            if (!root._restoringSettings && root._diskLoaded) {
                ShellState.hasCustomKeyRepeat = true;
                keyRepeatApplyTimer.restart();
            }
            root.scheduleSettingsSave();
        }
        function onKbLayoutChanged() {
            if (!root._restoringSettings && root._diskLoaded && ShellState.kbLayout !== "")
                root.applyKbLayout();
            root.saveSettingsNow();
        }
        function onTouchpadNaturalScrollChanged() {
            if (!root._restoringSettings && root._diskLoaded) {
                ShellState.hasCustomTouchpad = true;
                touchpadApplyTimer.restart();
            }
            root.saveSettingsNow();
        }
        function onTouchpadTapToClickChanged() {
            if (!root._restoringSettings && root._diskLoaded) {
                ShellState.hasCustomTouchpad = true;
                touchpadApplyTimer.restart();
            }
            root.saveSettingsNow();
        }
        function onTouchpadDisableWhileTypingChanged() {
            if (!root._restoringSettings && root._diskLoaded) {
                ShellState.hasCustomTouchpad = true;
                touchpadApplyTimer.restart();
            }
            root.saveSettingsNow();
        }
        function onPointerSensitivityChanged() {
            if (!root._restoringSettings && root._diskLoaded) {
                ShellState.hasCustomTouchpad = true;
                touchpadApplyTimer.restart();
            }
            root.scheduleSettingsSave();
        }
        function onTouchpadBatchRequested(batch) {
            if (!batch || typeof batch !== "object")
                return;
            var prevRestoring = root._restoringSettings;
            root._restoringSettings = true;
            var changed = false;
            if (Object.prototype.hasOwnProperty.call(batch, "touchpadNaturalScroll")) {
                ShellState.touchpadNaturalScroll = batch.touchpadNaturalScroll;
                changed = true;
            }
            if (Object.prototype.hasOwnProperty.call(batch, "touchpadTapToClick")) {
                ShellState.touchpadTapToClick = batch.touchpadTapToClick;
                changed = true;
            }
            if (Object.prototype.hasOwnProperty.call(batch, "touchpadDisableWhileTyping")) {
                ShellState.touchpadDisableWhileTyping = batch.touchpadDisableWhileTyping;
                changed = true;
            }
            if (Object.prototype.hasOwnProperty.call(batch, "pointerSensitivity")) {
                ShellState.pointerSensitivity = batch.pointerSensitivity;
                changed = true;
            }
            if (changed)
                ShellState.hasCustomTouchpad = true;
            root._restoringSettings = prevRestoring;
            if (changed && !root._restoringSettings && root._diskLoaded) {
                touchpadApplyTimer.restart();
                root.saveSettingsNow();
            }
        }
        function onFlushSettingsRequested() {
            root.flushSettingsDetached();
        }
    }

    function applyPersisted(isReload) {
        if (isReload) {
            root._reloaded = true;
            root._diskLoaded = true;
        } else if (root._diskLoaded) {
            // Disk settings already won on cold start; do not overwrite with defaults.
            return;
        }

        root._restoringSettings = true;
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
        ShellState.cjkFont = persist.cjkFont;
        ShellState.wallpaperPath = persist.wallpaperPath;
        ShellState.wallpaperDir = persist.wallpaperDir;
        ShellState.keyRepeatRate  = Math.max(10, Math.min(80, persist.keyRepeatRate));
        ShellState.keyRepeatDelay = Math.max(100, Math.min(1000, persist.keyRepeatDelay));
        ShellState.hasCustomKeyRepeat = persist.hasCustomKeyRepeat;
        ShellState.kbLayout = persist.kbLayout;
        ShellState.hasCustomTouchpad = persist.hasCustomTouchpad;
        ShellState.touchpadNaturalScroll = persist.touchpadNaturalScroll;
        ShellState.touchpadTapToClick = persist.touchpadTapToClick;
        ShellState.touchpadDisableWhileTyping = persist.touchpadDisableWhileTyping;
        ShellState.pointerSensitivity = Math.round(Math.max(-1.0, Math.min(1.0, persist.pointerSensitivity)) * 100) / 100;
        ShellState.idleEnabled        = persist.idleEnabled;
        ShellState.idleDimTimeout     = Math.max(0, Math.min(86400, persist.idleDimTimeout));
        ShellState.idleLockTimeout    = Math.max(0, Math.min(86400, persist.idleLockTimeout));
        ShellState.idleDpmsTimeout    = Math.max(0, Math.min(86400, persist.idleDpmsTimeout));
        ShellState.idleSuspendTimeout = Math.max(0, Math.min(86400, persist.idleSuspendTimeout));
        ShellState.idleSuspendOnAc    = persist.idleSuspendOnAc;
        ShellState.pinnedDockApps = persist.pinnedDockApps;
        root._restoringSettings = false;

        // Restore compositor-side preferences only when explicitly configured.
        root.applyIdlePolicy();
        root.applyWallpaper();
        if (ShellState.hasCustomKeyRepeat)
            root.applyKeyRepeat();
        if (ShellState.kbLayout !== "")
            root.applyKbLayout();
        if (ShellState.hasCustomTouchpad)
            root.applyTouchpadPrefs();
        root.syncBarTheme();
        // After a soft reload, re-sync persisted RAM state to disk in case a
        // change happened right before reload and missed its timer.
        if (isReload)
            root.scheduleSettingsSave();
    }

    function applyIdlePolicy() {
        IdleState.enabled = ShellState.idleEnabled;
        IdleState.setSuspendOnAc(ShellState.idleSuspendOnAc);
        IdleState.configure(
            ShellState.idleDimTimeout,
            ShellState.idleLockTimeout,
            ShellState.idleDpmsTimeout,
            ShellState.idleSuspendTimeout
        );
    }

    // Re-apply a wallpaper picked in Settings (hyprpaper IPC, every monitor).
    // Uses Quickshell.screens directly (no jq dependency) with bounded retries
    // in case hyprpaper is still initializing at login.
    property int _wallpaperRetries: 0
    readonly property int _wallpaperMaxRetries: 4

    Process {
        id: wallpaperProc
        command: ["sh", "-c", "true"]
        onExited: function (code) {
            if (code !== 0 && ShellState.wallpaperPath !== ""
                && root._wallpaperRetries < root._wallpaperMaxRetries) {
                root._wallpaperRetries += 1;
                wallpaperRetryTimer.restart();
            }
        }
    }

    Timer {
        id: wallpaperRetryTimer
        interval: 800
        repeat: false
        onTriggered: root._runWallpaperApply()
    }

    function _runWallpaperApply() {
        var wp = ShellState.wallpaperPath;
        if (wp === "")
            return;
        var names = [];
        var screens = Quickshell.screens;
        if (screens) {
            for (var i = 0; i < screens.length; i++) {
                if (screens[i] && screens[i].name)
                    names.push(String(screens[i].name));
            }
        }
        if (names.length === 0) {
            if (root._wallpaperRetries < root._wallpaperMaxRetries) {
                root._wallpaperRetries += 1;
                wallpaperRetryTimer.restart();
            }
            return;
        }
        wallpaperProc.running = false;
        wallpaperProc.command = ["sh", "-c",
            "wp=\"$1\"; shift; ok=0; "
            + "for m in \"$@\"; do hyprctl hyprpaper wallpaper \"$m,$wp\" >/dev/null 2>&1 || ok=1; done; "
            + "exit $ok",
            "_", wp].concat(names);
        wallpaperProc.running = true;
    }

    function applyWallpaper() {
        wallpaperRetryTimer.stop();
        root._wallpaperRetries = 0;
        root._runWallpaperApply();
    }

    // Keyboard repeat is a compositor setting; only pushed when customized.
    Timer {
        id: keyRepeatApplyTimer
        interval: 80
        repeat: false
        onTriggered: root.applyKeyRepeat()
    }

    function applyKeyRepeat() {
        Quickshell.execDetached(["hyprctl", "eval",
            "hl.config({input={repeat_rate=" + ShellState.keyRepeatRate
            + ",repeat_delay=" + ShellState.keyRepeatDelay + "}})"]);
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
                return "";
            out.push(seg);
        }
        return out.join(",");
    }

    function applyKbLayout() {
        var kb = root._normalizeKbLayout(ShellState.kbLayout);
        if (kb === "")
            return;
        Quickshell.execDetached(["hyprctl", "eval",
            "hl.config({input={kb_layout=\"" + kb + "\"}})"]);
    }

    // Hyprland resets runtime `hl.config(...)` overrides on `hyprctl reload`;
    // re-apply persisted compositor preferences once the reload finishes.
    Timer {
        id: configReloadTimer
        interval: 150
        repeat: false
        onTriggered: {
            if (!root._diskLoaded && !root._reloaded)
                return;
            if (ShellState.hasCustomKeyRepeat)
                root.applyKeyRepeat();
            if (ShellState.kbLayout !== "")
                root.applyKbLayout();
            if (ShellState.hasCustomTouchpad)
                root.applyTouchpadPrefs();
            root.syncBarTheme();
        }
    }

    Connections {
        target: Hyprland
        function onRawEvent(event) {
            if (String(event.name || "") === "configreloaded")
                configReloadTimer.restart();
        }
    }

    Timer {
        id: touchpadApplyTimer
        interval: 80
        repeat: false
        onTriggered: root.applyTouchpadPrefs()
    }

    function applyTouchpadPrefs() {
        var sens = Math.round(Math.max(-1.0, Math.min(1.0, ShellState.pointerSensitivity)) * 100) / 100;
        var nat = ShellState.touchpadNaturalScroll ? "true" : "false";
        var tap = ShellState.touchpadTapToClick ? "true" : "false";
        var dwt = ShellState.touchpadDisableWhileTyping ? "true" : "false";
        Quickshell.execDetached(["hyprctl", "eval",
            "hl.config({input={sensitivity=" + sens
            + ",touchpad={natural_scroll=" + nat
            + ",tap_to_click=" + tap
            + ",disable_while_typing=" + dwt + "}}})"]);
    }

    // ---- Native clarity-wm titlebar theme sync ------------------------------
    // clarity-wm draws native titlebars for non-CSD windows (kitty/foot/etc.);
    // push dark/light/warm mode whenever Clarity Shell's palette variant changes.
    function syncBarTheme() {
        var mode = (Theme.variant === "light" || Theme.variant === "warm") ? Theme.variant : "dark";
        Quickshell.execDetached(["hyprctl", "clarity", "theme", mode]);
    }

    Component.onCompleted: {
        // Ensure settings.json finishes loading before startup side effects
        // (such as DockState hydrating pinnedDockApps) can trigger a write.
        if (!root._diskLoaded && !root._reloaded)
            settingsFile.waitForJob();
        root.syncBarTheme();
    }

    Component.onDestruction: {
        if (settingsSaveTimer.running || settingsWriter.running || root._settingsSaveDirty)
            root.flushSettingsDetached();
    }

    Connections {
        target: Theme
        function onVariantChanged() { root.syncBarTheme(); }
    }

    property bool _lastClarityWmAvailable: DockState.clarityWmAvailable

    Connections {
        target: DockState
        function onClarityWmAvailableChanged() {
            var avail = DockState.clarityWmAvailable;
            if (avail && !root._lastClarityWmAvailable)
                root.syncBarTheme();
            root._lastClarityWmAvailable = avail;
        }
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

    // Warn once in logs if another daemon (mako/dunst/swaync) already owns
    // org.freedesktop.Notifications, so missing toasts are never a silent mystery.
    Timer {
        interval: 2000
        running: true
        repeat: false
        onTriggered: notifOwnerProbe.running = true
    }

    Process {
        id: notifOwnerProbe
        command: ["sh", "-c",
            "command -v busctl >/dev/null 2>&1 || exit 0; "
            + "owner=$(busctl --user call org.freedesktop.DBus /org/freedesktop/DBus org.freedesktop.DBus GetNameOwner s org.freedesktop.Notifications 2>/dev/null | awk '{gsub(/\"/,\"\",$2); print $2}'); "
            + "[ -n \"$owner\" ] || exit 0; "
            + "pid=$(busctl --user call org.freedesktop.DBus /org/freedesktop/DBus org.freedesktop.DBus GetConnectionUnixProcessID s \"$owner\" 2>/dev/null | awk '{print $2}'); "
            + "[ -n \"$pid\" ] || exit 0; "
            + "comm=$(cat \"/proc/$pid/comm\" 2>/dev/null || true); "
            + "case \"$comm\" in *quickshell*|qs) exit 0 ;; esac; "
            + "printf '%s (pid %s)' \"${comm:-unknown}\" \"$pid\""]
        stdout: StdioCollector {
            onStreamFinished: {
                var other = String(text || "").trim();
                if (other !== "")
                    console.warn("Clarity Shell: org.freedesktop.Notifications is owned by " + other
                                 + " — toasts will not appear here. Stop/mask that daemon and reload.");
            }
        }
    }

    // Every panel is a separate layer surface; shell.qml just mounts them.
    // LockScreen is mounted FIRST so boot-time login locks on frame 1 before
    // any other surface maps. Infrequent popups use LazyLoader so cold start
    // only builds LockScreen + Dock + core overlays.
    LockScreen {}
    Variants {
        model: Quickshell.screens
        Scope {
            id: dockScope
            required property var modelData
            Dock { screen: dockScope.modelData }
        }
    }
    Notifications {}
    Osd {}
    DockPreview {}
    DockMenu {}
    TrayMenuPopup {}
    TraySubmenuPopup {}

    LazyLoader {
        active: ShellState.controlCenterOpen
        ControlCenter {}
    }

    LazyLoader {
        active: ShellState.notificationCenterOpen
        NotificationCenter {}
    }

    LazyLoader {
        active: ShellState.audioOpen
        AudioPanel {}
    }

    LazyLoader {
        active: ShellState.networkOpen
        NetworkPanel {}
    }

    LazyLoader {
        active: ShellState.powerOpen
        PowerPanel {}
    }

    LazyLoader {
        active: ShellState.trayOpen && TrayState.hasOverflow
        TrayPopup {}
    }

    LazyLoader {
        active: SwitcherState.open && SwitcherState.count > 0
        Switcher {}
    }

    LazyLoader {
        active: DockState.peekToplevel !== null
        DockPeek {}
    }

    Variants {
        model: Quickshell.screens
        Scope {
            id: menuCatcherScope
            required property var modelData
            MenuCatcher { screen: menuCatcherScope.modelData }
        }
    }

    LazyLoader {
        active: ShellState.clipboardOpen
        ClipboardPanel {}
    }

    LazyLoader {
        active: ScreenshotState.active
        Variants {
            model: Quickshell.screens
            Scope {
                id: shotScope
                required property var modelData
                ScreenshotOverlay { screen: shotScope.modelData }
            }
        }
    }

    LazyLoader {
        active: ShellState.launcherOpen
        Launcher {}
    }

    // Idle policy engine. IdleState is a *singleton* (pragma Singleton), so it
    // cannot be instantiated as a child object -- but QML singletons are only
    // created on first reference. Binding it to a property here forces the
    // creation at startup, so the IdleMonitor / 1s ticker are live from boot
    // instead of waiting for the first `qs ipc call idle ...`.
    readonly property var idleEngine: IdleState

    // IPC control plane (qs ipc call <target> <fn>)
    Ipc {}
}
