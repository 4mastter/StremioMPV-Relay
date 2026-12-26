# Contributing

Issues and pull requests are welcome. For a bug, use the bug report form and include the output of `tools\diagnose.ps1`. For anything bigger than a fix, open an issue first so we can agree on the approach.

## Ground rules

- Never commit binaries or build output. `.gitignore` already excludes `.exe`, `.dll`, `.7z`, `.zip`, `.log` and `state.json`. Don't share builds of Stremio either.
- Never put stream links, account keys or playback logs in issues, commits or test fixtures.
- Prefer changes that work with both setups: `install.cmd` (Stremio's own custom config, stock libmpv) and `install-full.cmd` (patched Stremio, pinned libmpv).
- Keep the patch to Stremio minimal. It only turns on config loading; behaviour belongs in `config\`.

## Running the tests

`tests\run-all.ps1` runs the test suites:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\tests\run-all.ps1
```

They use a standalone mpv (`mpv.com`), ffmpeg to generate the subtitle test files, and Python 3 and openssl (Git for Windows has one) for the network tests. The runners look for these on `PATH` and in common install folders, or take their paths as parameters. The track tests play generated files through `config\scripts\original-tracks.lua` with a fake Stremio changing tracks, and the network tests play a video from `tests\network\flaky_server.py`, a local HTTP server that breaks the connection on purpose (reset, early close, 503 on reconnect, stalls, a connection that turns slow and more), over plain HTTP and over HTTPS with a test certificate, with `config\scripts\stream-watchdog.lua` replacing slow connections. `tests\quick` runs the installers and `restore.ps1` against fake Stremio folders. `tests\config` checks `tools\ca-bundle.ps1`, which makes HTTPS streams work in the installed player.

Tests must never touch the installed Stremio or `%APPDATA%\stremio-mpv`: run mpv with `--no-config` and work in a temporary folder. Run the tests before and after changing `config\mpv.conf`, the scripts in `config\scripts` or the installers.

## Updating the pinned libmpv

`config\mpv-pin.json` names the libmpv build the installer accepts:

| Field | Meaning |
|---|---|
| `tag` | shinchiro release tag, `yyyymmdd` |
| `asset` | Archive name, `mpv-dev-x86_64-<date>-git-<hash>.7z` (the plain x86_64 one, without `-v3`) |
| `sha256` | SHA-256 of that `.7z`, lowercase hex |
| `dllSha256` | SHA-256 of the `libmpv-2.dll` inside it, lowercase hex |
| `mpvVersion` | What the player reports as `mpv-version`, for example `mpv v0.41.0-1224-g6a262d11f` |
| `mirror` | Optional. Another URL for the same `.7z`, under `https://downloads.sourceforge.net/project/mpv-player-windows/libmpv/` |
| `playerAsset`, `playerSha256`, `playerMirror` | Optional. The player package of the same build (`mpv-x86_64-<date>-git-<hash>.7z`), which the tests run, its SHA-256 and its SourceForge URL |

shinchiro's GitHub releases keep about 30 builds, some five weeks. The weekly builds are also on SourceForge, which has kept them for years, so pin one of those: with a `mirror`, `install-full.ps1` and `tests\ci\get-tools.ps1` keep working after GitHub drops the release. A pin without one stops installing then.

To move to a newer build:

1. Run `tools\mpv-pin.ps1 -Update` (or `-Update -Tag <yyyymmdd>`). It takes the newest GitHub release that is also on SourceForge, downloads the archive and the player package from both, requires the same bytes and GitHub's digest, checks client API 2.x, and rewrites `config\mpv-pin.json` and the values AGENTS.md quotes. Without `-Update` it only says whether the current pin has a mirror that answers.
2. Run the tests with that build (`tests\ci\get-tools.ps1` downloads its player), the network ones above all.
3. Run `install-full.ps1 -Force` on a test machine and try it in Stremio. Check that the DLL loads and that `mpv-version` through the pipe (see AGENTS.md) is the new `mpvVersion`.
4. Read the pull request's diff of AGENTS.md: the reference table there describes a setup that was checked by hand.

`.github\workflows\libmpv-pin.yml` does step 1 every week when the pin has no mirror: it pushes a branch `bot/libmpv-pin-<tag>`, opens a pull request and starts CI on that branch. Steps 2 to 4 stay with whoever merges it.

Existing installs move to a new pin when the user runs the newer version's `install-full.cmd`.

mpv's curl HTTP client stays off (`curl-enabled=no`) because it doesn't retry HTTP errors yet, so a 503 ends the video early. Before turning it back on in a newer build, check the 503 cases of the network tests.

## Updating the patch anchor

`tools\apply-patch.ps1` inserts `patch\config-loading.rs.txt` right before the only line in `src\stremio_app\stremio_player\player.rs` that starts with eight spaces and `set_property!("wid"`. It stops if that text appears 0 or 2+ times, and does nothing if the file already contains `StremioMPV Relay`. When a Stremio release changes that file:

1. Find where libmpv is created. The three properties must be set inside the initializer, before `mpv_initialize`.
2. Change `$anchor` in `tools\apply-patch.ps1` to a line that appears exactly once, where the patch should go.
3. Keep the `StremioMPV Relay` marker comment in `patch\config-loading.rs.txt`, which the upstream canary looks for. The script skips a tree that already sets `config-dir`, so it's safe to run twice.
4. Regenerate `patch\player.rs.diff` from a patched checkout of the new tag.
5. Read the changes between the old and new tags (`player.rs`, `build.rs` and `Cargo.lock` above all) and add the new tag's commit to `$KnownShellCommits` in `install-full.ps1`.
6. Build, install, and run the tests and the checks in AGENTS.md.

## Adding a subtitle language

This isn't supported yet. The text check only knows English, and a new language would need:

- a list of its common words, like `WORDS` in `original-tracks.lua`;
- a different rule for foreign letters, since today any letter outside ASCII counts as foreign, which would reject most other languages;
- its language codes in `is_english()` and in `alang`/`slang` in `mpv.conf`;
- an option in `script-opts\original-tracks.conf` to choose the language, and the on-screen message to match;
- new test cases.

Please open an issue before starting on this.

## Style

- PowerShell has to run on Windows PowerShell 5.1: no `??`, no ternary operator, no `ConvertFrom-Json -AsHashtable`. Keep `.ps1` files ASCII-only, because 5.1 reads files without a BOM in the system's ANSI code page, and check that they parse with `[System.Management.Automation.Language.Parser]::ParseFile`.
- Native tools that write to stderr (git, cargo, rustup, winget) go through the `Run` helper in `tools\player-config.ps1`, so Windows PowerShell doesn't turn their progress output into errors.
- The automatic re-patching runs from the copy `install-full.ps1` makes in `%LOCALAPPDATA%\StremioMPV-Relay`, not from your checkout, so half-done edits don't reach your player when Stremio ends. To try a change in the real player, run `install-full.ps1` from the checkout: that installs the scripts and the relay and refreshes the copy.
- Line endings follow `.gitattributes`: CRLF for `.ps1` and `.cmd`, LF for `.lua` and `.cs`. The installed `relay.exe` is matched to the SHA-256 of `relay.cs`, so a line-ending change would make the next check rebuild it.
- Code comments are short, lowercase and explain why.
- Messages to the user say what happened and what to do next.
- Docs are plain English with sentence-case headings, and every claim has to match the code.
