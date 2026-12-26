#Requires -Version 5.1
<#
.SYNOPSIS
  Tests the quick setup: install.ps1, restore.ps1, what install-full.ps1 does with it, and tools\diagnose.ps1.

.DESCRIPTION
  Every run gets a fake Stremio folder (a small stand-in exe with a version of its own), build folder,
  config folder and settings folder under <WorkDir>\quick, whose names have a space, an accent and a #.
  The real Stremio, %APPDATA% and scheduled task are never touched. With -Mpv, mpv loads the installed
  config the way Stremio does (one config file, no config folder) and must run both scripts and the relay.

.PARAMETER Mpv      mpv.com (optional)
.PARAMETER WorkDir  Test files go to <WorkDir>\quick
#>
param(
    [string]$Mpv,
    [string]$WorkDir = (Join-Path ([IO.Path]::GetTempPath()) 'stremiompv-relay-tests')
)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot '..\common.ps1')
$repo = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '..\..')).ProviderPath
New-Item -ItemType Directory -Force -Path $WorkDir | Out-Null
$root = Join-Path (Resolve-Path -LiteralPath $WorkDir).ProviderPath 'quick'
if (Test-Path -LiteralPath $root) { Remove-Item -LiteralPath $root -Recurse -Force }
New-Item -ItemType Directory -Force -Path $root | Out-Null
$csc = Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'

$results = New-Object System.Collections.Generic.List[object]
function Check([string]$name, [bool]$ok, [string]$detail = '') {
    $results.Add([pscustomobject]@{ Test = $name; Result = $(if ($ok) { 'PASS' } else { 'FAIL' }); Detail = $detail })
}
function Test-Case([string]$name, [scriptblock]$body) {
    try { & $body } catch { Check $name $false "crashed: $($_.Exception.Message)" }
}

# a stand-in for stremio-shell-ng.exe with the given version
function Get-FakeExe([string]$version) {
    $out = Join-Path $root "fake-$version.exe"
    if (-not (Test-Path -LiteralPath $out)) {
        $cs = Join-Path $root "version-$version.cs"
        [IO.File]::WriteAllText($cs, "[assembly: System.Reflection.AssemblyInformationalVersion(`"$version`")]`n")
        if ((Invoke-Native $csc @('/nologo', '/target:winexe', '/platform:x64', "/out:$out", (Join-Path $repo 'tests\config\fake-stremio.cs'), $cs)) -ne 0) { throw 'the stand-in did not compile' }
    }
    $out
}
function New-Pc([string]$name, [string]$version = '5.0.31') {
    $base = Join-Path $root "$name us$([char]0xE9)r #1"
    $pc = [pscustomobject]@{ Stremio = "$base\Stremio"; Work = "$base\build"; Config = "$base\Roaming\stremio-mpv"; Settings = "$base\Roaming\Stremio"
        Setting = "$base\Roaming\Stremio\mpv-config.txt"; Backup = "$base\Roaming\Stremio\mpv-config.before-stremiompv-relay.txt" }
    New-Item -ItemType Directory -Force -Path $pc.Stremio, "$base\Roaming" | Out-Null
    Copy-Item -LiteralPath (Get-FakeExe $version) -Destination "$($pc.Stremio)\stremio-shell-ng.exe"
    [IO.File]::WriteAllText("$($pc.Stremio)\libmpv-2.dll", 'dll')
    $pc
}
# state.json of a full setup whose patched exe is the one in the fake stremio folder, or another one
function Add-FullState($pc, [switch]$Lost) {
    New-Item -ItemType Directory -Force -Path $pc.Work, $pc.Config | Out-Null
    $pin = Get-Content -LiteralPath "$repo\config\mpv-pin.json" -Raw | ConvertFrom-Json
    @{ version = '5.0.31'; exeHash = $(if ($Lost) { 'x' } else { (Get-FileHash -LiteralPath "$($pc.Stremio)\stremio-shell-ng.exe").Hash })
       dllHash = (Get-FileHash -LiteralPath "$($pc.Stremio)\libmpv-2.dll").Hash; mpvTag = $pin.tag; pinned = $true; stremioDir = $pc.Stremio } |
        ConvertTo-Json | Set-Content -LiteralPath "$($pc.Work)\state.json" -Encoding UTF8
    [IO.File]::WriteAllText("$($pc.Config)\autopatch-path.txt", 'C:\somewhere\autopatch.ps1')
}
# runs a script of the repo on a fake pc. -Relaunched skips the sandbox check, which one case covers
function Invoke-Script($pc, [string]$script, [string[]]$more = @(), [hashtable]$vars = @{}) {
    $a = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "$repo\$script", '-StremioDir', $pc.Stremio, '-WorkDir', $pc.Work,
        '-ConfigDir', $pc.Config, '-SettingsDir', $pc.Settings) + $more
    $old = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    $was = @{}
    foreach ($v in $vars.Keys) { $was[$v] = [Environment]::GetEnvironmentVariable($v); [Environment]::SetEnvironmentVariable($v, $vars[$v]) }
    $out = @(& "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" @a 2>&1 | ForEach-Object { "$_" })
    $code = $LASTEXITCODE
    foreach ($v in $was.Keys) { [Environment]::SetEnvironmentVariable($v, $was[$v]) }
    $ErrorActionPreference = $old
    [pscustomobject]@{ Code = $code; Text = ($out -join "`n") }
}
function Install($pc, [string[]]$more = @('-Force', '-Relaunched')) { Invoke-Script $pc 'install.ps1' $more }
function Restore($pc, [string[]]$more = @('-Yes')) { Invoke-Script $pc 'restore.ps1' $more }
function Get-Tree([string]$dir) {
    if (-not (Test-Path -LiteralPath $dir)) { return '' }
    @(Get-ChildItem -LiteralPath $dir -Recurse -File | ForEach-Object { $_.FullName.Substring($dir.Length + 1) + ' ' + (Get-FileHash -LiteralPath $_.FullName).Hash } | Sort-Object) -join "`n"
}
function Read-File([string]$p) { if (Test-Path -LiteralPath $p) { [IO.File]::ReadAllText($p) } else { $null } }
function Write-File([string]$p, [string]$text) { New-Item -ItemType Directory -Force -Path (Split-Path -Parent $p) | Out-Null; [IO.File]::WriteAllText($p, $text) }

