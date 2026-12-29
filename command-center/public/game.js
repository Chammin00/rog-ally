const canvas = document.getElementById('gameCanvas');
const ctx = canvas.getContext('2d');

let W = window.innerWidth;
let H = window.innerHeight;
function resize() {
  const dpr = Math.min(window.devicePixelRatio || 1, 2);
  W = window.innerWidth;
  H = window.innerHeight;
  canvas.width = Math.floor(W * dpr);
  canvas.height = Math.floor(H * dpr);
  ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
}
window.addEventListener('resize', resize);
resize();

// --- Retro Web Audio Synthesizer ---
let audioCtx = null;
function playSfx(type) {
  try {
    if (!audioCtx) audioCtx = new (window.AudioContext || window.webkitAudioContext)();
    if (audioCtx.state === 'suspended') audioCtx.resume();
    const now = audioCtx.currentTime;
    const osc = audioCtx.createOscillator();
    const gain = audioCtx.createGain();
    osc.connect(gain);
    gain.connect(audioCtx.destination);

    if (type === 'shoot') {
      osc.type = 'square';
      osc.frequency.setValueAtTime(520, now);
      osc.frequency.exponentialRampToValueAtTime(160, now + 0.08);
      gain.gain.setValueAtTime(0.08, now);
      gain.gain.exponentialRampToValueAtTime(0.001, now + 0.08);
      osc.start(now);
      osc.stop(now + 0.08);
    } else if (type === 'spin') {
      osc.type = 'sawtooth';
      osc.frequency.setValueAtTime(220, now);
      osc.frequency.exponentialRampToValueAtTime(760, now + 0.14);
      gain.gain.setValueAtTime(0.09, now);
      gain.gain.exponentialRampToValueAtTime(0.001, now + 0.15);
      osc.start(now);
      osc.stop(now + 0.15);
    } else if (type === 'hit') {
      osc.type = 'triangle';
      osc.frequency.setValueAtTime(190, now);
      osc.frequency.exponentialRampToValueAtTime(60, now + 0.1);
      gain.gain.setValueAtTime(0.11, now);
      gain.gain.exponentialRampToValueAtTime(0.001, now + 0.1);
      osc.start(now);
      osc.stop(now + 0.1);
    } else if (type === 'acorn') {
      osc.type = 'sine';
      osc.frequency.setValueAtTime(660, now);
      osc.frequency.setValueAtTime(990, now + 0.05);
      gain.gain.setValueAtTime(0.09, now);
      gain.gain.exponentialRampToValueAtTime(0.001, now + 0.14);
      osc.start(now);
      osc.stop(now + 0.14);
    } else if (type === 'boom') {
      osc.type = 'sawtooth';
      osc.frequency.setValueAtTime(140, now);
      osc.frequency.exponentialRampToValueAtTime(32, now + 0.25);
      gain.gain.setValueAtTime(0.14, now);
      gain.gain.exponentialRampToValueAtTime(0.001, now + 0.25);
      osc.start(now);
      osc.stop(now + 0.25);
    }
  } catch {
    // ignore audio block
  }
}

// --- Input State (Keyboard + Gamepad + Wireless Wi-Fi /controller SSE) ---
const keys = new Set();
const wifiPads = { 0: null, 1: null };
try {
  const es = new EventSource('/api/controller/stream');
  es.onmessage = (ev) => {
    try {
      const data = JSON.parse(ev.data);
      wifiPads[0] = data['0'] || null;
      wifiPads[1] = data['1'] || null;
    } catch {
      // ignore malformed frame
    }
  };
} catch {
  // ignore if offline
}
window.addEventListener('keydown', (e) => {
  keys.add(e.code);
  if (['Space', 'ArrowUp', 'ArrowDown', 'ArrowLeft', 'ArrowRight'].includes(e.code)) {
    e.preventDefault();
  }
});
window.addEventListener('keyup', (e) => keys.delete(e.code));

