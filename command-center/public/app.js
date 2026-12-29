const state = {
  activeTab: 'command',
  joinInfo: null,
  focusIndex: 0,
  lastGamepadInputAt: 0,
};

function showToast(msg) {
  const el = document.getElementById('toast');
  el.textContent = msg;
  el.classList.add('show');
  clearTimeout(showToast._t);
  showToast._t = setTimeout(() => el.classList.remove('show'), 4200);
}

async function api(url, opts = {}) {
  const res = await fetch(url, {
    headers: { 'Content-Type': 'application/json' },
    ...opts,
  });
  return res.json();
}

function switchTab(tabId) {
  state.activeTab = tabId;
  document.querySelectorAll('.tab').forEach((btn) => {
    const active = btn.dataset.tab === tabId;
    btn.classList.toggle('active', active);
    btn.setAttribute('aria-selected', String(active));
  });
  document.querySelectorAll('.panel').forEach((panel) => {
    panel.classList.toggle('active', panel.id === `tab-${tabId}`);
  });
  state.focusIndex = 0;
}

document.querySelectorAll('.tab').forEach((btn) => {
  btn.addEventListener('click', () => switchTab(btn.dataset.tab));
});

async function loadTelemetry(refreshDuo = false) {
  try {
    const data = await api(`/api/telemetry${refreshDuo ? '?refreshDuo=1' : ''}`);
    const h = data.host;
    document.getElementById('hostMeta').textContent = `${h.hostname} · ${h.cpuCores} Threads · Port ${data.commandCenterPort}`;
    document.getElementById('cpuModel').textContent = h.cpuModel;
    document.getElementById('hostUptime').textContent = `Up ${h.uptimeHours}h`;

    const ramPct = h.ramTotalGb ? Math.round((h.ramUsedGb / h.ramTotalGb) * 100) : 0;
    document.getElementById('ramStat').textContent = `${h.ramUsedGb} / ${h.ramTotalGb} GB (${ramPct}%)`;
    document.getElementById('ramBar').style.width = `${ramPct}%`;

    const lanStr = (h.lanIps || []).map((x) => x.ip).join(', ') || 'None';
    document.getElementById('lanIpLine').textContent = `LAN: ${lanStr}`;
    document.getElementById('tsIpLine').textContent = `Tailscale: ${data.tailscale?.selfIp || 'Not connected'}`;

    if (data.gpu) {
      const g = data.gpu;
      const vramPct = g.vramTotalMb ? Math.round((g.vramUsedMb / g.vramTotalMb) * 100) : 0;
      document.getElementById('gpuName').textContent = g.name;
      document.getElementById('gpuTemp').textContent = `${g.tempC}°C`;
      document.getElementById('gpuUtil').textContent = `${g.utilizationPct}%`;
      document.getElementById('gpuUtilBar').style.width = `${g.utilizationPct}%`;
      document.getElementById('gpuVram').textContent = `${g.vramUsedMb} / ${g.vramTotalMb} MB`;
      document.getElementById('gpuVramBar').style.width = `${vramPct}%`;
      document.getElementById('gpuPower').textContent = `Power Draw: ${g.powerW ? g.powerW.toFixed(1) : '--'} W`;
    } else {
      document.getElementById('gpuName').textContent = 'NVIDIA GPU telemetry unavailable';
    }

    // Power & Services
    const p = data.power || {};
    document.getElementById('activePlanName').textContent = p.PowerPlan || 'Unknown';
    const awayBadge = document.getElementById('awayBadge');
    awayBadge.textContent = p.AwayModeActive ? 'AWAY ON' : 'NORMAL';
    awayBadge.classList.toggle('on', Boolean(p.AwayModeActive));

    const pillSun = document.getElementById('pillSunshine');
    pillSun.textContent = `Sunshine: ${p.SunshineStatus || 'Unknown'}`;
    pillSun.className = `pill ${p.SunshineStatus === 'Running' ? 'ok' : 'warn'}`;

    const pillTs = document.getElementById('pillTailscale');
    pillTs.textContent = data.tailscale?.connected ? `Tailscale: ${data.tailscale.selfIp}` : 'Tailscale: Offline';
    pillTs.className = `pill ${data.tailscale?.connected ? 'ok' : 'warn'}`;

    // Tailscale Peers
    const peerList = document.getElementById('peerList');
    const peers = data.tailscale?.peers || [];
    if (peers.length === 0) {
      peerList.innerHTML = '<div class="muted">No Tailscale peers detected.</div>';
    } else {
      peerList.innerHTML = peers.map((peer) => `
        <div class="peer-row">
          <div>
            <span class="dot ${peer.online ? 'online' : ''}"></span>
            <strong>${peer.hostName}</strong>
            <span class="muted">(${peer.os})</span>
          </div>
          <code>${peer.ip}</code>
        </div>
      `).join('');
    }

    // DuoStream checklist
    renderDuoChecklist(data.duo, lanStr.split(',')[0]?.trim(), data.tailscale?.selfIp);
  } catch (err) {
    console.error(err);
  }
}

