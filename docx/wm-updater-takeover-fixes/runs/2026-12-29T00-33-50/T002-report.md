# T002 Report — Updater Takeover, Stale-Lib Detection & Settings UI

- **Model**: `Gemini Helium (High)`
- **STATUS**: `DONE`
- **CHANGED_FILES**:
  - `scripts/clarity-updater`
  - `system/clarity-update-check.service`
  - `apps/clarity-settings/src/pages_updates.rs`

## Summary
- Parsed `CLARITY_WM_STATUS=` contract across all 6 values with returncode fallback; added structured `warning`, `restartRecommended`, and `wmStatus`.
- Hardened `_quickshell_has_stale_libs()` and added `_hyprland_has_stale_libs()` (`pgrep -u <uid> -x`, `/proc/<pid>/exe` `(deleted)`, anchored `.so`/`.so.<ver>` markers including Mesa/DRM/GBM/xkbcommon/ICU/libstdc++/Qt6 plugins+QML).
- Wired takeover/stale-lib check into `rpm-app` and `clarity-git` (read-only ping for `clarity-git`).
- Added `fcntl.flock` concurrency lock (`updater.lock`), removed dead `network-online.target`, added offline-aware fail counter, caught `TimeoutExpired`/`OSError` across all upgrade paths, and deduplicated stale-lib alerts in `updater-notified.json`.
- Raised `TIMEOUT_ACTION_MS` in `pages_updates.rs` from `600_000` to `1_800_000` and surfaced `ok: true` takeover warnings/restart advice in `upd_upgrade_all()` and `upd_upgrade_one()`.
- **Convergence Round 1**: Tier 1 `./tests/check.sh` caught `check --quiet` JSON contract expected by `tests/check.sh:1901`; restored JSON stdout emission in `cmd_check()` (plus `{"ok": true, "skipped": true, "detail": "locked"}` on lock contention) and added `StandardOutput=null` to `system/clarity-update-check.service`.

## Verification
- `python3 -m py_compile scripts/clarity-updater` -> exit `0`
- 9 isolated unit tests in `/tmp` -> `Ran 9 tests — OK`
- `cargo check --manifest-path apps/Cargo.toml -p clarity-settings` -> exit `0`
- Tier 1: `cargo build --release --manifest-path apps/Cargo.toml -p clarity-settings` -> exit `0` (`42.67s`), `./tests/check.sh` -> **All checks passed**.