# ------------------------------------------------------------------ install and restore
Write-Section 'Install and restore'
$script:fresh = New-Pc 'fresh'
Test-Case 'fresh install' {
    $pc = $script:fresh
    $program = Get-Tree $pc.Stremio
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $r = Install $pc @('-Force')
    $s = $sw.Elapsed.TotalSeconds
    Check 'fresh install' ($r.Code -eq 0 -and $r.Text -match '(?m)^DONE$' -and $r.Text -match 'The relay runs on this PC' -and $r.Text -notmatch 'sandbox') ('{0:0.0} s, exit {1}' -f $s, $r.Code)
    $bytes = [IO.File]::ReadAllBytes($pc.Setting)
    $want = (New-Object Text.UTF8Encoding($false)).GetBytes("$($pc.Config)\quick-setup.conf")
    Check 'the setting is the bare path in utf-8' (($bytes -join ',') -eq ($want -join ',')) (Read-File $pc.Setting)
    $missing = @('mpv.conf', 'cacert.pem', 'relay\relay.exe', 'scripts\original-tracks.lua', 'scripts\stream-watchdog.lua', 'script-opts\original-tracks.conf' |
        Where-Object { -not (Test-Path -LiteralPath "$($pc.Config)\$_") })
    Check 'config, scripts and relay are there' (-not $missing) "missing: $($missing -join ', ')"
    Check "Stremio's folder isn't touched" ((Get-Tree $pc.Stremio) -eq $program)
    Check 'no build folder' (-not (Test-Path -LiteralPath $pc.Work))
}
Test-Case 'diagnose' {
    $r = Invoke-Script $script:fresh 'tools\diagnose.ps1' @('-Pipe', 'no-such-player', '-OutFile', (Join-Path $root 'diagnose.txt'))
    Check 'diagnose knows the quick setup' ($r.Text -match 'Installed: +quick' -and $r.Text -match 'quick-setup\.conf: +loads mpv\.conf, original-tracks\.lua, stream-watchdog\.lua' -and $r.Text -notmatch 'error:') `
        ([regex]::Match($r.Text, 'Installed:.*').Value)
}
if ($Mpv) {
    Test-Case 'mpv plays with it' {
        $pc = $script:fresh
        $Mpv = Resolve-Mpv $Mpv
        $opts = "$($pc.Config)\script-opts\original-tracks.conf"
        $before = Read-File $opts
        # a wrong value makes the script complain, which shows that it read this file
        Write-File $opts "guard_seconds=soon`n"
        Write-File "$($pc.Config)\script-opts\stream-watchdog.conf" "allow_local=yes`n"
        # nothing answers on that port: the relay takes the link and keeps trying, which is enough here
        $p = Start-LoggedProcess -FilePath $Mpv -LogBase (Join-Path $root 'mpv') -Arguments @('--no-config', "--include=$(Read-File $pc.Setting)",
            '--input-ipc-server=', '--vo=null', '--ao=null', '--ytdl=no', '--msg-level=all=info', "http://127.0.0.1:$(Get-FreeTcpPort)/video.mkv")
        $text = ''
        for ($t = 0; $t -lt 40 -and -not $p.HasExited -and $text -notmatch 'playing through the relay'; $t++) {
            Start-Sleep -Milliseconds 250
            $text = Get-Content -LiteralPath (Join-Path $root 'mpv.out') -Raw
        }
        Start-Sleep 1
        $text = Get-Content -LiteralPath (Join-Path $root 'mpv.out') -Raw
        Stop-ProcessTree $p
        Check 'original-tracks.lua runs and reads its options file' ($text -match "original_tracks\].*error converting value 'soon'") ''
        Check 'stream-watchdog.lua runs and finds the relay' ($text -match 'stream_watchdog\] playing through the relay') ([regex]::Match($text, '.*stream_watchdog\].*').Value)
        Write-File $opts $before
        Remove-Item -LiteralPath "$($pc.Config)\script-opts\stream-watchdog.conf"
        # the relay ends with its player; restore below needs its exe free
        Start-Sleep 2
    }
}
Test-Case 'install again' {
    $pc = $script:fresh
    $before = Get-Tree $pc.Settings
    $r = Install $pc
    Check 'install again' ($r.Code -eq 0 -and (Get-Tree $pc.Settings) -eq $before -and $r.Text -match 'relay\.exe up to date, and it runs') ''
}
Test-Case 'restore' {
    $pc = $script:fresh
    $r = Restore $pc
    Check 'restore removes everything' ($r.Code -eq 0 -and -not (Test-Path -LiteralPath $pc.Config) -and -not (Get-Tree $pc.Settings) -and -not (Test-Path -LiteralPath $pc.Work)) `
        "left: $(Get-Tree $pc.Config) $(Get-Tree $pc.Settings)"
}

Test-Case "the user's own config" {
    $pc = New-Pc 'own'
    $own = "D:\my mpv\$([char]0xF1).conf"
    Write-File $pc.Setting $own
    $r = Install $pc
    Check "the user's own config is backed up" ($r.Code -eq 0 -and (Read-File $pc.Backup) -ceq $own -and $r.Text -match 'a config of your own')
    $null = Install $pc
    Check 'and installing again keeps that backup' ((Read-File $pc.Backup) -ceq $own)
    $r = Restore $pc
    Check 'and restore puts it back' ($r.Code -eq 0 -and (Read-File $pc.Setting) -ceq $own -and -not (Test-Path -LiteralPath $pc.Backup) -and -not (Test-Path -LiteralPath $pc.Config))
}
Test-Case 'setting changed after the install' {
    $pc = New-Pc 'changed'
    Write-File $pc.Setting 'D:\first.conf'
    $null = Install $pc
    Write-File $pc.Setting 'D:\second.conf'
    $r = Restore $pc
    Check 'a setting changed after the install is left alone' ($r.Code -eq 0 -and (Read-File $pc.Setting) -eq 'D:\second.conf' -and $r.Text -match 'D:\\first\.conf' -and -not (Test-Path -LiteralPath $pc.Config))
}
Test-Case 'edited files' {
    $pc = New-Pc 'edited'
    $null = Install $pc
    [IO.File]::AppendAllText("$($pc.Config)\mpv.conf", "volume=80`r`n")
    Write-File "$($pc.Config)\scripts\mine.lua" "-- mine`n"
    $edited = Read-File "$($pc.Config)\mpv.conf"
    $r = Install $pc
    Check 'an edited mpv.conf is kept' ((Read-File "$($pc.Config)\mpv.conf") -ceq $edited)
    Check "the user's script is loaded too" ((Read-File "$($pc.Config)\quick-setup.conf") -match 'script=".*\\scripts\\mine\.lua"' -and $r.Text -match 'Other script')
    $r = Restore $pc
    $left = @(Get-ChildItem -LiteralPath $pc.Config -Recurse -File | ForEach-Object { $_.Name } | Sort-Object) -join ', '
    Check 'restore keeps edited and added files only' ($r.Code -eq 0 -and $left -eq 'mine.lua, mpv.conf' -and -not (Get-Tree $pc.Settings)) $left
    $null = Install $pc
    $r = Restore $pc @('-Yes', '-RemoveConfig')
    Check 'restore -RemoveConfig deletes those too' ($r.Code -eq 0 -and -not (Test-Path -LiteralPath $pc.Config))
}
Test-Case 'restore while the relay runs' {
    $pc = New-Pc 'running'
    $null = Install $pc
    Write-File "$($pc.Stremio)\fake-stremio.txt" 'stay 60'
    $stremio = Start-Process -FilePath "$($pc.Stremio)\stremio-shell-ng.exe" -PassThru
    $relay = Start-Process -FilePath "$($pc.Config)\relay\relay.exe" -ArgumentList (ConvertTo-CommandLine @('--ready-file', "$root\ready.json", '--parent-pid', "$($stremio.Id)")) -PassThru
    Start-Sleep 1
    $was = -not $stremio.HasExited -and -not $relay.HasExited
    $r = Restore $pc
    Check 'restore while the relay runs' ($was -and $r.Code -eq 0 -and $stremio.HasExited -and $relay.HasExited -and -not (Test-Path -LiteralPath $pc.Config)) "were running: $was"
    $stremio, $relay | Where-Object { -not $_.HasExited } | Stop-Process -Force
}

