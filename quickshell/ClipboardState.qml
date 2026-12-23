// ClipboardState.qml — cliphist-backed clipboard history (singleton).
// The cliphist daemon keeps storing entries (wl-paste --watch cliphist store);
// this singleton only reads the list, decodes the selected entry back into the
// Wayland clipboard, and can delete single entries or wipe the database.
pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io

Item {
    id: root
    width: 0
    height: 0

    // ---- tunables -----------------------------------------------------------
    readonly property int visibleLimit: 200

    // ---- state --------------------------------------------------------------
    // Each entry: { id: <int>, preview: <string>, binary: <bool>, kind: <string> }
    property var entries: []
    // Highlighted row (index into `filtered`). Return copies this entry, not
    // blindly the newest one.
    property int selectedIndex: 0
    property string query: ""
    property bool loading: false
    property bool available: true
    property string lastAction: "none"
    property string lastCopied: ""

    Process {
        id: availProbe
        running: true
        command: ["sh", "-c", "command -v cliphist >/dev/null 2>&1 && command -v wl-copy >/dev/null 2>&1"]
        onExited: function (code) { root.available = (code === 0); }
    }

    readonly property var filtered: {
        if (root.query === "")
            return root.entries;
        var q = root.query.toLowerCase();
        var out = [];
        for (var i = 0; i < root.entries.length; i++) {
            var e = root.entries[i];
            if ((e.preview || "").toLowerCase().indexOf(q) !== -1)
                out.push(e);
        }
        return out;
    }

    readonly property int count: root.entries.length
    readonly property int filteredCount: root.filtered.length

    // Keep the highlight inside the list after a filter / refresh.
    onFilteredCountChanged: {
        if (root.selectedIndex >= root.filteredCount)
            root.selectedIndex = Math.max(0, root.filteredCount - 1);
    }

    function _shellQuote(s) {
        return "'" + String(s).replace(/'/g, "'\\''") + "'";
    }

    // ---- sensitive-content heuristic ------------------------------------------
    // Password managers that set x-kde-passwordManagerHint are already skipped
    // by `wl-paste --watch cliphist store` (CLIPBOARD_STATE=sensitive). Anything
    // copied from a browser or terminal still lands in history, so mask entries
    // that look like secrets: OTP codes, API tokens and high-entropy one-word
    // strings. Masking is display-only; copy / search still use the real text.
    function looksSensitive(text) {
        var s = String(text || "").trim();
        if (s.length < 4)
            return false;
        // High-confidence secret patterns checked before length/whitespace/URL
        // early returns so long tokens, Bearer headers, JWTs, credentialed URLs,
        // and URLs with secret query parameters are still masked.
        if (/^Bearer\s+[A-Za-z0-9._~+/=-]{16,}/i.test(s))
            return true;                                              // Authorization Bearer token
        if (s.length <= 8192 && !/\s/.test(s)
                && /^eyJ[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]*$/.test(s))
            return true;                                              // JWT (3 base64url segments)
        if (s.length <= 4096 && !/\s/.test(s)
                && /^(ghp_|gho_|ghs_|github_pat_|glpat-|sk-|xox[abpsr]-|AKIA|AIza|eyJ)/.test(s))
            return true;                                              // well-known token prefixes
        if (/^[a-z][a-z0-9+.-]*:\/\/[^\/\s:@]+:[^\/\s@]+@[^\s]+$/i.test(s))
            return true;                                              // credentialed URL (user:pass@host)
        if (/:\/\//.test(s)
                && /[?&](?:token|api_?key|access_token|secret|pass(?:word|wd)?|auth|key)=[^&#\s]{4,}/i.test(s))
            return true;                                              // URL with sensitive query parameter
        if (s.length > 128 || /\s/.test(s))
            return false;
        if (/^[0-9]{4,8}$/.test(s))                                   // OTP / PIN
            return true;
        if (/:\/\//.test(s) || /^(www\.|\/|~|\.\/|git@)/.test(s))     // URLs and paths
            return false;
        if (/^[^@\s]+@[^@\s]+\.[A-Za-z]{2,}$/.test(s))                // e-mail address
            return false;
        if (s.length < 8)
            return false;
        var lower = /[a-z]/.test(s), upper = /[A-Z]/.test(s);
        var digit = /[0-9]/.test(s), symbol = /[^A-Za-z0-9]/.test(s);
        var classes = (lower ? 1 : 0) + (upper ? 1 : 0) + (digit ? 1 : 0) + (symbol ? 1 : 0);
        if (s.length <= 64 && classes >= 4)
            return true;
        // Long opaque tokens such as `ic_3bd4…` / `abc-12f…` (pure hex SHAs excluded).
        if (s.length >= 24 && /^[A-Za-z0-9_-]+$/.test(s) && /[_-]/.test(s)
                && digit && (lower || upper) && (s.match(/[0-9]/g) || []).length >= 6)
            return true;
        // Mixed-case alphanumerics, but not plain words or hex hashes (SHAs).
        if (lower && upper && digit && !/^[A-Z]?[a-z]+[0-9]*$/.test(s))
            return true;
        return false;
    }

    function _detailFor(preview, kind, sensitive) {
        if (kind === "image") {
            var dim = preview.match(/([0-9]+x[0-9]+)/);
            return "图片" + (dim ? " · " + dim[1].replace("x", "×") : "");
        }
        if (kind === "binary")
            return "二进制数据";
        if (sensitive)
            return "已隐藏 · 可能是密码或验证码";
        var s = String(preview || "").trim();
        if (/^[a-z][a-z0-9+.-]*:\/\//i.test(s) || /^www\./i.test(s))
            return "链接";
        if (/^(\/|~\/)/.test(s))
            return "路径";
        return "文本 · " + (s.length >= 100 ? "100+" : s.length) + " 字";
    }

    // ---- list ---------------------------------------------------------------
    Process {
        id: lister
        command: ["cliphist", "list"]
        stdout: SplitParser {
            onRead: function (line) { root._buffer.push(line); }
        }
        onExited: function (code) {
            root.loading = false;
            if (code !== 0) {
                if (code === 127)
                    root.available = false;
                root.entries = [];
                root._buffer = [];
                return;
            }
            root.available = true;
            var out = [];
            var buf = root._buffer;
            for (var i = 0; i < buf.length && out.length < root.visibleLimit; i++) {
                var line = buf[i];
                if (!line)
                    continue;
                var tab = line.indexOf("\t");
                if (tab <= 0)
                    continue;
                var id = parseInt(line.slice(0, tab), 10);
                if (isNaN(id))
                    continue;
                var preview = line.slice(tab + 1);
                var binary = preview.indexOf("[[ binary data") === 0;
                var kind = "text";
                if (binary) {
                    if (preview.indexOf("png") !== -1) kind = "image";
                    else if (preview.indexOf("jpeg") !== -1) kind = "image";
                    else kind = "binary";
                }
                var sensitive = !binary && root.looksSensitive(preview);
                out.push({ id: id, preview: preview, binary: binary, kind: kind,
                           sensitive: sensitive,
                           detail: root._detailFor(preview, kind, sensitive) });
            }
            root.entries = out;
            root._buffer = [];
        }
    }

    property var _buffer: []

    function refresh() {
        root._buffer = [];
        root.loading = true;
        lister.running = false;
        lister.running = true;
    }

    // ---- actions ------------------------------------------------------------
    // `cliphist decode <id> | wl-copy` puts the entry back on the clipboard.
    Process {
        id: copier
        property int targetId: -1
        command: ["sh", "-c", "true"]
        onExited: function (code) {
            if (code === 0) {
                root.lastAction = "copy:" + copier.targetId;
            } else {
                root.lastAction = "copy-failed:" + copier.targetId;
            }
            // wl-copy feeds the entry back into cliphist (the daemon stores it),
            // so the list is stale until reloaded.
            root.refresh();
        }
    }

    function copy(index) {
        var list = root.filtered;
        var i = (index === undefined || index === null) ? root.selectedIndex : index;
        if (i < 0 || i >= list.length)
            return false;
        var e = list[i];
        if (!e || typeof e.id !== "number" || !isFinite(e.id))
            return false;
        copier.targetId = e.id;
        // Decode to a temp file first so a failed cliphist decode never feeds
        // 0 bytes into wl-copy and wipes the user's clipboard.
        copier.command = ["sh", "-c",
            "tmp=$(mktemp /tmp/clarity-clip.XXXXXX) || exit 1; "
            + "trap 'rm -f \"$tmp\"' EXIT; "
            + "cliphist decode \"$1\" > \"$tmp\" && wl-copy < \"$tmp\"",
            "_", String(e.id)];
        copier.running = false;
        copier.running = true;
        root.lastCopied = e.preview;
        return true;
    }

    property var _deleteQueue: []

    Process {
        id: deleter
        property int targetId: -1
        command: ["sh", "-c", "true"]
        onExited: function (code) {
            var id = deleter.targetId;
            deleter.targetId = -1;
            root.lastAction = code === 0 ? "delete:" + id
                                         : "delete-failed:" + id;
            if (root._deleteQueue.length > 0) {
                root._drainDeleteQueue();
            } else {
                root.refresh();
            }
        }
    }

    function _drainDeleteQueue() {
        if (deleter.running || root._deleteQueue.length === 0)
            return;
        var id = root._deleteQueue.shift();
        deleter.targetId = id;
        deleter.command = ["sh", "-c",
            "cliphist list | awk -F'\\t' -v id=\"$1\" '$1 == id' | cliphist delete",
            "_", String(id)];
        deleter.running = true;
    }

    function remove(index) {
        var list = root.filtered;
        if (index < 0 || index >= list.length)
            return false;
        var e = list[index];
        if (!e || typeof e.id !== "number" || !isFinite(e.id))
            return false;
        var id = e.id;
        // Optimistically remove from the UI list so rapid deletes target the next row.
        var nextEntries = [];
        for (var i = 0; i < root.entries.length; i++) {
            if (root.entries[i] && root.entries[i].id !== id)
                nextEntries.push(root.entries[i]);
        }
        root.entries = nextEntries;
        if (deleter.targetId !== id && root._deleteQueue.indexOf(id) === -1)
            root._deleteQueue.push(id);
        root._drainDeleteQueue();
        return true;
    }

    Process {
        id: wiper
        command: ["cliphist", "wipe"]
        onExited: function (code) {
            root.lastAction = code === 0 ? "wipe" : "wipe-failed";
            root.refresh();
        }
    }

    function wipe() {
        wiper.running = false;
        wiper.running = true;
    }

    function setQuery(text) {
        root.query = text ? text : "";
        root.selectedIndex = 0;
    }

    // Moves the highlight inside the filtered list (wraps around).
    function moveSelection(delta) {
        var n = root.filteredCount;
        if (n <= 0) {
            root.selectedIndex = 0;
            return 0;
        }
        root.selectedIndex = ((root.selectedIndex + delta) % n + n) % n;
        return root.selectedIndex;
    }

    function selectIndex(i) {
        var n = root.filteredCount;
        if (n <= 0) {
            root.selectedIndex = 0;
            return 0;
        }
        root.selectedIndex = Math.max(0, Math.min(n - 1, i));
        return root.selectedIndex;
    }

    // ---- probing ------------------------------------------------------------
    function snapshot() {
        return JSON.stringify({
            count: root.count,
            filtered: root.filteredCount,
            query: root.query,
            selected: root.selectedIndex,
            loading: root.loading,
            lastAction: root.lastAction,
            first: root.entries.length > 0 ? root.entries[0].preview : ""
        });
    }
}
