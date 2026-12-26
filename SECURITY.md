# Security

## Privacy

Nothing here logs in to your Stremio account or asks for a key, and there's no telemetry. Stream links can contain a key of yours; they stay between the player, the relay and the server. Apart from the streams you play, this is all it connects to:

- Both setups: Windows Update, for Microsoft's list of trusted root certificates (through `certutil -generateSSTFromWU`).
- Only the full setup: GitHub (Stremio's source, one of its dependencies and shinchiro's releases), SourceForge (only for the pinned libmpv, once GitHub no longer has it), crates.io (Rust dependencies) and, only if it installs tools, winget's sources, Rust's download servers and, when winget doesn't work, Git's and Microsoft's own downloads.

## What the installers download

The quick setup downloads only the certificate list. The rest is for the full setup.

| What | From | How it's checked |
|---|---|---|
| Stremio's shell source | `git clone --depth 1` of the tag `v<version>` from https://github.com/Stremio/stremio-shell-ng | For versions listed in `$KnownShellCommits` in `install-full.ps1` (currently 5.0.26), the tag must point to the reviewed commit or the install stops. Other versions are built from the tag as Stremio published it. |
| Rust dependencies | crates.io, plus one Git dependency on GitHub (Stremio/native-windows-gui, at the commit in `Cargo.lock`) | `cargo build --locked` uses exactly the versions in Stremio's `Cargo.lock` and checks each crate's checksum. If that build fails, the installer retries without `--locked` and says so in its output. |
| libmpv | Release assets of https://github.com/shinchiro/mpv-winbuild-cmake, third-party Windows builds that mpv.io links to. Once GitHub has dropped the pinned release (it keeps about 30), the `mirror` in `config\mpv-pin.json`, which must be under `https://downloads.sourceforge.net/project/mpv-player-windows/`, the SourceForge project that carries the same weekly builds | The `.7z` must match `sha256` in `config\mpv-pin.json` wherever it comes from, and the extracted `libmpv-2.dll` must match `dllSha256`. `tools\mpv-pin.ps1` writes a pin only after the GitHub and SourceForge copies both match the SHA-256 digest GitHub reports. With `-AllowUnpinned`, the download URL must be under the GitHub repo's releases and only GitHub's digest is checked. |
| Microsoft's list of trusted root certificates, for `cacert.pem` | Windows Update, through `certutil -generateSSTFromWU` | Windows' own checks. Roots in Windows' Disallowed stores and expired ones are left out; your PC's own trusted roots are added. |
| Build tools, only if missing and you agree | winget packages `Git.Git`, `Rustlang.Rustup`, `Microsoft.VisualStudio.2022.BuildTools` and `7zip.7zip`; rustup then downloads the Rust toolchain. Without a working winget, Git, Rust and the Build Tools come from their publishers | winget's and rustup's own checks. From the publishers: Git by GitHub's digest and its signature, `rustup-init.exe` by its published SHA-256, the Build Tools by Microsoft's signature. |

The pinned libmpv needs no release lookup. For another build (`-MpvTag`), and for Git's installer when winget can't install it, the lookup goes to `api.github.com`. If a `GITHUB_TOKEN` environment variable is set, the installer sends it there as a bearer token (to avoid rate limits) and nowhere else. Nothing about you is sent anywhere, and nothing from Stremio or mpv is redistributed by this repo.

## Things to know

- With the full setup, the patched `stremio-shell-ng.exe` is built on your PC and is unsigned, so Windows, Smart App Control and antivirus products can't vouch for it. The official signed files are backed up in `%USERPROFILE%\stremio-mpv-build\original-<version>`, and `restore.cmd` puts them back.
- `install.cmd`, `install-full.cmd` and `restore.cmd` run the PowerShell scripts next to them as you, with `-ExecutionPolicy Bypass` for that one process. Read them first if you like. The full installer refuses to run as administrator; the tool installers ask for elevation themselves.
- `-Yes` answers every prompt of the full installer (the quick one asks nothing). In a sandboxed agent shell it also lets either installer start itself outside the sandbox through WMI, which is why agents are told to ask the user first.
- `-Force` lets the quick setup go on when Stremio's exe isn't its signed original. In the full setup it rebuilds and reinstalls, and it also skips two checks: the reviewed-commit check and the refusal to overwrite an exe that is neither Stremio's signed original nor one this installer built.
- Scripts in `%APPDATA%\stremio-mpv\scripts` run inside Stremio's player with your rights. Anything that can write to that folder can run code there, so only add scripts you trust.
- The IPC pipe `\\.\pipe\stremio-mpv` is on by default. The full installer uses it to confirm the player started, and AI agents use it to check the settings. It's local, but any program running as your user can connect to it and send any mpv command, including ones that start other programs, and can read the current stream URL. Remove the `input-ipc-server` line from `mpv.conf` if you don't need it.
- The relay (`%APPDATA%\stremio-mpv\relay\relay.exe`) is built on your PC from `tools\relay\relay.cs` and is unsigned. It listens only on `127.0.0.1`, on a port it picks, and answers only requests that carry a random 128-bit token, which only the player gets; it verifies HTTPS certificates against Windows' own store. Stream links reach it inside the player's request path, so a program running as you that can read the player's memory or its IPC pipe could see them, as it already can. Its log never records links, hosts or queries. `relay=no` in `script-opts\stream-watchdog.conf` turns it off.
- After the full setup, with every Stremio session (started by the player, it waits for Stremio to end), and once at logon (scheduled task "StremioMPV Relay autopatch"), `tools\autopatch.ps1` runs as you, without admin rights, from the copy of this program in `%LOCALAPPDATA%\StremioMPV-Relay`, and through it `install-full.ps1 -Yes` when Stremio needs the patch again. Anything that can write to that folder, or to `%APPDATA%\stremio-mpv\autopatch-path.txt`, could change what runs then; both are in your own profile. After a re-patch it also starts the patched Stremio hidden for a few seconds to see that it runs, and puts Stremio's official files back if it doesn't. `restore.cmd` deletes the task and `autopatch-path.txt`.
- The playback log is off by default because it records stream URLs, which can contain your account key. If you turn it on, remove the links before sharing it with anyone.
- `tools\diagnose.ps1` only reads. It cuts URLs down to their host, removes your Windows user name and never opens the playback log. Read its output before posting it anyway.

## Reporting a vulnerability

Please report security problems privately through GitHub: open the Security tab of https://github.com/4mastter/StremioMPV-Relay and choose "Report a vulnerability" (https://github.com/4mastter/StremioMPV-Relay/security/advisories/new). Don't open a public issue for them. Include what you found, how to reproduce it and which version of this repo you used. If that button isn't available, open an issue that only asks for a private contact, with no details.

This is a small personal project with no bounty. Only the latest version on the `main` branch gets fixes.

## Problems that belong elsewhere

- Bugs in Stremio itself, the ones that also happen without this project, go to Stremio: https://github.com/Stremio/stremio-bugs/issues. Please don't report problems caused by this project to Stremio.
- Problems in mpv go to https://github.com/mpv-player/mpv, and problems specific to shinchiro's builds to https://github.com/shinchiro/mpv-winbuild-cmake.
