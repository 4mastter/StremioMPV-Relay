# AGENTS.md

This is the runbook for an AI agent that sets up StremioMPV Relay on a user's Windows PC. It assumes you know nothing else about the project. Read what applies to the setup you're installing before running anything.

## Which setup

| | Quick: `install.ps1` | Full: `install-full.ps1` |
|---|---|---|
| Use it when | Stremio is 5.0.28 or later. This is the default. | Stremio is 5.0.24 to 5.0.27 and the user can't update it, or the user asks for the newer libmpv |
| Takes | seconds | 20 minutes or more and about 5 GB of build tools |
| Stremio's program files | untouched | replaced by a build made on the PC |

Do the quick one unless the user asked for the full one. Read "Ground rules", "Quick setup" and "Sandboxed shells" and skip the rest: from "The end state of the full setup" to "Path B", everything is about the full setup only.

## Quick setup

Since 5.0.28, Stremio's player loads one mpv config of the user's choice. `%APPDATA%\Stremio\mpv-config.txt` holds its full path and nothing else (UTF-8, no BOM, no line break; Stremio doesn't trim it). Stremio applies that file over its own mpv options before the player starts (`src\stremio_app\mpv_config.rs` and `create_mpv` in `player.rs`), except `keep-open` and `loop-file`, which it sets afterwards.

1. Check, without changing anything:

   ```powershell
   powershell -NoProfile -ExecutionPolicy Bypass -File .\install.ps1 -WhatIf
   ```

   It stops with an `ERROR:` line if Stremio is missing, older than 5.0.28, not Stremio's signed exe, or already has the full setup. If it lists a config of the user's own, tell them it will be backed up and replaced.

2. Tell the user what it will do and get their OK, then run it. It asks nothing, needs no admin rights and never closes Stremio:

   ```powershell
   powershell -NoProfile -ExecutionPolicy Bypass -File .\install.ps1
   ```

   The last line is `DONE`, `PARTIAL` or `FAILED` (exit code 1, with the reason in the `ERROR:` line before it). `PARTIAL` (exit code 2) means everything is installed but `relay.exe` can't be built or can't run on this PC, so the main fix is off: tell the user, with the `Reason:` line. The usual causes are Smart App Control, which has no exceptions for single programs, and antivirus software. Don't change either yourself. Call `install.ps1`, not `install.cmd`, which ends with `pause`. In a sandboxed shell it stops and asks for `-Yes`, which lets it run outside the sandbox: ask the user first.

3. Ask the user to quit Stremio from its tray icon (closing the window only hides it), open it again, and set Settings > Player > "Play in external player" to Disabled.

4. Verify, with Stremio open. `[IO.Directory]::GetFiles('\\.\pipe\') -contains '\\.\pipe\stremio-mpv'` must be `True`: that pipe comes from our `mpv.conf`, so Stremio loaded it. Then use `tools\mpv-ipc.ps1` as in "Verify"; in the quick setup `mpv-version` is Stremio's own (v0.41.0-524-g5921fe50b in 5.0.28 to 5.0.31), `config-dir` is empty and `options/curl-enabled` gives "property not found". While a remote link plays, `user-data/stream-watchdog/relay` must be `yes`.

What it leaves in place:

- `%APPDATA%\stremio-mpv`: `mpv.conf`, `script-opts\original-tracks.conf` (both kept if the user edited them, unless `-ForceConfig`; unedited defaults of an earlier version are updated), `scripts\original-tracks.lua` and `scripts\stream-watchdog.lua` (always replaced), `relay\relay.exe` (built with Windows' own C# compiler, then started for a moment to see that it runs; one that doesn't is built again once), `cacert.pem`, `quick-setup.conf` and `quick-setup.json` (the hashes of the installed files, so `restore.ps1` can tell which ones the user edited).
- `mpv-config.txt` points at `quick-setup.conf`, which has an `include=` line for `mpv.conf` and a `script=` line for each `.lua` in `scripts\`. It's written again on every run, so edits go in `mpv.conf`. After adding a script, run `install.ps1` again.
- A config the user had set before is saved as `%APPDATA%\Stremio\mpv-config.before-stremiompv-relay.txt`.

This player has no mpv config folder, because mpv doesn't accept `config-dir` in a config file. So `~~/` leads nowhere in `mpv.conf` (write full paths), and `input.conf`, `fonts\` and the `script-opts` files of other scripts aren't read. Our two scripts find their own `script-opts` files and the relay from the folder they're in.

`restore.ps1` undoes it: the setting goes back as it was, and the installed files are deleted except the ones the user edited or added. It asks to close Stremio only if the relay is running. Stremio's updates don't affect the quick setup, and nothing runs in the background. Running the installer again refreshes `cacert.pem`.

### From one setup to the other

- Quick to full: run `install-full.ps1`. It puts Stremio's setting back and removes `quick-setup.conf`, since its own player loads the same folder and would run every script twice.
- Full to quick: `restore.ps1` first, then `install.ps1`, which refuses while the patched exe is in place. If an update of Stremio has already undone the full setup, `install.ps1` alone is enough: it also turns the automatic re-patching off.

## The end state of the full setup

1. Stremio's official Windows app (stremio-shell-ng) runs an exe built on this PC from Stremio's source plus a 7-line patch (`patch\config-loading.rs.txt`). The patch sets `config-dir` to `%APPDATA%\stremio-mpv`, `config` to `yes` and `load-scripts` to `yes` before libmpv initializes, so the built-in player loads that folder.
2. `libmpv-2.dll` in Stremio's folder is the build pinned in `config\mpv-pin.json` (shinchiro `20261108`, mpv v0.42.0-5-g55d3feb45, client API 2.6).
3. `%APPDATA%\stremio-mpv` holds `mpv.conf`, `scripts\original-tracks.lua`, `scripts\stream-watchdog.lua`, `scripts\stremio-autopatch.lua` and `script-opts\original-tracks.conf`, copied from `config\`, plus `cacert.pem` with Windows' trusted root certificates. `mpv.conf` has a `tls-ca-file="<full path of cacert.pem>"` line: without it every `https` stream fails with `tls: error:0A000086` and Stremio spins forever.
4. Stremio's official signed exe and dll are backed up in `%USERPROFILE%\stremio-mpv-build\original-<version>`, and `%USERPROFILE%\stremio-mpv-build\state.json` records what was installed.
5. In Stremio, Settings > Player > "Play in external player" is Disabled.
6. `%APPDATA%\stremio-mpv\relay\relay.exe` is built from `tools\relay\relay.cs` with Windows' own C# compiler (`relay.cs.sha256` next to it records the source), and `stream-watchdog.lua` plays remote links through it.
7. Re-patching after Stremio updates, tied to Stremio: when Stremio starts, `scripts\stremio-autopatch.lua` starts `tools\autopatch.ps1 -WaitPid <Stremio's pid>` (the path is in `%APPDATA%\stremio-mpv\autopatch-path.txt`), which sleeps at idle priority until that process ends. Stremio ends its process without shutting libmpv down, so mpv's `shutdown` event can't be used. The scheduled task "StremioMPV Relay autopatch" (as the user, no admin) runs the same script once at logon, for updates made while no patched Stremio ran. It waits for Stremio's updater, patches only while Stremio isn't running, and exits. Nothing runs between Stremio sessions. Closing Stremio's window only hides it in the tray; quitting is from the tray icon.
8. That script runs from a copy of this program in `%LOCALAPPDATA%\StremioMPV-Relay`, which `install-full.ps1` makes (without `.git`, `.github`, `.claude` and `tests`) each time it turns the re-patching on. The repo folder can be deleted, moved or edited afterwards without any of it reaching the player: only running `install-full.ps1` again brings the copy, the scripts and the relay up to date.
9. After a re-patch, `autopatch.ps1` checks the result itself: it starts the patched Stremio hidden in the tray (`--start-hidden --no-splash`), waits up to 60 seconds for the pipe `\\.\pipe\stremio-mpv` and closes it again (it leaves it open if its window is showing by then, since the user opened Stremio meanwhile). If Stremio ends before the pipe appears, it tries once more, and then puts Stremio's official files back from `original-<version>`, notifies the user and writes `autopatch-bad.txt` in the build folder, so that Stremio version isn't patched again by itself until the pinned libmpv or the patch changes, or `install-full.ps1` is run by hand.

Everything is built and downloaded on the user's PC. Never upload, commit or share the built exe, the DLL or the backup. This project doesn't redistribute builds of Stremio.

## Ground rules

- Ask the user before installing any tool (Git, Rust, Visual Studio 2022 Build Tools, 7-Zip), before closing Stremio, and before passing `-Yes` to `install-full.ps1`. `-Yes` answers yes to every prompt, including running the installer outside your sandbox and registering the scheduled task (tell the user about it; `-NoAutoPatch` leaves it out).
- Never print stream URLs: they can contain the user's API key. From the player, never print `path`, `filename`, `stream-open-filename`, the full `track-list` or whole `current-tracks/...` objects (external tracks carry addon URLs). Use the checks in "Verify".
- The mpv log (`log-file` in `mpv.conf`) is off by default. Don't turn it on unless the user asks. If they do, never paste its contents anywhere, and turn it off again when you're done.
- Don't touch the user's Stremio account or any other account. Nothing here needs them.
- Don't open issues or pull requests, or post anything anywhere, without the user's explicit consent.
- Don't run anything as administrator, and don't change Windows security settings (Smart App Control, antivirus, machine-wide execution policy).
- Don't overwrite the user's `mpv.conf` or `original-tracks.conf` without asking.

## Before you start the full setup

Collect the facts without changing anything. `tools\diagnose.ps1` is read-only and reports all of them; give it an `-OutFile` so it doesn't write to the user's Desktop:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\tools\diagnose.ps1 -OutFile "$env:TEMP\stremio-mpv-diagnose.txt"
```

What to look at:

- Windows is 64-bit and you're not running as administrator. `install-full.ps1` refuses to run from 32-bit PowerShell, or elevated while UAC is on (with UAC off, `EnableLUA` = 0, every process is elevated, so it goes on).
- Stremio's folder is the `InstallLocation` value under `HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\{DD3870DA-AF3C-4C73-B010-72944AB610C6}_is1`, or `%LOCALAPPDATA%\Programs\Stremio` if that's missing.
- `(Get-Item "<Stremio folder>\stremio-shell-ng.exe").VersionInfo.ProductVersion` is 5.0.24 or later, and the exe is x64.
- The exe is either Stremio's original (`Get-AuthenticodeSignature` returns `Valid` with a subject starting `CN=Smart Code OOD`) or the one recorded in `state.json`. Anything else is a fork or a manual build: stop and ask.
- Which build tools are missing.
- Whether your shell is sandboxed (see "Sandboxed shells and %APPDATA% redirection").

Then tell the user what will happen and get their OK: which tools will be installed with winget (accepting their licenses, about 5 GB for the Visual Studio Build Tools), that Stremio will be closed and started again, that the first run can take 20 minutes or more, and, if your shell is sandboxed, that the installer will run outside the sandbox.

## Path A: run the full installer

This is the preferred path. After the user agreed, from the repo root:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\install-full.ps1 -Yes
```

- Call `install-full.ps1` directly. `install-full.cmd` ends with `pause`, which would hang a non-interactive shell.
- Run it in the background and poll its output. The first run can take 20 minutes or more (installing the Build Tools and compiling); a run with nothing to rebuild takes seconds.
- Agent shells can't answer prompts. Without `-Yes`, the first prompt fails or counts as "no" and the run stops. That's why you ask the user first and then pass `-Yes`.
- The last line of output is `DONE` or `FAILED`. On failure, the line before it starts with `ERROR:` and the exit code is 1.
- In a sandboxed shell, the installer detects the redirection. With `-Yes` it starts itself again outside the sandbox through WMI, writes that run's output to a log in the build folder and streams it into your output. Without `-Yes` it stops and says to confirm with the user first.

What it does, in order, so you can follow its output:

1. Refuses to run from 32-bit PowerShell or elevated with UAC on, and checks for the sandbox (skipped with `-BuildOnly`).
2. Checks Stremio: found, x64, version 5.0.24 or later, and the exe is Stremio's signed original or the one in `state.json` (otherwise it stops unless `-Force`). Warns and asks if Smart App Control is on.
3. If Stremio is already patched by it (same version, exe and DLL hashes as in `state.json`), it only refreshes the config and prints `DONE`.
4. Build tools: offers to install Git (`Git.Git`), Rust (`Rustlang.Rustup`), the Visual Studio 2022 Build Tools with the C++ workload (`Microsoft.VisualStudio.2022.BuildTools`) and, if Windows' `tar` can't read `.7z`, 7-Zip (`7zip.7zip`) with winget. When winget is missing or doesn't leave the tool usable, it downloads the first three from their publishers into `<build folder>\downloads` and runs them silently: Git for Windows' latest 64-bit installer from GitHub (digest and signer `Johannes Schindelin` checked, `/CURRENTUSER`, no admin), `rustup-init.exe` from static.rust-lang.org (its published `.sha256` checked; it isn't signed) and `vs_BuildTools.exe` from aka.ms (signer `Microsoft Corporation`; one UAC prompt). Downloads go through Windows' `curl.exe` with resume, since the Rust CDN can drop a connection midway. 7-Zip has no such fallback. If the C++ tools or the Windows SDK are still missing after that, it adds them to the newest Visual Studio installation with the Visual Studio installer. It installs the Rust toolchain `stable-x86_64-pc-windows-msvc` (minimal profile) and uses it through `RUSTUP_TOOLCHAIN`.
5. Source: finds the tag `v<version>` (or `v<version>-*`) in Stremio/stremio-shell-ng, clones it with depth 1 into `shell-<version>` in the build folder, and checks that HEAD is the reviewed commit for known versions (5.0.26: `e13a0912b287f90283db63d5359dda805154bf32`).
6. Applies the patch with `tools\apply-patch.ps1`.
7. Builds with `cargo build --release --locked --target x86_64-pc-windows-msvc` into a shared target folder (`<build folder>\target`). If that fails, it prints "Build with --locked failed; retrying without it." and builds without `--locked`.
8. Gets libmpv: downloads the pinned `.7z` from shinchiro's GitHub releases, or, once GitHub has dropped that release, from the `mirror` the pin names (or reuses a cached copy whose hash matches), checks it against the SHA-256 in `config\mpv-pin.json` (a build chosen with `-MpvTag` is looked up through GitHub's API and checked against its digest), extracts `libmpv-2.dll` and `include\mpv\client.h`, checks the DLL hash, checks client API 2.x, and checks that the DLL loads on this PC (it needs `vulkan-1.dll` from the GPU driver). Nothing in Stremio's folder has changed up to this point.
9. Installs: checks Stremio didn't update itself meanwhile, checks it can write to Stremio's folder, closes Stremio (after asking), backs up both official signed files to `original-<version>` if that backup doesn't exist yet, and copies the new exe and DLL.
10. Copies the config (both scripts are always replaced), warns about other `.lua` scripts in `scripts\`, writes `cacert.pem` and the `tls-ca-file` line in `mpv.conf` (`tools\ca-bundle.ps1`), writes `state.json` and deletes old `shell-*` and `libmpv-*` folders. When Stremio is already patched (step 3) it does the config part only, and warns if Stremio is running, since the player reads the config when Stremio starts.
11. Builds `relay\relay.exe` in the config folder with `tools\relay\build.ps1` when `relay.cs` changed or the installed one doesn't run, and warns if it can't run on this PC (a running relay's exe is renamed out of the way first), and, after asking, copies the program to `%LOCALAPPDATA%\StremioMPV-Relay` (`tools\app-copy.ps1`), writes `autopatch-path.txt` and registers the scheduled task with `tools\autopatch-task.ps1`, both pointing at that copy. If the copy can't be made, it warns and points them at the repo folder instead. All of this also happens on the already-patched path.
12. Starts Stremio and waits up to 60 seconds for the pipe `\\.\pipe\stremio-mpv` ("The patched player started and loaded your config."). If Stremio can't be started, or no `stremio-shell-ng` from its folder runs for 3 seconds (Smart App Control or an antivirus blocking the locally built exe, or a crash), it rolls back: deletes `state.json` and `autopatch-path.txt`, removes the scheduled task, puts the backed-up official exe and DLL back, starts Stremio again and fails with "Windows didn't let the patched Stremio run".

Flags:

| Flag | Effect |
|---|---|
| `-Yes` | Answers yes to every prompt: installing tools with winget (accepting their licenses), closing Stremio, going on with Smart App Control on, and running outside the sandbox. Only after the user agreed. |
| `-StremioDir <path>` | Stremio's folder, when it isn't the registry location or the default. |
| `-WorkDir <path>` | Build folder (default `%USERPROFILE%\stremio-mpv-build`). It holds the backup. |
| `-MpvTag pinned\|latest\|<yyyymmdd>` | Which shinchiro build to use. Default `pinned`. |
| `-AllowUnpinned` | Accepts a build other than the pinned one, checked only against GitHub's digest. Ask the user first. |
| `-BuildOnly` | Builds and downloads only. Doesn't touch Stremio or the config, and skips the sandbox check. |
| `-ForceConfig` | Overwrites `mpv.conf` and `script-opts\original-tracks.conf`, losing the user's edits. Ask first. |
| `-Force` | Rebuilds and reinstalls even if already patched. It also overwrites an exe that is neither official nor in `state.json`, and skips the reviewed-commit check. Ask first. |
| `-NoLaunch` | Doesn't start Stremio at the end. |
| `-NeverClose` | If Stremio is running when its files must be replaced, stops with nothing changed instead of closing it. The scheduled task uses it. |
| `-NoAutoPatch` | Doesn't register the scheduled task. |
| `-Unattended` | For `tools\autopatch.ps1`: never installs or modifies build tools (stops instead), skips the sandbox probe, and stops if `state.json` is missing, so a restored Stremio isn't patched again. |
| `-ConfigDir <path>` | Testing only: copies the config somewhere else. The patched player always reads `%APPDATA%\stremio-mpv`. |
| `-LogFile <path>` | Also writes a transcript there. |

`-Relaunched` is used internally for the run outside the sandbox.

## Path B: the full setup by hand

Use this when the installer can't run, or to debug one step. It produces the same result as Path A. In a sandboxed shell, every write to `%APPDATA%` or Stremio's folder, and every Stremio launch, has to happen in a process started through WMI (see the sandbox section), so prefer Path A there.

```powershell
$repo = '<this repo>'
$work = "$env:USERPROFILE\stremio-mpv-build"
$stremio = '<Stremio folder>'
$ver = (Get-Item "$stremio\stremio-shell-ng.exe").VersionInfo.ProductVersion
New-Item -ItemType Directory -Force $work | Out-Null
```

1. Tools. After the user agreed, install what's missing:

   ```powershell
   winget install --id Git.Git --exact --silent --accept-source-agreements --accept-package-agreements
   winget install --id Rustlang.Rustup --exact --silent --accept-source-agreements --accept-package-agreements
   winget install --id Microsoft.VisualStudio.2022.BuildTools --exact --silent --accept-source-agreements --accept-package-agreements --override "--quiet --wait --norestart --nocache --add Microsoft.VisualStudio.Workload.VCTools --includeRecommended"
   rustup toolchain install stable-x86_64-pc-windows-msvc --profile minimal
   ```

   The C++ tools are there when `& "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe" -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath` prints a path. The Windows SDK is there when `rc.exe` exists under `<KitsRoot10>\bin\*\x64\`, with `KitsRoot10` read from `HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows Kits\Installed Roots`. Stremio's `build.rs` needs `rc.exe`. After installing, open a new shell, or add `%USERPROFILE%\.cargo\bin` and Git's `cmd` folder to `PATH`.

2. Source. Use the tag `v<version>`; if it doesn't exist, look for `v<version>-*` in `git ls-remote --tags --refs https://github.com/Stremio/stremio-shell-ng.git`.

   ```powershell
   git -c advice.detachedHead=false clone --quiet --depth 1 --branch "v$ver" https://github.com/Stremio/stremio-shell-ng.git "$work\shell-$ver"
   $head = (git -C "$work\shell-$ver" rev-parse HEAD).Trim()
   ```

   For 5.0.26, `$head` must be `e13a0912b287f90283db63d5359dda805154bf32`. If it isn't, stop and tell the user. For versions not listed in `$KnownShellCommits` in `install-full.ps1` there's no reviewed commit; tell the user you're building the tag as published.

3. Patch:

   ```powershell
   & "$repo\tools\apply-patch.ps1" -Source "$work\shell-$ver"
   ```

   It inserts `patch\config-loading.rs.txt` right before the only line in `src\stremio_app\stremio_player\player.rs` that starts with eight spaces and `set_property!("wid"`, and does nothing if the file already sets `config-dir`. `patch\player.rs.diff` shows the result for 5.0.26.

4. Build. `RUSTUP_TOOLCHAIN` overrides the `rust-toolchain.toml` in Stremio's source.

   ```powershell
   $env:RUSTUP_TOOLCHAIN = 'stable-x86_64-pc-windows-msvc'
   $env:CARGO_TARGET_DIR = "$work\target"
   Push-Location "$work\shell-$ver"
   cargo build --release --locked --target x86_64-pc-windows-msvc
   Pop-Location
   $built = "$work\target\x86_64-pc-windows-msvc\release\stremio-shell-ng.exe"
   ```

   If `--locked` fails, building without it lets cargo pick dependency versions other than the ones in Stremio's `Cargo.lock`. The installer does that automatically; if you do it by hand, tell the user.

5. libmpv. Download the pinned build and check it against both GitHub's digest and the pin:

   ```powershell
   $pin = Get-Content "$repo\config\mpv-pin.json" -Raw | ConvertFrom-Json
   $rel = Invoke-RestMethod "https://api.github.com/repos/shinchiro/mpv-winbuild-cmake/releases/tags/$($pin.tag)" -Headers @{ 'User-Agent' = 'StremioMPV-Relay' }
   $asset = $rel.assets | Where-Object name -eq $pin.asset
   $mpvDir = "$work\libmpv-$($pin.tag)"
   New-Item -ItemType Directory -Force $mpvDir | Out-Null
   $archive = Join-Path $mpvDir $pin.asset
   Invoke-WebRequest $asset.browser_download_url -OutFile $archive -UseBasicParsing
   $h = (Get-FileHash $archive -Algorithm SHA256).Hash.ToLower()
   ($h -eq $pin.sha256) -and ("sha256:$h" -eq $asset.digest)    # must be True
   ```

   The download URL must start with `https://github.com/shinchiro/mpv-winbuild-cmake/releases/download/`. If the release no longer exists (shinchiro keeps about 30 builds) and the pin has a `mirror`, download that URL instead (it must start with `https://downloads.sourceforge.net/project/mpv-player-windows/`) and check the file against `$pin.sha256` alone. With no mirror, stop and ask: the options are a newer version of this repo, or `-MpvTag latest -AllowUnpinned`, which trusts GitHub's digest alone.

   Extract only the two files you need. Windows' own `tar` reads `.7z` only when `tar --version` mentions `liblzma`, which some Windows 10 builds don't:

   ```powershell
   New-Item -ItemType Directory -Force "$mpvDir\ex" | Out-Null
   & "$env:SystemRoot\System32\tar.exe" -xf $archive -C "$mpvDir\ex" libmpv-2.dll include/mpv/client.h
   # without liblzma, use 7-Zip instead:
   # & "$env:ProgramFiles\7-Zip\7z.exe" x -y "-o$mpvDir\ex" $archive libmpv-2.dll include\mpv\client.h
   ```

   Then check that `(Get-FileHash "$mpvDir\ex\libmpv-2.dll").Hash` equals `$pin.dllSha256` (case doesn't matter), that `include\mpv\client.h` contains `#define MPV_CLIENT_API_VERSION MPV_MAKE_VERSION(2,`, and that the DLL loads on this PC:

   ```powershell
   Add-Type -Namespace StremioMpvNative -Name K32 -MemberDefinition '[DllImport("kernel32",SetLastError=true,CharSet=CharSet.Unicode)] public static extern IntPtr LoadLibraryExW(string p,IntPtr h,uint f); [DllImport("kernel32")] public static extern bool FreeLibrary(IntPtr h);'
   $hd = [StremioMpvNative.K32]::LoadLibraryExW("$mpvDir\ex\libmpv-2.dll", [IntPtr]::Zero, 0x1100)
   if ($hd -eq [IntPtr]::Zero) { 'does not load' } else { [void][StremioMpvNative.K32]::FreeLibrary($hd); 'loads' }
   ```

   If it doesn't load, stop: nothing has been changed yet. It needs `vulkan-1.dll` in `System32`, which comes with the GPU driver, so the user should install or update their GPU driver.

6. Install. Check that `(Get-Item "$stremio\stremio-shell-ng.exe").VersionInfo.ProductVersion` is still `$ver` (Stremio can update itself during a long build). Ask the user, then close Stremio:

   ```powershell
   $mine = { Get-Process stremio-shell-ng, stremio-runtime -ErrorAction SilentlyContinue | Where-Object { $_.Path -like "$stremio\*" } }
   & $mine | ForEach-Object { [void]$_.CloseMainWindow() }
   Start-Sleep 3
   & $mine | Stop-Process -Force
   ```

   Back up the official files only if `$work\original-$ver\stremio-shell-ng.exe` doesn't exist yet, and only if both files are Stremio's signed originals (status `Valid`, subject starting `CN=Smart Code OOD`). Never overwrite an existing backup.

   ```powershell
   New-Item -ItemType Directory -Force "$work\original-$ver" | Out-Null
   Copy-Item "$stremio\stremio-shell-ng.exe", "$stremio\libmpv-2.dll" "$work\original-$ver"
   Copy-Item $built "$stremio\stremio-shell-ng.exe" -Force
   Copy-Item "$mpvDir\ex\libmpv-2.dll" "$stremio\libmpv-2.dll" -Force
   ```

7. Config, in `%APPDATA%\stremio-mpv`:
   - Create `scripts` and `script-opts`.
   - Always copy `config\scripts\original-tracks.lua`, `config\scripts\stream-watchdog.lua` and `config\scripts\stremio-autopatch.lua` into `scripts\`.
   - Copy `config\mpv.conf` and `config\script-opts\original-tracks.conf` only if they don't exist yet. If they do, keep them and tell the user how they differ from the repo's copies.
   - If `scripts\` contains other `.lua` files, tell the user: another script that picks tracks will fight with `original-tracks.lua`.
   - Write `cacert.pem` and the `tls-ca-file` line. This is needed in every install, also when the user's `mpv.conf` was kept:

     ```powershell
     . "$repo\tools\ca-bundle.ps1"
     Export-CaBundle -Path "$env:APPDATA\stremio-mpv\cacert.pem"          # Count, FromWindowsUpdate
     Set-MpvCaFile -Conf "$env:APPDATA\stremio-mpv\mpv.conf" -CaFile "$env:APPDATA\stremio-mpv\cacert.pem"
     ```

     `Set-MpvCaFile` returns `added`, `updated`, `kept` or `custom` (the user's own existing file, left alone). mpv doesn't expand `~~` in `tls-ca-file`, so the line holds the full path.

   - Build the relay: `& "$repo\tools\relay\build.ps1" -Out "$env:APPDATA\stremio-mpv\relay\relay.exe"`, then write the SHA-256 of `tools\relay\relay.cs` to `relay\relay.cs.sha256` next to it.

8. `state.json`. Later `install-full.ps1` runs use it to recognise the exe as theirs; without it they refuse to overwrite a non-official exe unless `-Force`. The scheduled task reads it too.

   ```powershell
   @{ version = $ver; exeHash = (Get-FileHash "$stremio\stremio-shell-ng.exe").Hash; dllHash = (Get-FileHash "$stremio\libmpv-2.dll").Hash
      mpvTag = $pin.tag; shellCommit = $head; stremioDir = $stremio; date = (Get-Date).ToString('s') } | ConvertTo-Json | Set-Content "$work\state.json" -Encoding UTF8
   ```

   `exeHash` and `dllHash` are the SHA-256 of the installed files as `Get-FileHash` prints them (uppercase hex).

   With the user's OK, turn on re-patching. Copy the program first, then point both triggers at the copy:

   ```powershell
   . "$repo\tools\app-copy.ps1"
   $app = Get-AppDir                                   # %LOCALAPPDATA%\StremioMPV-Relay
   Copy-AppFiles -From $repo -To $app
   [IO.File]::WriteAllText("$env:APPDATA\stremio-mpv\autopatch-path.txt", "$app\tools\autopatch.ps1")
   & "$app\tools\autopatch-task.ps1"
   ```

   `autopatch-task.ps1 -Status` shows the task, `-Remove` deletes it.

9. Start Stremio (through WMI if your shell is sandboxed) and check that the pipe appears within about 20 seconds: `[IO.Directory]::GetFiles('\\.\pipe\') -contains '\\.\pipe\stremio-mpv'`. Then run the checks in "Verify".

10. Ask the user to set Settings > Player > "Play in external player" to Disabled.

Optionally, delete `shell-*` and `libmpv-*` folders in `$work` from older versions.

## Sandboxed shells and %APPDATA% redirection

Some desktop agent apps, including the Claude desktop app, run their shell in a sandbox where writes to `%APPDATA%` (and sometimes `%LOCALAPPDATA%`) are silently redirected to a private folder, for example `%LOCALAPPDATA%\Packages\<app>\LocalCache\Roaming\...`. Your own reads and tests look fine, but Stremio, started by the user, reads the real folder and finds nothing.

Both installers handle this. `install-full.ps1` writes probe files to `%APPDATA%` and to Stremio's folder, checks them from a process started through WMI (which runs outside the sandbox), and if they were redirected it starts itself outside the sandbox, but only with `-Yes`. `install.ps1` does the same with the two folders it writes to. `restore.ps1` only detects it: it stops and asks the user to double-click `restore.cmd`.

To check by hand:

```powershell
$work = "$env:USERPROFILE\stremio-mpv-build"
New-Item -ItemType Directory -Force $work | Out-Null
$probe = Join-Path $env:APPDATA 'stremio-mpv-probe.tmp'
$out = Join-Path $work 'probe.txt'
[IO.File]::WriteAllText($probe, 'probe')
Invoke-CimMethod -ClassName Win32_Process -MethodName Create -Arguments @{ CommandLine = "cmd /c (if exist `"$probe`" (echo REAL) else (echo REDIRECTED)) > `"$out`"" } | Out-Null
Start-Sleep 2
Get-Content $out        # REAL or REDIRECTED
Remove-Item $probe, $out
```

Keep the parentheses around the whole `if ... else ...`. Without them, cmd applies `> "<out>"` only to the `else` branch, so a REAL result never reaches the file.

When writes are redirected:

- Prefer Path A with `-Yes`, after asking the user.
- For manual steps, stage files in a folder that isn't redirected (the build folder under `%USERPROFILE%` works) and copy them with a process started through `Win32_Process.Create`, writing its output to a file you can read.
- Start Stremio through WMI too, so it reads the real config.
- Keep paths under 260 characters. Longer paths break `tar`, `Copy-Item` and mpv's script loading.

## Verify

Query the player with `tools\mpv-ipc.ps1`. Run it inside your current PowerShell session with the call operator, not as a separate `powershell -File` process:

```powershell
& .\tools\mpv-ipc.ps1 -Commands '["get_property","mpv-version"]', '["get_property","config-dir"]', '["get_property_string","options/curl-enabled"]', '["get_property_string","options/network-timeout"]', '["get_property_string","options/stream-lavf-o"]', '["get_property_string","options/tls-verify"]', '["get_property_string","options/tls-ca-file"]'
```

Expected as soon as Stremio is running (no playback needed) with the full setup; "Quick setup" lists what differs there:

| Property | Expected |
|---|---|
| `mpv-version` | `mpv v0.42.0-5-g55d3feb45`, the `mpvVersion` in `config\mpv-pin.json` |
| `config-dir` | ends in `\stremio-mpv` |
| `options/curl-enabled` | `no` |
| `options/network-timeout` | `15` (`15.000000` as a string) |
| `options/stream-lavf-o` | contains `reconnect_at_eof=1` |
| `options/tls-verify` | `yes` |
| `options/tls-ca-file` | ends in `\stremio-mpv\cacert.pem`, and that file exists |

If the user kept an older `mpv.conf`, `curl-enabled`, `network-timeout` and `stream-lavf-o` can differ. Tell them; don't change it on your own.

During playback (ask the user to start something):

| Property | What it tells you |
|---|---|
| `aid`, `sid` | The selected audio and subtitle track ids. |
| `current-tracks/audio/lang`, `current-tracks/sub/lang` | Their language tags. |
| `sub-visibility` | `false` while candidates are being tested hidden. |
| `sub-scale` | Follows Stremio's size setting: 100% is 0.66. |
| `sub-color` | `#E0FFFFFF` while Stremio's text color is its default. |

When the user says playback keeps stopping to buffer, run `tools\diagnose.ps1` while it plays. Its player section shows `network speed now`, `video needs (average)`, `buffered ahead` and `waiting for data`, without URLs. A speed far below what the video needs, while buffered ahead stays near zero, is a slow connection: `stream-watchdog.lua` should replace it within a few seconds (see "How stream-watchdog.lua decides"). If it stays slow after that, the server or the user's line is the limit, and the player shows a message saying so. Don't conclude that from one reading: a single connection can be slow while a new one to the same link is fast, and the speed changes from minute to minute. Never test the stream URL yourself with another tool unless the user agrees, and never print it.

For an overview of the tracks, use `tools\diagnose.ps1`: it prints a reduced track list (id, type, lang, title, codec, default, forced, selected) with URLs and the user name removed. The track script's own messages go to the mpv log, which is off, so judge it by these properties.

Signs a user can check alone: the exe's Properties has no Digital Signatures tab, and Continue Watching keeps progress.

The repo also has automated tests (`tests\run-all.ps1`, described in `tests\README.md`): lint, the track script against generated fixtures with simulated Stremio interference, and the network settings against a fault-injecting server. They run on every push in GitHub Actions; run them locally if you change `config\` or the scripts.

## Reference setup (full)

The author's working setup, checked on 2026-10-20:

| Item | Value |
|---|---|
| Windows | 11 Pro, x64 |
| Stremio | 5.0.26, official app |
| Official `stremio-shell-ng.exe` before patching | sha256 `23c301325bd13dd6c00471a5255d93e1f928431e1ea4a1ba4a29ba98a771e293`, signed by Smart Code OOD |
| Official `libmpv-2.dll` before patching | sha256 `c8d267f66bc1352cae1168362f11e7ca7a39fa898985527ca584199e966f6e5b` (mpv v0.41.0-524-g5921fe50b), signed by Smart Code OOD |
| Stremio source | tag `v5.0.26`, commit `e13a0912b287f90283db63d5359dda805154bf32` |
| Rust | 1.99 stable, `x86_64-pc-windows-msvc` |
| C++ tools | Visual Studio 2022 Build Tools (C++ tools and Windows SDK) |
| libmpv archive | shinchiro `20261108`, `mpv-dev-x86_64-20261108-git-55d3feb45c.7z`, sha256 `7c147cb7ceaba717414e782ef4398de728f679db6e86daaa8aeb175670cb7994` |
| Installed `libmpv-2.dll` | sha256 `cd99c0f06abd0090a4d216f24755aefa2d7cc594b623959dce961dc52333cd46` (mpv v0.42.0-5-g55d3feb45, client API 2.6) |
| Stremio settings | "Play in external player" Disabled, subtitle size 100%, everything else default |

The patched exe's hash differs from machine to machine. That's expected.

## What to tell the user at the end

Keep it short and leave out stream URLs. After the quick setup: the Stremio version, that its program files weren't touched, whether a config of their own was backed up, whether `relay.exe` was built, what the checks said, and that `restore.cmd` undoes it. After the full setup:

- The Stremio version, that `stremio-shell-ng.exe` is now the locally built, unsigned patched exe, and where the backup of the official files is.
- The libmpv version from `mpv-version`.
- Which config files were written and which of the user's own were kept.
- The results of the checks in "Verify", and anything that didn't match.
- Any warnings: other scripts in `scripts\`, Smart App Control, a build without `--locked`, an unpinned libmpv.
- Whether `relay.exe` was built and the scheduled task registered (`tools\autopatch-task.ps1 -Status`), and that the re-patching runs from the copy in `%LOCALAPPDATA%\StremioMPV-Relay`, so this folder can go, and a newer version of the repo takes effect only after `install-full.cmd` is run again.
- What's left for them: set "Play in external player" to Disabled, run `install-full.cmd` after every Stremio update if they didn't want the scheduled task, and use `restore.cmd` to undo everything (it also removes the task).

## Stop and ask the user when

- A tool needs installing, Stremio needs closing, or `-Yes` or the run outside the sandbox is needed, and you don't have their OK yet.
- The installer says the exe is "neither Stremio's signed original nor one this installer built". Don't add `-Force` on your own.
- The tag points to a different commit than the reviewed one ("not the reviewed commit"). Don't get around it with `-Force`.
- The patch anchor isn't found exactly once.
- The pinned libmpv is gone or a checksum doesn't match. Never work around a checksum, and use `-AllowUnpinned` only with the user's OK.
- libmpv doesn't load on this PC (Vulkan, GPU driver).
- Smart App Control is on.
- Stremio is older than 5.0.24 (5.0.28 for the quick setup), isn't x64, or isn't the official app.
- The user's `mpv.conf` or `original-tracks.conf` differ from the repo's. Overwriting them with `-ForceConfig` loses their edits.
- `restore.ps1` reports a sandbox. The user has to double-click `restore.cmd`.
- `autopatch.log` or a notification says a re-patch failed. Read `autopatch-install.log` in the build folder, then treat it like any failed `install-full.ps1` run.
- `autopatch.log` says the patched Stremio didn't start and Stremio's own files went back (`autopatch-bad.txt` exists; `tools\diagnose.ps1` shows it as "re-patch given up on"). Stremio works, unpatched. Don't delete that file or run `install-full.ps1` to force another try without telling the user why the last one was undone.
- Anything fails in a way this file doesn't cover.

## If the patch doesn't apply

`tools\apply-patch.ps1` stops with "Patch anchor found N times in player.rs (expected 1)" when Stremio has changed that code. Nothing has been installed at that point. To fix it:

1. In `src\stremio_app\stremio_player\player.rs`, find where libmpv is created. In 5.0.26, `create_mpv` calls `Mpv::with_initializer(|initializer| { ... })` and defines a `set_property!` macro inside it.
2. The three properties (`config-dir` = `%APPDATA%\stremio-mpv`, `config` = `yes`, `load-scripts` = `yes`) must be set inside that initializer, before `mpv_initialize`. libmpv reads config files and loads scripts during initialization, and its default is `config=no`.
3. Pick a new anchor line that appears exactly once, right where the patch should go, and change `$anchor` in `tools\apply-patch.ps1`. Keep the `StremioMPV Relay` marker comment in `patch\config-loading.rs.txt`: the upstream canary looks for it. The script skips a tree that already sets `config-dir`.
4. Build, install and run the checks in "Verify". Patch nothing else in Stremio.
5. With the user's consent, offer the change upstream as a pull request (see CONTRIBUTING.md), including a regenerated `patch\player.rs.diff`.

## How stream-watchdog.lua decides

A CDN sometimes hands out a connection that keeps sending far below the video's bitrate. FFmpeg's reconnect options only act when nothing arrives for `network-timeout` seconds, so a slow connection is kept until the server closes it, and playback stops to buffer every few seconds. The script runs on every file and replaces such a connection.

- It watches only remote network streams that can seek: not local files, not HLS or DASH, and not hosts on this PC (`127.0.0.1`, `localhost`, `::1`), which is how Stremio's own server serves torrents. `allow_local=yes` in `script-opts\stream-watchdog.conf` lifts the last limit (the tests use it).
- It does nothing for 8 seconds after a file loads or any seek, so the cache can fill.
- It acts when playback is waiting for data (`paused-for-cache`) for `stall_seconds` (2), or starts waiting again within 60 seconds of the previous wait, and the average download speed of the last 5 seconds is below 1.5 times the video's average bitrate (`file-size` / `duration` × `speed`). A connection faster than that isn't the problem, so it's left alone. With no known size or duration (live streams), it does nothing.
- To get a new connection, it seeks 0.05 s past the end of the cached data (`demuxer-cache-state/cache-end`). A target outside the cache makes the demuxer send a new request, which FFmpeg opens on a new connection. When playback restarts there, it seeks back to the position before the wait, which is normally still cached, so nothing is skipped and no further request is made.
- 6 seconds later it checks the new connection: if the cache isn't full and the speed is still below 1.5 times the bitrate, that counts as slow. After two slow new connections in a row, or 4 new connections within 5 minutes (`max_reconnects`), it stops for 5 minutes. When the speed is below the bitrate itself, it shows "The server sends X MB/s and this video needs Y MB/s: it's the server or the network, not the player" for 8 seconds.

Its messages go to the mpv log, which is off. The network tests `slow`, `tls-slow` and `slowall` cover it.

### The relay

When `relay\relay.exe` exists (and `relay` isn't `no` in `stream-watchdog.conf`), an `on_load` hook rewrites `stream-open-filename` for every remote `http(s)` link to `http://127.0.0.1:<port>/<token>/<base64url of the link>`. `path`, which Stremio reads, stays the original link. The seek trick above stays off for those files, since the relay handles slow connections itself. Played directly instead: links ending in `.m3u8`/`.m3u`/`.mpd` (HLS and DASH segments are named relative to the playlist's own URL), links with credentials (`user:pass@`), and links while `http-header-fields`, `referrer` or `cookies-file` is set, since the relay sends only the range and the User-Agent. If a link fails to open through the relay, an `on_load_fail` hook opens it again directly (as `lavf://<link>`, which mpv needs to retry).

- The script starts `relay.exe` as a subprocess of the player on the first such link, with `--ready-file %TEMP%\stremiompv-relay-<player pid>.json`, `--parent-pid <player pid>`, `--connections 4` and `--log ~~/relay/relay.log`, and waits up to 3 seconds for the ready file (`{"port":…,"token":…,"pid":…}`). If it doesn't come, the link plays directly.
- The relay listens only on `127.0.0.1` and answers only requests with its random token. It splits each requested range into chunks, downloads up to 4 at once on separate connections, streams the first one as it arrives, replaces the connection of a chunk that is far slower than the others or stops for 2 seconds (the slow one is closed first, so the server never has more than 4 requests of this PC in flight, all the player's requests together), and retries failed chunks (resets, 5xx, 503) for up to a minute before closing the player's connection, so FFmpeg's own reconnect takes over. After two failures on a redirected CDN link it resolves the original link again (another node), and a session that failed doesn't leave that link cached. Servers that answer a range with less than asked are followed up with requests for the rest. Sends to the player never block, so a player that closes during a seek can't leave a session behind.
- Connections are kept alive between requests (idle ones are closed after 15 s), and one dropped with less than 1 MB left reads the rest and stays open, so seeks don't cost new ones; until the player has read 256 KB of a request, only one small chunk is fetched. A new TCP/TLS connection per 4 MB chunk (up to 320 a minute) made one CDN reset every connection and refuse new ones, the link being watched included, for 6 to 15 minutes or more. Keeping the connections wasn't enough: the block came back each time the relay had sent some 300 requests within a minute, which 4 MB chunks from a fast CDN do whenever a gigabyte or more is fetched in one go (see below for why that happened on every open). So the relay counts requests, not only connections: all its upstream requests together are limited to 30 at once and 2 a second after that (150 in any minute), chunks last about 3 s on a connection and can be up to 16 MB (`--chunk-mb`), and the time a request waits for its turn doesn't count as the server being slow. Playback needs a fraction of that, and a full-speed read still gets up to 32 MB/s. New connections to a server are limited to 10 at once and 1.5 a second after that, and after 3 failed ones (resets, refusals, 429, 503) within 10 s none are opened for 2 s, then 4, 8, 16, 32 and 60 s while they keep failing (a block has lasted from 5 to over 30 minutes, so one try a minute is enough); a `Retry-After` from the server is kept, up to 30 s; meanwhile, and for 5 s after any failure, no extra connections are added for slow chunks. When every running connection stalls or crawls at once, it's the server or the line, and none are added either.
- For a file that plays through the relay, the script sets `request_size` (16 MB, `relay_request_mb`) and `recv_buffer_size` (1 MB) in that file's `stream-lavf-o`, so FFmpeg asks the relay for the video 16 MB at a time. The relay sends for as long as the player's connection takes data, and that alone doesn't hold it back everywhere: on Windows build 26300 a TCP connection to `127.0.0.1` with the default receive buffer took over a gigabyte in 6 s from a sender whose receiver never read (the same test over the PC's LAN address stopped at 0.3 MB, and at 10 MB with a fixed receive buffer). There the relay fetched the rest of the file at full speed on every open and again each time it finished, gigabytes for minutes of video, which is what kept reaching the CDN's request limit. Asked for one piece at a time, it fetches what the player reads plus at most one piece. A request that starts where the last one ended skips the small first chunk. `relay.log` shows it: the player's requests read `GET bytes=a-b` with 16 MB between them, not one `GET bytes=a-` to the end of the file. If they don't, the libmpv's FFmpeg has no `request_size`.
- Download services usually advise 4 connections or fewer for a download manager and not using one link from several apps at once, and their links expire after a few hours. So `relay_connections` stays at 4 or less, and nothing here may be changed to get around a block: when the server refuses, the relay waits.
- What the PC's own network does wrong isn't held against the server: a failed name lookup, an unreachable network, or any failure while Windows has no network at all causes no pause, so the usual retries (at most 5 s apart) find the connection as soon as it's back. Connections that get no answer at all pause for 4 s at most and never count as a block.
- From the third pause in a row with nothing answered in between, after the server itself reset, refused or throttled connections, the relay takes the server to be blocking this address: it logs it and keeps a file `<ready file>.blocked` until the server answers again, or until nothing has been tried for 90 s. `stream-watchdog.lua` looks for that file every 2 s and, while playback can't go on (not idle, not paused by the user), shows "The server is refusing connections for now. It stops by itself, usually within half an hour: wait instead of retrying". `user-data/stream-watchdog/blocked` says the same. While a file is still opening, Stremio's own loading screen covers the player, so the message may only be visible once playback had started. A relay installed during a block looks broken (its first request is reset, and the direct fallback fails too): check `relay.log` before changing anything.
- If the relay stops during playback, the script starts it again with the same port and token, so FFmpeg's reconnect finds it. It exits when the player exits and after 5 minutes without a client (common once a whole episode is cached); only exits within 30 seconds of starting count towards the limit of 5 restarts per file. A relay started fresh for a new file takes any free port.
- Its log has one line per request (range, size, speed, upstream requests, new connections among them, replaced connections, retries, and `cdn X MB/s per connection`: the average rate of its connections while they downloaded, which is what the CDN delivers, unlike the request's own speed, which drops to the video's bitrate once the player's cache is full) and never a link, host or query. It's capped at about 1 MB.
- `tools\diagnose.ps1` sums it up in "CDN speed (relay.log, last 7 days)": per day, the downloads of 16 MB or more, the median and lowest per-connection CDN speed, and the replaced connections and retries. Only if 4 times the lowest stays below what the videos need for days is the CDN worth changing: if the user's service offers a speed test and a choice of CDN, they can change it in their account. Never change the user's account settings yourself.
- `user-data/stream-watchdog/relay` says `yes` when the current file plays through it, or why not. `tools\diagnose.ps1` shows it as "through the relay".

`tests\relay\run-relay-tests.ps1` plays through the relay in real time against the fault server and checks that playback never waits for data.

## How original-tracks.lua decides

The script runs on every file load. Its options are in `script-opts\original-tracks.conf`: `enabled` (yes), `sub_scale` (0), `sub_alpha` (0.88) and `guard_seconds` (30). `enabled=no` turns all of it off: Stremio's own picks and colors stay, and the English preference in `mpv.conf` (see "Fallback in mpv.conf") goes back to mpv's defaults, except lines the user changed.

### Audio

Among the file's own audio tracks (external ones are ignored), it picks the first track flagged original or with "original" in its title or language tag (Cyrillic spellings too). Otherwise it picks the first English track: a language tag starting with `en`, or, when there's no tag or it's `und`, "english" in the title. Commentary tracks (the commentary flag, or "comment" in the title) are never picked this way. If there's exactly one audio track, that one is used. If nothing qualifies, the selection is left alone and "This release has no original audio: pick another one" shows for 8 seconds.

### Subtitle candidates

Only text tracks embedded in the file count. External tracks (addon subtitles) and image formats (`hdmv_pgs_subtitle`, `dvd_subtitle`, `dvb_subtitle`, `xsub`) are skipped, since image subtitles have no text to check. Candidates are ranked in five groups, in file order within each group:

1. English, with no forced flag and not SDH.
2. English SDH: the hearing-impaired flag, or "sdh", "hearing" or the word "cc" in the title.
3. English with the forced flag. The flag is often wrong.
4. No language tag (or `und`) and no "english" in the title.
5. English with "forced" in the title (Cyrillic spellings too).

### Text check

Each new line from a track under test is cleaned first: ASS `{...}` and HTML `<...>` tags, `[...]` and `(...)` cues, typographic quotes, dashes, ellipses and music notes are removed. A line then counts as foreign when it has 3 or more letters outside ASCII (accented Latin, Greek, Cyrillic, CJK and so on), or when such letters make up more than 10% of its letters. Words are runs of ASCII letters and apostrophes, and English words are those in a built-in list of very common dialogue words.

For each track:

- It's rejected as soon as it has at least 2 foreign lines making up more than half its lines, or at least 2 lines and 8 words with no common English word.
- It stays undecided until it has at least 4 lines and 12 words.
- Then it's confirmed if at least 20% of its words are common English words and at most a third of its lines are foreign. Otherwise it's rejected.

A repeated line (after seeking back) counts once, the line already on screen when a track is assigned is ignored, and a line with no words and no foreign letters is ignored.

### Testing two tracks at a time

- On load, candidate 1 goes to `sid` and is visible. Candidate 2 goes to `secondary-sid`, hidden because `secondary-sub-visibility` is set to no. Their lines are read from `sub-text` and `secondary-sub-text`.
- A rejected track is replaced by the next candidate in the queue. Once the visible track has been rejected, `sub-visibility` is turned off and the rest are tested hidden.
- When a track is confirmed while the other slot holds a better-ranked track that is still undecided, the script waits up to 15 seconds for it, then takes the best confirmed one. Otherwise it takes the confirmed track at once.
- An undecided track goes to the back of the queue (if other candidates are waiting) when it has been silent for 15 seconds of video while the other slot showed a line, or for 45 seconds of video once any line has been seen. That keeps sparse signs tracks and tracks that start late from blocking the rest.
- After 120 seconds of played video, counted from the first line seen and not counting seeks, it takes the best confirmed track, or failing that the best-ranked track still under test.
- When it settles on a track, it sets `sid` to it, turns off `secondary-sid`, turns `sub-visibility` on, and keeps reverting outside `sid` changes for 10 more seconds.
- If every candidate is rejected, it shows "This release has no English subtitles of its own" for 6 seconds and turns subtitles off. If Stremio tried to select a track that wasn't a candidate (an addon subtitle, for example) while the script was reverting its changes, it switches to that track instead.
- If there were no candidates at all, it sets `sid=no` on load without a message, and leaves Stremio's later choices alone, so Stremio can load addon subtitles.

### Stremio's own track changes

Stremio sends `sid=no` on load and then sets `aid` and `sid` from its own preferences. For `guard_seconds` (30 seconds of real time) after load, the script reverts any `aid` change if it picked an audio track, and any `sid` change if it has subtitle candidates, including changes the user makes. After that, a `sid` change is treated as the user's choice: testing stops and the choice is kept, including subtitles off. Audio changes after the guard are left alone.

### Size and colors

Size is left to Stremio, whose 100% is `sub-scale` 0.66. With `sub_scale` above 0, the script sets that value whenever `sub-scale` changes. When Stremio sets `sub-color` to `#FFFFFFFF` or `sub-outline-color` to `#FF000000` (its default solid colors), the script replaces them with white or black at `sub_alpha` opacity; at 0.88, mpv reports `sub-color` as `#E0FFFFFF`. Any other color is left alone. A `sub_alpha` below 0.2 is raised to 0.2, and 1 or more turns this off.

### Fallback in mpv.conf

If the script can't act, `alang=eng,en`, `slang=eng,en`, `subs-with-matching-audio=yes`, `subs-fallback=no` and `subs-fallback-forced=no` make mpv prefer English and skip default-flagged or forced tracks in other languages.

### Tested scenarios

The script was tested on 15 scenarios covering:

- correctly tagged releases;
- Russian editions with many dubs;
- a real release where seven "eng" tracks were really Czech, German, Greek, French, Malay, Slovak and Chinese, and the real English track was flagged forced;
- SDH-only releases that open with `[cues]`;
- sparse signs tracks;
- English that starts late, at 2:10;
- long intros;
- seeking;
- files with no English;
- simulated Stremio interference (`sid=no`, its own `aid` and `sid`, scale and colors).

A reviewer also ran a simulation of 2,700 scenarios.

## Alternative with an external player

If neither setup is an option, set "Play in external player" to M3U Playlist and make `.m3u` files open with a standalone mpv (a shinchiro build) whose `%APPDATA%\mpv` folder holds the same `mpv.conf` options, `original-tracks.lua` and `stream-watchdog.lua`. On Windows, Stremio's external player options are only VLC and M3U Playlist. The cost is progress: Stremio can mark an episode as watched when it's opened, but it gets no playback position back from an external player, so Continue Watching can't resume.
