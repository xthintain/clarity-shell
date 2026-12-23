# T005: Native Rust GTK4 Applications Fixes

- **Mode**: `EDIT`
- **Author Model**: `Gemini Hydrogen (High)`
- **Executor Model**: `Gemini Helium (High)`
- **TypeName**: `self`
- **Workspace**: `inherit`
- **Depends On**: `-`

## Goal
Fix all 5 verified P1 defects (`T004-01`..`T004-05`) across `clarity-settings`, `clarity-network`, `clarity-files`, and `clarity-monitor`, with unit tests covering the fixed helpers.

## Context
- Workspace: `/home/xthintain/gitRepo/clarity-shell`
- Plan reference: `/home/xthintain/gitRepo/clarity-shell/docx/logic-audit-fixes/plan/PLAN.md`
- Relevant files:
  - `/home/xthintain/gitRepo/clarity-shell/apps/clarity-settings/src/prefs.rs` (lines 48-86: `read_settings_at`, `write_setting_disk_at`)
  - `/home/xthintain/gitRepo/clarity-shell/apps/clarity-network/src/nmcli.rs` (lines 99-121: `unescape_nmcli_fields`; lines 397-470: `fetch_connection_detail`)
  - `/home/xthintain/gitRepo/clarity-shell/apps/clarity-network/src/window.rs` (lines 686, 1996-2006: `selected_detail`, `save_connection`)
  - `/home/xthintain/gitRepo/clarity-shell/apps/clarity-files/src/actions.rs` (lines 357-378: `prompt_rename`)
  - `/home/xthintain/gitRepo/clarity-shell/apps/clarity-monitor/src/collector.rs` (lines 78-95, 235-272, 812-827: `ProcInfo`, `parse_proc_stat`)
  - `/home/xthintain/gitRepo/clarity-shell/apps/clarity-monitor/src/proc_row.rs` (lines 119-135: test `ProcInfo` literal)
  - `/home/xthintain/gitRepo/clarity-shell/apps/clarity-monitor/src/tree.rs` (lines 470-487: test `ProcInfo` literal)
  - `/home/xthintain/gitRepo/clarity-shell/apps/clarity-monitor/src/procs.rs` (lines 987-1073: `send_signal_single`, `send_signal_tree`)
  - `/home/xthintain/gitRepo/clarity-shell/apps/clarity-monitor/src/window.rs` (lines 486-487, 1097-1103: `selected_pid`, `latest_procs`)

## Owned Paths (Strict Scope)
- Allowed to modify:
  - `/home/xthintain/gitRepo/clarity-shell/apps/clarity-settings/src/prefs.rs`
  - `/home/xthintain/gitRepo/clarity-shell/apps/clarity-network/src/nmcli.rs`
  - `/home/xthintain/gitRepo/clarity-shell/apps/clarity-network/src/window.rs`
  - `/home/xthintain/gitRepo/clarity-shell/apps/clarity-files/src/actions.rs`
  - `/home/xthintain/gitRepo/clarity-shell/apps/clarity-monitor/src/procs.rs`
  - `/home/xthintain/gitRepo/clarity-shell/apps/clarity-monitor/src/collector.rs`
  - `/home/xthintain/gitRepo/clarity-shell/apps/clarity-monitor/src/proc_row.rs`
  - `/home/xthintain/gitRepo/clarity-shell/apps/clarity-monitor/src/tree.rs`
  - `/home/xthintain/gitRepo/clarity-shell/apps/clarity-monitor/src/window.rs`
- Forbidden / Non-goals:
  - Do not modify `Cargo.toml`, `clarity-common`, or unrelated `P2`/`P3` items.
  - Do not run `git commit`, `git push`, or alter remotes.

