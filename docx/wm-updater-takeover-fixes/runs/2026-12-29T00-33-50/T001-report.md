# T001 Report — Ensure Script, Systemd/Pacman Hooks & `install.sh`

- **Model**: `Gemini Helium (High)`
- **STATUS**: `DONE`
- **CHANGED_FILES**:
  - `scripts/clarity-wm-ensure.sh`
  - `system/clarity-wm-rebuild.path`
  - `system/clarity-wm-rebuild.service`
  - `system/clarity-wm-rebuild.hook`
  - `install.sh`

## Summary
- Implemented `CLARITY_WM_STATUS=` contract (`reloaded`, `up-to-date`, `relogin-required`, `skipped`, `lock-timeout` exit `75`, `failed` exit `1`) and per-UID fallback paths for lock, reload marker, and loaded sha256 (`scripts/clarity-wm-ensure.sh:41-70`).
- Unified `flock -w 60 9` across build + unload + install + load + retry + rollback; exited immediately on `BUILD_RC != 0`.
- Staged `.so` build to `$SO_STAGED` with `RETURN` cleanup trap, verified `unload` via `plugin list`, backed up `$SO_PATH.bak` with automatic rollback on load failure, deduplicated critical notifications via `ALERT_SENT`, and tracked `RETRY_REBUILT`.
- Expanded `pkg_manager_busy()` (`packagekitd|rpm-ostree|zypper`, python-wrapped `dnf`, `/var/lib/pacman/db.lck`) and `current_hypr_stamp()` (companion `pkg-config --modversion` + `PluginAPI.hpp` `mtime:size`).
- Updated `clarity-wm-rebuild.path` (companion `.pc` watches), `clarity-wm-rebuild.service` (`TimeoutStartSec=300`), `clarity-wm-rebuild.hook` (`XDG_RUNTIME_DIR` passed, `--force` dropped), and `install.sh` (`import-environment` before timer enable; `ensure_wm_plugin_loaded()` checks `clarity ping` and delegates `--reload`).

## Verification
- `bash -n scripts/clarity-wm-ensure.sh install.sh` -> exit `0`
- Isolated `/tmp` mock-shim suite -> `ALL_12_TESTS_PASSED` (+ stamp fields verified)
- Live Tier 1 verification: `CLARITY_WM_STATUS=reloaded` -> `CLARITY_WM_STATUS=up-to-date`, marker/snapshot cleaned up, `clarity-wm.loaded.sha256` matches disk `.so`.
