# T004: Add Native "软件更新" Page to `clarity-settings`

- **Mode**: `EDIT`
- **Author Model**: `Gemini Hydrogen (High)`
- **Executor Model**: `Gemini Helium (High)`
- **TypeName**: `self`
- **Workspace**: `inherit`
- **Depends On**: `T001, T002, T003`

## Goal
Implement the native GTK4/Libadwaita `"updates"` ("软件更新") page in `clarity-settings`, wired asynchronously to `clarity-updater` JSON commands.

## Context
- Workspace: `/home/xthintain/gitRepo/clarity-shell`
- Plan reference: `/home/xthintain/gitRepo/clarity-shell/docx/app-updater/plan/PLAN.md`
- Relevant files:
  - `/home/xthintain/gitRepo/clarity-shell/apps/clarity-settings/src/prefs.rs` (lines 32-47: `*_path()` helpers; lines 211-255: `invoke_helper` / `run_*_json`)
  - `/home/xthintain/gitRepo/clarity-shell/apps/clarity-settings/src/main.rs` (lines 1-11: module declarations; `--page updates` already works via `parse_page_arg`)
  - `/home/xthintain/gitRepo/clarity-shell/apps/clarity-settings/src/window.rs` (lines 25-86: `NAV_GROUPS`; lines 573-730: `SettingsWindow` struct; lines 1247-1351: `select_page` & `run_page_refresher`)
  - `/home/xthintain/gitRepo/clarity-shell/apps/clarity-settings/src/widgets.rs` (`make_section_label`, `make_card`, `add_divider`, `make_row`, `clear_box`)
  - `/home/xthintain/gitRepo/clarity-shell/apps/clarity-settings/src/async_util.rs` (`spawn_async`)
  - `/home/xthintain/gitRepo/clarity-shell/apps/clarity-settings/src/pages_managers.rs` (reference pattern for `set_app_status` / `.cs-action-bar` / `.cs-pill-on` / `.cs-pill-err` / `.cs-pill-off`)

## Owned Paths (Strict Scope)
- Allowed to modify / create:
  - `/home/xthintain/gitRepo/clarity-shell/apps/clarity-settings/src/pages_updates.rs`
  - `/home/xthintain/gitRepo/clarity-shell/apps/clarity-settings/src/main.rs`
  - `/home/xthintain/gitRepo/clarity-shell/apps/clarity-settings/src/window.rs`
  - `/home/xthintain/gitRepo/clarity-shell/apps/clarity-settings/src/prefs.rs`
- Forbidden / Non-goals:
  - Do not modify `apps/clarity-common`, other `apps/clarity-*` crates, `scripts/*`, `quickshell/*`, or `tests/check.sh`.
  - Never block the GTK main thread with synchronous network or `pkexec` calls; always use `crate::async_util::spawn_async`.
  - Do not run `git commit`, `git push`, or alter remotes.

## Implementation Steps
1. In `/home/xthintain/gitRepo/clarity-shell/apps/clarity-settings/src/prefs.rs`:
   - Add `pub fn clarity_updater_path() -> PathBuf { local_bin("clarity-updater") }`
   - Add `pub fn run_updater_json(args: &[String], timeout_ms: u64) -> Value` calling `invoke_helper(&clarity_updater_path(), "clarity-updater", "未找到 clarity-updater（请重新运行 install.sh）", args, timeout_ms)`.
2. In `/home/xthintain/gitRepo/clarity-shell/apps/clarity-settings/src/main.rs`:
   - Add `mod pages_updates;`.
