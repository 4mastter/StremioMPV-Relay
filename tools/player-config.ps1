# what the quick and the full installer share (dot-source it): messages, small helpers, and copying the
# player's config, scripts and relay. it uses the caller's $Repo, $ConfigDir, $ForceConfig and $Scripts

function Step($t) { Write-Host "`n==> $t" -ForegroundColor Cyan }
function Ok($t)   { Write-Host "    $t" -ForegroundColor Green }
function Warn($t) { Write-Host "    $t" -ForegroundColor Yellow }
function ArgQ([string]$s) { '"' + ($s -replace '(\\+)$', '$1$1') + '"' }   # quote for a command line

# runs a native tool and returns its exit code. git, cargo and rustup print progress on stderr, which
# windows powershell would turn into terminating errors under ErrorActionPreference=Stop.
function Run([string]$exe, [string[]]$argv) {
    $old = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        & $exe @argv 2>&1 | ForEach-Object {
            $line = if ($_ -is [System.Management.Automation.ErrorRecord]) { $_.Exception.Message } else { "$_" }
            if ($line.Trim() -and $line -ne 'System.Management.Automation.RemoteException') { Write-Host "    $line" }
        }
        return $LASTEXITCODE
    } finally { $ErrorActionPreference = $old }
}

function Test-Official([string]$path) {
    if (-not (Test-Path -LiteralPath $path)) { return $false }
    $s = Get-AuthenticodeSignature -LiteralPath $path
    return ($s.Status -eq 'Valid' -and $s.SignerCertificate.Subject -like 'CN=Smart Code OOD*')
}

