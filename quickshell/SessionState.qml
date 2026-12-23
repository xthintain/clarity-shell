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
        // Stop the Clarity graphical systemd session target so session-bound
        // autostart services exit cleanly, clear the per-boot unlock marker,
        // and exit Hyprland so tty1 autologin re-engages the boot lock screen.
        var rt = String(Quickshell.env("XDG_RUNTIME_DIR") || "");
        if (rt !== "") {
            Quickshell.execDetached(["sh", "-c",
                "systemctl --user stop clarity-session.target >/dev/null 2>&1 || true; "
                + "rm -f \"$1\" \"$2\" && exec hyprctl dispatch 'hl.dsp.exit()'",
                "_", rt + "/clarity-boot-unlocked", rt + "/clarity-session-locked"]);
        } else {
            Quickshell.execDetached(["sh", "-c",
                "systemctl --user stop clarity-session.target >/dev/null 2>&1 || true; "
                + "exec hyprctl dispatch 'hl.dsp.exit()'"]);
        }
        return true;
    }

    function _powerAction(verb) {
        Quickshell.execDetached(["sh", "-c",
            "if command -v loginctl >/dev/null 2>&1; then exec loginctl \"$1\"; else exec systemctl \"$1\"; fi",
            "_", String(verb)]);
    }

    function reboot(): bool {
        root._powerAction("reboot");
        return true;
    }

    function poweroff(): bool {
        root._powerAction("poweroff");
        return true;
    }

    function suspend(): bool {
        LockState.lock();
        root._powerAction("suspend");
        return true;
    }

    function actions(): string {
        return JSON.stringify(["lock", "logout", "reboot", "poweroff", "suspend"]);
    }
}
