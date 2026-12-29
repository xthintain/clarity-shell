# T003 Re-Audit Report — `clarity-wm` Hot-Reload & `hyprland.lua`

- **Model**: `Gemini Helium (High)`
- **STATUS**: `DONE`
- **CHANGED_FILES**: `none`

## Prior Items (`402faf2`)
- `T003-F01`: `FIXED` (`plugins/clarity-wm/src/main.cpp:161-332,360-367,520-539,591,597-602`)
- `T003-F02`: `FIXED` (`plugins/clarity-wm/src/main.cpp:47-54,189-203,302-320,524-539`)
- `T003-F03`: `FIXED` (`plugins/clarity-wm/src/main.cpp:179-186,283-301,360-367`)
- `T003-F04`: `PARTIAL` (`hypr/hyprland.lua:556-643`, `plugins/clarity-wm/src/ipc.cpp:285-318` — see `NEW-T003-1`)
- `T003-F05`: `FIXED` (`plugins/clarity-wm/src/main.cpp:496-507,545-550`)
- `T003-F06`: `FIXED` (`plugins/clarity-wm/src/main.cpp:575-613`, `titlebar.cpp:350-363`)
- `T003-F07`: `FIXED` (`hypr/hyprland.lua:62-80`)
- `T003-F08`: `FIXED` (`plugins/clarity-wm/src/main.cpp:513,555-561`, `wm_core.cpp:465-471`)
- `T003-F09`: `FIXED` (`plugins/clarity-wm/src/main.cpp:344-351,563`)

## New Findings
- **`NEW-T003-1` (`P2`)**: `hypr/hyprland.lua:562-568` & `plugins/clarity-wm/src/ipc.cpp:285-318` — `hl.plugin.clarity.minimize` returns 0 Lua values, so `pcall` always yields `true` and bounces Dock icon on noop.
- **`NEW-T003-2` (`P3`)**: `plugins/clarity-wm/src/main.cpp:89-99,221-228` — minor TOCTOU between `lstat()` and `open()`/`fstat()` + missing `(st_mode & 0022) == 0` check on snapshot.
- **`NEW-T003-3` (`P3`)**: `plugins/clarity-wm/src/main.cpp:192-194,309-312` — `std::format` vs `std::stod` locale mismatch under comma-decimal `LC_NUMERIC` (host is `en_US.UTF-8`).
- **`NEW-T003-4` (`P3`)**: `plugins/clarity-wm/src/main.cpp:356,434-441,496-507` — mid-drag reload resets `dragTrackWindow`/`dragStartPos`, adding an extra 8px threshold before unmaximizing.
- **`NEW-T003-5` (`P3`)**: `hypr/hyprland.lua:69-78` — log trim failure may leave `.tmp`; `read -r` drops trailing line without `\n`.

## Drift & Runtime
- `hypr/hyprland.lua` vs `~/.config/hypr/hyprland.lua`: zero diff; `luac -p` exit `0`.
- Live `~/.local/lib/clarity-wm.so` newer than source, contains all `402faf2` symbols/strings, `0` `STB_GNU_UNIQUE`, no `NODELETE`, SHA matches `clarity-wm.loaded.sha256`.
- Live `hyprctl clarity status`: `{"version":"0.4.0-alpha","titlebar":true,"snap":true,"xwaylandDrag":true,"theme":"warm"}`, `configerrors` empty.
