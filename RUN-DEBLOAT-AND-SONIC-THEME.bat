@echo off
title ROG Ally - Phase 8: Xbox-Only Debloat & Sonic 2 Theme

echo Staging Phase 8 script and Sonic 2 assets to TEMP...
if not exist "%TEMP%\Sonic2Stage\assets" mkdir "%TEMP%\Sonic2Stage\assets"
copy /Y "%~dp008-Debloat-KeepXboxAndSonicTheme.ps1" "%TEMP%\Sonic2Stage\08-Debloat-KeepXboxAndSonicTheme.ps1" >nul
copy /Y "%~dp0assets\sonic2-sonic-tails.gif" "%TEMP%\Sonic2Stage\assets\sonic2-sonic-tails.gif" >nul
copy /Y "%~dp0assets\sonic2-wallpaper.html" "%TEMP%\Sonic2Stage\assets\sonic2-wallpaper.html" >nul

echo Elevating to Administrator...
powershell -NoProfile -ExecutionPolicy Bypass -Command "Start-Process powershell -Verb RunAs -ArgumentList '-NoProfile -ExecutionPolicy Bypass -NoExit -File \"%TEMP%\Sonic2Stage\08-Debloat-KeepXboxAndSonicTheme.ps1\"'"
