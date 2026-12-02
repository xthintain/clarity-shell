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

    property string queued: ""
    property bool busy: false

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
            root.busy = false;
            if (root.queued !== "") {
                var next = root.queued;
                root.queued = "";
                root._run(next);
            }
        }
    }

    function _q(s) {
        return "'" + String(s).replace(/'/g, "'\\''") + "'";
    }

    function _run(cmd) {
        if (root.busy) {
            root.queued = cmd;          // keep only the newest
            return;
        }
        root.busy = true;
        root.lastOutput = "";           // a new attempt clears the old error
        root.lastCode = 0;
        proc.exec(["sh", "-c", cmd]);
    }

    // ---- WiFi --------------------------------------------------------------
    function wifiOn() {
        root._run("nmcli radio wifi on");
    }

    function wifiOff() {
        root._run("nmcli radio wifi off");
    }

    function connect(name) {
        root._run("nmcli connection up " + root._q(name));
    }

    function connectPsk(name, psk) {
        root._run("nmcli device wifi connect " + root._q(name)
                  + " password " + root._q(psk));
    }

    // Join a non-broadcasting AP by name. nmcli accepts `hidden yes` on
    // `device wifi connect` (verified against nmcli 1.58); an empty password
    // leaves it as an open network, otherwise nmcli creates the WPA profile.
    function connectHidden(ssid, psk) {
        var name = String(ssid || "").trim();
        if (name === "")
            return false;
        var cmd = "nmcli device wifi connect " + root._q(name);
        var p = String(psk || "");
        if (p !== "")
            cmd += " password " + root._q(p);
        cmd += " hidden yes";
        root._run(cmd);
        return true;
    }

    // Remove a saved connection (nmcli connection delete). Without this the
    // panel could only connect/disconnect, never forget a network.
    function forget(name) {
        root._run("nmcli connection delete " + root._q(name));
    }

    function disconnectWifi() {
        root._run("nmcli device disconnect " + root._q(NetState.wifiAddress));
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
    // org.bluez.Error.Failed (PowerState: off-blocked), so unblock first.
    function btPower(enable) {
        if (enable) {
            root._run("sudo -n rfkill unblock bluetooth 2>/dev/null; true");
            if (NetState.btAdapter)
                NetState.btAdapter.enabled = true;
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
        root._run("bluetoothctl pair " + root._q(mac)
                  + " && bluetoothctl trust " + root._q(mac));
    }

    function btConnect(mac) {
        root._run("bluetoothctl connect " + root._q(mac));
    }

    // Pair-then-connect: used by the panel for devices that are not paired yet.
    function btPairAndConnect(mac) {
        root._run("bluetoothctl pair " + root._q(mac)
                  + "; bluetoothctl trust " + root._q(mac)
                  + "; bluetoothctl connect " + root._q(mac));
    }

    function btDisconnect(mac) {
        root._run("bluetoothctl disconnect " + root._q(mac));
    }
}
