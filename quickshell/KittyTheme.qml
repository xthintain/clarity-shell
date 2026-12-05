// KittyTheme.qml — colours read from ~/.config/kitty/kitty.conf (singleton).
// The kitty window frame is drawn by the hyprbars plugin inside the compositor,
// so the shell cannot paint it; instead it pushes these values with
// `hyprctl eval 'hl.config({plugin={hyprbars=…}})'`, which keeps the frame
// following the terminal's own theme (background / foreground / cursor).
pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io

// Root is an Item (not QtObject) so the FileView below can be a declared
// child: only Item's `data` default property accepts child objects.
Item {
    id: root
    width: 0
    height: 0

    readonly property string home: String(Quickshell.env("HOME") || "")

    property string background: "#f4eef1"
    property string foreground: "#2c2430"
    property string cursor:     "#b03a4a"

    // Bumped on every re-read so consumers react even when values are equal.
    property int generation: 0

    // Hyprland colour syntax for hyprbars options (rgba(rrggbbaa)).
    readonly property string barColor: root._rgba(root.background, "e6")
    readonly property string barText:  root._rgba(root.foreground, "ff")

    function _isColor(v) {
        return /^#[0-9a-fA-F]{3}$/.test(v) || /^#[0-9a-fA-F]{6}$/.test(v);
    }

    function _rgba(hex, alpha) {
        var v = String(hex || "").replace("#", "");
        if (v.length === 3)
            v = v[0] + v[0] + v[1] + v[1] + v[2] + v[2];
        if (v.length !== 6)
            return "rgba(141822" + alpha + ")";
        return "rgba(" + v.toLowerCase() + alpha + ")";
    }

    function _parse(text) {
        var bg = root.background;
        var fg = root.foreground;
        var ac = root.cursor;
        var lines = String(text || "").split("\n");
        for (var i = 0; i < lines.length; i++) {
            var line = lines[i].trim();
            if (line === "" || line.charAt(0) === "#")
                continue;
            var parts = line.split(/\s+/);
            if (parts.length < 2 || !root._isColor(parts[1]))
                continue;
            if (parts[0] === "background")
                bg = parts[1];
            else if (parts[0] === "foreground")
                fg = parts[1];
            else if (parts[0] === "cursor")
                ac = parts[1];
        }
        root.background = bg;
        root.foreground = fg;
        root.cursor     = ac;
        root.generation++;
    }

    FileView {
        id: conf
        path: root.home + "/.config/kitty/kitty.conf"
        watchChanges: true
        printErrors: false
        onLoaded:      root._parse(conf.text())
        onFileChanged: conf.reload()
    }
}
