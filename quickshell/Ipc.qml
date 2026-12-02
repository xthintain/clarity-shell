// Ipc.qml — Clarity Shell v4 IPC control plane.
// Exposes idempotent targets so Hyprland binds and scripts can drive panels:
//   qs -c clarity-shell ipc call <target> <fn>
// Targets: core / cc / tray / dnd / dock
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.Mpris
import Quickshell.Services.Pipewire
import "."

Item {
    id: ipcRoot

    // ---- core: liveness probe + reload --------------------------------
    IpcHandler {
        target: "core"

        function ping(): string {
            return "pong";
        }

        // Hard reload, as specified by the design tag: the whole QML tree is
        // rebuilt and retained state (PersistentProperties, keepOnReload) is
        // discarded. The gentler path lives in reloadSoft().
        function reload(): void {
            Quickshell.reload(true);
        }

        function reloadSoft(): void {
            Quickshell.reload(false);
        }

        // Kept as an alias so earlier scripts / docs keep working.
        function reloadHard(): void {
            Quickshell.reload(true);
        }

        function version(): string {
            return "clarity-v4-p0";
        }
    }

    // ---- appearance -----------------------------------------------------
    // qs -c clarity-shell ipc call theme set light|warm|dark
    IpcHandler {
        target: "theme"

        function set(name: string): string {
            var v = String(name || "").toLowerCase();
            if (Theme.palettes[v] === undefined)
                return "unknown:" + v;
            Theme.variant = v;
            return "theme:" + v;
        }

        function get(): string {
            return Theme.variant;
        }

        function next(): string {
            var order = ["dark", "light", "warm"];
            var i = order.indexOf(Theme.variant);
            var v = order[(i + 1) % order.length];
            Theme.variant = v;
            return "theme:" + v;
        }
    }

    // ---- settings --------------------------------------------------------
    IpcHandler {
        target: "settings"

        function toggle(): void {
            // toggleOnly keeps mutual exclusion: opening settings closes the
            // Control Center / network panel instead of stacking on top.
            ShellState.toggleOnly("settings");
        }

        function open(): void {
            ShellState.openOnly("settings");
        }

        function close(): void {
            ShellState.settingsOpen = false;
        }
    }

    // ---- finder (macOS-style file manager) -------------------------------
    IpcHandler {
        target: "finder"

        function toggle(): void {
            ShellState.finderOpen = !ShellState.finderOpen;
        }

        function open(): void {
            ShellState.finderOpen = true;
        }

        function close(): void {
            ShellState.finderOpen = false;
        }

        // qs ipc call finder cd /path/to/dir
        function cd(path: string): void {
            if (path !== "") {
                ShellState.finderPath = path;
                ShellState.finderOpen = true;
            }
        }
    }

    // ---- control center ------------------------------------------------
    IpcHandler {
        target: "cc"

        function toggle(): void {
            ShellState.controlCenterOpen = !ShellState.controlCenterOpen;
        }

        function open(): void {
            ShellState.controlCenterOpen = true;
        }

        function close(): void {
            ShellState.controlCenterOpen = false;
        }
    }

    // ---- system tray ----------------------------------------------------
    IpcHandler {
        target: "tray"

        function toggle(): void {
            ShellState.trayOpen = !ShellState.trayOpen;
        }

        function open(): void {
            ShellState.trayOpen = true;
        }

        function close(): void {
            ShellState.trayOpen = false;
        }

        function isOpen(): string {
            return ShellState.trayOpen ? "open" : "closed";
        }

        function count(): string {
            return String(TrayState.count);
        }

        function icons(): string {
            return TrayState.icons();
        }

        function inlineCount(): string {
            return String(TrayState.inlineItems.length);
        }

        function overflowCount(): string {
            return String(TrayState.overflowItems.length);
        }

        function state(): string {
            return TrayState.snapshot();
        }

        function activate(index: string): void {
            var i = parseInt(index, 10);
            if (isNaN(i) || i < 0 || i >= TrayState.count)
                return;
            TrayState.activate(TrayState.allItems[i]);
        }

        // ---- DBusMenu probes ---------------------------------------------
        function menuState(): string {
            return TrayMenuState.snapshot();
        }

        function menuProbe(index: string): string {
            var i = parseInt(index, 10);
            if (isNaN(i) || i < 0 || i >= TrayState.count)
                return JSON.stringify({ error: "bad index" });
            TrayMenuState.setProbe(TrayState.allItems[i]);
            return JSON.stringify({ probing: TrayMenuState.probeItem
                ? (TrayMenuState.probeItem.id || TrayMenuState.probeItem.title || "?") : "none" });
        }

        function menuEntries(): string {
            return TrayMenuState.entriesJson();
        }

        function menuOpen(index: string): void {
            var i = parseInt(index, 10);
            if (isNaN(i) || i < 0 || i >= TrayState.count)
                return;
            // Same code path a right click takes; the anchor position is the
            // dock's bottom-right so the popup lands in a plausible place.
            TrayMenuState.openMenu(TrayState.allItems[i], 1700, 1140);
        }

        function menuClose(): void {
            TrayMenuState.closeMenu();
        }

        // Drives TrayMenuState.trigger() on an entry matched by its label, so
        // the D-Bus `triggered` write-back can be proven without a pointer.
        function menuTriggerText(index: string, text: string): string {
            var i = parseInt(index, 10);
            if (isNaN(i) || i < 0 || i >= TrayState.count)
                return "bad-index";
            TrayMenuState.setProbe(TrayState.allItems[i]);
            var list = TrayMenuState.probeEntries;
            for (var k = 0; k < list.length; k++) {
                if ((list[k].text || "") === text) {
                    TrayMenuState.trigger(list[k]);
                    return "triggered:" + text;
                }
            }
            return "not-found:" + text + " (probe has " + list.length + " entries)";
        }

        function hasMenuCount(): string {
            var n = 0;
            for (var i = 0; i < TrayState.count; i++)
                if (TrayState.allItems[i].hasMenu)
                    n++;
            return String(n);
        }
    }

    // ---- clipboard history ----------------------------------------------
    IpcHandler {
        target: "clipboard"

        function toggle(): void {
            if (ShellState.clipboardOpen) {
                ShellState.clipboardOpen = false;
            } else {
                ClipboardState.refresh();
                ShellState.clipboardOpen = true;
            }
        }

        function open(): void {
            ClipboardState.refresh();
            ShellState.clipboardOpen = true;
        }

        function close(): void {
            ShellState.clipboardOpen = false;
        }

        function isOpen(): string {
            return ShellState.clipboardOpen ? "open" : "closed";
        }

        function count(): string {
            return String(ClipboardState.count);
        }

        function filteredCount(): string {
            return String(ClipboardState.filteredCount);
        }

        function state(): string {
            return ClipboardState.snapshot();
        }

        function filter(text: string): string {
            ClipboardState.setQuery(text);
            return String(ClipboardState.filteredCount);
        }

        function copy(index: string): string {
            var i = parseInt(index, 10);
            return ClipboardState.copy(isNaN(i) ? 0 : i) ? "copied" : "bad-index";
        }

        // Copies the currently highlighted row (what Return does in the panel).
        function copySelected(): string {
            return ClipboardState.copy(ClipboardState.selectedIndex) ? "copied" : "bad-index";
        }

        function select(index: string): string {
            var i = parseInt(index, 10);
            return String(ClipboardState.selectIndex(isNaN(i) ? 0 : i));
        }

        function move(delta: string): string {
            var d = parseInt(delta, 10);
            return String(ClipboardState.moveSelection(isNaN(d) ? 1 : d));
        }

        function remove(index: string): string {
            var i = parseInt(index, 10);
            return ClipboardState.remove(isNaN(i) ? 0 : i) ? "removed" : "bad-index";
        }

        function wipe(): void {
            ClipboardState.wipe();
        }

        function refresh(): void {
            ClipboardState.refresh();
        }
    }

    // ---- screenshot overlay ---------------------------------------------
    IpcHandler {
        target: "screenshot"

        function start(): void {
            ScreenshotState.start();
        }

        function cancel(): void {
            ScreenshotState.cancel();
        }

        function state(): string {
            return ScreenshotState.snapshot();
        }

        function select(x: string, y: string, w: string, h: string): string {
            ScreenshotState.setSelection(parseFloat(x), parseFloat(y),
                                         parseFloat(w), parseFloat(h));
            return ScreenshotState.snapshot();
        }

        function confirm(mode: string): string {
            ScreenshotState.confirm(mode === "save" ? "save" : "copy");
            return "confirm:" + mode;
        }
    }

    // ---- launcher --------------------------------------------------------
    IpcHandler {
        target: "launcher"

        function toggle(): void {
            ShellState.launcherOpen = !ShellState.launcherOpen;
        }

        function open(): void {
            ShellState.launcherOpen = true;
        }

        function close(): void {
            ShellState.launcherOpen = false;
        }

        function isOpen(): string {
            return ShellState.launcherOpen ? "open" : "closed";
        }

        function count(): string {
            return String(LauncherState.count);
        }

        function state(): string {
            return LauncherState.snapshot();
        }

        function query(text: string): string {
            LauncherState.setQuery(text);
            return String(LauncherState.filteredCount);
        }

        function move(delta: string): string {
            var d = parseInt(delta, 10);
            LauncherState.moveSelection(isNaN(d) ? 1 : d);
            return String(LauncherState.selectedIndex);
        }

        function activate(index: string): string {
            var i = parseInt(index, 10);
            return LauncherState.activate(isNaN(i) ? undefined : i) ? "launched" : "failed";
        }

        function run(): string {
            return LauncherState.runCommand() ? "ran" : "empty";
        }
    }

    // ---- window switcher ------------------------------------------------
    IpcHandler {
        target: "switcher"

        function open(): string {
            return SwitcherState.openSwitcher() ? "open" : "no-windows";
        }

        function close(): void {
            SwitcherState.closeSwitcher();
        }

        function isOpen(): string {
            return SwitcherState.open ? "open" : "closed";
        }

        function count(): string {
            return String(SwitcherState.count);
        }

        function state(): string {
            return SwitcherState.snapshot();
        }

        function move(delta: string): string {
            var d = parseInt(delta, 10);
            SwitcherState.moveSelection(isNaN(d) ? 1 : d);
            return String(SwitcherState.selectedIndex);
        }

        function activate(index: string): string {
            var i = parseInt(index, 10);
            return SwitcherState.activate(isNaN(i) ? undefined : i) ? "activated" : "failed";
        }

        // Held-SUPER+Tab cycling: first press opens, later presses advance.
        function next(): string {
            if (!SwitcherState.open)
                SwitcherState.openSwitcher();
            else
                SwitcherState.moveSelection(1);
            return SwitcherState.open ? String(SwitcherState.selectedIndex) : "no-windows";
        }

        function prev(): string {
            if (!SwitcherState.open)
                SwitcherState.openSwitcher();
            else
                SwitcherState.moveSelection(-1);
            return SwitcherState.open ? String(SwitcherState.selectedIndex) : "no-windows";
        }
    }

    // ---- do-not-disturb -------------------------------------------------
    IpcHandler {
        target: "dnd"

        function toggle(): void {
            ShellState.dndEnabled = !ShellState.dndEnabled;
        }

        function on(): void {
            ShellState.dndEnabled = true;
        }

        function off(): void {
            ShellState.dndEnabled = false;
        }

        function status(): string {
            return ShellState.dndEnabled ? "on" : "off";
        }
    }

    // ---- notifications --------------------------------------------------
    IpcHandler {
        target: "notif"

        function count(): string {
            return String(NotificationStore.count());
        }

        // Number of queued toasts folded behind the "+N more" chip.
        function overflow(): string {
            return String(NotificationStore.overflowCount);
        }

        function state(): string {
            return JSON.stringify({
                queued: NotificationStore.toasts.length,
                visible: NotificationStore.visibleToasts.length,
                overflow: NotificationStore.overflowCount,
                history: NotificationStore.history.length,
                unread: NotificationStore.unreadCount
            });
        }

        function clear(): void {
            NotificationStore.clear();
        }

        function dismissLast(): void {
            NotificationStore.dismissLast();
        }

        function historySize(): string {
            return String(NotificationStore.history.length);
        }

        function clearHistory(): void {
            NotificationStore.clearHistory();
        }

        function unread(): string {
            return String(NotificationStore.unreadCount);
        }

        function markRead(): void {
            NotificationStore.markRead();
        }

        function reply(key: string, text: string): string {
            return NotificationStore.replyTo(key, text) ? "ok" : "no-live-target";
        }

        function dismissEntry(key: string): void {
            NotificationStore.dismissEntry(key);
        }

        function groups(): string {
            return String(NotificationStore.groups().length);
        }
    }

    // ---- notification history center ------------------------------------
    IpcHandler {
        target: "nc"

        function toggle(): void {
            ShellState.notificationCenterOpen = !ShellState.notificationCenterOpen;
        }

        function open(): void {
            ShellState.notificationCenterOpen = true;
        }

        function close(): void {
            ShellState.notificationCenterOpen = false;
        }

        function isOpen(): string {
            return ShellState.notificationCenterOpen ? "open" : "closed";
        }

        // Used by the lock screen (P6): while locked, notifications are
        // recorded and counted but never toasted.
        function lock(): void {
            ShellState.locked = true;
        }

        function unlock(): void {
            ShellState.locked = false;
            NotificationStore.markRead();
        }

        function lockState(): string {
            return ShellState.locked ? "locked" : "unlocked";
        }
    }

    // ---- OSD: hardware-key feedback -------------------------------------
    // One shared Process: it performs the value change AND reads the new value
    // back in a single shell invocation, so the OSD never shows a stale number.
    Item {
        id: osdRunner
        visible: false
        width: 0
        height: 0

        property string pendingKind: ""

        Process {
            id: osdProc
            stdout: StdioCollector { id: osdOut }
            stderr: StdioCollector { id: osdErr }

            onExited: function (code) {
                osdRunner.finish(osdOut.text);
            }
        }

        function run(kind, shellCmd) {
            osdRunner.pendingKind = kind;
            osdProc.exec(["sh", "-c", shellCmd]);
        }

        function finish(text) {
            var kind = osdRunner.pendingKind;
            var t = String(text === undefined || text === null ? "" : text).trim();

            if (kind === "brightness") {
                // brightnessctl -m info -> intel_backlight,backlight,15360,100%,15360
                var parts = t.split(",");
                var pct = 0;
                for (var i = 0; i < parts.length; i++) {
                    if (parts[i].indexOf("%") >= 0) {
                        pct = parseInt(parts[i], 10);
                        break;
                    }
                }
                if (isNaN(pct))
                    pct = 0;
                OsdState.show("brightness", pct / 100.0, "Brightness", false);
                return;
            }

            var m = /Volume:\s*([0-9.]+)/.exec(t);
            var v = m ? parseFloat(m[1]) : 0;
            if (isNaN(v))
                v = 0;
            var muted = t.indexOf("[MUTED]") >= 0;

            if (kind === "mic")
                OsdState.show("mic", v, muted ? "Microphone muted" : "Microphone", muted);
            else
                OsdState.show("volume", v, muted ? "Volume muted" : "Volume", muted);
        }
    }

    IpcHandler {
        target: "osd"

        // Liveness probe. Every target answers `ping` so scripts and binds can
        // check the shell without side effects.
        function ping(): string {
            return "pong";
        }

        function volumeUp(): void {
            osdRunner.run("volume",
                "wpctl set-mute @DEFAULT_AUDIO_SINK@ 0; "
                + "wpctl set-volume -l 1.0 @DEFAULT_AUDIO_SINK@ 5%+; "
                + "wpctl get-volume @DEFAULT_AUDIO_SINK@");
        }

        function volumeDown(): void {
            osdRunner.run("volume",
                "wpctl set-volume @DEFAULT_AUDIO_SINK@ 5%-; "
                + "wpctl get-volume @DEFAULT_AUDIO_SINK@");
        }

        function mute(): void {
            osdRunner.run("volume",
                "wpctl set-mute @DEFAULT_AUDIO_SINK@ toggle; "
                + "wpctl get-volume @DEFAULT_AUDIO_SINK@");
        }

        function micMute(): void {
            osdRunner.run("mic",
                "wpctl set-mute @DEFAULT_AUDIO_SOURCE@ toggle; "
                + "wpctl get-volume @DEFAULT_AUDIO_SOURCE@");
        }

        function brightnessUp(): void {
            osdRunner.run("brightness",
                "brightnessctl set 5%+ >/dev/null 2>&1; brightnessctl -m info");
        }

        function brightnessDown(): void {
            osdRunner.run("brightness",
                "brightnessctl set 5%- >/dev/null 2>&1; brightnessctl -m info");
        }

        function state(): string {
            return JSON.stringify({
                kind: OsdState.kind,
                value: OsdState.value,
                muted: OsdState.muted,
                visible: OsdState.shown
            });
        }

        function hide(): void {
            OsdState.hide();
        }
    }

    // ---- power: battery / profile / brightness ---------------------------
    IpcHandler {
        target: "power"

        function state(): string {
            return PowerState.snapshot();
        }

        function profile(): string {
            return PowerState.profileName();
        }

        function setProfile(name: string): void {
            PowerBus.setProfile(name);
        }

        function cycleProfile(): void {
            PowerBus.cycleProfile();
        }

        function brightness(): string {
            return String(Math.round(PowerState.brightness * 100));
        }

        function setBrightness(v: string): void {
            PowerBus.setBrightness(parseFloat(v));
        }

        function lastOutput(): string {
            return PowerBus.lastOutput;
        }

        function toggle(): void {
            ShellState.powerOpen = !ShellState.powerOpen;
        }

        function open(): void {
            ShellState.powerOpen = true;
        }

        function close(): void {
            ShellState.powerOpen = false;
        }

        function isOpen(): string {
            return ShellState.powerOpen ? "open" : "closed";
        }
    }

    // ---- session: logout / power actions ---------------------------------
    IpcHandler {
        target: "session"

        function actions(): string {
            return SessionState.actions();
        }

        function logout(): void {
            ShellState.closeAll();
            SessionState.logout();
        }

        function reboot(): void {
            ShellState.closeAll();
            SessionState.reboot();
        }

        function poweroff(): void {
            ShellState.closeAll();
            SessionState.poweroff();
        }

        function suspend(): void {
            ShellState.closeAll();
            SessionState.suspend();
        }

        function lock(): void {
            ShellState.closeAll();
            LockState.lock();
        }
    }

    // ---- network + bluetooth ---------------------------------------------
    IpcHandler {
        target: "net"

        function state(): string {
            return NetState.snapshot();
        }

        function wifiStatus(): string {
            if (!NetState.hasWifi)
                return "noadapter";
            return NetState.wifiEnabled ? "on" : "off";
        }

        function wifiOn(): void {
            NetBus.wifiOn();
        }

        function wifiOff(): void {
            NetBus.wifiOff();
        }

        function networks(): string {
            return String(NetState.networks().length);
        }

        function wifiScan(on: string): void {
            NetBus.wifiScan(on === "on" || on === "true" || on === "1");
        }

        function ssid(): string {
            return NetState.currentSsid();
        }

        function connect(name: string): void {
            NetBus.connect(name);
        }

        function connectPsk(name: string, psk: string): void {
            NetBus.connectPsk(name, psk);
        }

        function connectHidden(ssid: string, psk: string): void {
            NetBus.connectHidden(ssid, psk);
        }

        function disconnectWifi(): void {
            NetBus.disconnectWifi();
        }

        // Alias matching the design tag's wording (`net disconnect`).
        function disconnect(): void {
            NetBus.disconnectWifi();
        }

        function btStatus(): string {
            if (!NetState.hasBt)
                return "noadapter";
            return NetState.btEnabled ? "on" : "off";
        }

        function btPower(on: string): void {
            NetBus.btPower(on === "on" || on === "true" || on === "1");
        }

        function btScan(on: string): void {
            NetBus.btScan(on === "on" || on === "true" || on === "1");
        }

        function btDevices(): string {
            return String(NetState.btDevices().length);
        }

        function forget(name: string): void {
            NetBus.forget(name);
        }

        function btConnect(mac: string): void {
            NetBus.btConnect(mac);
        }

        function btPair(mac: string): void {
            NetBus.btPair(mac);
        }

        function btPairAndConnect(mac: string): void {
            NetBus.btPairAndConnect(mac);
        }

        function btDisconnect(mac: string): void {
            NetBus.btDisconnect(mac);
        }

        function lastOutput(): string {
            return NetBus.lastOutput;
        }

        function toggle(): void {
            ShellState.networkOpen = !ShellState.networkOpen;
        }

        function open(): void {
            ShellState.networkOpen = true;
        }

        function close(): void {
            ShellState.networkOpen = false;
        }

        function isOpen(): string {
            return ShellState.networkOpen ? "open" : "closed";
        }
    }

    // ---- audio panel (PipeWire) -----------------------------------------
    IpcHandler {
        target: "audio"

        function state(): string {
            return AudioState.snapshot();
        }


        function volumeUp(): void {
            osdRunner.run("volume",
                "wpctl set-mute @DEFAULT_AUDIO_SINK@ 0; "
                + "wpctl set-volume -l 1.0 @DEFAULT_AUDIO_SINK@ 5%+; "
                + "wpctl get-volume @DEFAULT_AUDIO_SINK@");
        }

        function volumeDown(): void {
            osdRunner.run("volume",
                "wpctl set-volume @DEFAULT_AUDIO_SINK@ 5%-; "
                + "wpctl get-volume @DEFAULT_AUDIO_SINK@");
        }

        function mute(): void {
            AudioBus.toggleSinkMute();
        }

        function micMute(): void {
            AudioBus.toggleSourceMute();
        }

        function setVolume(v: string): void {
            AudioBus.setSinkVolume(parseFloat(v));
        }

        function setStreamVolume(id: string, v: string): void {
            AudioBus.setStreamVolume(parseInt(id, 10), parseFloat(v));
        }

        function setDefaultSink(id: string): void {
            AudioBus.setDefaultSink(parseInt(id, 10));
        }

        function streams(): string {
            return String(AudioState.streams().length);
        }

        function sinks(): string {
            return String(AudioState.sinks().length);
        }

        function toggle(): void {
            ShellState.audioOpen = !ShellState.audioOpen;
        }

        function open(): void {
            ShellState.audioOpen = true;
        }

        function close(): void {
            ShellState.audioOpen = false;
        }

        function isOpen(): string {
            return ShellState.audioOpen ? "open" : "closed";
        }
    }

    // ---- media transport (MPRIS) ----------------------------------------
    IpcHandler {
        target: "media"

        function players(): string {
            var list = Mpris.players.values;
            return String(list ? list.length : 0);
        }

        function status(): string {
            var list = Mpris.players.values;
            if (!list || list.length === 0)
                return "none";
            for (var i = 0; i < list.length; i++) {
                if (list[i] && list[i].isPlaying)
                    return list[i].identity + ":playing";
            }
            return list[0].identity + ":" + (list[0].isPlaying ? "playing" : "paused");
        }

        function toggle(): void {
            var list = Mpris.players.values;
            if (!list)
                return;
            for (var i = 0; i < list.length; i++) {
                if (list[i] && list[i].isPlaying) {
                    list[i].togglePlaying();
                    return;
                }
            }
            if (list.length > 0 && list[0].canTogglePlaying)
                list[0].togglePlaying();
        }

        // Same selection order as panels/MediaCard.qml: the playing player
        // first, then the first controllable one, then list[0]. Picking list[0]
        // blindly would drive a different player than the card displays when
        // several MPRIS clients exist.
        function _activePlayer() {
            var list = Mpris.players.values;
            if (!list || list.length === 0)
                return null;
            for (var i = 0; i < list.length; i++) {
                if (list[i] && list[i].isPlaying)
                    return list[i];
            }
            for (var j = 0; j < list.length; j++) {
                if (list[j] && list[j].canControl)
                    return list[j];
            }
            return list[0];
        }

        function next(): string {
            var p = _activePlayer();
            if (!p || !p.canGoNext)
                return "unavailable";
            p.next();
            return "ok";
        }

        function previous(): string {
            var p = _activePlayer();
            if (!p || !p.canGoPrevious)
                return "unavailable";
            p.previous();
            return "ok";
        }
    }

    // ---- session lock ----------------------------------------------------
    IpcHandler {
        target: "lock"

        function lock(): void {
            LockState.lock();
        }

        function unlock(): void {
            LockState.unlock();
        }

        function status(): string {
            return LockState.locked ? "locked" : "unlocked";
        }

        function state(): string {
            return LockState.snapshot();
        }

        function submit(password: string): string {
            LockState.password = password;
            return LockState.submit() ? "submitted" : "rejected";
        }

        function reset(): void {
            LockState.reset();
        }

        function pamConfig(name: string, dir: string): string {
            return LockState.setPamService(name, dir);
        }
    }

    // ---- idle policy -----------------------------------------------------
    IpcHandler {
        target: "idle"

        function state(): string {
            return IdleState.snapshot();
        }

        function enable(): void {
            IdleState.enabled = true;
        }

        function disable(): void {
            IdleState.enabled = false;
        }

        function configure(dim: string, lock: string, dpms: string, suspend: string): string {
            return IdleState.configure(parseFloat(dim), parseFloat(lock), parseFloat(dpms), parseFloat(suspend));
        }

        function stage(name: string, on: string): string {
            return IdleState.setStageEnabled(name, on === "true" || on === "1") ? "ok" : "unknown-stage";
        }

        function wake(): void {
            IdleState.wake();
        }

        function suspendOnAc(on: string): string {
            return IdleState.setSuspendOnAc(on === "true" || on === "1") ? "on" : "off";
        }
    }

    // ---- dock running indicators / preview -------------------------------
    IpcHandler {
        target: "dock"

        function state(): string {
            return DockState.snapshot();
        }

        function running(name: string): string {
            var app = DockState.appByName(name);
            return DockState.isRunning(app) ? "running" : "not-running";
        }

        function windows(name: string): string {
            var app = DockState.appByName(name);
            return String(DockState.windowsFor(app).length);
        }

        function dynamicState(): string {
            var names = [];
            for (var i = 0; i < DockState.unpinnedRunningApps.length; i++)
                names.push(DockState.unpinnedRunningApps[i].name + "/" + DockState.unpinnedRunningApps[i].appId);
            return JSON.stringify({
                dynamic: names,
                minimized: DockState.minimizedClients,
                lastRestoreCmd: DockState.lastRestoreCmd,
                pinnedMin: DockState.minimizedFor(DockState.pinnedApps[0]) !== null
            });
        }

        function windowsState(name: string): string {
            var app = DockState.appByName(name);
            var w = DockState.windowsFor(app);
            var out = [];
            for (var i = 0; i < w.length; i++) {
                out.push({
                    appId: w[i].appId || "",
                    title: w[i].title || "",
                    minimized: !!w[i].minimized,
                    activated: !!w[i].activated
                });
            }
            return JSON.stringify(out);
        }

        function preview(name: string): string {
            var app = DockState.appByName(name);
            var w = DockState.windowsFor(app);
            if (w.length === 0)
                return "no-windows";
            DockState.requestPreview(name, 960);
            return String(w.length);
        }

        function clearPreview(): void {
            DockState.clearPreview();
        }

        function activate(name: string): string {
            var app = DockState.appByName(name);
            if (!app)
                return "unknown-app";
            return DockState.activateApp(app) ? "activated" : "no-windows";
        }

        function openMenu(name: string, x: string, y: string): string {
            var px = parseFloat(x);
            var py = parseFloat(y);
            if (isNaN(px)) px = 960;
            if (isNaN(py)) py = 1160;
            return DockState.openMenu(name, px, py) ? "open" : "unknown-app";
        }

        function closeMenu(): void {
            DockState.closeMenu();
        }

        function menuItems(name: string): string {
            return JSON.stringify(DockState.menuItems(name));
        }

        function menuAction(key: string): string {
            return DockState.runMenuAction(key) ? "ok" : "failed";
        }

        function minimize(name: string): string {
            var app = DockState.appByName(name);
            if (!app)
                return "unknown-app";
            return DockState.minimizeAll(app) ? "minimized" : "failed";
        }

        function quit(name: string): string {
            var app = DockState.appByName(name);
            if (!app)
                return "unknown-app";
            return DockState.quitApp(app) ? "quitting" : "failed";
        }

        function bounce(name: string): string {
            DockState.bounce(name);
            return "bouncing";
        }

        function bounceClass(cls: string): string {
            return DockState.bounceForClass(cls) ? "bouncing" : "unknown-class";
        }
    }
}
