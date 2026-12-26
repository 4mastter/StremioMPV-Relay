# Troubleshooting

- [Check that it's working](#check-that-its-working)
- [Playback](#playback)
- [Quick setup](#quick-setup)
- [Full setup](#full-setup)
- [Is the server fast enough?](#is-the-server-fast-enough)
- [Reporting a problem](#reporting-a-problem)

## Check that it's working

Play something from a remote link for a minute. Then open `%APPDATA%\stremio-mpv\relay\relay.log`: new lines with sizes and speeds mean the video came through the relay. Streams from Stremio's own local server don't go through it.

Watch progress should still work: what you played shows up in Continue Watching.

`tools\diagnose.ps1` ([how to run it](#reporting-a-problem)) says which setup is installed. If you run it while a remote link plays, "through the relay" should say `yes`.

With the full setup there are two more signs. `install-full.cmd` ends with "The patched player started and loaded your config." And if you right-click `stremio-shell-ng.exe` in Stremio's folder and open Properties, the patched file has no Digital Signatures tab, while Stremio's official one does.

## Playback

| Symptom | What to do |
|---|---|
| Playback still stops to buffer | The server or your line may be too slow for the video. See [Is the server fast enough?](#is-the-server-fast-enough) |
| "The server is refusing connections for now" | The server is blocking your address for a while, usually less than half an hour. Wait instead of retrying. |
| Every remote stream spins forever, while streams from Stremio's local server play | The HTTPS certificate check can't find `cacert.pem`. Run the installer again, then quit Stremio from the tray icon and start it. `tools\diagnose.ps1` shows `cacert.pem` and `tls-ca-file in mpv.conf`. |
| Nothing changed after installing | Quit Stremio from its tray icon (the X only hides it) and start it again. Check that Settings > Player > "Play in external player" is Disabled. |
| Subtitles are missing for a few seconds at the start | The script is testing tracks hidden. They appear once an English track passes. |
| Wrong audio or subtitles | Pick the right track in Stremio's menu after the first 30 seconds and it will stay. Please open an issue with the file name. |

## Quick setup

| Symptom | What to do |
|---|---|
| "Extract the whole ZIP to a folder first" | You ran `install.cmd` from inside the ZIP. Extract it and run it from the folder. |
| "Stremio ... is too old for the quick setup" | Update Stremio, or use `install-full.cmd`. |
| "The full setup is already installed" | Nothing was changed, and the full setup does everything the quick one does. To update it, run `install-full.cmd`. To switch, run `restore.cmd` first and then `install.cmd`. |
| "This stremio-shell-ng.exe isn't Stremio's signed original" | Your Stremio is a fork or a build of your own. Reinstall the official app, or pass `-Force`. |
| "This shell's writes to %APPDATA% are redirected" | You ran it from a sandboxed app, such as an AI desktop app. Double-click `install.cmd` yourself. |
| It worked and then stopped | Another mpv config may have been chosen in Stremio since. Run `install.cmd` again. |
| "Installed, but the relay can't run on this PC, so the main fix is off" | The line after it gives the reason. Usually an antivirus blocked `relay.exe`: allow that file and run the installer again. Smart App Control blocks programs built on your own PC and can't make an exception for one. If the compiler (`csc.exe`, part of Windows' .NET Framework 4) is missing or fails, please open an issue. Meanwhile streams still play, but [with pauses](how-it-works.md#without-the-relay) when the server fails. |
| "Another program is using a file in ..." | Close that program, or Stremio, and run `restore.cmd` again. It picks up where it stopped. |
| Your antivirus flags `relay.exe` | The file is unsigned and was compiled on your PC from [`tools\relay\relay.cs`](../tools/relay/relay.cs). Allow it if you trust the source. Without it, streams still play, but [with pauses](how-it-works.md#without-the-relay). |

## Full setup

### Build tools

| Symptom | What to do |
|---|---|
| No winget, or winget fails | The installer then downloads Git, Rust and the Visual Studio 2022 Build Tools from their publishers (Git and the Build Tools checked by signature, `rustup-init.exe` by its published SHA-256). Only 7-Zip has to be installed by hand, from 7-zip.org. |
| "C++ build tools or the Windows SDK are still missing", or the build can't find `rc.exe` | Reboot if an installer asked you to, then run again. If it still fails, open Visual Studio Installer, modify Build Tools 2022 and add "Desktop development with C++" with a Windows 11 SDK. |
| "git isn't on PATH yet" or "rustup isn't on PATH yet" | Close the window and run `install-full.cmd` again. |
| "Windows' tar can't open .7z files" (some Windows 10 builds) | Install 7-Zip (`winget install 7zip.7zip`) and run again. |

### Stremio's source and libmpv

| Symptom | What to do |
|---|---|
| "has no matching tag in Stremio/stremio-shell-ng yet" | Stremio hasn't published the source of your version yet. Try again in a few days. |
| "Patch anchor found 0 times in player.rs" (or 2 or more) | Stremio changed the code the patch hooks into, and nothing was installed. Check for a newer version of this repo, or open an issue. |
| "Couldn't get the pinned libmpv build" | The message says why for each place it tried. Check your connection and run again, or download the latest version of this repo. If that still fails, `install-full.cmd -MpvTag latest -AllowUnpinned` uses the newest build, checked only against GitHub's checksum. |
| "Checksum missing or wrong" or "doesn't match the pinned SHA-256" | Don't try to get around it. Run again later, and open an issue if it repeats. |
| "This libmpv can't load on this PC" | The newer libmpv needs Vulkan. Install or update your GPU driver. Nothing was changed. |

### Starting the patched Stremio

| Symptom | What to do |
|---|---|
| "Windows didn't let the patched Stremio run" | Smart App Control or an antivirus blocked the exe built on your PC. The installer already put Stremio's official files back and removed the re-patching, so Stremio works as before. The quick setup (`install.cmd`) doesn't replace Stremio's exe, so try that one. |
| "Smart App Control is on" | Windows may block the locally built exe and the dll. The installer asks before going on. If Stremio won't start afterwards, run `restore.cmd`. |
| Your antivirus flags `stremio-shell-ng.exe` | The file is unsigned and was built on your PC, which some antivirus products distrust. Allow that file if you trust the build, or run `restore.cmd`. |
| "Don't run this as administrator" | Double-click the installer as your normal user, or run it from a terminal that isn't elevated. |
| "neither Stremio's signed original nor one this installer built" | Your Stremio exe isn't the official one (a fork, or a build you made). Reinstall Stremio from stremio.com, or pass `-Force` if you know what that file is. |
| "The patched player didn't come up", or Stremio misbehaves | Run `restore.cmd` to go back to the official files, then open an issue. |

### After a Stremio update

| Symptom | What to do |
|---|---|
| The fixes stopped working | Run `install-full.cmd` again. |
| A notification says Stremio "didn't start with the fixes, so they were taken off" | The patched Stremio ended before its player came up, so Stremio's official files are back and that version isn't patched again by itself. Look for a newer version of this repo. `install-full.cmd` tries again and shows what happens, and `%USERPROFILE%\stremio-mpv-build\autopatch.log` has the exit code. |

[After a Stremio update](updates.md) explains the automatic re-patching.

## Is the server fast enough?

`tools\diagnose.ps1` has a "CDN speed" section built from the relay's log (sizes and speeds only). For each of the last 7 days it shows the median and lowest speed of a single connection to the server while it downloaded.

The relay uses 4 connections at once, so playback suffers only if 4 times the lowest speed falls below what your videos need (about 3-4 MB/s for a large 4K file). If that keeps happening for days, check whether your provider has a speed test or lets you pick another CDN. A single bad evening isn't a reason to switch, because the relay already replaces slow connections.

## Reporting a problem

Open PowerShell in this repo's folder and run:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\tools\diagnose.ps1
```

It only reads. It prints a report and saves it as `stremio-mpv-diagnose.txt` on your Desktop, with links cut down to their host name and your Windows user name removed. It never opens the playback log. If a video is playing while you run it, the report includes its track list, which helps with wrong tracks.

Read the report, then [open an issue](https://github.com/4mastter/StremioMPV-Relay/issues/new/choose) with the bug report form. Please never post stream links, account keys or the playback log. Security problems go through [SECURITY.md](../SECURITY.md#reporting-a-vulnerability) instead.
