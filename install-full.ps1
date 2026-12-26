#Requires -Version 5.1
<#
.SYNOPSIS
  Patches your local Stremio (Windows desktop, stremio-shell-ng) so its built-in player loads your own
  mpv config and scripts from %APPDATA%\stremio-mpv, and swaps in a newer libmpv build.

.DESCRIPTION
  Nothing from Stremio or mpv is redistributed. The script clones Stremio's source for the exact version
  you have installed, applies a 7-line patch (patch\config-loading.rs.txt), builds it on your PC, downloads
  a pinned libmpv build from shinchiro's Windows builds (the ones mpv.io links to) and checks its SHA-256,
  backs up Stremio's official signed files and installs. Run it again after every Stremio update; when
  nothing changed it only refreshes the config. install.cmd is the quick setup, which most people want: it
  uses the official Stremio 5.0.28 or later as it is.

.PARAMETER StremioDir     Stremio install folder (default: read from the uninstall registry, else %LOCALAPPDATA%\Programs\Stremio)
.PARAMETER WorkDir        Build folder (default: %USERPROFILE%\stremio-mpv-build). Holds the backup of the official files.
.PARAMETER MpvTag         'pinned' (default, config\mpv-pin.json), 'latest' or a shinchiro release tag
.PARAMETER AllowUnpinned  Accept a libmpv build that isn't the pinned one (checked only against GitHub's checksum)
.PARAMETER Yes            Don't ask (install tools, close Stremio). Agents: only after the user agreed in chat.
.PARAMETER BuildOnly      Build and download only; don't touch Stremio or the config
.PARAMETER ForceConfig    Overwrite mpv.conf and script-opts even if you edited them
.PARAMETER Force          Rebuild and reinstall even if already patched; allow overwriting a non-official exe
.PARAMETER NoLaunch       Don't start Stremio at the end
.PARAMETER NeverClose     If Stremio is running when the files must be replaced, stop without changing anything instead of closing it
.PARAMETER NoAutoPatch    Don't register the scheduled task that puts the patch back after Stremio updates (tools\autopatch-task.ps1)
.PARAMETER Unattended     For tools\autopatch.ps1: never install or modify build tools, skip the sandbox probe, and stop if state.json is missing (restored)
.PARAMETER ConfigDir      Where to copy the config (testing only: the patched player always reads %APPDATA%\stremio-mpv)
.PARAMETER SettingsDir    Stremio's settings folder, where the quick setup's link is removed (testing only)
#>
param(
    [string]$StremioDir,
    [string]$WorkDir = "$env:USERPROFILE\stremio-mpv-build",
    [string]$MpvTag = 'pinned',
    [switch]$AllowUnpinned,
    [switch]$Yes,
    [switch]$BuildOnly,
    [switch]$ForceConfig,
    [switch]$Force,
    [switch]$NoLaunch,
    [switch]$NeverClose,
    [switch]$NoAutoPatch,
    [switch]$Unattended,
    [string]$ConfigDir = (Join-Path $env:APPDATA 'stremio-mpv'),
    [string]$SettingsDir = (Join-Path $env:APPDATA 'Stremio'),
    [switch]$Relaunched,
    [string]$LogFile
)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$Repo = $PSScriptRoot
$MinVersion = [version]'5.0.24'        # first release with stremio's own security and reconnect fixes
$KnownShellCommits = @{ '5.0.26' = 'e13a0912b287f90283db63d5359dda805154bf32' }
$Toolchain = 'stable-x86_64-pc-windows-msvc'
$SystemTar = Join-Path $env:SystemRoot 'System32\tar.exe'
. (Join-Path $Repo 'tools\ca-bundle.ps1')
. (Join-Path $Repo 'tools\app-copy.ps1')
. (Join-Path $Repo 'tools\player-config.ps1')
. (Join-Path $Repo 'tools\quick-setup.ps1')
$Scripts = $AllScripts

function Ask($q) {
    if ($Yes) { return $true }
    return (Read-Host "    $q [y/N]") -match '^(y|yes|s|si)$'
}

function Update-SessionPath {
    $env:Path = (@("$env:USERPROFILE\.cargo\bin", "$env:ProgramFiles\Git\cmd", "$env:LOCALAPPDATA\Programs\Git\cmd",
        [Environment]::GetEnvironmentVariable('Path', 'Machine'), [Environment]::GetEnvironmentVariable('Path', 'User')) -join ';')
}

function Get-PeMachine([string]$path) {
    $fs = [IO.File]::OpenRead($path)
    try {
        $br = New-Object IO.BinaryReader($fs)
        $fs.Position = 0x3C; $fs.Position = $br.ReadInt32() + 4
        return $br.ReadUInt16()
    } finally { $fs.Dispose() }
}

# writes a whole new file next to the old one and swaps it in, so a shutdown leaves the old or the new one
function Set-FileAtomic([string]$src, [string]$dst) {
    $tmp = "$dst.new"
    Copy-Item -LiteralPath $src -Destination $tmp -Force
    if (Test-Path -LiteralPath $dst) { [IO.File]::Replace($tmp, $dst, [NullString]::Value) } else { [IO.File]::Move($tmp, $dst) }
}
function Write-State([hashtable]$s) { Write-TextAtomic (Join-Path $WorkDir 'state.json') ($s | ConvertTo-Json) }

