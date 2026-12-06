// OsdState.qml — single source of truth for the on-screen display (singleton).
// Any caller (volume / brightness / mic) only calls show(kind, value, label,
// muted); the panel just renders it. One instance means repeated key presses
// overwrite the same OSD instead of stacking several windows.
pragma Singleton
import QtQuick

// Root is an Item, not a QtObject: the fade Timer below must be a declared
// child, and only Item (via its `data` default property) allows that.
Item {
    id: root
    width: 0
    height: 0

    // Named `shown`, not `visible`: Item already declares `visible` and
    // redeclaring a built-in property is illegal in QML.
    property bool shown: false
    property string kind: "volume"          // volume | brightness | mic | kbd | power | rfkill | camera
    property real value: 0.0                // normalised 0..1
    property string label: ""
    property string valueText: ""           // optional override for right-side readout
    property string iconName: "audio-volume-high-symbolic"
    property bool muted: false

    // Auto fade-out (2000 ms, matching the module tag). Lives here, not in the
    // panel: the panel unloads its
    // content when visible turns false, but the timer must survive that.
    Timer {
        id: fade
        interval: 2000
        repeat: false
        onTriggered: root.shown = false
    }

    function iconFor(k, isMuted, v) {
        if (k === "brightness")
            return "display-brightness-symbolic";
        if (k === "kbd")
            return "keyboard-brightness-symbolic";
        if (k === "power") {
            if (v <= 0.4)
                return "power-profile-power-saver-symbolic";
            if (v >= 0.85)
                return "power-profile-performance-symbolic";
            return "power-profile-balanced-symbolic";
        }
        if (k === "rfkill")
            return isMuted ? "airplane-mode-symbolic" : "airplane-mode-disabled-symbolic";
        if (k === "camera")
            return isMuted ? "camera-disabled-symbolic" : "camera-web-symbolic";
        if (k === "mic")
            return isMuted ? "microphone-sensitivity-muted-symbolic"
                           : "audio-input-microphone-symbolic";
        if (isMuted || v <= 0.001)
            return "audio-volume-muted-symbolic";
        if (v < 0.34)
            return "audio-volume-low-symbolic";
        if (v < 0.67)
            return "audio-volume-medium-symbolic";
        return "audio-volume-high-symbolic";
    }

    function show(k, v, lbl, isMuted, customText) {
        root.kind = k;
        root.value = Math.max(0, Math.min(1, v));
        root.label = lbl;
        root.muted = isMuted === true;
        root.valueText = customText ? String(customText) : "";
        root.iconName = iconFor(k, root.muted, root.value);
        root.shown = true;
        fade.restart();
    }

    function hide() {
        root.shown = false;
        fade.stop();
    }
}
