# After a Stremio update

- **Quick setup:** nothing to do. Stremio's updates don't touch the config or the setting that names it, and nothing runs in the background.
- **Full setup:** Stremio's updates put its official files back, so the fixes stop until the patch is applied again. Stremio itself keeps working in the meantime. The rest of this page is about how that happens by itself.

## Automatic re-patching (full setup)

`install-full.cmd` offers to re-patch Stremio for you. It's tied to Stremio and doesn't run all the time:

- **When Stremio closes.** As Stremio starts, the player script `stremio-autopatch.lua` starts `tools\autopatch.ps1`, which sleeps (idle priority, about 17 MB, no CPU) until Stremio's process ends, however it ends: quitting from the tray icon, "Install now" on an update, a crash. Then it waits for Stremio's updater, checks the size and date of two files (about 0.3 seconds), puts the patch back if an update replaced it, and exits. Closing Stremio's window with the X only hides it in the tray.
- **When you log on.** An update can also happen while no patched Stremio is running, for example if you install Stremio again. A scheduled task, "StremioMPV Relay autopatch", runs the same check once at logon and exits. It runs as you, at low priority, without admin rights or a window.

It never closes Stremio. If the updater has already started the new, unpatched version, you get one notification asking you to quit Stremio from its tray icon when you finish watching. The check sleeps until then and patches afterwards. In the one real update measured (5.0.26 to 5.0.27), it patched within a minute of quitting.

### If a re-patch fails

- Before re-patching, it waits for the network, up to 30 minutes, in case you log on before Wi-Fi is up.
- A failed attempt (GitHub down, a new Stremio version not tagged yet) is tried again up to 3 times, 15 minutes apart or when Stremio closes. After that you get a notification, and Stremio keeps working without the fixes until you run `install-full.cmd` to see why.
- It never installs build tools on its own. If they were removed, it says so and you have to run `install-full.cmd`.
- The new state is recorded before each file is swapped in one step, so after a shutdown in the middle, the next check recognises what's there and finishes.

The log is `%USERPROFILE%\stremio-mpv-build\autopatch.log`.

### How it checks the result

Nobody is watching when a re-patch finishes, so it starts the patched Stremio hidden in the tray for a few seconds, waits for its player and closes it again. You may see the tray icon come and go.

If Stremio ends before its player is up, twice, the check puts Stremio's official files back and tells you with a notification. It then leaves that Stremio version alone until a newer version of this repo changes the patch or the pinned libmpv, or you run `install-full.cmd` yourself.

### Where it runs from

The check runs from a copy of this program in `%LOCALAPPDATA%\StremioMPV-Relay`, made by the installer. You can delete or move the folder you downloaded, and nothing you change in it reaches the player until you run the installer again.

It also refreshes `cacert.pem` once a week and keeps the old one if Windows Update can't be reached.

### Turning it off

Delete `%APPDATA%\stremio-mpv\autopatch-path.txt` and run this in PowerShell, in this repo's folder:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\tools\autopatch-task.ps1 -Remove
```

Without it, run `install-full.cmd` again after every Stremio update. Running `install-full.cmd` also turns it on again.

## Updating StremioMPV Relay

Download the new version and run the same installer you used before. It updates the scripts, the relay and the certificates. After the full setup it also updates the copy the re-patch check runs from and, when the new version pins a newer libmpv, Stremio's `libmpv-2.dll`.

Then close Stremio fully (quit it from the tray icon) and start it again afterwards.