function renderDuoChecklist(duo, lanIp, tsIp) {
  const el = document.getElementById('duoChecklist');
  if (lanIp) document.getElementById('duoLanTarget').textContent = `${lanIp}:38000`;
  if (tsIp) document.getElementById('duoTsTarget').textContent = `${tsIp}:38000`;

  if (!duo) {
    el.innerHTML = '<li><span>DuoStream readiness check unavailable</span><span class="muted">--</span></li>';
    return;
  }

  const rows = [
    ['Windows Build', `${duo.WindowsCaption} (${duo.WindowsBuild})`, true],
    [`Local Stream User (${duo.StreamUser})`, duo.StreamUserExists ? (duo.StreamUserInRdp ? 'Ready (In RDP Group)' : 'Exists (Needs RDP Group)') : 'Not Created Yet', duo.StreamUserExists && duo.StreamUserInRdp],
    ['DuoStream Installed', duo.DuoInstalled ? 'Installed' : 'Not Installed Yet', duo.DuoInstalled],
    [`Scoped Firewall (Port ${duo.DuoPort})`, duo.FirewallConfigured ? 'LAN + Tailscale Open' : 'Not Configured Yet', duo.FirewallConfigured],
    ['Virtual Display Driver', duo.HealthyVirtualDisp ? 'Healthy' : (duo.ErroredVirtualDisp?.length ? `Error: ${duo.ErroredVirtualDisp.join(', ')}` : 'Not Installed Yet'), duo.HealthyVirtualDisp],
  ];

  el.innerHTML = rows.map(([label, val, ok]) => `
    <li>
      <span>${label}</span>
      <strong style="color:${ok ? '#10b981' : '#f59e0b'}">${val}</strong>
    </li>
  `).join('');
}

async function loadPresets() {
  const data = await api('/api/ally/presets');
  const grid = document.getElementById('presetGrid');
  const entries = Object.entries(data.presets || {});
  if (!entries.length) {
    grid.innerHTML = '<div class="muted">No presets found in ally-hardware-config.json</div>';
    return;
  }
  grid.innerHTML = entries.map(([name, info]) => `
    <button class="preset-card focusable" data-preset="${name}">
      <strong>${name}</strong>
      <span>${info.description || ''}</span>
    </button>
  `).join('');

  grid.querySelectorAll('.preset-card').forEach((btn) => {
    btn.addEventListener('click', async () => {
      const preset = btn.dataset.preset;
      showToast(`Pushing '${preset}' preset to ROG Ally over SSH...`);
      const res = await api('/api/ally/preset', {
        method: 'POST',
        body: JSON.stringify({ preset }),
      });
      showToast(res.ok ? `ROG Ally preset '${preset}' applied!` : `SSH preset failed: ${res.output || res.error}`);
    });
  });
}

async function loadPartyHub() {
  const data = await api('/api/party/games');
  state.joinInfo = data.joinInfo;

  const grid = document.getElementById('featuredGames');
  grid.innerHTML = (data.featured || []).map((g) => `
    <button class="game-card focusable" data-action="${g.action}" style="border-left:4px solid ${g.accent}">
      <div style="display:flex;justify-content:space-between;align-items:center;width:100%;">
        <strong>${g.title}</strong>
        <span class="badge">${g.badge}</span>
      </div>
      <span>${g.platform} &middot; ${g.players}</span>
      <span>${g.mode}</span>
    </button>
  `).join('');

  grid.querySelectorAll('.game-card').forEach((card) => {
    card.addEventListener('click', async () => {
      const action = card.dataset.action;
      if (action === 'open-game') {
        window.location.href = '/game';
        return;
      }
      const map = {
        'launch-squirrel': 'squirrel',
        'launch-dolphin': 'dolphin',
        'launch-rmg': 'rmg',
      };
      const target = map[action];
      if (!target) return;
      const res = await api('/api/party/launch', {
        method: 'POST',
        body: JSON.stringify({ target }),
      });
      showToast(res.message || (res.ok ? 'Launched!' : 'Launch failed'));
    });
  });

  const j = data.joinInfo;
  document.getElementById('joinBox').innerHTML = `
    <div><strong>Dashboard (LAN):</strong> ${j.dashboardUrlLan}</div>
    <div><strong>Dashboard (Tailscale):</strong> ${j.dashboardUrlTailscale || 'Connect Tailscale'}</div>
    <div><strong>Wi-Fi Controller (Phone/Ally):</strong> ${j.dashboardUrlLan}/controller</div>
    <div><strong>Moonlight Main:</strong> ${j.lanIp}:${j.ports.sunshine} / ${j.tailscaleIp}:${j.ports.sunshine}</div>
    <div><strong>Moonlight Duo Split:</strong> ${j.lanIp}:${j.ports.duoStream} / ${j.tailscaleIp}:${j.ports.duoStream}</div>
    <div><strong>Dolphin NetPlay:</strong> ${j.lanIp}:${j.ports.dolphinNetplay} &middot; <strong>RMG N64:</strong> ${j.ports.rmgN64}</div>
  `;

  const roms = data.roms || [];
  document.getElementById('romCountBadge').textContent = `${roms.length} ROMs`;
  const romList = document.getElementById('romList');
  if (!roms.length) {
    romList.innerHTML = '<div class="muted">No ROM files found in C:\\Sync\\Emulation\\ROMs yet. Drop .rvz/.iso/.n64/.z64 files there and refresh.</div>';
  } else {
    romList.innerHTML = roms.map((r) => `
      <div class="rom-row">
        <strong>${r.title}</strong>
        <span class="badge">${r.platform} (${r.ext})</span>
      </div>
    `).join('');
  }
}

