import http from 'node:http';
import fs from 'node:fs';
import path from 'node:path';
import os from 'node:os';
import { execFile, spawn } from 'node:child_process';
import { fileURLToPath } from 'node:url';

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);
const ROOT_DIR = path.resolve(__dirname, '..');
const PUBLIC_DIR = path.join(__dirname, 'public');
const DATA_DIR = path.join(__dirname, 'data');
const SCORES_FILE = path.join(DATA_DIR, 'highscores.json');
const TOOLS_ROOT = 'C:\\Tools\\RogAllyEnhancements';
const OPTISCALER_SRC = path.join(TOOLS_ROOT, 'OptiScaler', 'extracted');

// Known competitive / anti-cheat Steam AppIDs strictly blocked from OptiScaler DLL injection
const BLOCKED_ANTICHEAT_APPIDS = new Set([
  '1172470', // Apex Legends (EAC)
  '1778820', // TEKKEN 8 (Online ranked / anti-tamper)
  '730',     // CS2 (VAC)
  '578080',  // PUBG
  '359550',  // Rainbow Six Siege
  '1085660', // Destiny 2
  '1938090', // Call of Duty
  '252490',  // Rust
  '1172620', // Sea of Thieves
  '2357570', // Overwatch 2
  '2767030', // Marvel Rivals
]);

// Wireless Wi-Fi Controller in-memory state + SSE subscribers
const remoteControllers = {
  0: { mx: 0, my: 0, primary: false, special: false, updatedAt: 0 },
  1: { mx: 0, my: 0, primary: false, special: false, updatedAt: 0 },
};
const controllerSseClients = new Set();

function broadcastControllerState() {
  const now = Date.now();
  const snapshot = {
    0: now - remoteControllers[0].updatedAt < 1800 ? remoteControllers[0] : null,
    1: now - remoteControllers[1].updatedAt < 1800 ? remoteControllers[1] : null,
  };
  const frame = `data: ${JSON.stringify(snapshot)}\n\n`;
  for (const client of controllerSseClients) {
    try {
      client.write(frame);
    } catch {
      controllerSseClients.delete(client);
    }
  }
}

const PORT = Number(process.env.COMMAND_CENTER_PORT || 3090);
const HOST = process.env.COMMAND_CENTER_HOST || '0.0.0.0';

if (!fs.existsSync(DATA_DIR)) {
  fs.mkdirSync(DATA_DIR, { recursive: true });
}

const MIME_TYPES = {
  '.html': 'text/html; charset=utf-8',
  '.css': 'text/css; charset=utf-8',
  '.js': 'application/javascript; charset=utf-8',
  '.json': 'application/json; charset=utf-8',
  '.svg': 'image/svg+xml',
  '.png': 'image/png',
  '.gif': 'image/gif',
  '.ico': 'image/x-icon',
  '.webmanifest': 'application/manifest+json; charset=utf-8',
};

function runExec(cmd, args, timeoutMs = 8000) {
  return new Promise((resolve) => {
    execFile(cmd, args, { timeout: timeoutMs, windowsHide: true, maxBuffer: 1024 * 1024 }, (err, stdout, stderr) => {
      resolve({
        ok: !err,
        code: err?.code ?? 0,
        stdout: (stdout || '').trim(),
        stderr: (stderr || '').trim(),
      });
    });
  });
}

function getLanIps() {
  const ifaces = os.networkInterfaces();
  const ips = [];
  for (const [name, list] of Object.entries(ifaces)) {
    if (/loopback|vethernet|tailscale|vmware|virtualbox/i.test(name)) continue;
    for (const item of list || []) {
      if (item.family === 'IPv4' && !item.internal && !item.address.startsWith('169.254.')) {
        ips.push({ iface: name, ip: item.address });
      }
    }
  }
  return ips;
}

async function getGpuTelemetry() {
  const res = await runExec('nvidia-smi', [
    '--query-gpu=name,utilization.gpu,memory.used,memory.total,temperature.gpu,power.draw',
    '--format=csv,noheader,nounits',
  ], 4000);
  if (!res.ok || !res.stdout) return null;
  const firstLine = res.stdout.split(/\r?\n/)[0];
  const parts = firstLine.split(',').map((s) => s.trim());
  if (parts.length < 5) return null;
  return {
    name: parts[0],
    utilizationPct: Number(parts[1]) || 0,
    vramUsedMb: Number(parts[2]) || 0,
    vramTotalMb: Number(parts[3]) || 0,
    tempC: Number(parts[4]) || 0,
    powerW: Number(parts[5]) || 0,
  };
}

async function getTailscaleInfo() {
  const res = await runExec('tailscale', ['status', '--json'], 4000);
  if (!res.ok || !res.stdout) {
    return { connected: false, selfIp: null, peers: [] };
  }
  try {
    const parsed = JSON.parse(res.stdout);
    const selfIp = parsed?.Self?.TailscaleIPs?.[0] || null;
    const selfHost = parsed?.Self?.HostName || os.hostname();
    const peers = Object.values(parsed?.Peer || {}).map((p) => ({
      hostName: p.HostName,
      dnsName: (p.DNSName || '').replace(/\.$/, ''),
      os: p.OS,
      ip: p.TailscaleIPs?.[0] || '',
      online: Boolean(p.Online),
      active: Boolean(p.Active),
      lastSeen: p.LastSeen || null,
    }));
    return {
      connected: parsed?.BackendState === 'Running',
      backendState: parsed?.BackendState || 'Unknown',
      selfHost,
      selfIp,
      peers,
    };
  } catch {
    return { connected: false, selfIp: null, peers: [] };
  }
}

let cachedDuoStatus = null;
let cachedDuoAt = 0;

let cachedPhase10 = null;
let cachedPhase10At = 0;

let cachedFiveStarHost = null;
let cachedFiveStarHostAt = 0;

let cachedHostMemory = null;
let cachedHostMemoryAt = 0;

let cachedAllyTelemetry = null;
let cachedAllyTelemetryAt = 0;
let inflightAllyTelemetry = null;
const DROPBOX_DIR = 'C:\\Sync\\DropBox-TriDevice';

async function getAllyLiveTelemetry(force = false) {
  const now = Date.now();
  if (!force && cachedAllyTelemetry && now - cachedAllyTelemetryAt < 15000) {
    return cachedAllyTelemetry;
  }
  if (inflightAllyTelemetry) return inflightAllyTelemetry;

  inflightAllyTelemetry = (async () => {
    const scriptPath = path.join(ROOT_DIR, 'Invoke-AllyRemote.ps1');
    if (!fs.existsSync(scriptPath)) {
      return { online: false, error: 'Invoke-AllyRemote.ps1 not found' };
    }
    const res = await runExec('powershell', [
      '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', scriptPath, '-GetAllyTelemetryJson',
    ], 12000);
    if (res.ok && res.stdout) {
      try {
        const jsonStart = res.stdout.indexOf('{');
        const parsed = JSON.parse(jsonStart >= 0 ? res.stdout.slice(jsonStart) : res.stdout);
        cachedAllyTelemetry = parsed;
        cachedAllyTelemetryAt = Date.now();
        return cachedAllyTelemetry;
      } catch {
        // fall through
      }
    }
    cachedAllyTelemetry = {
      online: false,
      hostname: 'Chamasus',
      timestamp: new Date().toISOString(),
      error: 'Standby / Offline on LAN',
    };
    cachedAllyTelemetryAt = Date.now();
    return cachedAllyTelemetry;
  })().finally(() => {
    inflightAllyTelemetry = null;
  });

  return inflightAllyTelemetry;
}

