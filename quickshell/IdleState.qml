// IdleState.qml — idle policy engine (replaces hypridle).
// Four staged timers, all driven by the compositor's ext-idle-notify protocol:
//   dim  (1650s) -> lock (1770s) -> dpms off (1800s) -> suspend (3270s)
// Timeouts are in seconds and can be changed at runtime via IPC; a value of 0
// disables that stage. Inhibitors are respected, so video players and
// screen-sharing keep the session awake.
pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland

Item {
    id: root
    width: 0
    height: 0

    // ---- policy -------------------------------------------------------------
    property bool enabled: true

    property real dimTimeout: 1650
    property real lockTimeout: 1770
    property real dpmsTimeout: 1800
    property real suspendTimeout: 3270

    property bool dimEnabled: true
    property bool lockEnabled: true
    property bool dpmsEnabled: true
    property bool suspendEnabled: true
    // Separate one-shot trigger gate so wake() / configure() never overwrite the
    // user's suspendEnabled policy toggle.
    property bool suspendTriggered: false
    // false = suspend only while on battery (default); true = also on AC.
    property bool suspendOnAc: false

    // Dim target: clamp to 10% so the eDP-1 panel is never fully black.
    property int dimBrightness: 10

    property bool dimmed: false
    property int idleSeconds: 0
    property double _idleSinceMs: 0
    // Brightness (percent) captured just before dimming, restored on wake.
    // We deliberately do NOT use `brightnessctl -s` / `-r`: the save slot is a
    // single global value, so a second dim cycle would overwrite the original
    // level with the dimmed one and the restore would land back on 10%.
    property int savedBrightness: -1
    property int dimHits: 0
    property int lockHits: 0
    property int dpmsHits: 0
    property int resumeHits: 0
    property bool dpmsOff: false
    property string lastAction: "none"

    // ---- helpers ------------------------------------------------------------
    function _run(args) {
        Quickshell.execDetached(args);
    }

    function setDimBrightness(percent) {
        var p = Math.max(1, Math.min(100, Math.round(percent)));
        root.dimBrightness = p;
        return p;
    }

    function configure(dim, lock, dpms, suspend) {
        if (dim >= 0) root.dimTimeout = dim;
        if (lock >= 0) root.lockTimeout = lock;
        if (dpms >= 0) root.dpmsTimeout = dpms;
        if (suspend >= 0) root.suspendTimeout = suspend;
        // Re-arm the one-shot suspend trigger without touching the user's
        // suspendEnabled policy setting.
        root.suspendTriggered = false;
        root.lastAction = "configure";
        if (root.enabled && activityMonitor.isIdle) {
            root._syncIdleSeconds();
            root.evaluate();
            root._scheduleNextStage();
        }
        return root.snapshot();
    }

    function setSuspendOnAc(on) {
        root.suspendOnAc = on ? true : false;
        root.lastAction = "suspendOnAc:" + root.suspendOnAc;
        if (root.enabled && activityMonitor.isIdle)
            root._scheduleNextStage();
        return root.suspendOnAc;
    }

    function setStageEnabled(stage, on) {
        if (stage === "dim") root.dimEnabled = on;
        else if (stage === "lock") root.lockEnabled = on;
        else if (stage === "dpms") root.dpmsEnabled = on;
        else if (stage === "suspend") root.suspendEnabled = on;
        else return false;
        root.lastAction = "stage:" + stage + "=" + on;
        if (root.enabled && activityMonitor.isIdle) {
            root._syncIdleSeconds();
            root.evaluate();
            root._scheduleNextStage();
        }
        return true;
    }

    function wake() {
        if (root.dimmed) {
            if (root.savedBrightness > 0 && PowerState.hasBacklight)
                root._run(["brightnessctl", "-c", "backlight", "set", String(root.savedBrightness) + "%"]);
            root._run(["sh", "-c", "brightnessctl -rd '*::kbd_backlight' >/dev/null 2>&1 || true"]);
            root.savedBrightness = -1;
            root.dimmed = false;
        }
        if (root.dpmsOff) {
            root._run(["sh", "-c",
                "hyprctl dispatch 'hl.dsp.dpms({action = \"on\"})' >/dev/null 2>&1 || true; "
                + "sleep 0.15; "
                + "hyprctl setcursor \"${XCURSOR_THEME:-Adwaita}\" \"${XCURSOR_SIZE:-24}\" >/dev/null 2>&1 || true"]);
            root.dpmsOff = false;
        }
        root.suspendTriggered = false;
        root.lastAction = "wake";
    }

    // ---- stages -------------------------------------------------------------
    // Single fixed-timeout IdleMonitor + a local second counter.
    //
    // Why not one IdleMonitor per stage: rebinding an IdleMonitor's `timeout`
    // makes Quickshell destroy and recreate the ext-idle-notification object.
    // A notification created while the seat is already idle does not reliably
    // deliver `idled`, so a stage whose timeout was shortened at runtime (or
    // set after boot) never fired. One never-rebound monitor with timeout 1
    // gives us a plain "is the seat idle right now" flag; elapsed idle time is
    // counted here, which also makes runtime `configure` work instantly.
    function _syncIdleSeconds() {
        if (!activityMonitor.isIdle || root._idleSinceMs <= 0) {
            root.idleSeconds = 0;
            return 0;
        }
        var secs = Math.max(1, Math.floor((Date.now() - root._idleSinceMs) / 1000));
        root.idleSeconds = secs;
        return secs;
    }

    // Schedule a single wake-up for the next pending idle stage instead of
    // ticking every 1s for 54 minutes (~3,270 -> ~4 wakeups per idle cycle).
    function _scheduleNextStage() {
        idleTick.stop();
        if (!root.enabled || !activityMonitor.isIdle)
            return;
        var nowSec = root._syncIdleSeconds();
        var nextSec = Infinity;
        if (root.dimEnabled && root.dimTimeout > 0 && !root.dimmed)
            nextSec = Math.min(nextSec, root.dimTimeout);
        if (root.lockEnabled && root.lockTimeout > 0 && !LockState.locked)
            nextSec = Math.min(nextSec, root.lockTimeout);
        if (root.dpmsEnabled && root.dpmsTimeout > 0 && !root.dpmsOff)
            nextSec = Math.min(nextSec, root.dpmsTimeout);
        if (root.suspendEnabled && !root.suspendTriggered && root.suspendTimeout > 0)
            nextSec = Math.min(nextSec, root.suspendTimeout);
        if (!isFinite(nextSec))
            return;
        var deltaMs = Math.max(250, Math.min(3600000, Math.ceil((nextSec - nowSec) * 1000) + 50));
        idleTick.interval = deltaMs;
        idleTick.restart();
    }

    onEnabledChanged: {
        if (root.enabled && activityMonitor.isIdle)
            root._scheduleNextStage();
        else
            idleTick.stop();
    }

    Connections {
        target: LockState
        function onLockedChanged() {
            if (root.enabled && activityMonitor.isIdle)
                root._scheduleNextStage();
        }
    }

    IdleMonitor {
        id: activityMonitor
        enabled: root.enabled
        timeout: 1
        respectInhibitors: true

        onIsIdleChanged: {
            if (isIdle) {
                root._idleSinceMs = Date.now() - 1000;
                root.idleSeconds = 1;
                root.evaluate();
                root._scheduleNextStage();
                return;
            }
            // Activity: reset the counter and undo dim / dpms.
            idleTick.stop();
            root._idleSinceMs = 0;
            root.idleSeconds = 0;
            root.resumeHits += 1;
            root.wake();
        }
    }

    Timer {
        id: idleTick
        interval: 1000
        repeat: false
        onTriggered: {
            if (!root.enabled || !activityMonitor.isIdle)
                return;
            root._syncIdleSeconds();
            root.evaluate();
            root._scheduleNextStage();
        }
    }

    // Runs the stages that are due for the current idleSeconds.
    function evaluate() {
        var t = root.idleSeconds;

        if (root.dimEnabled && root.dimTimeout > 0 && !root.dimmed && t >= root.dimTimeout) {
            root.dimHits += 1;
            root.dimmed = true;
            if (PowerState.hasBacklight) {
                // PowerState.brightness is a 0..1 fraction polled every 2s.
                var cur = Math.round(PowerState.brightness * 100);
                root.savedBrightness = cur > root.dimBrightness ? cur : -1;
                root._run(["brightnessctl", "-c", "backlight", "set", String(root.dimBrightness) + "%"]);
            } else {
                root.savedBrightness = -1;
            }
            root._run(["sh", "-c", "brightnessctl -sd '*::kbd_backlight' set 0 >/dev/null 2>&1 || true"]);
            root.lastAction = "dim";
        }

        if (root.lockEnabled && root.lockTimeout > 0 && !LockState.locked && t >= root.lockTimeout) {
            root.lockHits += 1;
            LockState.lock();
            root.lastAction = "lock";
            return;
        }

        if (root.dpmsEnabled && root.dpmsTimeout > 0 && !root.dpmsOff && t >= root.dpmsTimeout) {
            root.dpmsHits += 1;
            root.dpmsOff = true;
            root._run(["sh", "-c", "hyprctl dispatch 'hl.dsp.dpms({action = \"off\"})'"]);
            root.lastAction = "dpms-off";
        }

        // Suspend policy: only on battery. On AC the session stays awake (the
        // screen still goes DPMS-off above), matching the "battery suspends,
        // AC does not" rule in the design tag.
        if (root.suspendEnabled && !root.suspendTriggered && root.suspendTimeout > 0 && t >= root.suspendTimeout) {
            root.suspendTriggered = true; // one shot per idle period
            if (root.suspendOnAc || PowerState.onBattery) {
                root.lastAction = "suspend";
                LockState.lock();
                root._run(["sh", "-c", "if command -v loginctl >/dev/null 2>&1; then exec loginctl suspend; else exec systemctl suspend; fi"]);
            } else {
                root.lastAction = "suspend-skipped-ac";
            }
        }
    }

    // ---- probing ------------------------------------------------------------
    function snapshot() {
        if (activityMonitor.isIdle)
            root._syncIdleSeconds();
        return JSON.stringify({
            enabled: root.enabled,
            dim: root.dimEnabled ? root.dimTimeout : 0,
            lock: root.lockEnabled ? root.lockTimeout : 0,
            dpms: root.dpmsEnabled ? root.dpmsTimeout : 0,
            suspend: root.suspendEnabled ? root.suspendTimeout : 0,
            suspendOnAc: root.suspendOnAc,
            onBattery: PowerState.onBattery,
            dimBrightness: root.dimBrightness,
            idleSeconds: root.idleSeconds,
            actIsIdle: activityMonitor.isIdle,
            dimHits: root.dimHits,
            lockHits: root.lockHits,
            dpmsHits: root.dpmsHits,
            resumeHits: root.resumeHits,
            savedBrightness: root.savedBrightness,
            dimmed: root.dimmed,
            dpmsOff: root.dpmsOff,
            lastAction: root.lastAction
        });
    }
}
