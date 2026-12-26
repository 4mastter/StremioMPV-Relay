# copies the program to a folder of its own (dot-source it). install-full.ps1 uses it.
#
# the re-patch check runs from that copy, not from the folder install-full.cmd was run from. that folder may
# be deleted or moved afterwards, and when it's a git checkout it may be on another branch or half-edited
# the next time stremio closes; none of that should reach the player. only running install-full.cmd again
# brings the copy up to date.

function Get-AppDir { Join-Path $env:LOCALAPPDATA 'StremioMPV-Relay' }

# $To ends up with the same files as $From: files no longer in $From are deleted from it too
function Copy-AppFiles {
    param([Parameter(Mandatory)][string]$From, [Parameter(Mandatory)][string]$To)
    $src = [IO.Path]::GetFullPath($From).TrimEnd('\')
    $dst = [IO.Path]::GetFullPath($To).TrimEnd('\')
    # /MIR deletes what the source doesn't have, so the two must not overlap
    if ("$dst\".StartsWith("$src\", [StringComparison]::OrdinalIgnoreCase) -or "$src\".StartsWith("$dst\", [StringComparison]::OrdinalIgnoreCase)) {
        throw "$dst and $src overlap."
    }
    if (-not (Test-Path -LiteralPath (Join-Path $src 'install-full.ps1'))) { throw "$src isn't this program's folder." }
    $old = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        & "$env:SystemRoot\System32\robocopy.exe" $src $dst /MIR /R:2 /W:2 /XD .git .github .claude tests /XF *.zip /NFL /NDL /NJH /NJS /NP 2>&1 | Out-Null
        $code = $LASTEXITCODE
    } finally { $ErrorActionPreference = $old }
    # robocopy: 8 and above mean some files weren't copied
    if ($code -ge 8) { throw "robocopy returned $code." }
    Get-ChildItem -LiteralPath $dst -Recurse -File | Unblock-File -ErrorAction SilentlyContinue
}
