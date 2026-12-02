# clarity-minimize

Hyprland 0.57.x receives `xdg_toplevel.set_minimized` (GTK and Electron apps send
it when their CSD minimize button is clicked — verified with `WAYLAND_DEBUG=1`)
but does not implement minimizing: the request is flagged and dropped.

This plugin hooks the `CXDGToplevelResource` constructor, replaces the
`set_minimized` callback and parks the window on `special:minimized` — the same
place Clarity's ⌘M, the dock menu's "Minimize All" and hyprbars' yellow button
put windows. The Clarity dock tracks that workspace and shows a restore chip, so
clicking the chip/dock icon brings the window back.

## Build

Requires the Hyprland headers and `hyprland.pc` matching the running
compositor. On Arch the `hyprland` package provides them; on Fedora install
`hyprland-devel` from the COPR used by `install.sh`.

    make

The repository's top-level `install.sh` does this automatically and installs
the result to `~/.local/lib/clarity-minimize.so`.

## Load

`~/.config/hypr/hyprland.lua` loads it at session start:

    hl.exec_cmd("hyprctl plugin load " .. home .. "/.local/lib/clarity-minimize.so")

Manually: `hyprctl plugin load ~/.local/lib/clarity-minimize.so`; unload with
`hyprctl plugin unload ~/.local/lib/clarity-minimize.so`.

hyprpm is intentionally not used for this plugin: it refuses to run under sudo, and the plugin lives outside the hyprpm cache. `hyprpm.toml` is kept so the
plugin can also be built as a local hyprpm repository if desired.

## After a Hyprland upgrade

The plugin embeds the API hash of the headers it was built against and refuses
to load on a mismatch (it logs a notification instead of crashing). Rebuild
with `make` in this directory after the upgrade, reinstall the `.so`, and
restart Hyprland (the autostart line loads the fresh file).

## Validation notes

* Firefox (GTK) and Chrome (Chromium) both send `set_minimized()` on their
  minimize button; Hyprland ignores it.
* The hook and the dispatch were smoke-tested first in a nested
  `Hyprland -c /tmp/...` instance (same version/commit) so a bad hook could not
  take down the real session.
