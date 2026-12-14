// AudioState.qml — read-only view of the PipeWire audio graph (singleton).
// PipeWire pushes changes, so every property here is a plain binding; all
// writes go through wpctl in Ipc.qml (the path already proven by the OSD).
pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Services.Pipewire

// Root is an Item (not QtObject) so a Timer/child could be added later without
// hitting "Cannot assign to non-existent default property".
Item {
    id: root
    width: 0
    height: 0

    // PipeWire objects are lazily bound: without a tracker the `audio`
    // sub-interface stays empty (volume reads 0). Binding the default sink,
    // default source, and active playback stream nodes keeps volumes live.
    PwObjectTracker {
        objects: [Pipewire.defaultAudioSink, Pipewire.defaultAudioSource]
    }

    readonly property var streamNodes: {
        var out = [];
        var list = root._nodes();
        if (!list)
            return out;
        for (var i = 0; i < list.length; i++) {
            var n = list[i];
            if (!n || !n.audio)
                continue;
            if (!n.isStream || !n.isSink)
                continue;
            out.push(n);
        }
        return out;
    }

    PwObjectTracker {
        objects: root.streamNodes
    }

    readonly property var sink: Pipewire.defaultAudioSink
    readonly property var source: Pipewire.defaultAudioSource
    readonly property bool ready: Pipewire.ready

    readonly property real sinkVolume: (sink && sink.audio) ? sink.audio.volume : 0
    readonly property bool sinkMuted: (sink && sink.audio) ? sink.audio.muted : false
    readonly property string sinkName: labelFor(sink)

    readonly property real sourceVolume: (source && source.audio) ? source.audio.volume : 0
    readonly property bool sourceMuted: (source && source.audio) ? source.audio.muted : false
    readonly property string sourceName: labelFor(source)

    function labelFor(n) {
        if (!n)
            return "";
        if (n.description && n.description !== "")
            return n.description;
        if (n.nickname && n.nickname !== "")
            return n.nickname;
        return n.name ? n.name : "";
    }

    function _nodes() {
        if (!Pipewire.nodes)
            return [];
        return Pipewire.nodes.values;
    }

    function streamLabel(n) {
        if (!n)
            return "";
        var app = "";
        if (n.properties)
            app = n.properties["application.name"] || "";
        if (app === "")
            app = root.labelFor(n);
        return app;
    }

    // Playback streams (per-application volume rows).
    function streams() {
        var out = [];
        var list = root.streamNodes;
        for (var i = 0; i < list.length; i++) {
            var n = list[i];
            if (!n || !n.audio)
                continue;
            out.push({
                id: n.id,
                label: root.streamLabel(n),
                volume: n.audio.volume,
                muted: n.audio.muted
            });
        }
        return out;
    }

    // Physical / virtual output devices (default-sink candidates).
    readonly property var sinkList: {
        var out = [];
        var list = root._nodes();
        if (!list)
            return out;
        var defId = root.sink ? root.sink.id : -1;
        for (var i = 0; i < list.length; i++) {
            var n = list[i];
            if (!n || !n.audio)
                continue;
            if (n.isStream || !n.isSink)
                continue;
            out.push({
                id: n.id,
                name: String(n.name || ""),
                bus: n.properties ? String(n.properties["device.bus"] || "") : "",
                label: root.labelFor(n),
                isDefault: n.id === defId
            });
        }
        return out;
    }

    // Physical / virtual input devices (default-source candidates), excluding
    // sink monitor streams.
    readonly property var sourceList: {
        var out = [];
        var list = root._nodes();
        if (!list)
            return out;
        var defId = root.source ? root.source.id : -1;
        for (var i = 0; i < list.length; i++) {
            var n = list[i];
            if (!n || !n.audio)
                continue;
            if (n.isStream || n.isSink)
                continue;
            var mc = n.properties ? String(n.properties["media.class"] || "") : "";
            if (mc !== "" && mc.indexOf("Audio/Source") !== 0)
                continue;
            if (n.name && /\.monitor$/.test(String(n.name)))
                continue;
            out.push({
                id: n.id,
                name: String(n.name || ""),
                bus: n.properties ? String(n.properties["device.bus"] || "") : "",
                label: root.labelFor(n),
                isDefault: n.id === defId
            });
        }
        return out;
    }

    // ---- External headset hotplug auto-switch -------------------------------
    // When a USB or Bluetooth headset is plugged in after session startup,
    // WirePlumber can stay pinned to the built-in speaker if a previous
    // default.configured.audio.sink was persisted. Watching for newly added
    // external nodes switches default output & input cleanly without overriding
    // manual choices made while the device is already connected.
    property bool _hotplugArmed: false
    property var _knownSinkNames: ({})
    property var _knownSourceNames: ({})
    property int _pendingAutoSinkId: -1
    property int _pendingAutoSourceId: -1

    function _isExternalDevice(dev) {
        if (!dev)
            return false;
        var bus = String(dev.bus || "").toLowerCase();
        var nm = String(dev.name || "").toLowerCase();
        return bus === "usb" || bus === "bluetooth"
            || nm.indexOf("alsa_output.usb-") === 0
            || nm.indexOf("alsa_input.usb-") === 0
            || nm.indexOf("bluez_output.") === 0
            || nm.indexOf("bluez_input.") === 0;
    }

    function _seedKnownDevices() {
        var sk = {};
        var sinks = root.sinkList || [];
        for (var i = 0; i < sinks.length; i++) {
            if (sinks[i].name)
                sk[sinks[i].name] = true;
        }
        var sr = {};
        var sources = root.sourceList || [];
        for (var j = 0; j < sources.length; j++) {
            if (sources[j].name)
                sr[sources[j].name] = true;
        }
        root._knownSinkNames = sk;
        root._knownSourceNames = sr;
    }

    Timer {
        id: hotplugArmTimer
        interval: 1500
        repeat: false
        onTriggered: {
            root._seedKnownDevices();
            root._hotplugArmed = true;
        }
    }

    Timer {
        id: hotplugApplyTimer
        interval: 180
        repeat: false
        onTriggered: {
            var sid = root._pendingAutoSinkId;
            var mid = root._pendingAutoSourceId;
            root._pendingAutoSinkId = -1;
            root._pendingAutoSourceId = -1;
            if (sid > 0 || mid > 0)
                AudioBus.setDefaultDevices(sid, mid);
        }
    }

    onReadyChanged: {
        if (root.ready && !root._hotplugArmed)
            hotplugArmTimer.restart();
    }

    Component.onCompleted: {
        if (root.ready)
            hotplugArmTimer.restart();
    }

    onSinkListChanged: {
        if (!root._hotplugArmed)
            return;
        var cur = {};
        var newExtId = -1;
        var list = root.sinkList || [];
        for (var i = 0; i < list.length; i++) {
            var d = list[i];
            if (!d || !d.name)
                continue;
            cur[d.name] = true;
            if (!root._knownSinkNames[d.name] && root._isExternalDevice(d))
                newExtId = d.id;
        }
        root._knownSinkNames = cur;
        if (newExtId > 0) {
            root._pendingAutoSinkId = newExtId;
            hotplugApplyTimer.restart();
        }
    }

    onSourceListChanged: {
        if (!root._hotplugArmed)
            return;
        var cur = {};
        var newExtId = -1;
        var list = root.sourceList || [];
        for (var i = 0; i < list.length; i++) {
            var d = list[i];
            if (!d || !d.name)
                continue;
            cur[d.name] = true;
            if (!root._knownSourceNames[d.name] && root._isExternalDevice(d))
                newExtId = d.id;
        }
        root._knownSourceNames = cur;
        if (newExtId > 0) {
            root._pendingAutoSourceId = newExtId;
            hotplugApplyTimer.restart();
        }
    }

    function sinks() {
        return root.sinkList;
    }

    function sources() {
        return root.sourceList;
    }

    function snapshot() {
        return JSON.stringify({
            sink: root.sinkName,
            sinkVolume: root.sinkVolume,
            sinkMuted: root.sinkMuted,
            source: root.sourceName,
            sourceVolume: root.sourceVolume,
            sourceMuted: root.sourceMuted,
            streams: root.streams().length,
            sinks: root.sinkList.length,
            sources: root.sourceList.length
        });
    }
}