function readPlayerInput(idx) {
  const pads = navigator.getGamepads ? Array.from(navigator.getGamepads()).filter(Boolean) : [];
  const gp = pads[idx];
  let mx = 0;
  let my = 0;
  let ax = 0;
  let ay = 0;
  let primary = false;
  let special = false;

  if (gp) {
    if (Math.abs(gp.axes[0]) > 0.18) mx = gp.axes[0];
    if (Math.abs(gp.axes[1]) > 0.18) my = gp.axes[1];
    if (gp.axes.length >= 4 && (Math.abs(gp.axes[2]) > 0.25 || Math.abs(gp.axes[3]) > 0.25)) {
      ax = gp.axes[2];
      ay = gp.axes[3];
    }
    primary = Boolean(gp.buttons[0]?.pressed || gp.buttons[7]?.pressed || gp.buttons[5]?.pressed);
    special = Boolean(gp.buttons[1]?.pressed || gp.buttons[4]?.pressed || gp.buttons[6]?.pressed);
  }

  const wp = wifiPads[idx];
  if (wp) {
    if (Math.abs(wp.mx) > 0.12) mx = wp.mx;
    if (Math.abs(wp.my) > 0.12) my = wp.my;
    if (wp.primary) primary = true;
    if (wp.special) special = true;
  }

  if (idx === 0) {
    if (keys.has('KeyA')) mx -= 1;
    if (keys.has('KeyD')) mx += 1;
    if (keys.has('KeyW')) my -= 1;
    if (keys.has('KeyS')) my += 1;
    if (keys.has('Space')) primary = true;
    if (keys.has('ShiftLeft')) special = true;
  } else {
    if (keys.has('ArrowLeft')) mx -= 1;
    if (keys.has('ArrowRight')) mx += 1;
    if (keys.has('ArrowUp')) my -= 1;
    if (keys.has('ArrowDown')) my += 1;
    if (keys.has('Enter') || keys.has('Numpad0')) primary = true;
    if (keys.has('ShiftRight') || keys.has('ControlRight')) special = true;
  }

  const len = Math.hypot(mx, my);
  if (len > 1) {
    mx /= len;
    my /= len;
  }
  return { mx, my, ax, ay, primary, special };
}

// --- Game State ---
const game = {
  running: false,
  coop: true,
  score: 0,
  combo: 1,
  comboTimer: 0,
  wave: 1,
  waveTimer: 0,
  enemiesToSpawn: 0,
  spawnCooldown: 0,
  shake: 0,
  players: [],
  bullets: [],
  enemies: [],
  pickups: [],
  particles: [],
};

function makePlayer(idx) {
  return {
    idx,
    x: W * (idx === 0 ? 0.42 : 0.58),
    y: H * 0.55,
    vx: 0,
    vy: 0,
    aimX: idx === 0 ? 1 : -1,
    aimY: 0,
    radius: 18,
    hp: 100,
    maxHp: 100,
    downed: false,
    fireCd: 0,
    specialCd: 0,
    spinTimer: 0,
    tripleTimer: 0,
    invuln: 0,
    color: idx === 0 ? '#f59e0b' : '#00d4ff',
  };
}

function spawnParticles(x, y, color, count = 10, speed = 220) {
  for (let i = 0; i < count; i++) {
    const a = Math.random() * Math.PI * 2;
    const s = (0.3 + Math.random() * 0.7) * speed;
    game.particles.push({
      x, y,
      vx: Math.cos(a) * s,
      vy: Math.sin(a) * s,
      life: 0.25 + Math.random() * 0.3,
      maxLife: 0.55,
      size: 2.5 + Math.random() * 4,
      color,
    });
  }
}

function startWave(waveNum) {
  game.wave = waveNum;
  const isBoss = waveNum % 3 === 0;
  game.enemiesToSpawn = isBoss ? 4 + waveNum * 2 : 7 + waveNum * 3;
  game.spawnCooldown = 0.4;
  if (isBoss) {
    spawnEnemy(true);
  }
}

