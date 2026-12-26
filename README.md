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
- `SETUP-DUOSTREAM-ACCOUNTS.bat` / `Setup-DuoStreamAccounts.ps1` — Creates dedicated local Windows accounts (`Chandler`, `Chance`, `Cham`) with `Remote Desktop Users` access and scoped LAN + Tailscale firewall rules (ports `38000`, `38100`, `38200`) for simultaneous DuoStream / Moonlight streaming to ROG Ally, Z Fold 3, and Z Fold 6.
- `RUN-HARDWARE-TUNING-ON-ALLY.bat` / `07-Tune-AllyHardwareAndPower.ps1` / `ally-hardware-config.json` — Phase 7 customizable hardware & power tuning (G-Helper Silent/Balanced/Turbo TDP & SD-safe fan curves, 80% battery cap, RGB/Aura rules, CPU Boost control, 900p/120Hz VRR/HAGS display switching, and 6GB UMA VRAM audit).
- `RUN-DEBLOAT-AND-SONIC-THEME.bat` / `08-Debloat-KeepXboxAndSonicTheme.ps1` / `assets/sonic2-sonic-tails.gif` — Phase 8 deep Windows 11 handheld debloat (removes unnecessary built-in Windows apps & OneDrive while strictly protecting the Xbox App, Gaming Services, Microsoft Store, and hardware drivers) + Sonic 2 Sonic & Tails animated live wallpaper (via Lively Wallpaper, auto-pausing in fullscreen games) & native Windows `.scr` screensaver.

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
- **VRAM Audit**: Automatically checks current UMA Frame Buffer size and prints BIOS steps if it differs from the `6GB` Z1 Extreme sweet spot.

### 6. Xbox-Only Windows Debloat + Sonic 2 Background & Screensaver (Phase 8)
Removes unnecessary built-in Windows 11 apps (Outlook, Teams, Clipchamp, OneDrive, Copilot, Widgets, Bing apps, Mail/Calendar, Solitaire, Camera, Paint, Photos, etc.) while **keeping the Xbox App, Xbox Game Bar, Gaming Services, Microsoft Store, and AMD/ASUS drivers intact**, and installs the **Sonic 2 Sonic & Tails running** animated background + native Windows screensaver (`Sonic2Screensaver.scr`):

- **Directly on the ROG Ally**: Double-click **`RUN-DEBLOAT-AND-SONIC-THEME.bat`**.
- **Remotely from `champc` over LAN SSH**:
```powershell
.\Invoke-AllyRemote.ps1 -DeployAndRunXboxDebloatAndSonic
```