function Get-StremioProcesses([string]$dir) {
    $prefix = $dir.TrimEnd('\') + '\'
    Get-Process stremio-shell-ng, stremio-runtime -ErrorAction SilentlyContinue |
        Where-Object { $_.Path -and $_.Path.StartsWith($prefix, [StringComparison]::OrdinalIgnoreCase) }
}

# writes a whole new file and swaps it in, so a shutdown leaves the old or the new one
function Write-TextAtomic([string]$path, [string]$text) {
    $tmp = "$path.tmp"
    [IO.File]::WriteAllText($tmp, $text)
    if (Test-Path -LiteralPath $path) { [IO.File]::Replace($tmp, $path, [NullString]::Value) } else { [IO.File]::Move($tmp, $path) }
}

function Get-StremioDir {
    $reg = Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\{DD3870DA-AF3C-4C73-B010-72944AB610C6}_is1' -ErrorAction SilentlyContinue
    if ($reg -and $reg.InstallLocation) { $reg.InstallLocation } else { "$env:LOCALAPPDATA\Programs\Stremio" }
}

# turns off the full setup's re-patching after stremio updates
function Remove-FullTriggers {
    # the player script's pointer to autopatch.ps1, so closing stremio starts nothing
    Remove-Item -LiteralPath (Join-Path $ConfigDir 'autopatch-path.txt') -ErrorAction SilentlyContinue
    # the scheduled task belongs to the real config folder: a run on another one (the tests) leaves it alone
    if ($ConfigDir -ne (Join-Path ([Environment]::GetFolderPath('ApplicationData')) 'stremio-mpv')) { return }
    try { & (Join-Path $Repo 'tools\autopatch-task.ps1') -Remove | Out-Host }
    catch { Warn "Couldn't remove the scheduled task 'StremioMPV Relay autopatch' ($($_.Exception.Message)). Delete it in Task Scheduler." }
}

# some sandboxed launchers (e.g. desktop AI apps) silently redirect writes under %APPDATA% / %LOCALAPPDATA%
# into a private folder, so the real Stremio would never see the files. detect it by writing a probe in
# each folder and checking it from a process started outside the sandbox (WMI), which answers in $OutDir.
# returns $true, $false or $null (unknown).
function Test-Redirected([string[]]$Folders, [string]$OutDir) {
    $id = [guid]::NewGuid().ToString('N')
    $probes = @($Folders | ForEach-Object { Join-Path $_ "stremio-mpv-probe-$id.tmp" })
    $out = Join-Path $OutDir "stremio-mpv-probe-$id.txt"
    try {
        foreach ($p in $probes) { [IO.File]::WriteAllText($p, 'probe') }
        $checks = ($probes | ForEach-Object { "(if exist `"$_`" (echo REAL) else (echo REDIRECTED))" }) -join ' & '
        $r = Invoke-CimMethod -ClassName Win32_Process -MethodName Create -Arguments @{ CommandLine = "cmd.exe /c ($checks) > `"$out`"" }
        if ($r.ReturnValue -ne 0) { return $null }
        for ($i = 0; $i -lt 40 -and -not (Test-Path -LiteralPath $out); $i++) { Start-Sleep -Milliseconds 250 }
        Start-Sleep -Milliseconds 300
        $text = Get-Content -LiteralPath $out -ErrorAction SilentlyContinue
        if (-not $text) { return $null }
        return [bool]($text -match 'REDIRECTED')
    } catch { return $null }
    finally { Remove-Item -LiteralPath ($probes + $out) -ErrorAction SilentlyContinue }
}

# runs an installer again outside the sandbox (WMI), with -Yes since that run can't ask anything, and
# streams its output here from a log in $LogDir. returns DONE, PARTIAL (without the relay) or FAILED
function Invoke-OutsideSandbox([string]$Script, [string]$ArgLine, [string]$LogDir) {
    $log = Join-Path $LogDir ("relaunch-{0}.log" -f [guid]::NewGuid().ToString('N'))
    $ps = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $cmd = (ArgQ $ps) + ' -NoProfile -ExecutionPolicy Bypass -File ' + (ArgQ $Script) + ' -Relaunched -Yes ' + $ArgLine + ' -LogFile ' + (ArgQ $log)
    $r = Invoke-CimMethod -ClassName Win32_Process -MethodName Create -Arguments @{ CommandLine = $cmd }
    if ($r.ReturnValue -ne 0) { throw "Couldn't start the installer outside the sandbox (WMI code $($r.ReturnValue)). Double-click $([IO.Path]::GetFileNameWithoutExtension($Script)).cmd yourself." }
    Write-Host "    Running outside the sandbox (log: $log)"
    $seen = 0; $deadline = (Get-Date).AddHours(2); $result = $null
    while (-not $result) {
        Start-Sleep 2
        $lines = @(Get-Content -LiteralPath $log -ErrorAction SilentlyContinue)
        if ($lines.Count -gt $seen) { $lines[$seen..($lines.Count - 1)] | ForEach-Object { Write-Host $_ }; $seen = $lines.Count }
        if ($lines -match '^(DONE|PARTIAL|FAILED)$') { $result = @($lines -match '^(DONE|PARTIAL|FAILED)$')[0] }
        elseif (-not (Get-Process -Id $r.ProcessId -ErrorAction SilentlyContinue)) { Start-Sleep 2; $result = 'FAILED' }
        elseif ((Get-Date) -gt $deadline) { $result = 'FAILED'; Warn "Timed out waiting for the outside run." }
    }
    Remove-Item -LiteralPath $log -ErrorAction SilentlyContinue
    return $result
}

# starts a relay.exe and stops it once it has written its ready file, which it does when it's listening.
# returns nothing if it works, or why it doesn't
function Test-Relay([string]$Exe) {
    $ready = Join-Path ([IO.Path]::GetTempPath()) ("stremiompv-relay-check-{0}.json" -f [guid]::NewGuid().ToString('N'))
    $p = $null
    try {
        $info = New-Object Diagnostics.ProcessStartInfo($Exe, "--ready-file $(ArgQ $ready) --parent-pid $PID")
        $info.UseShellExecute = $false
        $p = [Diagnostics.Process]::Start($info)
        # an antivirus may scan a new exe for a while before it lets it run
        for ($i = 0; $i -lt 100; $i++) {
            if (Test-Path -LiteralPath $ready) { return }
            if ($p.HasExited) { return "it closed right after starting (exit code $($p.ExitCode))" }
            Start-Sleep -Milliseconds 100
        }
        return "it didn't answer within 10 seconds"
    } catch {
        $e = $_.Exception
        while ($e.InnerException) { $e = $e.InnerException }
        return "Windows didn't start it: $($e.Message)"
    } finally {
        if ($p) {
            if (-not $p.HasExited) { try { $p.Kill(); [void]$p.WaitForExit(3000) } catch { } }
            $p.Dispose()
        }
        Remove-Item -LiteralPath $ready -ErrorAction SilentlyContinue
    }
}

# compiles relay.exe and puts it in place. returns nothing, or why it couldn't
function Build-Relay([string]$ExePath) {
    $new = "$ExePath.new"
    Remove-Item -LiteralPath $new -ErrorAction SilentlyContinue
    $ps = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $code = Run $ps @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', (Join-Path $Repo 'tools\relay\build.ps1'), '-Out', $new)
    if ($code -ne 0 -or -not (Test-Path -LiteralPath $new)) { return "it couldn't be built with Windows' C# compiler" }
    # a relay that is running keeps its exe open, but windows lets a running exe be renamed. another program
    # (an antivirus, a backup) may not allow that for a moment
    $old = "$ExePath.old-" + [guid]::NewGuid().ToString('N')
    for ($i = 1; ; $i++) {
        try {
            if (Test-Path -LiteralPath $ExePath) { Move-Item -LiteralPath $ExePath -Destination $old }
            Move-Item -LiteralPath $new -Destination $ExePath
            return
        } catch {
            if (-not (Test-Path -LiteralPath $new)) { return "the built file was removed right away (an antivirus?)" }
            if ($i -ge 10) {
                if (-not (Test-Path -LiteralPath $ExePath) -and (Test-Path -LiteralPath $old)) { Move-Item -LiteralPath $old -Destination $ExePath -ErrorAction SilentlyContinue }
                Remove-Item -LiteralPath $new -ErrorAction SilentlyContinue
                return "relay.exe is in use by another program, so it couldn't be replaced"
            }
            Start-Sleep -Milliseconds 500
        }
    }
}

# the download relay that stream-watchdog.lua plays remote links through, built with the c# compiler that
# comes with windows when tools\relay\relay.cs changes or the installed one doesn't run. leaves the reason
# in $RelayProblem when there's no relay that runs at the end
$RelayProblem = $null
function Install-Relay {
    $src = Join-Path $Repo 'tools\relay\relay.cs'
    $dir = Join-Path $ConfigDir 'relay'
    $exePath = Join-Path $dir 'relay.exe'
    $mark = Join-Path $dir 'relay.cs.sha256'
    $hash = (Get-FileHash -LiteralPath $src).Hash
    New-Item -ItemType Directory -Force -Path $dir | Out-Null
    Get-ChildItem -LiteralPath $dir -Filter 'relay.exe.old*' -ErrorAction SilentlyContinue | Remove-Item -ErrorAction SilentlyContinue
    $script:RelayProblem = $null
    if ((Test-Path -LiteralPath $exePath) -and (Test-Path -LiteralPath $mark) -and "$(Get-Content -LiteralPath $mark -Raw)".Trim() -eq $hash) {
        $why = Test-Relay $exePath
        if (-not $why) { Ok "relay\relay.exe up to date, and it runs"; return }
        Warn "relay\relay.exe doesn't run ($($why.TrimEnd('.'))): building it again"
    }
    $failed = Build-Relay $exePath
    if (-not $failed) { Write-TextAtomic $mark $hash }
    # a relay from before may still be there, and work
    $why = if (Test-Path -LiteralPath $exePath) { Test-Relay $exePath } else { $failed }
    Get-ChildItem -LiteralPath $dir -Filter 'relay.exe.old*' -ErrorAction SilentlyContinue | Remove-Item -ErrorAction SilentlyContinue
    if ($why) {
        $script:RelayProblem = $why
        Warn "relay\relay.exe doesn't run on this PC ($($why.TrimEnd('.'))). Links play directly, with the slower seek-based fix for slow connections."
    }
    elseif ($failed) { Warn "relay\relay.exe wasn't updated ($failed). The one from before stays, and it runs." }
    else { Ok "relay\relay.exe built, and it runs (plays remote links over several connections at once)" }
}

function Get-SmartAppControl {
    (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\CI\Policy' -ErrorAction SilentlyContinue).VerifiedAndReputablePolicyState
}

# the end of an install without a relay that runs
function Show-RelayProblem {
    Write-Host "`nInstalled, but the relay can't run on this PC, so the main fix is off." -ForegroundColor Yellow
    Write-Host "Videos play and tracks are picked, but a connection that stops or slows down can still pause them." -ForegroundColor Yellow
    Write-Host "Reason: $($RelayProblem.TrimEnd('.'))." -ForegroundColor Yellow
    if ((Get-SmartAppControl) -eq 1) {
        Write-Host "Smart App Control is on in Windows Security. It blocks programs built on your own PC, like this one, and it can't make an exception for one program." -ForegroundColor Yellow
    } elseif ($RelayProblem -match 'compiler') {
        Write-Host "The compiler is csc.exe, part of the .NET Framework 4 that comes with Windows. The lines above say what went wrong." -ForegroundColor Yellow
    } else {
        Write-Host "The usual cause is an antivirus. If yours blocked relay.exe, allow that file and run the installer again." -ForegroundColor Yellow
    }
}

# always replaced with the repo's copies; other .lua files in scripts\ are the user's
$AllScripts = 'original-tracks.lua', 'stream-watchdog.lua', 'stremio-autopatch.lua'

# sha-256 of the defaults that earlier versions installed, as Get-ConfigText reads them. when config\mpv.conf or
# original-tracks.conf changes, add the hash of the published one it replaces
$OldDefaults = @{
    'mpv.conf' = 'D30E18E17BB82E80B7A8B9961EE8D452A81B501A224D7A44A9029E1FF0B87F8C',
        '8CBC55FAB90075BF016EBEEBBEB8BB5EB6FE7E6FB4B8614C721F14AD6931E151',
        'C2E6936BFB6B238CB2D3EF5642308A064F6FFC7D6FBB110D206404EC400CE404'
    'script-opts\original-tracks.conf' = '0454FABC753EDA0F95F22EA0F3FBED6821574BA9F7BB99D74A1DD90024D8C38E'
}
# a config file's text without what the installer changes: line endings and the tls-ca-file line
function Get-ConfigText([string]$Path) { [IO.File]::ReadAllText($Path) -replace "`r`n", "`n" -replace '(?m)^tls-ca-file=.*\n?', '' }
function Test-OldDefault([string]$Name) {
    if (-not $OldDefaults[$Name]) { return $false }
    $sha = [Security.Cryptography.SHA256]::Create()
    $bytes = $sha.ComputeHash([Text.Encoding]::UTF8.GetBytes((Get-ConfigText (Join-Path $ConfigDir $Name))))
    return ([BitConverter]::ToString($bytes) -replace '-', '') -in $OldDefaults[$Name]
}

function Copy-Config {
    Step "Installing config in $ConfigDir"
    New-Item -ItemType Directory -Force -Path "$ConfigDir\scripts", "$ConfigDir\script-opts" | Out-Null
    foreach ($name in $Scripts) {
        Copy-Item -LiteralPath "$Repo\config\scripts\$name" -Destination "$ConfigDir\scripts\$name" -Force
        Ok "scripts\$name updated"
    }
    foreach ($f in 'mpv.conf', 'script-opts\original-tracks.conf') {
        $dst = Join-Path $ConfigDir $f
        if ($ForceConfig -or -not (Test-Path -LiteralPath $dst)) {
            Copy-Item -LiteralPath (Join-Path "$Repo\config" $f) -Destination $dst -Force; Ok "$f written"
        } elseif ((Test-OldDefault $f) -and (Get-ConfigText $dst) -cne (Get-ConfigText (Join-Path "$Repo\config" $f))) {
            Copy-Item -LiteralPath (Join-Path "$Repo\config" $f) -Destination $dst -Force; Ok "$f updated (you hadn't changed the old one)"
        } else { Ok "$f kept (already exists; -ForceConfig overwrites it)" }
    }
    $others = Get-ChildItem -LiteralPath "$ConfigDir\scripts" -Filter *.lua -ErrorAction SilentlyContinue | Where-Object { $_.Name -notin $AllScripts }
    foreach ($o in $others) { Warn "Other script in scripts\: $($o.Name). If it also picks tracks, the two will fight; remove one." }
    Install-Relay

    # https streams need a ca file (see tools\ca-bundle.ps1). refreshed on every run, since windows'
    # list of trusted roots changes over time
    $ca = Join-Path $ConfigDir 'cacert.pem'
    try {
        $b = Export-CaBundle -Path $ca
        $from = if ($b.FromWindowsUpdate) { "$($b.FromWindowsUpdate) from Windows Update plus this PC's own" } else { "this PC's own; Windows Update's list couldn't be downloaded" }
        Ok "cacert.pem written: $($b.Count) trusted root certificates ($from)"
    } catch {
        if (Test-Path -LiteralPath $ca) { Warn "Couldn't refresh cacert.pem ($($_.Exception.Message)); keeping the old one." }
        else { throw "Couldn't write cacert.pem, which https streams need: $($_.Exception.Message)" }
    }
    switch (Set-MpvCaFile -Conf (Join-Path $ConfigDir 'mpv.conf') -CaFile $ca) {
        'added'   { Ok "mpv.conf: tls-ca-file added, so https streams can be verified" }
        'updated' { Ok "mpv.conf: tls-ca-file pointed at a missing file; now cacert.pem" }
        'kept'    { Ok "mpv.conf: tls-ca-file already set" }
        'custom'  { Warn "mpv.conf sets its own tls-ca-file; kept. If https streams don't start, point it at $ca." }
    }
}
