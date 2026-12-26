@echo off
rem full setup: builds Stremio from its source with a newer libmpv (20 minutes or more the first time).
rem double-click to install or re-apply the patch (also after every Stremio update)
if not exist "%~dp0config\mpv.conf" (
  echo Extract the whole ZIP to a folder first, then run install-full.cmd from there.
  pause
  exit /b 1
)
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0install-full.ps1" %*
pause
