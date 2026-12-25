#Requires -Version 5.1

param(
    [string]$RepoPath = (Join-Path $env:USERPROFILE 'dotfiles')
)

$ErrorActionPreference = 'Stop'

$taskName = 'dotfiles-autoupdate'
$installDir = Join-Path $env:LOCALAPPDATA 'dotfiles-autoupdate'
$script = Join-Path $installDir 'dotfiles-autoupdate.ps1'

if (-not (Get-Command git -ErrorAction SilentlyContinue)) {
    throw 'git not found in PATH. Install Git for Windows first.'
}
if (-not (Test-Path -LiteralPath (Join-Path $RepoPath '.git'))) {
    throw "$RepoPath is not a git working tree. Pass -RepoPath."
}
$RepoPath = (Resolve-Path -LiteralPath $RepoPath).Path.TrimEnd('\')

New-Item -ItemType Directory -Path $installDir -Force | Out-Null
Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'dotfiles-autoupdate.ps1') -Destination $script -Force
Write-Host "installed: $script"

$now = Get-Date
$firstRun = $now.Date.AddHours($now.Hour).AddMinutes([math]::Floor($now.Minute / 30) * 30 + 30)

# Launching powershell.exe directly flashes a console window even with -WindowStyle Hidden, so go through conhost --headless.
$arguments = "--headless powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File `"$script`" -RepoPath `"$RepoPath`""
$action = New-ScheduledTaskAction -Execute 'conhost.exe' -Argument $arguments
$trigger = New-ScheduledTaskTrigger -Once -At $firstRun -RepetitionInterval (New-TimeSpan -Minutes 30)
$settings = New-ScheduledTaskSettingsSet `
    -MultipleInstances IgnoreNew `
    -ExecutionTimeLimit (New-TimeSpan -Minutes 5) `
    -AllowStartIfOnBatteries `
    -DontStopIfGoingOnBatteries
$principal = New-ScheduledTaskPrincipal -UserId "$env:USERDOMAIN\$env:USERNAME" -LogonType Interactive

Register-ScheduledTask -TaskName $taskName -Action $action -Trigger $trigger -Settings $settings -Principal $principal -Force | Out-Null
Write-Host "registered task: $taskName (every 30 minutes, first run at $firstRun)"