async function loadSunshineProfiles(refresh = false) {
  try {
    const data = await api(`/api/sunshine/apps${refresh ? '?refresh=1' : ''}`);
    const st = data.status;
    const cl = document.getElementById('phase10Checklist');
    if (st) {
      const rows = [
        ['Command Center Firewall (TCP 3090)', st.Port3090FirewallOpen ? 'OPEN (LAN + Tailscale)' : 'Closed (Run Phase 10)', st.Port3090FirewallOpen],
        ['Host Windows Game Mode', st.HostGameModeEnabled ? 'ON (Recommend OFF for NVENC)' : 'OFF (Optimal for Sunshine)', !st.HostGameModeEnabled],
        ['Playnite Fullscreen', st.PlayniteInstalled ? 'Installed' : 'Not Installed Yet', st.PlayniteInstalled],
        ['Sunshine Smart Entries', (st.HasCommandCenterApp && st.HasCoopGameApp) ? 'Added to apps.json' : 'Ready to Add', st.HasCommandCenterApp && st.HasCoopGameApp],
        ['Duplicate apps.json Entries', st.DuplicateEntriesFound > 0 ? `${st.DuplicateEntriesFound} found (auto-cleaned)` : 'Clean (0 duplicates)', st.DuplicateEntriesFound === 0],
      ];
      cl.innerHTML = rows.map(([label, val, ok]) => `
        <li>
          <span>${label}</span>
          <strong style="color:${ok ? '#10b981' : '#f59e0b'}">${val}</strong>
        </li>
      `).join('');
    }
    const apps = data.apps || [];
    document.getElementById('sunshineCountBadge').textContent = `${apps.length} Apps`;
    const list = document.getElementById('sunshineAppsList');
    if (!apps.length) {
      list.innerHTML = '<div class="muted">No Sunshine apps found.</div>';
    } else {
      list.innerHTML = apps.map((a) => `
        <div class="rom-row">
          <strong>${a.name}</strong>
          <span class="badge">${a.source}</span>
        </div>
      `).join('');
    }
  } catch (err) {
    console.error(err);
  }
}

async function loadStagedTools() {
  try {
    const data = await api('/api/tools/manifest');
    const stBadge = document.getElementById('startupBadge');
    if (stBadge && data.startup) {
      stBadge.textContent = data.startup.TaskInstalled ? `Auto-Start: ${data.startup.TaskState}` : 'Auto-Start: Not Installed';
      stBadge.classList.toggle('on', Boolean(data.startup.TaskInstalled));
    }
    const list = document.getElementById('stagedToolsList');
    const tools = data.tools || [];
    if (!tools.length) {
      list.innerHTML = '<div class="muted">No staged tools found. Run 11-Fetch-EnhancementTools.ps1.</div>';
      return;
    }
    list.innerHTML = tools.map((t) => `
      <div class="peer-row">
        <div>
          <strong>${t.name}</strong> <span class="badge">${t.version}</span>
          <div class="muted">${t.fileName} (${t.sizeMb} MB)</div>
        </div>
        <button class="btn btn-sm btn-ghost focusable tool-open-btn" data-id="${t.id}">
          ${t.id === 'duostream' || t.id === 'playnite' ? 'Launch' : 'Open Folder'}
        </button>
      </div>
    `).join('');

    list.querySelectorAll('.tool-open-btn').forEach((btn) => {
      btn.addEventListener('click', async () => {
        const res = await api('/api/tools/open', {
          method: 'POST',
          body: JSON.stringify({ id: btn.dataset.id }),
        });
        showToast(res.message || res.error || 'Done');
      });
    });
  } catch (err) {
    console.error(err);
  }
}

