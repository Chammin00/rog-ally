# ROG Ally Customization & Tri-Device Sync Suite

Unified setup for **`champc` (Windows PC)** ↔ **ASUS ROG Ally (`Chamasus`, Windows 11)** ↔ **`chases-z-fold6` (Android)** over **Direct Local LAN** (no Tailscale required).

## Files in This Toolkit
- `RUN-ON-ALLY.bat` / `01-Bootstrap-RogAlly.ps1` — Phase 1 one-click bootstrapper for the ROG Ally (switches active Wi-Fi to `Private`, installs & enables Windows OpenSSH Server, scopes port 22 firewall access to `LocalSubnet` on Private networks, and authorizes `champc`'s SSH key). Pass `-IncludeTailscale` if you ever want away-from-home Tailscale access later.
- `02-Customize-RogAlly.ps1` — Phase 2 full handheld customization (Windows 11 debloat, Hibernate power profile, G-Helper + ASUS bloat service disable, Playnite, Syncthing, Ludusavi, PowerToys, LocalSend, Google Drive, dark/clean UI).
- `03-Setup-HostPC.ps1` — Phase 3 setup for `champc` (installs matching Syncthing, Ludusavi, PowerToys, LocalSend + `C:\Sync` folder tree).
- `Sync-AntigravityConfig.ps1` — Selectively exports/imports portable `~/.gemini/config/skills` and `rules` into `C:\Sync\Antigravity-Config` (excluding credentials/caches).
- `Invoke-AllyRemote.ps1` — Remote SSH controller from `champc` to the ROG Ally over direct local Wi-Fi/LAN (auto-discovers `Chamasus.local` / `Chamasus`, or accepts `-AllyHost <LAN_IP>`).
- `RUN-PHASE5-ON-ALLY.bat` / `05-Apply-HandheldPresets.ps1` — Phase 5 handheld presets (Tailscale + LAN SSH rule, G-Helper 80% cap, lean PowerToys, Ludusavi sync path, Playnite Fullscreen shortcut).
- `RUN-NETPLAY-SUNSHINE-SETUP.bat` / `06-Setup-NetplayAndSunshine.ps1` — Phase 6 4-player emulator netplay (Dolphin + RMG N64) and Sunshine/Moonlight game streaming firewall & host setup.
- `TOGGLE-AWAY-STREAM-MODE.bat` / `Set-HostRemoteStreamMode.ps1` — One-click Host PC toggle for **Away Remote Streaming Mode** (AC never sleep, lid close = do nothing, screen off after 3 min, verifies `SunshineService` + Tailscale IP, and restores your previous power plan when toggled off).
- `RUN-DUOSTREAM-VDD-SETUP.bat` / `09-Setup-DuoStreamAndVDD.ps1` — Phase 9 DuoStream & Virtual Display automation suite (repairs errored virtual displays, provisions local `AllyStream` user + RDP group, scopes LAN + Tailscale firewall rules for port `38000`, and checks the latest DuoStream release).
- `RUN-SUNSHINE-PROFILES-SETUP.bat` / `10-Configure-SunshineProfilesAndPlaynite.ps1` — Phase 10 Sunshine Smart Profiles, Host Encoder tweak (`AutoGameModeEnabled = 0`), Playnite Fullscreen hook, `apps.json` backup + deduplication, and scoped LAN + Tailscale firewall rule for port `3090`.
- `START-COMMAND-CENTER.bat` / `INSTALL-COMMAND-CENTER-AUTOSTART.bat` / `12-Install-CommandCenterStartup.ps1` / `command-center/` — Zero-dependency Node.js **ROG Ally & Host Command Center** (`http://localhost:3090`, persistent silent logon task `ROG-Ally-Command-Center`, LAN + Tailscale accessible, Touch + Web Gamepad API navigation) with live RTX 4080 telemetry, Away Mode toggle, remote Ally SSH preset switcher, 4P Party Hub, Sunshine library & profiles panel, DuoStream readiness panel, **Tools & OptiScaler Safe Manager** (with Anti-Cheat Guard + LAN/Tailscale Latency Tuner), and **Acorn & Chaos** (120 FPS 2-player co-op at `/game` + Wireless Wi-Fi Phone/Ally Controller at `/controller`).
- `11-Fetch-EnhancementTools.ps1` — Downloads, extracts, and SHA-256 verifies latest official GitHub releases for **DuoStream**, **OptiScaler**, **Virtual Display Driver (x64)**, and **Playnite** under `C:\Tools\RogAllyEnhancements\`.
- `SETUP-DUOSTREAM-ACCOUNTS.bat` / `Setup-DuoStreamAccounts.ps1` — Creates dedicated local Windows accounts (`Chandler`, `Chance`, `Cham`) with `Remote Desktop Users` access and scoped LAN + Tailscale firewall rules (ports `38000`, `38100`, `38200`) for simultaneous DuoStream / Moonlight streaming to ROG Ally, Z Fold 3, and Z Fold 6.
- `RUN-HARDWARE-TUNING-ON-ALLY.bat` / `07-Tune-AllyHardwareAndPower.ps1` / `ally-hardware-config.json` — Phase 7 customizable hardware & power tuning (G-Helper Silent/Balanced/Turbo TDP & SD-safe fan curves, 80% battery cap, RGB/Aura rules, CPU Boost control, 900p/120Hz VRR/HAGS display switching, and 6GB UMA VRAM audit).
- `RUN-DEBLOAT-AND-SONIC-THEME.bat` / `08-Debloat-KeepXboxAndSonicTheme.ps1` / `assets/sonic2-sonic-tails.gif` — Phase 8 deep Windows 11 handheld debloat (removes unnecessary built-in Windows apps & OneDrive while strictly protecting the Xbox App, Gaming Services, Microsoft Store, and hardware drivers) + Sonic 2 Sonic & Tails animated live wallpaper (via Lively Wallpaper, auto-pausing in fullscreen games) & native Windows `.scr` screensaver.
- `RUN-FIVESTAR-ALLY-ON-ALLY.bat` / `11-FiveStar-AllyPolish.ps1` — Phase 11 5-Star ROG Ally Polish & Self-Healing suite (locks AMD GPU drivers from Windows Update overwrites, disables case-unsafe RTC wake timers, installs an Auto AC/Battery profile switcher on Kernel-Power Event 105, creates a Playnite post-game Ludusavi save-sync hook, snapshots configs to `C:\Sync\Ally-Backup`, and feeds the live **5-Star Ally** tab in Command Center).
- `RUN-PHASE13-ON-ALLY.bat` / `13-Smart-StreamAndPerGame.ps1` / `ally-game-profiles.json` / `stream-host-config.json` — Phase 13 Smart Wake-on-LAN Moonlight Streamer (auto LAN + Tailscale fallback + `StreamingUltra` 8–10W @ 120Hz preset), Per-Game Playnite Auto-TDP hooks, Live ROG Ally Telemetry Card (`GET /api/ally/telemetry`), Weekly Auto-Backup Scheduled Task, and Command Center Tri-Device Quick-Drop uploader (`C:\Sync\DropBox-TriDevice`).
- `RUN-MEMORY-REGULATOR-ON-ALLY.bat` / `12-Regulate-AllyMemory.ps1` — Phase 12 ROG Ally Memory Regulator (safe Win32 working-set trimmer + Windows Standby List purge, threshold-gated 5-minute Scheduled Task `ROG-Ally-MemoryRegulator`, Windows Memory Compression audit, Playnite pre-game RAM reclaim hook at `C:\Tools\Trim-AllyMemoryBeforeGame.ps1`, and live Command Center controls).
- `RUN-PHASE14-ON-ALLY.bat` / `14-Install-FiveStarFreeApps.ps1` — Phase 14 Free 5-Star ROG Ally App Stack (installs **RTSS**, **HWiNFO64**, **Special K**, **OptiScaler**, **Nyrna** Quick Resume, **AntiMicroX**, **CompactGUI**, **WizTree**, **UniGetUI**, plus **RetroArch / PCSX2 / PPSSPP / Cemu** wired to `C:\Sync\Emulation`, and audits ROG Ally hardware-licensed **Dolby Access**).

---

## Step-by-Step Rollout

### 1. Run Phase 1 Once on the ROG Ally (`Chamasus`)
1. On the ROG Ally, double-click **`RUN-ON-ALLY.bat`** (or run `01-Bootstrap-RogAlly.ps1` as Administrator) and accept the UAC prompt.
2. It enables OpenSSH Server (`sshd`), locks port 22 to your Private local subnet, authorizes `champc`'s SSH key, and prints the Ally's local hostname (`Chamasus.local`) and LAN IPv4 address.

### 2. Connect & Remote-Run Phase 2 from `champc` over Local Wi-Fi
Once Phase 1 finishes, run directly from `champc` (both devices on the same Wi-Fi/LAN):

```powershell
.\Invoke-AllyRemote.ps1 -SaveSshConfig -Test
```

After `-SaveSshConfig`, you can connect anytime with:
```powershell
ssh rog-ally
```

Or deploy and run Phase 2 customization remotely from `champc`:
```powershell
.\Invoke-AllyRemote.ps1 -DeployAndRunCustomize
```

*(If mDNS/hostname lookup ever fails on a router, pass `-AllyHost <ALLY_LAN_IP>` explicitly, e.g. `-AllyHost 192.168.1.195`.)*

### 3. Pair Syncthing Across All 3 Devices
Open `http://127.0.0.1:8384` on `champc` and on the ROG Ally, plus **Syncthing-Fork** (Play Store / F-Droid) on your **Z Fold 6**:
- Add each device by its Syncthing Device ID (auto-discovers on local LAN).
- Share these folders from `C:\Sync`:
  - `GameSaves` (PC ↔ Ally, backed up automatically by **Ludusavi**)
  - `Emulation` (`ROMs`, `Saves`, `BIOS` — PC ↔ Ally ↔ Z Fold 6)
  - `Screenshots` (PC ↔ Ally ↔ Z Fold 6)
  - `DropBox-TriDevice` (PC ↔ Ally ↔ Z Fold 6)
  - `Antigravity-Config` (PC ↔ Ally — run `.\Sync-AntigravityConfig.ps1 -Mode Export` on PC and `-Mode Import` on Ally)

### 4. Shared Mouse, Keyboard & Clipboard
- **`champc` ↔ ROG Ally**: Open **PowerToys** -> **Mouse Without Borders** -> connect both devices with the security key for seamless cursor, keyboard, clipboard, and drag-and-drop over local Wi-Fi.
- **Z Fold 6**: Install **LocalSend** (Play Store) for instant cross-device file/text drops over local Wi-Fi.

### 5. Hardware & Power Tuning (Phase 7 — Automated via G-Helper + JSON Config)
Edit `ally-hardware-config.json` to customize your TDP wattages, 8-point SD-card-safe fan curves, battery charge limit, RGB color, and display mode, then apply it:

- **Directly on the ROG Ally**: Double-click **`RUN-HARDWARE-TUNING-ON-ALLY.bat`** (or pass a preset: `RUN-HARDWARE-TUNING-ON-ALLY.bat BatterySaver` / `DockedMax`).
- **Remotely from `champc` over LAN SSH**:
```powershell
.\Invoke-AllyRemote.ps1 -DeployAndRunHardwareTuning
# Or pick a preset:
.\Invoke-AllyRemote.ps1 -DeployAndRunHardwareTuning -HardwarePreset DockedMax
```

**Built-in Presets (`ally-hardware-config.json`):**
- **`Default` (Handheld Daily)**: Silent `10W` / Balanced `15W` / Turbo `25W` (SPL), CPU Boost off on battery, `80%` charge cap, `1600x900 @ 120Hz` + VRR/HAGS, RGB awake only.
- **`BatterySaver`**: `8W` / `12W` / `18W`, `60Hz`, RGB off.
- **`DockedMax`**: `15W` / `20W` / `30W` (with Turbo CPU Boost `Efficient Enabled`), `1920x1080 @ 120Hz`.
- **`StreamingUltra`**: `8W` / `10W` / `12W` ultra-low TDP with `1600x900 @ 120Hz VRR` kept smooth and RGB off (3.5h+ battery while RTX 4080 renders Moonlight streams).
- **VRAM Audit**: Automatically checks current UMA Frame Buffer size and prints BIOS steps if it differs from the `6GB` Z1 Extreme sweet spot.

### 6. Xbox-Only Windows Debloat + Sonic 2 Background & Screensaver (Phase 8)
Removes unnecessary built-in Windows 11 apps (Outlook, Teams, Clipchamp, OneDrive, Copilot, Widgets, Bing apps, Mail/Calendar, Solitaire, Camera, Paint, Photos, etc.) while **keeping the Xbox App, Xbox Game Bar, Gaming Services, Microsoft Store, and AMD/ASUS drivers intact**, and installs the **Sonic 2 Sonic & Tails running** animated background + native Windows screensaver (`Sonic2Screensaver.scr`):

- **Directly on the ROG Ally**: Double-click **`RUN-DEBLOAT-AND-SONIC-THEME.bat`**.
- **Remotely from `champc` over LAN SSH**:
```powershell
.\Invoke-AllyRemote.ps1 -DeployAndRunXboxDebloatAndSonic
```

### 7. 5-Star ROG Ally Polish, Driver Lock & Self-Healing (Phase 11)
Locks Windows Update from overwriting your AMD Z1 Extreme GPU driver, disables case-draining wake timers, installs an automatic **AC ↔ Battery** preset switcher (`DockedMax` on AC, `Default` on battery), wires a post-game **Ludusavi** save-sync hook for Playnite, and snapshots your configs to `C:\Sync\Ally-Backup`:

- **Directly on the ROG Ally**: Double-click **`RUN-FIVESTAR-ALLY-ON-ALLY.bat`**.
- **Remotely from `champc` over LAN SSH**:
```powershell
.\Invoke-AllyRemote.ps1 -DeployAndRunFiveStarPolish
# Or run a live 5-Star Health Audit JSON check:
.\Invoke-AllyRemote.ps1 -GetAllyFiveStarAuditJson
```
- **From Command Center**: Open the **5-Star Ally** tab at `http://localhost:3090` to view live 5-Star scores for both `champc` and `Chamasus`, trigger 1-click remote polish, or snapshot Host configs.

### 8. ROG Ally Memory Regulator (Phase 12)
Prevents Windows standby-cache frame stutters and OOM crashes on the 16 GB ROG Ally (where 6 GB UMA VRAM leaves ~10 GB OS RAM) by trimming idle working sets, purging the Windows Standby List when elevated, ensuring Windows Memory Compression is active, installing a low-overhead 5-minute threshold-gated Scheduled Task (`ROG-Ally-MemoryRegulator`), and generating a Playnite pre-game RAM reclaim hook (`C:\Tools\Trim-AllyMemoryBeforeGame.ps1`):

- **Directly on the ROG Ally**: Double-click **`RUN-MEMORY-REGULATOR-ON-ALLY.bat`**.
- **Remotely from `champc` over LAN SSH**:
```powershell
.\Invoke-AllyRemote.ps1 -DeployAndRunMemoryRegulator
# Or audit / trim RAM on demand:
.\Invoke-AllyRemote.ps1 -GetAllyMemoryAuditJson
.\Invoke-AllyRemote.ps1 -TrimAllyMemoryNow
```
- **From Command Center**: Open the **5-Star Ally** tab at `http://localhost:3090` to view live RAM/Standby meters and top memory consumers for both `Chamasus` and `champc`, trigger 1-click **Trim RAM Now** / **Deep Trim**, or remotely install the Auto Regulator.

### 9. Free 5-Star App Stack & Emulation Expansion (Phase 14)
Installs **RTSS**, **HWiNFO64**, **Special K**, **OptiScaler** (staged to `C:\Tools\OptiScaler`), **Nyrna**, **AntiMicroX**, **CompactGUI**, **WizTree**, **UniGetUI**, and **RetroArch / PCSX2 / PPSSPP / Cemu** (with `C:\Sync\Emulation` subfolders), plus verifies **Dolby Access**:

- **Directly on the ROG Ally**: Double-click **`RUN-PHASE14-ON-ALLY.bat`**.
- **Remotely from `champc` over LAN/Tailscale SSH**:
```powershell
.\Invoke-AllyRemote.ps1 -DeployAndRunPhase14
# Or audit what is installed:
.\Invoke-AllyRemote.ps1 -GetAllyPhase14AuditJson
```