function spawnEnemy(boss = false) {
  const edge = Math.floor(Math.random() * 4);
  let x = 0;
  let y = 0;
  if (edge === 0) { x = Math.random() * W; y = -30; }
  else if (edge === 1) { x = W + 30; y = Math.random() * H; }
  else if (edge === 2) { x = Math.random() * W; y = H + 30; }
  else { x = -30; y = Math.random() * H; }

  const speedBase = boss ? 88 : 115 + Math.min(130, game.wave * 11);
  game.enemies.push({
    x, y, vx: 0, vy: 0,
    radius: boss ? 34 : 16 + (Math.random() > 0.75 ? 6 : 0),
    hp: boss ? 220 + game.wave * 40 : 28 + game.wave * 6,
    maxHp: boss ? 220 + game.wave * 40 : 28 + game.wave * 6,
    speed: speedBase,
    boss,
    shootCd: boss ? 1.4 : 99,
    color: boss ? '#ef4444' : '#f43f5e',
  });
}

function startGame(isCoop) {
  game.running = true;
  game.coop = isCoop;
  game.score = 0;
  game.combo = 1;
  game.comboTimer = 0;
  game.shake = 0;
  game.bullets = [];
  game.enemies = [];
  game.pickups = [];
  game.particles = [];
  game.players = isCoop ? [makePlayer(0), makePlayer(1)] : [makePlayer(0)];

  document.getElementById('startOverlay').classList.add('hidden');
  document.getElementById('gameOverOverlay').classList.add('hidden');
  startWave(1);
}

function triggerGameOver() {
  game.running = false;
  document.getElementById('finalStats').textContent =
    `Final Score: ${Math.floor(game.score).toLocaleString()} · Reached Wave ${game.wave} (${game.coop ? '2P Co-Op' : '1P Solo'})`;
  document.getElementById('gameOverOverlay').classList.remove('hidden');
}