async function loadOptiScalerGames() {
  try {
    const data = await api('/api/optiscaler/games');
    const list = document.getElementById('optiGamesList');
    const games = data.games || [];
    if (!games.length) {
      list.innerHTML = '<div class="muted">No Steam games detected.</div>';
      return;
    }
    list.innerHTML = games.map((g) => {
      let badgeHtml = '';
      let btnHtml = '';
      if (g.antiCheatBlocked) {
        badgeHtml = `<span class="badge" style="color:#ef4444;border-color:#ef4444;">BLOCKED (${g.antiCheatReason})</span>`;
        btnHtml = `<span class="muted">Protected</span>`;
      } else if (g.optiInstalled) {
        badgeHtml = `<span class="badge on">OPTISCALER ACTIVE</span>`;
        btnHtml = `<button class="btn btn-sm btn-ghost focusable opti-btn" data-appid="${g.appId}" data-action="uninstall">Revert</button>`;
      } else {
        badgeHtml = `<span class="badge">${g.upscalerReady ? 'Upscaler Ready' : 'Single-Player'}</span>`;
        btnHtml = `<button class="btn btn-sm btn-primary focusable opti-btn" data-appid="${g.appId}" data-action="install">Inject (dxgi.dll)</button>`;
      }
      return `
        <div class="rom-row">
          <div>
            <strong>${g.name}</strong> ${badgeHtml}
            <div class="muted" style="font-size:0.78rem;">${g.binaryDir}</div>
          </div>
          <div>${btnHtml}</div>
        </div>
      `;
    }).join('');

    list.querySelectorAll('.opti-btn').forEach((btn) => {
      btn.addEventListener('click', async () => {
        const appId = btn.dataset.appid;
        const action = btn.dataset.action;
        showToast(`${action === 'install' ? 'Injecting' : 'Reverting'} OptiScaler...`);
        const res = await api('/api/optiscaler/apply', {
          method: 'POST',
          body: JSON.stringify({ appId, action, proxyDll: 'dxgi.dll' }),
        });
        showToast(res.message || res.error || 'Done');
        loadOptiScalerGames();
      });
    });
  } catch (err) {
    console.error(err);
  }
}

async function runNetBenchmark() {
  const box = document.getElementById('netBenchBox');
  box.innerHTML = '<div class="muted">Pinging home gateway &amp; Tailscale devices...</div>';
  try {
    const r = await api('/api/network/benchmark');
    const probesHtml = (r.probes || []).map((p) => `
      <div>
        <strong>${p.label}</strong> (${p.ip}):
        ${p.reachable ? `<span style="color:#10b981">${p.avgMs} ms avg · ${p.jitterMs} ms jitter · ${p.lossPct}% loss</span>` : `<span style="color:#f59e0b">Offline / Unreachable</span>`}
      </div>
    `).join('');
    box.innerHTML = `
      <div><strong>Encoder:</strong> ${r.gpuName} (${r.recommendedCodec})</div>
      <div><strong>LAN Moonlight Target:</strong> ${r.lanProfile}</div>
      <div><strong>Tailscale Away Target:</strong> ${r.tailscaleProfile}</div>
      <hr style="border:0;border-top:1px solid #243247;margin:8px 0;">
      ${probesHtml}
    `;
  } catch (err) {
    box.innerHTML = `<div class="muted">Benchmark error: ${err.message}</div>`;
  }
}

async function loadScores() {
  const data = await api('/api/scores');
  const list = document.getElementById('scoreList');
  const scores = data.scores || [];
  if (!scores.length) {
    list.innerHTML = '<div class="muted">No high scores yet. Play Acorn &amp; Chaos!</div>';
    return;
  }
  list.innerHTML = scores.map((s, i) => `
    <div class="score-row">
      <div><strong>#${i + 1} ${s.players}</strong> <span class="muted">· Wave ${s.wave} (${s.mode})</span></div>
      <strong style="color:#f59e0b">${Number(s.score).toLocaleString()}</strong>
    </div>
  `).join('');
}

async function loadHostFiveStar(refresh = false) {
  try {
    const data = await api(`/api/fivestar/status${refresh ? '?refresh=1' : ''}`);
    const host = data.host;
    if (!host) return;
    const badge = document.getElementById('hostStarBadge');
    badge.textContent = `${host.starRating} / 5.0 ★ (${host.passedCount}/${host.totalCount})`;
    badge.classList.toggle('on', host.starRating >= 4.5);

    const list = document.getElementById('hostFiveStarList');
    list.innerHTML = (host.checks || []).map((c) => `
      <li>
        <span>${c.label}</span>
        <strong style="color:${c.passed ? '#10b981' : '#f59e0b'}">${c.detail}</strong>
      </li>
    `).join('');
  } catch (err) {
    console.error(err);
  }
}

async function auditAllyFiveStar() {
  const list = document.getElementById('allyFiveStarList');
  const badge = document.getElementById('allyStarBadge');
  badge.textContent = 'Auditing...';
  showToast('Connecting to ROG Ally (Chamasus) over LAN SSH...');
  try {
    const data = await api('/api/fivestar/audit-ally', { method: 'POST', body: JSON.stringify({}) });
    if (!data.ok || !data.ally) {
      badge.textContent = data.offline ? 'Ally Offline' : 'Error';
      list.innerHTML = `<li><span>${data.error || 'Could not reach ROG Ally'}</span><strong style="color:#f59e0b">Check Wi-Fi / Power</strong></li>`;
      showToast(data.error || 'ROG Ally unreachable over SSH');
      return;
    }
    const a = data.ally;
    badge.textContent = `${a.StarRating} / 5.0 ★ (${a.PassedCount}/${a.TotalCount})`;
    badge.classList.toggle('on', a.StarRating >= 4.5);
    list.innerHTML = (a.Checks || []).map((c) => `
      <li>
        <span>${c.Label}</span>
        <strong style="color:${c.Passed ? '#10b981' : '#f59e0b'}">${c.Detail}</strong>
      </li>
    `).join('');
    showToast(`ROG Ally 5-Star Audit: ${a.StarRating} / 5.0 ★`);
  } catch (err) {
    badge.textContent = 'Error';
    showToast('Ally audit failed');
  }
}

