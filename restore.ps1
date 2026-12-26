#Requires -Version 5.1
<#
.SYNOPSIS
  Undoes install.cmd (the quick setup) or install-full.cmd (the full one), whichever is installed.
.DESCRIPTION
  Quick setup: puts Stremio's mpv config setting back as it was and deletes the config, scripts and relay
  it installed, except the files you edited or added. Stremio's program files were never touched.
  Full setup: puts back Stremio's official signed files saved by install-full.ps1, and removes the
  scheduled task that would put the patch back after Stremio updates.
.PARAMETER RemoveConfig  Also delete %APPDATA%\stremio-mpv (including your edits)
.PARAMETER Yes           Don't ask before closing Stremio or deleting the config
.PARAMETER ConfigDir     The config folder (testing only)
.PARAMETER SettingsDir   Stremio's settings folder (testing only)
#>
param(
    [string]$StremioDir,
    [string]$WorkDir = "$env:USERPROFILE\stremio-mpv-build",
    [string]$ConfigDir = (Join-Path $env:APPDATA 'stremio-mpv'),
    [string]$SettingsDir = (Join-Path $env:APPDATA 'Stremio'),
    [switch]$RemoveConfig,
    [switch]$Yes
)
$ErrorActionPreference = 'Stop'
$Repo = $PSScriptRoot
. (Join-Path $Repo 'tools\player-config.ps1')
. (Join-Path $Repo 'tools\quick-setup.ps1')

function Ask($q) { if ($Yes) { return $true }; return (Read-Host "$q [y/N]") -match '^(y|yes|s|si)$' }
function Close-Stremio($running) {
    $running | ForEach-Object { [void]$_.CloseMainWindow() }
    Start-Sleep 3
    $running | Where-Object { -not $_.HasExited } | Stop-Process -Force
    Start-Sleep 2
}

if (-not $StremioDir) { $StremioDir = Get-StremioDir }
$StremioDir = $StremioDir.TrimEnd('\'); $WorkDir = $WorkDir.TrimEnd('\'); $ConfigDir = $ConfigDir.TrimEnd('\'); $SettingsDir = $SettingsDir.TrimEnd('\')

# writes from a sandboxed app (e.g. an AI desktop app) may never reach the real folders
if (Test-Redirected @((Split-Path -Parent $ConfigDir)) (Split-Path -Parent $WorkDir)) {
    Write-Host "This shell is sandboxed and its changes may not reach the real folders. Double-click restore.cmd yourself." -ForegroundColor Yellow
    exit 1
}

$quick = Test-QuickInstalled
$full = -not $quick -or (Test-Path -LiteralPath (Join-Path $WorkDir 'state.json'))

if ($quick) {
    Step "Undoing the quick setup"
    # a running relay keeps its exe locked. it ends with stremio
    if (Get-RelayProcesses) {
        $running = @(Get-StremioProcesses $StremioDir)
        if ($running -and (Ask "Stremio is running. Close it now?")) { Close-Stremio $running }
        for ($i = 0; $i -lt 20 -and (Get-RelayProcesses); $i++) { Start-Sleep -Milliseconds 500 }
        if (Get-RelayProcesses) { Write-Host "The relay is still in use. Quit Stremio from its tray icon and run this again. Nothing was changed."; exit 1 }
    }
    if (-not (Remove-QuickSetup)) { Write-Host "Close that program (or Stremio) and run restore.cmd again to delete the rest." -ForegroundColor Yellow; exit 1 }
    if (-not $full) {
        if (Get-StremioProcesses $StremioDir) { Write-Host "Done. Quit Stremio from its tray icon and open it again." -ForegroundColor Green }
        else { Write-Host "Done. Stremio works as before the install." -ForegroundColor Green }
    }
}

if ($full) {
    # first, so the task can't patch Stremio again behind the user's back
    Remove-FullTriggers

    $exe = Join-Path $StremioDir 'stremio-shell-ng.exe'
    $here = Test-Path -LiteralPath $exe
    $ver = if ($here) { (Get-Item -LiteralPath $exe).VersionInfo.ProductVersion }
    $backup = Join-Path $WorkDir "original-$ver"
    if (-not $here) {
        Remove-Item -LiteralPath (Join-Path $WorkDir 'state.json') -ErrorAction SilentlyContinue
        Write-Host "Stremio isn't installed in $StremioDir. Nothing to restore." -ForegroundColor Green
    } elseif (Test-Official $exe) {
        Remove-Item -LiteralPath (Join-Path $WorkDir 'state.json') -ErrorAction SilentlyContinue
        Write-Host "Stremio $ver is already the official signed build (probably updated itself). Nothing to restore." -ForegroundColor Green
    } elseif (-not ((Test-Official "$backup\stremio-shell-ng.exe") -and (Test-Official "$backup\libmpv-2.dll"))) {
        Write-Host "No official backup for Stremio $ver in $backup." -ForegroundColor Yellow
        Write-Host "Reinstall the official app from https://www.stremio.com/downloads to get the original files back."
        exit 1
    } else {
        $running = @(Get-StremioProcesses $StremioDir)
        if ($running -and -not (Ask "Stremio is running. Close it now?")) { Write-Host "Close Stremio and run this again."; exit 1 }
        # before stremio closes: the re-patch check waiting for this stremio wakes up then, and without
        # state.json it leaves the restored files alone
        Remove-Item -LiteralPath (Join-Path $WorkDir 'state.json') -ErrorAction SilentlyContinue
        if ($running) { Close-Stremio $running }
        Copy-Item -LiteralPath "$backup\stremio-shell-ng.exe" -Destination $exe -Force
        Copy-Item -LiteralPath "$backup\libmpv-2.dll" -Destination (Join-Path $StremioDir 'libmpv-2.dll') -Force
        Write-Host "Official Stremio $ver restored (signature: $((Get-AuthenticodeSignature -LiteralPath $exe).Status))." -ForegroundColor Green
    }
}

if ($RemoveConfig -and (Test-Path -LiteralPath $ConfigDir)) {
    if (Ask "Delete $ConfigDir, including your edits?") {
        Remove-Item -LiteralPath $ConfigDir -Recurse -Force -ErrorAction SilentlyContinue
        Write-Host "Removed $ConfigDir"
    }
}
