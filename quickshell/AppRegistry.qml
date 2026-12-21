// AppRegistry.qml — unified DesktopEntry lookup, icon cache, and exe-based
// running-window identity resolver (singleton). Shared by DockState and
// LauncherState so matching and icons never diverge.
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

    // Maps lower-cased Hyprland window class -> { class, desktopId, name, icon, startupClass, exe }
    property var _exeMap: ({})
    property string _exeMapJson: "{}"
    property var _iconNameCache: ({})
    property var _iconSourceCache: ({})
    property bool _resolvePending: false

    signal exeMapChanged()

    // All visible launchable entries, sorted by name (used by LauncherState).
    readonly property var launchableEntries: {
        if (!DesktopEntries.applications)
            return [];
        var v = DesktopEntries.applications.values;
        if (!v)
            return [];
        var out = [];
        for (var i = 0; i < v.length; i++) {
            var e = v[i];
            if (!e || e.noDisplay)
                continue;
            if (!e.name || e.name === "")
                continue;
            out.push(e);
        }
        out.sort(function (a, b) {
            return String(a.name).toLowerCase() < String(b.name).toLowerCase() ? -1 : 1;
        });
        return out;
    }

    function stripTitlePrefix(s) {
        var raw = String(s || "").trim();
        if (raw.indexOf("title:") === 0)
            return raw.slice(6).trim();
        return raw;
    }

    function stripDesktop(s) {
        var low = String(s || "").trim().toLowerCase();
        if (low.length > 8 && low.slice(-8) === ".desktop")
            return low.slice(0, -8);
        return low;
    }

    function lastDnsSegment(s) {
        var clean = root.stripDesktop(s);
        var idx = clean.lastIndexOf(".");
        return idx >= 0 ? clean.slice(idx + 1) : clean;
    }

    function clearCaches() {
        root._iconNameCache = ({});
        root._iconSourceCache = ({});
    }

    // Multi-pass DesktopEntry resolution:
    //   1. exact id / startupClass / name
    //   2. stripped `.desktop` exact id / startupClass
    //   3. reverse-DNS last segment exact match
    //   4. live /proc/<pid>/exe realpath mapping from clarity-app-launch
    //   5. trailing `-app` suffix stripped (Electron desktopName mismatch)
    function desktopEntryFor(appId) {
        var stripped = root.stripTitlePrefix(appId);
        var low = stripped.toLowerCase();
        if (low === "" || !DesktopEntries || !DesktopEntries.applications || !DesktopEntries.applications.values)
            return null;
        var clean = root.stripDesktop(low);
        var seg = root.lastDnsSegment(clean);
        var vals = DesktopEntries.applications.values;

        // Pass 1: exact id / startupClass / name
        for (var i = 0; i < vals.length; i++) {
            var e = vals[i];
            if (!e)
                continue;
            var eid = String(e.id || "").trim().toLowerCase();
            var sc = String(e.startupClass || "").trim().toLowerCase();
            var nm = String(e.name || "").trim().toLowerCase();
            if (eid === low || sc === low || nm === low)
                return e;
        }

        // Pass 2: stripped .desktop exact match
        for (var j = 0; j < vals.length; j++) {
            var e2 = vals[j];
            if (!e2)
                continue;
            var eid2 = root.stripDesktop(e2.id);
            var sc2 = root.stripDesktop(e2.startupClass);
            if (eid2 === clean || (sc2 !== "" && sc2 === clean))
                return e2;
        }

        // Pass 3: reverse-DNS last segment exact match
        if (seg !== "") {
            for (var k = 0; k < vals.length; k++) {
                var e3 = vals[k];
                if (!e3)
                    continue;
                var eid3 = root.stripDesktop(e3.id);
                var eSeg = root.lastDnsSegment(eid3);
                var sc3 = root.stripDesktop(e3.startupClass);
                var scSeg = root.lastDnsSegment(sc3);
                var nm3 = String(e3.name || "").trim().toLowerCase();
                if (eSeg === seg || (scSeg !== "" && scSeg === seg) || nm3 === seg)
                    return e3;
            }
        }

        // Pass 4: /proc/<pid>/exe realpath match (handles symlinked binaries
        // whose Wayland app_id diverged from the .desktop file).
        var mapped = root._exeMap[low];
        if (mapped && mapped.desktopId) {
            var targetId = root.stripDesktop(mapped.desktopId);
            for (var p4 = 0; p4 < vals.length; p4++) {
                var e4 = vals[p4];
                if (!e4)
                    continue;
                if (root.stripDesktop(e4.id) === targetId)
                    return e4;
            }
        }

        // Pass 5: trailing "-app" suffix stripped (Electron desktopName mismatch)
        if (seg.length > 4 && seg.slice(-4) === "-app") {
            var baseSeg = seg.slice(0, -4);
            for (var p5 = 0; p5 < vals.length; p5++) {
                var e5 = vals[p5];
                if (!e5)
                    continue;
                var eid5 = root.stripDesktop(e5.id);
                var eSeg5 = root.lastDnsSegment(eid5);
                var sc5 = root.stripDesktop(e5.startupClass);
                var scSeg5 = root.lastDnsSegment(sc5);
                var nm5 = String(e5.name || "").trim().toLowerCase();
                if (eSeg5 === baseSeg || (scSeg5 !== "" && scSeg5 === baseSeg) || nm5 === baseSeg)
                    return e5;
            }
        }
        return null;
    }

    // Extra window classes discovered via /proc/<pid>/exe that belong to `desktopId`.
    function classesForDesktopId(desktopId) {
        var target = root.stripDesktop(desktopId);
        if (target === "")
            return [];
        var out = [];
        for (var cls in root._exeMap) {
            var rec = root._exeMap[cls];
            if (rec && root.stripDesktop(rec.desktopId) === target)
                out.push(String(rec.class || cls));
        }
        return out;
    }

    function iconNameForAppId(appId) {
        var raw = String(appId || "").trim();
        if (raw === "")
            return "";
        var key = raw.toLowerCase();
        if (root._iconNameCache[key] !== undefined)
            return root._iconNameCache[key];
        var entry = root.desktopEntryFor(raw);
        var stripped = root.stripTitlePrefix(raw);
        var res = "";
        if (entry && entry.icon && String(entry.icon).trim() !== "") {
            res = String(entry.icon).trim();
        } else if (root._exeMap[key] && root._exeMap[key].icon) {
            res = String(root._exeMap[key].icon).trim();
        } else {
            res = stripped;
        }
        root._iconNameCache[key] = res;
        return res;
    }

    function iconSourceForAppId(appId) {
        var raw = String(appId || "").trim();
        if (raw === "")
            return "";
        var low = raw.toLowerCase();
        if (root._iconSourceCache[low] !== undefined)
            return root._iconSourceCache[low];
        var res = "";
        var lookup = root.stripTitlePrefix(raw);
        var lookupLow = lookup.toLowerCase();
        var direct = IconFallback.resolve(lookup);
        if (direct !== "") {
            res = direct;
        } else {
            var entry = root.desktopEntryFor(raw);
            if (entry && entry.icon) {
                var ep = IconFallback.resolve(String(entry.icon));
                if (ep !== "")
                    res = ep;
            }
            if (res === "" && root._exeMap[low] && root._exeMap[low].icon) {
                var mp = IconFallback.resolve(String(root._exeMap[low].icon));
                if (mp !== "")
                    res = mp;
            }
            if (res === "") {
                var seg = root.lastDnsSegment(lookup);
                if (seg !== "" && seg !== lookupLow) {
                    var segPath = IconFallback.resolve(seg);
                    if (segPath !== "")
                        res = segPath;
                }
            }
        }
        root._iconSourceCache[low] = res;
        return res;
    }

    // Debounced on-demand /proc/<pid>/exe resolution (only triggered when an
    // unmatched running window class appears; zero periodic polling).
    function scheduleResolveRunning() {
        resolveDebounce.restart();
    }

    Timer {
        id: resolveDebounce
        interval: 220
        repeat: false
        onTriggered: {
            if (exeResolveProc.running) {
                root._resolvePending = true;
                return;
            }
            exeResolveProc.running = true;
        }
    }

    Process {
        id: exeResolveProc
        command: [root.helperPath, "resolve-running"]
        stdout: StdioCollector { id: exeResolveOut }
        onExited: function (code) {
            if (code === 0) {
                try {
                    var parsed = JSON.parse(String(exeResolveOut.text || "{}"));
                    if (parsed && parsed.ok && parsed.byClass && typeof parsed.byClass === "object") {
                        var nextJson = JSON.stringify(parsed.byClass);
                        if (nextJson !== root._exeMapJson) {
                            root._exeMapJson = nextJson;
                            root._exeMap = parsed.byClass;
                            root.clearCaches();
                            root.exeMapChanged();
                        }
                    }
                } catch (e) {
                }
            }
            if (root._resolvePending) {
                root._resolvePending = false;
                resolveDebounce.restart();
            }
        }
    }

    Connections {
        target: DesktopEntries
        function onApplicationsChanged() { root.clearCaches(); }
    }

    Connections {
        target: DesktopEntries.applications
        function onValuesChanged() { root.clearCaches(); }
    }

    Connections {
        target: IconFallback
        function onRevisionChanged() { root.clearCaches(); }
    }
}