function renderMemoryPanel(prefix, data) {
  if (!data || !data.Memory) return;
  const m = data.Memory;
  const badge = document.getElementById(`${prefix}MemBadge`);
  badge.textContent = `${data.Pressure || 'OK'} · ${m.FreeGb} GB Free`;
  badge.classList.toggle('on', data.Pressure === 'Healthy');

  const statEl = document.getElementById(prefix === 'ally' ? 'allyRamStat' : 'hostMemStat');
  const barEl = document.getElementById(prefix === 'ally' ? 'allyRamBar' : 'hostMemBar');
  statEl.textContent = `${m.UsedGb} / ${m.TotalGb} GB (${m.UsedPct}%)`;
  barEl.style.width = `${Math.min(100, Math.round(m.UsedPct || 0))}%`;

  const standbyEl = document.getElementById(`${prefix}StandbyLine`);
  standbyEl.textContent = m.StandbyMb != null
    ? `Standby Cache: ${m.StandbyMb} MB · Free: ${m.FreeGb} GB`
    : `Free RAM: ${m.FreeGb} GB`;

  const checksEl = document.getElementById(`${prefix}MemChecks`);
  checksEl.innerHTML = (data.Checks || []).map((c) => `
    <li>
      <span>${c.Label}</span>
      <strong style="color:${c.Passed ? '#10b981' : '#f59e0b'}">${c.Detail}</strong>
    </li>
  `).join('');

  const procsEl = document.getElementById(`${prefix}TopProcs`);
  const procs = (m.TopProcesses || []).slice(0, 5);
  procsEl.innerHTML = procs.map((p) => `
    <div class="rom-row">
      <strong>${p.Name} <span class="muted">(${p.Count})</span></strong>
      <span class="badge">${p.Mb} MB</span>
    </div>
  `).join('');
}

async function loadHostMemory(refresh = false) {
  try {
    const data = await api(`/api/memory/status${refresh ? '?refresh=1' : ''}`);
    if (data.ok && data.host) {
      renderMemoryPanel('host', data.host);
    }
  } catch (err) {
    console.error(err);
  }
}

async function auditAllyMemory() {
  const badge = document.getElementById('allyMemBadge');
  const checksEl = document.getElementById('allyMemChecks');
  badge.textContent = 'Auditing...';
  showToast('Checking ROG Ally memory over LAN SSH...');
  try {
    const data = await api('/api/memory/audit-ally', { method: 'POST', body: JSON.stringify({}) });
    if (!data.ok || !data.ally) {
      badge.textContent = data.offline ? 'Ally Offline' : 'Error';
      checksEl.innerHTML = `<li><span>${data.error || 'Could not reach ROG Ally'}</span><strong style="color:#f59e0b">Check Wi-Fi / Power</strong></li>`;
      showToast(data.error || 'ROG Ally unreachable over SSH');
      return;
    }
    renderMemoryPanel('ally', data.ally);
    showToast(`ROG Ally RAM: ${data.ally.Memory.UsedGb}/${data.ally.Memory.TotalGb} GB (${data.ally.Pressure})`);
  } catch (err) {
    badge.textContent = 'Error';
    showToast('Ally memory audit failed');
  }
}

// Button handlers
document.getElementById('btnAwayToggle').addEventListener('click', async () => {
  const res = await api('/api/away-mode', { method: 'POST', body: JSON.stringify({ mode: 'Toggle' }) });
  showToast(res.message || 'Toggled Away Mode');
  setTimeout(() => loadTelemetry(), 4000);
});

document.getElementById('btnAwayLock').addEventListener('click', async () => {
  const res = await api('/api/away-mode', { method: 'POST', body: JSON.stringify({ mode: 'Enable', lockNow: true }) });
  showToast(res.message || 'Enabling Away Mode & locking workstation');
});

document.getElementById('btnLudusavi').addEventListener('click', async () => {
  showToast('Running Ludusavi save backup to C:\\Sync\\GameSaves...');
  const res = await api('/api/sync/ludusavi', { method: 'POST' });
  showToast(res.message || 'Done');
});

document.getElementById('btnRunDuoSetup').addEventListener('click', async () => {
  const res = await api('/api/party/launch', { method: 'POST', body: JSON.stringify({ target: 'duo-setup' }) });
  showToast(res.message || 'Launched Phase 9 setup');
});

document.getElementById('btnRefreshDuo').addEventListener('click', () => {
  showToast('Refreshing DuoStream & Virtual Display status...');
  loadTelemetry(true);
});