function listDropboxFiles() {
  try {
    if (!fs.existsSync(DROPBOX_DIR)) {
      fs.mkdirSync(DROPBOX_DIR, { recursive: true });
      return [];
    }
    return fs.readdirSync(DROPBOX_DIR, { withFileTypes: true })
      .filter((e) => e.isFile())
      .map((e) => {
        const full = path.join(DROPBOX_DIR, e.name);
        const st = fs.statSync(full);
        return {
          name: e.name,
          sizeKb: Number((st.size / 1024).toFixed(1)),
          modifiedAt: st.mtime.toISOString(),
        };
      })
      .sort((a, b) => b.modifiedAt.localeCompare(a.modifiedAt))
      .slice(0, 20);
  } catch {
    return [];
  }
}

function sanitizeFilename(raw) {
  const base = path.basename(String(raw || 'upload.bin')).replace(/[^a-zA-Z0-9._ -]/g, '_').trim();
  return base && base !== '.' && base !== '..' ? base.slice(0, 120) : `drop-${Date.now()}.bin`;
}

async function getHostMemoryStatus(force = false) {
  const now = Date.now();
  if (!force && cachedHostMemory && now - cachedHostMemoryAt < 10000) {
    return cachedHostMemory;
  }
  const scriptPath = path.join(ROOT_DIR, '12-Regulate-AllyMemory.ps1');
  if (!fs.existsSync(scriptPath)) return null;
  const res = await runExec('powershell', [
    '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', scriptPath, '-StatusOnly', '-Json',
  ], 10000);
  if (res.ok && res.stdout) {
    try {
      const jsonStart = res.stdout.indexOf('{');
      cachedHostMemory = JSON.parse(jsonStart >= 0 ? res.stdout.slice(jsonStart) : res.stdout);
      cachedHostMemoryAt = now;
      return cachedHostMemory;
    } catch {
      return cachedHostMemory;
    }
  }
  return cachedHostMemory;
}

async function getHostFiveStarAudit(force = false) {
  const now = Date.now();
  if (!force && cachedFiveStarHost && now - cachedFiveStarHostAt < 20000) {
    return cachedFiveStarHost;
  }
  const scriptPath = path.join(ROOT_DIR, '11-FiveStar-AllyPolish.ps1');
  if (!fs.existsSync(scriptPath)) return null;
  const res = await runExec('powershell', [
    '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', scriptPath, '-StatusOnly', '-Json',
  ], 10000);
  if (res.ok && res.stdout) {
    try {
      cachedFiveStarHost = JSON.parse(res.stdout);
      cachedFiveStarHostAt = now;
      return cachedFiveStarHost;
    } catch {
      return cachedFiveStarHost;
    }
  }
  return cachedFiveStarHost;
}

async function getPhase10Status(force = false) {
  const now = Date.now();
  if (!force && cachedPhase10 && now - cachedPhase10At < 20000) {
    return cachedPhase10;
  }
  const scriptPath = path.join(ROOT_DIR, '10-Configure-SunshineProfilesAndPlaynite.ps1');
  if (!fs.existsSync(scriptPath)) return null;
  const res = await runExec('powershell', [
    '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', scriptPath, '-StatusOnly', '-Json',
  ], 10000);
  if (res.ok && res.stdout) {
    try {
      cachedPhase10 = JSON.parse(res.stdout);
      cachedPhase10At = now;
      return cachedPhase10;
    } catch {
      return cachedPhase10;
    }
  }
  return cachedPhase10;
}

function getSunshineAppsList() {
  const appsFile = 'C:\\Program Files\\Sunshine\\config\\apps.json';
  if (!fs.existsSync(appsFile)) return [];
  try {
    const parsed = JSON.parse(fs.readFileSync(appsFile, 'utf8'));
    const seen = new Set();
    const out = [];
    for (const a of parsed.apps || []) {
      const name = String(a.name || '').trim();
      if (!name || seen.has(name)) continue;
      seen.add(name);
      const isSteam = String(a.cmd || '').startsWith('steam://');
      const isXbox = Array.isArray(a.detached) && a.detached.some((d) => String(d).includes('AppsFolder'));
      out.push({
        name,
        source: isSteam ? 'Steam' : (isXbox ? 'Xbox / Store' : 'App / Desktop'),
        cmd: a.cmd || '',
      });
    }
    return out;
  } catch {
    return [];
  }
}

async function getDuoStatus(force = false) {
  const now = Date.now();
  if (!force && cachedDuoStatus && now - cachedDuoAt < 25000) {
    return cachedDuoStatus;
  }
  const scriptPath = path.join(ROOT_DIR, '09-Setup-DuoStreamAndVDD.ps1');
  if (!fs.existsSync(scriptPath)) return null;
  const res = await runExec('powershell', [
    '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', scriptPath, '-StatusOnly', '-Json',
  ], 10000);
  if (res.ok && res.stdout) {
    try {
      cachedDuoStatus = JSON.parse(res.stdout);
      cachedDuoAt = now;
      return cachedDuoStatus;
    } catch {
      return cachedDuoStatus;
    }
  }
  return cachedDuoStatus;
}

async function getPowerAndServices() {
  const psCmd = `
    $scheme = (& powercfg /getactivescheme) -join ' '
    $schemeName = if ($scheme -match '\\((.+)\\)') { $Matches[1].Trim() } else { 'Unknown' }
    $sun = Get-Service -Name 'SunshineService' -ErrorAction SilentlyContinue
    $ts = Get-Service -Name 'Tailscale' -ErrorAction SilentlyContinue
    [PSCustomObject]@{
      PowerPlan = $schemeName
      AwayModeActive = ($schemeName -eq 'Away Remote Streaming')
      SunshineStatus = if ($sun) { [string]$sun.Status } else { 'Not Installed' }
      TailscaleStatus = if ($ts) { [string]$ts.Status } else { 'Not Installed' }
    } | ConvertTo-Json -Compress
  `;
  const res = await runExec('powershell', ['-NoProfile', '-Command', psCmd], 6000);
  if (res.ok && res.stdout) {
    try {
      return JSON.parse(res.stdout);
    } catch {
      // fall through
    }
  }
  return {
    PowerPlan: 'Unknown',
    AwayModeActive: false,
    SunshineStatus: 'Unknown',
    TailscaleStatus: 'Unknown',
  };
}

function getHardwarePresets() {
  const cfgPath = path.join(ROOT_DIR, 'ally-hardware-config.json');
  try {
    const raw = fs.readFileSync(cfgPath, 'utf8');
    const parsed = JSON.parse(raw);
    return {
      device: parsed.device,
      display: parsed.display,
      battery: parsed.battery,
      presets: parsed.presets || {},
    };
  } catch {
    return { device: 'ASUS ROG Ally', presets: {} };
  }
}

function scanEmulationRoms() {
  const roots = [
    'C:\\Sync\\Emulation\\ROMs',
    path.join(os.homedir(), 'Sync', 'Emulation', 'ROMs'),
  ];
  const exts = new Set(['.iso', '.rvz', '.gcm', '.wbfs', '.n64', '.z64', '.v64', '.gba', '.sfc', '.smc', '.md', '.bin', '.chd']);
  const found = [];

  for (const root of roots) {
    if (!fs.existsSync(root)) continue;
    try {
      const stack = [root];
      while (stack.length > 0 && found.length < 40) {
        const dir = stack.pop();
        const entries = fs.readdirSync(dir, { withFileTypes: true });
        for (const entry of entries) {
          const full = path.join(dir, entry.name);
          if (entry.isDirectory()) {
            stack.push(full);
          } else {
            const ext = path.extname(entry.name).toLowerCase();
            if (exts.has(ext)) {
              const rel = path.relative(root, full);
              const platform = rel.includes(path.sep) ? rel.split(path.sep)[0] : ext.slice(1).toUpperCase();
              found.push({
                title: path.basename(entry.name, ext),
                platform,
                ext: ext.slice(1).toUpperCase(),
                path: full,
              });
            }
          }
        }
      }
    } catch {
      // ignore permission errors
    }
  }
  return found;
}

