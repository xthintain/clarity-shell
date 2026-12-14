// AudioBus.qml — write side of the audio graph (singleton).
// Reads live in AudioState (bindings on Pipewire); every mutation goes through
// wpctl so the behaviour matches what the OSD already proved works.
pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io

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
        root._runSteps([
            ["wpctl", "set-mute", "@DEFAULT_AUDIO_SINK@", "0"],
            ["wpctl", "set-volume", "@DEFAULT_AUDIO_SINK@", pct]
        ]);
    }

    function setSourceVolume(v) {
        var pct = root._pct(v);
        if (pct === "")
            return;
        root._runSteps([
            ["wpctl", "set-mute", "@DEFAULT_AUDIO_SOURCE@", "0"],
            ["wpctl", "set-volume", "@DEFAULT_AUDIO_SOURCE@", pct]
        ]);
    }

    function toggleSinkMute() {
        root._runSteps([["wpctl", "set-mute", "@DEFAULT_AUDIO_SINK@", "toggle"]]);
    }

    function toggleSourceMute() {
        root._runSteps([["wpctl", "set-mute", "@DEFAULT_AUDIO_SOURCE@", "toggle"]]);
    }

    function setStreamVolume(id, v) {
        if (!root._validId(id))
            return;
        var pct = root._pct(v);
        if (pct === "")
            return;
        root._runSteps([["wpctl", "set-volume", String(Math.floor(Number(id))), pct]]);
    }

    function setDefaultSink(id) {
        if (!root._validId(id))
            return;
        root._runSteps([["wpctl", "set-default", String(Math.floor(Number(id)))]]);
    }

    function setDefaultSource(id) {
        if (!root._validId(id))
            return;
        root._runSteps([["wpctl", "set-default", String(Math.floor(Number(id)))]]);
    }

    // Atomically switch default output and/or input device (used on headset
    // hotplug so sink and source switches never overwrite each other's batch).
    function setDefaultDevices(sinkId, sourceId) {
        var steps = [];
        if (root._validId(sinkId))
            steps.push(["wpctl", "set-default", String(Math.floor(Number(sinkId)))]);
        if (root._validId(sourceId))
            steps.push(["wpctl", "set-default", String(Math.floor(Number(sourceId)))]);
        if (steps.length > 0)
            root._runSteps(steps);
    }
}
