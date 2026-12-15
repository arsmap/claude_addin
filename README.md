# claude_addin

One-line setup of Claude Code plus a personal config repo on a new or reinstalled Windows PC.

```powershell
irm https://raw.githubusercontent.com/arsmap/claude_addin/main/install.ps1 | iex
```

Run it in PowerShell as administrator (needed only for the drive-mapping step), with Claude Code closed.

## What it does

1. Checks Git and Python (offers `winget` install if missing).
2. Asks for the URL of your private config repo (Enter keeps the one already cloned in `~\.claude`).
3. Looks at `~\.claude`:
   - missing, or a plain folder that is not a git repo → moved aside as `.old-<time>` (never deleted), then the config repo is cloned there;
   - already that repo, committed and pushed → check mode, nothing moved;
   - that repo with unpushed work, a git repo of another URL (likely a typo), or unclear → stops and reports, touches nothing.
4. Installs Claude Code with the official installer if it is not present.
5. Hands over to `setup\bootstrap.ps1` inside the (private) config repo for machine steps.

Every run prints its plan first and asks `y/N`; `N` is a dry run. Safe to run again on an installed PC.

This script holds no secrets and no account or repo names — the config repo URL is typed in when it runs.
