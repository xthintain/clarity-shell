# T002 Re-Audit Report — `clarity-updater`, Timer & `pages_updates.rs`

- **Model**: `Gemini Helium (High)`
- **STATUS**: `DONE`
- **CHANGED_FILES**: `none`

## Prior Items (`402faf2`)
- `T002-01`: `PARTIAL` (`scripts/clarity-updater:1755-1770,1827-1938` — see `NEW-T002-01`)
- `T002-02`: `FIXED` (`apps/clarity-settings/src/pages_updates.rs:17`)
- `T002-03`: `FIXED` (`apps/clarity-settings/src/pages_updates.rs:123-161,393-450,473-516`)
- `T002-04`: `FIXED` (`scripts/clarity-updater:76-108,1690-1752`)
- `T002-05`: `FIXED` (`scripts/clarity-updater:2346-2350,2422-2426,2563-2567`)
- `T002-06`: `FIXED` (`system/clarity-update-check.service:1-9`, `scripts/clarity-updater:110-121,1973-2004`)
- `T002-07`: `FIXED` (`scripts/clarity-updater:178-221,2601,2632,2677,2732,2796,2840`)
- `T002-08`: `PARTIAL` (`scripts/clarity-updater:1842-1879` — see `NEW-T002-03`)
- Round 1 `--quiet` JSON: `FIXED` (`scripts/clarity-updater:2677-2728`)

## New Findings
- **`NEW-T002-01` (`P2`)**: `scripts/clarity-updater:1755-1770` — `_parse_clarity_wm_status()` trusts benign stdout tokens even when `returncode != 0` (verified by Tier 1 + probe `rc=1, stdout="CLARITY_WM_STATUS=reloaded"`).
- **`NEW-T002-02` (`P3`)**: `scripts/clarity-updater:76-108` — misses `/libOpenGL`, `/gbm/`, `/libLLVM`, `/libfontconfig`, `/libfreetype`, `/libcairo`, `/libpango`, `/libharfbuzz`, and `/libicu` (for `Hyprland`).
- **`NEW-T002-03` (`P2`)**: `scripts/clarity-updater:1842-1848` — invokes `clarity-wm-ensure.sh` with no `--no-notify`, causing duplicate desktop + UI alerts on reload failure.
- **`NEW-T002-04` (`P3`)**: `scripts/clarity-updater:1817` — corrupt non-numeric `staleAlerts.<kind>.ts` raises `ValueError` after upgrade already succeeded, reporting `ok: false`.
- **`NEW-T002-05` (`P3`)**: `scripts/clarity-updater:110-121` — unanchored `errno` substring match (`"errno 1012"` / `"errno -20"` falsely treated as offline).

## Drift & Runtime
- Repo vs `~/.local/bin/clarity-updater` and `~/.config/systemd/user/clarity-update-check.{service,timer}`: zero diff.
- `~/.local/bin/clarity-settings` mtime (`00:33:21`) newer than `pages_updates.rs` (`00:30:09`).
- `clarity-update-check.service`: `StandardOutput=null`, no `network-online.target`; timer `active/enabled`.
- Live `/proc/66185/maps` (`quickshell`) and `/proc/1484/maps` (`Hyprland`): `0` stale `.so` matches, `0` false positives.
