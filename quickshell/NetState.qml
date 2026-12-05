// NetState.qml — read-only view of NetworkManager + BlueZ (singleton).
// Both backends push changes, so every property here is a plain binding.
// All mutations go through nmcli / bluetoothctl in NetBus.qml.
pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Networking
import Quickshell.Bluetooth

Item {
    id: root
    width: 0
    height: 0

    // ---- WiFi --------------------------------------------------------------
    readonly property bool wifiEnabled: Networking.wifiEnabled
    readonly property bool wifiHardwareEnabled: Networking.wifiHardwareEnabled
    readonly property int connectivity: Networking.connectivity

    // First wireless device; null when the machine has no WiFi card.
    readonly property var wifiDevice: {
        var list = Networking.devices ? Networking.devices.values : null;
        if (!list)
            return null;
        for (var i = 0; i < list.length; i++) {
            if (list[i] && list[i].type === DeviceType.Wifi)
                return list[i];
        }
        return null;
    }

    readonly property bool hasWifi: wifiDevice !== null
    readonly property bool wifiConnected: hasWifi && wifiDevice.connected
    readonly property string wifiName: hasWifi ? String(wifiDevice.name || "") : ""
    readonly property string wifiAddress: hasWifi ? (wifiDevice.address || "") : ""

    function _strengthIcon(s) {
        if (s >= 0.75)
            return "network-wireless-signal-excellent-symbolic";
        if (s >= 0.5)
            return "network-wireless-signal-good-symbolic";
        if (s >= 0.25)
            return "network-wireless-signal-ok-symbolic";
        return "network-wireless-signal-weak-symbolic";
    }

    // Hard cap for the panel list. Scanning in a dense area returns dozens of
    // APs; the design caps the visible list at 12 entries.
    readonly property int networkLimit: 12

    // Scanned access points, connected first then strongest first.
    function networks() {
        var out = [];
        var dev = root.wifiDevice;
        if (!dev || !dev.networks)
            return out;
        var list = dev.networks.values;
        if (!list)
            return out;
        for (var i = 0; i < list.length; i++) {
            var n = list[i];
            if (!n)
                continue;
            out.push({
                name: n.name || "",
                strength: n.signalStrength,
                icon: root._strengthIcon(n.signalStrength),
                known: n.known,
                connected: n.connected,
                secured: n.security !== WifiSecurityType.Open
            });
        }
        out.sort(function (a, b) {
            if (a.connected !== b.connected)
                return a.connected ? -1 : 1;
            return b.strength - a.strength;
        });
        if (out.length > root.networkLimit)
            out.length = root.networkLimit;
        return out;
    }

    function currentSsid() {
        var dev = root.wifiDevice;
        if (!dev || !dev.networks)
            return "";
        var list = dev.networks.values;
        if (!list)
            return "";
        for (var i = 0; i < list.length; i++) {
            if (list[i] && list[i].connected)
                return list[i].name;
        }
        return "";
    }

    // ---- Bluetooth ---------------------------------------------------------
    readonly property var btAdapter: Bluetooth.defaultAdapter
    readonly property bool hasBt: btAdapter !== null
    readonly property bool btEnabled: hasBt && btAdapter.enabled
    readonly property bool btDiscovering: hasBt && btAdapter.discovering

    // Connected devices first, then paired, then the rest.
    function btDevices() {
        var out = [];
        var ad = root.btAdapter;
        if (!ad || !ad.devices)
            return out;
        var list = ad.devices.values;
        if (!list)
            return out;
        for (var i = 0; i < list.length; i++) {
            var d = list[i];
            if (!d)
                continue;
            out.push({
                address: d.address,
                name: d.name !== "" ? d.name : d.deviceName,
                connected: d.connected,
                paired: d.paired,
                battery: d.batteryAvailable ? Math.round(d.battery * 100) : -1
            });
        }
        out.sort(function (a, b) {
            if (a.connected !== b.connected)
                return a.connected ? -1 : 1;
            if (a.paired !== b.paired)
                return a.paired ? -1 : 1;
            return String(a.name).localeCompare(String(b.name));
        });
        return out;
    }

    function snapshot() {
        return JSON.stringify({
            wifiEnabled: root.wifiEnabled,
            wifiHardwareEnabled: root.wifiHardwareEnabled,
            hasWifi: root.hasWifi,
            wifiName: root.wifiName,
            wifiConnected: root.wifiConnected,
            ssid: root.currentSsid(),
            networks: root.networks().length,
            hasBt: root.hasBt,
            btEnabled: root.btEnabled,
            btDiscovering: root.btDiscovering,
            btDevices: root.btDevices().length
        });
    }
}