document.getElementById('btnRunPhase10').addEventListener('click', async () => {
  const res = await api('/api/party/launch', { method: 'POST', body: JSON.stringify({ target: 'phase10-setup' }) });
  showToast(res.message || 'Launched Phase 10 setup');
});

document.getElementById('btnRunPhase10Playnite').addEventListener('click', async () => {
  const res = await api('/api/party/launch', { method: 'POST', body: JSON.stringify({ target: 'phase10-playnite' }) });
  showToast(res.message || 'Launched Phase 10 + Playnite install');
});

document.getElementById('btnRefreshSunshine').addEventListener('click', () => {
  showToast('Refreshing Sunshine Smart Profiles status...');
  loadSunshineProfiles(true);
});

document.getElementById('btnCopyLan').addEventListener('click', () => {
  if (state.joinInfo?.dashboardUrlLan) {
    navigator.clipboard?.writeText(state.joinInfo.dashboardUrlLan);
    showToast(`Copied ${state.joinInfo.dashboardUrlLan}`);
  }
});

document.getElementById('btnCopyTs').addEventListener('click', () => {
  if (state.joinInfo?.dashboardUrlTailscale) {
    navigator.clipboard?.writeText(state.joinInfo.dashboardUrlTailscale);
    showToast(`Copied ${state.joinInfo.dashboardUrlTailscale}`);
  } else {
    showToast('Tailscale IP not connected.');
  }
});

document.getElementById('btnAuditAllyFiveStar').addEventListener('click', () => {
  auditAllyFiveStar();
});

document.getElementById('btnApplyAllyFiveStar').addEventListener('click', async () => {
  showToast('Pushing Phase 11 5-Star Polish to ROG Ally over SSH...');
  const res = await api('/api/fivestar/apply-ally', { method: 'POST', body: JSON.stringify({}) });
  showToast(res.ok ? 'Phase 11 5-Star Polish applied on ROG Ally!' : `Apply failed: ${res.output || res.error}`);
  if (res.ok) setTimeout(() => auditAllyFiveStar(), 1500);
});

document.getElementById('btnSnapshotHostConfigs').addEventListener('click', async () => {
  showToast('Snapshotting Host configs to C:\\Sync\\Ally-Backup...');
  const res = await api('/api/fivestar/backup-host', { method: 'POST' });
  showToast(res.message || (res.ok ? 'Snapshot saved!' : 'Snapshot failed'));
  if (res.ok) loadHostFiveStar(true);
});

document.getElementById('btnPolishHost').addEventListener('click', async () => {
  const res = await api('/api/fivestar/polish-host', { method: 'POST' });
  showToast(res.message || 'Launched Host Phase 11 Polish');
  setTimeout(() => loadHostFiveStar(true), 4500);
});

document.getElementById('btnRefreshFiveStar').addEventListener('click', () => {
  showToast('Refreshing Host 5-Star readiness...');
  loadHostFiveStar(true);
});

document.getElementById('btnAuditAllyMem').addEventListener('click', () => {
  auditAllyMemory();
});

document.getElementById('btnTrimAllyMem').addEventListener('click', async () => {
  showToast('Trimming idle RAM & Standby cache on ROG Ally...');
  const res = await api('/api/memory/trim-ally', { method: 'POST', body: JSON.stringify({ aggressive: false }) });
  if (res.ok && res.result) {
    showToast(`Ally RAM regulated: reclaimed ${res.result.ReclaimedMb} MB (${res.result.FreeGb} GB free)`);
    setTimeout(() => auditAllyMemory(), 800);
  } else {
    showToast(res.error || 'Ally RAM trim failed');
  }
});

document.getElementById('btnDeepTrimAllyMem').addEventListener('click', async () => {
  showToast('Running Deep RAM Trim on ROG Ally (protecting games/Xbox/AMD)...');
  const res = await api('/api/memory/trim-ally', { method: 'POST', body: JSON.stringify({ aggressive: true }) });
  if (res.ok && res.result) {
    showToast(`Ally Deep Trim: reclaimed ${res.result.ReclaimedMb} MB (${res.result.FreeGb} GB free)`);
    setTimeout(() => auditAllyMemory(), 800);
  } else {
    showToast(res.error || 'Ally Deep Trim failed');
  }
});

document.getElementById('btnInstallAllyMem').addEventListener('click', async () => {
  showToast('Installing Phase 12 Auto Memory Regulator on ROG Ally...');
  const res = await api('/api/memory/install-ally', { method: 'POST', body: JSON.stringify({}) });
  showToast(res.ok ? 'Phase 12 Auto Memory Regulator installed on ROG Ally!' : `Install failed: ${res.output || res.error}`);
  if (res.ok) setTimeout(() => auditAllyMemory(), 1200);
});

document.getElementById('btnTrimHostMem').addEventListener('click', async () => {
  showToast('Trimming idle working sets on champc...');
  const res = await api('/api/memory/trim-host', { method: 'POST', body: JSON.stringify({ aggressive: false }) });
  if (res.ok && res.result) {
    showToast(`Host RAM regulated: reclaimed ${res.result.ReclaimedMb} MB (${res.result.FreeGb} GB free)`);
    loadHostMemory(true);
    loadTelemetry(false);
  } else {
    showToast(res.error || 'Host RAM trim failed');
  }
});

