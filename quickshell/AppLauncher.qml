// AppLauncher.qml — unified launch gateway shared by DockState and LauncherState
// (singleton). Delegates to ~/.local/bin/clarity-app-launch for FreeDesktop Exec
// parsing, bounded stderr monitoring, and failure/stale-lock notifications,
// falling back gracefully if the helper is unavailable.
pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io

Item {
    id: root
    width: 0
    height: 0

    readonly property string homeDir: String(Quickshell.env("HOME") || "")
    readonly property string helperPath: root.homeDir !== ""
        ? (root.homeDir + "/.local/bin/clarity-app-launch")
        : "clarity-app-launch"

    property bool _helperAvailable: false
    property string lastTarget: ""
    property string lastMode: "none"

    Process {
        id: probeProc
        command: ["test", "-x", root.helperPath]
        onExited: function (code) { root._helperAvailable = (code === 0); }
    }

    Component.onCompleted: {
        probeProc.running = true;
    }

    function _record(target, mode) {
        root.lastTarget = String(target || "");
        root.lastMode = mode;
    }

    function launchEntry(entry) {
        if (!entry)
            return false;
        var id = String(entry.id || entry.name || "").trim();
        if (root._helperAvailable && id !== "") {
            Quickshell.execDetached([
                root.helperPath, "launch",
                "--desktop-id", id,
                "--notify"
            ]);
            root._record(id, "helper-desktop");
            return true;
        }
        try {
            entry.execute();
            root._record(id, "direct-entry");
            return true;
        } catch (e) {
            return false;
        }
    }

    function launchDesktopId(desktopId, fallbackEntry) {
        var id = String(desktopId || "").trim();
        var entry = fallbackEntry || AppRegistry.desktopEntryFor(id);
        if (root._helperAvailable && id !== "") {
            var targetId = entry && entry.id ? String(entry.id) : id;
            Quickshell.execDetached([
                root.helperPath, "launch",
                "--desktop-id", targetId,
                "--notify"
            ]);
            root._record(targetId, "helper-desktop");
            return true;
        }
        if (entry)
            return root.launchEntry(entry);
        return false;
    }

    function launchExec(argv, displayName) {
        if (!argv || argv.length === 0)
            return false;
        var label = String(displayName || argv[0]);
        if (root._helperAvailable) {
            Quickshell.execDetached([
                root.helperPath, "launch-exec",
                "--name", label,
                "--notify",
                "--"
            ].concat(argv));
            root._record(label, "helper-exec");
            return true;
        }
        var curPath = String(Quickshell.env("PATH") || "/usr/local/bin:/usr/bin:/bin");
        var localBin = root.homeDir !== "" ? (root.homeDir + "/.local/bin") : "";
        if (localBin !== "" && String(argv[0]).indexOf("/") === -1
                && (":" + curPath + ":").indexOf(":" + localBin + ":") === -1) {
            Quickshell.execDetached(["env", "PATH=" + localBin + ":" + curPath].concat(argv));
        } else {
            Quickshell.execDetached(argv);
        }
        root._record(label, "direct-exec");
        return true;
    }
}
