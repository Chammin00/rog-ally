@echo off
title Phase 13 - Smart WoL Streamer, Per-Game Auto-TDP & Live Telemetry
echo Copying Phase 13 files to C:\Tools...
if not exist "C:\Tools" mkdir "C:\Tools"
copy /Y "%~dp013-Smart-StreamAndPerGame.ps1" "C:\Tools\13-Smart-StreamAndPerGame.ps1" >nul
if exist "%~dp0stream-host-config.json" copy /Y "%~dp0stream-host-config.json" "C:\Tools\stream-host-config.json" >nul
if exist "%~dp0ally-game-profiles.json" copy /Y "%~dp0ally-game-profiles.json" "C:\Tools\ally-game-profiles.json" >nul
if exist "%~dp0ally-hardware-config.json" copy /Y "%~dp0ally-hardware-config.json" "C:\Tools\ally-hardware-config.json" >nul
echo Requesting Administrator privileges for Phase 13 setup...
powershell -NoProfile -ExecutionPolicy Bypass -Command "Start-Process powershell -Verb RunAs -ArgumentList '-NoProfile -ExecutionPolicy Bypass -NoExit -File \"C:\Tools\13-Smart-StreamAndPerGame.ps1\"'"

