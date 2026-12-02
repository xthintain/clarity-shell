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

    // One shared Process. Commands are queued by last-write-wins semantics:
    // a fast drag would otherwise spawn dozens of wpctl calls.
    property string queued: ""
    property bool busy: false

    Process {
        id: proc
        stdout: StdioCollector {}
        stderr: StdioCollector {}
        onExited: function (code) {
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

    function _pct(v) {
        var p = Math.max(0, Math.min(1, v)) * 100;
        return Math.round(p) + "%";
    }

    function setSinkVolume(v) {
        root._run("wpctl set-mute @DEFAULT_AUDIO_SINK@ 0; "
                  + "wpctl set-volume @DEFAULT_AUDIO_SINK@ " + root._pct(v));
    }

    function setSourceVolume(v) {
        root._run("wpctl set-mute @DEFAULT_AUDIO_SOURCE@ 0; "
                  + "wpctl set-volume @DEFAULT_AUDIO_SOURCE@ " + root._pct(v));
    }

    function toggleSinkMute() {
        root._run("wpctl set-mute @DEFAULT_AUDIO_SINK@ toggle");
    }

    function toggleSourceMute() {
        root._run("wpctl set-mute @DEFAULT_AUDIO_SOURCE@ toggle");
    }

    function setStreamVolume(id, v) {
        root._run("wpctl set-volume " + id + " " + root._pct(v));
    }

    function setDefaultSink(id) {
        root._run("wpctl set-default " + id);
    }
}
