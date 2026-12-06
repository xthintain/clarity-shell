// PowerProfileBridge.qml — deferred bridge to Quickshell.Services.UPower.PowerProfiles.
// Loaded only after NameHasOwner confirms power-profiles-daemon / tuned-ppd is
// already on the system bus, avoiding a 25s synchronous D-Bus activation stall
// during cold boot when multi-user.target has not finished yet.
import QtQuick
import Quickshell.Services.UPower

Item {
    id: bridge
    width: 0
    height: 0

    readonly property int profile: PowerProfiles.profile
    readonly property bool hasPerformance: PowerProfiles.hasPerformanceProfile === true

    function setProfile(name) {
        if (name === "power-saver")
            PowerProfiles.profile = PowerProfile.PowerSaver;
        else if (name === "balanced")
            PowerProfiles.profile = PowerProfile.Balanced;
        else if (name === "performance" && bridge.hasPerformance)
            PowerProfiles.profile = PowerProfile.Performance;
    }
}
