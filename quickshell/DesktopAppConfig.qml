// DesktopAppConfig.qml — state & process controller for the Settings → 应用快捷方式
// page (singleton). Drives ~/.local/bin/clarity-desktop-helper to inspect
// downloaded binaries, extract embedded logos, copy binaries into a user-chosen
// target directory, and manage FreeDesktop .desktop entries.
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
        ? (root.homeDir + "/.local/bin/clarity-desktop-helper")
        : "clarity-desktop-helper"

    // ---- form state ---------------------------------------------------------
    property string sourcePath: ""
    property string targetDir: root.homeDir !== "" ? (root.homeDir + "/.local/bin") : "~/.local/bin"
    property string copyMode: "file"          // "file" | "dir"
    property string appName: ""
    property string slug: ""
    property string comment: ""
    property string execArgs: ""
    property string category: "Utility"
    property string wmClass: ""
    property bool runInTerminal: false
    property bool pinToDock: true

    // ---- inspection & icon preview state ------------------------------------
    property string binaryKind: ""
    property string binaryKindLabel: ""
    property int binarySizeBytes: 0
    property string selectedIconPath: ""
    property string selectedIconLabel: ""
    property var iconCandidates: []           // [{ path, kind, width, height, source, label }]

    // ---- discovery & managed apps -------------------------------------------
    property var recentDownloads: []          // [{ path, name, kind, kindLabel }]
    property var managedApps: []              // [{ desktopId, desktopPath, name, slug, binaryPath, iconPath, ... }]

    // ---- UI busy / feedback state -------------------------------------------
    property bool scanning: false
    property bool inspecting: false
    property bool picking: false
    property bool installing: false
    property bool removing: false
    property string error: ""
    property string notice: ""
    property string statusKind: ""            // "" | "info" | "success" | "error"
    property bool justCreated: false
    property var lastInstalledEntry: null
    property string _pickKind: "binary"
    property bool _activatedOnce: false

    Timer {
        id: createdResetTimer
        interval: 2600
        repeat: false
        onTriggered: root.justCreated = false
    }

    // ---- inline file/directory browser (zero portal/layer-shell conflict) ---
    property bool browserOpen: false
    property string browserKind: "binary"     // "binary" | "icon" | "dir"
    property string browserTitle: ""
    property string browserDir: ""
    property string browserParent: ""
    property var browserEntries: []           // [{ name, path, isDir, kind, kindLabel, sizeBytes }]
    property bool browserLoading: false
    property bool browserShowAll: false
    property bool browserShowHidden: false

    readonly property var browserShortcuts: [
        { label: "下载", path: root.homeDir !== "" ? (root.homeDir + "/Downloads") : "~" },
        { label: "主目录", path: root.homeDir !== "" ? root.homeDir : "~" },
        { label: "~/.local/bin", path: root.homeDir !== "" ? (root.homeDir + "/.local/bin") : "~/.local/bin" },
        { label: "~/Applications", path: root.homeDir !== "" ? (root.homeDir + "/Applications") : "~/Applications" },
        { label: "图片", path: root.homeDir !== "" ? (root.homeDir + "/Pictures") : "~" },
        { label: "/", path: "/" }
    ]

    readonly property var categoryOptions: [
        { key: "Utility",     label: "实用工具" },
        { key: "Development", label: "开发工具" },
        { key: "Network",     label: "网络应用" },
        { key: "Graphics",    label: "图形图像" },
        { key: "AudioVideo",  label: "影音娱乐" },
        { key: "Office",      label: "办公文档" },
        { key: "Game",        label: "游戏" },
        { key: "System",      label: "系统工具" }
    ]

    readonly property var targetPresets: [
        { label: "~/.local/bin",   path: root.homeDir !== "" ? (root.homeDir + "/.local/bin") : "~/.local/bin" },
        { label: "~/Applications", path: root.homeDir !== "" ? (root.homeDir + "/Applications") : "~/Applications" },
        { label: "~/.local/opt",   path: root.homeDir !== "" ? (root.homeDir + "/.local/opt") : "~/.local/opt" }
    ]

    function fileUrl(path) {
        var s = String(path || "").trim();
        if (s === "")
            return "";
        if (s.indexOf("file://") === 0)
            return s;
        var parts = s.split("/");
        for (var i = 0; i < parts.length; i++)
            parts[i] = encodeURIComponent(parts[i]);
        return "file://" + parts.join("/");
    }

    function formatSize(bytes) {
        var b = Number(bytes || 0);
        if (b <= 0) return "";
        if (b < 1024) return b + " B";
        if (b < 1024 * 1024) return (b / 1024).toFixed(1) + " KiB";
        return (b / (1024 * 1024)).toFixed(1) + " MiB";
    }

    function activate() {
        root.refreshManaged();
        if (!root._activatedOnce) {
            root._activatedOnce = true;
            root.scanDownloads();
        }
    }

    function resetForm() {
        root.sourcePath = "";
        root.targetDir = root.homeDir !== "" ? (root.homeDir + "/.local/bin") : "~/.local/bin";
        root.copyMode = "file";
        root.appName = "";
        root.slug = "";
        root.comment = "";
        root.execArgs = "";
        root.category = "Utility";
        root.wmClass = "";
        root.runInTerminal = false;
        root.binaryKind = "";
        root.binaryKindLabel = "";
        root.binarySizeBytes = 0;
        root.selectedIconPath = "";
        root.selectedIconLabel = "";
        root.iconCandidates = [];
        root.error = "";
        root.notice = "";
        root.statusKind = "";
        root.justCreated = false;
        root.lastInstalledEntry = null;
        createdResetTimer.stop();
    }

    function chooseCandidate(cand) {
        if (!cand || !cand.path)
            return;
        root.selectedIconPath = String(cand.path);
        root.selectedIconLabel = String(cand.label || "");
    }

    function selectBinary(path) {
        var p = String(path || "").trim();
        root.sourcePath = p;
        root.error = "";
        root.notice = "";
        if (p !== "")
            root.inspectSource();
    }

    // ---- processes ----------------------------------------------------------
    Process {
        id: scanProc
        command: ["python3", root.helperPath, "scan-downloads"]
        stdout: StdioCollector { id: scanOut }
        onStarted: root.scanning = true
        onExited: function (code) {
            root.scanning = false;
            if (code !== 0)
                return;
            try {
                var d = JSON.parse(String(scanOut.text || "{}"));
                if (d.ok && d.items)
                    root.recentDownloads = d.items;
            } catch (e) {}
        }
    }

    function scanDownloads() {
        if (scanProc.running)
            return;
        scanProc.command = ["python3", root.helperPath, "scan-downloads"];
        scanProc.running = true;
    }

    Process {
        id: listProc
        command: ["python3", root.helperPath, "list"]
        stdout: StdioCollector { id: listOut }
        onExited: function (code) {
            if (code !== 0)
                return;
            try {
                var d = JSON.parse(String(listOut.text || "{}"));
                if (d.ok && d.entries)
                    root.managedApps = d.entries;
            } catch (e) {}
        }
    }

    function refreshManaged() {
        if (listProc.running)
            return;
        listProc.command = ["python3", root.helperPath, "list"];
        listProc.running = true;
    }

    Process {
        id: inspectProc
        command: ["sh", "-c", "true"]
        stdout: StdioCollector { id: inspectOut }
        stderr: StdioCollector { id: inspectErr }
        onStarted: {
            root.inspecting = true;
            root.error = "";
        }
        onExited: function (code) {
            root.inspecting = false;
            var txt = String(inspectOut.text || "").trim();
            try {
                var d = JSON.parse(txt || "{}");
                if (!d.ok) {
                    root.error = String(d.error || "解析二进制文件失败");
                    return;
                }
                root.sourcePath = String(d.sourcePath || root.sourcePath);
                root.binaryKind = String(d.binaryKind || "");
                root.binaryKindLabel = String(d.binaryKindLabel || "");
                root.binarySizeBytes = Number(d.sizeBytes || 0);
                root.appName = String(d.name || "");
                root.slug = String(d.slug || "");
                root.comment = String(d.comment || "");
                root.category = String(d.category || "Utility");
                root.wmClass = String(d.wmClass || "");
                root.runInTerminal = Boolean(d.terminal);
                root.selectedIconPath = String(d.selectedIcon || "");
                root.selectedIconLabel = String(d.selectedIconLabel || "");
                root.iconCandidates = d.candidates || [];
                root.statusKind = "info";
                root.notice = "已识别 " + root.binaryKindLabel
                    + (root.selectedIconLabel !== "" ? (" · " + root.selectedIconLabel) : "");
            } catch (e) {
                root.statusKind = "error";
                root.error = String(inspectErr.text || "").trim() || ("无法解析二进制信息 (exit " + code + ")");
            }
        }
    }

    function inspectSource() {
        var p = String(root.sourcePath || "").trim();
        if (p === "") {
            root.error = "请先选择或输入二进制文件路径";
            return;
        }
        if (inspectProc.running)
            return;
        root.notice = "";
        inspectProc.command = ["python3", root.helperPath, "inspect", p];
        inspectProc.running = true;
    }

    Process {
        id: pickProc
        command: ["sh", "-c", "true"]
        stdout: StdioCollector { id: pickOut }
        stderr: StdioCollector { id: pickErr }
        onStarted: root.picking = true
        onExited: function (code) {
            root.picking = false;
            var txt = String(pickOut.text || "").trim();
            try {
                var d = JSON.parse(txt || "{}");
                if (!d.ok) {
                    root.error = String(d.error || "无法打开文件选择器");
                    return;
                }
                if (d.cancelled || !d.path)
                    return;
                if (root._pickKind === "binary") {
                    root.selectBinary(d.path);
                } else if (root._pickKind === "dir") {
                    root.targetDir = String(d.path);
                    root.error = "";
                } else if (root._pickKind === "icon") {
                    root.selectedIconPath = String(d.path);
                    root.selectedIconLabel = "自定义图标";
                    root.error = "";
                }
            } catch (e) {
                if (code !== 0)
                    root.error = String(pickErr.text || "").trim() || "打开文件选择器失败";
            }
        }
    }

    Process {
        id: browseProc
        command: ["sh", "-c", "true"]
        stdout: StdioCollector { id: browseOut }
        stderr: StdioCollector { id: browseErr }
        onStarted: root.browserLoading = true
        onExited: function (code) {
            root.browserLoading = false;
            var txt = String(browseOut.text || "").trim();
            try {
                var d = JSON.parse(txt || "{}");
                if (!d.ok) {
                    root.error = String(d.error || "无法读取目录");
                    return;
                }
                root.browserDir = String(d.dir || root.browserDir);
                root.browserParent = String(d.parent || "");
                root.browserEntries = d.entries || [];
            } catch (e) {
                if (code !== 0)
                    root.error = String(browseErr.text || "").trim() || "读取目录失败";
            }
        }
    }

    function openBrowser(kind, title, startDir) {
        root.browserKind = kind || "binary";
        root.browserTitle = title || (kind === "dir" ? "选择目标目录" : (kind === "icon" ? "选择自定义图标" : "选择下载的二进制文件"));
        root.browserShowAll = false;
        root.browserShowHidden = (kind === "dir" && String(startDir || "").indexOf("/.") >= 0);
        root.browserOpen = true;
        root.error = "";
        var initial = String(startDir || "").trim();
        if (initial === "") {
            if (kind === "icon")
                initial = root.homeDir !== "" ? (root.homeDir + "/Pictures") : "~";
            else if (kind === "dir")
                initial = root.targetDir || root.homeDir || "~";
            else
                initial = root.homeDir !== "" ? (root.homeDir + "/Downloads") : "~";
        }
        root.browseTo(initial);
    }

    function closeBrowser() {
        root.browserOpen = false;
    }

    function browseTo(dirPath) {
        var target = String(dirPath || "").trim() || root.homeDir || "/";
        if (browseProc.running)
            browseProc.running = false;
        var cmd = [
            "python3", root.helperPath, "list-dir",
            "--path", target,
            "--kind", root.browserKind || "binary"
        ];
        if (root.browserShowAll)
            cmd.push("--all");
        if (root.browserShowHidden)
            cmd.push("--hidden");
        browseProc.command = cmd;
        browseProc.running = true;
    }

    function toggleBrowserShowAll() {
        root.browserShowAll = !root.browserShowAll;
        root.browseTo(root.browserDir);
    }

    function toggleBrowserShowHidden() {
        root.browserShowHidden = !root.browserShowHidden;
        root.browseTo(root.browserDir);
    }

    function pickBrowserEntry(entry) {
        if (!entry || !entry.path)
            return;
        if (entry.isDir) {
            root.browseTo(entry.path);
            return;
        }
        if (root.browserKind === "binary") {
            root.browserOpen = false;
            root.selectBinary(entry.path);
        } else if (root.browserKind === "icon") {
            root.browserOpen = false;
            root.selectedIconPath = String(entry.path);
            root.selectedIconLabel = "自定义图标";
            root.error = "";
        }
    }

    function confirmBrowserDir() {
        if (root.browserDir === "")
            return;
        root.targetDir = root.browserDir;
        root.browserOpen = false;
        root.error = "";
    }

    function pickFile(kind, title, startDir) {
        root.openBrowser(kind, title, startDir);
    }

    Process {
        id: installProc
        command: ["sh", "-c", "true"]
        stdout: StdioCollector { id: installOut }
        stderr: StdioCollector { id: installErr }
        onStarted: {
            root.installing = true;
            root.justCreated = false;
            createdResetTimer.stop();
            root.error = "";
            root.statusKind = "info";
            root.notice = "正在复制二进制并生成 .desktop…";
        }
        onExited: function (code) {
            root.installing = false;
            var txt = String(installOut.text || "").trim();
            try {
                var d = JSON.parse(txt || "{}");
                if (!d.ok) {
                    root.statusKind = "error";
                    root.error = String(d.error || "创建快捷方式失败");
                    return;
                }
                var entry = d.entry || {};
                root.lastInstalledEntry = entry;
                if (root.pinToDock && entry.desktopId) {
                    root.pinManaged(entry);
                }
                root.statusKind = "success";
                root.notice = "已创建「" + (entry.name || root.appName) + "」→ " + (entry.binaryPath || root.targetDir);
                root.justCreated = true;
                createdResetTimer.restart();
                root.refreshManaged();
            } catch (e) {
                root.statusKind = "error";
                root.error = String(installErr.text || "").trim() || ("创建失败 (exit " + code + ")");
            }
        }
    }

    function installApp() {
        var src = String(root.sourcePath || "").trim();
        var dst = String(root.targetDir || "").trim();
        var name = String(root.appName || "").trim();
        if (src === "") {
            root.error = "请先选择要安装的二进制文件";
            return;
        }
        if (dst === "") {
            root.error = "请指定二进制复制的目标目录";
            return;
        }
        if (name === "") {
            root.error = "请填写应用名称";
            return;
        }
        if (installProc.running)
            return;

        var cmd = [
            "python3", root.helperPath, "install",
            "--source", src,
            "--target-dir", dst,
            "--copy-mode", root.copyMode,
            "--name", name,
            "--category", root.category || "Utility"
        ];
        if (String(root.slug || "").trim() !== "")
            cmd.push("--slug", String(root.slug).trim());
        if (String(root.comment || "").trim() !== "")
            cmd.push("--comment", String(root.comment).trim());
        if (String(root.execArgs || "").trim() !== "")
            cmd.push("--args", String(root.execArgs).trim());
        if (String(root.wmClass || "").trim() !== "")
            cmd.push("--wm-class", String(root.wmClass).trim());
        if (root.runInTerminal)
            cmd.push("--terminal");
        if (String(root.selectedIconPath || "").trim() !== "")
            cmd.push("--icon-path", String(root.selectedIconPath).trim());

        installProc.command = cmd;
        installProc.running = true;
    }

    Process {
        id: removeProc
        command: ["sh", "-c", "true"]
        stdout: StdioCollector { id: removeOut }
        stderr: StdioCollector { id: removeErr }
        onStarted: {
            root.removing = true;
            root.error = "";
        }
        onExited: function (code) {
            root.removing = false;
            var txt = String(removeOut.text || "").trim();
            try {
                var d = JSON.parse(txt || "{}");
                if (!d.ok) {
                    root.statusKind = "error";
                    root.error = String(d.error || "删除失败");
                    return;
                }
                root.statusKind = "success";
                root.notice = d.removedBinary ? "已删除快捷方式及复制的二进制文件" : "已删除快捷方式";
                root.refreshManaged();
            } catch (e) {
                root.error = String(removeErr.text || "").trim() || ("删除失败 (exit " + code + ")");
            }
        }
    }

    function removeManaged(entry, deleteBinary) {
        if (!entry || !entry.desktopPath || removeProc.running)
            return;
        var cmd = ["python3", root.helperPath, "remove", "--desktop-path", String(entry.desktopPath)];
        if (deleteBinary)
            cmd.push("--delete-binary");
        removeProc.command = cmd;
        removeProc.running = true;
    }

    function launchManaged(entry) {
        if (!entry)
            return;
        var id = String(entry.desktopId || "").trim();
        var bin = String(entry.binaryPath || "").trim();
        if (id !== "" && bin !== "") {
            Quickshell.execDetached([
                "sh", "-c",
                "if command -v gtk-launch >/dev/null 2>&1; then exec gtk-launch \"$1\"; else exec \"$2\"; fi",
                "_", id, bin
            ]);
            return;
        }
        if (bin !== "")
            Quickshell.execDetached([bin]);
    }

    function pinManaged(entry) {
        if (!entry)
            return;
        var id = String(entry.desktopId || entry.slug || "");
        if (id === "")
            return;
        var iconPath = String(entry.iconPath || "");
        var ok = DockState.pinApp({
            name: String(entry.name || id),
            appId: id,
            cmd: String(entry.binaryPath || id),
            icon: String(entry.iconName || id),
            iconSource: iconPath !== "" ? root.fileUrl(iconPath) : "",
            match: entry.wmClass ? [String(entry.wmClass), id] : [id]
        });
        if (ok) {
            root.statusKind = "success";
            root.notice = "已将「" + (entry.name || id) + "」固定到底栏";
        }
    }
}