3. In `/home/xthintain/gitRepo/clarity-shell/apps/clarity-settings/src/window.rs`:
   - Register `("updates", "软件更新", "software-update-available-symbolic", "#0A84FF")` in `NAV_GROUPS` (inside the system/apps group after `"autostart"`).
   - Add minimal state fields to `SettingsWindow`:
     - `upd_summary_pill: OnceCell<gtk::Label>`
     - `upd_checked_lbl: OnceCell<gtk::Label>`
     - `upd_action_bar: OnceCell<gtk::Box>`
     - `upd_status_lbl: OnceCell<gtk::Label>`
     - `upd_list_box: OnceCell<gtk::Box>`
     - `upd_check_btn: OnceCell<gtk::Button>`
     - `upd_all_btn: OnceCell<gtk::Button>`
     - `upd_busy: Cell<bool>`
     - `upd_items: RefCell<Vec<Value>>`
   - In `select_page` (`window.rs:1278-1297`), add `"updates" => self.build_updates_page()`.
   - In `run_page_refresher` (`window.rs:1327-1351`), add `"updates" => self.upd_refresh_status()`.
4. Create `/home/xthintain/gitRepo/clarity-shell/apps/clarity-settings/src/pages_updates.rs`:
   - `build_updates_page(self: &Rc<Self>) -> gtk::Box`:
     - Summary card (`make_card()`): status pill (`N 项可更新` / `全部已是最新`), last-checked timestamp label, **"检查更新"** button (`cs-btn-primary`, calls `clarity-updater check --json` via `spawn_async` with `90_000` ms timeout), **"全部更新"** button (`cs-btn`, calls `clarity-updater upgrade --all --yes` via `spawn_async` with `600_000` ms timeout).
     - Status banner (`cs-action-bar`, initially hidden, updated via `upd_set_status(kind, text)` matching `set_app_status` pattern).
     - Dynamic container `upd_list_box` (`gtk::Box::new(Vertical, 12)`) populated by `upd_render_items(&status_json)`:
       - Group items cleanly in order: `"user-app"` ("用户应用"), `"rpm-app"` ("第三方 RPM"), `"system"` ("系统更新"), `"clarity"` ("Clarity Shell").
       - Skip empty groups; within each group build a `make_card()` with `add_divider(&card)` between rows.
       - Each row displays:
         - App `name` + source/adapter tag (`.cs-chip` or `.cs-muted`)
         - Version subtitle (`currentVersion → latestVersion` or `currentVersion` when up-to-date, plus `detail`/`error`)
         - Status pill (`.cs-pill-on` / `.cs-pill-off` / `.cs-pill-err` for `已暂存·重启生效`, `可更新`, `已是最新`, `已固定`, `检查失败`)
         - Policy `gtk::DropDown::from_strings(&["仅提醒", "自动暂存", "跳过"])` synced to `"check-only" | "auto-stage" | "pin"`, invoking `clarity-updater set-policy <id> <policy>` asynchronously on change (use `self.syncing_controls` or a local guard so initial bind does not fire `set-policy`).
         - **"立即应用"** button when `canApplyStaged` (calls `apply-staged <slug>`), else **"更新"** button when `canUpgrade` (calls `upgrade <id> --yes`, timeout `600_000` ms).
         - **"回滚"** button when `canRollback` (calls `rollback <id>`).
   - Guard concurrent actions with `upd_busy: Cell<bool>` (disable Check/Upgrade All buttons while in flight).

## Verification Gate
- `cargo test --locked --manifest-path /home/xthintain/gitRepo/clarity-shell/apps/Cargo.toml` -> exit `0`
- `cargo build --release --locked --manifest-path /home/xthintain/gitRepo/clarity-shell/apps/Cargo.toml` -> exit `0` with zero new compiler errors

## Blocker Policy
If blocked by missing dependencies, permissions, ambiguity, or failures outside owned paths, stop and return `STATUS: BLOCKED` with exact error output.

## Required Return Format
- `STATUS`: `DONE` | `FAILED` | `BLOCKED`
- `CHANGED_FILES`: list of absolute paths
- `SUMMARY`: 1–3 bullets with `file:line` references
- `VERIFICATION`: command(s), exit code, pass/fail summary
- `RISKS_OR_NOTES`: out-of-scope observations (untouched)
