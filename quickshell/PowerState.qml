// PowerState.qml — battery + power profile view (singleton).
// UPower and power-profiles-daemon both push D-Bus changes, so every property
// here is a plain read-only binding. All writes go through PowerBus.
pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Services.UPower
import Quickshell.Io

Item {
    id: root
    width: 0
    height: 0

    readonly property var dev: UPower.displayDevice

    readonly property bool present: dev !== null && dev !== undefined
    readonly property bool isLaptop: present && dev.isLaptopBattery === true
    readonly property real percentage: present ? dev.percentage : 0
    readonly property int state: present ? dev.state : UPowerDeviceState.Unknown
    readonly property bool onBattery: UPower.onBattery === true

    readonly property bool isCharging: state === UPowerDeviceState.Charging
    readonly property bool isFull: state === UPowerDeviceState.FullyCharged
    readonly property bool isDischarging: state === UPowerDeviceState.Discharging

    // Seconds remaining; only meaningful while discharging / charging.
    readonly property real timeLeft: {
        if (!present)
            return 0;
        if (isDischarging && dev.timeToEmpty > 0)
            return dev.timeToEmpty;
        if (isCharging && dev.timeToFull > 0)
            return dev.timeToFull;
        return 0;
    }

    // ---- brightness -------------------------------------------------------
    // Only *setting* brightness needs brightnessctl. Reading it through the
    // backlight sysfs attribute is spawn-free, and the kernel raises an
    // inotify event on every write (brightness keys, idle dim, PowerBus), so
    // the old 2 s `brightnessctl` poll can go away entirely.
    property real brightness: 0
    property string _backlightDev: ""
    property real _brightMax: 0
    readonly property bool hasBacklight: _backlightDev !== ""
    readonly property string _backlightDir: _backlightDev !== ""
        ? "/sys/class/backlight/" + _backlightDev : ""

    function _readBrightness() {
        var raw = String(brightFile.text() || "").trim();
        if (raw === "")
            return;
        var cur = parseFloat(raw);
        if (isNaN(cur))
            return;
        if (root._brightMax <= 0) {
            var m = parseFloat(String(maxFile.text() || "").trim());
            if (isNaN(m) || m <= 0)
                return;
            root._brightMax = m;
        }
        root.brightness = Math.max(0, Math.min(1, cur / root._brightMax));
    }

    // FileView's watch only *signals*; it does not refetch by itself. Reload
    // in the handler and read the new text once `loaded` fires again — calling
    // text() inside onFileChanged returns the previous value.
    FileView {
        id: brightFile
        path: root._backlightDir !== "" ? root._backlightDir + "/brightness" : ""
        watchChanges: true
        printErrors: false
        onLoaded: root._readBrightness()
        onFileChanged: brightFile.reload()
    }

    FileView {
        id: maxFile
        path: root._backlightDir !== "" ? root._backlightDir + "/max_brightness" : ""
        watchChanges: true
        printErrors: false
        onLoaded: root._readBrightness()
        onFileChanged: maxFile.reload()
    }

    // One probe at startup: brightnessctl -c backlight restricts discovery to
    // real display backlights (never keyboard/CapsLock LEDs) and gives the
    // initial values before the FileViews load.
    Process {
        id: backlightProbe
        command: ["brightnessctl", "-c", "backlight", "-m", "info"]
        stdout: StdioCollector { id: backlightOut }
        onExited: function (code) {
            if (code !== 0)
                return;
            // intel_backlight,backlight,15360,100%,15360
            var parts = String(backlightOut.text || "").trim().split(",");
            if (parts.length < 5 || parts[0] === "" || parts[1] !== "backlight")
                return;
            var max = parseFloat(parts[parts.length - 1]);
            var cur = parseFloat(parts[2]);
            if (!isNaN(max) && max > 0) {
                root._brightMax = max;
                if (!isNaN(cur))
                    root.brightness = Math.max(0, Math.min(1, cur / max));
            }
            root._backlightDev = parts[0];
        }
    }

    // Probe whether a PowerProfiles D-Bus provider (power-profiles-daemon or
    // Fedora's tuned-ppd) ALREADY owns its bus name, without triggering D-Bus
    // auto-activation. Touching Quickshell's PowerProfiles singleton before
    // power-profiles-daemon starts blocks QML startup for 25s on cold boot
    // whenever multi-user.target is still finishing.
    property bool _ppdDetected: false
    property int _ppdProbeRetries: 0
    readonly property int _ppdMaxRetries: 24
    readonly property bool hasPpd: _ppdDetected && ppdBridge.item !== null

    Loader {
        id: ppdBridge
        active: root._ppdDetected
        source: Qt.resolvedUrl("PowerProfileBridge.qml")
        onLoaded: {
            root._profileOsdArmed = false;
            profileOsdArmTimer.restart();
        }
    }

    Process {
        id: ppdProbe
        command: ["sh", "-c",
            "if command -v busctl >/dev/null 2>&1; then "
            + "busctl --system call org.freedesktop.DBus /org/freedesktop/DBus org.freedesktop.DBus NameHasOwner s org.freedesktop.UPower.PowerProfiles 2>/dev/null | grep -q 'true' "
            + "|| busctl --system call org.freedesktop.DBus /org/freedesktop/DBus org.freedesktop.DBus NameHasOwner s net.hadess.PowerProfiles 2>/dev/null | grep -q 'true'; "
            + "elif command -v gdbus >/dev/null 2>&1; then "
            + "gdbus call --system --dest org.freedesktop.DBus --object-path /org/freedesktop/DBus --method org.freedesktop.DBus.NameHasOwner org.freedesktop.UPower.PowerProfiles 2>/dev/null | grep -q 'true' "
            + "|| gdbus call --system --dest org.freedesktop.DBus --object-path /org/freedesktop/DBus --method org.freedesktop.DBus.NameHasOwner net.hadess.PowerProfiles 2>/dev/null | grep -q 'true'; "
            + "else exit 1; fi"]
        stdout: StdioCollector {}
        stderr: StdioCollector {}
        onExited: function (code) {
            if (code === 0) {
                root._ppdDetected = true;
                ppdRetryTimer.stop();
            } else {
                root._ppdProbeRetries += 1;
                // Fast 5s retries during cold boot, then slow 30s poll so a
                // daemon started later is still picked up without reloading.
                ppdRetryTimer.interval = (root._ppdProbeRetries < root._ppdMaxRetries) ? 5000 : 30000;
                ppdRetryTimer.restart();
            }
        }
    }

    Connections {
        target: ShellState
        function onControlCenterOpenChanged() {
            if (ShellState.controlCenterOpen && !root._ppdDetected && !ppdProbe.running)
                ppdProbe.running = true;
        }
        function onPowerOpenChanged() {
            if (ShellState.powerOpen && !root._ppdDetected && !ppdProbe.running)
                ppdProbe.running = true;
        }
    }

    Timer {
        id: ppdRetryTimer
        interval: 5000
        repeat: false
        onTriggered: {
            if (!root._ppdDetected && !ppdProbe.running)
                ppdProbe.running = true;
        }
    }

    property bool _profileOsdArmed: false
    Timer {
        id: profileOsdArmTimer
        interval: 1200
        repeat: false
        onTriggered: root._profileOsdArmed = true
    }

    Component.onCompleted: {
        backlightProbe.running = true;
        ppdProbe.running = true;
        profileOsdArmTimer.restart();
    }

    readonly property int profile: ppdBridge.item ? ppdBridge.item.profile : PowerProfile.Balanced
    readonly property bool hasPerformance: ppdBridge.item ? ppdBridge.item.hasPerformance : false

    function setProfile(name) {
        if (ppdBridge.item)
            ppdBridge.item.setProfile(name);
    }

    onProfileChanged: {
        if (!root._profileOsdArmed)
            return;
        if (ShellState.powerOpen || ShellState.controlCenterOpen)
            return;
        var level = 0.66;
        var tag = "BAL";
        if (root.profile === PowerProfile.PowerSaver) {
            level = 0.33;
            tag = "SAVER";
        } else if (root.profile === PowerProfile.Performance) {
            level = 1.0;
            tag = "PERF";
        }
        OsdState.show("power", level, "Power: " + root.profileLabel(), false, tag);
    }

    function profileName() {
        if (root.profile === PowerProfile.PowerSaver)
            return "power-saver";
        if (root.profile === PowerProfile.Performance)
            return "performance";
        return "balanced";
    }

    // Icon name per PowerProfile enum value (Adwaita ships all three).
    function profileIcon() {
        if (root.profile === PowerProfile.PowerSaver)
            return "power-profile-power-saver-symbolic";
        if (root.profile === PowerProfile.Performance)
            return "power-profile-performance-symbolic";
        return "power-profile-balanced-symbolic";
    }

    function profileIconFallback() {
        if (root.profile === PowerProfile.PowerSaver)
            return "/usr/share/icons/Adwaita/symbolic/status/power-profile-power-saver-symbolic.svg";
        if (root.profile === PowerProfile.Performance)
            return "/usr/share/icons/Adwaita/symbolic/status/power-profile-performance-symbolic.svg";
        return "/usr/share/icons/Adwaita/symbolic/status/power-profile-balanced-symbolic.svg";
    }

    // Status text next to the battery percentage. Charging gets a "+" suffix so
    // the direction is readable without decoding the icon.
    function batteryStatusText() {
        if (root.isCharging)
            return "Charging +";
        if (root.isFull)
            return "Fully charged";
        if (root.isDischarging)
            return "Discharging";
        return "";
    }

    function profileLabel() {
        if (root.profile === PowerProfile.PowerSaver)
            return "Power saver";
        if (root.profile === PowerProfile.Performance)
            return "Performance";
        return "Balanced";
    }

    // Adwaita ships battery-level-{0,10,...,100}-{symbolic,charging-symbolic,
    // plugged-in-symbolic}, and ONLY battery-level-100-charged-symbolic (not
    // 80-charged etc. when a laptop charge threshold reports FullyCharged below
    // 100%). Desktops without a battery use ac-adapter-symbolic.
    function batteryIcon() {
        if (!root.isLaptop)
            return "ac-adapter-symbolic";
        var lvl = Math.round(Math.max(0, Math.min(1, root.percentage)) * 10) * 10;
        if (root.isFull)
            return lvl >= 100 ? "battery-level-100-charged-symbolic"
                              : ("battery-level-" + lvl + "-plugged-in-symbolic");
        var suffix = "";
        if (root.isCharging)
            suffix = "-charging";
        else if (!root.isDischarging && root.present)
            suffix = "-plugged-in";
        return "battery-level-" + lvl + suffix + "-symbolic";
    }

    function batteryIconFallback() {
        if (!root.isLaptop)
            return "/usr/share/icons/Adwaita/symbolic/devices/ac-adapter-symbolic.svg";
        return "/usr/share/icons/Adwaita/symbolic/status/" + root.batteryIcon() + ".svg";
    }

    function fmtTime(sec) {
        if (!isFinite(sec) || sec <= 0)
            return "";
        var h = Math.floor(sec / 3600);
        var m = Math.floor((sec % 3600) / 60);
        return h + ":" + (m < 10 ? "0" + m : m);
    }

    function snapshot() {
        return JSON.stringify({
            present: root.present,
            isLaptop: root.isLaptop,
            percentage: root.percentage,
            state: root.state,
            onBattery: root.onBattery,
            charging: root.isCharging,
            full: root.isFull,
            discharging: root.isDischarging,
            timeLeft: root.timeLeft,
            brightness: root.brightness,
            hasBacklight: root.hasBacklight,
            hasPpd: root.hasPpd,
            profile: root.profileName(),
            profileLabel: root.profileLabel(),
            hasPerformance: root.hasPerformance
        });
    }
}