## Implementation Steps
1. **`clarity-settings/src/prefs.rs` (`T004-01` parse-error wipe & cross-process `flock`)**:
   - Note `libc` is already a dependency in `apps/clarity-settings/Cargo.toml`.
   - Add `fn read_settings_result_at(path: &Path) -> Result<Value, String>`:
     - `fs::read_to_string(path)`: on `Err(e)` where `e.kind() == std::io::ErrorKind::NotFound`, return `Ok(json!({}))`. On any other `Err(e)`, return `Err(...)`.
     - Parse JSON with `serde_json::from_str::<Value>(&text)`: if `Ok(val)` and `val.is_object()`, return `Ok(val)`. Otherwise return `Err(...)`.
   - Keep `read_settings_at(path)` returning `read_settings_result_at(path).unwrap_or_else(|_| json!({}))` for read-only callers.
   - Add a RAII `FileLockGuard` acquiring an advisory `libc::flock(fd, libc::LOCK_EX)` on sibling `<path>.lock` (creating parent dir if needed via `fs::create_dir_all` and opening with `OpenOptions::new().create(true).write(true).open(&lock_path)` — unlocking on `Drop` before closing `File`).
   - In `write_setting_disk_at(path, key, value)`:
     - Acquire `SETTINGS_DISK_LOCK` (in-process) AND `FileLockGuard` (cross-process) across the entire read-modify-write cycle.
     - Call `read_settings_result_at(path)`. If `Err(reason)`: log `eprintln!("clarity-settings: refusing to overwrite unreadable/corrupt {}: {reason}", path.display());` and `return;` without overwriting `path`.
     - Otherwise insert `(key, value)` and call `write_text_atomic(path, &content)`.
   - Add `#[cfg(test)] mod tests` in `prefs.rs` testing:
     1. Missing file creates `{key: value}`.
     2. Existing valid JSON preserves unrelated keys.
     3. Corrupt/non-object JSON aborts write without clobbering the corrupt file on disk.
     4. Concurrent threads calling `write_setting_disk_at` on different keys preserve all keys.