function Expand-Mpv([string]$archive, [string]$dest) {
    if (Test-Path -LiteralPath $dest) { Remove-Item -LiteralPath $dest -Recurse -Force }
    New-Item -ItemType Directory -Force -Path $dest | Out-Null
    if ((Test-Path $SystemTar) -and ((& $SystemTar --version) -match 'liblzma')) {
        if ((Run $SystemTar @('-xf', $archive, '-C', $dest, 'libmpv-2.dll', 'include/mpv/client.h')) -eq 0) { return }
    }
    $7z = @("$env:ProgramFiles\7-Zip\7z.exe", "${env:ProgramFiles(x86)}\7-Zip\7z.exe") | Where-Object { Test-Path $_ } | Select-Object -First 1
    if (-not $7z) { throw "Windows' tar can't open .7z files on this Windows build. Install 7-Zip (winget install 7zip.7zip) and run again." }
    if ((Run $7z @('x', '-y', "-o$dest", $archive, 'libmpv-2.dll', 'include\mpv\client.h')) -ne 0) { throw "Couldn't extract $archive." }
}

# when winget is missing or fails (older windows 10, a broken store source), each build tool comes from
# its publisher's own download, checked before it runs: git and the vs build tools by their authenticode
# signer, rustup-init (unsigned) by the sha-256 that static.rust-lang.org publishes next to it
function Save-Download([string]$url, [string]$name, [string]$dir = (Join-Path $WorkDir 'downloads')) {
    New-Item -ItemType Directory -Force -Path $dir | Out-Null
    $file = Join-Path $dir $name
    Remove-Item -LiteralPath "$file.part" -ErrorAction SilentlyContinue
    # windows' own curl resumes where a dropped connection stopped (static.rust-lang.org's cdn cut
    # rustup-init.exe off at about 10 MB in testing); its --retry-all-errors needs curl 7.71 or later
    $curl = Join-Path $env:SystemRoot 'System32\curl.exe'
    $done = $false
    if (Test-Path -LiteralPath $curl) {
        $old = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
        $null = & $curl -sS -L --fail --retry 5 --retry-all-errors --retry-delay 2 -C - -A 'StremioMPV-Relay-installer' -o "$file.part" $url 2>&1
        $done = ($LASTEXITCODE -eq 0)
        $ErrorActionPreference = $old
    }
    for ($i = 1; -not $done; $i++) {
        try {
            Invoke-WebRequest $url -OutFile "$file.part" -UseBasicParsing -Headers @{ 'User-Agent' = 'StremioMPV-Relay-installer' }
            $done = $true
        } catch { if ($i -ge 3) { throw "Couldn't download $name from $url ($($_.Exception.Message))." }; Start-Sleep 3 }
    }
    Move-Item -LiteralPath "$file.part" -Destination $file -Force
    return $file
}
function Assert-Signer([string]$file, [string]$signer) {
    $s = Get-AuthenticodeSignature -LiteralPath $file
    if ($s.Status -ne 'Valid' -or $s.SignerCertificate.Subject -notlike "CN=$signer,*") {
        Remove-Item -LiteralPath $file -ErrorAction SilentlyContinue
        throw "$(Split-Path $file -Leaf) isn't signed by $signer. Not running it."
    }
}
function Get-DirectInstaller([string]$id) {
    switch ($id) {
        'Git.Git' {
            $rel = Invoke-RestMethod 'https://api.github.com/repos/git-for-windows/git/releases/latest' -Headers @{ 'User-Agent' = 'StremioMPV-Relay-installer' }
            $a = $rel.assets | Where-Object { $_.name -match '^Git-[\d.]+-64-bit\.exe$' } | Select-Object -First 1
            if (-not $a) { throw "No 64-bit installer in Git for Windows' latest release." }
            if ($a.browser_download_url -notlike 'https://github.com/git-for-windows/git/releases/download/*') { throw "Unexpected download URL $($a.browser_download_url)." }
            $f = Save-Download $a.browser_download_url $a.name
            if ($a.digest -and $a.digest -ne ('sha256:' + (Get-FileHash -LiteralPath $f).Hash.ToLower())) { Remove-Item -LiteralPath $f; throw "Checksum wrong for $($a.name)." }
            Assert-Signer $f 'Johannes Schindelin'
            # /CURRENTUSER installs to %LOCALAPPDATA%\Programs\Git without admin rights
            return @{ File = $f; Args = '/VERYSILENT /NORESTART /NOCANCEL /SP- /SUPPRESSMSGBOXES /CURRENTUSER' }
        }
        'Rustlang.Rustup' {
            $url = 'https://static.rust-lang.org/rustup/dist/x86_64-pc-windows-msvc/rustup-init.exe'
            $f = Save-Download $url 'rustup-init.exe'
            $sum = (Invoke-WebRequest "$url.sha256" -UseBasicParsing).Content
            if ($sum -is [byte[]]) { $sum = [Text.Encoding]::ASCII.GetString($sum) }
            if (("$sum".Trim() -split '\s+')[0] -ne (Get-FileHash -LiteralPath $f).Hash.ToLower()) { Remove-Item -LiteralPath $f; throw "Checksum wrong for rustup-init.exe." }
            return @{ File = $f; Args = '-y --default-toolchain none --profile minimal' }
        }
        'Microsoft.VisualStudio.2022.BuildTools' {
            $f = Save-Download 'https://aka.ms/vs/17/release/vs_BuildTools.exe' 'vs_BuildTools.exe'
            Assert-Signer $f 'Microsoft Corporation'
            # windows asks for admin rights itself (one uac prompt)
            return @{ File = $f; Args = '--quiet --wait --norestart --nocache --add Microsoft.VisualStudio.Workload.VCTools --includeRecommended' }
        }
        default { throw "No direct download for $id." }
    }
}