function readScores() {
  try {
    if (!fs.existsSync(SCORES_FILE)) {
      return [
        { players: 'Chase + Son', score: 4200, wave: 4, mode: '2P Co-Op', date: '2026-12-26' },
      ];
    }
    return JSON.parse(fs.readFileSync(SCORES_FILE, 'utf8'));
  } catch {
    return [];
  }
}

function saveScore(entry) {
  const list = readScores();
  list.push({
    players: String(entry.players || 'P1 + P2').slice(0, 32),
    score: Math.max(0, Math.min(9999999, Number(entry.score) || 0)),
    wave: Math.max(1, Math.min(999, Number(entry.wave) || 1)),
    mode: String(entry.mode || '2P Co-Op').slice(0, 20),
    date: new Date().toISOString().slice(0, 10),
  });
  list.sort((a, b) => b.score - a.score);
  const top = list.slice(0, 12);
  fs.writeFileSync(SCORES_FILE, JSON.stringify(top, null, 2), 'utf8');
  return top;
}

function readJsonBody(req) {
  return new Promise((resolve, reject) => {
    let body = '';
    req.on('data', (chunk) => {
      body += chunk;
      if (body.length > 64 * 1024) {
        reject(new Error('Body too large'));
        req.destroy();
      }
    });
    req.on('end', () => {
      if (!body.trim()) return resolve({});
      try {
        resolve(JSON.parse(body));
      } catch {
        reject(new Error('Invalid JSON'));
      }
    });
    req.on('error', reject);
  });
}

function sendJson(res, status, data) {
  const payload = JSON.stringify(data);
  res.writeHead(status, {
    'Content-Type': 'application/json; charset=utf-8',
    'Cache-Control': 'no-store',
  });
  res.end(payload);
}

function launchDetachedPowerShell(scriptFile, args = [], elevate = false) {
  if (elevate) {
    const argString = `-NoProfile -ExecutionPolicy Bypass -File "${scriptFile}" ${args.join(' ')}`.trim();
    spawn('powershell', [
      '-NoProfile', '-Command',
      `Start-Process powershell -Verb RunAs -ArgumentList '${argString.replace(/'/g, "''")}'`,
    ], { detached: true, stdio: 'ignore', windowsHide: true }).unref();
    return;
  }
  spawn('powershell', ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', scriptFile, ...args], {
    detached: true,
    stdio: 'ignore',
    windowsHide: false,
  }).unref();
}

function getStagedToolsManifest() {
  const manifestPath = path.join(TOOLS_ROOT, 'manifest.json');
  let tools = [];
  let updatedAt = null;
  if (fs.existsSync(manifestPath)) {
    try {
      const raw = fs.readFileSync(manifestPath, 'utf8').replace(/^\uFEFF/, '');
      const parsed = JSON.parse(raw);
      updatedAt = parsed.updatedAt || null;
      tools = (parsed.tools || []).map((t) => ({
        ...t,
        exists: Boolean(t.filePath && fs.existsSync(t.filePath)),
        extractedExists: Boolean(t.extractedDir && fs.existsSync(t.extractedDir)),
      }));
    } catch {
      tools = [];
    }
  }
  return { rootDir: TOOLS_ROOT, updatedAt, tools };
}

async function getStartupTaskStatus() {
  const scriptPath = path.join(ROOT_DIR, '12-Install-CommandCenterStartup.ps1');
  if (!fs.existsSync(scriptPath)) return { TaskInstalled: false, TaskState: 'Missing Script' };
  const res = await runExec('powershell', [
    '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', scriptPath, '-StatusOnly', '-Json',
  ], 12000);
  if (res.ok && res.stdout) {
    try {
      const idx = res.stdout.indexOf('{');
      return JSON.parse(idx >= 0 ? res.stdout.slice(idx) : res.stdout);
    } catch {
      return { TaskInstalled: false, TaskState: 'Unknown' };
    }
  }
  return { TaskInstalled: false, TaskState: 'Unknown' };
}

function parseSteamLibraryPaths() {
  const vdfPath = 'C:\\Program Files (x86)\\Steam\\steamapps\\libraryfolders.vdf';
  const libsByKey = new Map();
  const addLib = (p) => {
    const clean = path.resolve(p);
    libsByKey.set(clean.toLowerCase(), clean);
  };
  addLib('C:\\Program Files (x86)\\Steam');
  if (fs.existsSync(vdfPath)) {
    const text = fs.readFileSync(vdfPath, 'utf8');
    const regex = /"path"\s+"([^"]+)"/gi;
    let m;
    while ((m = regex.exec(text)) !== null) {
      addLib(m[1].replace(/\\\\/g, '\\'));
    }
  }
  return Array.from(libsByKey.values()).filter((p) => fs.existsSync(path.join(p, 'steamapps')));
}

function inspectGameDirectory(gameDir, appId) {
  let antiCheatHit = BLOCKED_ANTICHEAT_APPIDS.has(String(appId)) ? 'Known Competitive/Anti-Cheat Title' : null;
  const upscalerHints = new Set();
  let binaryDir = gameDir;
  let optiInstalled = false;

  const acRegex = /(easyanticheat|battleye|beservice|vgk\.sys|gameguard|nprotect|ricochet|eosbootstrapper|anticheat)/i;
  const dlssRegex = /(nvngx_dlss|libxess|amd_fidelityfx|ffx_fsr)/i;

  function walk(dir, depth) {
    if (depth > 4) return;
    let entries;
    try {
      entries = fs.readdirSync(dir, { withFileTypes: true });
    } catch {
      return;
    }
    for (const ent of entries) {
      const name = ent.name;
      const full = path.join(dir, name);
      if (!antiCheatHit && acRegex.test(name)) {
        antiCheatHit = name;
      }
      if (ent.isDirectory()) {
        if (/^win64$/i.test(name) && /binaries$/i.test(path.basename(dir))) {
          binaryDir = full;
        }
        if (depth < 4 && !/^(content|movies|paks|locales|shader|cache|logs)$/i.test(name)) {
          walk(full, depth + 1);
        }
      } else {
        if (dlssRegex.test(name)) upscalerHints.add(name.toLowerCase());
        if (name.toLowerCase() === 'optiscaler.ini' || name.toLowerCase() === '.optiscaler-managed.json') {
          optiInstalled = true;
          binaryDir = dir;
        }
      }
    }
  }

  walk(gameDir, 0);

  return {
    antiCheatBlocked: Boolean(antiCheatHit),
    antiCheatReason: antiCheatHit,
    upscalerReady: upscalerHints.size > 0,
    upscalerFiles: Array.from(upscalerHints).slice(0, 4),
    binaryDir,
    optiInstalled,
  };
}

function scanSteamGamesForOptiScaler() {
  const libs = parseSteamLibraryPaths();
  const seenApps = new Set();
  const games = [];
  for (const lib of libs) {
    const steamapps = path.join(lib, 'steamapps');
    let files;
    try {
      files = fs.readdirSync(steamapps).filter((f) => /^appmanifest_\d+\.acf$/i.test(f));
    } catch {
      continue;
    }
    for (const f of files) {
      try {
        const acf = fs.readFileSync(path.join(steamapps, f), 'utf8');
        const appId = acf.match(/"appid"\s+"(\d+)"/i)?.[1];
        const name = acf.match(/"name"\s+"([^"]+)"/i)?.[1];
        const installdir = acf.match(/"installdir"\s+"([^"]+)"/i)?.[1];
        if (!appId || !name || !installdir || seenApps.has(appId)) continue;
        if (appId === '228980' || /redistributable|steamworks/i.test(name)) continue;
        const gameDir = path.join(steamapps, 'common', installdir);
        if (!fs.existsSync(gameDir)) continue;
        seenApps.add(appId);
        const info = inspectGameDirectory(gameDir, appId);
        games.push({ appId, name, library: lib, gameDir, ...info });
      } catch {
        // skip unreadable manifest
      }
    }
  }
  games.sort((a, b) => a.name.localeCompare(b.name));
  return games;
}

