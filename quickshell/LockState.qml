// LockState.qml — session lock state + PAM authentication (singleton).
// Replaces hyprlock. WlSessionLock does the actual Wayland session lock; this
// file owns the password conversation and the failure policy.
pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.Pam

Item {
    id: root
    width: 0
    height: 0

    // ---- state --------------------------------------------------------------
    // Boot login gate: hyprland.lua sets CLARITY_LOCK_ON_START=1 when the
    // per-boot tmpfs marker ($XDG_RUNTIME_DIR/clarity-boot-unlocked) does not
    // exist yet. Evaluate markers synchronously in Component.onCompleted so
    // soft reloads never re-engage the boot login screen once unlocked (even
    // though CLARITY_LOCK_ON_START remains in the process environment), while
    // keeping an active session locked across reloads via _lockedMarkerPath.
    property bool bootLogin: false
    property bool locked: false
    readonly property string _bootMarkerPath: {
        var rt = String(Quickshell.env("XDG_RUNTIME_DIR") || "");
        return rt !== "" ? (rt + "/clarity-boot-unlocked") : "";
    }
    readonly property string _lockedMarkerPath: {
        var rt = String(Quickshell.env("XDG_RUNTIME_DIR") || "");
        return rt !== "" ? (rt + "/clarity-session-locked") : "";
    }
    property bool _bootUnlockedMarker: false
    property bool _sessionLockedMarker: false
    property string password: ""
    property string statusText: ""
    property bool authenticating: false
    property bool shake: false
    property int failedAttempts: 0
    // Three-strike policy: after 3 consecutive failures the password field is
    // refused for a cooldown window instead of letting the user hammer PAM.
    readonly property int maxAttempts: 3
    readonly property int cooldownSeconds: 30
    property int cooldownLeft: 0
    readonly property bool coolingDown: root.cooldownLeft > 0
    property string lastResult: "none"
    // Mirrors WlSessionLock.secure: true once the compositor has granted the
    // ext-session-lock object, i.e. the session really is locked.
    property bool secure: false

    // Resolved once at startup; PAM needs the real login name.
    // Seed immediately from $USER so PAM has a valid fallback if `id -un` is slow or fails.
    property string userName: String(Quickshell.env("USER") || "")

    // Current logind session object path (e.g. /org/freedesktop/login1/session/_32)
    // used to filter org.freedesktop.login1.Session.Lock to this session only.
    property string _sessionPath: ""
    property bool _sleepPending: false
    property bool _inhibitAvailable: true
    property int _inhibitRetries: 0
    property int _watcherRetries: 0
    property bool _watcherUnavailable: false
    property string _pendingSignal: ""

    // PAM service used for authentication. Prefer dedicated auth-only
    // /etc/pam.d/clarity-lock when installed (avoids login's session/lastlog
    // hooks), falling back to "login". Can be overridden via IPC.
    property string pamConfig: "login"
    property bool _pamOverridden: false
    // Must be a real directory: PamContext refuses to start when the configured
    // directory is not a directory (an empty string is not).
    property string pamConfigDirectory: "/etc/pam.d"

    Process {
        id: pamServiceProbe
        command: ["sh", "-c", "test -r /etc/pam.d/clarity-lock"]
        running: true
        onExited: function (code) {
            if (code === 0 && !root._pamOverridden && !root.authenticating
                    && root.pamConfigDirectory === "/etc/pam.d" && root.pamConfig === "login") {
                root.pamConfig = "clarity-lock";
            }
        }
    }

    Process {
        id: whoami
        command: ["id", "-un"]
        running: true
        stdout: SplitParser {
            onRead: data => {
                var v = String(data).trim();
                if (v !== "")
                    root.userName = v;
            }
        }
    }

    Process {
        id: sessionPathProc
        command: ["sh", "-c",
            "command -v busctl >/dev/null 2>&1 || exit 0; "
            + "busctl --system call org.freedesktop.login1 /org/freedesktop/login1 "
            + "org.freedesktop.login1.Manager GetSession s \"${XDG_SESSION_ID:-auto}\" 2>/dev/null"]
        running: true
        stdout: SplitParser {
            onRead: function (line) {
                var m = /"(\/org\/freedesktop\/login1\/session\/[^"]+)"/.exec(String(line));
                if (m && m[1])
                    root._sessionPath = m[1];
            }
        }
    }

    readonly property bool canSubmit: root.password.length > 0 && !root.authenticating

    // ---- actions ------------------------------------------------------------
    function _closeAllOverlays() {
        ShellState.closeAll();
        TrayMenuState.closeMenu();
        DockState.closeMenu();
        DockState.clearPreview();
        ScreenshotState.cancel();
        if (SwitcherState.open)
            SwitcherState.closeSwitcher();
    }

    FileView {
        id: bootMarkerFile
        path: root._bootMarkerPath
        printErrors: false
        preload: true
        onLoaded: root._bootUnlockedMarker = true
        onLoadFailed: root._bootUnlockedMarker = false
    }

    FileView {
        id: lockedMarkerFile
        path: root._lockedMarkerPath
        printErrors: false
        preload: true
        onLoaded: root._sessionLockedMarker = true
        onLoadFailed: root._sessionLockedMarker = false
    }

    function lock() {
        root._closeAllOverlays();
        if (root.locked)
            return;
        root.password = "";
        root.statusText = "";
        root.shake = false;
        root.authenticating = false;
        root.failedAttempts = 0;
        root.cooldownLeft = 0;
        cooldownTimer.stop();
        root.lastResult = "locked";
        root.locked = true;
        ShellState.locked = true;
        if (root._lockedMarkerPath !== "")
            Quickshell.execDetached(["sh", "-c", "umask 077 && : > \"$1\"", "_", root._lockedMarkerPath]);
    }

    function unlock() {
        if (pam.active)
            pam.abort();
        root.locked = false;
        root.bootLogin = false;
        ShellState.locked = false;
        root.password = "";
        root.statusText = "";
        root.authenticating = false;
        root.lastResult = "unlocked";
        if (root._bootMarkerPath !== "" && root._lockedMarkerPath !== "")
            Quickshell.execDetached(["sh", "-c", "umask 077 && : > \"$1\" && rm -f \"$2\"", "_", root._bootMarkerPath, root._lockedMarkerPath]);
        else if (root._bootMarkerPath !== "")
            Quickshell.execDetached(["sh", "-c", "umask 077 && : > \"$1\"", "_", root._bootMarkerPath]);
        else if (root._lockedMarkerPath !== "")
            Quickshell.execDetached(["rm", "-f", root._lockedMarkerPath]);
    }

    Component.onCompleted: {
        if (root._bootMarkerPath !== "")
            bootMarkerFile.waitForJob();
        if (root._lockedMarkerPath !== "")
            lockedMarkerFile.waitForJob();

        var envBootLock = String(Quickshell.env("CLARITY_LOCK_ON_START") || "") === "1";
        if (root._sessionLockedMarker) {
            root.bootLogin = envBootLock && !root._bootUnlockedMarker;
            root.locked = true;
            root.lastResult = "locked";
            ShellState.locked = true;
        } else if (envBootLock && !root._bootUnlockedMarker) {
            root.bootLogin = true;
            root.locked = true;
            root.lastResult = "locked";
            ShellState.locked = true;
        }
    }

    Component.onDestruction: {
        if (sleepInhibitor.running)
            sleepInhibitor.running = false;
        if (lockSignalWatcher.running)
            lockSignalWatcher.running = false;
    }

    function submit() {
        if (root.password.length === 0 || root.authenticating)
            return false;
        if (root.coolingDown) {
            root.statusText = "Too many attempts — wait " + root.cooldownLeft + "s";
            root.password = "";
            root.lastResult = "cooldown-blocked";
            return false;
        }
        root.authenticating = true;
        root.statusText = "Authenticating…";
        root.lastResult = "submitting";
        if (pam.active)
            pam.abort();
        pam.active = true;
        return true;
    }

    function setPamService(name, dir) {
        if (root.locked)
            return "locked-refused";
        root._pamOverridden = true;
        root.pamConfig = name && name !== "" ? name : "login";
        root.pamConfigDirectory = (dir && dir !== "") ? dir : "/etc/pam.d";
        return root.pamConfig + (root.pamConfigDirectory !== "" ? "@" + root.pamConfigDirectory : "");
    }

    function reset() {
        root.password = "";
        root.statusText = "";
        root.shake = false;
        root.authenticating = false;
        if (pam.active)
            pam.abort();
    }

    // ---- PAM conversation ---------------------------------------------------
    PamContext {
        id: pam
        config: root.pamConfig
        configDirectory: root.pamConfigDirectory
        user: root.userName

        onResponseRequiredChanged: {
            if (!pam.responseRequired)
                return;
            if (root.authenticating)
                pam.respond(root.password);
            else if (root.userName !== "")
                pam.respond(root.userName);
        }

        onCompleted: function (result) {
            pam.active = false;
            root.authenticating = false;
            if (result === PamResult.Success) {
                root.failedAttempts = 0;
                root.unlock();
                return;
            }
            root.failedAttempts += 1;
            root.password = "";
            if (result === PamResult.Error) {
                root.statusText = "Authentication unavailable";
            } else if (result === PamResult.MaxTries || root.failedAttempts >= root.maxAttempts) {
                // Forced stay: the field is disabled for cooldownSeconds and the
                // counter restarts afterwards, so a brute-force run cannot just
                // keep retrying.
                root.failedAttempts = 0;
                root.cooldownLeft = root.cooldownSeconds;
                root.statusText = "Too many attempts — wait " + root.cooldownSeconds + "s";
                root.lastResult = "cooldown";
                cooldownTimer.restart();
            } else {
                root.statusText = "Incorrect password ("
                                  + (root.maxAttempts - root.failedAttempts) + " left)";
            }
            // Never leak which field was wrong; just a neutral shake.
            root.shake = true;
            shakeTimer.restart();
        }

        onError: function (err) {
            pam.active = false;
            root.authenticating = false;
            root.password = "";
            root.statusText = "PAM error: " + PamError.toString(err);
            root.shake = true;
            shakeTimer.restart();
        }
    }

    // ---- loginctl / systemd lock-session & PrepareForSleep bridge ---------
    // Watch both org.freedesktop.login1.Session.Lock (filtered to the current
    // session path when resolved) and org.freedesktop.login1.Manager.PrepareForSleep.
    // Hold a delay sleep inhibitor so systemd waits until WlSessionLock.secure
    // is granted before suspending the machine.
    onSecureChanged: {
        if (root.secure && root._sleepPending)
            root._releaseSleepInhibitor();
    }

    function _releaseSleepInhibitor() {
        sleepReleaseFallback.stop();
        if (sleepInhibitor.running)
            sleepInhibitor.running = false;
    }

    function _acquireSleepInhibitor() {
        if (!root._inhibitAvailable || root._sleepPending)
            return;
        if (!sleepInhibitor.running)
            sleepInhibitor.running = true;
    }

    function _onPrepareForSleep(starting) {
        if (starting) {
            root._sleepPending = true;
            root.lock();
            if (root.secure)
                root._releaseSleepInhibitor();
            else
                sleepReleaseFallback.restart();
        } else {
            root._sleepPending = false;
            sleepReleaseFallback.stop();
            root._acquireSleepInhibitor();
        }
    }

    Process {
        id: sleepInhibitor
        command: ["sh", "-c",
            "command -v systemd-inhibit >/dev/null 2>&1 || exit 127; "
            + "PDEATH=''; command -v setpriv >/dev/null 2>&1 && PDEATH='setpriv --pdeathsig TERM'; "
            + "exec $PDEATH systemd-inhibit --what=sleep --who=ClarityShell "
            + "--why='Lock before sleep' --mode=delay "
            + "sh -c 'trap \"exit 0\" TERM INT; exec sleep infinity'"]
        running: true
        onStarted: inhibitStableTimer.restart()
        onExited: function (code) {
            inhibitStableTimer.stop();
            if (code === 127) {
                root._inhibitAvailable = false;
                return;
            }
            if (!root._sleepPending && root._inhibitAvailable && root._inhibitRetries < 5) {
                root._inhibitRetries += 1;
                inhibitRetryTimer.interval = 5000 * Math.pow(2, root._inhibitRetries - 1);
                inhibitRetryTimer.restart();
            }
        }
    }

    Timer {
        id: inhibitStableTimer
        interval: 15000
        repeat: false
        onTriggered: root._inhibitRetries = 0
    }

    Timer {
        id: inhibitRetryTimer
        interval: 5000
        repeat: false
        onTriggered: root._acquireSleepInhibitor()
    }

    // Safety cap: if the compositor never reports WlSessionLock.secure within
    // 2.5s, release the delay lock so suspend is not stalled indefinitely.
    Timer {
        id: sleepReleaseFallback
        interval: 2500
        repeat: false
        onTriggered: root._releaseSleepInhibitor()
    }

    Process {
        id: lockSignalWatcher
        command: ["sh", "-c",
            "command -v dbus-monitor >/dev/null 2>&1 || exit 127; "
            + "PDEATH=''; command -v setpriv >/dev/null 2>&1 && PDEATH='setpriv --pdeathsig TERM'; "
            + "if command -v stdbuf >/dev/null 2>&1; then "
            + "  exec $PDEATH stdbuf -oL dbus-monitor --system \"$@\"; "
            + "else "
            + "  exec $PDEATH dbus-monitor --system \"$@\"; "
            + "fi",
            "_",
            "type='signal',interface='org.freedesktop.login1.Session',member='Lock'",
            "type='signal',interface='org.freedesktop.login1.Manager',member='PrepareForSleep'"]
        running: true
        onStarted: watcherStableTimer.restart()
        stdout: SplitParser {
            onRead: function (line) {
                var s = String(line);
                if (s.indexOf("signal ") === 0) {
                    if (s.indexOf("interface=org.freedesktop.login1.Session") !== -1
                        && s.indexOf("member=Lock") !== -1) {
                        root._pendingSignal = "";
                        var pm = /path=([^;\s]+)/.exec(s);
                        var sigPath = pm ? pm[1] : "";
                        if (root._sessionPath === "" || sigPath === "" || sigPath === root._sessionPath)
                            root.lock();
                    } else if (s.indexOf("interface=org.freedesktop.login1.Manager") !== -1
                               && s.indexOf("member=PrepareForSleep") !== -1) {
                        root._pendingSignal = "PrepareForSleep";
                    } else {
                        root._pendingSignal = "";
                    }
                    return;
                }
                if (root._pendingSignal === "PrepareForSleep") {
                    if (s.indexOf("boolean true") !== -1) {
                        root._pendingSignal = "";
                        root._onPrepareForSleep(true);
                    } else if (s.indexOf("boolean false") !== -1) {
                        root._pendingSignal = "";
                        root._onPrepareForSleep(false);
                    }
                }
            }
        }
        onExited: function (code) {
            watcherStableTimer.stop();
            root._pendingSignal = "";
            if (code === 127) {
                root._watcherUnavailable = true;
                console.warn("LockState: dbus-monitor unavailable; login1 Lock/PrepareForSleep bridge disabled");
                return;
            }
            if (root._watcherRetries < 5) {
                root._watcherRetries += 1;
                lockWatcherRetry.interval = 5000 * Math.pow(2, root._watcherRetries - 1);
                lockWatcherRetry.restart();
            } else {
                console.warn("LockState: dbus-monitor exited repeatedly; giving up after 5 retries");
            }
        }
    }

    Timer {
        id: watcherStableTimer
        interval: 15000
        repeat: false
        onTriggered: root._watcherRetries = 0
    }

    Timer {
        id: lockWatcherRetry
        interval: 5000
        repeat: false
        onTriggered: {
            if (!root._watcherUnavailable)
                lockSignalWatcher.running = true;
        }
    }

    Timer {
        id: shakeTimer
        interval: 500
        repeat: false
        onTriggered: root.shake = false
    }

    // Counts the forced-stay window down once per second.
    Timer {
        id: cooldownTimer
        interval: 1000
        repeat: true
        onTriggered: {
            if (root.cooldownLeft > 0) {
                root.cooldownLeft -= 1;
                if (root.cooldownLeft > 0)
                    root.statusText = "Too many attempts — wait " + root.cooldownLeft + "s";
                else
                    root.statusText = "";
            } else {
                cooldownTimer.stop();
            }
        }
    }

    // ---- probing ------------------------------------------------------------
    function snapshot() {
        return JSON.stringify({
            locked: root.locked,
            bootLogin: root.bootLogin,
            secure: root.secure,
            authenticating: root.authenticating,
            failed: root.failedAttempts,
            maxAttempts: root.maxAttempts,
            cooldownLeft: root.cooldownLeft,
            coolingDown: root.coolingDown,
            status: root.statusText,
            user: root.userName,
            pamConfig: root.pamConfig,
            lastResult: root.lastResult
        });
    }
}
