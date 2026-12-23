// IconFallback.qml — Live XDG filesystem icon resolver (singleton).
// Qt's QIconLoader / QIconCacheGtkReader mmaps icon-theme.cache at process
// startup and never re-opens it after package managers run
// gtk-update-icon-cache (leaving the old inode `(deleted)` in /proc/pid/maps).
// As a result, newly installed apps appear in DesktopEntries immediately while
// Quickshell.iconPath() returns "" until the shell process restarts.
//
// Fast path: Quickshell.iconPath(name, true) handles already-indexed theme
// icons with zero I/O. On miss, we fall back to a lightweight async index of
// standard hicolor/pixmaps/Flatpak icon directories and bump `revision` so
// Dock, Launcher, and Tray bindings re-evaluate reactively.
pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io

Item {
    id: root
    width: 0
    height: 0

    // Incremented whenever the disk icon index changes. Consumers that call
    // resolve() inside a QML binding automatically re-evaluate on change.
    property int revision: 0

    // Lowercased icon stem -> "file:///..." URL.
    property var _index: ({})
    property bool _hasScanned: false
    property bool _forceNextScan: false
    // Plain JS object so mutating scanQueued emits zero QML notify signals
    // (avoids binding loops when resolve() runs inside an active QML binding).
    readonly property var _priv: ({ scanQueued: false })
    property double _lastScanMs: 0
    readonly property int _minRescanGapMs: 2500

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

    function _stripExt(name) {
        return String(name || "").replace(/\.(svgz|svg|png|webp|xpm|ico)$/i, "");
    }

    function scheduleScan(force) {
        if (force)
            root._forceNextScan = true;
        if (scanProc.running)
            return;
        var now = Date.now();
        if (!root._forceNextScan && root._hasScanned && (now - root._lastScanMs) < root._minRescanGapMs)
            return;
        if (!scanTimer.running)
            scanTimer.start();
    }

    function resolve(name) {
        // Touch revision so QML bindings calling resolve() subscribe to updates.
        var _rev = root.revision;
        var raw = String(name || "").trim();
        if (raw === "")
            return "";
        if (raw.indexOf("file://") === 0 || raw.indexOf("image://") === 0)
            return raw;
        if (raw.charAt(0) === "/")
            return root.fileUrl(raw);

        // Fast path: Qt icon theme lookup (zero disk I/O).
        var direct = Quickshell.iconPath(raw, true);
        if (direct !== "")
            return direct;
        var low = raw.toLowerCase();
        if (low !== raw) {
            var directLow = Quickshell.iconPath(low, true);
            if (directLow !== "")
                return directLow;
        }

        // Disk fallback for newly installed icons absent from Qt's stale cache.
        var key = root._stripExt(low);
        var hit = root._index[key];
        if (hit && hit !== "")
            return hit;
        // Cross-match symbolic / non-symbolic names across older or non-Adwaita themes.
        if (key.length > 9 && key.slice(-9) === "-symbolic") {
            var baseHit = root._index[key.slice(0, -9)];
            if (baseHit && baseHit !== "")
                return baseHit;
        } else {
            var symHit = root._index[key + "-symbolic"];
            if (symHit && symHit !== "")
                return symHit;
        }

        if (!root._priv.scanQueued) {
            root._priv.scanQueued = true;
            Qt.callLater(function () {
                root._priv.scanQueued = false;
                root.scheduleScan(false);
            });
        }
        return "";
    }

    Timer {
        id: scanTimer
        interval: 200
        repeat: false
        onTriggered: {
            if (scanProc.running)
                return;
            root._forceNextScan = false;
            scanProc.running = true;
        }
    }

    // Fast (~6ms) XDG hicolor/pixmaps/Flatpak icon scanner with AdwaitaLegacy/
    // Adwaita fallback for freedesktop status icons (e.g. dialog-warning) when
    // Qt runs without a desktop platform theme plugin (theme defaults to hicolor).
    readonly property string _scanScript:
        "import json, os, re\n" +
        "home = os.path.expanduser('~')\n" +
        "roots = [\n" +
        "    (os.path.join(home, '.local/share/icons/hicolor'), 30, True, 1),\n" +
        "    (os.path.join(home, '.local/share/icons'), 28, False, 1),\n" +
        "    (os.path.join(home, '.local/share/pixmaps'), 24, True, 1),\n" +
        "    (os.path.join(home, '.local/share/flatpak/exports/share/icons/hicolor'), 20, True, 1),\n" +
        "    ('/var/lib/flatpak/exports/share/icons/hicolor', 16, True, 1),\n" +
        "    ('/usr/local/share/icons/hicolor', 12, True, 1),\n" +
        "    ('/usr/local/share/pixmaps', 10, True, 1),\n" +
        "    ('/usr/share/icons/hicolor', 8, True, 1),\n" +
        "    ('/usr/share/pixmaps', 4, True, 1),\n" +
        "    ('/usr/share/icons/AdwaitaLegacy', 2, True, 0),\n" +
        "    ('/usr/share/icons/Adwaita', 1, True, 0),\n" +
        "    ('/usr/share/icons/breeze', 1, True, 0),\n" +
        "    ('/usr/share/icons/Papirus', 1, True, 0),\n" +
        "]\n" +
        "seen_bases = set(os.path.realpath(r[0]) for r in roots if os.path.isdir(r[0]))\n" +
        "for d in os.environ.get('XDG_DATA_DIRS', '').split(':'):\n" +
        "    if not d:\n" +
        "        continue\n" +
        "    for sub, p, t in (\n" +
        "        ('icons/hicolor', 6, 1), ('pixmaps', 2, 1),\n" +
        "        ('icons/AdwaitaLegacy', 2, 0), ('icons/Adwaita', 1, 0),\n" +
        "        ('icons/breeze', 1, 0), ('icons/Papirus', 1, 0),\n" +
        "    ):\n" +
        "        cand = os.path.join(d, sub)\n" +
        "        if os.path.isdir(cand):\n" +
        "            rp = os.path.realpath(cand)\n" +
        "            if rp not in seen_bases:\n" +
        "                seen_bases.add(rp)\n" +
        "                roots.append((cand, p, True, t))\n" +
        "exts = {'.svg': 40, '.png': 30, '.webp': 20, '.xpm': 10}\n" +
        "size_re = re.compile(r'^(\\d+)x\\d+(?:@(\\d+))?$')\n" +
        "best = {}\n" +
        "def rank_dir(parts):\n" +
        "    for p in parts:\n" +
        "        if p == 'scalable':\n" +
        "            return 1000\n" +
        "        m = size_re.match(p)\n" +
        "        if m:\n" +
        "            return int(m.group(1)) * int(m.group(2) or 1)\n" +
        "    return 64\n" +
        "def consider(full, fn, parts, prio, is_pixmaps, tier):\n" +
        "    stem, ext = os.path.splitext(fn)\n" +
        "    el = ext.lower()\n" +
        "    if el not in exts or not stem:\n" +
        "        return\n" +
        "    key = stem.lower()\n" +
        "    cat = 500 if (is_pixmaps or 'apps' in parts) else 0\n" +
        "    score = (tier, cat + rank_dir(parts), exts[el], prio)\n" +
        "    prev = best.get(key)\n" +
        "    if prev is None or score > prev[0]:\n" +
        "        best[key] = (score, full)\n" +
        "for base, prio, recursive, tier in roots:\n" +
        "    if not os.path.isdir(base):\n" +
        "        continue\n" +
        "    is_pixmaps = base.endswith('pixmaps') or not recursive\n" +
        "    if not recursive:\n" +
        "        try:\n" +
        "            for fn in os.listdir(base):\n" +
        "                full = os.path.join(base, fn)\n" +
        "                if os.path.isfile(full):\n" +
        "                    consider(full, fn, [], prio, True, tier)\n" +
        "        except OSError:\n" +
        "            pass\n" +
        "        continue\n" +
        "    for dirpath, dirs, filenames in os.walk(base):\n" +
        "        dirs[:] = [d for d in dirs if d != 'cursors']\n" +
        "        rel = os.path.relpath(dirpath, base)\n" +
        "        parts = [] if rel == '.' else rel.split(os.sep)\n" +
        "        for fn in filenames:\n" +
        "            consider(os.path.join(dirpath, fn), fn, parts, prio, is_pixmaps, tier)\n" +
        "print(json.dumps({k: v[1] for k, v in best.items()}, separators=(',', ':')))\n"

    Process {
        id: scanProc
        command: ["python3", "-c", root._scanScript]
        stdout: StdioCollector { id: scanOut }
        onExited: function (code) {
            root._hasScanned = true;
            root._lastScanMs = Date.now();
            if (code === 0) {
                var raw = String(scanOut.text || "").trim();
                if (raw !== "") {
                    try {
                        var parsed = JSON.parse(raw);
                        if (parsed && typeof parsed === "object") {
                            var next = {};
                            var changed = false;
                            var nextCount = 0;
                            for (var k in parsed) {
                                var url = root.fileUrl(parsed[k]);
                                next[k] = url;
                                nextCount++;
                                if (root._index[k] !== url)
                                    changed = true;
                            }
                            if (!changed) {
                                var prevCount = 0;
                                for (var pk in root._index)
                                    prevCount++;
                                if (prevCount !== nextCount)
                                    changed = true;
                            }
                            if (changed) {
                                root._index = next;
                                root.revision = root.revision + 1;
                            }
                        }
                    } catch (e) {
                        console.warn("IconFallback: parse failed:", e);
                    }
                }
            }
            if (root._forceNextScan)
                scanTimer.restart();
        }
    }

    // Rescan whenever DesktopEntries notices newly installed/removed apps.
    Connections {
        target: DesktopEntries
        function onApplicationsChanged() { root.scheduleScan(true); }
    }

    Connections {
        target: DesktopEntries.applications
        function onValuesChanged() { root.scheduleScan(true); }
    }
}
