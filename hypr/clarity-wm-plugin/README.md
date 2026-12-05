# clarity-wm

Native Hyprland 0.57+ C++ plugin for Clarity Shell.

## What it provides

1. **In-place minimize (`CWindow::setHidden`)**:
   Minimizing a window (via CSD `-`, `⌘M`, or Dock click) hides it in place on its
   original workspace instead of moving it to `special:minimized`. Workspaces stay
   strictly isolated with zero cross-workspace leaks.
2. **Resizable geometry maximize**:
   Intercepts CSD `□` (`requestsMaximize`) and `⌃⌘F` (`clarity:maximize`) without
   entering Hyprland's geometry-locked `FSMODE_MAXIMIZED`. Maximized windows fill
   the monitor workarea above the Dock while remaining freely resizable by any
   border/corner and automatically restoring when dragged from the titlebar.
3. **Native IPC & events**:
   Registers `hyprctl clarity ...` (`windows`, `minimize`, `unminimize`,
   `minimize-ws`, `unminimize-ws`, `restore-last`, `maximize`, `focus`, `ping`),
   dispatchers (`clarity:minimize`, `clarity:unminimize`, `clarity:restore-last`,
   `clarity:maximize`), and Socket2 `claritywm>>...` events for Quickshell.

## Build & install

```bash
make -C hypr/clarity-wm-plugin clean all
install -Dm755 hypr/clarity-wm-plugin/clarity-wm.so ~/.local/lib/clarity-wm.so
```

Rebuild after any Hyprland upgrade (the plugin verifies the Hyprland ABI hash
at load time).
