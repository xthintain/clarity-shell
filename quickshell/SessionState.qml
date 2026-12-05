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
        // Hyprland 0.57 parses `hyprctl dispatch` as Lua when the compositor
        // uses a Lua config: the legacy word "exit" is an undefined variable.
        // The Lua dispatcher is hl.dsp.exit(); hyprctl wraps the argument in
        // hl.dispatch(...), so this is the exact form Hyprland's own default
        // config uses.
        Quickshell.execDetached(["hyprctl", "dispatch", "hl.dsp.exit()"]);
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
