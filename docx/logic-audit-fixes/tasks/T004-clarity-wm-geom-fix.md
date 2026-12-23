# T004: Clarity WM `geom_memory` Exit Flush Fix

- **Mode**: `EDIT`
- **Author Model**: `Gemini Hydrogen (High)`
- **Executor Model**: `Gemini Helium (High)`
- **TypeName**: `self`
- **Workspace**: `inherit`
- **Depends On**: `-`

## Goal
Fix `T003-05` (P1) in `plugins/clarity-wm/src/geom_memory.cpp` so geometry captured by `saveAllOpen()` during `PLUGIN_EXIT` is never dropped when no background writer thread is active.

## Context
- Workspace: `/home/xthintain/gitRepo/clarity-shell`
- Plan reference: `/home/xthintain/gitRepo/clarity-shell/docx/logic-audit-fixes/plan/PLAN.md`
- Relevant files:
  - `/home/xthintain/gitRepo/clarity-shell/plugins/clarity-wm/src/geom_memory.cpp` (lines 380-421: `writerLoop`, `writeDiskAsync`, `stopWriterSync`; lines 655-676: `saveAllOpen`)

## Owned Paths (Strict Scope)
- Allowed to modify:
  - `/home/xthintain/gitRepo/clarity-shell/plugins/clarity-wm/src/geom_memory.cpp`
- Forbidden / Non-goals:
  - Do not modify other C++ files (`wm_core.cpp`, `snap.cpp`, `xwayland_drag.cpp`, `Makefile`).
  - Do not run `git commit`, `git push`, or alter remotes.

## Implementation Steps
1. Inspect `plugins/clarity-wm/src/geom_memory.cpp` lines 375-421 and 655-676.
2. In `stopWriterSync()` (lines 410-420):
   - Keep the existing `worker.join()` logic so any active background writer thread finishes safely before plugin unload.
   - After `if (worker.joinable()) worker.join();`, drain any unconsumed `g_pendingWrite` synchronously on the calling thread:
     ```cpp
     std::optional<std::pair<std::filesystem::path, std::string>> leftover;
     {
         std::lock_guard<std::mutex> lk(g_writeMtx);
         if (g_pendingWrite.has_value()) {
             leftover = std::move(*g_pendingWrite);
             g_pendingWrite.reset();
         }
     }
     if (leftover.has_value())
         writePayloadSync(leftover->first, leftover->second);
     ```
   - Verify the exact type of `g_pendingWrite` in `geom_memory.cpp` (read lines 350-385 before editing to confirm its exact declared type).
   - This guarantees both:
     - Case A (`saveAllOpen()` ran before any `writeDiskAsync()` so `!worker.joinable()`): `leftover` is drained and written synchronously via `writePayloadSync`.
     - Case B (`writeDiskAsync()` spawned `g_writeThread` and `saveAllOpen()` queued a newer `g_pendingWrite` right as `g_writerStop` was set): `worker.join()` completes any in-flight write, and `leftover` flushes the final snapshot deterministically.

## Verification Gate
- `make -C /home/xthintain/gitRepo/clarity-shell/plugins/clarity-wm` -> expected: exit `0` with zero compiler errors/warnings in `geom_memory.cpp`.

## Blocker Policy
If blocked by missing Hyprland headers, build failures, or ambiguity outside owned paths, stop and return `STATUS: BLOCKED` with exact error output.

## Required Return Format
- `STATUS`: `DONE` | `FAILED` | `BLOCKED`
- `CHANGED_FILES`: list of absolute paths (or `none`)
- `SUMMARY`: 1–3 bullets with `file:line` references
- `VERIFICATION`: command(s), exit code, pass/fail summary
- `RISKS_OR_NOTES`: out-of-scope observations (untouched)
