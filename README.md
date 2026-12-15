# claude_addin

One-line setup of Claude Code plus a personal config repo on a new or reinstalled Windows PC.

```powershell
irm https://raw.githubusercontent.com/arsmap/claude_addin/main/install.ps1 | iex
```

Run it in PowerShell as administrator (needed only for the drive-mapping step), with Claude Code closed.

## What it does

1. Checks Git and Python (offers `winget` install if missing).
2. Looks at `~\.claude`:
   - missing, or not a clone of the config repo → moved aside as `.old-<time>` (never deleted), then the config repo is cloned there;
   - already the config repo, committed and pushed → check mode, nothing moved;
   - the config repo with unpushed work, or unclear → stops and reports, touches nothing.
3. Installs Claude Code with the official installer if it is not present.
4. Hands over to `setup\bootstrap.ps1` inside the (private) config repo for machine steps.

Every run prints its plan first and asks `y/N`; `N` is a dry run. Safe to run again on an installed PC.

This script holds no secrets — only the address of the private config repo, which still needs a GitHub login to clone.
