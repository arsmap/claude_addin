# claude_addin — project notes

Public entry script for setting up Claude Code on a new PC. The machine-specific half
(F: mapping, git identity, project repo clones) lives in the private config repo as
`setup/bootstrap.ps1`; this repo only gets that repo onto the PC.

## Files
- `install.ps1` — the entry script, run as `irm <raw url> | iex`.
- `README.md` — usage.

## Rules for install.ps1
- **Public repo: no secrets, no personal paths or e-mail addresses.** Only the config repo URL.
- **Runs through `iex`**: no `param()`, no `$PSScriptRoot`, and never `exit` (it would close
  the user's PowerShell window). Everything sits in one function that `return`s.
- **ASCII-only**, including messages: PowerShell 5.1 misreads BOM-less UTF-8.
- **Never delete, never overwrite.** Old state is renamed `.old-<time>`. When the state is
  unclear, stop and report (fail-closed).
- **Plan, then `y/N`.** `N` is a dry run. While Claude Code is running, only a dry run is allowed.
- Clone the config repo **before** Claude Code's first run, so Claude Code does not create
  `~/.claude` first.

## Testing without touching the real home
Point `USERPROFILE` at an empty folder; with Claude Code running, the script is forced
into dry run:

```powershell
$env:USERPROFILE = '<empty test folder>'
Get-Content -Raw .\install.ps1 | Invoke-Expression
```
