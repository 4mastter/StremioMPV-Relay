@echo off
rem double-click to undo install.cmd or install-full.cmd (add -RemoveConfig to also delete the config)
if not exist "%~dp0config\mpv.conf" (
  echo Extract the whole ZIP to a folder first, then run restore.cmd from there.
  pause
  exit /b 1
)
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0restore.ps1" %*
pause
