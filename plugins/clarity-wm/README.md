# clarity-wm

Unified native C++23 Hyprland 0.57+ window-management plugin for Clarity Shell.

## Modules (`src/`)

- **`compat.hpp`**: Single Hyprland API compatibility & C++23 concept adapter layer. Upstream Hyprland refactors only touch this file.
- **`wm_core.cpp`**: Floating-first normalization, click-to-focus Z-order raising, strict workspace isolation, native in-place minimize (`CWindow::setHidden`), resizable geometry maximize (double-click/drag restore, edge resize auto-unmaximize, atomic Wayland `xdg_toplevel` & XWayland state sync).
- **`titlebar.cpp`**: Built-in native `IHyprWindowDecoration` titlebar (replaces external `hyprbars`) with macOS traffic lights (`×` / `–` / `□`), centered title text, double-click maximize/restore, titlebar drag, and live dark/light theme switching.
- **`snap.cpp`**: Edge/corner Aero Snap (`left`, `right`, `top`, `tl`, `tr`, `bl`, `br`) with live translucent `CRectPassElement` + `CBorderPassElement` preview overlay and drag-away restore.
- **`xwayland_drag.cpp`**: Safe `CFunctionHook` on `CXWM::handleClientMessage` implementing EWMH `_NET_WM_MOVERESIZE` titlebar drag and edge resize for XWayland apps (cleanly unhooked on unload).
- **`geom_memory.cpp`**: Atomic disk-backed per-class window geometry memory (`${XDG_STATE_HOME:-~/.local/state}/clarity/window-sizes.tsv`).
- **`ipc.cpp`**: Native `hyprctl clarity ...` Socket1 IPC, `clarity:*` dispatchers, `hl.plugin.clarity.*` Lua functions, and Socket2 `claritywm>>...` events.

## Build & Install

### Via `hyprpm` (tracks Hyprland updates automatically)

```bash
hyprpm add https://github.com/xthintain/clarity-shell
hyprpm enable clarity-wm
hyprpm update
```

### Local build & self-healing auto-rebuild

```bash
make -C plugins/clarity-wm all
install -Dm755 plugins/clarity-wm/clarity-wm.so ~/.local/lib/clarity-wm.so
```

`install.sh` copies the plugin sources to `~/.local/share/clarity-wm/src`, installs `~/.local/bin/clarity-wm-ensure.sh`, and enables automatic rebuild on Hyprland upgrades (`systemd --user` `clarity-wm-rebuild.path` on Fedora/universal, pacman `alpm` hook on Arch).

## IPC Reference

- `hyprctl clarity ping` — health check (`clarity-wm 0.4.0-alpha`)
- `hyprctl clarity status` — JSON status (`version`, `titlebar`, `snap`, `xwaylandDrag`, `theme`)
- `hyprctl clarity windows` — JSON window list with workspace, `minimized`, `maximized`, `active`, `floating`, `fullscreen`
- `hyprctl clarity minimize [addr|active]` / `unminimize <addr>` / `restore-last [wsId]`
- `hyprctl clarity minimize-ws <wsId> <addr1,addr2,...>` / `unminimize-ws <wsId> <addr1,addr2,...>`
- `hyprctl clarity maximize [addr|active]`
- `hyprctl clarity focus <addr>`
- `hyprctl clarity snap <left|right|top|tl|tr|bl|br|restore|enable|disable> [addr]`
- `hyprctl clarity theme [dark|light]`
- `hyprctl clarity titlebar <list|enable|disable|add <class>|remove <class>>`
- `hyprctl clarity geom <list|inspect [addr|active]|forget <class|*>>`
