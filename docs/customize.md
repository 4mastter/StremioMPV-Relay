# Customize

Your config lives in `%APPDATA%\stremio-mpv`. Changes apply the next time Stremio starts, so quit it from the tray icon first. Put your mpv options in `mpv.conf`. After the quick setup there's also a `quick-setup.conf`, which the installer writes again on every run.

## Subtitles and tracks

| What | Where | Notes |
|---|---|---|
| Subtitle size and color | Stremio's own settings | The script follows them. |
| Turn off the automatic audio and subtitles | `enabled=no` in `script-opts\original-tracks.conf` | Stremio then picks the tracks, as without this program. It also turns off the subtitle opacity below. |
| Opacity of Stremio's default subtitle colors | `sub_alpha` in `script-opts\original-tracks.conf` | 0.88 by default. 1 leaves them solid; values below 0.2 count as 0.2. |
| A fixed subtitle size that ignores Stremio | `sub_scale` in `script-opts\original-tracks.conf` | 0 (off) by default. Stremio's 100% is about 0.66. |
| How long Stremio's track picks are undone | `guard_seconds` in `script-opts\original-tracks.conf` | 30 by default. |

## Network

| What | Where | Notes |
|---|---|---|
| The relay | `relay=no` in `script-opts\stream-watchdog.conf` | On by default when `relay\relay.exe` exists. |
| Connections per link | `relay_connections` in `script-opts\stream-watchdog.conf` | 4 by default. More makes it likelier that a server refuses you. |
| When a slow connection is replaced without the relay | `stall_seconds` in `script-opts\stream-watchdog.conf` | 2 by default: seconds of waiting for data. |
| How many new connections at most without the relay | `max_reconnects` in `script-opts\stream-watchdog.conf` | 4 per 5 minutes by default. |
| Cache size | `demuxer-max-bytes` and `demuxer-max-back-bytes` in `mpv.conf` | 400 MiB ahead and 100 MiB behind. |
| Reconnection | `network-timeout` and `stream-lavf-o` in `mpv.conf` | Run the [network tests](../tests/README.md#network-tests-testsnetwork) after changing these. |
| HTTPS certificates | `tls-verify` and `tls-ca-file` in `mpv.conf` | The installer writes the `tls-ca-file` line with the full path of `cacert.pem`, because mpv doesn't expand `~~` there. If you point it at a file of your own, that's kept. |

## Everything else

| What | Where | Notes |
|---|---|---|
| Automatic re-patching (full setup) | `autopatch-path.txt` and a scheduled task | [Turning it off](updates.md#turning-it-off). |
| Debug log | `log-file` in `mpv.conf` | Off. It records stream links, which can contain your account key. After the quick setup, write the full path of the log. |
| IPC pipe | `input-ipc-server` in `mpv.conf` | On. Remove the line to turn it off. [What it's for](../SECURITY.md#things-to-know). |
| Other mpv scripts | `scripts\` | Another script that also picks tracks will fight with `original-tracks.lua`. After the quick setup, run `install.cmd` again when you add one. |

## What the quick setup can't load

Stremio's custom config is a single file, without an mpv config folder. So after the quick setup, `~~/` doesn't work in `mpv.conf` (write full paths), and the player doesn't read `input.conf`, `fonts\` or the `script-opts` files of other scripts. This repo's two scripts do find theirs.

## The format of the options files

`original-tracks.conf` and `stream-watchdog.conf` take one `key=value` per line, with no spaces around `=` and comments on their own line. Save them without a BOM (Notepad's "UTF-8" is fine). `stream-watchdog.conf` is optional and isn't there at first; create it to change something.

## What the installer keeps

Running the installer again keeps your edited `mpv.conf` and `original-tracks.conf` unless you pass `-ForceConfig`. Ones you never edited are updated. It always replaces the scripts with the repo's copies. The one line it adds to a kept `mpv.conf` is `tls-ca-file`, when it's missing or points at a file that no longer exists.