2. **`clarity-network/src/nmcli.rs` (`T004-02` `nmcli -t` unescaping in `fetch_connection_detail`)**:
   - Add a helper `split_nmcli_kv(line: &str) -> Option<(String, String)>` (reusing `unescape_nmcli_fields` logic, or splitting on the *first* unescaped `:` and unescaping `\:` / `\\` in both key and value).
   - Check carefully: if a value itself contains a colon (like an IPv6 address `2001\:db8\:\:1` or BSSID `AA\:BB\:CC\:DD\:EE\:FF`), `nmcli -t` escapes every `:` inside the value as `\:`, so `unescape_nmcli_fields(line)` produces `["KEY", "VALUE"]` — or if an unescaped `:` somehow appears inside a value, splitting on the *first* unescaped `:` and unescaping both sides is even safer! Specifically:
     - Walk chars tracking `esc`: on the first unescaped `:`, split into `(raw_key, raw_val)`; unescape `\x -> x` (with trailing `\` preserved) on both halves.
   - Use `split_nmcli_kv` at both `con show` (line 415) and `dev show` (line 444) inside `fetch_connection_detail()`.
   - Add unit tests in `nmcli.rs` verifying IPv6 (`2001\:db8\:\:1`), BSSID (`AA\:BB\:CC\:DD\:EE\:FF`), and passwords/SSIDs containing `:` and `\` unescape cleanly in `split_nmcli_kv`.
3. **`clarity-network/src/window.rs` (`T004-03` preserve Wi-Fi `key-mgmt`)**:
   - Inspect lines 1996-2006 of `save_connection`.
   - Read the loaded connection's existing `802-11-wireless-security.key-mgmt` from `self.selected_detail.borrow()` (e.g. `detail.props.get("802-11-wireless-security.key-mgmt").map(|s| s.trim()).filter(|s| !s.is_empty())`).
   - Only emit `("802-11-wireless-security.key-mgmt", "wpa-psk")` when no existing `key-mgmt` is present (or preserve the existing `key-mgmt`, such as `"sae"` or `"wpa-eap"` or `"owe"`). Note: also check whether `802-11-wireless-security.psk` should still be pushed when `!psk.is_empty()` — yes, keep `push_pair(&mut mods, "802-11-wireless-security.psk", &psk);` and pass `existing_key_mgmt.unwrap_or("wpa-psk")`.
4. **`clarity-files/src/actions.rs` (`T004-04` `prompt_rename` overwrite guard)**:
   - In `prompt_rename` (lines 364-377):
     - Reject `new_name.is_empty() || new_name == "." || new_name == ".." || new_name.contains('/') || new_name.contains('\0')` (flashing an error on invalid name like `"."`/`".."`/`"/"`, and returning silently on `new_name == target.name`).
     - Before `fs::rename(&target.path, &dst)`, check `if fs::symlink_metadata(&dst).is_ok() { inner.flash_status(&format!("重命名失败: 目标 \"{new_name}\" 已存在")); return; }`.
5. **`clarity-monitor/src/{collector,proc_row,tree,procs,window}.rs` (`T004-05` PID reuse `starttime` guard)**:
   - In `collector.rs`: add `pub starttime: Vec<u8>` to `ProcInfo` (line 79) and populate `starttime: parsed.starttime` at line 812 (clone `parsed.starttime` before/at `key` creation so `ProcInfo` gets it without extra reads). Update `proc_row.rs:119` and `tree.rs:471` test `ProcInfo` literals with `starttime: Vec::new()` (or `..Default::default()`).
   - Add a helper in `collector.rs` (or `procs.rs`): `pub fn read_proc_starttime(pid: i32) -> Option<Vec<u8>>` that reads `/proc/{pid}/stat` and returns `parse_proc_stat(&raw).map(|p| p.starttime)`.
   - In `procs.rs` / `window.rs`:
     - In `send_signal_single(sig)`: look up `expected_start = self.latest_procs.borrow().get(&pid).map(|p| p.starttime.clone())`; verify `expected_start` is `Some(st)` and `!st.is_empty()` and `read_proc_starttime(pid).as_ref() == Some(&st)` **immediately before** calling `libc::kill(pid, sig)` (and before spawning `pkexec kill` on `EPERM`? Verify `starttime` right before `libc::kill`; if it mismatches or process is gone, clear `selected_pid`, trigger refresh, and flash `"目标进程已退出或 PID 已被复用，已取消操作"` without sending a signal).
     - In `send_signal_tree(sig)`: snapshot `(tpid, starttime)` pairs from `latest_procs` for every PID returned by `collect_subtree_pids`; before signaling each `tpid` with `libc::kill(tpid, sig)`, verify `read_proc_starttime(tpid).as_ref() == Some(&expected_start)` — skip any PID that exited or was reused, and only add verified PIDs to `need_elevate`.
     - Bonus check in `procs.rs:1132` (`rebuild_proc_list`): when re-matching `sel_pid`, if `selected_pid` has changed process (`starttime` mismatch against prior selected `starttime` stored alongside `selected_pid` if tracked in `window.rs`), clear selection. (Keep `window.rs` edits minimal and clean.)
   - Add a unit test in `collector.rs` / `procs.rs` verifying `read_proc_starttime(std::process::id() as i32)` matches the current process's `/proc/self/stat` `starttime` and rejects a mismatched `starttime`.

## Verification Gate
- `cargo test --manifest-path /home/xthintain/gitRepo/clarity-shell/apps/Cargo.toml` -> expected: exit `0` (all existing + new unit tests pass).
- `cargo build --release --manifest-path /home/xthintain/gitRepo/clarity-shell/apps/Cargo.toml` -> expected: exit `0`.

## Blocker Policy
If blocked by missing dependencies, ambiguity, or failures outside owned paths, stop and return `STATUS: BLOCKED` with exact error output.

## Required Return Format
- `STATUS`: `DONE` | `FAILED` | `BLOCKED`
- `CHANGED_FILES`: list of absolute paths (or `none`)
- `SUMMARY`: 1–3 bullets with `file:line` references
- `VERIFICATION`: command(s), exit code, pass/fail summary
- `RISKS_OR_NOTES`: out-of-scope observations (untouched)
