# Setup

- [Quick or full setup?](#quick-or-full-setup)
- [Quick setup](#quick-setup)
- [Full setup](#full-setup)
- [With an AI agent](#with-an-ai-agent)
- [What gets installed where](#what-gets-installed-where)
- [Uninstall](#uninstall)

## Quick or full setup?

Both give Stremio's player the same relay and scripts. Most people want the quick one.

| | Quick (`install.cmd`) | Full (`install-full.cmd`) |
|---|---|---|
| Stremio version | 5.0.28 or later | 5.0.24 or later |
| Time | seconds | 20 minutes or more the first time |
| Disk | almost nothing | about 5 GB for build tools |
| Stremio's program files | not changed | replaced by a version built on your PC; the official ones are backed up |
| libmpv (the player's engine) | the one Stremio ships | a newer build, pinned by SHA-256 |
| After a Stremio update | nothing to do | [has to be applied again](updates.md), which it can do by itself |

Both need Windows 10 or 11, 64-bit, and the official Stremio app from [stremio.com](https://www.stremio.com/downloads). Extract the ZIP before you start, because the installers don't work from inside it. They don't need administrator rights, and the full one refuses to run with them.

In Stremio, Settings > Player > "Play in external player" has to be Disabled, because all of this happens in the built-in player.

## Quick setup

Double-click `install.cmd`, then quit Stremio from its tray icon and open it again.

Since version 5.0.28, Stremio can load a custom mpv config of your choice. The quick setup writes one in `%APPDATA%\stremio-mpv` and tells Stremio to use it. It compiles `relay.exe` on the spot with the C# compiler that comes with Windows, so there are no build tools to install. At the end it checks that the relay runs, and says so if it doesn't.

To see what it would do without changing anything, run `install.cmd -WhatIf` from a terminal.

### If you already had an mpv config

Stremio loads only one custom config, so the quick setup takes its place. Your file isn't touched, and the setting that named it is backed up for `restore.cmd`. To use your options too, add this line at the end of `%APPDATA%\stremio-mpv\mpv.conf`, with the path of your file:

```
include="C:\path\to\your\mpv.conf"
```

### Changing from one setup to the other

- **Quick to full:** run `install-full.cmd`. It undoes the quick setup's part by itself.
- **Full to quick:** run `restore.cmd` first and then `install.cmd`, which stops if the full setup is still in place.

## Full setup

`install-full.cmd` builds Stremio from its public source with a small patch, so that its player loads `%APPDATA%\stremio-mpv`, and swaps the player's libmpv for a newer build.

You also need:

- A GPU driver that provides Vulkan (`vulkan-1.dll`). The newer libmpv needs it, and the installer checks it before changing anything.
- About 5 GB of disk for Git, Rust and Visual Studio 2022 Build Tools (C++ and the Windows SDK). The installer offers to install whichever are missing with winget, plus 7-Zip on Windows builds whose `tar` can't open `.7z` files.

Double-click `install-full.cmd`. It asks before installing anything or closing Stremio, and the tool installers ask for permission themselves. At the end it starts Stremio and prints "The patched player started and loaded your config." Later runs are much faster. When nothing has changed, it only refreshes the scripts, the relay and the certificates.

It builds the Stremio version you have, from its tag on Stremio's GitHub. That can fail for a while if the tag isn't published yet, or if Stremio changed the code the patch hooks into. [Troubleshooting](troubleshooting.md#full-setup) covers both.

There's no ready-made patched exe to download, on purpose: you shouldn't run an unsigned exe from a stranger. Building it on your PC means you run Stremio's own code plus a patch you can read in [`patch\config-loading.rs.txt`](../patch/config-loading.rs.txt).

## With an AI agent

Open this folder in an AI coding agent (Claude Code, Codex, Cursor or similar) and ask it to "Follow AGENTS.md". It will ask you before installing tools, closing Stremio or running the installer outside its sandbox, and it checks the result through the player.

## What gets installed where

### Both setups

| What | Where |
|---|---|
| mpv config and scripts, and `cacert.pem` (Windows' trusted root certificates) | `%APPDATA%\stremio-mpv` |
| `relay.exe`, built on your PC from `tools\relay\relay.cs` with Windows' own C# compiler, and its log | `%APPDATA%\stremio-mpv\relay` |

### Only the quick setup

| What | Where |
|---|---|
| `quick-setup.conf`, the config Stremio loads, and `quick-setup.json`, the record that `restore.cmd` uses | `%APPDATA%\stremio-mpv` |
| Stremio's own setting, which names that config | `%APPDATA%\Stremio\mpv-config.txt` |
| Backup of that setting, only if you had a config of your own | `%APPDATA%\Stremio\mpv-config.before-stremiompv-relay.txt` |

### Only the full setup

| What | Where |
|---|---|
| Patched `stremio-shell-ng.exe`, built on your PC | Stremio's folder, usually `%LOCALAPPDATA%\Programs\Stremio` |
| `libmpv-2.dll`, the pinned shinchiro build | Stremio's folder |
| Backup of Stremio's official signed exe and dll | `%USERPROFILE%\stremio-mpv-build\original-<version>` |
| Stremio's source, the build output, the libmpv download and `state.json` | `%USERPROFILE%\stremio-mpv-build` |
| `autopatch-path.txt`, the path of the re-patch check that the player starts with Stremio | `%APPDATA%\stremio-mpv` |
| A copy of this program (without `.git`, `.github` and `tests`), which the re-patch check runs from | `%LOCALAPPDATA%\StremioMPV-Relay` |
| Scheduled task "StremioMPV Relay autopatch" (as you, no admin, once at logon) | Task Scheduler |
| Build tools, only if missing and you agree | Git, Rust (`%USERPROFILE%\.rustup` and `.cargo`), Visual Studio 2022 Build Tools, 7-Zip |

After each full install, source and libmpv folders from older versions are deleted from the build folder.

## Uninstall

`restore.cmd` undoes whichever setup is installed.

### After the quick setup

Double-click `restore.cmd`. It puts Stremio's mpv config setting back as it was and deletes the files it installed, except the ones you edited or added, which it lists. If the relay is running, it asks to close Stremio first. Then quit Stremio from its tray icon and open it again.

### After the full setup

1. Double-click `restore.cmd`. It removes the scheduled task, puts back Stremio's official signed files from the backup, and asks before closing Stremio. If Stremio has updated itself since, the official files are already back and there's nothing to restore.
2. Delete `%USERPROFILE%\stremio-mpv-build`, `%APPDATA%\stremio-mpv` and `%LOCALAPPDATA%\StremioMPV-Relay`. Running `restore.cmd -RemoveConfig` from a terminal deletes the config folder too, after asking.
3. If you installed the build tools only for this, you can remove them:

```powershell
rustup self uninstall
winget uninstall --id Microsoft.VisualStudio.2022.BuildTools --exact
winget uninstall --id Git.Git --exact
winget uninstall --id 7zip.7zip --exact
```

If `restore.cmd` finds no backup, reinstall Stremio from stremio.com to get the official files back.
