// Finder.qml — macOS Finder-style file manager for Clarity Shell.
// One overlay window (⌘E) with a Favourites sidebar, back/forward/up toolbar,
// breadcrumb path bar, icon and list views, in-place search, an eye toggle for
// hidden files and a status bar with free disk space. Files open through
// xdg-open; folders navigate. The last directory, the view mode and the
// hidden-files toggle all persist through ShellState / PersistentProperties.
import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Wayland
import Quickshell.Hyprland
import Quickshell.Io
import ".."
import "../components"

PanelWindow {
    id: finder

    visible: ShellState.finderOpen
    WlrLayershell.namespace: "clarity-finder"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.OnDemand

    readonly property int panelWidth: 1000
    readonly property int panelHeight: 640
    readonly property real screenW: finder.screen ? finder.screen.width : 1920
    readonly property real screenH: finder.screen ? finder.screen.height : 1200

    anchors { top: true; left: true }
    margins {
        top: Math.max(16, (finder.screenH - finder.panelHeight) / 2)
        left: Math.max(16, (finder.screenW - finder.panelWidth) / 2)
    }
    implicitWidth: finder.panelWidth
    implicitHeight: finder.panelHeight
    color: "transparent"

    // Keyboard focus for search / Escape. A Finder window stays open when the
    // pointer goes elsewhere (unlike the Settings panel), so onCleared does
    // not close it.
    HyprlandFocusGrab {
        windows: [finder]
        active: finder.visible
        onCleared: {}
    }

    readonly property string home: String(Quickshell.env("HOME") || "/")

    // ---- navigation ---------------------------------------------------------
    property string path: ShellState.finderPath !== "" ? ShellState.finderPath : finder.home
    property var backStack: []
    property var forwardStack: []

    // ---- listing ------------------------------------------------------------
    property var entries: []
    property string selected: ""
    property string searchText: ""
    // View preferences live in ShellState so they persist with the directory.
    readonly property bool showHidden: ShellState.finderShowHidden
    readonly property string viewMode: ShellState.finderView
    property string freeSpace: ""
    property int maxEntries: 2000

    // ---- sidebar ------------------------------------------------------------
    property var favorites: []
    property var volumes: []

    readonly property var filteredEntries: {
        var q = finder.searchText.toLowerCase();
        if (q === "")
            return finder.entries;
        var out = [];
        for (var i = 0; i < finder.entries.length; i++) {
            if (finder.entries[i].name.toLowerCase().indexOf(q) >= 0)
                out.push(finder.entries[i]);
        }
        return out;
    }

    readonly property var crumbModel: {
        var parts = finder.path.split("/").filter(function (s) { return s !== ""; });
        var out = [{ label: "电脑", path: "/" }];
        var acc = "";
        for (var i = 0; i < parts.length; i++) {
            acc += "/" + parts[i];
            out.push({ label: parts[i], path: acc });
        }
        return out;
    }

    readonly property string folderTitle: {
        if (finder.path === "/")
            return "电脑";
        var n = finder.path.split("/").filter(function (s) { return s !== ""; });
        return n.length > 0 ? n[n.length - 1] : "/";
    }

    // ---- helpers ------------------------------------------------------------
    function joinPath(dir, name) {
        if (dir === "/")
            return "/" + name;
        return dir + "/" + name;
    }

    function parentPath(p) {
        if (p === "/" || p === "")
            return "/";
        var i = p.lastIndexOf("/");
        return i <= 0 ? "/" : p.slice(0, i);
    }

    function extOf(name) {
        var i = name.lastIndexOf(".");
        return i > 0 ? name.slice(i + 1).toLowerCase() : "";
    }

    function kindOf(e) {
        if (e.isDir)
            return "文件夹";
        var x = finder.extOf(e.name);
        if (["png", "jpg", "jpeg", "gif", "webp", "svg", "bmp", "avif", "tiff", "ico"].indexOf(x) >= 0)
            return "图像";
        if (["mp4", "mkv", "webm", "mov", "avi", "m4v"].indexOf(x) >= 0)
            return "影片";
        if (["mp3", "flac", "wav", "ogg", "m4a", "opus", "aac"].indexOf(x) >= 0)
            return "音频";
        if (["pdf"].indexOf(x) >= 0)
            return "PDF 文稿";
        if (["doc", "docx", "odt", "rtf"].indexOf(x) >= 0)
            return "文稿";
        if (["xls", "xlsx", "ods", "csv"].indexOf(x) >= 0)
            return "电子表格";
        if (["zip", "tar", "gz", "xz", "zst", "7z", "rar", "deb", "bz2"].indexOf(x) >= 0)
            return "归档";
        if (["sh", "bash", "zsh", "py", "js", "ts", "rs", "c", "cpp", "h", "lua", "qml"].indexOf(x) >= 0)
            return "源代码";
        if (["txt", "md", "rst", "log", "json", "yaml", "yml", "toml", "xml", "conf"].indexOf(x) >= 0)
            return "文本";
        if (x === "desktop")
            return "应用";
        if (["appimage", "exe", "bin"].indexOf(x) >= 0)
            return "可执行文件";
        return "文件";
    }

    function iconFor(e) {
        if (e.isDir)
            return Theme.themedIcon("folder", "/usr/share/icons/Adwaita/scalable/places/folder.svg");
        var kind = finder.kindOf(e);
        if (kind === "图像")
            return Theme.themedIcon("image-x-generic", "/usr/share/icons/Adwaita/scalable/mimetypes/image-x-generic.svg");
        if (kind === "影片")
            return Theme.themedIcon("video-x-generic", "/usr/share/icons/Adwaita/scalable/mimetypes/video-x-generic.svg");
        if (kind === "音频")
            return Theme.themedIcon("audio-x-generic", "/usr/share/icons/Adwaita/scalable/mimetypes/audio-x-generic.svg");
        if (kind === "PDF 文稿" || kind === "文稿")
            return Theme.themedIcon("x-office-document", "/usr/share/icons/Adwaita/scalable/mimetypes/x-office-document.svg");
        if (kind === "电子表格")
            return Theme.themedIcon("x-office-spreadsheet", "/usr/share/icons/Adwaita/scalable/mimetypes/x-office-spreadsheet.svg");
        if (kind === "归档")
            return Theme.themedIcon("package-x-generic", "/usr/share/icons/Adwaita/scalable/mimetypes/package-x-generic.svg");
        if (kind === "应用" || kind === "可执行文件")
            return Theme.themedIcon("application-x-executable", "/usr/share/icons/Adwaita/scalable/mimetypes/application-x-executable.svg");
        return Theme.themedIcon("text-x-generic", "/usr/share/icons/Adwaita/scalable/mimetypes/text-x-generic.svg");
    }

    function humanSize(b) {
        if (b >= 1073741824)
            return (b / 1073741824).toFixed(1) + " GB";
        if (b >= 1048576)
            return (b / 1048576).toFixed(1) + " MB";
        if (b >= 1024)
            return Math.round(b / 1024) + " KB";
        return b + " B";
    }

    function dateOf(secs) {
        if (!secs)
            return "";
        return Qt.formatDateTime(new Date(secs * 1000), "yyyy/M/d HH:mm");
    }

    function entryByName(name) {
        for (var i = 0; i < finder.entries.length; i++) {
            if (finder.entries[i].name === name)
                return finder.entries[i];
        }
        return null;
    }

    // ---- navigation actions -------------------------------------------------
    function go(p) {
        if (p === "" || p === finder.path) {
            listProc.run(finder.path);
            return;
        }
        finder.path = p;
        ShellState.finderPath = p;
        // selection/search reset and the listing run in onPathChanged
    }

    function navigate(p) {
        if (p === finder.path)
            return;
        finder.backStack = finder.backStack.concat([finder.path]);
        finder.forwardStack = [];
        finder.go(p);
    }

    function goBack() {
        if (finder.backStack.length === 0)
            return;
        var prev = finder.backStack[finder.backStack.length - 1];
        finder.backStack = finder.backStack.slice(0, -1);
        finder.forwardStack = [finder.path].concat(finder.forwardStack);
        finder.go(prev);
    }

    function goForward() {
        if (finder.forwardStack.length === 0)
            return;
        var nxt = finder.forwardStack[0];
        finder.forwardStack = finder.forwardStack.slice(1);
        finder.backStack = finder.backStack.concat([finder.path]);
        finder.go(nxt);
    }

    function goUp() {
        finder.navigate(finder.parentPath(finder.path));
    }

    function refresh() {
        listProc.run(finder.path);
    }

    function openEntry(e) {
        if (!e)
            return;
        if (e.isDir)
            finder.navigate(e.path);
        else
            Quickshell.execDetached(["xdg-open", e.path]);
    }

    function openSelected() {
        if (finder.selected !== "")
            finder.openEntry(finder.entryByName(finder.selected));
    }

    function close() {
        ShellState.finderOpen = false;
    }

    // ---- processes ----------------------------------------------------------
    Process {
        id: listProc
        property string requestedPath: ""
        command: ["sh", "-c", "true"]
        stdout: StdioCollector { id: listOut }
        function run(dir) {
            if (!dir || dir === "")
                return;
            // Abort any in-flight scan so stale output cannot race with a new directory.
            running = false;
            requestedPath = dir;
            command = ["sh", "-c",
                "d=\"$1\"; [ -d \"$d\" ] || exit 3; "
                + "find \"$d\" -mindepth 1 -maxdepth 1 -printf '%Y\\037%s\\037%T@\\037%f\\n' 2>/dev/null",
                "_", dir];
            running = true;
        }
        onExited: function (code) {
            // Ignore stale results if the user navigated elsewhere before exit.
            if (listProc.requestedPath !== finder.path)
                return;
            if (code !== 0) {
                finder.entries = [];
                finder.freeSpace = "";
                return;
            }
            finder.parseListing(String(listOut.text || ""), listProc.requestedPath);
        }
    }

    Process {
        id: freeProc
        property string requestedPath: ""
        command: ["sh", "-c", "true"]
        stdout: StdioCollector { id: freeOut }
        function run(dir) {
            if (!dir || dir === "")
                return;
            running = false;
            requestedPath = dir;
            command = ["sh", "-c", "df -B1 --output=avail -- \"$1\" | tail -1", "_", dir];
            running = true;
        }
        onExited: {
            if (freeProc.requestedPath !== finder.path)
                return;
            var b = parseInt(String(freeOut.text || "").trim(), 10);
            finder.freeSpace = isNaN(b) ? "" : finder.humanSize(b);
        }
    }

    Process {
        id: favProc
        command: ["sh", "-c",
            "for n in Desktop Documents Downloads Pictures Music Videos; do "
            + "[ -d \"$HOME/$n\" ] && printf '%s\\037%s\\n' \"$n\" \"$HOME/$n\"; done"]
        stdout: StdioCollector { id: favOut }
        onExited: {
            var labels = {
                Desktop: "桌面", Documents: "文稿", Downloads: "下载",
                Pictures: "图片", Music: "音乐", Videos: "影片"
            };
            var icons = {
                Desktop: "user-desktop-symbolic", Documents: "folder-documents-symbolic",
                Downloads: "folder-download-symbolic", Pictures: "folder-pictures-symbolic",
                Music: "folder-music-symbolic", Videos: "folder-videos-symbolic"
            };
            var colors = {
                Desktop: "#5E5CE6", Documents: "#30B0C7", Downloads: "#0A84FF",
                Pictures: "#FF9F0A", Music: "#FF375F", Videos: "#BF5AF2"
            };
            var lines = String(favOut.text || "").split("\n");
            var arr = [];
            for (var i = 0; i < lines.length; i++) {
                var p = lines[i].split("\u001f");
                if (p.length < 2 || p[1] === "")
                    continue;
                var iconName = icons[p[0]] || "folder-symbolic";
                arr.push({
                    key: p[0],
                    label: labels[p[0]] || p[0],
                    path: p[1],
                    icon: Theme.themedIcon(iconName,
                          "/usr/share/icons/Adwaita/symbolic/places/" + iconName + ".svg"),
                    color: colors[p[0]] || "#0A84FF"
                });
            }
            finder.favorites = arr;
        }
    }

    Process {
        id: volProc
        command: ["sh", "-c",
            "for d in /run/media/$USER/* /media/$USER/*; do [ -d \"$d\" ] && printf '%s\\n' \"$d\"; done"]
        stdout: StdioCollector { id: volOut }
        onExited: {
            var lines = String(volOut.text || "").split("\n");
            var arr = [];
            for (var i = 0; i < lines.length; i++) {
                var d = lines[i].trim();
                if (d === "")
                    continue;
                var parts = d.split("/");
                arr.push({
                    label: parts[parts.length - 1],
                    path: d,
                    icon: Theme.themedIcon("drive-harddisk-symbolic",
                          "/usr/share/icons/Adwaita/symbolic/devices/drive-harddisk-symbolic.svg"),
                    color: "#8E8E93"
                });
            }
            finder.volumes = arr;
        }
    }

    function parseListing(text, dirPath) {
        var baseDir = dirPath || finder.path;
        var lines = text.split("\n");
        var arr = [];
        for (var i = 0; i < lines.length; i++) {
            var line = lines[i];
            if (line === "")
                continue;
            var p = line.split("\u001f");
            if (p.length < 4)
                continue;
            var name = p.slice(3).join("\u001f");
            if (name === "." || name === "..")
                continue;
            if (!finder.showHidden && name.charAt(0) === ".")
                continue;
            arr.push({
                name: name,
                isDir: p[0] === "d",
                size: parseInt(p[1], 10) || 0,
                mtime: parseInt(p[2], 10) || 0,
                path: finder.joinPath(baseDir, name)
            });
        }
        arr.sort(function (a, b) {
            if (a.isDir !== b.isDir)
                return a.isDir ? -1 : 1;
            var an = a.name.toLowerCase();
            var bn = b.name.toLowerCase();
            return an < bn ? -1 : (an > bn ? 1 : 0);
        });
        if (arr.length > finder.maxEntries)
            arr = arr.slice(0, finder.maxEntries);
        finder.entries = arr;
        freeProc.run(baseDir);
    }

    // ---- lifecycle ----------------------------------------------------------
    property bool _openInitialized: false

    function _onOpened() {
        if (finder._openInitialized)
            return;
        finder._openInitialized = true;
        if (ShellState.finderPath !== "" && ShellState.finderPath !== finder.path)
            finder.path = ShellState.finderPath;
        favProc.running = true;
        volProc.running = true;
        listProc.run(finder.path);
    }

    onPathChanged: {
        finder.selected = "";
        finder.searchText = "";
        if (typeof searchField !== "undefined" && searchField.text !== "")
            searchField.text = "";
        if (finder.visible)
            listProc.run(finder.path);
    }

    Connections {
        target: ShellState
        function onFinderPathChanged() {
            if (ShellState.finderPath !== "" && ShellState.finderPath !== finder.path)
                finder.path = ShellState.finderPath;
        }

        function onFinderShowHiddenChanged() {
            if (finder.visible)
                listProc.run(finder.path);
        }
    }

    onVisibleChanged: {
        if (visible)
            finder._onOpened();
        else
            finder._openInitialized = false;
    }

    Component.onCompleted: {
        if (finder.visible)
            finder._onOpened();
    }

    Item {
        anchors.fill: parent
        focus: true
        Keys.onEscapePressed: {
            if (finder.searchText !== "") {
                finder.searchText = "";
                searchField.text = "";
            } else {
                finder.close();
            }
        }
        Keys.onReturnPressed: finder.openSelected()
        Keys.onUpPressed: finder.goUp()
        Keys.onPressed: function (ev) {
            if ((ev.modifiers & Qt.ControlModifier) && ev.key === Qt.Key_W) {
                ev.accepted = true;
                finder.close();
            }
        }
    }

    GlassPanel {
        anchors.fill: parent
        raised: true
        panelRadius: Theme.radiusPopover
        showHighlight: true

        RowLayout {
            anchors.fill: parent
            spacing: 0

            // ================= sidebar ======================================
            Rectangle {
                Layout.fillHeight: true
                Layout.preferredWidth: 210
                Layout.minimumWidth: 210
                Layout.maximumWidth: 210
                color: Theme.glassDeeper
                radius: Theme.radiusPopover

                Rectangle {
                    anchors { right: parent.right; top: parent.top; bottom: parent.bottom }
                    width: Theme.radiusPopover
                    color: parent.color
                }

                Flickable {
                    anchors { fill: parent; topMargin: 12; leftMargin: 8; rightMargin: 8 }
                    clip: true
                    contentWidth: width
                    contentHeight: sideCol.implicitHeight
                    boundsBehavior: Flickable.StopAtBounds

                    ColumnLayout {
                        id: sideCol
                        width: parent.width
                        spacing: 2

                        Text {
                            Layout.leftMargin: 8
                            Layout.bottomMargin: 4
                            text: "个人收藏"
                            color: Theme.textMuted
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontXs
                            font.weight: Font.Medium
                        }

                        // Home is always present.
                        Rectangle {
                            Layout.fillWidth: true
                            height: 30
                            radius: 6
                            color: finder.path === finder.home ? Theme.accent
                                   : (homeHover.hovered ? Theme.overlay14 : "transparent")
                            Behavior on color { ColorAnimation { duration: Motion.animFast; easing.type: Motion.easeType } }
                            HoverHandler { id: homeHover }

                            RowLayout {
                                anchors { fill: parent; leftMargin: 6; rightMargin: 8 }
                                spacing: 8
                                Rectangle {
                                    Layout.preferredWidth: 20
                                    Layout.preferredHeight: 20
                                    radius: 5
                                    color: "#0A84FF"
                                    TintedIcon {
                                        anchors { fill: parent; margins: 4 }
                                        tint: "white"
                                        source: Theme.themedIcon("user-home-symbolic",
                                                "/usr/share/icons/Adwaita/symbolic/places/user-home-symbolic.svg")
                                    }
                                }
                                Text {
                                    Layout.fillWidth: true
                                    text: "家目录"
                                    color: finder.path === finder.home ? Theme.textOnAccent : Theme.textPrimary
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Theme.fontMd
                                    elide: Text.ElideRight
                                }
                            }

                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: finder.navigate(finder.home)
                            }
                        }

                        Repeater {
                            model: finder.favorites

                            Rectangle {
                                Layout.fillWidth: true
                                height: 30
                                radius: 6
                                readonly property bool active: finder.path === modelData.path
                                color: active ? Theme.accent
                                       : (favHover.hovered ? Theme.overlay14 : "transparent")
                                Behavior on color { ColorAnimation { duration: Motion.animFast; easing.type: Motion.easeType } }
                                HoverHandler { id: favHover }

                                RowLayout {
                                    anchors { fill: parent; leftMargin: 6; rightMargin: 8 }
                                    spacing: 8
                                    Rectangle {
                                        Layout.preferredWidth: 20
                                        Layout.preferredHeight: 20
                                        radius: 5
                                        color: modelData.color
                                        TintedIcon {
                                            anchors { fill: parent; margins: 4 }
                                            tint: "white"
                                            source: modelData.icon
                                        }
                                    }
                                    Text {
                                        Layout.fillWidth: true
                                        text: modelData.label
                                        color: active ? Theme.textOnAccent : Theme.textPrimary
                                        font.family: Theme.fontFamily
                                        font.pixelSize: Theme.fontMd
                                        elide: Text.ElideRight
                                    }
                                }

                                MouseArea {
                                    anchors.fill: parent
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: finder.navigate(modelData.path)
                                }
                            }
                        }

                        Text {
                            Layout.leftMargin: 8
                            Layout.topMargin: 12
                            Layout.bottomMargin: 4
                            text: "位置"
                            color: Theme.textMuted
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontXs
                            font.weight: Font.Medium
                        }

                        Rectangle {
                            Layout.fillWidth: true
                            height: 30
                            radius: 6
                            color: finder.path === "/" ? Theme.accent
                                   : (rootHover.hovered ? Theme.overlay14 : "transparent")
                            Behavior on color { ColorAnimation { duration: Motion.animFast; easing.type: Motion.easeType } }
                            HoverHandler { id: rootHover }

                            RowLayout {
                                anchors { fill: parent; leftMargin: 6; rightMargin: 8 }
                                spacing: 8
                                Rectangle {
                                    Layout.preferredWidth: 20
                                    Layout.preferredHeight: 20
                                    radius: 5
                                    color: "#636366"
                                    TintedIcon {
                                        anchors { fill: parent; margins: 4 }
                                        tint: "white"
                                        source: Theme.themedIcon("drive-harddisk-symbolic",
                                                "/usr/share/icons/Adwaita/symbolic/devices/drive-harddisk-symbolic.svg")
                                    }
                                }
                                Text {
                                    Layout.fillWidth: true
                                    text: "电脑"
                                    color: finder.path === "/" ? Theme.textOnAccent : Theme.textPrimary
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Theme.fontMd
                                }
                            }

                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: finder.navigate("/")
                            }
                        }

                        Repeater {
                            model: finder.volumes

                            Rectangle {
                                Layout.fillWidth: true
                                height: 30
                                radius: 6
                                readonly property bool active: finder.path === modelData.path
                                color: active ? Theme.accent
                                       : (volHover.hovered ? Theme.overlay14 : "transparent")
                                Behavior on color { ColorAnimation { duration: Motion.animFast; easing.type: Motion.easeType } }
                                HoverHandler { id: volHover }

                                RowLayout {
                                    anchors { fill: parent; leftMargin: 6; rightMargin: 8 }
                                    spacing: 8
                                    Rectangle {
                                        Layout.preferredWidth: 20
                                        Layout.preferredHeight: 20
                                        radius: 5
                                        color: modelData.color
                                        TintedIcon {
                                            anchors { fill: parent; margins: 4 }
                                            tint: "white"
                                            source: modelData.icon
                                        }
                                    }
                                    Text {
                                        Layout.fillWidth: true
                                        text: modelData.label
                                        color: active ? Theme.textOnAccent : Theme.textPrimary
                                        font.family: Theme.fontFamily
                                        font.pixelSize: Theme.fontMd
                                        elide: Text.ElideRight
                                    }
                                }

                                MouseArea {
                                    anchors.fill: parent
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: finder.navigate(modelData.path)
                                }
                            }
                        }

                        Item { Layout.fillHeight: true }
                    }
                }
            }

            Rectangle { Layout.fillHeight: true; width: 1; color: Theme.separator }

            // ================= content ======================================
            ColumnLayout {
                Layout.fillWidth: true
                Layout.fillHeight: true
                spacing: 0

                // ---- toolbar ------------------------------------------------
                RowLayout {
                    Layout.fillWidth: true
                    Layout.leftMargin: 12
                    Layout.rightMargin: 12
                    Layout.topMargin: 10
                    spacing: 6

                    IconButton {
                        buttonSize: 26
                        iconSize: 14
                        buttonRadius: 6
                        opacity: finder.backStack.length > 0 ? 1 : 0.4
                        iconSource: Theme.themedIcon("go-previous-symbolic",
                                "/usr/share/icons/Adwaita/symbolic/actions/go-previous-symbolic.svg")
                        onClicked: finder.goBack()
                    }

                    IconButton {
                        buttonSize: 26
                        iconSize: 14
                        buttonRadius: 6
                        opacity: finder.forwardStack.length > 0 ? 1 : 0.4
                        iconSource: Theme.themedIcon("go-next-symbolic",
                                "/usr/share/icons/Adwaita/symbolic/actions/go-next-symbolic.svg")
                        onClicked: finder.goForward()
                    }

                    IconButton {
                        buttonSize: 26
                        iconSize: 14
                        buttonRadius: 6
                        iconSource: Theme.themedIcon("go-up-symbolic",
                                "/usr/share/icons/Adwaita/symbolic/actions/go-up-symbolic.svg")
                        onClicked: finder.goUp()
                    }

                    Text {
                        Layout.leftMargin: 6
                        Layout.fillWidth: true
                        text: finder.folderTitle
                        color: Theme.textPrimary
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontXl
                        font.weight: Font.DemiBold
                        elide: Text.ElideRight
                    }

                    // search
                    Rectangle {
                        Layout.preferredWidth: 190
                        height: 26
                        radius: 6
                        color: Theme.overlay0A
                        border.width: 1
                        border.color: searchField.activeFocus ? Theme.borderHover : Theme.border

                        RowLayout {
                            anchors { fill: parent; leftMargin: 7; rightMargin: 7 }
                            spacing: 5
                            Image {
                                Layout.preferredWidth: 11
                                Layout.preferredHeight: 11
                                sourceSize.width: 22
                                sourceSize.height: 22
                                fillMode: Image.PreserveAspectFit
                                opacity: 0.6
                                source: Theme.themedIcon("system-search-symbolic",
                                        "/usr/share/icons/Adwaita/symbolic/actions/system-search-symbolic.svg")
                            }
                            TextInput {
                                id: searchField
                                Layout.fillWidth: true
                                verticalAlignment: TextInput.AlignVCenter
                                color: Theme.textPrimary
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontSm
                                selectByMouse: true
                                onTextChanged: finder.searchText = text
                                Keys.onEscapePressed: {
                                    if (text !== "") {
                                        text = "";
                                        finder.searchText = "";
                                    } else {
                                        finder.close();
                                    }
                                }

                                Text {
                                    anchors.verticalCenter: parent.verticalCenter
                                    visible: searchField.text === ""
                                    text: "搜索"
                                    color: Theme.textMuted
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Theme.fontSm
                                }
                            }
                        }
                    }

                    // hidden files
                    IconButton {
                        buttonSize: 26
                        iconSize: 14
                        buttonRadius: 6
                        active: finder.showHidden
                        iconSource: Theme.themedIcon("view-reveal-symbolic",
                                "/usr/share/icons/Adwaita/symbolic/actions/view-reveal-symbolic.svg")
                        onClicked: ShellState.finderShowHidden = !ShellState.finderShowHidden
                    }

                    // view switcher
                    Rectangle {
                        width: 58
                        height: 26
                        radius: 6
                        color: Theme.overlay0A
                        border.width: 1
                        border.color: Theme.border

                        RowLayout {
                            anchors { fill: parent; margins: 2 }
                            spacing: 2

                            Rectangle {
                                Layout.fillWidth: true
                                Layout.fillHeight: true
                                radius: 4
                                color: finder.viewMode === "grid" ? Theme.accentSoft : "transparent"
                                Image {
                                    anchors.centerIn: parent
                                    width: 13
                                    height: 13
                                    sourceSize.width: 26
                                    sourceSize.height: 26
                                    fillMode: Image.PreserveAspectFit
                                    opacity: finder.viewMode === "grid" ? 1 : 0.6
                                    source: Theme.themedIcon("view-grid-symbolic",
                                            "/usr/share/icons/Adwaita/symbolic/actions/view-grid-symbolic.svg")
                                }
                                MouseArea {
                                    anchors.fill: parent
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: ShellState.finderView = "grid"
                                }
                            }

                            Rectangle {
                                Layout.fillWidth: true
                                Layout.fillHeight: true
                                radius: 4
                                color: finder.viewMode === "list" ? Theme.accentSoft : "transparent"
                                Image {
                                    anchors.centerIn: parent
                                    width: 13
                                    height: 13
                                    sourceSize.width: 26
                                    sourceSize.height: 26
                                    fillMode: Image.PreserveAspectFit
                                    opacity: finder.viewMode === "list" ? 1 : 0.6
                                    source: Theme.themedIcon("view-list-symbolic",
                                            "/usr/share/icons/Adwaita/symbolic/actions/view-list-symbolic.svg")
                                }
                                MouseArea {
                                    anchors.fill: parent
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: ShellState.finderView = "list"
                                }
                            }
                        }
                    }

                    Rectangle {
                        width: 26
                        height: 26
                        radius: Theme.radiusChip
                        color: closeHover.hovered ? Theme.overlay24 : Theme.overlay0A
                        Behavior on color { ColorAnimation { duration: Motion.animFast; easing.type: Motion.easeType } }
                        HoverHandler { id: closeHover }
                        Image {
                            anchors.centerIn: parent
                            width: 10
                            height: 10
                            sourceSize.width: 20
                            sourceSize.height: 20
                            fillMode: Image.PreserveAspectFit
                            opacity: 0.78
                            source: Theme.themedIcon("window-close-symbolic",
                                    "/usr/share/icons/Adwaita/symbolic/ui/window-close-symbolic.svg")
                        }
                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: finder.close()
                        }
                    }
                }

                // ---- breadcrumbs -------------------------------------------
                RowLayout {
                    Layout.fillWidth: true
                    Layout.leftMargin: 16
                    Layout.rightMargin: 16
                    Layout.topMargin: 8
                    spacing: 3

                    Repeater {
                        model: finder.crumbModel

                        RowLayout {
                            spacing: 3

                            Rectangle {
                                height: 20
                                radius: 4
                                width: crumbText.implicitWidth + 12
                                color: crumbHover.hovered ? Theme.overlay14 : "transparent"
                                HoverHandler { id: crumbHover }

                                Text {
                                    id: crumbText
                                    anchors.centerIn: parent
                                    text: modelData.label
                                    color: index === finder.crumbModel.length - 1
                                           ? Theme.textPrimary : Theme.textMuted
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Theme.fontXs
                                }

                                MouseArea {
                                    anchors.fill: parent
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: finder.navigate(modelData.path)
                                }
                            }

                            Text {
                                visible: index < finder.crumbModel.length - 1
                                text: "›"
                                color: Theme.textMuted
                                font.pixelSize: Theme.fontSm
                            }
                        }
                    }

                    Item { Layout.fillWidth: true }
                }

                // ---- status -------------------------------------------------
                Rectangle {
                    Layout.fillWidth: true
                    Layout.topMargin: 6
                    height: 1
                    color: Theme.separator
                }

                // ---- views --------------------------------------------------
                Item {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    clip: true

                    // icon grid
                    GridView {
                        anchors { fill: parent; margins: 12 }
                        visible: finder.viewMode === "grid"
                        clip: true
                        cellWidth: 112
                        cellHeight: 106
                        model: finder.filteredEntries

                        delegate: Rectangle {
                            width: GridView.view.cellWidth
                            height: GridView.view.cellHeight
                            radius: 8
                            color: finder.selected === modelData.name ? Theme.accentSoft
                                   : (gridHover.hovered ? Theme.overlay10 : "transparent")
                            border.width: finder.selected === modelData.name ? 1 : 0
                            border.color: Theme.accentBorder
                            Behavior on color { ColorAnimation { duration: Motion.animFast; easing.type: Motion.easeType } }
                            HoverHandler { id: gridHover }

                            Column {
                                anchors { fill: parent; topMargin: 10; leftMargin: 6; rightMargin: 6 }
                                spacing: 6

                                Image {
                                    anchors.horizontalCenter: parent.horizontalCenter
                                    width: 52
                                    height: 52
                                    sourceSize.width: 104
                                    sourceSize.height: 104
                                    fillMode: Image.PreserveAspectFit
                                    smooth: true
                                    source: finder.iconFor(modelData)
                                }

                                Text {
                                    width: parent.width
                                    text: modelData.name
                                    color: Theme.textPrimary
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Theme.fontSm
                                    horizontalAlignment: Text.AlignHCenter
                                    wrapMode: Text.Wrap
                                    maximumLineCount: 2
                                    elide: Text.ElideRight
                                    lineHeight: 0.95
                                }
                            }

                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: finder.selected = modelData.name
                                onDoubleClicked: finder.openEntry(modelData)
                            }
                        }
                    }

                    // list
                    ColumnLayout {
                        anchors { fill: parent; margins: 12 }
                        visible: finder.viewMode === "list"
                        spacing: 0

                        Rectangle {
                            Layout.fillWidth: true
                            height: 24
                            color: "transparent"

                            RowLayout {
                                anchors { fill: parent; leftMargin: 8; rightMargin: 8 }
                                spacing: 0

                                Text {
                                    Layout.fillWidth: true
                                    text: "名称"
                                    color: Theme.textMuted
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Theme.fontXs
                                }
                                Text {
                                    Layout.preferredWidth: 132
                                    text: "修改日期"
                                    color: Theme.textMuted
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Theme.fontXs
                                }
                                Text {
                                    Layout.preferredWidth: 76
                                    text: "大小"
                                    color: Theme.textMuted
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Theme.fontXs
                                }
                                Text {
                                    Layout.preferredWidth: 96
                                    text: "种类"
                                    color: Theme.textMuted
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Theme.fontXs
                                }
                            }
                        }

                        Rectangle {
                            Layout.fillWidth: true
                            height: 1
                            color: Theme.separator
                        }

                        ListView {
                            id: listView
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            clip: true
                            model: finder.filteredEntries
                            boundsBehavior: Flickable.StopAtBounds

                            delegate: Rectangle {
                                width: ListView.view.width
                                height: 28
                                radius: 5
                                color: finder.selected === modelData.name ? Theme.accentSoft
                                       : (listHover.hovered ? Theme.overlay10 : "transparent")
                                Behavior on color { ColorAnimation { duration: Motion.animFast; easing.type: Motion.easeType } }
                                HoverHandler { id: listHover }

                                RowLayout {
                                    anchors { fill: parent; leftMargin: 8; rightMargin: 8 }
                                    spacing: 0

                                    RowLayout {
                                        Layout.fillWidth: true
                                        spacing: 7
                                        Image {
                                            Layout.preferredWidth: 16
                                            Layout.preferredHeight: 16
                                            sourceSize.width: 32
                                            sourceSize.height: 32
                                            fillMode: Image.PreserveAspectFit
                                            source: finder.iconFor(modelData)
                                        }
                                        Text {
                                            Layout.fillWidth: true
                                            text: modelData.name
                                            color: Theme.textPrimary
                                            font.family: Theme.fontFamily
                                            font.pixelSize: Theme.fontMd
                                            elide: Text.ElideMiddle
                                        }
                                    }

                                    Text {
                                        Layout.preferredWidth: 132
                                        text: finder.dateOf(modelData.mtime)
                                        color: Theme.textMuted
                                        font.family: Theme.fontFamily
                                        font.pixelSize: Theme.fontSm
                                        elide: Text.ElideRight
                                    }
                                    Text {
                                        Layout.preferredWidth: 76
                                        text: modelData.isDir ? "—" : finder.humanSize(modelData.size)
                                        color: Theme.textMuted
                                        font.family: Theme.fontFamily
                                        font.pixelSize: Theme.fontSm
                                    }
                                    Text {
                                        Layout.preferredWidth: 96
                                        text: finder.kindOf(modelData)
                                        color: Theme.textMuted
                                        font.family: Theme.fontFamily
                                        font.pixelSize: Theme.fontSm
                                        elide: Text.ElideRight
                                    }
                                }

                                MouseArea {
                                    anchors.fill: parent
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: finder.selected = modelData.name
                                    onDoubleClicked: finder.openEntry(modelData)
                                }
                            }
                        }
                    }

                    // empty state
                    Column {
                        anchors.centerIn: parent
                        spacing: 8
                        visible: finder.filteredEntries.length === 0
                        Text {
                            anchors.horizontalCenter: parent.horizontalCenter
                            text: finder.searchText !== "" ? "没有匹配的项目" : "此文件夹为空"
                            color: Theme.textMuted
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontLg
                        }
                        Text {
                            anchors.horizontalCenter: parent.horizontalCenter
                            text: finder.path
                            color: Theme.textMuted
                            font.family: Theme.monoFamily
                            font.pixelSize: Theme.fontXs
                        }
                    }
                }

                // ---- status bar ---------------------------------------------
                Rectangle {
                    Layout.fillWidth: true
                    height: 1
                    color: Theme.separator
                }

                RowLayout {
                    Layout.fillWidth: true
                    Layout.leftMargin: 16
                    Layout.rightMargin: 16
                    Layout.topMargin: 5
                    Layout.bottomMargin: 7
                    spacing: 8

                    Text {
                        Layout.fillWidth: true
                        text: finder.filteredEntries.length + " 个项目"
                        color: Theme.textMuted
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontXs
                    }

                    Text {
                        visible: finder.freeSpace !== ""
                        text: "可用 " + finder.freeSpace
                        color: Theme.textMuted
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontXs
                    }
                }
            }
        }
    }
}
