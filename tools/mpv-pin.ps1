#Requires -Version 5.1
<#
.SYNOPSIS
  Maintainer tool for config\mpv-pin.json: says whether the pinned libmpv will stay downloadable, and
  with -Update moves the pin to a newer build.

.DESCRIPTION
  shinchiro's GitHub releases keep about 30 builds, some five weeks. The weekly builds are also on
  SourceForge (mpv-player-windows), which has kept them for years. A pin on one of those names that
  copy as its "mirror", and install-full.ps1 gets the build from there once GitHub has dropped it, checked
  against the same SHA-256. A pin without a mirror stops installing when GitHub drops its release.

  Without -Update nothing is changed. It prints one of:
    ok           the mirror serves the pinned build
    no-mirror    the pin names no mirror
    mirror-down  the pin names a mirror that doesn't answer right now

  -Update takes the newest GitHub release whose build is also on SourceForge (or -Tag), downloads the
  libmpv archive and the player package (the tests run it) from both places and requires the same
  bytes and GitHub's digest, reads the DLL's hash, client API and version, and rewrites
  config\mpv-pin.json and the values AGENTS.md quotes from it. Then review the change, run the tests
  and commit: the workflow .github\workflows\libmpv-pin.yml does this weekly and opens a pull request.

.PARAMETER Update   Move the pin
.PARAMETER Tag      The shinchiro release to move to (yyyymmdd); default: the newest one that is mirrored
.PARAMETER WorkDir  Where the downloads go (default: %TEMP%\stremiompv-relay-pin)
#>
param(
    [switch]$Update,
    [string]$Tag,
    [string]$WorkDir = (Join-Path ([IO.Path]::GetTempPath()) 'stremiompv-relay-pin')
)
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12

$Repo = Split-Path -Parent $PSScriptRoot
$PinFile = Join-Path $Repo 'config\mpv-pin.json'
$Upstream = 'shinchiro/mpv-winbuild-cmake'
$Mirror = 'https://downloads.sourceforge.net/project/mpv-player-windows'
$Agent = @{ 'User-Agent' = 'StremioMPV-Relay-pin' }
$Api = @{ 'User-Agent' = 'StremioMPV-Relay-pin'; Accept = 'application/vnd.github+json' }
$token = if ($env:GH_TOKEN) { $env:GH_TOKEN } else { $env:GITHUB_TOKEN }
if ($token) { $Api.Authorization = "Bearer $token" }

function Set-Output([string]$name, [string]$value) {
    # without a bom, which windows powershell would put in front of the first line
    if ($env:GITHUB_OUTPUT) { [IO.File]::AppendAllText($env:GITHUB_OUTPUT, "$name=$value`n", (New-Object Text.UTF8Encoding($false))) }
}

function Test-Url([string]$url) {
    foreach ($try in 1..3) {
        try { return (Invoke-WebRequest $url -Method Head -UseBasicParsing -Headers $Agent -TimeoutSec 30).StatusCode -eq 200 }
        catch {
            $r = $_.Exception.Response
            if ($r -and [int]$r.StatusCode -eq 404) { return $false }
            if ($try -lt 3) { Start-Sleep 5 }
        }
    }
    return $false
}

