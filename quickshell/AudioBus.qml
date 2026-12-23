// AudioBus.qml — write side of the audio graph (singleton).
// Reads live in AudioState (bindings on Pipewire); every mutation goes through
// wpctl so the behaviour matches what the OSD already proved works.
pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.Pipewire

Item {
    id: root
    width: 0
    height: 0

    // One shared Process. Commands execute as direct argv arrays (no shell
    // interpolation) with last-write-wins semantics for pending batches: a
    // fast drag never spawns dozens of concurrent wpctl calls.
    property var _activeSteps: []
    property var _pendingSteps: null
    property bool busy: false
    property bool hasWpctl: true

    Process {
        id: wpctlProbe
        running: true
        command: ["sh", "-c", "command -v wpctl >/dev/null 2>&1"]
        onExited: function (code) { root.hasWpctl = (code === 0); }
    }

    Process {
        id: proc
        stdout: StdioCollector {}
        stderr: StdioCollector {}
        onExited: function (code) {
            if (root._activeSteps.length > 0) {
                var nextArgv = root._activeSteps.shift();
                proc.exec(nextArgv);
                return;
            }
            if (root._pendingSteps !== null && root._pendingSteps.length > 0) {
                var batch = root._pendingSteps.slice();
                root._pendingSteps = null;
                var first = batch.shift();
                root._activeSteps = batch;
                proc.exec(first);
                return;
            }
            root.busy = false;
        }
    }

    function _runSteps(steps) {
        if (!steps || steps.length === 0)
            return;
        if (root.busy) {
            root._pendingSteps = steps.slice(); // keep only the newest
            return;
        }
        root.busy = true;
        var batch = steps.slice();
        var first = batch.shift();
        root._activeSteps = batch;
        proc.exec(first);
    }

    function _validId(id) {
        var n = Number(id);
        return isFinite(n) && Math.floor(n) === n && n > 0;
    }

    function _nodeById(id) {
        var target = Number(id);
        if (!isFinite(target))
            return null;
        var list = Pipewire.nodes ? Pipewire.nodes.values : [];
        if (!list)
            return null;
        for (var i = 0; i < list.length; i++) {
            var n = list[i];
            if (n && n.id === target)
                return n;
        }
        return null;
    }

    function _pct(v) {
        var n = Number(v);
        if (!isFinite(n))
            return "";
        var p = Math.max(0, Math.min(1, n)) * 100;
        return Math.round(p) + "%";
    }

    function setSinkVolume(v) {
        var pct = root._pct(v);
        if (pct === "")
            return;
        if (root.hasWpctl) {
            root._runSteps([
                ["wpctl", "set-mute", "@DEFAULT_AUDIO_SINK@", "0"],
                ["wpctl", "set-volume", "@DEFAULT_AUDIO_SINK@", pct]
            ]);
        } else {
            root._runSteps([
                ["pactl", "set-sink-mute", "@DEFAULT_SINK@", "0"],
                ["pactl", "set-sink-volume", "@DEFAULT_SINK@", pct]
            ]);
        }
    }

    function setSourceVolume(v) {
        var pct = root._pct(v);
        if (pct === "")
            return;
        if (root.hasWpctl) {
            root._runSteps([
                ["wpctl", "set-mute", "@DEFAULT_AUDIO_SOURCE@", "0"],
                ["wpctl", "set-volume", "@DEFAULT_AUDIO_SOURCE@", pct]
            ]);
        } else {
            root._runSteps([
                ["pactl", "set-source-mute", "@DEFAULT_SOURCE@", "0"],
                ["pactl", "set-source-volume", "@DEFAULT_SOURCE@", pct]
            ]);
        }
    }

    function toggleSinkMute() {
        if (root.hasWpctl)
            root._runSteps([["wpctl", "set-mute", "@DEFAULT_AUDIO_SINK@", "toggle"]]);
        else
            root._runSteps([["pactl", "set-sink-mute", "@DEFAULT_SINK@", "toggle"]]);
    }

    function toggleSourceMute() {
        if (root.hasWpctl)
            root._runSteps([["wpctl", "set-mute", "@DEFAULT_AUDIO_SOURCE@", "toggle"]]);
        else
            root._runSteps([["pactl", "set-source-mute", "@DEFAULT_SOURCE@", "toggle"]]);
    }

    function setStreamVolume(id, v) {
        if (!root._validId(id))
            return;
        var pct = root._pct(v);
        if (pct === "")
            return;
        var nidStr = String(Math.floor(Number(id)));
        if (root.hasWpctl) {
            root._runSteps([["wpctl", "set-volume", nidStr, pct]]);
            return;
        }
        var n = root._nodeById(id);
        var serial = (n && n.properties && n.properties["object.serial"] !== undefined && n.properties["object.serial"] !== null)
            ? String(n.properties["object.serial"]) : "";
        root._runSteps([["sh", "-c",
            "idx=$(LC_ALL=C pactl list sink-inputs 2>/dev/null | awk -v serial=\"$1\" -v nid=\"$2\" '"
            + "/^Sink Input #[0-9]+/ { id = substr($3, 2); next } "
            + "id != \"\" && serial != \"\" && $1 == \"object.serial\" && $2 == \"=\" && $3 == (\"\\\"\" serial \"\\\"\") { s = id; exit } "
            + "id != \"\" && nid != \"\" && n == \"\" && $1 == \"node.id\" && $2 == \"=\" && $3 == (\"\\\"\" nid \"\\\"\") { n = id } "
            + "END { if (s != \"\") print s; else if (n != \"\") print n }"
            + "'); [ -n \"$idx\" ] && pactl set-sink-input-volume \"$idx\" \"$3\"",
            "_", serial, nidStr, pct]]);
    }

    function setDefaultSink(id) {
        if (!root._validId(id))
            return;
        if (root.hasWpctl) {
            root._runSteps([["wpctl", "set-default", String(Math.floor(Number(id)))]]);
            return;
        }
        var n = root._nodeById(id);
        if (n && n.name)
            root._runSteps([["pactl", "set-default-sink", String(n.name)]]);
    }

    function setDefaultSource(id) {
        if (!root._validId(id))
            return;
        if (root.hasWpctl) {
            root._runSteps([["wpctl", "set-default", String(Math.floor(Number(id)))]]);
            return;
        }
        var n = root._nodeById(id);
        if (n && n.name)
            root._runSteps([["pactl", "set-default-source", String(n.name)]]);
    }

    // Atomically switch default output and/or input device (used on headset
    // hotplug so sink and source switches never overwrite each other's batch).
    function setDefaultDevices(sinkId, sourceId) {
        var steps = [];
        if (root.hasWpctl) {
            if (root._validId(sinkId))
                steps.push(["wpctl", "set-default", String(Math.floor(Number(sinkId)))]);
            if (root._validId(sourceId))
                steps.push(["wpctl", "set-default", String(Math.floor(Number(sourceId)))]);
        } else {
            if (root._validId(sinkId)) {
                var sk = root._nodeById(sinkId);
                if (sk && sk.name)
                    steps.push(["pactl", "set-default-sink", String(sk.name)]);
            }
            if (root._validId(sourceId)) {
                var sr = root._nodeById(sourceId);
                if (sr && sr.name)
                    steps.push(["pactl", "set-default-source", String(sr.name)]);
            }
        }
        if (steps.length > 0)
            root._runSteps(steps);
    }
}