function update(dt) {
  if (!game.running) return;

  if (game.shake > 0) game.shake = Math.max(0, game.shake - dt * 28);
  if (game.comboTimer > 0) {
    game.comboTimer -= dt;
    if (game.comboTimer <= 0) game.combo = 1;
  }

  // Spawn enemies
  if (game.enemiesToSpawn > 0) {
    game.spawnCooldown -= dt;
    if (game.spawnCooldown <= 0) {
      spawnEnemy(false);
      game.enemiesToSpawn--;
      game.spawnCooldown = Math.max(0.28, 1.05 - game.wave * 0.06);
    }
  } else if (game.enemies.length === 0) {
    // Next wave bonus
    game.score += 250 * game.wave;
    startWave(game.wave + 1);
  }

  // Update Players
  for (const p of game.players) {
    if (p.invuln > 0) p.invuln -= dt;
    if (p.fireCd > 0) p.fireCd -= dt;
    if (p.specialCd > 0) p.specialCd -= dt;
    if (p.spinTimer > 0) p.spinTimer -= dt;
    if (p.tripleTimer > 0) p.tripleTimer -= dt;

    if (p.downed) {
      // Check if teammate touches to revive
      for (const other of game.players) {
        if (other !== p && !other.downed && Math.hypot(other.x - p.x, other.y - p.y) < 48) {
          p.downed = false;
          p.hp = 60;
          p.invuln = 1.5;
          spawnParticles(p.x, p.y, '#10b981', 18, 240);
          playSfx('acorn');
        }
      }
      continue;
    }

    const inp = readPlayerInput(p.idx);
    const speed = p.spinTimer > 0 ? 520 : 300;
    p.vx = p.vx * 0.82 + inp.mx * speed * 0.18;
    p.vy = p.vy * 0.82 + inp.my * speed * 0.18;

    if (Math.abs(inp.ax) > 0.2 || Math.abs(inp.ay) > 0.2) {
      const al = Math.hypot(inp.ax, inp.ay) || 1;
      p.aimX = inp.ax / al;
      p.aimY = inp.ay / al;
    } else if (Math.abs(inp.mx) > 0.15 || Math.abs(inp.my) > 0.15) {
      const ml = Math.hypot(inp.mx, inp.my) || 1;
      p.aimX = inp.mx / ml;
      p.aimY = inp.my / ml;
    }

    p.x = Math.max(24, Math.min(W - 24, p.x + p.vx * dt));
    p.y = Math.max(66, Math.min(H - 24, p.y + p.vy * dt));

    // P1: Tactical Squirrel (Acorn Blaster + Recoil Shockwave)
    if (p.idx === 0) {
      if (inp.primary && p.fireCd <= 0) {
        p.fireCd = p.tripleTimer > 0 ? 0.11 : 0.14;
        const angles = p.tripleTimer > 0 ? [-0.22, 0, 0.22] : [0];
        const baseA = Math.atan2(p.aimY, p.aimX);
        for (const off of angles) {
          const a = baseA + off;
          game.bullets.push({
            x: p.x + Math.cos(a) * 20,
            y: p.y + Math.sin(a) * 20,
            vx: Math.cos(a) * 760,
            vy: Math.sin(a) * 760,
            dmg: 22,
            fromEnemy: false,
            color: '#fde047',
            radius: 6,
            life: 1.2,
          });
        }
        // Signature squirrel gun recoil kick!
        p.vx -= p.aimX * 110;
        p.vy -= p.aimY * 110;
        playSfx('shoot');
      }
      if (inp.special && p.specialCd <= 0) {
        p.specialCd = 2.4;
        p.vx += p.aimX * 480;
        p.vy += p.aimY * 480;
        p.invuln = 0.35;
        game.shake = 7;
        spawnParticles(p.x, p.y, '#f59e0b', 20, 320);
        playSfx('boom');
        for (const e of game.enemies) {
          const d = Math.hypot(e.x - p.x, e.y - p.y);
          if (d < 165) {
            const nx = (e.x - p.x) / (d || 1);
            const ny = (e.y - p.y) / (d || 1);
            e.vx += nx * 520;
            e.vy += ny * 520;
            e.hp -= 35;
          }
        }
      }
    } else {
      // P2: Turbo Fox (Spin-Dash + Magnet Pulse / Revive)
      if (inp.primary && p.fireCd <= 0) {
        p.fireCd = 0.55;
        p.spinTimer = 0.34;
        p.invuln = 0.38;
        p.vx = p.aimX * 640;
        p.vy = p.aimY * 640;
        spawnParticles(p.x, p.y, '#00d4ff', 14, 240);
        playSfx('spin');
      }
      if (inp.special && p.specialCd <= 0) {
        p.specialCd = 3.0;
        spawnParticles(p.x, p.y, '#38bdf8', 24, 300);
        playSfx('acorn');
        // Magnet all pickups & remote-revive P1 if nearby
        for (const pk of game.pickups) {
          pk.magnetTo = p;
        }
        for (const other of game.players) {
          if (other !== p && other.downed) {
            other.downed = false;
            other.hp = 65;
            other.invuln = 1.5;
            spawnParticles(other.x, other.y, '#10b981', 20, 260);
          }
        }
      }
    }
  }

  // Check if all players downed
  if (game.players.every((p) => p.downed)) {
    triggerGameOver();
    return;
  }

  // Update Bullets
  for (let i = game.bullets.length - 1; i >= 0; i--) {
    const b = game.bullets[i];
    b.x += b.vx * dt;
    b.y += b.vy * dt;
    b.life -= dt;
    if (b.life <= 0 || b.x < -30 || b.x > W + 30 || b.y < -30 || b.y > H + 30) {
      game.bullets.splice(i, 1);
      continue;
    }

    if (b.fromEnemy) {
      for (const p of game.players) {
        if (!p.downed && p.invuln <= 0 && Math.hypot(b.x - p.x, b.y - p.y) < p.radius + b.radius) {
          p.hp -= b.dmg;
          p.invuln = 0.5;
          game.shake = 6;
          spawnParticles(p.x, p.y, '#ef4444', 10, 200);
          playSfx('hit');
          if (p.hp <= 0) { p.hp = 0; p.downed = true; }
          game.bullets.splice(i, 1);
          break;
        }
      }
    } else {
      for (let j = game.enemies.length - 1; j >= 0; j--) {
        const e = game.enemies[j];
        if (Math.hypot(b.x - e.x, b.y - e.y) < e.radius + b.radius) {
          e.hp -= b.dmg;
          e.vx += b.vx * 0.14;
          e.vy += b.vy * 0.14;
          spawnParticles(b.x, b.y, '#fde047', 5, 160);
          game.bullets.splice(i, 1);
          break;
        }
      }
    }
  }

  // Update Enemies
  for (let i = game.enemies.length - 1; i >= 0; i--) {
    const e = game.enemies[i];
    if (e.hp <= 0) {
      const pts = (e.boss ? 800 : 100) * game.combo;
      game.score += pts;
      game.combo = Math.min(8, Number((game.combo + 0.25).toFixed(2)));
      game.comboTimer = 4.0;
      game.shake = e.boss ? 14 : 4;
      spawnParticles(e.x, e.y, e.color, e.boss ? 34 : 12, e.boss ? 340 : 220);
      playSfx(e.boss ? 'boom' : 'hit');

      // Drop pickups
      const dropRoll = Math.random();
      if (e.boss || dropRoll < 0.55) {
        const kind = e.boss ? 'crate' : (dropRoll < 0.12 ? 'ring' : (dropRoll < 0.2 ? 'crate' : 'acorn'));
        game.pickups.push({ x: e.x, y: e.y, kind, life: 14, magnetTo: null });
      }
      game.enemies.splice(i, 1);
      continue;
    }

    // Target nearest alive player
    let target = null;
    let bestD = Infinity;
    for (const p of game.players) {
      if (p.downed) continue;
      const d = Math.hypot(p.x - e.x, p.y - e.y);
      if (d < bestD) { bestD = d; target = p; }
    }
    if (target) {
      const dx = (target.x - e.x) / (bestD || 1);
      const dy = (target.y - e.y) / (bestD || 1);
      e.vx = e.vx * 0.88 + dx * e.speed * 0.12;
      e.vy = e.vy * 0.88 + dy * e.speed * 0.12;

      if (e.boss) {
        e.shootCd -= dt;
        if (e.shootCd <= 0) {
          e.shootCd = 1.5;
          const base = Math.atan2(dy, dx);
          for (const off of [-0.35, 0, 0.35]) {
            game.bullets.push({
              x: e.x, y: e.y,
              vx: Math.cos(base + off) * 320,
              vy: Math.sin(base + off) * 320,
              dmg: 18,
              fromEnemy: true,
              color: '#f87171',
              radius: 7,
              life: 3.0,
            });
          }
        }
      }
    }

    e.x += e.vx * dt;
    e.y += e.vy * dt;

    // Collide with players (P2 spin-dash shreds enemies!)
    for (const p of game.players) {
      if (p.downed) continue;
      const d = Math.hypot(p.x - e.x, p.y - e.y);
      if (d < p.radius + e.radius) {
        if (p.spinTimer > 0) {
          e.hp -= 55;
          e.vx += p.vx * 0.7;
          e.vy += p.vy * 0.7;
          game.shake = 6;
          spawnParticles(e.x, e.y, '#00d4ff', 10, 240);
          playSfx('hit');
        } else if (p.invuln <= 0) {
          p.hp -= e.boss ? 24 : 14;
          p.invuln = 0.65;
          game.shake = 7;
          spawnParticles(p.x, p.y, '#ef4444', 12, 200);
          playSfx('hit');
          if (p.hp <= 0) { p.hp = 0; p.downed = true; }
        }
      }
    }
  }

  // Update Pickups
  for (let i = game.pickups.length - 1; i >= 0; i--) {
    const pk = game.pickups[i];
    pk.life -= dt;
    if (pk.life <= 0) { game.pickups.splice(i, 1); continue; }

    if (pk.magnetTo && !pk.magnetTo.downed) {
      const dx = pk.magnetTo.x - pk.x;
      const dy = pk.magnetTo.y - pk.y;
      const d = Math.hypot(dx, dy) || 1;
      pk.x += (dx / d) * 580 * dt;
      pk.y += (dy / d) * 580 * dt;
    }

    for (const p of game.players) {
      if (p.downed) continue;
      if (Math.hypot(p.x - pk.x, p.y - pk.y) < p.radius + 16) {
        if (pk.kind === 'acorn') {
          game.score += 50 * game.combo;
        } else if (pk.kind === 'ring') {
          p.hp = Math.min(p.maxHp, p.hp + 25);
          game.score += 100;
        } else if (pk.kind === 'crate') {
          game.players.forEach((pl) => { pl.tripleTimer = 9.0; });
          game.score += 150;
        }
        spawnParticles(pk.x, pk.y, '#fde047', 10, 180);
        playSfx('acorn');
        game.pickups.splice(i, 1);
        break;
      }
    }
  }

  // Particles
  for (let i = game.particles.length - 1; i >= 0; i--) {
    const pt = game.particles[i];
    pt.x += pt.vx * dt;
    pt.y += pt.vy * dt;
    pt.life -= dt;
    if (pt.life <= 0) game.particles.splice(i, 1);
  }

  // Update HUD
  document.getElementById('scoreHud').textContent = Math.floor(game.score).toLocaleString();
  document.getElementById('waveHud').textContent = `WAVE ${game.wave} · x${game.combo.toFixed(1)}`;
  const p1 = game.players[0];
  document.getElementById('p1Hp').style.width = `${p1 ? Math.max(0, p1.hp) : 0}%`;
  document.getElementById('p1Weapon').textContent = p1?.downed ? 'DOWNED!' : (p1?.tripleTimer > 0 ? 'TRIPLE!' : 'ACORN');
  const p2 = game.players[1];
  document.getElementById('p2Hp').style.width = `${p2 ? Math.max(0, p2.hp) : 0}%`;
  document.getElementById('p2State').textContent = !p2 ? 'SOLO' : (p2.downed ? 'DOWNED!' : (p2.spinTimer > 0 ? 'SPIN!' : 'READY'));
}