Test-Case "the user's own mpv.conf in our folder" {
    $pc = New-Pc 'own-inside'
    $own = "$($pc.Config)\mpv.conf"
    Write-File $own "volume=70`n"
    Write-File $pc.Setting $own
    $r = Install $pc
    Check 'a setting of the user inside our folder is backed up' ($r.Code -eq 0 -and (Read-File $pc.Backup) -ceq $own -and $r.Text -notmatch 'include=')
    $r = Restore $pc
    Check 'and restore puts it back with its file' ($r.Code -eq 0 -and (Read-File $pc.Setting) -ceq $own -and (Read-File $own) -match '^volume=70' -and -not (Test-Path -LiteralPath "$($pc.Config)\relay") -and
        (Test-Path -LiteralPath "$($pc.Config)\cacert.pem")) $r.Text.Replace("`n", ' ')
}
Test-Case 'defaults of the first release' {
    $pc = New-Pc 'old-defaults'
    foreach ($f in 'mpv.conf', 'script-opts\original-tracks.conf') { Write-File "$($pc.Config)\$f" (Read-File "$PSScriptRoot\first-release\$f") }
    # as that installer left it, with its certificates line
    [IO.File]::WriteAllText("$($pc.Config)\mpv.conf", ((Read-File "$($pc.Config)\mpv.conf") -replace '(?m)^tls-verify=yes\r?\n', "`$0tls-ca-file=`"C:\gone.pem`"`r`n"))
    $r = Install $pc
    Check "the first release's unedited defaults are updated" ($r.Code -eq 0 -and $r.Text -match 'mpv\.conf updated' -and $r.Text -match 'original-tracks\.conf updated' -and
        (Read-File "$($pc.Config)\script-opts\original-tracks.conf") -match '(?m)^enabled=yes') ''
    foreach ($f in 'mpv.conf', 'script-opts\original-tracks.conf') { Write-File "$($pc.Config)\$f" (Read-File "$PSScriptRoot\first-release\$f") }
    $r = Restore $pc
    Check 'and restore deletes them' ($r.Code -eq 0 -and -not (Test-Path -LiteralPath $pc.Config)) "left: $(Get-Tree $pc.Config)"
}

# ------------------------------------------------------------------ the relay can't run
Write-Section 'Without a relay that runs'
$noCsc = @{ WINDIR = (Join-Path $root 'no-windows') }
Test-Case 'no compiler' {
    $pc = New-Pc 'no-csc'
    $r = Invoke-Script $pc 'install.ps1' @('-Force', '-Relaunched') $noCsc
    Check 'no compiler: installed, exit code 2, and it says so' ($r.Code -eq 2 -and $r.Text -match "the relay can't run on this PC, so the main fix is off" -and $r.Text -match '(?m)^PARTIAL$' -and
        $r.Text -notmatch '(?m)^Done' -and (Read-File $pc.Setting) -eq "$($pc.Config)\quick-setup.conf") "exit $($r.Code)"
    $r = Restore $pc
    Check 'and restore undoes that too' ($r.Code -eq 0 -and -not (Test-Path -LiteralPath $pc.Config))
}
Test-Case 'broken relay' {
    $pc = New-Pc 'junk'
    $null = Install $pc
    Write-File "$($pc.Config)\relay\relay.exe" 'junk'
    $d = Invoke-Script $pc 'tools\diagnose.ps1' @('-Pipe', 'no-such-player', '-OutFile', (Join-Path $root 'diagnose-junk.txt'))
    Check 'diagnose sees a relay.exe that does not start' ($d.Text -match 'relay\.exe starts: +NO') ([regex]::Match($d.Text, 'relay\.exe starts:.*').Value)
    $r = Install $pc
    Check 'a relay.exe that does not run is built again' ($r.Code -eq 0 -and $r.Text -match 'building it again' -and $r.Text -match 'relay\.exe built, and it runs') "exit $($r.Code)"
    Write-File "$($pc.Config)\relay\relay.exe" 'junk'
    $r = Invoke-Script $pc 'install.ps1' @('-Force', '-Relaunched') $noCsc
    Check 'and when that fails too, exit code 2' ($r.Code -eq 2 -and $r.Text -match '(?m)^PARTIAL$') ([regex]::Match($r.Text, 'Reason: .*').Value)
}
Test-Case 'Smart App Control' {
    # the real value can't be changed here, so the message is asked for with each one
    $text = & {
        . (Join-Path $repo 'tools\player-config.ps1')
        $RelayProblem = "Windows didn't start it: blocked"
        foreach ($on in 1, 0) { function Get-SmartAppControl { $on }; "[$on] " + ((Show-RelayProblem 6>&1 | ForEach-Object { "$_" }) -join ' ') }
    }
    Check 'the message names Smart App Control only when it is on' ($text[0] -match 'Smart App Control is on' -and $text[1] -notmatch 'Smart App Control' -and $text[1] -match 'antivirus')
}
Test-Case 'relay.exe held open' {
    $pc = New-Pc 'held'
    $null = Install $pc
    # an older source next to it makes the installer replace relay.exe
    Write-File "$($pc.Config)\relay\relay.cs.sha256" 'old'
    # read by another program that doesn't let it be renamed or deleted
    $h = [IO.File]::Open("$($pc.Config)\relay\relay.exe", 'Open', 'Read', 'Read')
    try {
        $r = Install $pc
        Check 'relay.exe held open: the old one stays and the install ends' ($r.Code -eq 0 -and $r.Text -match "wasn't updated" -and $r.Text -match '(?m)^DONE$') "exit $($r.Code)"
        $r = Restore $pc
        Check 'restore with it held open says what to do' ($r.Code -eq 1 -and $r.Text -match 'run restore\.cmd again' -and -not (Read-File $pc.Setting)) "exit $($r.Code)"
    } finally { $h.Close() }
    $r = Restore $pc
    Check 'and restore then deletes the rest' ($r.Code -eq 0 -and -not (Test-Path -LiteralPath $pc.Config)) "left: $(Get-Tree $pc.Config)"
}
Test-Case 'install cut short' {
    $pc = New-Pc 'cut'
    # a file that can't be written after everything else was copied
    Write-File "$($pc.Config)\quick-setup.conf" 'x'
    $h = [IO.File]::Open("$($pc.Config)\quick-setup.conf", 'Open', 'Read', 'None')
    try { $r = Install $pc } finally { $h.Close() }
    $was = if (Test-Path -LiteralPath "$($pc.Config)\mpv.conf") { $r.Code } else { 'nothing copied' }
    $r = Restore $pc
    Check 'restore cleans up an install that was cut short' ($was -eq 1 -and $r.Code -eq 0 -and -not (Test-Path -LiteralPath $pc.Config)) "install: exit $was; left: $(Get-Tree $pc.Config)"
}
Test-Case 'nothing installed, Stremio gone' {
    $pc = New-Pc 'gone'
    Remove-Item -LiteralPath $pc.Stremio -Recurse -Force
    $r = Restore $pc
    Check 'restore with nothing installed and Stremio gone' ($r.Code -eq 0 -and $r.Text -match 'Nothing to restore' -and $r.Text -notmatch 'CategoryInfo') $r.Text.Replace("`n", ' ')
}
Test-Case 'inside the ZIP' {
    $d = Join-Path $root 'zip'
    New-Item -ItemType Directory -Force -Path $d | Out-Null
    $bad = foreach ($c in 'install.cmd', 'install-full.cmd', 'restore.cmd') {
        Copy-Item -LiteralPath "$repo\$c" -Destination $d
        $out = "$('' | & "$env:SystemRoot\System32\cmd.exe" /c "$d\$c" 2>&1)"
        if ($out -notmatch "Extract the whole ZIP .* run $([regex]::Escape($c))") { $c }
    }
    Check 'each .cmd run alone, as from inside the ZIP, says to extract it' (-not $bad) "$bad"
}

# ------------------------------------------------------------------ when it must not install
Write-Section 'Refusals'
function Test-Refusal([string]$case, $pc, [string]$expect, [string[]]$more = @('-Force', '-Relaunched')) {
    Test-Case $case {
        $before = (Get-Tree $pc.Stremio) + (Get-Tree $pc.Work) + (Get-Tree $pc.Config) + (Get-Tree $pc.Settings)
        $r = Install $pc $more
        $after = (Get-Tree $pc.Stremio) + (Get-Tree $pc.Work) + (Get-Tree $pc.Config) + (Get-Tree $pc.Settings)
        Check $case ($r.Code -eq 1 -and $r.Text -match $expect -and $r.Text -match '(?m)^FAILED$' -and $before -eq $after) ([regex]::Match($r.Text, 'ERROR: .{0,70}').Value)
    }
}
Test-Refusal 'an older Stremio' (New-Pc 'old' '5.0.27') 'Update Stremio .* or use install-full\.cmd'
Test-Refusal "an exe that isn't Stremio's own" (New-Pc 'foreign') "isn't Stremio's signed original" @('-Relaunched')
$pc = New-Pc 'full-here'; Add-FullState $pc
Test-Refusal 'the full setup is installed' $pc 'full setup is already installed'
Test-Case 'WhatIf' {
    $pc = New-Pc 'whatif'
    Write-File $pc.Setting 'D:\mine.conf'
    $r = Install $pc @('-Force', '-WhatIf')
    Check '-WhatIf changes nothing' ($r.Code -eq 0 -and $r.Text -match 'Nothing was changed' -and $r.Text -match 'D:\\mine\.conf' -and (Read-File $pc.Setting) -eq 'D:\mine.conf' -and -not (Test-Path -LiteralPath $pc.Config))
}

# ------------------------------------------------------------------ from one setup to the other
Write-Section 'Quick and full'
Test-Case 'full, lost to an update, then quick' {
    $pc = New-Pc 'full-lost'; Add-FullState $pc -Lost
    $r = Install $pc
    Check 'quick after a full setup that an update undid' ($r.Code -eq 0 -and -not (Test-Path -LiteralPath "$($pc.Work)\state.json") -and -not (Test-Path -LiteralPath "$($pc.Config)\autopatch-path.txt") -and
        (Read-File $pc.Setting) -eq "$($pc.Config)\quick-setup.conf")
}
# install-full.ps1 refuses to run elevated, which is how github's runners run everything
$elevated = (New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
$uacOn = (Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System' -Name EnableLUA -ErrorAction SilentlyContinue).EnableLUA -ne 0
if ($elevated -and $uacOn) { Write-Host '    running as administrator: the cases that go from quick to full are skipped' }
else { Test-Case 'quick, then full' {
    $pc = New-Pc 'to-full'
    Write-File $pc.Setting 'D:\mine.conf'
    $null = Install $pc
    # with a state.json that matches, install-full.ps1 only refreshes the config, which is the part to test
    Add-FullState $pc
    $r = Invoke-Script $pc 'install-full.ps1' @('-Relaunched', '-NoAutoPatch', '-NoLaunch', '-NeverClose')
    Check 'full after quick' ($r.Code -eq 0 -and (Read-File $pc.Setting) -eq 'D:\mine.conf' -and -not (Test-Path -LiteralPath $pc.Backup) -and
        -not (Test-Path -LiteralPath "$($pc.Config)\quick-setup.conf") -and -not (Test-Path -LiteralPath "$($pc.Config)\quick-setup.json") -and
        (Test-Path -LiteralPath "$($pc.Config)\mpv.conf") -and (Test-Path -LiteralPath "$($pc.Config)\scripts\stremio-autopatch.lua")) ([regex]::Match($r.Text, 'ERROR: .*').Value)
    $r = Invoke-Script $pc 'tools\diagnose.ps1' @('-Pipe', 'no-such-player', '-OutFile', (Join-Path $root 'diagnose-full.txt'))
    Check 'diagnose knows the full setup' ($r.Text -match 'Installed: +full \(' -and $r.Text -match 'autopatch task:') ([regex]::Match($r.Text, 'Installed:.*').Value)
} }
$signed = Get-ChildItem -LiteralPath "$env:USERPROFILE\stremio-mpv-build" -Directory -Filter 'original-*' -ErrorAction SilentlyContinue |
    Where-Object { (Test-Path -LiteralPath "$($_.FullName)\stremio-shell-ng.exe") -and $_.Name -match '^original-(\d+\.\d+\.\d+)$' -and [version]$Matches[1] -ge [version]'5.0.28' } | Select-Object -Last 1
if ($signed) {
    # stremio's own signed files: what a real pc has
    $ver = $signed.Name -replace '^original-', ''
    Test-Case 'signed Stremio' {
        $pc = New-Pc 'signed'
        Copy-Item -LiteralPath "$($signed.FullName)\stremio-shell-ng.exe", "$($signed.FullName)\libmpv-2.dll" -Destination $pc.Stremio -Force
        $r = Install $pc @('-Relaunched')
        Check "quick on Stremio's signed $ver, without -Force" ($r.Code -eq 0 -and (Read-File $pc.Setting) -eq "$($pc.Config)\quick-setup.conf") ([regex]::Match($r.Text, 'ERROR: .*').Value)
    }
    Test-Case 'restore the full setup' {
        $pc = New-Pc 'restore-full' $ver; Add-FullState $pc
        New-Item -ItemType Directory -Force -Path "$($pc.Work)\original-$ver" | Out-Null
        Copy-Item -LiteralPath "$($signed.FullName)\stremio-shell-ng.exe", "$($signed.FullName)\libmpv-2.dll" -Destination "$($pc.Work)\original-$ver"
        $r = Restore $pc
        $same = (Get-FileHash -LiteralPath "$($pc.Stremio)\stremio-shell-ng.exe").Hash -eq (Get-FileHash -LiteralPath "$($signed.FullName)\stremio-shell-ng.exe").Hash
        Check 'restore after a full setup' ($r.Code -eq 0 -and $same -and -not (Test-Path -LiteralPath "$($pc.Work)\state.json") -and -not (Test-Path -LiteralPath "$($pc.Config)\autopatch-path.txt"))
    }
} else { Write-Host '    no backup of Stremio''s official files (5.0.28 or later) on this PC: the cases with signed files are skipped' }

Write-Section 'Quick setup results'
$results | Format-Table -AutoSize | Out-String -Width 200 | Write-Host
$failed = @($results | Where-Object Result -eq 'FAIL')
if ($failed) { Write-Host "  $($failed.Count) of $($results.Count) quick setup tests failed" -ForegroundColor Red; exit 1 }
Write-Host "  all $($results.Count) quick setup tests passed" -ForegroundColor Green
exit 0