document.getElementById('btnRefreshHostMem').addEventListener('click', () => {
  showToast('Refreshing Host memory status...');
  loadHostMemory(true);
});

async function loadAllyLiveTelemetry(refresh = false) {
  const badge = document.getElementById('allyLiveBadge');
  const gameEl = document.getElementById('allyActiveGame');
  const batStat = document.getElementById('allyBatStat');
  const batBar = document.getElementById('allyBatBar');
  const ssdStat = document.getElementById('allySsdStat');
  const ssdBar = document.getElementById('allySsdBar');
  const metaEl = document.getElementById('allyMetaLine');
  if (!badge) return;

  try {
    const data = await api(`/api/ally/telemetry${refresh ? '?refresh=1' : ''}`);
    const a = data.ally;
    if (!a || !a.online) {
      badge.textContent = 'Standby';
      badge.classList.remove('on');
      gameEl.textContent = a?.error || 'ROG Ally asleep or off LAN';
      batStat.textContent = '--%';
      batBar.style.width = '0%';
      ssdStat.textContent = '-- / -- GB';
      ssdBar.style.width = '0%';
      metaEl.textContent = 'Wake Chamasus on Wi-Fi to view live battery & storage.';
      return;
    }
    if (a.needsPhase13) {
      badge.textContent = 'Online (Setup)';
      badge.classList.add('on');
      gameEl.textContent = 'Click "Sync Smart Stream + Auto-TDP" to activate live probe.';
      return;
    }
    badge.textContent = a.isCharging ? 'AC / Charging' : 'On Battery';
    badge.classList.add('on');
    gameEl.textContent = a.activeGame || 'Idle / Desktop';

    const bat = a.batteryPct ?? 0;
    batStat.textContent = `${bat}% (${a.powerSource || ''})`;
    batBar.style.width = `${Math.max(0, Math.min(100, bat))}%`;

    const usedSsd = Math.max(0, (a.totalSsdGb || 0) - (a.freeSsdGb || 0));
    const ssdUsedPct = a.totalSsdGb ? Math.round((usedSsd / a.totalSsdGb) * 100) : 0;
    ssdStat.textContent = `${a.freeSsdGb} GB free / ${a.totalSsdGb} GB`;
    ssdBar.style.width = `${Math.max(0, Math.min(100, ssdUsedPct))}%`;

    metaEl.textContent = `Preset: ${a.activePreset || 'Default'} · RAM: ${a.ramUsedGb}/${a.ramTotalGb} GB · CPU: ${a.cpuLoadPct}% · Sync: ${a.syncthingRunning ? 'Active' : 'Idle'}`;
  } catch (err) {
    console.error(err);
  }
}

async function loadDropboxFiles() {
  const list = document.getElementById('dropboxList');
  const badge = document.getElementById('dropboxCountBadge');
  if (!list) return;
  try {
    const data = await api('/api/dropbox/files');
    const files = data.files || [];
    badge.textContent = `${files.length} Files`;
    if (!files.length) {
      list.innerHTML = '<div class="muted">No files in C:\\Sync\\DropBox-TriDevice yet. Upload or drop a file above!</div>';
      return;
    }
    list.innerHTML = files.map((f) => `
      <div class="rom-row">
        <div>
          <strong>${f.name}</strong>
          <span class="muted"> · ${f.sizeKb} KB</span>
        </div>
        <a class="btn btn-sm btn-ghost focusable" href="/api/dropbox/download?name=${encodeURIComponent(f.name)}">Download</a>
      </div>
    `).join('');
  } catch (err) {
    console.error(err);
  }
}

async function uploadDropboxFiles(fileList) {
  if (!fileList || !fileList.length) return;
  for (const file of Array.from(fileList)) {
    showToast(`Uploading ${file.name} to Tri-Device Sync...`);
    try {
      const res = await fetch('/api/dropbox/upload', {
        method: 'POST',
        headers: {
          'Content-Type': 'application/octet-stream',
          'X-File-Name': encodeURIComponent(file.name),
        },
        body: file,
      });
      const json = await res.json();
      if (json.ok) {
        showToast(`Synced ${json.file} (${json.sizeKb} KB) to C:\\Sync\\DropBox-TriDevice!`);
      } else {
        showToast(`Upload failed: ${json.error || 'Error'}`);
      }
    } catch (err) {
      showToast(`Upload failed: ${err.message}`);
    }
  }
  loadDropboxFiles();
}

document.getElementById('btnRefreshAllyLive')?.addEventListener('click', () => {
  showToast('Polling ROG Ally live telemetry over LAN SSH...');
  loadAllyLiveTelemetry(true);
});

