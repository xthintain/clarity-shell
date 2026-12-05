// LauncherState.qml — Spotlight-style app launcher index (singleton).
// Reads DesktopEntries.applications, filters in-process, and executes the
// selected entry. Replaces vicinae as the daily launcher entry point.
pragma Singleton
import QtQuick
import Quickshell

Item {
    id: root
    width: 0
    height: 0

    // ---- tunables -----------------------------------------------------------
    readonly property int resultLimit: 60
    readonly property int defaultLimit: 40

    // ---- state --------------------------------------------------------------
    property string query: ""
    property int selectedIndex: 0
    property string lastAction: "none"

    // All launchable entries, noDisplay filtered out, name-sorted.
    readonly property var entries: {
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

    readonly property int count: root.entries.length

    // Two prefix modes (design tag):
    //   ">cmd"  -> run a shell command
    //   "=expr" -> evaluate a small arithmetic expression and show the result
    readonly property bool commandMode: root.query.charAt(0) === ">"
    readonly property string commandText: root.commandMode ? root.query.slice(1) : ""

    readonly property bool evalMode: root.query.charAt(0) === "="
    readonly property string evalText: root.evalMode ? root.query.slice(1).trim() : ""

    // Result of the `=` expression. Kept as a binding so the launcher row
    // updates as the user types. The evaluator is deliberately tiny (numbers,
    // + - * / % ( ) and decimals) -- it never runs anything, so a typo cannot
    // execute code.
    readonly property string evalResult: {
        if (!root.evalMode)
            return "";
        return root.evaluate(root.evalText);
    }

    function _isNumericExpr(expr) {
        if (expr === "")
            return false;
        // Only digits, whitespace, decimal point, operators and parentheses.
        return /^[0-9+\-*/%(). \t]+$/.test(expr);
    }

    // Recursive-descent evaluator: expr := term (('+'|'-') term)*
    function evaluate(expr) {
        if (!root._isNumericExpr(expr))
            return "invalid";
        var pos = 0;
        var src = expr;

        function skip() {
            while (pos < src.length && (src.charAt(pos) === " " || src.charAt(pos) === "\t"))
                pos++;
        }

        function parseExpr() {
            var v = parseTerm();
            for (;;) {
                skip();
                var c = src.charAt(pos);
                if (c === "+" || c === "-") {
                    pos++;
                    var r = parseTerm();
                    v = (c === "+") ? v + r : v - r;
                } else {
                    return v;
                }
            }
        }

        function parseTerm() {
            var v = parseUnary();
            for (;;) {
                skip();
                var c = src.charAt(pos);
                if (c === "*" || c === "/" || c === "%") {
                    pos++;
                    var r = parseUnary();
                    if ((c === "/" || c === "%") && r === 0)
                        throw new Error("div0");
                    if (c === "*") v = v * r;
                    else if (c === "/") v = v / r;
                    else v = v % r;
                } else {
                    return v;
                }
            }
        }

        function parseUnary() {
            skip();
            var c = src.charAt(pos);
            if (c === "-") {
                pos++;
                return -parseUnary();
            }
            if (c === "+") {
                pos++;
                return parseUnary();
            }
            return parseAtom();
        }

        function parseAtom() {
            skip();
            var c = src.charAt(pos);
            if (c === "(") {
                pos++;
                var v = parseExpr();
                skip();
                if (src.charAt(pos) !== ")")
                    throw new Error("paren");
                pos++;
                return v;
            }
            var start = pos;
            var dots = 0;
            while (pos < src.length && /[0-9.]/.test(src.charAt(pos))) {
                if (src.charAt(pos) === ".")
                    dots++;
                pos++;
            }
            var tok = src.slice(start, pos);
            if (start === pos || dots > 1 || tok === ".")
                throw new Error("syntax");
            var n = parseFloat(tok);
            if (!isFinite(n))
                throw new Error("syntax");
            return n;
        }

        try {
            var result = parseExpr();
            skip();
            if (pos !== src.length)
                return "invalid";
            if (!isFinite(result))
                return "invalid";
            // Trim float noise (0.1+0.2) but keep integers clean.
            return String(Math.round(result * 1e10) / 1e10);
        } catch (e) {
            return "invalid";
        }
    }

    // ---- scoring ------------------------------------------------------------
    function _score(entry, q) {
        var name = String(entry.name || "").toLowerCase();
        var generic = String(entry.genericName || "").toLowerCase();
        var keywords = String(entry.keywords || "").toLowerCase();
        var comment = String(entry.comment || "").toLowerCase();

        if (name.indexOf(q) === 0) return 100;
        if (name.indexOf(q) !== -1) return 80;
        if (generic.indexOf(q) !== -1) return 60;
        if (keywords.indexOf(q) !== -1) return 40;
        if (comment.indexOf(q) !== -1) return 20;
        return 0;
    }

    readonly property var filtered: {
        if (root.commandMode || root.evalMode)
            return [];
        var q = root.query.toLowerCase();
        if (q === "") {
            var head = [];
            for (var i = 0; i < root.entries.length && i < root.defaultLimit; i++)
                head.push(root.entries[i]);
            return head;
        }
        var scored = [];
        for (var j = 0; j < root.entries.length; j++) {
            var s = root._score(root.entries[j], q);
            if (s > 0)
                scored.push({ entry: root.entries[j], score: s });
        }
        scored.sort(function (a, b) { return b.score - a.score; });
        var out = [];
        for (var k = 0; k < scored.length && k < root.resultLimit; k++)
            out.push(scored[k].entry);
        return out;
    }

    readonly property int filteredCount: root.filtered.length

    // ---- actions ------------------------------------------------------------
    function setQuery(text) {
        root.query = text ? text : "";
        root.selectedIndex = 0;
    }

    function moveSelection(delta) {
        var n = (root.commandMode || root.evalMode) ? 1 : root.filteredCount;
        if (n <= 0)
            return;
        root.selectedIndex = ((root.selectedIndex + delta) % n + n) % n;
    }

    function iconFor(entry) {
        if (!entry || !entry.icon)
            return "";
        return Quickshell.iconPath(entry.icon, true);
    }

    function initial(entry) {
        var t = entry && entry.name ? entry.name : "?";
        return t.slice(0, 1).toUpperCase();
    }

    // Runs the shell command typed after `>`.
    function runCommand() {
        var cmd = root.commandText.trim();
        if (cmd === "")
            return false;
        Quickshell.execDetached(["sh", "-c", cmd]);
        root.lastAction = "command:" + cmd;
        return true;
    }

    // Launches the selected entry (or the given index).
    function activate(index) {
        if (root.commandMode)
            return root.runCommand();
        if (root.evalMode) {
            // Copy the result to the clipboard so `=1+1` is actually useful.
            var r = root.evalResult;
            if (r === "" || r === "invalid")
                return false;
            Quickshell.execDetached(["sh", "-c", "printf '%s' \"$1\" | wl-copy", "_", r]);
            root.lastAction = "eval:" + r;
            return true;
        }
        var i = (index === undefined || index === null) ? root.selectedIndex : index;
        if (i < 0 || i >= root.filteredCount)
            return false;
        var e = root.filtered[i];
        if (!e)
            return false;
        e.execute();
        root.lastAction = "launch:" + (e.id || e.name);
        return true;
    }

    // ---- probing ------------------------------------------------------------
    function snapshot() {
        var names = [];
        for (var i = 0; i < root.filtered.length && i < 8; i++)
            names.push(root.filtered[i].id || root.filtered[i].name || "?");
        return JSON.stringify({
            count: root.count,
            filtered: root.filteredCount,
            query: root.query,
            selected: root.selectedIndex,
            commandMode: root.commandMode,
            evalMode: root.evalMode,
            evalResult: root.evalResult,
            lastAction: root.lastAction,
            top: names
        });
    }
}
