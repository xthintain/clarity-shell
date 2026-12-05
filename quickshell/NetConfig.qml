// NetConfig.qml — network adapter / backend / PPPoE settings (singleton).
//
// Backends:
//   • NetworkManager (nmcli): adapters, profile editing, PPPoE (pppd plugin).
//   • iwd (iwctl): used for Wi-Fi when NetworkManager does not manage a Wi-Fi
//     device. IP configuration then belongs to networkd/DHCP, so the adapter
//     detail is read-only; scanning/connecting lives on the list view.
// The backend is detected at startup; NetworkManager wins when it manages a
// Wi-Fi device, otherwise iwd is used when its station is available.
//
// Reads are batched `nmcli -g` / `iwctl` / `ip` calls in one sh script (nmcli
// 1.58 has no --json). Writes try `nmcli` directly first (Polkit / local
// session) and fall back to `sudo -n nmcli` only on permission failure.
pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io

Item {
    id: root
    width: 0
    height: 0

    readonly property string us: String.fromCharCode(31)
    property string _writeNotice: ""
    property bool _pendingDetail: false
    property bool _pendingAdapters: false
    property bool _pendingProfile: false
    property bool _autoconnectRollbackArmed: false
    property bool _autoconnectPrev: true
    property bool _detected: false
    property string _pppoePendingName: ""

    // ---- backends -----------------------------------------------------------
    property bool nmAvailable: false
    property bool iwdAvailable: false
    property bool hasNmWifi: false
    property bool pppoeAvailable: false
    property string backendMode: "none"    // "nm" | "iwd" | "none"
    property string iwdStation: ""
    property bool iwdPowered: true

    // ---- adapters -----------------------------------------------------------
    property var adapters: []
    property string view: "list"           // list | adapter | pppoe
    property string selectedDevice: ""
    property string selectedType: ""
    property var profiles: []
    property string selectedUuid: ""
    property string selectedProfileName: ""

    property var runtime: ({ state: "", stateCode: -1, stateLabel: "", connection: "",
                             hwaddr: "", ip4: "", gateway4: "", dns4: "",
                             ip6: "", gateway6: "", dns6: "" })

    // editable form (single IPv4 + single IPv6 address)
    property string method4: "auto"
    property string address4: ""
    property string mask4: ""
    property string gateway4: ""
    property string dns4: ""
    property string method6: "auto"
    property string address6: ""
    property string gateway6: ""
    property string dns6: ""
    property bool autoconnect: true
    property var _baseline: ({})

    property bool busy: false
    property string error: ""
    property string notice: ""

    // ---- iwd Wi-Fi ----------------------------------------------------------
    property var iwdNetworks: []           // { name, security, secured, signal, connected }
    property string iwdConnectedSsid: ""
    property bool iwdScanning: false
    property string iwdPromptSsid: ""
    property string iwdPromptPass: ""
    property string iwdError: ""
    property string iwdNotice: ""

    // ---- PPPoE (NetworkManager) --------------------------------------------
    property var pppoeProfiles: []         // { uuid, name, device, active }
    property var pppoeRuntime: ({ state: "", stateLabel: "", device: "",
                                  ip4: "", gateway4: "", dns4: "" })
    property string pppoeUuid: ""
    property string pppoeName: ""
    property string pppoeIface: ""
    property string pppoeUser: ""
    property string pppoePass: ""
    property string pppoeService: ""
    property string pppoeMtu: "1492"
    property bool pppoeAutoconnect: true
    property bool pppoeDeleteArmed: false
    property string pppoeError: ""
    property string pppoeNotice: ""
    property var _pppoeBaseline: ({})

    // ------------------------------------------------------------------------
    // shell helpers
    // ------------------------------------------------------------------------
    function _q(s) {
        return "'" + String(s).replace(/'/g, "'\\''") + "'";
    }

    function _stripAnsi(s) {
        return String(s || "").replace(/\x1b\[[0-9;]*[A-Za-z]/g, "");
    }

    // POSIX sed filter to strip ANSI color/style sequences emitted by iwctl.
    readonly property string _stripAnsiSh: "sed \"s/$(printf '\\033')\\[[0-9;]*[a-zA-Z]//g\""

    // Convert nmcli -t colon-delimited lines to \037-delimited lines while
    // properly unescaping \: and \\ inside field values.
    readonly property string _nmTerseAwk:
        "awk '{"
        + "out=\"\"; n=length($0); i=1; "
        + "while (i<=n) { "
        + "ch=substr($0,i,1); "
        + "if (ch==\"\\\\\" && i<n) { "
        + "nx=substr($0,i+1,1); "
        + "if (nx==\":\" || nx==\"\\\\\") { out=out nx; i+=2; continue; } "
        + "} "
        + "if (ch==\":\") out=out \"\\037\"; else out=out ch; "
        + "i++; "
        + "} print out; }'"

    // Wrap one or more `run_nm ...` commands with a direct-first, sudo-n-on-
    // permission-failure helper, chained via `&&` so failures never get masked.
    function _nmWriteScript(cmds) {
        var helper =
            "run_nm() {\n"
            + "  out=$(nmcli \"$@\" 2>&1)\n"
            + "  rc=$?\n"
            + "  if [ \"$rc\" -eq 0 ]; then\n"
            + "    [ -n \"$out\" ] && printf '%s\\n' \"$out\"\n"
            + "    return 0\n"
            + "  fi\n"
            + "  case \"$out\" in\n"
            + "    *[Nn]ot\\ authorized*|*[Pp]ermission*|*[Aa]uthorization*|*[Aa]ccess\\ denied*|*polkit*|*Polkit*)\n"
            + "      if sout=$(sudo -n nmcli \"$@\" 2>&1); then\n"
            + "        [ -n \"$sout\" ] && printf '%s\\n' \"$sout\"\n"
            + "        return 0\n"
            + "      fi\n"
            + "      ;;\n"
            + "  esac\n"
            + "  printf '%s\\n' \"$out\" >&2\n"
            + "  return \"$rc\"\n"
            + "}\n";
        return helper + cmds.join(" && ");
    }

    function _adaptersScript() {
        if (root.backendMode === "iwd")
            return root._iwdAdaptersScript();
        return "nmcli -t -f DEVICE,TYPE,STATE,CONNECTION device status 2>/dev/null | "
             + root._nmTerseAwk + " | "
             + "while IFS=\"$(printf '\\037')\" read -r d t s c; do "
             + "case \"$t\" in ethernet|wifi) "
             + "printf '%s\\037%s\\037%s\\037%s\\037%s\\n' \"$d\" \"$t\" \"$s\" \"$c\" "
             + "\"$(nmcli -g IP4.ADDRESS device show \"$d\" 2>/dev/null | paste -sd, -)\";; "
             + "esac; done";
    }

    function _backendScript() {
        return "nm=0; command -v nmcli >/dev/null 2>&1 && nmcli general status >/dev/null 2>&1 && nm=1\n"
             + "iwd=0; command -v iwctl >/dev/null 2>&1 && systemctl is-active --quiet iwd 2>/dev/null && iwd=1\n"
             + "hasw=0; [ \"$nm\" = 1 ] && nmcli -t -f TYPE device status 2>/dev/null | grep -qx wifi && hasw=1\n"
             + "st=\"\"; pw=0\n"
             + "if [ \"$iwd\" = 1 ]; then\n"
             + "st=$(iwctl station list 2>/dev/null | " + root._stripAnsiSh + " | sed 's/^ *//' | awk -F' {2,}' '/^-{5,}/{seen++; next} seen>=2 && $1!=\"\" {print $1; exit}')\n"
             + "if [ -n \"$st\" ]; then pw=$(iwctl device \"$st\" show 2>/dev/null | " + root._stripAnsiSh + " | sed 's/^ *//' | awk -F' {2,}' '/^Powered/ {print ($2 == \"on\") ? 1 : 0; exit}'); fi\n"
             + "fi\n"
             + "ppp=0; if [ \"$nm\" = 1 ] && command -v pppd >/dev/null 2>&1; then "
             + "for p in /usr/lib64/NetworkManager/*/libnm-ppp-plugin.so /usr/lib64/NetworkManager/libnm-ppp-plugin.so "
             + "/usr/lib/NetworkManager/*/libnm-ppp-plugin.so /usr/lib/NetworkManager/libnm-ppp-plugin.so "
             + "/usr/lib/*/NetworkManager/*/libnm-ppp-plugin.so; do "
             + "if [ -e \"$p\" ]; then ppp=1; break; fi; done; fi\n"
             + "printf '%s\\037%s\\037%s\\037%s\\037%s\\037%s\\n' \"$nm\" \"$iwd\" \"$hasw\" \"$st\" \"$ppp\" \"$pw\"";
    }

    function _iwdAdaptersScript() {
        var dev = root._q(root.iwdStation);
        return "wdev=" + dev + "\n"
             + "if [ -n \"$wdev\" ]; then\n"
             + "show=$(iwctl station \"$wdev\" show 2>/dev/null | " + root._stripAnsiSh + " | sed 's/^ *//')\n"
             + "st=$(printf '%s\\n' \"$show\" | awk -F' {2,}' '/^State/ {print $2; exit}')\n"
             + "cn=$(printf '%s\\n' \"$show\" | awk -F' {2,}' '/^Connected network/ {print $2; exit}')\n"
             + "ip4=$(ip -4 -o addr show dev \"$wdev\" 2>/dev/null | awk '{print $4}' | head -1)\n"
             + "printf '%s\\037wifi\\037%s\\037%s\\037%s\\n' \"$wdev\" \"$st\" \"$cn\" \"$ip4\"\n"
             + "fi\n"
             + "for d in /sys/class/net/*; do\n"
             + "n=$(basename \"$d\")\n"
             + "case \"$n\" in lo|veth*|br-*|docker*|tun*|wg*|ppp*|Mihomo) continue;; esac\n"
             + "[ -e \"$d/device\" ] || continue\n"
             + "[ -e \"$d/wireless\" ] && continue\n"
             + "[ \"$n\" = \"$wdev\" ] && continue\n"
             + "[ \"$(cat \"$d/type\" 2>/dev/null)\" = 1 ] || continue\n"
             + "st=$(cat \"$d/operstate\" 2>/dev/null)\n"
             + "ip4=$(ip -4 -o addr show dev \"$n\" 2>/dev/null | awk '{print $4}' | head -1)\n"
             + "printf '%s\\037ethernet\\037%s\\037\\037%s\\n' \"$n\" \"$st\" \"$ip4\"\n"
             + "done";
    }

    function _detailScript(dev, type, conn) {
        if (root.backendMode === "iwd")
            return root._iwdDetailScript(dev, type);
        var s = "dev=" + root._q(dev) + "\n"
              + "st=$(nmcli -g GENERAL.STATE device show \"$dev\" 2>/dev/null)\n"
              + "cn=$(nmcli -g GENERAL.CONNECTION device show \"$dev\" 2>/dev/null)\n"
              + "hw=$(nmcli -g GENERAL.HWADDR device show \"$dev\" 2>/dev/null)\n"
              + "a4=$(nmcli -g IP4.ADDRESS device show \"$dev\" 2>/dev/null | paste -sd, -)\n"
              + "g4=$(nmcli -g IP4.GATEWAY device show \"$dev\" 2>/dev/null | paste -sd, -)\n"
              + "d4=$(nmcli -g IP4.DNS device show \"$dev\" 2>/dev/null | sed 's/ | /,/g' | paste -sd, -)\n"
              + "a6=$(nmcli -g IP6.ADDRESS device show \"$dev\" 2>/dev/null | paste -sd, -)\n"
              + "g6=$(nmcli -g IP6.GATEWAY device show \"$dev\" 2>/dev/null | paste -sd, -)\n"
              + "d6=$(nmcli -g IP6.DNS device show \"$dev\" 2>/dev/null | sed 's/ | /,/g' | paste -sd, -)\n"
              + "printf '%s\\037%s\\037%s\\037%s\\037%s\\037%s\\037%s\\037%s\\037%s\\037%s\\n' "
              + "\"$st\" \"$cn\" \"$hw\" \"$a4\" \"$g4\" \"$d4\" \"$a6\" \"$g6\" \"$d6\" \"$dev\"\n";
        if (type === "ethernet") {
            s += "nmcli -t -f NAME,UUID,TYPE,DEVICE connection show 2>/dev/null | "
               + root._nmTerseAwk + " | "
               + "while IFS=\"$(printf '\\037')\" read -r n u tp dv; do "
               + "if [ \"$tp\" = \"802-3-ethernet\" ] && { [ -z \"$dv\" ] || [ \"$dv\" = \"$dev\" ]; }; then "
               + "printf '%s\\037%s\\n' \"$u\" \"$n\"; fi; done";
        } else if (conn !== "") {
            s += "u=$(nmcli -g connection.uuid connection show id " + root._q(conn) + " 2>/dev/null)\n"
               + "n=$(nmcli -g connection.id connection show id " + root._q(conn) + " 2>/dev/null)\n"
               + "printf '%s\\037%s\\n' \"$u\" \"$n\"";
        }
        return s;
    }

    function _iwdDetailScript(dev, type) {
        var s = "dev=" + root._q(dev) + "\n"
              + "hw=$(ip link show dev \"$dev\" 2>/dev/null | awk '/link\\/ether/ {print $2; exit}')\n"
              + "a4=$(ip -4 -o addr show dev \"$dev\" 2>/dev/null | awk '{print $4}' | paste -sd, -)\n"
              + "g4=$(ip -4 route show default dev \"$dev\" 2>/dev/null | awk '{print $3; exit}')\n"
              + "d4=$(resolvectl dns \"$dev\" 2>/dev/null | sed 's/^[^:]*: //' | paste -sd, -)\n"
              + "a6=$(ip -6 -o addr show dev \"$dev\" 2>/dev/null | awk '{print $4}' | paste -sd, -)\n"
              + "g6=$(ip -6 route show default dev \"$dev\" 2>/dev/null | awk '{print $3; exit}')\n"
              + "cn=\"\"; st=$(cat /sys/class/net/\"$dev\"/operstate 2>/dev/null)\n";
        if (type === "wifi") {
            s += "show=$(iwctl station \"$dev\" show 2>/dev/null | " + root._stripAnsiSh + " | sed 's/^ *//')\n"
               + "st=$(printf '%s\\n' \"$show\" | awk -F' {2,}' '/^State/ {print $2; exit}')\n"
               + "cn=$(printf '%s\\n' \"$show\" | awk -F' {2,}' '/^Connected network/ {print $2; exit}')\n";
        }
        s += "printf '%s\\037%s\\037%s\\037%s\\037%s\\037%s\\037%s\\037%s\\037%s\\037%s\\n' "
           + "\"$st\" \"$cn\" \"$hw\" \"$a4\" \"$g4\" \"$d4\" \"$a6\" \"$g6\" \"\" \"$dev\"";
        return s;
    }

    function _profileScript(uuid) {
        var u = root._q(uuid);
        return "u=" + u + "\n"
             + "g() { nmcli -g \"$1\" connection show uuid \"$u\" 2>/dev/null | paste -sd, -; }\n"
             + "printf '%s\\037%s\\037%s\\037%s\\037%s\\037%s\\037%s\\037%s\\037%s\\037%s\\n' "
             + "\"$(g ipv4.method)\" \"$(g ipv4.addresses)\" \"$(g ipv4.gateway)\" "
             + "\"$(g ipv4.dns)\" \"$(g ipv4.dns-search)\" \"$(g ipv6.method)\" "
             + "\"$(g ipv6.addresses)\" \"$(g ipv6.gateway)\" \"$(g ipv6.dns)\" "
             + "\"$(g connection.autoconnect)\"";
    }

    // ---- iwd Wi-Fi ----------------------------------------------------------
    function _iwdScanScript() {
        var dev = root._q(root.iwdStation);
        return "dev=" + dev + "\n"
             + "iwctl station \"$dev\" scan >/dev/null 2>&1\n"
             + "sleep 2\n"
             + "ssid=$(iwctl station \"$dev\" show 2>/dev/null | " + root._stripAnsiSh + " | sed 's/^ *//' | awk -F' {2,}' '/^Connected network/ {print $2; exit}')\n"
             + "printf '@\\037%s\\n' \"$ssid\"\n"
             + "iwctl station \"$dev\" get-networks 2>/dev/null | " + root._stripAnsiSh + " | sed 's/^ *//' | awk -F' {2,}' '\n"
             + "/^-{5,}/ {seen=1; next}\n"
             + "seen && $1!=\"\" && $1 != \"Network name\" {\n"
             + "  gsub(/^ +| +$/,\"\",$1); gsub(/^ +| +$/,\"\",$2); gsub(/^ +| +$/,\"\",$3);\n"
             + "  sub(/^> */,\"\",$1);\n"
             + "  print $1 \"\\037\" $2 \"\\037\" $3\n"
             + "}'";
    }

    // ---- PPPoE --------------------------------------------------------------
    function _pppoeListScript() {
        return "nmcli -t -f NAME,UUID,TYPE,DEVICE connection show 2>/dev/null | "
             + root._nmTerseAwk + " | "
             + "while IFS=\"$(printf '\\037')\" read -r n u t d; do "
             + "[ \"$t\" = \"pppoe\" ] && printf '%s\\037%s\\037%s\\n' \"$u\" \"$n\" \"$d\"; done";
    }

    function _pppoeProfileScript(uuid) {
        var u = root._q(uuid);
        return "u=" + u + "\n"
             + "g() { nmcli -g \"$1\" connection show uuid \"$u\" 2>/dev/null | paste -sd, -; }\n"
             + "printf '%s\\037%s\\037%s\\037%s\\037%s\\037%s\\037%s\\n' "
             + "\"$(g connection.id)\" \"$(g connection.interface-name)\" "
             + "\"$(g connection.autoconnect)\" \"$(g pppoe.username)\" "
             + "\"$(g pppoe.service)\" \"$(g 802-3-ethernet.mtu)\" "
             + "\"$(g pppoe.password-flags)\"";
    }

    function _pppoeRuntimeScript(dev) {
        var d = root._q(dev);
        return "dev=" + d + "\n"
             + "st=$(nmcli -g GENERAL.STATE device show \"$dev\" 2>/dev/null)\n"
             + "a4=$(nmcli -g IP4.ADDRESS device show \"$dev\" 2>/dev/null | paste -sd, -)\n"
             + "g4=$(nmcli -g IP4.GATEWAY device show \"$dev\" 2>/dev/null | paste -sd, -)\n"
             + "d4=$(nmcli -g IP4.DNS device show \"$dev\" 2>/dev/null | sed 's/ | /,/g' | paste -sd, -)\n"
             + "printf '%s\\037%s\\037%s\\037%s\\037%s\\n' \"$st\" \"$a4\" \"$g4\" \"$d4\" \"$dev\"";
    }

    // ------------------------------------------------------------------------
    // processes
    // ------------------------------------------------------------------------
    Process {
        id: backendProc
        command: ["sh", "-c", root._backendScript()]
        stdout: StdioCollector { id: backendOut }
        onExited: root._parseBackend(String(backendOut.text || ""))
    }

    Process {
        id: adaptersProc
        command: ["sh", "-c", root._adaptersScript()]
        stdout: StdioCollector { id: adaptersOut }
        onExited: root._parseAdapters(String(adaptersOut.text || ""))
    }

    Process {
        id: detailProc
        stdout: StdioCollector { id: detailOut }
        onExited: root._parseDetail(String(detailOut.text || ""))
    }

    Process {
        id: profileProc
        stdout: StdioCollector { id: profileOut }
        onExited: {
            root._parseProfile(String(profileOut.text || ""));
            if (root._pendingProfile) {
                root._pendingProfile = false;
                root.loadProfile();
            }
        }
    }

    Process {
        id: writeProc
        stdout: StdioCollector { id: writeOut }
        stderr: StdioCollector { id: writeErr }
        onExited: function (code) {
            root.busy = false;
            var out = (String(writeOut.text || "") + String(writeErr.text || "")).trim();
            if (code !== 0) {
                if (root._autoconnectRollbackArmed)
                    root.autoconnect = root._autoconnectPrev;
                root._autoconnectRollbackArmed = false;
                root.error = out !== "" ? out : ("nmcli 退出码 " + code);
                root.notice = "";
            } else {
                root._autoconnectRollbackArmed = false;
                root.error = "";
                root.notice = root._writeNotice;
                root._writeNotice = "";
                noticeTimer.restart();
                root.refresh();
            }
        }
    }

    Process {
        id: iwdScanProc
        command: ["sh", "-c", root._iwdScanScript()]
        stdout: StdioCollector { id: iwdScanOut }
        onExited: root._parseIwdScan(String(iwdScanOut.text || ""))
    }

    Process {
        id: iwdActionProc
        stdout: StdioCollector { id: iwdActOut }
        stderr: StdioCollector { id: iwdActErr }
        property string stage: ""
        property string successNote: ""
        onExited: function (code) {
            root.iwdScanning = false;
            var out = root._stripAnsi(String(iwdActOut.text || "") + String(iwdActErr.text || "")).trim();
            if (code !== 0) {
                root.iwdError = out !== "" ? out : ("iwctl 退出码 " + code);
                root.iwdNotice = "";
                if (iwdActionProc.stage === "power")
                    root.iwdPowered = !root.iwdPowered;
            } else {
                root.iwdError = "";
                root.iwdNotice = iwdActionProc.successNote;
                root.iwdPromptSsid = "";
                root.iwdPromptPass = "";
                root.refresh();
                if (root.backendMode === "iwd") root.iwdScan();
            }
        }
    }

    Process {
        id: pppoeListProc
        command: ["sh", "-c", root._pppoeListScript()]
        stdout: StdioCollector { id: pppoeListOut }
        onExited: root._parsePppoeList(String(pppoeListOut.text || ""))
    }

    Process {
        id: pppoeProfileProc
        stdout: StdioCollector { id: pppoeProfileOut }
        onExited: root._parsePppoeProfile(String(pppoeProfileOut.text || ""))
    }

    Process {
        id: pppoeRuntimeProc
        stdout: StdioCollector { id: pppoeRuntimeOut }
        onExited: root._parsePppoeRuntime(String(pppoeRuntimeOut.text || ""))
    }

    Process {
        id: pppoeWriteProc
        stdout: StdioCollector { id: pppoeWriteOut }
        stderr: StdioCollector { id: pppoeWriteErr }
        onExited: function (code) {
            root.busy = false;
            var out = (String(pppoeWriteOut.text || "") + String(pppoeWriteErr.text || "")).trim();
            if (code !== 0) {
                root.pppoeError = out !== "" ? out : ("nmcli 退出码 " + code);
                root.pppoeNotice = "";
                root._pppoePendingName = "";
            } else {
                root.pppoeError = "";
                root.pppoeNotice = "已保存";
                root.refreshPppoe();
            }
        }
    }

    Process {
        id: pppoeActionProc
        stdout: StdioCollector { id: pppoeActOut }
        stderr: StdioCollector { id: pppoeActErr }
        property string successNote: ""
        property bool deleted: false
        onExited: function (code) {
            root.busy = false;
            var out = (String(pppoeActOut.text || "") + String(pppoeActErr.text || "")).trim();
            if (code !== 0) {
                root.pppoeError = out !== "" ? out : ("nmcli 退出码 " + code);
                root.pppoeNotice = "";
            } else {
                root.pppoeError = "";
                root.pppoeNotice = pppoeActionProc.successNote;
                if (pppoeActionProc.deleted) {
                    root.view = "list";
                    root.pppoeUuid = "";
                }
                root.refreshPppoe();
            }
        }
    }

    Timer {
        id: noticeTimer
        interval: 4000
        onTriggered: root.notice = ""
    }

    Timer {
        id: pppoeDeleteTimer
        interval: 3000
        onTriggered: root.pppoeDeleteArmed = false
    }

    // ------------------------------------------------------------------------
    // backend detection / refresh
    // ------------------------------------------------------------------------
    function activate() {
        if (!root._detected) {
            if (!backendProc.running) backendProc.running = true;
            return;
        }
        root.refresh();
        if (root.backendMode === "iwd") root.iwdScan();
    }

    function _parseBackend(text) {
        var p = String(text).trim().split(root.us);
        root.nmAvailable  = p[0] === "1";
        root.iwdAvailable = p[1] === "1";
        root.hasNmWifi    = p[2] === "1";
        root.iwdStation   = p[3] || "";
        root.pppoeAvailable = p[4] === "1";
        root.iwdPowered   = p[5] !== "0";
        if (root.nmAvailable && root.hasNmWifi) root.backendMode = "nm";
        else if (root.iwdAvailable && root.iwdStation !== "") root.backendMode = "iwd";
        else if (root.nmAvailable) root.backendMode = "nm";
        else if (root.iwdAvailable) root.backendMode = "iwd";
        else root.backendMode = "none";
        root._detected = true;
        root.refresh();
        if (root.backendMode === "iwd") root.iwdScan();
    }

    function backendLabel() {
        if (root.backendMode === "nm") return "NetworkManager · PPPoE " + (root.pppoeAvailable ? "可用" : "不可用");
        if (root.backendMode === "iwd") return "iwd — IP 配置由 systemd-networkd / DHCP 提供（PPPoE 需要 NetworkManager）";
        return "未检测到 NetworkManager 或 iwd";
    }

    function refresh() {
        if (adaptersProc.running) {
            root._pendingAdapters = true;
            return;
        }
        root._pendingAdapters = false;
        adaptersProc.running = true;
    }

    function refreshDetail() {
        if (root.selectedDevice === "")
            return;
        if (!root.selectedType) {
            var a = root.selectedAdapter();
            if (a) root.selectedType = a.type;
        }
        if (detailProc.running) {
            root._pendingDetail = true;
            return;
        }
        root._pendingDetail = false;
        var conn = root.selectedAdapter() ? root.selectedAdapter().connection : "";
        detailProc.command = ["sh", "-c",
            root._detailScript(root.selectedDevice, root.selectedType, conn)];
        detailProc.running = true;
    }

    function selectDevice(dev) {
        var a = null;
        for (var i = 0; i < root.adapters.length; i++) {
            if (root.adapters[i].device === dev) { a = root.adapters[i]; break; }
        }
        root.view = "adapter";
        root.selectedDevice = dev;
        root.selectedType = a ? a.type : "";
        root.runtime = ({ state: "", stateCode: -1, stateLabel: "", connection: "",
                          hwaddr: "", ip4: "", gateway4: "", dns4: "",
                          ip6: "", gateway6: "", dns6: "" });
        root.profiles = [];
        root.selectedUuid = "";
        root.selectedProfileName = "";
        root.error = "";
        root.notice = "";
        root._clearForm();
        root.refreshDetail();
    }

    function clearSelection() {
        root.view = "list";
        root.selectedDevice = "";
        root.selectedType = "";
        root.profiles = [];
        root.selectedUuid = "";
        root.selectedProfileName = "";
        root.error = "";
        root.notice = "";
    }

    function selectProfile(uuid) {
        root.selectedUuid = uuid;
        root.selectedProfileName = "";
        for (var i = 0; i < root.profiles.length; i++) {
            if (root.profiles[i].uuid === uuid) {
                root.selectedProfileName = root.profiles[i].name;
                break;
            }
        }
        root.error = "";
        root.loadProfile();
    }

    function selectedAdapter() {
        for (var i = 0; i < root.adapters.length; i++) {
            if (root.adapters[i].device === root.selectedDevice)
                return root.adapters[i];
        }
        return null;
    }

    function selectedTitle() {
        var a = root.selectedAdapter();
        return a ? a.title : "适配器";
    }

    function stateLabel() {
        return root.runtime.stateLabel || "—";
    }

    // ------------------------------------------------------------------------
    // parsing (adapters / detail / profile)
    // ------------------------------------------------------------------------
    function _stateCode(s) {
        var n = parseInt(String(s || ""), 10);
        if (!isNaN(n)) return n;
        var low = String(s || "").toLowerCase();
        if (low === "up") return 100;
        if (low === "down") return 30;
        if (low.indexOf("disconnected") >= 0) return 30;
        if (low.indexOf("connected") >= 0) return 100;
        if (low.indexOf("unavailable") >= 0) return 20;
        if (low.indexOf("unmanaged") >= 0) return 10;
        if (low.indexOf("deactivating") >= 0) return 110;
        if (low.indexOf("failed") >= 0) return 120;
        if (low.indexOf("connecting") >= 0) return 70;
        return -1;
    }

    function _stateLabel(s) {
        var n = root._stateCode(s);
        if (n === 100) return "已连接";
        if (n === 20) return "未检测到网线";
        if (n === 30) return "已断开";
        if (n === 10) return "未托管";
        if (n === 110) return "正在断开";
        if (n === 120) return "连接失败";
        if (n > 30 && n < 100) return "正在连接";
        return String(s || "") || "未知";
    }

    function _unescape(s) {
        return String(s || "").replace(/\\:/g, ":");
    }

    function _parseAdapters(text) {
        var lines = String(text).split("\n");
        var list = [];
        for (var i = 0; i < lines.length; i++) {
            var l = lines[i];
            if (l === "")
                continue;
            var p = l.split(root.us);
            if (p.length < 5)
                continue;
            var dev = p[0], type = p[1], st = p[2], cn = p[3], ip = p[4];
            if (st.indexOf("unmanaged") >= 0)
                continue;
            var conn = (cn === "--" ? "" : cn);
            var ip4 = String(ip || "").split(",")[0].replace(/\/.*$/, "");
            list.push({
                device: dev,
                type: type,
                title: type === "wifi" ? "Wi-Fi" : "以太网",
                state: st,
                stateLabel: root._stateLabel(st),
                stateCode: root._stateCode(st),
                connection: conn,
                ip4: ip4 !== "" ? ip4 : "—",
                subtitle: dev + " · " + root._stateLabel(st) + (conn !== "" ? " · " + conn : "")
            });
        }
        root.adapters = list;

        if (root.selectedDevice !== "") {
            var still = false;
            for (var j = 0; j < list.length; j++) {
                if (list[j].device === root.selectedDevice) { still = true; break; }
            }
            if (!still) root.clearSelection();
            else root.refreshDetail();
        }
        if (root._pendingAdapters) root.refresh();
        root.refreshPppoe();
    }

    function _parseDetail(text) {
        var lines = String(text).split("\n");
        if (lines.length === 0 || lines[0] === "") {
            root.runtime = ({ state: "", stateCode: -1, stateLabel: "", connection: "",
                              hwaddr: "", ip4: "", gateway4: "", dns4: "",
                              ip6: "", gateway6: "", dns6: "" });
            root.profiles = [];
            root.selectedUuid = "";
            root._clearForm();
            return;
        }
        var p = lines[0].split(root.us);
        var st = p[0] || "", cn = p[1] || "", hw = p[2] || "";
        var a4 = p[3] || "", g4 = p[4] || "", d4 = p[5] || "";
        var a6 = p[6] || "", g6 = p[7] || "", d6 = p[8] || "";
        root.runtime = {
            state: st,
            stateCode: root._stateCode(st),
            stateLabel: root._stateLabel(st),
            connection: (cn === "--" ? "" : cn),
            hwaddr: root._unescape(hw),
            ip4: a4.replace(/,/g, ", "),
            gateway4: root._unescape(g4),
            dns4: d4.replace(/,/g, ", "),
            ip6: root._unescape(a6).replace(/,/g, ", "),
            gateway6: root._unescape(g6),
            dns6: root._unescape(d6).replace(/,/g, ", ")
        };

        var list = [];
        for (var i = 1; i < lines.length; i++) {
            var l = lines[i];
            if (l === "") continue;
            var q = l.split(root.us);
            if (q.length < 2 || q[0] === "") continue;
            list.push({ uuid: q[0], name: q[1],
                        active: q[1] === root.runtime.connection });
        }
        root.profiles = list;

        var haveSel = false;
        for (var j = 0; j < list.length; j++) {
            if (list[j].uuid === root.selectedUuid) { haveSel = true; break; }
        }
        if (!haveSel) {
            root.selectedUuid = "";
            root.selectedProfileName = "";
            for (var k = 0; k < list.length; k++) {
                if (list[k].active) {
                    root.selectedUuid = list[k].uuid;
                    root.selectedProfileName = list[k].name;
                    break;
                }
            }
            if (root.selectedUuid === "" && list.length > 0) {
                root.selectedUuid = list[0].uuid;
                root.selectedProfileName = list[0].name;
            }
        }
        if (root.selectedUuid !== "") root.loadProfile();
        else root._clearForm();

        if (root._pendingDetail) {
            root._pendingDetail = false;
            root.refreshDetail();
        }
    }

    function loadProfile() {
        if (root.selectedUuid === "") {
            root._pendingProfile = false;
            root._clearForm();
            return;
        }
        if (profileProc.running) {
            root._pendingProfile = true;
            return;
        }
        root._pendingProfile = false;
        profileProc.command = ["sh", "-c", root._profileScript(root.selectedUuid)];
        profileProc.running = true;
    }

    function _parseProfile(text) {
        var p = String(text).trim().split(root.us);
        if (p.length < 10) {
            root.error = "无法读取连接配置";
            return;
        }
        var m4 = p[0] || "auto";
        if (m4 !== "auto" && m4 !== "manual" && m4 !== "disabled") m4 = "auto";
        var addr = String(p[1] || "").split(",")[0];
        var ap = addr.split("/");
        var m6 = p[5] || "auto";
        if (m6 !== "auto" && m6 !== "manual" && m6 !== "disabled") m6 = "auto";

        root.method4 = m4;
        root.address4 = ap[0] || "";
        root.mask4 = ap[1] ? root._prefixToMask(parseInt(ap[1], 10)) : "255.255.255.0";
        root.gateway4 = String(p[2] || "").split(",")[0];
        root.dns4 = root._dnsDisplay(p[3]);
        root.method6 = m6;
        root.address6 = String(p[6] || "").split(",")[0];
        root.gateway6 = String(p[7] || "").split(",")[0];
        root.dns6 = root._dnsDisplay(p[8]);
        root.autoconnect = String(p[9] || "").trim() !== "no";
        root._baseline = root._snapshot();
        root.error = "";
    }

    // ------------------------------------------------------------------------
    // adapter form helpers
    // ------------------------------------------------------------------------
    function _clearForm() {
        root.method4 = "auto";
        root.address4 = "";
        root.mask4 = "255.255.255.0";
        root.gateway4 = "";
        root.dns4 = "";
        root.method6 = "auto";
        root.address6 = "";
        root.gateway6 = "";
        root.dns6 = "";
        root.autoconnect = true;
        root._baseline = root._snapshot();
    }

    function _normDns(s) {
        var toks = String(s || "").split(/[\s,;]+/);
        var out = [];
        for (var i = 0; i < toks.length; i++) {
            if (toks[i] !== "") out.push(toks[i]);
        }
        return out.join(",");
    }

    function _dnsDisplay(s) {
        return root._normDns(s).replace(/,/g, ", ");
    }

    function _snapshot() {
        return {
            method4: root.method4,
            address4: String(root.address4).trim(),
            mask4: String(root.mask4).trim(),
            gateway4: String(root.gateway4).trim(),
            dns4: root._normDns(root.dns4),
            method6: root.method6,
            address6: String(root.address6).trim(),
            gateway6: String(root.gateway6).trim(),
            dns6: root._normDns(root.dns6),
            autoconnect: root.autoconnect
        };
    }

    function dirty() {
        return JSON.stringify(root._snapshot()) !== JSON.stringify(root._baseline);
    }

    function revert() {
        root.error = "";
        root.notice = "";
        if (root.selectedUuid !== "") root.loadProfile();
        else root._clearForm();
    }

    function _isIpv4(s) {
        var m = /^(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})$/.exec(String(s).trim());
        if (!m) return false;
        for (var i = 1; i <= 4; i++) {
            if (parseInt(m[i], 10) > 255) return false;
        }
        return true;
    }

    function _maskToPrefix(m) {
        var s = String(m || "").trim();
        if (s === "") return 24;
        if (s.charAt(0) === "/") s = s.substring(1);
        if (/^\d+$/.test(s)) {
            var n = parseInt(s, 10);
            return (n >= 0 && n <= 32) ? n : -1;
        }
        if (!root._isIpv4(s)) return -1;
        var parts = s.split(".");
        var bits = 0, zeroSeen = false;
        for (var i = 0; i < 4; i++) {
            var v = parseInt(parts[i], 10);
            for (var b = 7; b >= 0; b--) {
                var one = ((v >> b) & 1) === 1;
                if (one && zeroSeen) return -1;
                if (one) bits++;
                else zeroSeen = true;
            }
        }
        return bits;
    }

    function _prefixToMask(p) {
        if (isNaN(p) || p < 0 || p > 32) return "";
        var out = [];
        for (var i = 0; i < 4; i++) {
            var n = Math.max(0, Math.min(8, p - i * 8));
            out.push(n === 0 ? 0 : 256 - Math.pow(2, 8 - n));
        }
        return out.join(".");
    }

    function _badDns(list, v6) {
        var toks = String(list || "").split(/[\s,;]+/);
        for (var i = 0; i < toks.length; i++) {
            if (toks[i] === "") continue;
            var ok = v6 ? (toks[i].indexOf(":") >= 0) : root._isIpv4(toks[i]);
            if (!ok) return toks[i];
        }
        return "";
    }

    function _ensurePrefix6(s) {
        var v = String(s || "").trim();
        return v.indexOf("/") >= 0 ? v : (v + "/64");
    }

    function fieldInvalid(name) {
        if (name === "address4") return root.address4.trim() !== "" && !root._isIpv4(root.address4);
        if (name === "mask4") return root.mask4.trim() !== "" && root._maskToPrefix(root.mask4) < 0;
        if (name === "gateway4") return root.gateway4.trim() !== "" && !root._isIpv4(root.gateway4);
        if (name === "dns4") return root._badDns(root.dns4, false) !== "";
        if (name === "address6") return root.address6.trim() !== "" && root.address6.indexOf(":") < 0;
        if (name === "gateway6") return root.gateway6.trim() !== "" && root.gateway6.indexOf(":") < 0;
        if (name === "dns6") return root._badDns(root.dns6, true) !== "";
        return false;
    }

    function _validate() {
        if (root.method4 === "manual") {
            if (!root._isIpv4(root.address4)) return "IPv4 地址格式无效";
            if (root._maskToPrefix(root.mask4) < 0) return "子网掩码无效（例如 255.255.255.0 或 24）";
            if (root.gateway4.trim() !== "" && !root._isIpv4(root.gateway4)) return "路由器地址无效";
            var bad = root._badDns(root.dns4, false);
            if (bad !== "") return "DNS 地址无效：" + bad;
        }
        if (root.method6 === "manual") {
            if (root.address6.trim() === "" || root.address6.indexOf(":") < 0) return "IPv6 地址无效";
            if (root.gateway6.trim() !== "" && root.gateway6.indexOf(":") < 0) return "IPv6 路由器地址无效";
            var bad6 = root._badDns(root.dns6, true);
            if (bad6 !== "") return "IPv6 DNS 地址无效：" + bad6;
        }
        return "";
    }

    function _settingsArgs() {
        var a = [];
        if (root.method4 === "manual") {
            a.push("ipv4.method manual");
            a.push("ipv4.addresses " + root._q(root.address4.trim() + "/" + root._maskToPrefix(root.mask4)));
            a.push("ipv4.gateway " + root._q(root.gateway4.trim()));
            a.push("ipv4.dns " + root._q(root._normDns(root.dns4).replace(/,/g, " ")));
            a.push("ipv4.dns-search \"\"");
        } else if (root.method4 === "auto") {
            a.push("ipv4.method auto ipv4.addresses \"\" ipv4.gateway \"\" ipv4.dns \"\" ipv4.dns-search \"\"");
        } else {
            a.push("ipv4.method disabled ipv4.addresses \"\" ipv4.gateway \"\" ipv4.dns \"\" ipv4.dns-search \"\"");
        }
        if (root.method6 === "manual") {
            a.push("ipv6.method manual");
            a.push("ipv6.addresses " + root._q(root._ensurePrefix6(root.address6)));
            a.push("ipv6.gateway " + root._q(root.gateway6.trim()));
            a.push("ipv6.dns " + root._q(root._normDns(root.dns6).replace(/,/g, " ")));
        } else if (root.method6 === "auto") {
            a.push("ipv6.method auto ipv6.addresses \"\" ipv6.gateway \"\" ipv6.dns \"\"");
        } else {
            a.push("ipv6.method disabled ipv6.addresses \"\" ipv6.gateway \"\" ipv6.dns \"\"");
        }
        a.push("connection.autoconnect " + (root.autoconnect ? "yes" : "no"));
        return a.join(" ");
    }

    function apply() {
        root.error = "";
        root.notice = "";
        if (root.busy) return;
        var err = root._validate();
        if (err !== "") { root.error = err; return; }

        var cmds = [];
        var created = false;
        if (root.selectedUuid === "") {
            if (root.selectedType !== "ethernet") {
                root.error = "Wi-Fi 尚未连接，请先在网络面板选择网络";
                return;
            }
            var name = "clarity-" + root.selectedDevice;
            root.selectedProfileName = name;
            cmds.push("run_nm connection add type ethernet ifname " + root._q(root.selectedDevice)
                      + " con-name " + root._q(name) + " " + root._settingsArgs());
            created = true;
        } else {
            cmds.push("run_nm connection modify uuid " + root._q(root.selectedUuid)
                      + " " + root._settingsArgs());
        }

        if (!created && root.runtime.connection === root.selectedProfileName
                && root.runtime.stateCode === 100) {
            cmds.push("run_nm connection up uuid " + root._q(root.selectedUuid));
        } else if (created && root.runtime.stateCode === 30) {
            cmds.push("run_nm connection up id " + root._q(root.selectedProfileName));
        }

        root._autoconnectRollbackArmed = false;
        root._writeNotice = "已应用";
        root._runWrite(root._nmWriteScript(cmds));
    }

    function setAutoconnect(v) {
        if (root.selectedUuid === "") {
            root.autoconnect = v;
            return;
        }
        if (root.busy) return;
        root._autoconnectPrev = root.autoconnect;
        root._autoconnectRollbackArmed = true;
        root.autoconnect = v;
        root._writeNotice = v ? "已开启自动连接" : "已关闭自动连接";
        root._runWrite(root._nmWriteScript([
            "run_nm connection modify uuid " + root._q(root.selectedUuid)
            + " connection.autoconnect " + (v ? "yes" : "no")
        ]));
    }

    function _runWrite(cmd) {
        if (root.busy) return;
        root.busy = true;
        root.error = "";
        root.notice = "";
        writeProc.command = ["sh", "-c", cmd];
        writeProc.running = true;
    }

    // ------------------------------------------------------------------------
    // iwd Wi-Fi operations
    // ------------------------------------------------------------------------
    function iwdScan() {
        if (root.backendMode !== "iwd" || root.iwdStation === "")
            return;
        if (iwdScanProc.running)
            return;
        root.iwdScanning = true;
        root.iwdError = "";
        iwdScanProc.running = true;
    }

    function _parseIwdScan(text) {
        root.iwdScanning = false;
        var lines = root._stripAnsi(text).split("\n");
        var nets = [];
        for (var i = 0; i < lines.length; i++) {
            var l = lines[i];
            if (l === "") continue;
            var p = l.split(root.us);
            if (p[0] === "@") {
                root.iwdConnectedSsid = p[1] || "";
                continue;
            }
            if (p.length < 3) continue;
            var name = p[0];
            var sec = (p[1] || "").toLowerCase();
            var sig = (p[2] || "");
            nets.push({
                name: name,
                security: sec,
                secured: sec !== "" && sec !== "open",
                signal: Math.min(1.0, (sig.match(/\*/g) || []).length / 4.0),
                connected: name === root.iwdConnectedSsid
            });
        }
        nets.sort(function (a, b) {
            if (a.connected !== b.connected) return a.connected ? -1 : 1;
            return b.signal - a.signal;
        });
        root.iwdNetworks = nets;
    }

    function iwdPower(on) {
        if (root.iwdStation === "") return;
        iwdActionProc.stage = "power";
        iwdActionProc.successNote = on ? "Wi-Fi 已开启" : "Wi-Fi 已关闭";
        root.iwdPowered = on;
        iwdActionProc.command = ["iwctl", "--", "device", root.iwdStation, "set-property", "Powered", on ? "on" : "off"];
        iwdActionProc.running = true;
    }

    function iwdConnect(ssid, pass) {
        if (root.iwdStation === "" || ssid === "") return;
        var argv = ["iwctl", "--dont-ask"];
        if (String(pass || "") !== "")
            argv.push("--passphrase=" + String(pass));
        argv.push("--", "station", root.iwdStation, "connect", String(ssid));
        iwdActionProc.stage = "connect";
        iwdActionProc.successNote = "已连接 " + ssid;
        root.iwdError = "";
        iwdActionProc.command = argv;
        iwdActionProc.running = true;
    }

    function iwdDisconnect() {
        if (root.iwdStation === "") return;
        iwdActionProc.stage = "disconnect";
        iwdActionProc.successNote = "已断开 Wi-Fi";
        iwdActionProc.command = ["iwctl", "--", "station", root.iwdStation, "disconnect"];
        iwdActionProc.running = true;
    }

    function chooseIwdNetwork(net) {
        root.iwdError = "";
        root.iwdNotice = "";
        if (net.connected) return;
        if (net.secured) {
            root.iwdPromptSsid = net.name;
            root.iwdPromptPass = "";
        } else {
            root.iwdPromptSsid = "";
            root.iwdConnect(net.name, "");
        }
    }

    function submitIwdPrompt() {
        if (root.iwdPromptSsid === "") return;
        root.iwdConnect(root.iwdPromptSsid, root.iwdPromptPass);
    }

    // ------------------------------------------------------------------------
    // PPPoE (NetworkManager)
    // ------------------------------------------------------------------------
    function refreshPppoe() {
        if (!root.pppoeAvailable) {
            root.pppoeProfiles = [];
            return;
        }
        if (pppoeListProc.running) return;
        pppoeListProc.running = true;
    }

    function _parsePppoeList(text) {
        var lines = String(text).split("\n");
        var list = [];
        for (var i = 0; i < lines.length; i++) {
            if (lines[i] === "") continue;
            var p = lines[i].split(root.us);
            if (p.length < 3 || p[0] === "") continue;
            list.push({ uuid: p[0], name: p[1], device: p[2] || "",
                        active: (p[2] || "") !== "" });
        }
        root.pppoeProfiles = list;

        if (root._pppoePendingName !== "") {
            for (var j = 0; j < list.length; j++) {
                if (list[j].name === root._pppoePendingName) {
                    root._pppoePendingName = "";
                    root.pppoeSelect(list[j].uuid);
                    break;
                }
            }
        }
        if (root.view === "pppoe" && root.pppoeUuid !== "") {
            var found = null;
            for (var k = 0; k < list.length; k++) {
                if (list[k].uuid === root.pppoeUuid) { found = list[k]; break; }
            }
            if (found && found.device !== "") root._readPppoeRuntime(found.device);
            else root.pppoeRuntime = ({ state: "", stateLabel: "", device: "",
                                        ip4: "", gateway4: "", dns4: "" });
        }
    }

    function pppoeNew() {
        root.view = "pppoe";
        root.pppoeUuid = "";
        root.pppoeName = "";
        root.pppoeIface = "";
        for (var i = 0; i < root.adapters.length; i++) {
            if (root.adapters[i].type === "ethernet") {
                root.pppoeIface = root.adapters[i].device;
                break;
            }
        }
        root.pppoeUser = "";
        root.pppoePass = "";
        root.pppoeService = "";
        root.pppoeMtu = "1492";
        root.pppoeAutoconnect = true;
        root.pppoeError = "";
        root.pppoeNotice = "";
        root.pppoeDeleteArmed = false;
        root.pppoeRuntime = ({ state: "", stateLabel: "", device: "",
                               ip4: "", gateway4: "", dns4: "" });
        root._pppoeBaseline = root._pppoeSnapshot();
    }

    function pppoeSelect(uuid) {
        root.view = "pppoe";
        root.pppoeUuid = uuid;
        root.pppoeError = "";
        root.pppoeNotice = "";
        root.pppoeDeleteArmed = false;
        root.pppoePass = "";
        var prof = null;
        for (var i = 0; i < root.pppoeProfiles.length; i++) {
            if (root.pppoeProfiles[i].uuid === uuid) { prof = root.pppoeProfiles[i]; break; }
        }
        if (prof && prof.device !== "") root._readPppoeRuntime(prof.device);
        else root.pppoeRuntime = ({ state: "", stateLabel: "", device: "",
                                    ip4: "", gateway4: "", dns4: "" });
        pppoeProfileProc.command = ["sh", "-c", root._pppoeProfileScript(uuid)];
        pppoeProfileProc.running = true;
    }

    function _parsePppoeProfile(text) {
        var p = String(text).trim().split(root.us);
        if (p.length < 7) {
            root.pppoeError = "无法读取 PPPoE 配置";
            return;
        }
        root.pppoeName = p[0] || "";
        root.pppoeIface = p[1] || "";
        root.pppoeAutoconnect = String(p[2] || "").trim() !== "no";
        root.pppoeUser = p[3] || "";
        root.pppoeService = p[4] || "";
        var mtu = String(p[5] || "").trim();
        root.pppoeMtu = (mtu === "" || mtu === "auto") ? "" : mtu;
        root._pppoeBaseline = root._pppoeSnapshot();
        root.pppoeError = "";
    }

    function _readPppoeRuntime(dev) {
        if (pppoeRuntimeProc.running) return;
        pppoeRuntimeProc.command = ["sh", "-c", root._pppoeRuntimeScript(dev)];
        pppoeRuntimeProc.running = true;
    }

    function _parsePppoeRuntime(text) {
        var p = String(text).trim().split(root.us);
        if (p.length < 5) return;
        root.pppoeRuntime = {
            state: p[0] || "",
            stateLabel: root._stateLabel(p[0] || ""),
            device: p[4] || "",
            ip4: (p[1] || "").replace(/,/g, ", "),
            gateway4: p[2] || "",
            dns4: (p[3] || "").replace(/,/g, ", ")
        };
    }

    function _pppoeSnapshot() {
        return {
            name: String(root.pppoeName).trim(),
            iface: String(root.pppoeIface).trim(),
            user: String(root.pppoeUser).trim(),
            service: String(root.pppoeService).trim(),
            mtu: String(root.pppoeMtu).trim(),
            autoconnect: root.pppoeAutoconnect,
            hasPass: String(root.pppoePass) !== ""
        };
    }

    function pppoeDirty() {
        return JSON.stringify(root._pppoeSnapshot()) !== JSON.stringify(root._pppoeBaseline);
    }

    function _pppoeValidate() {
        if (String(root.pppoeName).trim() === "") return "连接名称不能为空";
        if (String(root.pppoeIface).trim() === "") return "请填写网络接口（如 enp0s31f6）";
        if (String(root.pppoeUser).trim() === "") return "PPPoE 用户名不能为空";
        if (root.pppoeUuid === "" && String(root.pppoePass) === "") return "新建连接需要密码";
        var mtu = parseInt(String(root.pppoeMtu || "1492"), 10);
        if (isNaN(mtu) || mtu < 576 || mtu > 1500) return "MTU 应为 576–1500（PPPoE 常用 1492）";
        return "";
    }

    function _pppoeArgs() {
        var a = [];
        a.push("connection.id " + root._q(String(root.pppoeName).trim()));
        a.push("connection.interface-name " + root._q(String(root.pppoeIface).trim()));
        a.push("pppoe.username " + root._q(String(root.pppoeUser).trim()));
        if (String(root.pppoePass) !== "")
            a.push("pppoe.password " + root._q(root.pppoePass));
        a.push("pppoe.service " + root._q(String(root.pppoeService).trim()));
        a.push("802-3-ethernet.mtu " + String(parseInt(String(root.pppoeMtu || "1492"), 10)));
        a.push("connection.autoconnect " + (root.pppoeAutoconnect ? "yes" : "no"));
        a.push("ipv4.method auto");
        return a.join(" ");
    }

    function pppoeApply() {
        root.pppoeError = "";
        root.pppoeNotice = "";
        if (root.busy) return;
        if (!root.pppoeAvailable) {
            root.pppoeError = "当前系统不支持 NetworkManager PPPoE（需要 pppd 与 NM PPP 插件）";
            return;
        }
        var err = root._pppoeValidate();
        if (err !== "") { root.pppoeError = err; return; }

        var cmd;
        if (root.pppoeUuid === "") {
            var name = String(root.pppoeName).trim();
            root._pppoePendingName = name;
            cmd = "run_nm connection add type pppoe " + root._pppoeArgs();
        } else {
            cmd = "run_nm connection modify uuid " + root._q(root.pppoeUuid)
                + " " + root._pppoeArgs();
        }
        root.busy = true;
        root.pppoePass = "";
        pppoeWriteProc.command = ["sh", "-c", root._nmWriteScript([cmd])];
        pppoeWriteProc.running = true;
    }

    function pppoeConnect() {
        if (root.pppoeUuid === "") return;
        root.busy = true;
        root.pppoeError = "";
        pppoeActionProc.successNote = "已拨号";
        pppoeActionProc.deleted = false;
        pppoeActionProc.command = ["sh", "-c",
            root._nmWriteScript(["run_nm connection up uuid " + root._q(root.pppoeUuid)])];
        pppoeActionProc.running = true;
    }

    function pppoeDisconnect() {
        if (root.pppoeUuid === "") return;
        root.busy = true;
        root.pppoeError = "";
        pppoeActionProc.successNote = "已断开";
        pppoeActionProc.deleted = false;
        pppoeActionProc.command = ["sh", "-c",
            root._nmWriteScript(["run_nm connection down uuid " + root._q(root.pppoeUuid)])];
        pppoeActionProc.running = true;
    }

    function pppoeDelete() {
        if (root.pppoeUuid === "") return;
        if (!root.pppoeDeleteArmed) {
            root.pppoeDeleteArmed = true;
            pppoeDeleteTimer.restart();
            return;
        }
        pppoeDeleteTimer.stop();
        root.pppoeDeleteArmed = false;
        root.busy = true;
        root.pppoeError = "";
        pppoeActionProc.successNote = "已删除";
        pppoeActionProc.deleted = true;
        pppoeActionProc.command = ["sh", "-c",
            root._nmWriteScript(["run_nm connection delete uuid " + root._q(root.pppoeUuid)])];
        pppoeActionProc.running = true;
    }

    function pppoeBack() {
        root.view = "list";
        root.pppoeUuid = "";
        root.pppoeError = "";
        root.pppoeNotice = "";
        root.refreshPppoe();
    }

    // ------------------------------------------------------------------------
    Component.onCompleted: backendProc.running = true
}
