// PowerBus.qml — write side of power management (singleton).
// Reads live in PowerState; every mutation is one queued shell command.
pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io

Item {
    id: root
    width: 0
    height: 0

    property string queued: ""
    property bool busy: false
    property string lastOutput: ""

    Process {
        id: proc
        stdout: StdioCollector { id: out }
        stderr: StdioCollector { id: err }
        onExited: function (code) {
            root.lastOutput = String(out.text || "") + String(err.text || "");
            root.busy = false;
            if (root.queued !== "") {
                var next = root.queued;
                root.queued = "";
                root._run(next);
            }
        }
    }

    function _run(cmd) {
        if (root.busy) {
            root.queued = cmd;          // keep only the newest
            return;
        }
        root.busy = true;
        proc.exec(["sh", "-c", cmd]);
    }

    // power-profiles-daemon is the authority; PowerProfiles.profile follows
    // the D-Bus event, so nothing is written back into QML state here.
    function setProfile(name) {
        if (name !== "power-saver" && name !== "balanced" && name !== "performance")
            return;
        root._run("powerprofilesctl set " + name);
    }

    function cycleProfile() {
        var order = PowerState.hasPerformance
                  ? ["power-saver", "balanced", "performance"]
                  : ["power-saver", "balanced"];
        var cur = PowerState.profileName();
        var i = order.indexOf(cur);
        var next = order[(i + 1) % order.length];
        root.setProfile(next);
    }

    // ---- night light (hyprsunset) -------------------------------------------
    // hyprsunset exposes a control socket: `hyprctl hyprsunset temperature <K>`
    // enables the filter, `hyprctl hyprsunset identity` disables it. The daemon
    // must be running; it is started on first enable and left running.
    property bool nightLightOn: false

    function toggleNightLight() {
        root.nightLightOn = !root.nightLightOn;
        if (root.nightLightOn) {
            root._run("pgrep -x hyprsunset >/dev/null || (setsid hyprsunset >/dev/null 2>&1 &); "
                      + "sleep 0.4; hyprctl hyprsunset temperature 4500");
        } else {
            root._run("hyprctl hyprsunset identity 2>/dev/null || true");
        }
        return root.nightLightOn;
    }

    // ---- airplane mode ------------------------------------------------------
    // Soft-blocks every radio with rfkill and turns NetworkManager networking
    // off, so both WiFi and Bluetooth drop in one switch.
    property bool airplaneOn: false

    function toggleAirplane() {
        root.airplaneOn = !root.airplaneOn;
        if (root.airplaneOn) {
            root._run("nmcli networking off; sudo -n rfkill block bluetooth 2>/dev/null; true");
        } else {
            root._run("sudo -n rfkill unblock bluetooth 2>/dev/null; nmcli networking on; true");
        }
        return root.airplaneOn;
    }

    function setBrightness(v) {
        var pct = Math.round(Math.max(0, Math.min(1, v)) * 100);
        if (pct < 1)
            pct = 1;
        root._run("brightnessctl set " + pct + "%");
    }
}
