@echo off
title Install ROG Ally Command Center Auto-Start (Port 3090)
cd /d "%~dp0"
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp012-Install-CommandCenterStartup.ps1"
pause
