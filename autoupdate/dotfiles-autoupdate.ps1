#Requires -Version 5.1

param(
    [Parameter(Mandatory)][string]$RepoPath,
    [string]$LogPath = (Join-Path $env:LOCALAPPDATA 'dotfiles-autoupdate\autoupdate.log')
)

$ErrorActionPreference = 'Continue'
$env:GIT_TERMINAL_PROMPT = '0'
$env:GIT_OPTIONAL_LOCKS = '0'

$logMaxBytes = 1MB

function Write-Log([string]$Message) {
    $dir = Split-Path -Parent $LogPath
    if (-not (Test-Path -LiteralPath $dir)) {
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
    }
    if ((Test-Path -LiteralPath $LogPath) -and ((Get-Item -LiteralPath $LogPath).Length -gt $logMaxBytes)) {
        Move-Item -LiteralPath $LogPath -Destination "$LogPath.old" -Force
    }
    Add-Content -LiteralPath $LogPath -Encoding UTF8 -Value ("{0} {1}" -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Message)
}

# For commands whose failure message goes to the log. In Windows PowerShell 5.1, stderr lines
# become ErrorRecord objects with 2>&1, so convert them to strings.
function Invoke-Git {
    $output = & git -C $RepoPath @args 2>&1 | ForEach-Object { "$_" }
    $script:gitExit = $LASTEXITCODE
    $output
}

# For commands whose stdout is used as a value; stderr must not mix into it.
function Read-Git {
    $output = & git -C $RepoPath @args 2>$null
    $script:gitExit = $LASTEXITCODE
    $output
}

function Stop-Skip([string]$Reason) {
    Write-Log "skip: $Reason"
    exit 0
}

$result = Invoke-Git fetch --quiet origin master
if ($gitExit -ne 0) {
    Write-Log "fetch failed (exit $gitExit): $($result -join ' ')"
    exit 1
}

$branch = (Read-Git symbolic-ref --quiet --short HEAD | Select-Object -First 1)
if ($gitExit -ne 0) { $branch = $null }
if ($branch -and $branch -ne 'master') {
    Stop-Skip "on branch $branch"
}

# HEAD is detached during rebase and bisect, so detached alone does not tell whether work is in progress.
$gitDir = (Read-Git rev-parse --absolute-git-dir | Select-Object -First 1)
foreach ($name in 'rebase-merge', 'rebase-apply', 'MERGE_HEAD', 'CHERRY_PICK_HEAD', 'REVERT_HEAD', 'BISECT_LOG') {
    if (Test-Path -LiteralPath (Join-Path $gitDir $name)) {
        Stop-Skip "$name exists (operation in progress)"
    }
}

$status = Read-Git status --porcelain --untracked-files=no
if ($status) {
    Stop-Skip 'uncommitted changes in tracked files'
}

$head = (Read-Git rev-parse HEAD | Select-Object -First 1)
$target = (Read-Git rev-parse refs/remotes/origin/master | Select-Object -First 1)
if ($gitExit -ne 0) {
    Write-Log "refs/remotes/origin/master not found (exit $gitExit)"
    exit 1
}
if ($head -eq $target) {
    exit 0
}

$null = Read-Git merge-base --is-ancestor $head $target
if ($gitExit -ne 0) {
    Stop-Skip "HEAD $($head.Substring(0, 7)) is not an ancestor of origin/master"
}

if ($branch) {
    $result = Invoke-Git merge --quiet --ff-only refs/remotes/origin/master
} else {
    $result = Invoke-Git switch --quiet --detach refs/remotes/origin/master
}
if ($gitExit -ne 0) {
    Write-Log "update failed (exit $gitExit): $($result -join ' ')"
    exit 1
}
Write-Log "updated: $($head.Substring(0, 7)) -> $($target.Substring(0, 7))"