function copyDirRecursive(src, dest, copiedTracker) {
  if (!fs.existsSync(dest)) fs.mkdirSync(dest, { recursive: true });
  for (const ent of fs.readdirSync(src, { withFileTypes: true })) {
    const s = path.join(src, ent.name);
    const d = path.join(dest, ent.name);
    if (ent.isDirectory()) {
      copyDirRecursive(s, d, copiedTracker);
    } else {
      fs.copyFileSync(s, d);
      copiedTracker.push(d);
    }
  }
}

function applyOptiScalerAction(appId, action, proxyDll = 'dxgi.dll') {
  const safeProxy = ['dxgi.dll', 'winmm.dll', 'version.dll'].includes(proxyDll) ? proxyDll : 'dxgi.dll';
  const games = scanSteamGamesForOptiScaler();
  const game = games.find((g) => g.appId === String(appId));
  if (!game) return { status: 404, ok: false, error: `Steam AppID ${appId} not found.` };
  if (game.antiCheatBlocked) {
    return {
      status: 403,
      ok: false,
      error: `BLOCKED by Anti-Cheat Guard: ${game.name} (${game.antiCheatReason}). Never inject OptiScaler into online/anti-cheat games.`,
    };
  }

  const targetDir = game.binaryDir;
  const markerFile = path.join(targetDir, '.optiscaler-managed.json');

  if (action === 'install') {
    if (!fs.existsSync(path.join(OPTISCALER_SRC, 'OptiScaler.dll'))) {
      return { status: 400, ok: false, error: 'Staged OptiScaler files missing. Run 11-Fetch-EnhancementTools.ps1 first.' };
    }
    const copiedFiles = [];
    const backedUpFiles = [];

    const proxyDest = path.join(targetDir, safeProxy);
    if (fs.existsSync(proxyDest) && !fs.existsSync(markerFile)) {
      const bak = `${proxyDest}.pre-optiscaler.bak`;
      fs.copyFileSync(proxyDest, bak);
      backedUpFiles.push({ original: proxyDest, backup: bak });
    }
    fs.copyFileSync(path.join(OPTISCALER_SRC, 'OptiScaler.dll'), proxyDest);
    copiedFiles.push(proxyDest);

    const runtimeFiles = [
      'OptiScaler.ini',
      'amd_fidelityfx_dx12.dll',
      'amd_fidelityfx_framegeneration_dx12.dll',
      'amd_fidelityfx_upscaler_dx12.dll',
      'amd_fidelityfx_vk.dll',
      'amd_fidelityfx_framegeneration_vk.dll',
      'amd_fidelityfx_upscaler_vk.dll',
      'dlssg_to_fsr3_amd_is_better.dll',
      'fakenvapi.dll',
      'fakenvapi.ini',
      'libxell.dll',
      'libxess.dll',
      'libxess_dx11.dll',
      'libxess_fg.dll',
    ];
    for (const rf of runtimeFiles) {
      const s = path.join(OPTISCALER_SRC, rf);
      const d = path.join(targetDir, rf);
      if (fs.existsSync(s) && !fs.existsSync(d)) {
        fs.copyFileSync(s, d);
        copiedFiles.push(d);
      }
    }

    const d3dSrc = path.join(OPTISCALER_SRC, 'D3D12_Optiscaler');
    const d3dDest = path.join(targetDir, 'D3D12_Optiscaler');
    if (fs.existsSync(d3dSrc)) {
      copyDirRecursive(d3dSrc, d3dDest, copiedFiles);
    }

    fs.writeFileSync(markerFile, JSON.stringify({
      appId: game.appId,
      name: game.name,
      proxyDll: safeProxy,
      installedAt: new Date().toISOString(),
      copiedFiles,
      backedUpFiles,
    }, null, 2), 'utf8');

    return {
      status: 200,
      ok: true,
      message: `Injected OptiScaler (${safeProxy}) into ${game.name} at ${targetDir}. Press INSERT in-game to open the OptiScaler menu.`,
    };
  }

  if (action === 'uninstall') {
    if (!fs.existsSync(markerFile)) {
      return { status: 400, ok: false, error: `No managed OptiScaler install marker found in ${targetDir}.` };
    }
    const marker = JSON.parse(fs.readFileSync(markerFile, 'utf8'));
    for (const f of marker.copiedFiles || []) {
      if (fs.existsSync(f)) {
        try { fs.unlinkSync(f); } catch { /* ignore */ }
      }
    }
    const d3dDir = path.join(targetDir, 'D3D12_Optiscaler');
    if (fs.existsSync(d3dDir)) {
      try { fs.rmSync(d3dDir, { recursive: true, force: true }); } catch { /* ignore */ }
    }
    for (const b of marker.backedUpFiles || []) {
      if (fs.existsSync(b.backup)) {
        fs.renameSync(b.backup, b.original);
      }
    }
    try { fs.unlinkSync(markerFile); } catch { /* ignore */ }
    return { status: 200, ok: true, message: `Cleanly reverted OptiScaler from ${game.name}.` };
  }

  return { status: 400, ok: false, error: 'Invalid action (use install or uninstall).' };
}

async function pingHost(ip) {
  const res = await runExec('ping', ['-n', '3', '-w', '900', ip], 5000);
  const times = [];
  for (const m of (res.stdout || '').matchAll(/time[=<](\d+)ms/gi)) {
    times.push(Number(m[1]));
  }
  const lossMatch = (res.stdout || '').match(/\((\d+)%\s+loss\)/i);
  const lossPct = lossMatch ? Number(lossMatch[1]) : (times.length === 0 ? 100 : 0);
  if (times.length === 0) {
    return { ip, reachable: false, avgMs: null, jitterMs: null, lossPct };
  }
  const avg = times.reduce((a, b) => a + b, 0) / times.length;
  const jitter = Math.max(...times) - Math.min(...times);
  return {
    ip,
    reachable: true,
    avgMs: Number(avg.toFixed(1)),
    jitterMs: Number(jitter.toFixed(1)),
    lossPct,
  };
}

async function getDefaultGatewayIp() {
  const res = await runExec('ipconfig', [], 3000);
  const m = (res.stdout || '').match(/Default Gateway[^\r\n]*:\s*(\d+\.\d+\.\d+\.\d+)/i);
  return m ? m[1] : null;
}

async function runNetworkBenchmark() {
  const [tailscale, gpu, gwIp] = await Promise.all([getTailscaleInfo(), getGpuTelemetry(), getDefaultGatewayIp()]);
  const targets = [];
  for (const p of tailscale.peers || []) {
    if (p.ip) targets.push({ label: `${p.hostName} (Tailscale)`, ip: p.ip, onlineHint: p.online });
  }
  if (gwIp) {
    targets.unshift({ label: 'Home Router / LAN Gateway', ip: gwIp, onlineHint: true });
  }

  const results = await Promise.all(targets.map(async (t) => {
    const ping = await pingHost(t.ip);
    return { ...t, ...ping };
  }));

  const isRtx40 = Boolean(gpu?.name && /RTX 40\d\d|RTX 50\d\d/i.test(gpu.name));
  const bestCodec = isRtx40 ? 'AV1 (Hardware NVENC) or HEVC 10-bit' : 'HEVC (H.265)';
  const allyPeer = results.find((r) => /chamasus/i.test(r.label));

  let awayRecommendation = '15-25 Mbps · 900p/1080p 60Hz · AV1/HEVC';
  if (allyPeer?.reachable && allyPeer.avgMs !== null) {
    if (allyPeer.avgMs <= 12) awayRecommendation = '45-65 Mbps · 1080p 120Hz · AV1/HEVC (Direct/Low-Latency)';
    else if (allyPeer.avgMs <= 35) awayRecommendation = '25-35 Mbps · 900p/1080p 60-90Hz · AV1/HEVC';
    else awayRecommendation = '12-20 Mbps · 720p/900p 60Hz · AV1 (Relay/High-Latency)';
  }

  return {
    timestamp: new Date().toISOString(),
    gpuName: gpu?.name || 'Unknown GPU',
    av1HardwareSupport: isRtx40,
    recommendedCodec: bestCodec,
    lanProfile: '65-100 Mbps · 1080p/900p 120Hz (Ally) or 4K 60Hz (Sony TV)',
    tailscaleProfile: awayRecommendation,
    probes: results,
  };
}