function Get-Sha256([string]$path) { (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash.ToLower() }

# downloads $name from github and from the mirror and returns the github copy; both must be $sha256
function Save-Both([string]$name, [string]$tag, [string]$folder, [string]$sha256) {
    $sources = [ordered]@{ github = "https://github.com/$Upstream/releases/download/$tag/$name"; mirror = "$Mirror/$folder/$name" }
    foreach ($s in $sources.Keys) {
        $file = Join-Path $WorkDir "$s-$name"
        if (-not ((Test-Path -LiteralPath $file) -and (Get-Sha256 $file) -eq $sha256)) {
            Invoke-WebRequest $sources[$s] -OutFile "$file.part" -UseBasicParsing -Headers $Agent
            Move-Item -LiteralPath "$file.part" -Destination $file -Force
        }
        $got = Get-Sha256 $file
        if ($got -ne $sha256) { throw "$name from $($sources[$s]) has SHA-256 $got, GitHub's digest says $sha256" }
        Write-Host "    $name from ${s}: SHA-256 $got"
    }
    Join-Path $WorkDir "github-$name"
}

function Expand-Dev([string]$archive, [string]$to) {
    if (Test-Path -LiteralPath $to) { Remove-Item -LiteralPath $to -Recurse -Force }
    New-Item -ItemType Directory -Force -Path $to | Out-Null
    $tar = Join-Path $env:SystemRoot 'System32\tar.exe'
    $7z = @((Get-Command 7z.exe -ErrorAction SilentlyContinue).Source, "$env:ProgramFiles\7-Zip\7z.exe") |
        Where-Object { $_ -and (Test-Path -LiteralPath $_) } | Select-Object -First 1
    $old = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        if ($7z) { $null = & $7z x -y "-o$to" $archive libmpv-2.dll include\mpv\client.h 2>&1 }
        else { $null = & $tar -xf $archive -C $to libmpv-2.dll include/mpv/client.h 2>&1 }
        $code = $LASTEXITCODE
    } finally { $ErrorActionPreference = $old }
    if ($code -ne 0 -or -not (Test-Path -LiteralPath (Join-Path $to 'libmpv-2.dll'))) { throw "couldn't extract $archive (7-Zip, or a tar that reads .7z, is needed)" }
}

$pin = Get-Content -LiteralPath $PinFile -Raw | ConvertFrom-Json

# ------------------------------------------------------------------ report
$status = if (-not $pin.mirror) { 'no-mirror' } elseif (Test-Url $pin.mirror) { 'ok' } else { 'mirror-down' }
$onGitHub = Test-Url "https://github.com/$Upstream/releases/download/$($pin.tag)/$($pin.asset)"
Write-Host "pinned: $($pin.tag) ($($pin.asset))"
Write-Host "on GitHub: $(if ($onGitHub) { 'yes' } else { 'no' })"
Write-Host "mirror: $(if ($pin.mirror) { $pin.mirror } else { 'none' })"
Write-Host "status: $status"
Set-Output 'status' $status
Set-Output 'on_github' "$onGitHub".ToLower()
if (-not $Update) { exit 0 }

# ------------------------------------------------------------------ pick a build
if ($Tag -and $Tag -notmatch '^\d{8}$') { throw "-Tag must be a shinchiro release tag like 20261108." }
New-Item -ItemType Directory -Force -Path $WorkDir | Out-Null
# windows powershell hands the json array over as one object: the pipe takes it apart
$releases = @(Invoke-RestMethod "https://api.github.com/repos/$Upstream/releases?per_page=30" -Headers $Api | ForEach-Object { $_ })
if ($Tag) {
    $releases = @($releases | Where-Object tag_name -eq $Tag)
    if (-not $releases) { throw "release $Tag isn't on GitHub (any more)." }
}
$pick = $null
foreach ($rel in $releases) {
    $dev = $rel.assets | Where-Object { $_.name -match '^mpv-dev-x86_64-\d{8}-git-[0-9a-f]+\.7z$' } | Select-Object -First 1
    if (-not $dev) { continue }
    $player = $rel.assets | Where-Object name -eq ($dev.name -replace '^mpv-dev-', 'mpv-')
    if (-not $player -or "$($dev.digest)" -notmatch '^sha256:[0-9a-f]{64}$' -or "$($player.digest)" -notmatch '^sha256:[0-9a-f]{64}$') { continue }
    if ((Test-Url "$Mirror/libmpv/$($dev.name)") -and (Test-Url "$Mirror/64bit/$($player.name)")) {
        $pick = @{ Tag = $rel.tag_name; Dev = $dev; Player = $player }
        break
    }
    Write-Host "    $($rel.tag_name): not on SourceForge"
}
if (-not $pick) { throw "none of the $($releases.Count) releases looked at is on SourceForge too." }
if ($pick.Tag -eq $pin.tag -and $pin.mirror) {
    Write-Host "the pin is already on $($pick.Tag), the newest mirrored build: nothing to do"
    exit 0
}
Write-Host "`nmoving the pin to $($pick.Tag)"

