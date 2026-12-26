@echo off
rem double-click for the quick setup: Stremio's own player with this repo's config and relay, in seconds
rem (add -WhatIf to only see what it would do)
if not exist "%~dp0config\mpv.conf" (
  echo Extract the whole ZIP to a folder first, then run install.cmd from there.
  pause
  exit /b 1
)
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0install.ps1" %*
pause
