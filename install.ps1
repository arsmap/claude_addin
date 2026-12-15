# install.ps1 - one-line entry point that sets up Claude Code with a personal
# claude_config repo on a new or reinstalled Windows PC.
#
#   irm https://raw.githubusercontent.com/arsmap/claude_addin/main/install.ps1 | iex
#
# Public on purpose: holds no secrets and no account or repo names. The address of the
# private config repo is typed in at run time (Enter reuses the one already cloned).
# Flow: checks -> config repo URL -> plan -> y/N -> (prerequisites, move old ~/.claude
# aside, clone the config repo to ~/.claude, install Claude Code) -> setup/bootstrap.ps1.
#
# Rules: never delete, never overwrite; when the state is unclear, stop and report
# (fail-closed). Answering N is a dry run. Runs through iex, so it uses no param()
# and never calls exit (that would close the user's PowerShell window).
# ASCII-only on purpose: PowerShell 5.1 misreads BOM-less UTF-8.

function Invoke-ClaudeAddinInstall {
    $ErrorActionPreference = 'Continue'

    $ConfigRemoteName = 'claude_config'
    $ClaudeDir        = Join-Path $env:USERPROFILE '.claude'
    $ClaudeJson       = Join-Path $env:USERPROFILE '.claude.json'
    $BootstrapPath    = Join-Path $ClaudeDir 'setup\bootstrap.ps1'
    $BootstrapCommand = 'powershell -NoProfile -ExecutionPolicy Bypass -File "' + $BootstrapPath + '"'
    $Stamp            = Get-Date -Format 'yyyyMMdd-HHmmss'

    $plan  = New-Object System.Collections.Generic.List[object]
    $notes = New-Object System.Collections.Generic.List[string]

    function Update-SessionPath {
        $machinePath = [Environment]::GetEnvironmentVariable('Path', 'Machine')
        $userPath    = [Environment]::GetEnvironmentVariable('Path', 'User')
        $env:Path = $machinePath + ';' + $userPath
    }
    function Test-GitReady {
        return [bool](Get-Command git -ErrorAction SilentlyContinue)
    }
    function Test-PythonReady {
        # Run it: a fresh Windows has a Microsoft Store stub named python.exe.
        try { $out = & python -c "print(1)" 2>$null } catch { return $false }
        return ("$out".Trim() -eq '1')
    }
    function Add-PlanStep([string]$Text, [hashtable]$Data, [scriptblock]$Action) {
        $plan.Add([pscustomobject]@{ Text = $Text; Data = $Data; Action = $Action })
    }
    function Get-RepoKey([string]$Url) {
        # 'host/owner/repo' in lower case, so https, https-with-user and scp-style SSH
        # spellings of one repo compare equal. '' when the text is not a repo URL.
        $text = $Url.Trim()
        if ($text -match '^https?://(?:[^@/]+@)?([^/]+)/([^/]+)/([^/]+?)(?:\.git)?/?$') {
            return ($Matches[1] + '/' + $Matches[2] + '/' + $Matches[3]).ToLower()
        }
        if ($text -match '^[^@\s]+@([^:]+):([^/]+)/([^/]+?)(?:\.git)?/?$') {
            return ($Matches[1] + '/' + $Matches[2] + '/' + $Matches[3]).ToLower()
        }
        return ''
    }

    Write-Host ''
    Write-Host '== claude_addin install =='
    Update-SessionPath

    # --- 0. Claude Code must not be running (it holds ~/.claude open) ---------
    $ccRunning = @(Get-Process -Name claude -ErrorAction SilentlyContinue).Count -gt 0
    if ($ccRunning) {
        $notes.Add('[stop] Claude Code is running - this run is a dry run only. Close it and run again to apply.')
    }

    # --- 1. prerequisites ------------------------------------------------------
    $gitReady = Test-GitReady
    if ($gitReady) {
        $notes.Add('[ok]   git: ' + (& git --version))
    } else {
        Add-PlanStep 'Install Git (winget install Git.Git)' @{} {
            param($d)
            & winget install --id Git.Git -e --source winget --accept-package-agreements --accept-source-agreements
            Update-SessionPath
            if (-not (Test-GitReady)) { return 'STOP:git still not found after install' }
        }
    }
    if (Test-PythonReady) {
        $notes.Add('[ok]   python: ' + (& python --version 2>&1))
    } else {
        Add-PlanStep 'Install Python (winget install Python.Python.3.12) - needed by the hooks' @{} {
            param($d)
            & winget install --id Python.Python.3.12 -e --source winget --accept-package-agreements --accept-source-agreements
            Update-SessionPath
            if (-not (Test-PythonReady)) { return 'WARN:python still not runnable - open a new window and check' }
        }
    }
    if ($gitReady) {
        $gcmAccounts = @()
        try { $gcmAccounts = @(& git credential-manager github list 2>$null) } catch { }
        if ($gcmAccounts.Count -gt 0) {
            $notes.Add('[info] saved GitHub logins: ' + ($gcmAccounts -join ', '))
        } else {
            $notes.Add('[info] no saved GitHub login')
        }
    }

    # --- 2. which config repo? (typed in, never stored in this public script) --
    $existingUrl = ''
    if ($gitReady -and (Test-Path (Join-Path $ClaudeDir '.git'))) {
        $existingUrl = "$(& git -C $ClaudeDir remote get-url $ConfigRemoteName 2>$null)".Trim()
    }
    Write-Host ''
    Write-Host 'Config repo URL (your private claude_config, e.g. https://github.com/<owner>/<repo>.git)'
    if ($existingUrl) {
        $typed = Read-Host ('  Enter = keep the one already cloned here [' + $existingUrl + ']')
        if (-not $typed.Trim()) { $typed = $existingUrl }
    } else {
        $typed = Read-Host '  URL'
    }
    $ConfigUrl = $typed.Trim()
    $ConfigKey = Get-RepoKey $ConfigUrl
    if (-not $ConfigKey) {
        Write-Host ('[stop] not a repo URL: "' + $ConfigUrl + '" - nothing changed. Run again and type the URL.')
        return
    }
    $ConfigLogin = $ConfigKey.Split('/')[1]
    $notes.Add('[info] config repo: ' + $ConfigUrl)

    # --- 3. what is ~/.claude now? -------------------------------------------
    $state = $null
    $stateDetail = ''
    if (-not (Test-Path $ClaudeDir)) {
        if (Test-Path $ClaudeJson) { $state = 'json-only' } else { $state = 'absent' }
    } elseif (-not (Test-Path (Join-Path $ClaudeDir '.git'))) {
        $state = 'foreign'
    } elseif (-not $gitReady) {
        $state = 'unknown'; $stateDetail = 'it is a git folder but git is not installed yet'
    } else {
        $remoteUrls = @(& git -C $ClaudeDir remote -v 2>$null | ForEach-Object { ($_ -split '\s+')[1] } | Select-Object -Unique)
        $remoteKeys = @($remoteUrls | ForEach-Object { Get-RepoKey $_ })
        if ($remoteKeys -notcontains $ConfigKey) {
            # A git repo that is not the URL just typed: most likely a typo, and moving it
            # aside would hide a working setup. Stop instead (only non-git folders are moved).
            $state = 'unknown'
            $stateDetail = 'it is a git repo of ' + ($remoteUrls -join ', ') + ', not the URL typed - check the URL'
        } else {
            $dirty = @(& git -C $ClaudeDir status --porcelain 2>$null)
            $ahead = & git -C $ClaudeDir rev-list --count '@{u}..HEAD' 2>$null
            if ($LASTEXITCODE -ne 0) {
                $state = 'unknown'; $stateDetail = 'no upstream branch to compare with'
            } elseif ($dirty.Count -gt 0 -or [int]$ahead -gt 0) {
                $state = 'dirty'
                $stateDetail = [string]$dirty.Count + ' uncommitted path(s), ' + $ahead + ' unpushed commit(s)'
            } else {
                $state = 'clean'
            }
        }
    }

    switch ($state) {
        'absent'    { $notes.Add('[info] ~/.claude: none - fresh install') }
        'json-only' { $notes.Add('[info] ~/.claude: none, but ~/.claude.json exists - it will be moved aside') }
        'foreign'   { $notes.Add('[info] ~/.claude: exists but is not a claude_config clone - it will be moved aside') }
        'clean'     { $notes.Add('[ok]   ~/.claude: claude_config clone, committed and pushed - check mode (nothing moved)') }
        'dirty' {
            $notes.Add('[stop] ~/.claude: claude_config clone with work not yet pushed (' + $stateDetail + ') - nothing touched.')
            foreach ($line in (& git -C $ClaudeDir status --short 2>$null)) { $notes.Add('         ' + $line) }
            $notes.Add('       Commit/push first, or run only the machine check:')
            $notes.Add('         ' + $BootstrapCommand)
        }
        'unknown' { $notes.Add('[stop] ~/.claude: cannot tell its state (' + $stateDetail + ') - nothing touched.') }
    }
    $stopped = ($state -eq 'dirty' -or $state -eq 'unknown')

    if (-not $stopped) {
        $moveTargets = @()
        if ($state -eq 'foreign') { $moveTargets += $ClaudeDir }
        if ($state -eq 'foreign' -or $state -eq 'json-only') {
            if (Test-Path $ClaudeJson) { $moveTargets += $ClaudeJson }
        }
        foreach ($target in $moveTargets) {
            $newName = (Split-Path $target -Leaf) + '.old-' + $Stamp
            Add-PlanStep ('Move ' + $target + ' -> ' + $newName + ' (kept, not deleted)') @{ Path = $target; NewName = $newName } {
                param($d)
                Rename-Item -Path $d.Path -NewName $d.NewName -ErrorAction Stop
            }
        }
        if ($state -ne 'clean') {
            Add-PlanStep ('Clone ' + $ConfigUrl + ' -> ' + $ClaudeDir + ' (browser login as ' + $ConfigLogin + ' if asked)') @{
                Url = $ConfigUrl; Remote = $ConfigRemoteName; Path = $ClaudeDir
            } {
                param($d)
                & git clone -o $d.Remote $d.Url $d.Path
                if ($LASTEXITCODE -ne 0) { return 'STOP:claude_config clone failed' }
            }
        }

        # --- 4. Claude Code itself (after the clone, before its first run) ----
        $claudeCommand = Get-Command claude -ErrorAction SilentlyContinue
        if ($claudeCommand) {
            $ccVersion = (& claude --version 2>$null) -join ' '
            $ccPath = $claudeCommand.Source
            $ccMethod = 'other'
            if ($ccPath -like '*\.local\bin\*') { $ccMethod = 'native installer' }
            elseif ($ccPath -like '*npm*') { $ccMethod = 'npm' }
            $notes.Add('[ok]   Claude Code ' + $ccVersion + ' (' + $ccMethod + ': ' + $ccPath + ')')
        } else {
            Add-PlanStep 'Install Claude Code (official installer: irm https://claude.ai/install.ps1 | iex)' @{} {
                param($d)
                Invoke-RestMethod https://claude.ai/install.ps1 | Invoke-Expression
                Update-SessionPath
                $installed = Get-Command claude -ErrorAction SilentlyContinue
                if (-not $installed) { return 'WARN:claude not found on PATH yet - open a new window' }
                Write-Host ('  Claude Code ' + ((& claude --version 2>$null) -join ' '))
            }
        }
    }

    # --- report ----------------------------------------------------------------
    Write-Host ''
    foreach ($note in $notes) { Write-Host $note }
    Write-Host ''
    if ($stopped) { return }

    if ($plan.Count -gt 0) {
        Write-Host 'Planned steps:'
        $i = 1
        foreach ($step in $plan) { Write-Host ('  ' + $i + '. ' + $step.Text); $i++ }
        Write-Host ''
    } else {
        Write-Host 'Nothing to install here.'
    }

    $apply = $false
    if (-not $ccRunning) {
        if ($plan.Count -gt 0) {
            $answer = Read-Host 'Apply these steps? (y/N, N = dry run)'
            $apply = ($answer -match '^[yY]')
        } else {
            # Check mode: nothing to do here; the update and bootstrap steps ask for themselves.
            $apply = $true
        }
    }

    if (-not $apply) {
        if ($plan.Count -gt 0) { Write-Host 'Dry run - nothing changed.' }
        if (Test-Path $BootstrapPath) {
            & powershell -NoProfile -ExecutionPolicy Bypass -File $BootstrapPath -DryRun
        } else {
            Write-Host '(machine steps - F:, gitconfig, repos - are planned by setup\bootstrap.ps1 after claude_config is cloned)'
        }
        return
    }

    foreach ($step in $plan) {
        Write-Host ('-> ' + $step.Text)
        foreach ($result in @(& $step.Action $step.Data)) {
            if ($result -is [string] -and $result.StartsWith('STOP:')) {
                Write-Host ('[stop] ' + $result.Substring(5)) -ForegroundColor Red
                return
            }
            if ($result -is [string] -and $result.StartsWith('WARN:')) {
                Write-Host ('[warn] ' + $result.Substring(5)) -ForegroundColor Yellow
            }
        }
    }

    if ($claudeCommand) {
        $answer = Read-Host 'Run "claude update" to get the latest Claude Code? (y/N)'
        if ($answer -match '^[yY]') { & claude update }
    }

    if (Test-Path $BootstrapPath) {
        & powershell -NoProfile -ExecutionPolicy Bypass -File $BootstrapPath
    } else {
        Write-Host ('[warn] ' + $BootstrapPath + ' not found - machine steps skipped')
    }
}

Invoke-ClaudeAddinInstall
