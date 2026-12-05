// PowerBus.qml — write side of power management (singleton).
// Reads live in PowerState; profiles go directly over D-Bus via PowerProfiles,
// and brightness/radios/night-light run through queued Process calls.
pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.UPower

Item {
    id: root
    width: 0
    height: 0

    property var queued: null
    property bool busy: false
    property string lastOutput: ""
    property string _currentTag: ""
    property string _queuedTag: ""

    Process {
        id: proc
        stdout: StdioCollector { id: out }
        stderr: StdioCollector { id: err }
        onExited: function (code) {
            root.lastOutput = String(out.text || "") + String(err.text || "");
            var finishedTag = root._currentTag;
            root._currentTag = "";
            root.busy = false;
            if (finishedTag === "night")
                root._probeNightLight();
            else if (finishedTag === "airplane")
                root._syncAirplaneFromRadios();
            if (root.queued !== null) {
                var next = root.queued;
                var nextTag = root._queuedTag;
                root.queued = null;
                root._queuedTag = "";
                root._runArgv(next, nextTag);
            }
        }
    }

    function _runArgv(argv, tag) {
        if (!argv || argv.length === 0)
            return;
        if (root.busy) {
            root.queued = argv.slice(); // keep only the newest
            root._queuedTag = tag || "";
            return;
        }
        root.busy = true;
        root._currentTag = tag || "";
        proc.exec(argv);
    }

    // PowerProfiles talks directly to D-Bus (works with both
    // power-profiles-daemon and Fedora's tuned-ppd; no CLI dependency).
    function setProfile(name) {
        if (!PowerState.hasPpd)
            return;
        if (name === "power-saver")
            PowerProfiles.profile = PowerProfile.PowerSaver;
        else if (name === "balanced")
            PowerProfiles.profile = PowerProfile.Balanced;
        else if (name === "performance" && PowerState.hasPerformance)
            PowerProfiles.profile = PowerProfile.Performance;
    }

    function cycleProfile() {
        if (!PowerState.hasPpd)
            return;
        var order = PowerState.hasPerformance
                  ? ["power-saver", "balanced", "performance"]
                  : ["power-saver", "balanced"];
        var cur = PowerState.profileName();
        var i = order.indexOf(cur);
        var next = order[(i + 1) % order.length];
        root.setProfile(next);
    }

    // ---- night light (hyprsunset) -------------------------------------------
    // Synced against `pgrep -x hyprsunset` at startup and after every toggle.
    property bool nightLightOn: false

    Process {
        id: nightProbe
        command: ["pgrep", "-x", "hyprsunset"]
        stdout: StdioCollector {}
        stderr: StdioCollector {}
        onExited: function (code) {
            root.nightLightOn = (code === 0);
        }
    }

    function _probeNightLight() {
        if (!nightProbe.running)
            nightProbe.running = true;
    }

    function toggleNightLight() {
        var enable = !root.nightLightOn;
        root.nightLightOn = enable;
        if (enable) {
            root._runArgv(["sh", "-c",
                "if pgrep -x hyprsunset >/dev/null 2>&1; then "
                + "hyprctl hyprsunset temperature 4500 >/dev/null 2>&1 || true; "
                + "else setsid hyprsunset -t 4500 </dev/null >/dev/null 2>&1 & sleep 0.3; fi"],
                "night");
        } else {
            root._runArgv(["sh", "-c",
                "hyprctl hyprsunset identity >/dev/null 2>&1 || true; "
                + "pkill -x hyprsunset >/dev/null 2>&1 || true"],
                "night");
        }
        return root.nightLightOn;
    }

    // ---- airplane mode ------------------------------------------------------
    // Toggles wireless radios only (`nmcli radio all` + `rfkill block/unblock
    // all`, trying direct first and falling back to sudo -n only on failure)
    // so wired Ethernet stays up. Synced against real NetState radio state.
    property bool airplaneOn: false

    function _syncAirplaneFromRadios() {
        if (!NetState.hasWifi && !NetState.hasBt)
            return;
        var wifiOff = !NetState.hasWifi || !NetState.wifiEnabled;
        var btOff = !NetState.hasBt || !NetState.btEnabled;
        root.airplaneOn = wifiOff && btOff;
    }

    Connections {
        target: NetState
        function onWifiEnabledChanged() { root._syncAirplaneFromRadios(); }
        function onBtEnabledChanged() { root._syncAirplaneFromRadios(); }
        function onHasWifiChanged() { root._syncAirplaneFromRadios(); }
        function onHasBtChanged() { root._syncAirplaneFromRadios(); }
    }

    function toggleAirplane() {
        var enable = !root.airplaneOn;
        root.airplaneOn = enable;
        if (enable) {
            root._runArgv(["sh", "-c",
                "nmcli radio all off 2>/dev/null || true; "
                + "if ! rfkill block all 2>/dev/null; then sudo -n rfkill block all 2>/dev/null || true; fi"],
                "airplane");
        } else {
            root._runArgv(["sh", "-c",
                "if ! rfkill unblock all 2>/dev/null; then sudo -n rfkill unblock all 2>/dev/null || true; fi; "
                + "nmcli radio all on 2>/dev/null || true"],
                "airplane");
        }
        return root.airplaneOn;
    }

    function setBrightness(v) {
        if (!PowerState.hasBacklight)
            return;
        var n = Number(v);
        if (!isFinite(n))
            return;
        var pct = Math.round(Math.max(0, Math.min(1, n)) * 100);
        if (pct < 1)
            pct = 1;
        root._runArgv(["brightnessctl", "-c", "backlight", "set", pct + "%"], "brightness");
    }

    Component.onCompleted: {
        root._probeNightLight();
        root._syncAirplaneFromRadios();
    }
}
