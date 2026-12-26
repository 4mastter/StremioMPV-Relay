# StremioMPV Relay

Keeps Stremio on Windows playing when the server behind a stream goes silent or slows to a crawl.

It works with streams that play from a direct web link. Torrents go through Stremio's own local server, so nothing changes for them.

![A film projector whose film runs over four numbered sprockets. One sprocket stops and the film keeps running over the other three. Then the same film plays side by side from the same test server: Stremio's player freezes when the server goes silent, and the one with StremioMPV Relay keeps playing.](docs/demo.gif)

*Big Buck Bunny, © 2008 Blender Foundation, [www.bigbuckbunny.org](https://www.bigbuckbunny.org), [CC BY 3.0](https://creativecommons.org/licenses/by/3.0/). The side by side was recorded from the playback engines, outside the Stremio app, with a test server that goes silent on purpose.*

## What it does

- Downloads each stream over up to 4 connections at once and replaces the ones that stop or turn slow.
- Picks the original audio when the file marks it, and English otherwise.
- Picks embedded English subtitles by reading their text, because many files label them wrong.
- Leaves Continue Watching alone: it's still Stremio's own player.

If you watch in another language, you can [turn off the audio and subtitle part](docs/customize.md#subtitles-and-tracks).

## Install

You need Windows 10 or 11 (64-bit) and the [official Stremio app](https://www.stremio.com/downloads), version 5.0.28 or later. The installer tells you if yours is too old.

1. [Download the ZIP](https://github.com/4mastter/StremioMPV-Relay/archive/refs/heads/main.zip) and extract it.
2. Double-click `install.cmd`. A black window opens, and it's done in seconds. It needs no admin rights and doesn't change Stremio's program files.
3. Quit Stremio from its tray icon (next to the clock) and open it again. In Settings > Player, "Play in external player" has to be Disabled.

Windows may warn you at step 2, because the file comes from the internet and isn't signed. To go on, choose Run, or More info > Run anyway. You can read [`install.ps1`](install.ps1) first. It compiles a small program, `relay.exe`, on your PC, and an antivirus or Smart App Control may question it. If the relay can't run, the installer tells you.

You can delete the folder afterwards.

**With an AI agent:** open the folder in Claude Code, Codex, Cursor or similar and ask it to "Follow AGENTS.md".

## Does it work?

Play something from a web link for a minute. Then press Win+R, paste `%APPDATA%\stremio-mpv\relay\relay.log` and press Enter. New lines with sizes and speeds mean the video came through the relay. The log never contains links. If the file isn't there, the relay hasn't been used yet, which is normal with torrents.

## How it works

```mermaid
flowchart LR
    P["Stremio's player"] <--> R["relay.exe<br/>on your PC"]
    R <-->|1| S["The server"]
    R <-->|2| S
    R <-.->|"3 stopped: replaced"| S
    R <-->|4| S
```

A small program on your PC sits between Stremio's player and the server. It downloads the video in parts over several connections, so one that stops doesn't stop the film. It listens only on your PC and closes with Stremio. [How it works](docs/how-it-works.md) has the details.

## Undo

Double-click `restore.cmd` (download the ZIP again if you deleted the folder), then quit Stremio from its tray icon and open it again. Files you edited yourself are kept. [Uninstall](docs/setup.md#uninstall) has the details for both setups.

## FAQ

**I have an older Stremio.** Update it, or use `install-full.cmd`. That one works from 5.0.24, builds Stremio on your PC with a newer libmpv, and takes 20 minutes or more and about 5 GB the first time. [Quick or full setup?](docs/setup.md#quick-or-full-setup)

**I already use my own mpv config.** The quick setup backs up that setting and replaces it, and `restore.cmd` puts it back. You can [keep your options too](docs/setup.md#if-you-already-had-an-mpv-config).

**Do I have to run it again after Stremio updates?** Not with the quick setup. The full setup can [re-patch Stremio by itself](docs/updates.md).

**It still stops to buffer.** The server or your line may be slower than the video needs. [This is how to check](docs/troubleshooting.md#is-the-server-fast-enough).

**Can I have subtitles or audio in another language?** Pick them in Stremio's menu after the first 30 seconds and they stay. Automatic picks are English only for now, and [adding a language](CONTRIBUTING.md#adding-a-subtitle-language) takes some work.

**Does it need my Stremio account or any key?** No. It logs in nowhere, and there's no telemetry. [What it connects to](SECURITY.md#privacy).

**Does it work on macOS, Linux or Android?** No, only with Stremio's Windows app.

Anything else: [troubleshooting](docs/troubleshooting.md).

## What was measured

We played the same film in real time from a local test server that breaks on purpose, on 26 December 2026. "Stremio's player" is the libmpv and network options of Stremio 5.0.31.

| What the server does | Stremio's player | With StremioMPV Relay |
|---|---|---|
| Resets the connection | keeps playing | keeps playing |
| Closes the connection early | keeps playing | keeps playing |
| Resets it, then answers with an error (503) | keeps playing | keeps playing |
| Goes silent, connection open | froze, for 109 s in the longest run | keeps playing |
| Slows to a trickle, connection open | stops for about 21 s, plays 1 s, stops again | keeps playing |

These runs used the full setup's libmpv, outside the Stremio app. Then we tried the quick setup inside the official Stremio 5.0.31 with the server that goes silent. Without it, the film stopped after 12 seconds and was still stopped when we ended the test 23 seconds later. With it, the film played through without a stop. Real CDNs weren't tested with faults. [More about the test](docs/how-it-works.md#what-was-measured).

## More

- [Setup](docs/setup.md): quick and full, what goes where, uninstall
- [How it works](docs/how-it-works.md): the relay, HTTPS certificates, how tracks are picked
- [After a Stremio update](docs/updates.md)
- [Customize](docs/customize.md)
- [Contributing](CONTRIBUTING.md) and [security](SECURITY.md)

## License and credits

MIT for the files in this repo (see [LICENSE](LICENSE)). Stremio and mpv belong to their authors and keep their own terms. The full setup's libmpv comes from [shinchiro's builds](https://github.com/shinchiro/mpv-winbuild-cmake).

This project isn't affiliated with Stremio or mpv, and it doesn't redistribute anything from them.
