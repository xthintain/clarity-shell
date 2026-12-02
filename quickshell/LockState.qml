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
    property bool locked: false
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
    property string userName: ""

    // PAM service used for authentication. "login" is the system default; a
    // test service can be pointed at via IPC (lock pamConfig <name> <dir>).
    property string pamConfig: "login"
    // Must be a real directory: PamContext refuses to start when the configured
    // directory is not a directory (an empty string is not).
    property string pamConfigDirectory: "/etc/pam.d"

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

    readonly property bool canSubmit: root.password.length > 0 && !root.authenticating

    // ---- actions ------------------------------------------------------------
    function lock() {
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
    }

    function unlock() {
        if (pam.active)
            pam.abort();
        root.locked = false;
        ShellState.locked = false;
        root.password = "";
        root.statusText = "";
        root.authenticating = false;
        root.lastResult = "unlocked";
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

    // ---- loginctl / systemd lock-session bridge ---------------------------
    // `loginctl lock-session` (what the old hypridle.conf used as lock_cmd and
    // before_sleep_cmd) only emits an org.freedesktop.login1.Session Lock
    // signal on the system bus. With hyprlock gone nothing listens to it, so
    // the session would silently stay unlocked. Watch that signal and lock.
    Process {
        id: lockSignalWatcher
        command: ["stdbuf", "-oL", "dbus-monitor", "--system",
                  "type='signal',interface='org.freedesktop.login1.Session',member='Lock'"]
        running: true
        stdout: SplitParser {
            onRead: function (line) {
                if (String(line).indexOf("member=Lock") !== -1)
                    root.lock();
            }
        }
        // dbus-monitor should never exit; restart if the bus drops.
        onExited: lockWatcherRetry.restart()
    }

    Timer {
        id: lockWatcherRetry
        interval: 5000
        repeat: false
        onTriggered: lockSignalWatcher.running = true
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