const server = http.createServer(async (req, res) => {
  const parsedUrl = new URL(req.url, `http://${req.headers.host || 'localhost'}`);
  const pathname = parsedUrl.pathname;

  try {
    // --- API ROUTES ---
    if (pathname === '/api/telemetry' && req.method === 'GET') {
      const forceDuo = parsedUrl.searchParams.get('refreshDuo') === '1';
      const [gpu, tailscale, powerSvc, duo] = await Promise.all([
        getGpuTelemetry(),
        getTailscaleInfo(),
        getPowerAndServices(),
        getDuoStatus(forceDuo),
      ]);
      const totalMemGb = os.totalmem() / (1024 ** 3);
      const freeMemGb = os.freemem() / (1024 ** 3);

      return sendJson(res, 200, {
        timestamp: new Date().toISOString(),
        host: {
          hostname: os.hostname(),
          platform: `${os.type()} ${os.release()}`,
          cpuModel: os.cpus()?.[0]?.model || 'CPU',
          cpuCores: os.cpus()?.length || 0,
          uptimeHours: Number((os.uptime() / 3600).toFixed(1)),
          ramTotalGb: Number(totalMemGb.toFixed(1)),
          ramUsedGb: Number((totalMemGb - freeMemGb).toFixed(1)),
          ramFreeGb: Number(freeMemGb.toFixed(1)),
          lanIps: getLanIps(),
        },
        gpu,
        power: powerSvc,
        tailscale,
        duo,
        commandCenterPort: PORT,
      });
    }

    if (pathname === '/api/away-mode' && req.method === 'POST') {
      const body = await readJsonBody(req);
      const mode = ['Toggle', 'Enable', 'Disable'].includes(body.mode) ? body.mode : 'Toggle';
      const scriptPath = path.join(ROOT_DIR, 'Set-HostRemoteStreamMode.ps1');
      if (!fs.existsSync(scriptPath)) {
        return sendJson(res, 404, { ok: false, error: 'Set-HostRemoteStreamMode.ps1 not found' });
      }
      const extraArgs = ['-Mode', mode];
      if (body.lockNow) extraArgs.push('-LockNow');
      launchDetachedPowerShell(scriptPath, extraArgs, true);
      return sendJson(res, 200, {
        ok: true,
        message: `Triggered Away Remote Streaming Mode (${mode}). Approve the UAC prompt on champc if shown.`,
      });
    }

    if (pathname === '/api/ally/presets' && req.method === 'GET') {
      return sendJson(res, 200, getHardwarePresets());
    }

    if (pathname === '/api/ally/preset' && req.method === 'POST') {
      const body = await readJsonBody(req);
      const preset = ['Default', 'BatterySaver', 'DockedMax', 'StreamingUltra'].includes(body.preset) ? body.preset : 'Default';
      const scriptPath = path.join(ROOT_DIR, 'Invoke-AllyRemote.ps1');
      if (!fs.existsSync(scriptPath)) {
        return sendJson(res, 404, { ok: false, error: 'Invoke-AllyRemote.ps1 not found' });
      }
      const args = ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', scriptPath, '-DeployAndRunHardwareTuning', '-HardwarePreset', preset];
      if (body.allyHost && /^[a-zA-Z0-9.-]+$/.test(body.allyHost)) {
        args.push('-AllyHost', body.allyHost);
      }
      const result = await runExec('powershell', args, 25000);
      return sendJson(res, result.ok ? 200 : 500, {
        ok: result.ok,
        preset,
        output: result.stdout || result.stderr || 'Completed',
      });
    }

    if (pathname === '/api/sync/ludusavi' && req.method === 'POST') {
      const ludusaviCheck = await runExec('powershell', [
        '-NoProfile', '-Command',
        'if (Get-Command ludusavi -ErrorAction SilentlyContinue) { ludusavi backup --force --path "C:\\Sync\\GameSaves" } else { Write-Output "LUDUSAVI_NOT_FOUND" }',
      ], 30000);
      if (ludusaviCheck.stdout.includes('LUDUSAVI_NOT_FOUND')) {
        return sendJson(res, 200, {
          ok: false,
          message: 'Ludusavi CLI not in PATH on host. Open Syncthing at http://127.0.0.1:8384 or run Phase 3 setup.',
        });
      }
      return sendJson(res, ludusaviCheck.ok ? 200 : 500, {
        ok: ludusaviCheck.ok,
        message: ludusaviCheck.stdout || ludusaviCheck.stderr || 'Backup finished.',
      });
    }

    if (pathname === '/api/party/games' && req.method === 'GET') {
      const roms = scanEmulationRoms();
      const tailscale = await getTailscaleInfo();
      const lanIps = getLanIps();
      const primaryLan = lanIps[0]?.ip || '127.0.0.1';

      const featured = [
        {
          id: 'acorn-chaos',
          title: 'Acorn & Chaos (2P Co-Op)',
          platform: 'Built-In 120 FPS',
          players: '1-2P Controller / KB',
          mode: 'Local / Browser Co-Op',
          action: 'open-game',
          badge: 'PLAY NOW',
          accent: '#f59e0b',
        },
        {
          id: 'squirrel',
          title: 'Squirrel with a Gun',
          platform: 'Steam / Moonlight',
          players: '1P (Ally via Duo/Sunshine)',
          mode: 'Moonlight 47989 / Duo 38000',
          action: 'launch-squirrel',
          badge: 'MOONLIGHT',
          accent: '#10b981',
        },
        {
          id: 'dolphin',
          title: 'Dolphin 4P NetPlay Room',
          platform: 'GameCube / Wii',
          players: 'Up to 4P LAN + Tailscale',
          mode: 'Port 2626 TCP/UDP',
          action: 'launch-dolphin',
          badge: '4P NETPLAY',
          accent: '#38bdf8',
        },
        {
          id: 'rmg',
          title: 'RMG N64 4P Netplay',
          platform: 'Nintendo 64',
          players: 'Up to 4P LAN + Tailscale',
          mode: 'Port 45000 TCP/UDP',
          action: 'launch-rmg',
          badge: '4P NETPLAY',
          accent: '#a855f7',
        },
      ];

      return sendJson(res, 200, {
        featured,
        roms,
        joinInfo: {
          lanIp: primaryLan,
          tailscaleIp: tailscale.selfIp || 'Not connected',
          dashboardUrlLan: `http://${primaryLan}:${PORT}`,
          dashboardUrlTailscale: tailscale.selfIp ? `http://${tailscale.selfIp}:${PORT}` : null,
          ports: {
            sunshine: 47989,
            duoStream: 38000,
            dolphinNetplay: 2626,
            rmgN64: 45000,
          },
        },
      });
    }

    if (pathname === '/api/party/launch' && req.method === 'POST') {
      const body = await readJsonBody(req);
      const target = String(body.target || '');

      if (target === 'duo-setup') {
        const scriptPath = path.join(ROOT_DIR, '09-Setup-DuoStreamAndVDD.ps1');
        launchDetachedPowerShell(scriptPath, ['-RepairVirtualDisplay'], true);
        return sendJson(res, 200, { ok: true, message: 'Launched DuoStream & VDD Setup (approve UAC on champc).' });
      }
      if (target === 'phase10-setup' || target === 'phase10-playnite') {
        const scriptPath = path.join(ROOT_DIR, '10-Configure-SunshineProfilesAndPlaynite.ps1');
        const extra = ['-DisableHostGameMode'];
        if (target === 'phase10-playnite') extra.push('-InstallPlaynite');
        launchDetachedPowerShell(scriptPath, extra, true);
        return sendJson(res, 200, {
          ok: true,
          message: target === 'phase10-playnite'
            ? 'Launched Phase 10 Setup + Playnite install (approve UAC on champc).'
            : 'Launched Phase 10 Sunshine Profiles + Port 3090 Firewall Setup (approve UAC on champc).',
        });
      }
      if (target === 'dolphin') {
        const ps = `
          $paths = @("$env:ProgramFiles\\Dolphin-x64\\Dolphin.exe", "$env:LOCALAPPDATA\\Programs\\Dolphin\\Dolphin.exe", "C:\\Emulators\\Dolphin\\Dolphin.exe")
          $exe = $paths | Where-Object { Test-Path $_ } | Select-Object -First 1
          if ($exe) { Start-Process $exe; Write-Output "LAUNCHED:$exe" } else { Write-Output "NOT_FOUND" }
        `;
        const r = await runExec('powershell', ['-NoProfile', '-Command', ps], 6000);
        return sendJson(res, 200, {
          ok: r.stdout.startsWith('LAUNCHED:'),
          message: r.stdout.startsWith('LAUNCHED:') ? 'Dolphin launched on champc (Tools -> Start NetPlay, Port 2626).' : 'Dolphin.exe not found in default paths.',
        });
      }
      if (target === 'rmg') {
        const ps = `
          $paths = @("$env:ProgramFiles\\RMG\\RMG.exe", "$env:LOCALAPPDATA\\Programs\\RMG\\RMG.exe", "C:\\Emulators\\RMG\\RMG.exe")
          $exe = $paths | Where-Object { Test-Path $_ } | Select-Object -First 1
          if ($exe) { Start-Process $exe; Write-Output "LAUNCHED:$exe" } else { Write-Output "NOT_FOUND" }
        `;
        const r = await runExec('powershell', ['-NoProfile', '-Command', ps], 6000);
        return sendJson(res, 200, {
          ok: r.stdout.startsWith('LAUNCHED:'),
          message: r.stdout.startsWith('LAUNCHED:') ? 'RMG N64 launched on champc (Netplay Port 45000).' : 'RMG.exe not found in default paths.',
        });
      }
      if (target === 'squirrel') {
        spawn('cmd', ['/c', 'start', '', 'steam://rungameid/2067050'], { detached: true, stdio: 'ignore', windowsHide: true }).unref();
        return sendJson(res, 200, { ok: true, message: 'Sent Steam launch URI for Squirrel with a Gun (AppID 2067050).' });
      }
      return sendJson(res, 400, { ok: false, error: 'Unknown launch target' });
    }

    if (pathname === '/api/sunshine/apps' && req.method === 'GET') {
      const force = parsedUrl.searchParams.get('refresh') === '1';
      const status = await getPhase10Status(force);
      return sendJson(res, 200, {
        status,
        apps: getSunshineAppsList(),
      });
    }

    if (pathname === '/api/fivestar/status' && req.method === 'GET') {
      const force = parsedUrl.searchParams.get('refresh') === '1';
      const [hostAudit, phase10, duo] = await Promise.all([
        getHostFiveStarAudit(force),
        getPhase10Status(force),
        getDuoStatus(force),
      ]);
      const hostChecks = [
        {
          id: 'host-driver-lock',
          label: 'Host GPU Driver Update Lock',
          passed: Boolean(hostAudit?.Checks?.find((c) => c.Id === 'driver-lock')?.Passed),
          detail: hostAudit?.Checks?.find((c) => c.Id === 'driver-lock')?.Detail || 'Unknown',
        },
        {
          id: 'host-port-3090',
          label: 'Command Center Firewall (3090)',
          passed: Boolean(phase10?.Port3090FirewallOpen),
          detail: phase10?.Port3090FirewallOpen ? 'Open (LAN + Tailscale)' : 'Closed (Run Phase 10)',
        },
        {
          id: 'host-gamemode-off',
          label: 'Host NVENC Game Mode Tweak',
          passed: phase10 ? !phase10.HostGameModeEnabled : false,
          detail: phase10?.HostGameModeEnabled ? 'ON (Recommend OFF for Sunshine)' : 'OFF (Optimal for Sunshine)',
        },
        {
          id: 'host-sunshine-smart',
          label: 'Sunshine Smart Profiles',
          passed: Boolean(phase10?.HasCommandCenterApp && phase10?.HasCoopGameApp),
          detail: (phase10?.HasCommandCenterApp && phase10?.HasCoopGameApp) ? 'Configured in apps.json' : 'Run Phase 10 to add',
        },
        {
          id: 'host-vdd',
          label: 'Virtual Display & DuoStream',
          passed: Boolean(duo?.HealthyVirtualDisp && duo?.FirewallConfigured),
          detail: duo?.HealthyVirtualDisp ? 'Virtual Display Healthy' : 'Check DuoStream tab',
        },
        {
          id: 'host-backup',
          label: 'Host Config Snapshot (C:\\Sync)',
          passed: Boolean(hostAudit?.Checks?.find((c) => c.Id === 'config-backup')?.Passed),
          detail: hostAudit?.Checks?.find((c) => c.Id === 'config-backup')?.Detail || 'No snapshot yet',
        },
      ];
      const passed = hostChecks.filter((c) => c.passed).length;
      const starRating = Number(((passed / hostChecks.length) * 5).toFixed(1));
      return sendJson(res, 200, {
        ok: true,
        host: {
          hostname: os.hostname(),
          passedCount: passed,
          totalCount: hostChecks.length,
          starRating,
          checks: hostChecks,
        },
      });
    }

    if (pathname === '/api/fivestar/audit-ally' && req.method === 'POST') {
      const body = await readJsonBody(req);
      const scriptPath = path.join(ROOT_DIR, 'Invoke-AllyRemote.ps1');
      if (!fs.existsSync(scriptPath)) {
        return sendJson(res, 404, { ok: false, error: 'Invoke-AllyRemote.ps1 not found' });
      }
      const args = ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', scriptPath, '-GetAllyFiveStarAuditJson'];
      if (body.allyHost && /^[a-zA-Z0-9.-]+$/.test(body.allyHost)) {
        args.push('-AllyHost', body.allyHost);
      }
      const result = await runExec('powershell', args, 20000);
      if (!result.ok || !result.stdout) {
        return sendJson(res, 200, {
          ok: false,
          offline: true,
          error: result.stderr || result.stdout || 'ROG Ally unreachable over LAN SSH (asleep or off Wi-Fi).',
        });
      }
      try {
        const jsonStart = result.stdout.indexOf('{');
        const parsed = JSON.parse(jsonStart >= 0 ? result.stdout.slice(jsonStart) : result.stdout);
        return sendJson(res, 200, { ok: true, ally: parsed });
      } catch {
        return sendJson(res, 200, { ok: false, error: 'Could not parse Ally audit JSON', raw: result.stdout });
      }
    }

    if (pathname === '/api/fivestar/apply-ally' && req.method === 'POST') {
      const body = await readJsonBody(req);
      const scriptPath = path.join(ROOT_DIR, 'Invoke-AllyRemote.ps1');
      if (!fs.existsSync(scriptPath)) {
        return sendJson(res, 404, { ok: false, error: 'Invoke-AllyRemote.ps1 not found' });
      }
      const args = ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', scriptPath, '-DeployAndRunFiveStarPolish'];
      if (body.allyHost && /^[a-zA-Z0-9.-]+$/.test(body.allyHost)) {
        args.push('-AllyHost', body.allyHost);
      }
      const result = await runExec('powershell', args, 35000);
      return sendJson(res, result.ok ? 200 : 500, {
        ok: result.ok,
        output: result.stdout || result.stderr || 'Phase 11 completed on ROG Ally.',
      });
    }

    if (pathname === '/api/fivestar/backup-host' && req.method === 'POST') {
      const scriptPath = path.join(ROOT_DIR, '11-FiveStar-AllyPolish.ps1');
      if (!fs.existsSync(scriptPath)) {
        return sendJson(res, 404, { ok: false, error: '11-FiveStar-AllyPolish.ps1 not found' });
      }
      const result = await runExec('powershell', [
        '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', scriptPath, '-BackupOnly', '-Json',
      ], 15000);
      cachedFiveStarHost = null;
      if (result.ok && result.stdout) {
        try {
          const parsed = JSON.parse(result.stdout);
          return sendJson(res, 200, {
            ok: true,
            message: `Saved ${parsed.Files?.length || 0} host config file(s) to C:\\Sync\\Ally-Backup\\${parsed.Hostname}\\latest`,
            snapshot: parsed,
          });
        } catch {
          // fall through
        }
      }
      return sendJson(res, result.ok ? 200 : 500, {
        ok: result.ok,
        message: result.stdout || result.stderr || 'Backup finished.',
      });
    }

    if (pathname === '/api/fivestar/polish-host' && req.method === 'POST') {
      const scriptPath = path.join(ROOT_DIR, '11-FiveStar-AllyPolish.ps1');
      if (!fs.existsSync(scriptPath)) {
        return sendJson(res, 404, { ok: false, error: '11-FiveStar-AllyPolish.ps1 not found' });
      }
      launchDetachedPowerShell(scriptPath, ['-SkipAutoPowerTask'], true);
      cachedFiveStarHost = null;
      return sendJson(res, 200, {
        ok: true,
        message: 'Launched Phase 11 Host Polish (Driver Update Lock + Save Hook + Config Snapshot). Approve UAC on champc.',
      });
    }

    if (pathname === '/api/memory/status' && req.method === 'GET') {
      const force = parsedUrl.searchParams.get('refresh') === '1';
      const host = await getHostMemoryStatus(force);
      return sendJson(res, 200, { ok: Boolean(host), host });
    }

    if (pathname === '/api/memory/trim-host' && req.method === 'POST') {
      const body = await readJsonBody(req);
      const scriptPath = path.join(ROOT_DIR, '12-Regulate-AllyMemory.ps1');
      if (!fs.existsSync(scriptPath)) {
        return sendJson(res, 404, { ok: false, error: '12-Regulate-AllyMemory.ps1 not found' });
      }
      const args = ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', scriptPath, '-TrimNow', '-Json'];
      if (body.aggressive) args.push('-Aggressive');
      const result = await runExec('powershell', args, 15000);
      cachedHostMemory = null;
      if (result.ok && result.stdout) {
        try {
          const jsonStart = result.stdout.indexOf('{');
          const parsed = JSON.parse(jsonStart >= 0 ? result.stdout.slice(jsonStart) : result.stdout);
          return sendJson(res, 200, { ok: true, result: parsed });
        } catch {
          // fall through
        }
      }
      return sendJson(res, result.ok ? 200 : 500, {
        ok: result.ok,
        error: result.stderr || result.stdout || 'Host memory trim failed.',
      });
    }

    if (pathname === '/api/memory/audit-ally' && req.method === 'POST') {
      const body = await readJsonBody(req);
      const scriptPath = path.join(ROOT_DIR, 'Invoke-AllyRemote.ps1');
      if (!fs.existsSync(scriptPath)) {
        return sendJson(res, 404, { ok: false, error: 'Invoke-AllyRemote.ps1 not found' });
      }
      const args = ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', scriptPath, '-GetAllyMemoryAuditJson'];
      if (body.allyHost && /^[a-zA-Z0-9.-]+$/.test(body.allyHost)) {
        args.push('-AllyHost', body.allyHost);
      }
      const result = await runExec('powershell', args, 20000);
      if (!result.ok || !result.stdout) {
        return sendJson(res, 200, {
          ok: false,
          offline: true,
          error: result.stderr || result.stdout || 'ROG Ally unreachable over LAN SSH (asleep or off Wi-Fi).',
        });
      }
      try {
        const jsonStart = result.stdout.indexOf('{');
        const parsed = JSON.parse(jsonStart >= 0 ? result.stdout.slice(jsonStart) : result.stdout);
        return sendJson(res, 200, { ok: true, ally: parsed });
      } catch {
        return sendJson(res, 200, { ok: false, error: 'Could not parse Ally memory audit JSON', raw: result.stdout });
      }
    }

    if (pathname === '/api/memory/trim-ally' && req.method === 'POST') {
      const body = await readJsonBody(req);
      const scriptPath = path.join(ROOT_DIR, 'Invoke-AllyRemote.ps1');
      if (!fs.existsSync(scriptPath)) {
        return sendJson(res, 404, { ok: false, error: 'Invoke-AllyRemote.ps1 not found' });
      }
      const args = ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', scriptPath, '-TrimAllyMemoryNow'];
      if (body.aggressive) args.push('-AggressiveMemoryTrim');
      if (body.allyHost && /^[a-zA-Z0-9.-]+$/.test(body.allyHost)) {
        args.push('-AllyHost', body.allyHost);
      }
      const result = await runExec('powershell', args, 25000);
      if (!result.ok || !result.stdout) {
        return sendJson(res, 200, {
          ok: false,
          offline: true,
          error: result.stderr || result.stdout || 'ROG Ally unreachable over LAN SSH.',
        });
      }
      try {
        const jsonStart = result.stdout.indexOf('{');
        const parsed = JSON.parse(jsonStart >= 0 ? result.stdout.slice(jsonStart) : result.stdout);
        return sendJson(res, 200, { ok: true, result: parsed });
      } catch {
        return sendJson(res, 200, { ok: true, output: result.stdout });
      }
    }

    if (pathname === '/api/memory/install-ally' && req.method === 'POST') {
      const body = await readJsonBody(req);
      const scriptPath = path.join(ROOT_DIR, 'Invoke-AllyRemote.ps1');
      if (!fs.existsSync(scriptPath)) {
        return sendJson(res, 404, { ok: false, error: 'Invoke-AllyRemote.ps1 not found' });
      }
      const args = ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', scriptPath, '-DeployAndRunMemoryRegulator'];
      if (body.allyHost && /^[a-zA-Z0-9.-]+$/.test(body.allyHost)) {
        args.push('-AllyHost', body.allyHost);
      }
      const result = await runExec('powershell', args, 35000);
      return sendJson(res, result.ok ? 200 : 500, {
        ok: result.ok,
        output: result.stdout || result.stderr || 'Phase 12 Memory Regulator installed on ROG Ally.',
      });
    }

    if (pathname === '/api/scores' && req.method === 'GET') {
      return sendJson(res, 200, { scores: readScores() });
    }

    if (pathname === '/api/ally/telemetry' && req.method === 'GET') {
      const force = parsedUrl.searchParams.get('refresh') === '1';
      const ally = await getAllyLiveTelemetry(force);
      return sendJson(res, 200, { ok: Boolean(ally?.online), ally });
    }

    if (pathname === '/api/phase13/deploy-ally' && req.method === 'POST') {
      const body = await readJsonBody(req);
      const scriptPath = path.join(ROOT_DIR, 'Invoke-AllyRemote.ps1');
      if (!fs.existsSync(scriptPath)) {
        return sendJson(res, 404, { ok: false, error: 'Invoke-AllyRemote.ps1 not found' });
      }
      const args = ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', scriptPath, '-DeployAndRunPhase13'];
      if (body.allyHost && /^[a-zA-Z0-9.-]+$/.test(body.allyHost)) {
        args.push('-AllyHost', body.allyHost);
      }
      const result = await runExec('powershell', args, 35000);
      cachedAllyTelemetry = null;
      return sendJson(res, result.ok ? 200 : 500, {
        ok: result.ok,
        output: result.stdout || result.stderr || 'Phase 13 Smart Streamer & Telemetry deployed to ROG Ally.',
      });
    }

    if (pathname === '/api/dropbox/files' && req.method === 'GET') {
      return sendJson(res, 200, {
        ok: true,
        dir: DROPBOX_DIR,
        files: listDropboxFiles(),
      });
    }

    if (pathname === '/api/dropbox/download' && req.method === 'GET') {
      const name = sanitizeFilename(parsedUrl.searchParams.get('name') || '');
      const fullPath = path.join(DROPBOX_DIR, name);
      if (!fullPath.startsWith(DROPBOX_DIR) || !fs.existsSync(fullPath) || fs.statSync(fullPath).isDirectory()) {
        res.writeHead(404, { 'Content-Type': 'text/plain; charset=utf-8' });
        res.end('File not found');
        return;
      }
      res.writeHead(200, {
        'Content-Type': 'application/octet-stream',
        'Content-Disposition': `attachment; filename="${name.replace(/"/g, '')}"`,
      });
      fs.createReadStream(fullPath).pipe(res);
      return;
    }

    if (pathname === '/api/dropbox/upload' && req.method === 'POST') {
      const rawName = decodeURIComponent(String(req.headers['x-file-name'] || `drop-${Date.now()}.bin`));
      const safeName = sanitizeFilename(rawName);
      if (!fs.existsSync(DROPBOX_DIR)) {
        fs.mkdirSync(DROPBOX_DIR, { recursive: true });
      }
      const destPath = path.join(DROPBOX_DIR, safeName);
      const maxBytes = 50 * 1024 * 1024;
      const chunks = [];
      let total = 0;
      let aborted = false;

      await new Promise((resolve, reject) => {
        req.on('data', (chunk) => {
          total += chunk.length;
          if (total > maxBytes) {
            aborted = true;
            req.destroy();
            return reject(new Error('File exceeds 50 MB limit'));
          }
          chunks.push(chunk);
        });
        req.on('end', resolve);
        req.on('error', reject);
      });

      if (!aborted) {
        fs.writeFileSync(destPath, Buffer.concat(chunks));
        return sendJson(res, 200, {
          ok: true,
          file: safeName,
          sizeKb: Number((total / 1024).toFixed(1)),
          files: listDropboxFiles(),
        });
      }
      return;
    }

    if (pathname === '/api/tools/manifest' && req.method === 'GET') {
      const [manifest, startup] = await Promise.all([
        Promise.resolve(getStagedToolsManifest()),
        getStartupTaskStatus(),
      ]);
      return sendJson(res, 200, { ...manifest, startup });
    }

    if (pathname === '/api/tools/open' && req.method === 'POST') {
      const body = await readJsonBody(req);
      const id = String(body.id || '');
      if (id === 'install-startup') {
        const scriptPath = path.join(ROOT_DIR, '12-Install-CommandCenterStartup.ps1');
        const r = await runExec('powershell', ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', scriptPath], 12000);
        return sendJson(res, r.ok ? 200 : 500, { ok: r.ok, message: r.stdout || r.stderr || 'Startup task updated.' });
      }
      if (id === 'tools-folder') {
        spawn('explorer.exe', [TOOLS_ROOT], { detached: true, stdio: 'ignore' }).unref();
        return sendJson(res, 200, { ok: true, message: `Opened ${TOOLS_ROOT}` });
      }
      const manifest = getStagedToolsManifest();
      const tool = manifest.tools.find((t) => t.id === id);
      if (!tool || !tool.exists) {
        return sendJson(res, 404, { ok: false, error: `Staged tool '${id}' not found. Run 11-Fetch-EnhancementTools.ps1.` });
      }
      if (id === 'duostream') {
        spawn('powershell', ['-NoProfile', '-Command', `Start-Process -FilePath '${tool.filePath}' -Verb RunAs`], {
          detached: true, stdio: 'ignore', windowsHide: true,
        }).unref();
        return sendJson(res, 200, { ok: true, message: `Launched ${tool.fileName} as Administrator (approve UAC on champc).` });
      }
      if (id === 'playnite') {
        spawn(tool.filePath, [], { detached: true, stdio: 'ignore' }).unref();
        return sendJson(res, 200, { ok: true, message: `Launched ${tool.fileName} installer on champc.` });
      }
      const openDir = tool.extractedDir && fs.existsSync(tool.extractedDir) ? tool.extractedDir : path.dirname(tool.filePath);
      spawn('explorer.exe', [openDir], { detached: true, stdio: 'ignore' }).unref();
      return sendJson(res, 200, { ok: true, message: `Opened ${openDir}` });
    }

    if (pathname === '/api/optiscaler/games' && req.method === 'GET') {
      return sendJson(res, 200, {
        stagedReady: fs.existsSync(path.join(OPTISCALER_SRC, 'OptiScaler.dll')),
        games: scanSteamGamesForOptiScaler(),
      });
    }

    if (pathname === '/api/optiscaler/apply' && req.method === 'POST') {
      const body = await readJsonBody(req);
      const result = applyOptiScalerAction(body.appId, body.action, body.proxyDll);
      return sendJson(res, result.status, result);
    }

    if (pathname === '/api/network/benchmark' && req.method === 'GET') {
      const report = await runNetworkBenchmark();
      return sendJson(res, 200, report);
    }

    if (pathname === '/api/controller/state' && req.method === 'POST') {
      const body = await readJsonBody(req);
      const slot = body.slot === 0 ? 0 : 1;
      remoteControllers[slot] = {
        mx: Math.max(-1, Math.min(1, Number(body.mx) || 0)),
        my: Math.max(-1, Math.min(1, Number(body.my) || 0)),
        primary: Boolean(body.primary),
        special: Boolean(body.special),
        updatedAt: Date.now(),
      };
      broadcastControllerState();
      return sendJson(res, 200, { ok: true });
    }

    if (pathname === '/api/controller/stream' && req.method === 'GET') {
      res.writeHead(200, {
        'Content-Type': 'text/event-stream; charset=utf-8',
        'Cache-Control': 'no-cache',
        Connection: 'keep-alive',
      });
      res.write('retry: 1000\n\n');
      controllerSseClients.add(res);
      broadcastControllerState();
      req.on('close', () => controllerSseClients.delete(res));
      return;
    }

    if (pathname === '/api/scores' && req.method === 'POST') {
      const body = await readJsonBody(req);
      const top = saveScore(body);
      return sendJson(res, 200, { ok: true, scores: top });
    }

    // --- STATIC FILE SERVING ---
    let relPath = pathname === '/' ? '/index.html' : pathname;
    if (relPath === '/game') relPath = '/game.html';
    if (relPath === '/controller') relPath = '/controller.html';
    const safePath = path.normalize(relPath).replace(/^(\.\.[/\\])+/, '');
    const filePath = path.join(PUBLIC_DIR, safePath);

    if (!filePath.startsWith(PUBLIC_DIR) || !fs.existsSync(filePath) || fs.statSync(filePath).isDirectory()) {
      res.writeHead(404, { 'Content-Type': 'text/plain; charset=utf-8' });
      res.end('Not Found');
      return;
    }

    const ext = path.extname(filePath).toLowerCase();
    res.writeHead(200, {
      'Content-Type': MIME_TYPES[ext] || 'application/octet-stream',
      'Cache-Control': 'no-cache',
    });
    fs.createReadStream(filePath).pipe(res);
  } catch (err) {
    sendJson(res, 500, { ok: false, error: err?.message || 'Internal server error' });
  }
});

server.listen(PORT, HOST, () => {
  const ips = getLanIps();
  console.log('======================================================');
  console.log('  ROG ALLY & HOST COMMAND CENTER RUNNING');
  console.log(`  Local     : http://localhost:${PORT}`);
  for (const item of ips) {
    console.log(`  LAN (${item.iface}): http://${item.ip}:${PORT}`);
  }
  console.log(`  2P Co-Op  : http://localhost:${PORT}/game`);
  console.log('======================================================');
});
