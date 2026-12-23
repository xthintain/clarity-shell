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
    property var screenFrames: ({})
    property string _sessionDir: ""
    property string errorText: ""
    property int _grabGen: 0
    property int _cropGen: 0
    property bool _cancelled: false

    // Selection in logical screen coordinates for the active screen.
    property int selX: 0
    property int selY: 0
    property int selW: 0
    property int selH: 0
    property string selScreenName: ""
    property real selScreenW: 0
    property real selScreenH: 0
    property real selImgW: 0
    property real selImgH: 0

    readonly property bool hasSelection: root.selW > 1 && root.selH > 1

    // What the last confirmed shot did: "copy" | "save" | "none"
    property string lastAction: "none"
    property string lastRegion: ""

    // Where saved shots go when not copying. Respects XDG Pictures dir (e.g.
    // ~/图片/Screenshots on zh_CN locales) and falls back to ~/Pictures.
    property string _picturesDir: String(Quickshell.env("HOME") || "") + "/Pictures"
    readonly property string saveDir: root._picturesDir + "/Screenshots"

    Process {
        id: xdgPicProbe
        running: true
        command: ["sh", "-c", "command -v xdg-user-dir >/dev/null 2>&1 && xdg-user-dir PICTURES"]
        stdout: StdioCollector {
            onStreamFinished: {
                var p = String(text || "").trim().replace(/\/+$/, "");
                if (p !== "" && p !== String(Quickshell.env("HOME") || "").replace(/\/+$/, ""))
                    root._picturesDir = p;
            }
        }
    }

    function _tmpBase() {
        var rt = String(Quickshell.env("XDG_RUNTIME_DIR") || "").trim();
        if (rt !== "")
            return rt;
        var td = String(Quickshell.env("TMPDIR") || "").trim();
        return td !== "" ? td : "/tmp";
    }

    function _tmpDir() {
        return root._tmpBase() + "/clarity-shot-" + Date.now();
    }

    function _notifyError(msg) {
        console.warn("ScreenshotState:", msg);
        Quickshell.execDetached(["sh", "-c",
            "command -v notify-send >/dev/null 2>&1 && "
            + "notify-send -u critical -a 'Clarity Screenshot' 'Screenshot failed' \"$1\"",
            "_", String(msg || "Unknown error")]);
    }

    function frameForScreen(name) {
        if (name && root.screenFrames && root.screenFrames[name])
            return root.screenFrames[name];
        return root.frozenPath;
    }

    // ---- capture the frozen frame (per-output for multi-screen & HiDPI) ----
    Process {
        id: grabber
        property int gen: 0
        property string targetDir: ""
        property var expectedScreens: []
        command: ["sh", "-c", "true"]
        stderr: StdioCollector { id: grabberErr }
        onExited: function (code) {
            var g = grabber.gen;
            var dir = grabber.targetDir;
            var names = grabber.expectedScreens;
            if (g !== root._grabGen || root._cancelled) {
                if (dir !== "")
                    Quickshell.execDetached(["rm", "-rf", dir]);
                grabber.targetDir = "";
                grabber.expectedScreens = [];
                if (g === root._grabGen)
                    root.busy = false;
                return;
            }
            root.busy = false;
            grabber.targetDir = "";
            grabber.expectedScreens = [];

            if (code !== 0 || dir === "") {
                var detail = String(grabberErr.text || "").trim().split("\n")[0];
                root.errorText = detail !== ""
                    ? ("grim failed (exit " + code + "): " + detail)
                    : ("grim failed (exit " + code + ")");
                if (dir !== "")
                    Quickshell.execDetached(["rm", "-rf", dir]);
                root.active = false;
                root._notifyError(root.errorText);
                return;
            }
            root._cleanup();
            root._sessionDir = dir;
            var frames = {};
            var first = "";
            if (names.length > 0) {
                for (var i = 0; i < names.length; i++) {
                    var p = dir + "/" + names[i] + ".png";
                    frames[names[i]] = p;
                    if (first === "")
                        first = p;
                }
            } else {
                first = dir + "/all.png";
            }
            root.errorText = "";
            root.selX = 0;
            root.selY = 0;
            root.selW = 0;
            root.selH = 0;
            root.selScreenName = "";
            root.selScreenW = 0;
            root.selScreenH = 0;
            root.selImgW = 0;
            root.selImgH = 0;
            root.screenFrames = frames;
            root.frozenPath = first;
            root.active = true;
        }
    }

    function start() {
        if (root.busy)
            return;
        root.busy = true;
        root.errorText = "";
        root.lastAction = "none";

        var dir = root._tmpDir();
        var names = [];
        var screens = Quickshell.screens;
        if (screens) {
            for (var i = 0; i < screens.length; i++) {
                if (screens[i] && screens[i].name)
                    names.push(String(screens[i].name));
            }
        }
        root._cancelled = false;
        root._grabGen += 1;
        grabber.gen = root._grabGen;
        grabber.targetDir = dir;
        grabber.expectedScreens = names;
        if (names.length > 0) {
            grabber.command = ["sh", "-c",
                "dir=\"$1\"; shift; mkdir -p \"$dir\" || exit 1; "
                + "for m in \"$@\"; do grim -o \"$m\" \"$dir/$m.png\" || exit $?; done",
                "_", dir].concat(names);
        } else {
            grabber.command = ["sh", "-c",
                "mkdir -p \"$1\" && grim \"$1/all.png\"",
                "_", dir];
        }
        grabber.running = false;
        grabber.running = true;
    }

    // Cancel must stop any in-flight grabber/cropper and delete frozen frames.
    function cancel() {
        root._cancelled = true;
        root._grabGen += 1;
        root._cropGen += 1;
        if (grabber.running || grabber.targetDir !== "") {
            var pendingDir = grabber.targetDir;
            grabber.targetDir = "";
            grabber.expectedScreens = [];
            grabber.running = false;
            if (pendingDir !== "")
                Quickshell.execDetached(["rm", "-rf", pendingDir]);
        }
        if (cropper.running)
            cropper.running = false;
        root.busy = false;
        root.active = false;
        root.selW = 0;
        root.selH = 0;
        root.selScreenName = "";
        root.lastAction = "cancelled";
        root._cleanup();
    }

    function setSelection(x, y, w, h, screenName, screenW, screenH, imgW, imgH) {
        root.selX = Math.max(0, Math.round(x));
        root.selY = Math.max(0, Math.round(y));
        root.selW = Math.max(0, Math.round(w));
        root.selH = Math.max(0, Math.round(h));
        if (screenName !== undefined && screenName !== null)
            root.selScreenName = String(screenName);
        if (screenW !== undefined && screenW > 0)
            root.selScreenW = screenW;
        if (screenH !== undefined && screenH > 0)
            root.selScreenH = screenH;
        if (imgW !== undefined && imgW > 0)
            root.selImgW = imgW;
        if (imgH !== undefined && imgH > 0)
            root.selImgH = imgH;
    }

    // ---- crop out of the frozen frame --------------------------------------
    // Cropping the still image (not re-running grim) is what makes the overlay
    // honest: the pixels are exactly what the user saw.
    Process {
        id: cropper
        property int gen: 0
        property string mode: "copy"
        property string outPath: ""
        command: ["sh", "-c", "true"]
        stderr: StdioCollector { id: cropperErr }
        onExited: function (code) {
            var g = cropper.gen;
            if (g !== root._cropGen || root._cancelled) {
                if (g === root._cropGen)
                    root.busy = false;
                return;
            }
            root.busy = false;
            if (code !== 0) {
                var detail = String(cropperErr.text || "").trim().split("\n")[0];
                root.errorText = detail !== ""
                    ? ("crop failed (exit " + code + "): " + detail)
                    : ("crop failed (exit " + code + ")");
                root.lastAction = "failed";
                root._notifyError(root.errorText);
            } else {
                root.lastAction = cropper.mode === "save"
                    ? "save:" + cropper.outPath : "copy";
            }
            root.lastRegion = root.selW + "x" + root.selH
                            + "+" + root.selX + "+" + root.selY;
            root.active = false;
            root.selW = 0;
            root.selH = 0;
            root.selScreenName = "";
            root._cleanup();
        }
    }

    function _cleanup() {
        var dir = root._sessionDir;
        var p = root.frozenPath;
        root._sessionDir = "";
        root.frozenPath = "";
        root.screenFrames = ({});
        if (dir !== "")
            Quickshell.execDetached(["rm", "-rf", dir]);
        else if (p !== "")
            Quickshell.execDetached(["rm", "-f", p]);
    }

    function _globalGrimGeometry() {
        var ox = 0;
        var oy = 0;
        var screens = Quickshell.screens;
        if (screens && root.selScreenName !== "") {
            for (var i = 0; i < screens.length; i++) {
                if (screens[i] && screens[i].name === root.selScreenName) {
                    ox = screens[i].x || 0;
                    oy = screens[i].y || 0;
                    break;
                }
            }
        }
        return (ox + root.selX) + "," + (oy + root.selY) + " " + root.selW + "x" + root.selH;
    }

    function confirm(mode) {
        if (root.busy || !root.hasSelection)
            return;
        var srcPath = root.frameForScreen(root.selScreenName);
        if (srcPath === "")
            return;

        root.busy = true;
        root._cancelled = false;
        root._cropGen += 1;
        cropper.gen = root._cropGen;

        // Convert logical selection coordinates to physical image pixels for HiDPI.
        var scaleX = (root.selImgW > 0 && root.selScreenW > 0) ? (root.selImgW / root.selScreenW) : 1.0;
        var scaleY = (root.selImgH > 0 && root.selScreenH > 0) ? (root.selImgH / root.selScreenH) : 1.0;
        var px = Math.max(0, Math.round(root.selX * scaleX));
        var py = Math.max(0, Math.round(root.selY * scaleY));
        var pw = Math.max(1, Math.round(root.selW * scaleX));
        var ph = Math.max(1, Math.round(root.selH * scaleY));
        if (root.selImgW > 0 && px + pw > root.selImgW)
            pw = Math.max(1, Math.round(root.selImgW) - px);
        if (root.selImgH > 0 && py + ph > root.selImgH)
            ph = Math.max(1, Math.round(root.selImgH) - py);

        var geometry = pw + "x" + ph + "+" + px + "+" + py;
        var grimGeo = root._globalGrimGeometry();
        var cropHelper =
            "crop_img() { "
            + "if command -v magick >/dev/null 2>&1; then magick \"$1\" -crop \"$2\" +repage \"$3\"; "
            + "elif command -v convert >/dev/null 2>&1; then convert \"$1\" -crop \"$2\" +repage \"$3\"; "
            + "elif command -v grim >/dev/null 2>&1; then grim -g \"$4\" \"$3\"; "
            + "else return 127; fi; }; ";

        var tmpBase = root._tmpBase();
        if (mode === "save") {
            var out = root.saveDir + "/shot-" + Date.now() + ".png";
            cropper.mode = "save";
            cropper.outPath = out;
            cropper.command = ["sh", "-c",
                "export TMPDIR=\"$6\" MAGICK_TEMPORARY_PATH=\"$6\"; "
                + cropHelper
                + "mkdir -p \"$5\" && crop_img \"$1\" \"$2\" \"$3\" \"$4\" && [ -s \"$3\" ]",
                "_", srcPath, geometry, out, grimGeo, root.saveDir, tmpBase];
        } else {
            cropper.mode = "copy";
            cropper.outPath = "";
            cropper.command = ["sh", "-c",
                "export TMPDIR=\"$4\" MAGICK_TEMPORARY_PATH=\"$4\"; "
                + cropHelper
                + "tmp=$(mktemp \"$4/clarity-crop.XXXXXX.png\") || exit 1; "
                + "trap 'rm -f \"$tmp\"' EXIT; "
                + "crop_img \"$1\" \"$2\" \"$tmp\" \"$3\" && [ -s \"$tmp\" ] && wl-copy -t image/png < \"$tmp\"",
                "_", srcPath, geometry, grimGeo, tmpBase];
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