function draw() {
  ctx.save();
  ctx.fillStyle = '#070a10';
  ctx.fillRect(0, 0, W, H);

  if (game.shake > 0) {
    ctx.translate((Math.random() - 0.5) * game.shake, (Math.random() - 0.5) * game.shake);
  }

  // Subtle tactical grid
  ctx.strokeStyle = 'rgba(36, 50, 71, 0.35)';
  ctx.lineWidth = 1;
  for (let x = 0; x < W; x += 48) {
    ctx.beginPath(); ctx.moveTo(x, 0); ctx.lineTo(x, H); ctx.stroke();
  }
  for (let y = 0; y < H; y += 48) {
    ctx.beginPath(); ctx.moveTo(0, y); ctx.lineTo(W, y); ctx.stroke();
  }

  // Pickups
  for (const pk of game.pickups) {
    ctx.beginPath();
    if (pk.kind === 'acorn') {
      ctx.fillStyle = '#f59e0b';
      ctx.arc(pk.x, pk.y, 7, 0, Math.PI * 2);
      ctx.fill();
    } else if (pk.kind === 'ring') {
      ctx.strokeStyle = '#fde047';
      ctx.lineWidth = 3.5;
      ctx.arc(pk.x, pk.y, 9, 0, Math.PI * 2);
      ctx.stroke();
    } else {
      ctx.fillStyle = '#10b981';
      ctx.fillRect(pk.x - 8, pk.y - 8, 16, 16);
    }
  }

  // Bullets
  for (const b of game.bullets) {
    ctx.fillStyle = b.color;
    ctx.beginPath();
    ctx.arc(b.x, b.y, b.radius, 0, Math.PI * 2);
    ctx.fill();
  }

  // Enemies
  for (const e of game.enemies) {
    ctx.fillStyle = e.color;
    ctx.beginPath();
    ctx.arc(e.x, e.y, e.radius, 0, Math.PI * 2);
    ctx.fill();
    ctx.strokeStyle = '#ffffff44';
    ctx.lineWidth = 2;
    ctx.stroke();

    // Boss HP bar
    if (e.boss) {
      const bw = 72;
      ctx.fillStyle = '#111827';
      ctx.fillRect(e.x - bw / 2, e.y - e.radius - 14, bw, 7);
      ctx.fillStyle = '#ef4444';
      ctx.fillRect(e.x - bw / 2, e.y - e.radius - 14, bw * Math.max(0, e.hp / e.maxHp), 7);
    }
  }

  // Players
  for (const p of game.players) {
    ctx.save();
    if (p.downed) {
      ctx.strokeStyle = '#10b981';
      ctx.lineWidth = 3;
      ctx.setLineDash([6, 6]);
      ctx.beginPath();
      ctx.arc(p.x, p.y, 28, 0, Math.PI * 2);
      ctx.stroke();
      ctx.fillStyle = '#94a3b8';
      ctx.font = 'bold 12px Segoe UI';
      ctx.textAlign = 'center';
      ctx.fillText('REVIVE!', p.x, p.y + 4);
      ctx.restore();
      continue;
    }

    if (p.invuln > 0 && Math.floor(performance.now() / 60) % 2 === 0) {
      ctx.globalAlpha = 0.55;
    }

    // Glow
    ctx.shadowColor = p.color;
    ctx.shadowBlur = p.spinTimer > 0 ? 24 : 12;
    ctx.fillStyle = p.color;
    ctx.beginPath();
    ctx.arc(p.x, p.y, p.radius, 0, Math.PI * 2);
    ctx.fill();

    // Aim indicator
    ctx.shadowBlur = 0;
    ctx.strokeStyle = '#ffffff';
    ctx.lineWidth = 3;
    ctx.beginPath();
    ctx.moveTo(p.x, p.y);
    ctx.lineTo(p.x + p.aimX * 24, p.y + p.aimY * 24);
    ctx.stroke();

    // Label
    ctx.fillStyle = '#ffffff';
    ctx.font = 'bold 11px Segoe UI';
    ctx.textAlign = 'center';
    ctx.fillText(p.idx === 0 ? 'P1' : 'P2', p.x, p.y + 4);
    ctx.restore();
  }

  // Particles
  for (const pt of game.particles) {
    ctx.globalAlpha = Math.max(0, pt.life / pt.maxLife);
    ctx.fillStyle = pt.color;
    ctx.fillRect(pt.x - pt.size / 2, pt.y - pt.size / 2, pt.size, pt.size);
  }
  ctx.globalAlpha = 1;
  ctx.restore();
}

