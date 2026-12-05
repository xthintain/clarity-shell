// NetBus.qml — write side of network + Bluetooth (singleton).
// Reads live in NetState (bindings on Quickshell.Networking / .Bluetooth);
// every mutation is a nmcli / bluetoothctl call through one queued Process.
pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io

Item {
    id: root
    width: 0
    height: 0

    property var _activeSteps: []
    property var _pendingSteps: null
    property bool busy: false
    property bool _btWantEnabled: false

    // Last command's combined output, useful for error surfacing. `lastCode`
    // lets the panel tell a real failure from nmcli's success chatter
    // ("Device 'wlan0' successfully activated…") so only errors are shown.
    property string lastOutput: ""
    property int lastCode: 0

    Process {
        id: proc
        stdout: StdioCollector { id: out }
        stderr: StdioCollector { id: err }
        onExited: function (code) {
            root.lastOutput = String(out.text || "") + String(err.text || "");
            root.lastCode = code;
            if (code === 0 && root._activeSteps.length > 0) {
                var nextArgv = root._activeSteps.shift();
                proc.exec(nextArgv);
                return;
            }
            root._activeSteps = [];
            if (root._pendingSteps !== null && root._pendingSteps.length > 0) {
                var batch = root._pendingSteps.slice();
                root._pendingSteps = null;
                var first = batch.shift();
                root._activeSteps = batch;
                root.lastOutput = "";
                root.lastCode = 0;
                proc.exec(first);
                return;
            }
            root.busy = false;
        }
    }

    // Dedicated Process for Bluetooth rfkill unblock so we enable btAdapter
    // in onExited without racing rfkill or blocking unrelated nmcli commands.
    Process {
        id: btUnblockProc
        command: ["sh", "-c", "if ! rfkill unblock bluetooth 2>/dev/null; then sudo -n rfkill unblock bluetooth 2>/dev/null || true; fi"]
        stdout: StdioCollector {}
        stderr: StdioCollector {}
        onExited: function (code) {
            if (root._btWantEnabled && NetState.btAdapter)
                NetState.btAdapter.enabled = true;
        }
    }

    function _runSteps(steps) {
        if (!steps || steps.length === 0)
            return;
        if (root.busy) {
            root._pendingSteps = steps.slice(); // keep only the newest
            return;
        }
        root.busy = true;
        root.lastOutput = "";           // a new attempt clears the old error
        root.lastCode = 0;
        var batch = steps.slice();
        var first = batch.shift();
        root._activeSteps = batch;
        proc.exec(first);
    }

    function _runArgv(argv) {
        root._runSteps([argv]);
    }

    // ---- WiFi --------------------------------------------------------------
    function wifiOn() {
        root._runArgv(["nmcli", "radio", "wifi", "on"]);
    }

    function wifiOff() {
        root._runArgv(["nmcli", "radio", "wifi", "off"]);
    }

    function connect(name) {
        var n = String(name || "");
        if (n === "")
            return;
        root._runArgv(["nmcli", "connection", "up", "id", n]);
    }

    function connectOpen(ssid) {
        var n = String(ssid || "").trim();
        if (n === "")
            return;
        root._runArgv(["nmcli", "device", "wifi", "connect", n]);
    }

    function connectPsk(name, psk) {
        var n = String(name || "");
        if (n === "")
            return;
        root._runArgv(["nmcli", "device", "wifi", "connect", n, "password", String(psk || "")]);
    }

    // Join a non-broadcasting AP by name. nmcli accepts `hidden yes` on
    // `device wifi connect` (verified against nmcli 1.58); an empty password
    // leaves it as an open network, otherwise nmcli creates the WPA profile.
    function connectHidden(ssid, psk) {
        var name = String(ssid || "").trim();
        if (name === "")
            return false;
        var argv = ["nmcli", "device", "wifi", "connect", name];
        var p = String(psk || "");
        if (p !== "") {
            argv.push("password");
            argv.push(p);
        }
        argv.push("hidden");
        argv.push("yes");
        root._runArgv(argv);
        return true;
    }

    // Remove a saved connection (nmcli connection delete). Without this the
    // panel could only connect/disconnect, never forget a network.
    function forget(name) {
        var n = String(name || "");
        if (n === "")
            return;
        root._runArgv(["nmcli", "connection", "delete", "id", n]);
    }

    function disconnectWifi() {
        var dev = String(NetState.wifiName || "").trim();
        if (dev === "")
            return;
        root._runArgv(["nmcli", "device", "disconnect", dev]);
    }

    // `WifiDevice.scannerEnabled` is writable (qmltypes: setScannerEnabled), so
    // the panel turns the scan on while it is open and off when it closes.
    // Without it Quickshell only reports the connected AP (networks=1) while
    // `nmcli device wifi list` shows 5.
    function wifiScan(enable) {
        if (!NetState.wifiDevice)
            return;
        NetState.wifiDevice.scannerEnabled = enable === true;
    }

    // ---- Bluetooth ---------------------------------------------------------
    // `BluetoothAdapter.enabled` and `.discovering` are writable in Quickshell
    // (verified in the qmltypes: both expose a write accessor), so driving the
    // adapter through the property is far more reliable than shelling out:
    // a detached `bluetoothctl scan on` started from a Quickshell Process does
    // NOT survive, while setting the property keeps discovery alive.
    //
    // rfkill: a soft-blocked adapter rejects power-on with
    // org.bluez.Error.Failed (PowerState: off-blocked), so unblock first and
    // enable the adapter in btUnblockProc.onExited.
    function btPower(enable) {
        root._btWantEnabled = enable === true;
        if (enable) {
            if (!btUnblockProc.running)
                btUnblockProc.running = true;
        } else {
            if (NetState.btAdapter) {
                NetState.btAdapter.discovering = false;
                NetState.btAdapter.enabled = false;
            }
        }
    }

    function btScan(enable) {
        if (!NetState.btAdapter)
            return;
        NetState.btAdapter.discovering = enable === true;
    }

    // Unpaired devices must be paired (and trusted) before connect, otherwise
    // bluetoothctl connect fails with "not available" on a fresh device.
    function btPair(mac) {
        var m = String(mac || "").trim();
        if (m === "")
            return;
        root._runSteps([
            ["bluetoothctl", "pair", m],
            ["bluetoothctl", "trust", m]
        ]);
    }

    function btConnect(mac) {
        var m = String(mac || "").trim();
        if (m === "")
            return;
        root._runArgv(["bluetoothctl", "connect", m]);
    }

    // Pair-then-connect: used by the panel for devices that are not paired yet.
    function btPairAndConnect(mac) {
        var m = String(mac || "").trim();
        if (m === "")
            return;
        root._runSteps([
            ["bluetoothctl", "pair", m],
            ["bluetoothctl", "trust", m],
            ["bluetoothctl", "connect", m]
        ]);
    }

    function btDisconnect(mac) {
        var m = String(mac || "").trim();
        if (m === "")
            return;
        root._runArgv(["bluetoothctl", "disconnect", m]);
    }
}