document.getElementById('btnDeployPhase13')?.addEventListener('click', async () => {
  showToast('Deploying Phase 13 Smart WoL Streamer, Per-Game Auto-TDP & Live Telemetry to ROG Ally...');
  const res = await api('/api/phase13/deploy-ally', { method: 'POST', body: JSON.stringify({}) });
  showToast(res.ok ? 'Phase 13 deployed to ROG Ally!' : `Deploy failed: ${res.output || res.error}`);
  if (res.ok) setTimeout(() => loadAllyLiveTelemetry(true), 1200);
});

document.getElementById('btnRefreshDropbox')?.addEventListener('click', () => {
  loadDropboxFiles();
});

document.getElementById('btnOpenToolsFolder')?.addEventListener('click', async () => {
  const res = await api('/api/tools/open', { method: 'POST', body: JSON.stringify({ id: 'tools-folder' }) });
  showToast(res.message || 'Opened C:\\Tools');
});

document.getElementById('btnInstallStartup')?.addEventListener('click', async () => {
  showToast('Installing Windows Logon Auto-Start Task...');
  const res = await api('/api/tools/open', { method: 'POST', body: JSON.stringify({ id: 'install-startup' }) });
  showToast(res.message || res.error || 'Updated startup task');
  loadStagedTools();
});

document.getElementById('btnRunNetBench')?.addEventListener('click', runNetBenchmark);
document.getElementById('btnRefreshOpti')?.addEventListener('click', () => {
  showToast('Rescanning Steam libraries...');
  loadOptiScalerGames();
});

const dropInput = document.getElementById('dropboxInput');
const dropZone = document.getElementById('dropZone');
document.getElementById('btnDropboxPick')?.addEventListener('click', () => dropInput?.click());
dropInput?.addEventListener('change', (e) => {
  uploadDropboxFiles(e.target.files);
  e.target.value = '';
});
if (dropZone) {
  dropZone.addEventListener('dragover', (e) => {
    e.preventDefault();
    dropZone.classList.add('dragover');
  });
  dropZone.addEventListener('dragleave', () => dropZone.classList.remove('dragover'));
  dropZone.addEventListener('drop', (e) => {
    e.preventDefault();
    dropZone.classList.remove('dragover');
    uploadDropboxFiles(e.dataTransfer.files);
  });
}

// Web Gamepad API Navigation (ROG Ally / Xbox Controllers)
const TAB_ORDER = ['command', 'party', 'duo', 'fivestar', 'tools', 'coop'];

function getVisibleFocusables() {
  const panel = document.querySelector('.panel.active');
  if (!panel) return [];
  return Array.from(panel.querySelectorAll('.focusable'));
}

function pollGamepad() {
  const pads = navigator.getGamepads ? Array.from(navigator.getGamepads()).filter(Boolean) : [];
  const pill = document.getElementById('pillGamepad');
  if (pads.length > 0) {
    pill.textContent = `Gamepad: ${pads.length} Connected`;
    pill.className = 'pill ok';
  } else {
    pill.textContent = 'Gamepad: Standby';
    pill.className = 'pill';
  }

  const now = performance.now();
  if (pads.length > 0 && now - state.lastGamepadInputAt > 190) {
    const gp = pads[0];
    const lb = gp.buttons[4]?.pressed;
    const rb = gp.buttons[5]?.pressed;
    const aBtn = gp.buttons[0]?.pressed;
    const up = gp.buttons[12]?.pressed || gp.axes[1] < -0.6;
    const down = gp.buttons[13]?.pressed || gp.axes[1] > 0.6;
    const left = gp.buttons[14]?.pressed || gp.axes[0] < -0.6;
    const right = gp.buttons[15]?.pressed || gp.axes[0] > 0.6;

    if (lb || rb) {
      const idx = TAB_ORDER.indexOf(state.activeTab);
      const next = (idx + (rb ? 1 : -1) + TAB_ORDER.length) % TAB_ORDER.length;
      switchTab(TAB_ORDER[next]);
      state.lastGamepadInputAt = now;
    } else if (up || down || left || right) {
      const items = getVisibleFocusables();
      if (items.length > 0) {
        items.forEach((el) => el.classList.remove('gp-focus'));
        const delta = (down || right) ? 1 : -1;
        state.focusIndex = (state.focusIndex + delta + items.length) % items.length;
        const target = items[state.focusIndex];
        target.classList.add('gp-focus');
        target.scrollIntoView({ behavior: 'smooth', block: 'nearest' });
        state.lastGamepadInputAt = now;
      }
    } else if (aBtn) {
      const items = getVisibleFocusables();
      const target = items[state.focusIndex];
      if (target) {
        target.click();
        state.lastGamepadInputAt = now + 120;
      }
    }
  }
  requestAnimationFrame(pollGamepad);
}

// Boot
loadTelemetry();
loadAllyLiveTelemetry();
loadDropboxFiles();
loadPresets();
loadPartyHub();
loadSunshineProfiles();
loadHostFiveStar();
loadHostMemory();
loadStagedTools();
loadOptiScalerGames();
loadScores();
setInterval(() => loadTelemetry(false), 5000);
setInterval(() => loadAllyLiveTelemetry(false), 20000);
requestAnimationFrame(pollGamepad);