let lastTs = performance.now();
function loop(ts) {
  const dt = Math.min(0.05, (ts - lastTs) / 1000);
  lastTs = ts;

  const pads = navigator.getGamepads ? Array.from(navigator.getGamepads()).filter(Boolean) : [];
  const wifiCount = (wifiPads[0] ? 1 : 0) + (wifiPads[1] ? 1 : 0);
  const padText = document.getElementById('padStatusText');
  if (padText) {
    const parts = [];
    if (pads.length > 0) parts.push(`${pads.length} Gamepad(s)`);
    if (wifiCount > 0) parts.push(`${wifiCount} Wi-Fi Phone/Ally Pad(s)`);
    padText.textContent = parts.length > 0
      ? `${parts.join(' + ')} Ready! Click Start below.`
      : 'No controller yet — connect a gamepad, open /controller on Z Fold 6/Ally, or use keyboard.';
  }

  update(dt);
  draw();
  requestAnimationFrame(loop);
}

document.getElementById('btnStart2P').addEventListener('click', () => startGame(true));
document.getElementById('btnStart1P').addEventListener('click', () => startGame(false));
document.getElementById('btnSaveAndRetry').addEventListener('click', async () => {
  const players = document.getElementById('teamNameInput').value.trim() || 'Chase + Son';
  try {
    await fetch('/api/scores', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({
        players,
        score: Math.floor(game.score),
        wave: game.wave,
        mode: game.coop ? '2P Co-Op' : '1P Solo',
      }),
    });
  } catch {
    // ignore offline save error
  }
  startGame(game.coop);
});

requestAnimationFrame(loop);
