// ScreenshotState.qml — frozen-frame region screenshot state (singleton).
// Replaces bare `grim -g "$(slurp)"` with a self-drawn overlay: grim grabs the
// whole screen once, the overlay shows that frozen frame, the user drags a
// rectangle, and the rectangle is cropped out of the frozen image (so nothing
// on screen can move between selection and capture).
pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io

Item {
    id: root
    width: 0
    height: 0

    // ---- state --------------------------------------------------------------
    property bool active: false
    property bool busy: false
    property string frozenPath: ""
    property string errorText: ""

    // Selection in screen coordinates (what grim -g understands).
    property int selX: 0
    property int selY: 0
    property int selW: 0
    property int selH: 0

    readonly property bool hasSelection: root.selW > 1 && root.selH > 1

    // What the last confirmed shot did: "copy" | "save" | "none"
    property string lastAction: "none"
    property string lastRegion: ""

    // Where saved shots go when not copying.
    readonly property string saveDir: String(Quickshell.env("HOME") || "") + "/Pictures/Screenshots"

    function _shellQuote(s) {
        return "'" + String(s).replace(/'/g, "'\\''") + "'";
    }

    function _tmpPath() {
        return "/tmp/clarity-shot-" + Date.now() + ".png";
    }

    // ---- capture the frozen frame ------------------------------------------
    Process {
        id: grabber
        property string target: ""
        command: ["sh", "-c", "true"]
        onExited: function (code) {
            root.busy = false;
            if (code !== 0 || grabber.target === "") {
                root.errorText = "grim failed (exit " + code + ")";
                if (grabber.target !== "")
                    Quickshell.execDetached(["rm", "-f", grabber.target]);
                grabber.target = "";
                root.active = false;
                return;
            }
            root.errorText = "";
            root.selW = 0;
            root.selH = 0;
            root.frozenPath = grabber.target;
            grabber.target = "";
            root.active = true;
        }
    }

    function start() {
        if (root.busy)
            return;
        root.busy = true;
        root.errorText = "";
        root.lastAction = "none";
        // Do NOT publish the path before grim has written the file: the overlay
        // Image would try to open a missing file, fail, and never retry (the
        // source URL does not change when the file later appears). Keep it in
        // grabber.target and publish only after a successful exit.
        grabber.target = root._tmpPath();
        grabber.command = ["grim", grabber.target];
        grabber.running = false;
        grabber.running = true;
    }

    // Cancel must delete the frozen frame: otherwise every dismissed overlay
    // leaves a /tmp/clarity-shot-*.png behind (the cropper's onExited is the
    // only other cleanup path, and cancel never reaches it).
    function cancel() {
        root.active = false;
        root.selW = 0;
        root.selH = 0;
        root.lastAction = "cancelled";
        root._cleanup();
    }

    function setSelection(x, y, w, h) {
        root.selX = Math.round(x);
        root.selY = Math.round(y);
        root.selW = Math.round(w);
        root.selH = Math.round(h);
    }

    // ---- crop out of the frozen frame --------------------------------------
    // Cropping the still image (not re-running grim) is what makes the overlay
    // honest: the pixels are exactly what the user saw.
    Process {
        id: cropper
        property string mode: "copy"
        property string outPath: ""
        command: ["sh", "-c", "true"]
        onExited: function (code) {
            root.busy = false;
            if (code !== 0) {
                root.errorText = "crop failed (exit " + code + ")";
                root.lastAction = "failed";
            } else {
                root.lastAction = cropper.mode === "save"
                    ? "save:" + cropper.outPath : "copy";
            }
            root.lastRegion = root.selW + "x" + root.selH
                            + "+" + root.selX + "+" + root.selY;
            root.active = false;
            root.selW = 0;
            root.selH = 0;
            root._cleanup();
        }
    }

    function _cleanup() {
        if (root.frozenPath === "")
            return;
        var p = root.frozenPath;
        root.frozenPath = "";
        Quickshell.execDetached(["rm", "-f", p]);
    }

    function confirm(mode) {
        if (!root.hasSelection || root.frozenPath === "")
            return;
        root.busy = true;
        var geometry = root.selW + "x" + root.selH + "+" + root.selX + "+" + root.selY;
        var src = root._shellQuote(root.frozenPath);

        if (mode === "save") {
            var out = root.saveDir + "/shot-" + Date.now() + ".png";
            cropper.mode = "save";
            cropper.outPath = out;
            cropper.command = ["sh", "-c",
                "mkdir -p " + root._shellQuote(root.saveDir)
                + " && magick " + src + " -crop " + geometry + " +repage "
                + root._shellQuote(out)];
        } else {
            cropper.mode = "copy";
            cropper.outPath = "";
            cropper.command = ["sh", "-c",
                "magick " + src + " -crop " + geometry + " +repage png:- | wl-copy -t image/png"];
        }
        cropper.running = false;
        cropper.running = true;
    }

    // ---- probing ------------------------------------------------------------
    function snapshot() {
        return JSON.stringify({
            active: root.active,
            busy: root.busy,
            hasSelection: root.hasSelection,
            region: root.selW + "x" + root.selH + "+" + root.selX + "+" + root.selY,
            lastAction: root.lastAction,
            lastRegion: root.lastRegion,
            error: root.errorText
        });
    }
}
