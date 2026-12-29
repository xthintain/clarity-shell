# T001 Re-Audit Report — `clarity-wm-ensure.sh`, Hooks & `install.sh`

- **Model**: `Gemini Helium (High)`
- **STATUS**: `DONE`
- **CHANGED_FILES**: `none`

## Prior Items (`402faf2`)
- `T001-01`: `FIXED` (`scripts/clarity-wm-ensure.sh:400-409,498-514`)
- `T001-02`: `FIXED` (`scripts/clarity-wm-ensure.sh:376-386,396-526`)
- `T001-03`: `FIXED` (`scripts/clarity-wm-ensure.sh:38-39,259,280-289,329-371,457-514`)
- `T001-04`: `PARTIAL` (`system/clarity-wm-rebuild.hook:11`, `scripts/clarity-wm-ensure.sh:44-50,310-318,452` — see `NEW-T001-3`, `NEW-T001-4`)
- `T001-05`: `FIXED` (`scripts/clarity-wm-ensure.sh:179-214`, `system/clarity-wm-rebuild.path:5-19`)
- `T001-06`: `PARTIAL` (`scripts/clarity-wm-ensure.sh:108-121` — idle `packagekitd` stalls 180s, see `NEW-T001-2`)
- `T001-07`: `FIXED` (`scripts/clarity-wm-ensure.sh:80-86,399,500-525`)
- `T001-08`: `FIXED` (`install.sh:2252-2300`)
- `T002-08`: `FIXED` (`install.sh:1413-1425`)
- `T001-09`: `PARTIAL` (`scripts/clarity-wm-ensure.sh:102-106,234-240,254-258` — `RETURN` trap skips `SIGTERM`, see `NEW-T001-5`)
- `T001-10`: `FIXED` (`system/clarity-wm-rebuild.service:6`, `scripts/clarity-wm-ensure.sh:420-421`)

## New Findings
- **`NEW-T001-1` (`P1`)**: `scripts/clarity-wm-ensure.sh:172-177` — `running_hypr_id()` exits `1` under `set -euo pipefail` when `hyprctl version -j` returns empty output, aborting with zero `CLARITY_WM_STATUS=`. Confirmed by Tier 1 (`sed -n '168,179p'`) and bash repro (`exact_running_hypr_id_rc=1`).
- **`NEW-T001-2` (`P2`)**: `scripts/clarity-wm-ensure.sh:110,123-140` — `pkg_manager_busy()` matches idle `packagekitd` (idles ~305s), stalling `wait_for_pkg_manager()` for 180s.
- **`NEW-T001-3` (`P2`)**: `scripts/clarity-wm-ensure.sh:310-318,476-478` — `loaded_sha_differs()` fails open when `clarity-wm.loaded.sha256` is missing (`missing_rc=1`), allowing `write_loaded_sha` to mask an un-reloaded build.
- **`NEW-T001-4` (`P2`)**: `system/clarity-wm-rebuild.hook:11` — inherits root's `XDG_RUNTIME_DIR=/run/user/0` when user `/run/user/$uid` is absent; hardcodes `/home/$u`.
- **`NEW-T001-5` (`P3`)**: `scripts/clarity-wm-ensure.sh:102-106,234` — `$build_dir` leaks on `SIGTERM` (`RETURN` trap doesn't run).
- **`NEW-T001-6` (`P3`)**: `scripts/clarity-wm-ensure.sh:365-370,494-496,510-514,521` — rollback copies failing `$SO_PATH` on `loaded_sha_differs` path; failure alert wording ignores successful rollback; takeover notify skipped on `loaded_sha_differs`.
- **`NEW-T001-7` (`P3`)**: `scripts/clarity-wm-ensure.sh:377` — fd `9` leaks into child processes.
- **`NEW-T001-8` (`P3`)**: `scripts/clarity-wm-ensure.sh:102-106` — `cleanup_on_exit()` removes `.pending` but not `.state.tsv` if both load and rollback fail (bounded by `<60s` expiry).

## Drift & Runtime
- Repo vs `~/.local/bin/clarity-wm-ensure.sh` and `~/.config/systemd/user/clarity-wm-rebuild.{path,service}`: zero diff.
- `clarity-wm-rebuild.path`: `active/waiting/enabled`, 14 watch paths. `clarity-wm-rebuild.service`: `TimeoutStartUSec=5min`.
- `~/.local/lib/clarity-wm.so` SHA256 matches `~/.local/state/clarity/clarity-wm.loaded.sha256` (`a36d0009...`).
