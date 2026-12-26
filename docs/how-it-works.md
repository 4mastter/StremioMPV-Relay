# How it works

Stremio's Windows player is mpv, a video player that Stremio embeds as a library (libmpv). StremioMPV Relay gives that player a configuration, kept in `%APPDATA%\stremio-mpv`, with network settings, two scripts and a small download program. It's still Stremio's own player, so Continue Watching keeps working.

- [What was measured](#what-was-measured)
- [The relay](#the-relay)
- [Slow connections](#slow-connections)
- [Without the relay](#without-the-relay)
- [HTTPS certificates](#https-certificates)
- [Audio and subtitle tracks](#audio-and-subtitle-tracks)

## What was measured

The table in the [README](../README.md#what-was-measured) comes from playing the same film in real time from a local test server that breaks on purpose (`tests\network\flaky_server.py`), on 26 December 2026. Both sides ran outside the Stremio app:

- **Stremio's player**: the libmpv and network options of Stremio 5.0.31.
- **With StremioMPV Relay**: this repo's settings, script and relay, on the newer libmpv that the full setup installs.

The relay also ran on Stremio 5.0.31's own libmpv, the one the quick setup keeps. Playback never stopped in the four faults tried that way: early close, reset followed by HTTP 503, silence, and a trickle. A plain reset wasn't tried in that combination.

On 27 December 2026 the quick setup ran inside the official Stremio 5.0.31 app, with the server that goes silent and for 35 seconds each time. Stremio alone stopped at second 12 and hadn't recovered by the end. With the quick setup there were no stops. It also played a film from a public web server through the relay, over HTTPS, for 30 seconds.

Real CDNs weren't tested with faults. An older Stremio also hung for good when the server closed the connection early. Stremio 5.0.31 recovers from that by itself.

## The relay

`relay.exe` is a small program built on your PC from [`tools\relay\relay.cs`](../tools/relay/relay.cs). When you play a remote `http` or `https` link, `stream-watchdog.lua` starts it and points the player at it. The player reads from the relay as if it were the server.

The relay downloads the video in parts, up to 4 at once, each over its own connection. When a connection stops for 2 seconds, or is far slower than the others, it's closed and replaced in the background. The player doesn't have to seek or open a connection again.

It goes easy on the server:

- It never has more than 4 requests in flight, the limit one provider's help recommends for download managers, and it reuses its connections from one request to the next.
- It never sends more than 150 requests in a minute. One CDN reset every connection from an address that sent some 300 requests or new connections a minute, and refused new ones for a quarter of an hour. Earlier versions of the relay triggered that.
- The player asks for the video 16 MB at a time, so the relay downloads what you watch and not the whole file.
- If the server starts resetting connections anyway, the relay adds no more and waits longer after each try, up to a minute. If that goes on, the player says on screen that the server is refusing connections and that waiting is what helps.

It keeps to your PC. It listens only on `127.0.0.1` and answers only requests with a random key that the player gets. It writes sizes and speeds to `relay\relay.log`, never links. It stops by itself when Stremio closes, or after 5 minutes without use.

Some links skip it and play directly: files on your PC, streams from Stremio's own local server, HLS and DASH playlists, links with a user name and password in them, and links the player has to send extra headers for. If a link fails to open through the relay, the player tries it directly.

## Slow connections

A CDN sometimes hands out a connection that keeps sending, only far below the video's bitrate. In one real case a 4K episode that needed about 2.9 MB/s got 1.0 to 1.5 MB/s, so the player stopped to buffer every few seconds. A fresh connection to the same link got 39 MB/s, and 4 at once got 75 MB/s. It happened again about 8 minutes after each new connection, typically once the cache was full and the connection had sat idle.

mpv's network code (FFmpeg) reconnects only when nothing arrives at all for `network-timeout` seconds, so it kept the slow connection until the server happened to close it. The relay replaces it instead.

If new connections are slow too, reconnecting can't help: the server or your line is the limit. [Is the server fast enough?](troubleshooting.md#is-the-server-fast-enough) shows how to tell.

## Without the relay

If the relay can't be built or started, the player reads the link directly, and you may see pauses:

- **The connection goes silent.** The settings in `config\mpv.conf` give up on it after 15 seconds and tell FFmpeg to reconnect. They do the same after drops, an early end of data, network errors and HTTP 408, 429, 500, 502, 503 and 504. They also turn off the curl HTTP client of newer mpv builds, which doesn't retry HTTP errors yet.
- **The connection is too slow.** With less than a second buffered, or after 2 seconds waiting for data, `stream-watchdog.lua` seeks just past the cached data, which makes the player open a new connection, and then seeks back to where you were. Nothing is skipped, but there's a pause of a second or two. In the tests (`slow` and `tls-slow` in `tests\network`), the same setup without the script stopped every second and never caught up.

After two new connections in a row that are also slow, the script stops trying for 5 minutes. If the speed is below what the video needs, it shows "The server sends X MB/s and this video needs Y MB/s: it's the server or the network, not the player". It never makes more than 4 new connections in 5 minutes.

## HTTPS certificates

FFmpeg checks HTTPS certificates with these settings, but it can't read Windows' certificate store. Without help, every `https` link would fail with `tls: error:0A000086` and Stremio would show its spinner forever. Links that go through Stremio's own local server use plain HTTP, so this doesn't affect them.

The installer exports Windows' trusted root certificates to `cacert.pem` in `%APPDATA%\stremio-mpv` and points `tls-ca-file` in `mpv.conf` at it, so certificates are still checked. It takes the full list of roots from Windows Update, because Windows only downloads most of them the first time something needs one. It adds the ones on your PC, such as those of a company network or an antivirus that scans HTTPS, and refreshes the file on every run. If Windows Update can't be reached, it uses the ones on your PC.

The relay doesn't use that file. It checks certificates against Windows' own store.

## Audio and subtitle tracks

Many files tag their tracks badly: a dub marked as default, "English" subtitles that are really Czech or Chinese, or the real English track flagged forced. `original-tracks.lua` checks this on every video:

- **Audio:** the track flagged or titled "original", otherwise the English one, never a commentary track. A file with a single audio track keeps it.
- **Subtitles:** English text subtitles embedded in the file, checked by reading their lines as they play. A track is rejected, and the next one tried, when its lines are full of letters outside the English alphabet (Cyrillic, Greek, Chinese, Czech accents and so on) or have no common English words. The odd accented name like "José" is fine.
- **Order:** full subtitles come first, then SDH (for the hard of hearing), then tracks flagged forced. Image subtitles (PGS, VobSub) can't be read, so they're skipped.
- **No English subtitles in the file:** subtitles are turned off, and Stremio is free to use the ones from addons.
- **Your own choice:** for 30 seconds after a video loads, the script undoes track changes, because that's when Stremio makes its own, including the ones that come from your language settings. After that, whatever you pick in Stremio's menu stays, including subtitles off.
- **Looks:** subtitle size follows Stremio's setting. Stremio's default solid white text and black outline get 88% opacity, and any color you pick in Stremio is left alone.

While tracks are being tested, subtitles can be missing for a few seconds. The most likely track is shown right away, and if it turns out wrong, the others are tested hidden until one passes.

Two messages can appear on screen: "This release has no original audio: pick another one" and "This release has no English subtitles of its own".

[AGENTS.md](../AGENTS.md#how-original-trackslua-decides) has the exact rules and thresholds for the tracks, and for [slow connections and the relay](../AGENTS.md#how-stream-watchdoglua-decides).