# ---------------------------------------------------------------------------------------------- setup
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
try { [Net.WebRequest]::DefaultWebProxy.Credentials = [Net.CredentialCache]::DefaultNetworkCredentials } catch { }
if ($LogFile) { Start-Transcript -LiteralPath $LogFile -Append | Out-Null }

if (-not $StremioDir) { $StremioDir = Get-StremioDir }
$StremioDir = $StremioDir.TrimEnd('\'); $WorkDir = $WorkDir.TrimEnd('\'); $ConfigDir = $ConfigDir.TrimEnd('\'); $SettingsDir = $SettingsDir.TrimEnd('\')

try {
    if ($MpvTag -notmatch '^(pinned|latest|\d{8})$') { throw "-MpvTag must be 'pinned', 'latest' or a shinchiro tag like 20261019." }
    if (-not [Environment]::Is64BitProcess) { throw "Run this from 64-bit PowerShell." }
    $principal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
    # with uac turned off every process is elevated, so there's no normal window to ask for
    $uacOn = (Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System' -ErrorAction SilentlyContinue).EnableLUA -ne 0
    if ($uacOn -and $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
        throw "Don't run this as administrator: run install-full.cmd from a normal window (installers ask for elevation themselves)."
    }

    # ------------------------------------------------------------------------------------- sandbox
    # an unattended run comes from autopatch.ps1, which a scheduled task or the player starts outside any sandbox
    if (-not $Relaunched -and -not $BuildOnly -and -not $Unattended) {
        New-Item -ItemType Directory -Force -Path $WorkDir | Out-Null
        $redirected = Test-Redirected @($env:APPDATA, $StremioDir) $WorkDir
        if ($null -eq $redirected) {
            Warn "Couldn't check whether this shell is sandboxed. If you run this from an AI desktop app, run install-full.cmd yourself instead."
        } elseif ($redirected) {
            Warn "This shell's writes to %APPDATA% are redirected (sandboxed app), so the installer must run outside it."
            if (-not $Yes) {
                throw "The outside run can't show prompts. It may install Git, Rust and VS Build Tools with winget (accepting their licenses) and close Stremio. Confirm that with the user, then run again with -Yes."
            }
            $argLine = '-StremioDir ' + (ArgQ $StremioDir) + ' -WorkDir ' + (ArgQ $WorkDir) + " -MpvTag $MpvTag -ConfigDir " + (ArgQ $ConfigDir) + ' -SettingsDir ' + (ArgQ $SettingsDir)
            foreach ($s in 'AllowUnpinned', 'ForceConfig', 'Force', 'NoLaunch', 'NeverClose', 'NoAutoPatch', 'Unattended') { if ((Get-Variable $s -ValueOnly).IsPresent) { $argLine += " -$s" } }
            $result = Invoke-OutsideSandbox $PSCommandPath $argLine $WorkDir
            if ($result -ne 'DONE') { exit 1 }
            return
        }
    }

    # ------------------------------------------------------------------------------------- stremio
    Step "Checking Stremio"
    $exe = Join-Path $StremioDir 'stremio-shell-ng.exe'
    $dllPath = Join-Path $StremioDir 'libmpv-2.dll'
    if (-not (Test-Path -LiteralPath $exe)) { throw "Stremio not found at $StremioDir. Install the official Windows app from stremio.com or pass -StremioDir." }
    $machine = Get-PeMachine $exe
    if ($machine -ne 0x8664) { throw ("This Stremio isn't the x64 build (PE machine 0x{0:X4}). Only x64 is supported." -f $machine) }
    $ver = (Get-Item -LiteralPath $exe).VersionInfo.ProductVersion
    if ($ver -notmatch '^\d+\.\d+\.\d+$') { throw "Unexpected Stremio version '$ver'." }
    if ([version]$ver -lt $MinVersion) { throw "Stremio $ver is too old: update Stremio (5.0.24 or later) first." }
    Ok "Stremio $ver at $StremioDir"
    if (-not $Relaunched) { New-Item -ItemType Directory -Force -Path $WorkDir | Out-Null }
    $stateFile = Join-Path $WorkDir 'state.json'
    $state = $null
    if (Test-Path -LiteralPath $stateFile) {
        try { $state = Get-Content -LiteralPath $stateFile -Raw | ConvertFrom-Json } catch { Warn "Ignoring unreadable state.json." }
    }
    # restore.cmd deletes state.json first: an automatic run that finds none must not patch again
    if ($Unattended -and -not $state) { throw "No state.json (Stremio was restored or never installed): not patching automatically." }
    $ours = $state -and $state.version -eq $ver -and (Get-FileHash -LiteralPath $exe).Hash -eq $state.exeHash
    $official = Test-Official $exe
    if (-not $official -and -not $ours -and -not $Force) {
        throw "This stremio-shell-ng.exe is neither Stremio's signed original nor one this installer built (a fork?). Not overwriting it. Reinstall the official app, or pass -Force."
    }
    if ((Get-SmartAppControl) -eq 1) {
        Warn "Smart App Control is on: Windows may block the locally built Stremio and libmpv."
        if (-not (Ask "Continue anyway?")) { throw "Aborted." }
    }

    # re-patching after stremio updates: scripts\stremio-autopatch.lua starts tools\autopatch.ps1 with
    # stremio (it finds it through autopatch-path.txt) and a scheduled task checks once at logon
    function Register-AutoPatch {
        if ($NoAutoPatch -or $ConfigDir -ne (Join-Path $env:APPDATA 'stremio-mpv')) { return }
        Step "Automatic re-patching after Stremio updates"
        # autopatch.ps1 reads state.json from the default build folder
        if ($WorkDir -ne "$env:USERPROFILE\stremio-mpv-build") {
            Warn "Automatic re-patching needs the default -WorkDir; skipped. Run install-full.cmd again after every Stremio update."
            return
        }
        $pathFile = Join-Path $ConfigDir 'autopatch-path.txt'
        if (-not (Ask "Put the patch back by itself after Stremio updates (a check that waits for each Stremio session to end, and one at logon; as you, no admin)?")) {
            Remove-Item -LiteralPath $pathFile -ErrorAction SilentlyContinue
            try { $null = & (Join-Path $Repo 'tools\autopatch-task.ps1') -Remove } catch { }
            Ok "Off: run install-full.cmd again after every Stremio update."
            return
        }
        # the check runs from a copy of this program (see tools\app-copy.ps1), so later changes to this
        # folder reach the player only when install-full.cmd is run again
        $from = $Repo
        $app = Get-AppDir
        if ([IO.Path]::GetFullPath($Repo).TrimEnd('\') -ne [IO.Path]::GetFullPath($app).TrimEnd('\')) {
            try {
                Copy-AppFiles -From $Repo -To $app
                $from = $app
                Ok "Program copied to ${app}: the check runs from that copy"
            } catch { Warn "Couldn't copy the program to $app ($($_.Exception.Message)). The check runs from $Repo instead: keep that folder." }
        }
        # utf-8 without a bom, which the player script reads as is
        Write-TextAtomic $pathFile (Join-Path $from 'tools\autopatch.ps1')
        Ok "autopatch-path.txt written: the player starts the check with Stremio"
        try { Ok (& (Join-Path $from 'tools\autopatch-task.ps1')) }
        catch { Warn "Couldn't register the scheduled task ($($_.Exception.Message)); the check that starts with Stremio still works." }
    }

    $pin = Get-Content -LiteralPath "$Repo\config\mpv-pin.json" -Raw | ConvertFrom-Json
    $wantedTag = if ($MpvTag -eq 'pinned') { $pin.tag } else { $MpvTag }
    if (-not $BuildOnly -and -not $Force -and $ours -and (Get-FileHash -LiteralPath $dllPath).Hash -eq $state.dllHash -and
        ($wantedTag -eq 'latest' -or $wantedTag -eq $state.mpvTag)) {
        Ok "Stremio $ver is already patched."
        Remove-QuickLink
        Copy-Config
        Register-AutoPatch
        if ($RelayProblem) { Show-RelayProblem }
        if (Get-StremioProcesses $StremioDir) { Warn "Stremio is running: close it fully and start it again so the player loads this config." }
        Write-Output "DONE"
        return
    }

    # ------------------------------------------------------------------------------------- tools
    Step "Checking build tools"
    Update-SessionPath
    $vswhere = "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe"
    function Has-Msvc { (Test-Path $vswhere) -and [bool](& $vswhere -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath) }
    function Has-WinSdk {
        $root = (Get-ItemProperty 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows Kits\Installed Roots' -ErrorAction SilentlyContinue).KitsRoot10
        [bool]($root -and (Get-ChildItem "$root\bin\*\x64\rc.exe" -ErrorAction SilentlyContinue))
    }
    $canTar = (Test-Path $SystemTar) -and ((& $SystemTar --version) -match 'liblzma')
    $Has7z = { (Test-Path "$env:ProgramFiles\7-Zip\7z.exe") -or (Test-Path "${env:ProgramFiles(x86)}\7-Zip\7z.exe") }
    $missing = @()
    if (-not (Get-Command git -ErrorAction SilentlyContinue)) { $missing += @{ n = 'Git'; id = 'Git.Git'; o = $null; ok = { [bool](Get-Command git -ErrorAction SilentlyContinue) } } }
    if (-not (Get-Command rustup -ErrorAction SilentlyContinue)) { $missing += @{ n = 'Rust (rustup)'; id = 'Rustlang.Rustup'; o = $null; ok = { [bool](Get-Command rustup -ErrorAction SilentlyContinue) } } }
    if (-not (Has-Msvc) -or -not (Has-WinSdk)) {
        $missing += @{ n = 'Visual Studio 2022 Build Tools (C++ and Windows SDK)'; id = 'Microsoft.VisualStudio.2022.BuildTools'
                       o = '--quiet --wait --norestart --nocache --add Microsoft.VisualStudio.Workload.VCTools --includeRecommended'
                       ok = { (Has-Msvc) -and (Has-WinSdk) } }
    }
    if (-not $canTar -and -not (& $Has7z)) { $missing += @{ n = '7-Zip'; id = '7zip.7zip'; o = $null; ok = $Has7z } }
    if ($missing -and $Unattended) { throw "Missing: $($missing.n -join ', '). Run install-full.cmd to install them." }
    $winget = [bool](Get-Command winget -ErrorAction SilentlyContinue)
    $rebootNeeded = $false
    foreach ($m in $missing) {
        if (-not (Ask "$($m.n) is missing. Install it (with winget, or its publisher's installer if winget can't), accepting its license?")) { throw "$($m.n) is required." }
        if ($winget) {
            $wargs = @('install', '--id', $m.id, '--exact', '--silent', '--accept-source-agreements', '--accept-package-agreements')
            if ($m.o) { $wargs += @('--override', $m.o) }
            $rc = Run winget $wargs
            Update-SessionPath
            if (& $m.ok) { continue }
            Warn "winget returned $rc for $($m.n)."
        } else { Warn "winget isn't available on this PC." }
        if ($m.id -eq '7zip.7zip') { throw "Windows' tar can't open .7z files on this Windows build. Install 7-Zip from https://www.7-zip.org and run again." }
        Warn "Downloading $($m.n) from its publisher instead."
        $d = Get-DirectInstaller $m.id
        $p = Start-Process -FilePath $d.File -ArgumentList $d.Args -Wait -PassThru
        if ($p.ExitCode -eq 3010) { $rebootNeeded = $true }
        elseif ($p.ExitCode -ne 0) { Warn "$(Split-Path $d.File -Leaf) returned $($p.ExitCode); checking whether $($m.n) is usable anyway." }
        Update-SessionPath
    }
    foreach ($c in 'git', 'rustup') {
        if (-not (Get-Command $c -ErrorAction SilentlyContinue)) { throw "$c isn't on PATH yet. Open a new window and run install-full.cmd again." }
    }
    if ((-not (Has-Msvc) -or -not (Has-WinSdk)) -and (Test-Path $vswhere) -and -not $Unattended) {
        $vsPath = & $vswhere -products * -latest -property installationPath
        if ($vsPath) {
            Warn "Adding the C++ tools and Windows SDK to $vsPath"
            Run "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\setup.exe" @('modify', '--installPath', $vsPath, '--add',
                'Microsoft.VisualStudio.Component.VC.Tools.x86.x64', '--add', 'Microsoft.VisualStudio.Component.Windows11SDK.26100',
                '--quiet', '--norestart') | Out-Null
        }
    }
    if (-not (Has-Msvc) -or -not (Has-WinSdk)) {
        throw "C++ build tools or the Windows SDK are still missing. $(if ($rebootNeeded) { 'The Build Tools installer asked for a reboot: reboot' } else { 'Reboot if an installer asked to' }), then run again."
    }
    if (-not ((& rustup toolchain list) -match "^$([regex]::Escape($Toolchain))")) {
        if ((Run rustup @('toolchain', 'install', $Toolchain, '--profile', 'minimal')) -ne 0) { throw "rustup couldn't install $Toolchain." }
    }
    $env:RUSTUP_TOOLCHAIN = $Toolchain
    Ok "git, $((& cargo --version) -join ''), MSVC and Windows SDK ready"

    # ------------------------------------------------------------------------------------- source + patch
    Step "Getting Stremio $ver source"
    $tags = @(& git ls-remote --tags --refs https://github.com/Stremio/stremio-shell-ng.git) -replace '^.*refs/tags/', ''
    $tag = if ($tags -contains "v$ver") { "v$ver" } else { $tags | Where-Object { $_ -like "v$ver-*" } | Select-Object -First 1 }
    if (-not $tag) { throw "Stremio $ver has no matching tag in Stremio/stremio-shell-ng yet. Try again later." }
    $src = Join-Path $WorkDir "shell-$ver"
    if ((Test-Path -LiteralPath $src) -and -not (Test-Path -LiteralPath "$src\Cargo.toml")) { Remove-Item -LiteralPath $src -Recurse -Force }
    if (-not (Test-Path -LiteralPath "$src\Cargo.toml")) {
        # cloned next to it and renamed when complete, so a clone cut short (shutdown) is never mistaken for a good one
        $partial = "$src.partial"
        if (Test-Path -LiteralPath $partial) { Remove-Item -LiteralPath $partial -Recurse -Force }
        if ((Run git @('-c', 'advice.detachedHead=false', 'clone', '--quiet', '--depth', '1', '--branch', $tag, 'https://github.com/Stremio/stremio-shell-ng.git', $partial)) -ne 0) {
            throw "Couldn't clone $tag of Stremio/stremio-shell-ng."
        }
        Move-Item -LiteralPath $partial -Destination $src
    }
    $head = ((& git -C $src rev-parse HEAD) -join '').Trim()
    if ($KnownShellCommits[$ver] -and $head -ne $KnownShellCommits[$ver] -and -not $Force) {
        throw "$tag now points to $head, not the reviewed commit $($KnownShellCommits[$ver]). Stopping."
    }
    if (-not (Select-String -LiteralPath "$src\Cargo.toml" -Pattern "^version = `"$([regex]::Escape($ver))`"" -Quiet)) {
        Warn "Cargo.toml in $tag doesn't say version $ver; building it anyway."
    }
    Ok "$tag ($head)"

    Step "Applying patch"
    & (Join-Path $Repo 'tools\apply-patch.ps1') -Source $src

    Step "Building (first time takes a few minutes)"
    $env:CARGO_TARGET_DIR = Join-Path $WorkDir 'target'
    Push-Location -LiteralPath $src
    try {
        if ((Run cargo @('build', '--release', '--locked', '--target', 'x86_64-pc-windows-msvc')) -ne 0) {
            Warn "Build with --locked failed; retrying without it."
            if ((Run cargo @('build', '--release', '--target', 'x86_64-pc-windows-msvc')) -ne 0) { throw "cargo build failed." }
        }
    } finally { Pop-Location }
    $built = Join-Path $env:CARGO_TARGET_DIR 'x86_64-pc-windows-msvc\release\stremio-shell-ng.exe'
    Ok $built

    # ------------------------------------------------------------------------------------- libmpv
    Step "Getting libmpv"
    $wantTag = $wantedTag
    $hdr = @{ 'User-Agent' = 'StremioMPV-Relay-installer' }
    if ($env:GITHUB_TOKEN) { $hdr.Authorization = "Bearer $env:GITHUB_TOKEN" }
    $mpvDir = Join-Path $WorkDir "libmpv-$wantTag"
    $pinned = ($wantTag -eq $pin.tag)
    $archive = if ($pinned) { Join-Path $mpvDir $pin.asset } else { $null }
    $cachedOk = $pinned -and (Test-Path -LiteralPath $archive) -and ((Get-FileHash -LiteralPath $archive -Algorithm SHA256).Hash.ToLower() -eq $pin.sha256)
    if ($pinned -and -not $cachedOk) {
        # the pinned build's name and sha-256 are in mpv-pin.json, so github's api (and its hourly limit per
        # address) isn't needed. shinchiro's github releases keep about 30 builds; once the pinned one is
        # gone from there it comes from the mirror the pin names, checked against the same sha-256
        $sources = @("https://github.com/shinchiro/mpv-winbuild-cmake/releases/download/$($pin.tag)/$($pin.asset)")
        if ($pin.mirror) {
            if ($pin.mirror -notlike 'https://downloads.sourceforge.net/project/mpv-player-windows/*') { throw "Unexpected mirror URL $($pin.mirror) in mpv-pin.json." }
            $sources += $pin.mirror
        }
        $problems = @()
        foreach ($u in $sources) {
            $from = ([uri]$u).Host
            try {
                $got = Save-Download $u "$($pin.asset).download" $mpvDir
                if ((Get-FileHash -LiteralPath $got -Algorithm SHA256).Hash.ToLower() -eq $pin.sha256) {
                    Move-Item -LiteralPath $got -Destination $archive -Force
                    $cachedOk = $true
                    break
                }
                Remove-Item -LiteralPath $got -ErrorAction SilentlyContinue
                $problems += "${from}: the file doesn't match the pinned SHA-256"
            } catch { $problems += "${from}: $($_.Exception.Message)" }
        }
        if (-not $cachedOk) {
            throw "Couldn't get the pinned libmpv build $($pin.tag) ($($problems -join '; ')). If it's gone (shinchiro's GitHub releases keep about 30 builds), update this repo, or run with -MpvTag latest -AllowUnpinned."
        }
    }
    if (-not $cachedOk) {
        $api = if ($wantTag -eq 'latest') { 'https://api.github.com/repos/shinchiro/mpv-winbuild-cmake/releases/latest' }
               else { "https://api.github.com/repos/shinchiro/mpv-winbuild-cmake/releases/tags/$wantTag" }
        try { $rel = Invoke-RestMethod $api -Headers $hdr }
        catch { throw "Couldn't query shinchiro's releases: $($_.Exception.Message)" }
        $asset = $rel.assets | Where-Object { $_.name -match '^mpv-dev-x86_64-\d{8}-git-[0-9a-f]+\.7z$' } | Select-Object -First 1
        if (-not $asset) { throw "No mpv-dev-x86_64 build in shinchiro release $($rel.tag_name)." }
        if ($asset.browser_download_url -notlike 'https://github.com/shinchiro/mpv-winbuild-cmake/releases/download/*') { throw "Unexpected download URL $($asset.browser_download_url)." }
        $pinned = ($rel.tag_name -eq $pin.tag -and $asset.name -eq $pin.asset)
        if (-not $pinned -and -not $AllowUnpinned) {
            throw "libmpv $($rel.tag_name) isn't the reviewed build ($($pin.tag)). Run again with -AllowUnpinned to trust GitHub's checksum alone."
        }
        $mpvDir = Join-Path $WorkDir "libmpv-$($rel.tag_name)"
        New-Item -ItemType Directory -Force -Path $mpvDir | Out-Null
        $archive = Join-Path $mpvDir $asset.name
        Invoke-WebRequest $asset.browser_download_url -OutFile "$archive.part" -UseBasicParsing
        Move-Item -LiteralPath "$archive.part" -Destination $archive -Force
        $hash = (Get-FileHash -LiteralPath $archive -Algorithm SHA256).Hash.ToLower()
        if (-not $asset.digest -or "sha256:$hash" -ne $asset.digest) { Remove-Item -LiteralPath $archive; throw "Checksum missing or wrong for $($asset.name)." }
        if ($pinned -and $hash -ne $pin.sha256) { Remove-Item -LiteralPath $archive; throw "$($asset.name) doesn't match the pinned SHA-256." }
        $usedTag = $rel.tag_name
    } else { $usedTag = $pin.tag }
    Ok "$(Split-Path $archive -Leaf): SHA-256 verified$(if ($pinned) { ' (pinned build)' } else { ' (GitHub checksum only)' })"

    Expand-Mpv $archive "$mpvDir\ex"
    $newDll = Join-Path $mpvDir 'ex\libmpv-2.dll'
    if (-not (Test-Path -LiteralPath $newDll)) { throw "libmpv-2.dll not found in $(Split-Path $archive -Leaf)." }
    if ($pinned -and (Get-FileHash -LiteralPath $newDll).Hash.ToLower() -ne $pin.dllSha256) { throw "libmpv-2.dll doesn't match the pinned SHA-256." }
    $apiLine = Select-String -LiteralPath (Join-Path $mpvDir 'ex\include\mpv\client.h') -Pattern 'define MPV_CLIENT_API_VERSION MPV_MAKE_VERSION\((\d+),' | Select-Object -First 1
    if (-not $apiLine -or $apiLine.Matches[0].Groups[1].Value -ne '2') { throw "This libmpv doesn't have client API 2.x, which Stremio needs." }
    # the newer libmpv needs vulkan-1.dll (gpu driver); without it stremio wouldn't even start
    Add-Type -Namespace StremioMpvNative -Name K32 -MemberDefinition '[DllImport("kernel32",SetLastError=true,CharSet=CharSet.Unicode)] public static extern IntPtr LoadLibraryExW(string p,IntPtr h,uint f); [DllImport("kernel32")] public static extern bool FreeLibrary(IntPtr h);' -ErrorAction SilentlyContinue
    $h = [StremioMpvNative.K32]::LoadLibraryExW($newDll, [IntPtr]::Zero, 0x1100)
    if ($h -eq [IntPtr]::Zero) {
        $e = [Runtime.InteropServices.Marshal]::GetLastWin32Error()
        $hint = if (-not (Test-Path "$env:SystemRoot\System32\vulkan-1.dll")) { ' vulkan-1.dll is missing: install or update your GPU driver.' } else { '' }
        throw "This libmpv can't load on this PC (Win32 error $e).$hint Nothing was changed."
    }
    [void][StremioMpvNative.K32]::FreeLibrary($h)
    Ok "libmpv $usedTag loads on this PC (client API 2.x)"

    if ($BuildOnly) {
        Write-Host "`nBuilt: $built`nlibmpv: $newDll"
        Write-Output "DONE"
        return
    }

    # ------------------------------------------------------------------------------------- install
    Step "Installing"
    if ((Get-Item -LiteralPath $exe).VersionInfo.ProductVersion -ne $ver) { throw "Stremio updated itself while building. Run again." }
    try { [IO.File]::WriteAllText((Join-Path $StremioDir 'stremiompv-write-test.tmp'), 'x'); Remove-Item -LiteralPath (Join-Path $StremioDir 'stremiompv-write-test.tmp') }
    catch { throw "Can't write to $StremioDir. Run from an account that owns the Stremio install." }

    $running = @(Get-StremioProcesses $StremioDir)
    if ($running) {
        if ($NeverClose) { throw "Stremio is running and -NeverClose was given: nothing was changed. Close Stremio and run this again." }
        if (-not (Ask "Stremio is running. Close it now?")) { throw "Close Stremio and run this again." }
        $running | ForEach-Object { [void]$_.CloseMainWindow() }
        Start-Sleep 3
        Get-StremioProcesses $StremioDir | Stop-Process -Force
        Start-Sleep 2
    }

    $backup = Join-Path $WorkDir "original-$ver"
    if (-not ((Test-Official "$backup\stremio-shell-ng.exe") -and (Test-Official "$backup\libmpv-2.dll"))) {
        if ((Test-Official $exe) -and (Test-Official $dllPath)) {
            # copied to a separate folder and renamed when both files are there: a half-made backup is redone
            $partial = "$backup.partial"
            if (Test-Path -LiteralPath $partial) { Remove-Item -LiteralPath $partial -Recurse -Force }
            New-Item -ItemType Directory -Force -Path $partial | Out-Null
            Copy-Item -LiteralPath $exe, $dllPath -Destination $partial
            if (Test-Path -LiteralPath $backup) { Remove-Item -LiteralPath $backup -Recurse -Force }
            Move-Item -LiteralPath $partial -Destination $backup
            Ok "Backup of Stremio's official signed files: $backup"
        } else {
            Warn "The installed files aren't both Stremio's signed originals, so no backup was made (reinstall Stremio to get them back)."
        }
    }
    # state.json first, then each file swapped in one step: whatever stops this (a shutdown, an error),
    # the next run finds either stremio's own files or ours, never a patched exe it doesn't recognise
    Write-State @{ version = $ver; exeHash = (Get-FileHash -LiteralPath $built).Hash; dllHash = (Get-FileHash -LiteralPath $newDll).Hash
       mpvTag = $usedTag; pinned = ($wantedTag -eq $pin.tag); shellCommit = $head; stremioDir = $StremioDir; date = (Get-Date).ToString('s') }
    # an install by hand is a new try for a version tools\autopatch.ps1 had given up on
    if (-not $Unattended) { Remove-Item -LiteralPath (Join-Path $WorkDir 'autopatch-bad.txt'), (Join-Path $WorkDir 'autopatch-verify.txt') -ErrorAction SilentlyContinue }
    Set-FileAtomic $built $exe
    Set-FileAtomic $newDll $dllPath
    Ok "Patched stremio-shell-ng.exe and libmpv $usedTag installed"

    Remove-QuickLink
    Copy-Config

    # keep only the current source and libmpv folders
    Get-ChildItem -LiteralPath $WorkDir -Directory | Where-Object {
        ($_.Name -like 'shell-*' -and $_.Name -ne "shell-$ver") -or ($_.Name -like 'libmpv-*' -and $_.FullName -ne $mpvDir)
    } | Remove-Item -Recurse -Force -ErrorAction SilentlyContinue

    Register-AutoPatch

    if (-not $NoLaunch) {
        Step "Starting Stremio"
        $ipc = Select-String -LiteralPath (Join-Path $ConfigDir 'mpv.conf') -Pattern '^\s*input-ipc-server=\\\\\.\\pipe\\stremio-mpv' -Quiet
        $why = $null
        try { Start-Process -FilePath $exe } catch { $why = $_.Exception.Message }
        # an antivirus may scan the new unsigned exe for a while before it runs, hence the long wait.
        # 3 s with no stremio-shell-ng from this folder means it didn't start or closed at once
        $up = $false; $gone = 0; $deadline = (Get-Date).AddSeconds($(if ($ipc) { 60 } else { 15 }))
        while (-not $why -and (Get-Date) -lt $deadline) {
            if ($ipc -and [IO.Directory]::GetFiles('\\.\pipe\') -contains '\\.\pipe\stremio-mpv') { $up = $true; break }
            if (Get-StremioProcesses $StremioDir | Where-Object ProcessName -eq 'stremio-shell-ng') { $gone = 0 }
            else {
                $gone++
                if ($gone -ge 6) { $why = 'it closed right after starting'; break }
            }
            Start-Sleep -Milliseconds 500
        }
        if ($up) { Ok "The patched player started and loaded your config." }
        elseif ($why) {
            # smart app control or an antivirus blocking programs built on this pc, or a crash: rather than leave
            # a stremio that doesn't open, put stremio's own files back and undo the re-patching
            Warn "The patched Stremio didn't run ($why). Putting Stremio's official files back."
            $backup = Join-Path $WorkDir "original-$ver"
            if (-not ((Test-Official "$backup\stremio-shell-ng.exe") -and (Test-Official "$backup\libmpv-2.dll"))) {
                throw "The patched Stremio doesn't run on this PC ($why), and there's no backup of the official files: reinstall Stremio from https://www.stremio.com/downloads."
            }
            Remove-Item -LiteralPath (Join-Path $WorkDir 'state.json') -ErrorAction SilentlyContinue
            Remove-Item -LiteralPath (Join-Path $ConfigDir 'autopatch-path.txt') -ErrorAction SilentlyContinue
            try { $null = & (Join-Path $Repo 'tools\autopatch-task.ps1') -Remove } catch { }
            Get-StremioProcesses $StremioDir | Stop-Process -Force -ErrorAction SilentlyContinue
            Start-Sleep 1
            Set-FileAtomic "$backup\stremio-shell-ng.exe" $exe
            Set-FileAtomic "$backup\libmpv-2.dll" $dllPath
            try { Start-Process -FilePath $exe } catch { }
            throw "Windows didn't let the patched Stremio run ($why). Stremio's official files are back, so Stremio works as before. Usual cause: Smart App Control or an antivirus blocking programs built on this PC. install.cmd (the quick setup) doesn't replace Stremio's files."
        }
        elseif ($ipc) { Warn "The patched player didn't come up. If Stremio misbehaves, run restore.cmd to go back to the official files." }
    }
    if ($RelayProblem) { Show-RelayProblem }
    Write-Host "`nDone. In Stremio go to Settings > Player > 'Play in external player' and set it to Disabled." -ForegroundColor Green
    if (-not (Get-ScheduledTask -TaskName 'StremioMPV Relay autopatch' -ErrorAction SilentlyContinue)) {
        Write-Host "After a Stremio update, run install-full.cmd again." -ForegroundColor Green
    }
    Write-Output "DONE"
}
catch {
    Write-Host "`nERROR: $($_.Exception.Message)" -ForegroundColor Red
    Write-Output "FAILED"
    if ($LogFile) { Stop-Transcript | Out-Null }
    exit 1
}
if ($LogFile) { Stop-Transcript | Out-Null }
