# the quick setup's own pieces (dot-source it after player-config.ps1; it uses the caller's $Repo,
# $ConfigDir and $SettingsDir).
#
# since 5.0.28 stremio's player loads one mpv config file of the user's choice. its full path is the whole
# content of %APPDATA%\Stremio\mpv-config.txt: utf-8, no bom, no line break. the player has no mpv config
# folder there (config-dir can't be set from a config file), so scripts aren't loaded by themselves and
# ~~/ leads nowhere: quick-setup.conf names each file with its full path.

$MinQuickVersion = [version]'5.0.28'
$QuickConf = 'quick-setup.conf'
$QuickRecord = 'quick-setup.json'
$QuickScripts = 'original-tracks.lua', 'stream-watchdog.lua'

function Get-SettingFile { Join-Path $SettingsDir 'mpv-config.txt' }
function Get-SettingBackup { Join-Path $SettingsDir 'mpv-config.before-stremiompv-relay.txt' }
function Read-Setting([string]$File = (Get-SettingFile)) {
    if (Test-Path -LiteralPath $File) { return [IO.File]::ReadAllText($File) }
    return ''
}
# only quick-setup.conf is ours: any other file is the user's choice, also one in our folder
function Test-OurSetting([string]$Path) {
    ($Path -replace '/', '\') -eq "$ConfigDir\$QuickConf"
}
function Test-QuickInstalled {
    (Test-OurSetting (Read-Setting)) -or (Test-Path -LiteralPath (Join-Path $ConfigDir $QuickRecord))
}

# points stremio at quick-setup.conf. returns the user's own config path if there was one, now in the backup
function Set-QuickSetting {
    $file = Get-SettingFile; $backup = Get-SettingBackup
    New-Item -ItemType Directory -Force -Path $SettingsDir | Out-Null
    $now = Read-Setting
    $own = ''
    if (-not (Test-OurSetting $now)) {
        if ($now) { Copy-Item -LiteralPath $file -Destination $backup -Force; $own = $now }
        else { Remove-Item -LiteralPath $backup -ErrorAction SilentlyContinue }
    }
    Write-TextAtomic $file (Join-Path $ConfigDir $QuickConf)
    return $own
}

# puts the setting back as it was. returns what it did, or nothing
function Undo-QuickSetting {
    $file = Get-SettingFile; $backup = Get-SettingBackup
    $now = Read-Setting; $before = Read-Setting $backup
    if (Test-OurSetting $now) {
        if ($before) {
            Move-Item -LiteralPath $backup -Destination $file -Force
            return "Stremio uses your own mpv config again: $before"
        }
        Remove-Item -LiteralPath $file
        return "Stremio's mpv config setting is back to its default."
    }
    if ($before) {
        Remove-Item -LiteralPath $backup
        return "Stremio's mpv config setting was changed after the install, so it's left alone. Before the install it was: $before"
    }
}

function Write-QuickConf {
    $lines = @('# written by install.cmd, and again every time it runs: put your changes in mpv.conf instead',
        "include=`"$ConfigDir\mpv.conf`"")
    # every script in scripts\, like the full setup does, except the one that re-patches stremio
    $lines += Get-ChildItem -LiteralPath "$ConfigDir\scripts" -Filter *.lua | Where-Object { $_.Name -ne 'stremio-autopatch.lua' } |
        Sort-Object Name | ForEach-Object { "script=`"$($_.FullName)`"" }
    Write-TextAtomic (Join-Path $ConfigDir $QuickConf) (($lines -join "`r`n") + "`r`n")
}

# the repo's copy or the default of an earlier version, unchanged
function Test-Default([string]$Name) {
    $repoCopy = Join-Path "$Repo\config" $Name
    ((Test-Path -LiteralPath $repoCopy) -and (Get-ConfigText (Join-Path $ConfigDir $Name)) -ceq (Get-ConfigText $repoCopy)) -or (Test-OldDefault $Name)
}

# quick-setup.json holds the hash of each file as installed, so restore.cmd can tell the ones the user edited
function Read-QuickRecord {
    $p = Join-Path $ConfigDir $QuickRecord
    try { if (Test-Path -LiteralPath $p) { return Get-Content -LiteralPath $p -Raw | ConvertFrom-Json } } catch { }
}
function Get-UneditedFiles {
    $record = Read-QuickRecord
    foreach ($n in 'mpv.conf', 'cacert.pem', 'script-opts\original-tracks.conf', 'scripts\original-tracks.lua', 'scripts\stream-watchdog.lua', 'scripts\stremio-autopatch.lua') {
        $p = Join-Path $ConfigDir $n
        if (-not (Test-Path -LiteralPath $p)) { continue }
        $hash = (Get-FileHash -LiteralPath $p).Hash
        if ($n -eq 'cacert.pem' -or ($record -and $record.files.$n -eq $hash) -or (Test-Default $n)) { [pscustomobject]@{ Name = $n; Hash = $hash } }
    }
}
function Save-QuickRecord([string]$StremioVersion) {
    $files = [ordered]@{}
    foreach ($f in Get-UneditedFiles) { $files[$f.Name] = $f.Hash }
    $text = [ordered]@{ stremioVersion = $StremioVersion; date = (Get-Date).ToString('s'); files = $files } | ConvertTo-Json
    Write-TextAtomic (Join-Path $ConfigDir $QuickRecord) $text
}

# for the full setup, whose player loads the same folder by itself: with both, every script would run twice
function Remove-QuickLink {
    $done = Undo-QuickSetting
    if ($done) { Ok "The quick setup is replaced by this one. $done" }
    Remove-Item -LiteralPath (Join-Path $ConfigDir $QuickConf), (Join-Path $ConfigDir $QuickRecord) -ErrorAction SilentlyContinue
}

function Get-RelayProcesses {
    Get-Process relay -ErrorAction SilentlyContinue |
        Where-Object { $_.Path -and $_.Path.StartsWith("$ConfigDir\relay\", [StringComparison]::OrdinalIgnoreCase) }
}

# undoes the quick setup: the setting first, then its files except the ones the user edited or added.
# returns $false when a file in use couldn't be deleted; running it again finishes the job
function Remove-QuickSetup {
    $done = Undo-QuickSetting
    if ($done) { Ok $done }
    # a setting of the user's own can name a file of this folder, whose tls-ca-file line names cacert.pem
    $used = Read-Setting
    $inUse = if ($used -and ($used -replace '/', '\').StartsWith("$ConfigDir\", [StringComparison]::OrdinalIgnoreCase)) { @(($used -replace '/', '\').Substring($ConfigDir.Length + 1), 'cacert.pem') } else { @() }
    $relay = Join-Path $ConfigDir 'relay'
    for ($i = 1; ; $i++) {
        try {
            foreach ($f in @(Get-UneditedFiles)) { if ($f.Name -notin $inUse) { Remove-Item -LiteralPath (Join-Path $ConfigDir $f.Name) } }
            if (Test-Path -LiteralPath $relay) { Remove-Item -LiteralPath $relay -Recurse -Force }
            break
        } catch {
            if ($i -ge 10) {
                Warn "Another program is using a file in $ConfigDir, so it couldn't be deleted: $($_.Exception.Message)"
                return $false
            }
            Start-Sleep -Milliseconds 500
        }
    }
    # half-written files of an install that was cut short
    foreach ($n in $QuickConf, $QuickRecord, 'mpv.conf', 'cacert.pem') { Remove-Item -LiteralPath (Join-Path $ConfigDir "$n.tmp") -ErrorAction SilentlyContinue }
    # last, so a run that stopped before is still seen as installed
    Remove-Item -LiteralPath (Join-Path $ConfigDir $QuickConf), (Join-Path $ConfigDir $QuickRecord) -ErrorAction SilentlyContinue
    foreach ($d in "$ConfigDir\script-opts", "$ConfigDir\scripts", $ConfigDir) {
        if ((Test-Path -LiteralPath $d) -and -not (Get-ChildItem -LiteralPath $d -Force)) { Remove-Item -LiteralPath $d }
    }
    if (Test-Path -LiteralPath $ConfigDir) {
        $left = @(Get-ChildItem -LiteralPath $ConfigDir -Recurse -File -Force | ForEach-Object { $_.FullName.Substring($ConfigDir.Length + 1) })
        if ($inUse) { Warn "Kept in ${ConfigDir}: $($left -join ', '). Your own mpv config setting uses that folder." }
        else { Warn "Kept in ${ConfigDir}, because you changed or added them: $($left -join ', '). Stremio doesn't read them any more; delete the folder if you don't want them." }
    } else { Ok "Removed the config, the scripts and the relay." }
    return $true
}
