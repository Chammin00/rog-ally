@echo off
title ROG Ally - Phase 7 Hardware & Power Tuning
set PRESET=%~1
if "%PRESET%"=="" set PRESET=Default

echo Staging 07-Tune-AllyHardwareAndPower.ps1 and ally-hardware-config.json to TEMP...
copy /Y "%~dp007-Tune-AllyHardwareAndPower.ps1" "%TEMP%\07-Tune-AllyHardwareAndPower.ps1" >nul
copy /Y "%~dp0ally-hardware-config.json" "%TEMP%\ally-hardware-config.json" >nul

echo Elevating to Administrator (Preset: %PRESET%)...
powershell -NoProfile -ExecutionPolicy Bypass -Command "Start-Process powershell -Verb RunAs -ArgumentList '-NoProfile -ExecutionPolicy Bypass -NoExit -File \"%TEMP%\07-Tune-AllyHardwareAndPower.ps1\" -ConfigPath \"%TEMP%\ally-hardware-config.json\" -Preset %PRESET%'"
