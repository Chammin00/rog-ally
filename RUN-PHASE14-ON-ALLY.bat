@echo off
title Phase 14 - 5-Star Free ROG Ally App Stack Installer
echo Copying Phase 14 installer to C:\Tools...
if not exist "C:\Tools" mkdir "C:\Tools"
copy /Y "%~dp014-Install-FiveStarFreeApps.ps1" "C:\Tools\14-Install-FiveStarFreeApps.ps1" >nul
echo Requesting Administrator privileges for Phase 14 free app installs...
powershell -NoProfile -ExecutionPolicy Bypass -Command "Start-Process powershell -Verb RunAs -ArgumentList '-NoProfile -ExecutionPolicy Bypass -NoExit -File \"C:\Tools\14-Install-FiveStarFreeApps.ps1\"'"