# ------------------------------------------------------------------ download and inspect
$devSha = $pick.Dev.digest.Substring(7)
$playerSha = $pick.Player.digest.Substring(7)
$archive = Save-Both $pick.Dev.name $pick.Tag 'libmpv' $devSha
$null = Save-Both $pick.Player.name $pick.Tag '64bit' $playerSha
$ex = Join-Path $WorkDir 'ex'
Expand-Dev $archive $ex
$dll = Join-Path $ex 'libmpv-2.dll'
$api = Select-String -LiteralPath (Join-Path $ex 'include\mpv\client.h') -Pattern 'define MPV_CLIENT_API_VERSION MPV_MAKE_VERSION\((\d+),\s*(\d+)\)' | Select-Object -First 1
if (-not $api -or $api.Matches[0].Groups[1].Value -ne '2') { throw "this libmpv doesn't have client API 2.x, which Stremio needs." }
$clientApi = '2.' + $api.Matches[0].Groups[2].Value
# the version the player reports is a plain string inside the dll
$text = [Text.Encoding]::GetEncoding(28591).GetString([IO.File]::ReadAllBytes($dll))
$versions = @([regex]::Matches($text, 'mpv v\d+\.\d+\.\d+(-\d+-g[0-9a-f]+)?') | ForEach-Object Value | Sort-Object -Unique)
$text = $null
if ($versions.Count -ne 1) { throw "expected one mpv version string in libmpv-2.dll, found $($versions.Count): $($versions -join ', ')" }

$new = [ordered]@{
    tag = $pick.Tag
    asset = $pick.Dev.name
    sha256 = $devSha
    dllSha256 = Get-Sha256 $dll
    mpvVersion = $versions[0]
    mirror = "$Mirror/libmpv/$($pick.Dev.name)"
    playerAsset = $pick.Player.name
    playerSha256 = $playerSha
    playerMirror = "$Mirror/64bit/$($pick.Player.name)"
}

# ------------------------------------------------------------------ write
$utf8 = New-Object Text.UTF8Encoding($false)
$oldJson = [IO.File]::ReadAllText($PinFile)
$nl = if ($oldJson.Contains("`r`n")) { "`r`n" } else { "`n" }
$lines = @($new.Keys | ForEach-Object { '  "{0}": "{1}"' -f $_, $new[$_] })
[IO.File]::WriteAllText($PinFile, ('{' + $nl + ($lines -join ",$nl") + $nl + '}' + $nl), $utf8)

# AGENTS.md quotes the pinned values in its end state, its checks and its reference table
$agents = Join-Path $Repo 'AGENTS.md'
$doc = [IO.File]::ReadAllText($agents)
foreach ($k in 'asset', 'sha256', 'dllSha256', 'mpvVersion', 'tag') {
    if ($pin.$k -and $pin.$k -ne $new[$k]) { $doc = $doc.Replace([string]$pin.$k, [string]$new[$k]) }
}
$doc = [regex]::Replace($doc, 'client API 2\.\d+', "client API $clientApi")
[IO.File]::WriteAllText($agents, $doc, $utf8)

Write-Host "`nconfig\mpv-pin.json and AGENTS.md now say:"
$new.Keys | ForEach-Object { Write-Host ("    {0,-13} {1}" -f $_, $new[$_]) }
Write-Host "    client API    $clientApi"
Write-Host "`nNext: run the tests with this build (tests\ci\get-tools.ps1 gets its player), try it in Stremio, commit."
Set-Output 'tag' $pick.Tag
Set-Output 'mpv_version' $versions[0]
exit 0
