# T001 Report — `clarity-updater` Engine & Systemd Timer

- **Subagent**: `f1bd8ecd-cd11-4c09-8c30-8ccf09683ee2` (`Gemini Helium (High)`)
- **Status**: `DONE` (1 fix round for GitHub API rate limit fallback)
- **Owned Files**:
  - `scripts/clarity-updater` (2,444 lines, 75 unique functions/classes, pure Python 3 stdlib, `0755`)
  - `system/clarity-update-check.service` (10 lines)
  - `system/clarity-update-check.timer` (10 lines, `OnCalendar=daily`, `RandomizedDelaySec=1h`, `Persistent=true`)

## Summary
- Implemented unified update engine supporting `antigravity-hub`, `github-release`, `http-manifest`, `system-pkg`, `flatpak`, `local-downloads`, and `clarity-git` adapters with HTTPS-only redirect validation, optional SHA-256 verification, atomic writes, policy management (`auto-stage`, `check-only`, etc.), notification deduplication/failure throttling, and `init-config --merge`.
- Zero hard-coded `/home/` paths.
- **Round 1 Fix**: Live host check hit GitHub unauthenticated API `HTTP Error 403: rate limit exceeded`. Added optional `GITHUB_TOKEN`/`GH_TOKEN` Bearer auth header and `_fetch_github_release_web()` fallback (`releases/latest` redirect → `/releases/expanded_assets/{tag}`, parsing asset URLs and SHA-256 digests).

## Verification
- `python3 -m py_compile` & `tests/check.sh` offline check passed.
- Deployed to `~/.local/bin/clarity-updater` and `~/.config/systemd/user/clarity-update-check.{service,timer}`; live `clarity-updater check --json` returned `ok: true, pendingCount: 4, stagedCount: 0, failedCount: 0`.
