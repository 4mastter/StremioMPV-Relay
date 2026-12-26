#Requires -Version 5.1
<#
.SYNOPSIS
  Quick setup: gives Stremio's own player this repo's mpv config, scripts and download relay, in seconds.

.DESCRIPTION
  Since version 5.0.28 the official Stremio app loads an mpv config of your choice. This script copies the
  config and scripts to %APPDATA%\stremio-mpv, builds relay.exe there with the C# compiler that comes with
  Windows, and points Stremio's setting (%APPDATA%\Stremio\mpv-config.txt) at it. Stremio's program files
  aren't touched, and it needs no admin rights or build tools. A config you had chosen yourself is backed up.
  At the end it starts relay.exe for a moment to see that it runs. The last line is DONE, PARTIAL (exit code 2:
  installed, but the relay can't run on this PC) or FAILED (exit code 1).
  restore.cmd undoes it. install-full.cmd is the other setup: it builds Stremio from source with a newer libmpv.

.PARAMETER WhatIf       Check everything and say what would be done, without doing it
.PARAMETER ForceConfig  Overwrite mpv.conf and script-opts even if you edited them
.PARAMETER Force        Go on when stremio-shell-ng.exe isn't Stremio's signed original
.PARAMETER Yes          Allow running outside a sandboxed shell. Agents: only after the user agreed in chat.
.PARAMETER StremioDir   Stremio install folder (default: read from the uninstall registry, else %LOCALAPPDATA%\Programs\Stremio)
.PARAMETER WorkDir      The full setup's build folder, to see whether that setup is installed (default: %USERPROFILE%\stremio-mpv-build)
.PARAMETER ConfigDir    Where the config goes (testing only)
.PARAMETER SettingsDir  Stremio's settings folder (testing only: Stremio always reads %APPDATA%\Stremio)
#>
param(
    [switch]$WhatIf,
    [switch]$ForceConfig,
    [switch]$Force,
    [switch]$Yes,
    [string]$StremioDir,
    [string]$WorkDir = "$env:USERPROFILE\stremio-mpv-build",
    [string]$ConfigDir = (Join-Path $env:APPDATA 'stremio-mpv'),
    [string]$SettingsDir = (Join-Path $env:APPDATA 'Stremio'),
    [switch]$Relaunched,
    [string]$LogFile
)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$Repo = $PSScriptRoot
. (Join-Path $Repo 'tools\ca-bundle.ps1')
. (Join-Path $Repo 'tools\player-config.ps1')
. (Join-Path $Repo 'tools\quick-setup.ps1')
$Scripts = $QuickScripts

if ($LogFile) { Start-Transcript -LiteralPath $LogFile -Append | Out-Null }
if (-not $StremioDir) { $StremioDir = Get-StremioDir }
$StremioDir = $StremioDir.TrimEnd('\'); $WorkDir = $WorkDir.TrimEnd('\'); $ConfigDir = $ConfigDir.TrimEnd('\'); $SettingsDir = $SettingsDir.TrimEnd('\')

try {
    Step "Checking Stremio"
    $exe = Join-Path $StremioDir 'stremio-shell-ng.exe'
    if (-not (Test-Path -LiteralPath $exe)) { throw "Stremio not found at $StremioDir. Install the official Windows app from https://www.stremio.com/downloads, or pass -StremioDir." }
    $ver = (Get-Item -LiteralPath $exe).VersionInfo.ProductVersion
    if ($ver -notmatch '^\d+\.\d+\.\d+$') { throw "Unexpected Stremio version '$ver'." }
    $official = Test-Official $exe
    $stateFile = Join-Path $WorkDir 'state.json'
    $state = $null
    if (Test-Path -LiteralPath $stateFile) { try { $state = Get-Content -LiteralPath $stateFile -Raw | ConvertFrom-Json } catch { } }
    if ($state -and -not $official -and (Get-FileHash -LiteralPath $exe).Hash -eq $state.exeHash) {
        throw "The full setup is already installed, and it does everything the quick one does. Nothing was changed. To update it, run install-full.cmd. To switch to the quick setup, run restore.cmd first and then install.cmd."
    }
    if ([version]$ver -lt $MinQuickVersion) {
        throw "Stremio $ver is too old for the quick setup, which needs $MinQuickVersion or later. Update Stremio (https://www.stremio.com/downloads) and run this again, or use install-full.cmd."
    }
    if (-not $official -and -not $Force) {
        throw "This stremio-shell-ng.exe isn't Stremio's signed original (a fork, or a build of your own?), so it may not read this config. Nothing was changed. Reinstall the official app, or pass -Force."
    }
    Ok "Stremio $ver at $StremioDir"

    if ($WhatIf) {
        $now = Read-Setting
        Step "What install.cmd would do"
        Ok "Copy mpv.conf and the scripts to $ConfigDir (an mpv.conf you already have there is kept)"
        Ok "Build relay\relay.exe there with Windows' own C# compiler, and export Windows' root certificates to cacert.pem"
        if ($state) { Ok "Turn off the full setup's automatic re-patching" }
        if ($now -and -not (Test-OurSetting $now)) { Ok "Back up Stremio's current mpv config setting: $now" }
        Ok "Write $ConfigDir\$QuickConf in Stremio's mpv config setting ($(Get-SettingFile))"
        Write-Host "`nNothing was changed."
        Write-Output "DONE"
        return
    }

    New-Item -ItemType Directory -Force -Path $ConfigDir, $SettingsDir | Out-Null
    if (-not $Relaunched) {
        $redirected = Test-Redirected @($ConfigDir, $SettingsDir) (Split-Path -Parent $WorkDir)
        if ($null -eq $redirected) {
            Warn "Couldn't check whether this shell is sandboxed. If you run this from an AI desktop app, double-click install.cmd yourself instead."
        } elseif ($redirected) {
            Warn "This shell's writes to %APPDATA% are redirected (sandboxed app), so Stremio wouldn't see them."
            if (-not $Yes) { throw "Double-click install.cmd yourself, or run it again with -Yes to let it run outside the sandbox." }
            $argLine = '-StremioDir ' + (ArgQ $StremioDir) + ' -WorkDir ' + (ArgQ $WorkDir) + ' -ConfigDir ' + (ArgQ $ConfigDir) + ' -SettingsDir ' + (ArgQ $SettingsDir)
            foreach ($s in 'ForceConfig', 'Force') { if ((Get-Variable $s -ValueOnly).IsPresent) { $argLine += " -$s" } }
            switch (Invoke-OutsideSandbox $PSCommandPath $argLine (Split-Path -Parent $WorkDir)) { 'DONE' { exit 0 } 'PARTIAL' { exit 2 } default { exit 1 } }
        }
    }

    # stremio updated itself and lost the full setup's patch: its re-patching would bring it back
    if ($state) {
        Remove-Item -LiteralPath $stateFile
        Remove-FullTriggers
        Ok "The full setup's automatic re-patching is off (Stremio's update had already undone the rest)"
    }

    # first, so restore.cmd can clean up after an install that was cut short
    if (-not (Read-QuickRecord)) { Save-QuickRecord $ver }
    Copy-Config
    Write-QuickConf
    Save-QuickRecord $ver

    Step "Telling Stremio to use it"
    $own = Set-QuickSetting
    Ok "Stremio's mpv config setting now points at $ConfigDir\$QuickConf"
    if ($own) {
        Warn "It was set to a config of your own: $own"
        Warn "That file is untouched, and restore.cmd puts the setting back (saved in $(Get-SettingBackup))."
        if (($own -replace '/', '\') -ne "$ConfigDir\mpv.conf") { Warn "To use its options too, add this line at the end of ${ConfigDir}\mpv.conf:  include=`"$own`"" }
    }

    if ($RelayProblem) { Show-RelayProblem } else { Write-Host "`nDone. The relay runs on this PC." -ForegroundColor Green }
    if (Get-StremioProcesses $StremioDir) { Write-Host "Next: quit Stremio (right-click its icon next to the clock, Quit; the X only hides it) and open it again." -ForegroundColor Green }
    else { Write-Host "Next: open Stremio." -ForegroundColor Green }
    Write-Host "In Settings > Player, 'Play in external player' has to be Disabled."
    Write-Host "Stremio's updates don't undo this. restore.cmd does."
    Write-Output $(if ($RelayProblem) { "PARTIAL" } else { "DONE" })
}
catch {
    Write-Host "`nERROR: $($_.Exception.Message)" -ForegroundColor Red
    Write-Output "FAILED"
    if ($LogFile) { Stop-Transcript | Out-Null }
    exit 1
}
if ($LogFile) { Stop-Transcript | Out-Null }
if ($RelayProblem) { exit 2 }
