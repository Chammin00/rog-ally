@echo off
title ROG Ally & Host Command Center (Port 3090)
cd /d "%~dp0"
echo Starting ROG Ally Command Center on http://localhost:3090 ...
echo (Also reachable from ROG Ally and Z Fold 6 over LAN and Tailscale)
start "" http://localhost:3090
node "command-center\server.mjs"
pause
