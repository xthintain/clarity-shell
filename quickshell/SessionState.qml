// SessionState.qml — session-level actions (singleton).
// Logout uses Hyprland's own exit dispatcher so the display manager gets a
// clean session end. The other actions are exposed over IPC for scripts and
// future UI; systemd-logind/polkit handles their authorization.
pragma Singleton
import QtQuick
import Quickshell

Item {
    id: root
    width: 0
    height: 0

    function logout(): bool {
        // Clear the per-boot unlock marker before exiting Hyprland so that
        // tty1 autologin immediately engages the boot login lock screen again.
        var rt = String(Quickshell.env("XDG_RUNTIME_DIR") || "");
        if (rt !== "") {
            Quickshell.execDetached(["sh", "-c",
                "rm -f \"$1\" && exec hyprctl dispatch 'hl.dsp.exit()'",
                "_", rt + "/clarity-boot-unlocked"]);
        } else {
            Quickshell.execDetached(["hyprctl", "dispatch", "hl.dsp.exit()"]);
        }
        return true;
    }

    function reboot(): bool {
        Quickshell.execDetached(["systemctl", "reboot"]);
        return true;
    }

    function poweroff(): bool {
        Quickshell.execDetached(["systemctl", "poweroff"]);
        return true;
    }

    function suspend(): bool {
        LockState.lock();
        Quickshell.execDetached(["systemctl", "suspend"]);
        return true;
    }

    function actions(): string {
        return JSON.stringify(["lock", "logout", "reboot", "poweroff", "suspend"]);
    }
}
