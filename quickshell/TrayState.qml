// TrayState.qml — StatusNotifierItem view (singleton).
// SystemTray.items is an UntypedObjectModel pushed over D-Bus, so every
// property here is a plain binding. Clicks go straight to the item methods.
pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Services.SystemTray

Item {
    id: root
    width: 0
    height: 0

    // How many icons fit inline in the dock before collapsing into the popup.
    readonly property int inlineLimit: 5

    // Screen-space X center & screen of the Dock's overflow chevron button so
    // TrayPopup aligns directly above the chevron instead of floating at screen right.
    property real popupAnchorX: 0
    property var popupScreen: null
    property string hoveredLabel: ""

    readonly property var allItems: {
        if (!SystemTray.items)
            return [];
        var v = SystemTray.items.values;
        return v ? v : [];
    }

    readonly property int count: allItems.length

    readonly property var inlineItems: {
        var out = [];
        for (var i = 0; i < allItems.length && i < root.inlineLimit; i++)
            out.push(allItems[i]);
        return out;
    }

    readonly property var overflowItems: {
        var out = [];
        for (var i = root.inlineLimit; i < allItems.length; i++)
            out.push(allItems[i]);
        return out;
    }

    readonly property bool hasOverflow: allItems.length > root.inlineLimit

    // Icon resolution chain. The old implementation ran Quickshell.iconPath()
    // on `item.icon` unconditionally, but SystemTrayItem.icon already hands back
    // a ready-to-use URL ("image://icon/network-vpn", "image://qspixmap/3/1",
    // or "image://icon/<abs path>?path=<theme dir>"). iconPath() on such a URL
    // returns "" because it is not a bare icon name -- that is exactly why the
    // dock fell back to the first letter of the title for most items.
    //
    // Chain: ready URL -> icon name -> name-symbolic -> item id -> app-class
    // map -> first letter (last resort only).
    readonly property var classIconMap: ({
        "gateway-client": "network-vpn",
        "clash-verge-rev-tray": "clash-verge",
        "clash-verge": "clash-verge",
        "magpie": "magpie",
        "snipaste": "Snipaste",
        "fcitx": "fcitx",
        "fcitx-rime": "fcitx-rime",
        "input method": "input-keyboard",
        "输入法": "fcitx",
        "vicinae": "vicinae",
        "nm-applet": "nm-device-wired",
        "blueman": "blueman-tray"
    })

    // Direct scalable SVG fallbacks for common Linux tray icons whose theme
    // names sometimes miss in Adwaita (which causes Quickshell's image://icon/
    // provider to render a magenta/black missing-texture checkerboard) or resolve
    // to blurry 16px bitmaps.
    readonly property var svgFallbacks: ({
        "input-keyboard-symbolic": "file:///usr/share/icons/Adwaita/scalable/devices/input-keyboard.svg",
        "input-keyboard":          "file:///usr/share/icons/Adwaita/scalable/devices/input-keyboard.svg",
        "fcitx-rime":              "file:///usr/share/icons/hicolor/scalable/apps/fcitx-rime.svg",
        "fcitx":                   "file:///usr/share/icons/hicolor/scalable/apps/fcitx.svg",
        "fcitx-kbd":               "file:///usr/share/icons/Adwaita/scalable/devices/input-keyboard.svg",
        "nm-device-wired":         "file:///usr/share/icons/hicolor/scalable/apps/nm-device-wired.svg",
        "blueman-tray":            "file:///usr/share/icons/hicolor/scalable/status/blueman-tray.svg",
        "blueman":                 "file:///usr/share/icons/hicolor/scalable/status/blueman-tray.svg"
    })

    function _mapped(item) {
        if (!item)
            return "";
        var keys = [String(item.id || ""), String(item.title || "")];
        for (var i = 0; i < keys.length; i++) {
            var k = keys[i].toLowerCase();
            if (k === "")
                continue;
            if (root.classIconMap[k] !== undefined)
                return root.classIconMap[k];
            // tray ids are often "tray-icon tray app <class>-tray"
            var m = k.match(/([a-z0-9._-]+?)(-tray)?$/);
            if (m && root.classIconMap[m[1]] !== undefined)
                return root.classIconMap[m[1]];
            for (var key in root.classIconMap) {
                if (k.indexOf(key) !== -1)
                    return root.classIconMap[key];
            }
        }
        return "";
    }

    function _resolveName(name) {
        var n = String(name || "").trim();
        if (n === "")
            return "";
        var low = n.toLowerCase();
        // Prefer crisp scalable SVG when we know a theme ships blurry 16px PNG
        // or misses the symbolic variant in Adwaita.
        if (root.svgFallbacks[low] !== undefined)
            return root.svgFallbacks[low];
        var p = Quickshell.iconPath(n, true);
        if (p !== "")
            return p;
        var ps = Quickshell.iconPath(n + "-symbolic", true);
        if (ps !== "")
            return ps;
        return "";
    }

    function iconFor(item) {
        if (!item)
            return "";

        var ic = String(item.icon || "");
        // 1) Pixmap or explicit file-path URL (image://qspixmap/... or
        //    image://icon//abs/path.png?path=...): pass straight through.
        if (ic.indexOf("image://qspixmap/") === 0
                || ic.indexOf("file://") === 0
                || ic.indexOf("image://icon//") === 0
                || (ic.indexOf("://") !== -1 && ic.indexOf("image://icon/") !== 0))
            return ic;

        // 2) Theme-name URL ("image://icon/<name>"): strip prefix and verify it
        //    actually resolves so missing names never draw a magenta checkerboard.
        var bare = ic.indexOf("image://icon/") === 0 ? ic.slice("image://icon/".length) : ic;
        var qIdx = bare.indexOf("?");
        if (qIdx >= 0)
            bare = bare.slice(0, qIdx);

        var cands = [bare, String(item.id || ""), root._mapped(item)];
        for (var i = 0; i < cands.length; i++) {
            var r = root._resolveName(cands[i]);
            if (r !== "")
                return r;
        }
        return "";
    }

    function initial(item) {
        var t = item && item.title ? item.title : "?";
        return t.slice(0, 1).toUpperCase();
    }

    function needsAttention(item) {
        return item && item.status === Status.NeedsAttention;
    }

    // Click routing used by both the dock and the overflow popup.
    function activate(item) {
        if (!item)
            return;
        if (item.onlyMenu && item.hasMenu)
            return;                      // left click opens the menu instead
        item.activate();
    }

    function secondaryActivate(item) {
        if (item)
            item.secondaryActivate();
    }

    function scroll(item, delta) {
        if (item)
            item.scroll(delta > 0 ? 1 : -1, false);
    }

    // Diagnostic: per-item icon resolution chain, so the fallback can be tuned
    // against what the SNI actually publishes.
    function icons() {
        var out = [];
        for (var i = 0; i < root.allItems.length; i++) {
            var it = root.allItems[i];
            var name = it ? String(it.icon || "") : "";
            out.push({
                id: it ? String(it.id || "") : "",
                title: it ? String(it.title || "") : "",
                icon: name,
                direct: name === "" ? "" : Quickshell.iconPath(name, true),
                symbolic: name === "" ? "" : Quickshell.iconPath(name + "-symbolic", true),
                asId: it && it.id ? Quickshell.iconPath(String(it.id), true) : "",
                resolved: root.iconFor(it)
            });
        }
        return JSON.stringify(out);
    }

    function snapshot() {
        var names = [];
        for (var i = 0; i < root.allItems.length; i++)
            names.push(root.allItems[i].id || root.allItems[i].title || "?");
        return JSON.stringify({
            count: root.count,
            inline: root.inlineItems.length,
            overflow: root.overflowItems.length,
            items: names
        });
    }
}
