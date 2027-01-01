/**
 * Capto Official Static Site
 * 預設內建最新穩定版資訊，載入時亦自動查詢 GitHub Releases API 同步最新版本、下載連結與 SHA-256。
 */
const CAPTO_CONFIG = {
  githubRepo: 'https://github.com/cowsea2012/capto',
  githubApiLatest: 'https://api.github.com/repos/cowsea2012/capto/releases/latest',
  allowedDownloadPrefix: 'https://github.com/cowsea2012/capto/releases/download/',
  macos: {
    version: '0.1.17',
    url: 'https://github.com/cowsea2012/capto/releases/download/v0.1.17/Capto-mac-0.1.17-arm64.zip',
    sha256: 'b591d9f208585e1f1844361c341772f6d3c8e5f2348fca9963a98aafbc86cb07',
  },
  windows: {
    version: '0.1.17',
    url: 'https://github.com/cowsea2012/capto/releases/download/v0.1.17/Capto-win-0.1.17-Portable.zip',
    sha256: 'bd51e4abd37fcd70f9ac26ba52a2a57b161c67f91bc272168aade756ac46310c',
  },
};

/* ---------- 0. Auto-sync Latest GitHub Release ---------- */
// Pinned SPKI from windows/config/release-public-key.pem. GitHub supplies no trust keys.
const CAPTO_PUBLIC_KEY = 'MIIBojANBgkqhkiG9w0BAQEFAAOCAY8AMIIBigKCAYEAynZJ61HpQ7JNk0Sa+9oKiQsPRMNQ8TP6FujVCPWWEMga8WNe/w7dZ5IoMwNl/tyEtrqoDeAl5gdkLTcteUaXhl5WI3rs789ar0sVkjewobigi3tWphvy2O99108x8hUJ9MD48EL0KPrKrh7GGTk2vBHqsxqwHQ39QFUL6zBJetneFJwVhKNrFyKuHAVi5CKsnEF+AUxJY6f4Mfsixf4aAVUAe3d+NdGP6hN0ofok8cCqSgPhYxuJLk3b5+2XVUAdbrePhntGs+i4oTFcHm4tyGJlejNqZVy6/wsDWurySvyOGh+UTWo5/QQ388C6aeF8um52AaH+BZhDdo8xyM/kgD7s16r2oJ9hDOzLLxmC8mYCANwMYsI1O99fISrr6QVHWIgMjav0YsOOGlkK6dZN0FK3GI0qQvEXb5vZm97b0jwwvOOC+6E+qzy43tP2v2np6Y5vSkGkIdJPOLmnI2r0p1EV7OJlXP7HbCOmOzmktejF/4dOfVH0i/0NGMzlpwgxAgMBAAE=';

async function verifiedDownloads(release, publicKey = CAPTO_PUBLIC_KEY) {
  if (release?.immutable !== true || release.draft || release.prerelease) return;
  const match = /^v((?:0|[1-9]\d{0,8})\.(?:0|[1-9]\d{0,8})\.(?:0|[1-9]\d{0,8}))$/.exec(release.tag_name);
  if (!match || !Array.isArray(release.assets) || typeof release.body !== 'string') return;
  const version = match[1];
  const parts = version.split('.').map(Number);
  for (const platform of [CAPTO_CONFIG.macos, CAPTO_CONFIG.windows]) {
    const current = platform.version.split('.').map(Number);
    const changed = parts.findIndex((v, i) => v !== current[i]);
    if (changed < 0 || parts[changed] < current[changed]) return;
  }
  const asset = (name) => {
    const hits = release.assets.filter((a) => a?.name === name);
    if (hits.length !== 1) return;
    const url = CAPTO_CONFIG.allowedDownloadPrefix + 'v' + version + '/' + name;
    if (hits[0].browser_download_url !== url || !/^sha256:[a-f0-9]{64}$/.test(hits[0].digest)) return;
    return { version, url, sha256: hits[0].digest.slice(7) };
  };
  const macos = asset(`Capto-mac-${version}-arm64.zip`);
  const windows = asset(`Capto-win-${version}-Portable.zip`);
  const signature = /<!-- capto-downloads-v1 ([A-Za-z0-9+/]{512}) -->/.exec(release.body);
  if (!macos || !windows || !signature) return;
  const bytes = (b64) => Uint8Array.from(atob(b64), (c) => c.charCodeAt(0));
  const key = await crypto.subtle.importKey('spki', bytes(publicKey),
    { name: 'RSA-PSS', hash: 'SHA-256' }, false, ['verify']);
  const payload = new TextEncoder().encode(`capto-downloads-v1 ${version} ${macos.sha256} ${windows.sha256}`);
  if (await crypto.subtle.verify({ name: 'RSA-PSS', saltLength: 32 }, key, bytes(signature[1]), payload)) {
    return { macos, windows };
  }
}

async function syncLatestGitHubRelease() {
  try {
    const res = await fetch(CAPTO_CONFIG.githubApiLatest, {
      headers: { Accept: 'application/vnd.github+json' },
    });
    if (!res.ok) return;
    const downloads = await verifiedDownloads(await res.json());
    if (!downloads) return;
    Object.assign(CAPTO_CONFIG, downloads);
    applyConfigAndOS();
  } catch {
    // Keep the complete built-in pair on network or verification failure.
  }
}

/* ---------- 1. Metadata & OS Detection ---------- */
function applyConfigAndOS() {
  const { githubRepo, macos, windows } = CAPTO_CONFIG;

  document.querySelectorAll('[data-github-link]').forEach((el) => {
    el.href = githubRepo;
  });
  document.querySelectorAll('[data-github-issues]').forEach((el) => {
    el.href = `${githubRepo}/issues`;
  });

  const bindText = (key, value) => {
    document.querySelectorAll(`[data-bind="${key}"]`).forEach((el) => {
      el.textContent = value;
    });
  };
  bindText('version-pill', `v${macos.version}`);
  bindText('latest-version', macos.version);
  bindText('mac-version', macos.version);
  bindText('mac-sha', macos.sha256);
  bindText('win-version', windows.version);
  bindText('win-sha', windows.sha256);

  document.querySelectorAll('[data-bind="mac-url"]').forEach((el) => { el.href = macos.url; });
  document.querySelectorAll('[data-bind="win-url"]').forEach((el) => { el.href = windows.url; });

  // Detect OS
  const ua = (navigator.userAgentData?.platform || navigator.platform || navigator.userAgent || '').toLowerCase();
  const isWindows = ua.includes('win');
  const isMac = ua.includes('mac');
  const detected = isWindows ? 'windows' : 'macos';

  const primaryBtn = document.getElementById('primaryDownloadBtn');
  const primaryLabel = document.getElementById('primaryDownloadLabel');
  const primaryIcon = document.getElementById('primaryDownloadIcon');
  const secondaryBtn = document.getElementById('secondaryDownloadBtn');
  const secondaryLabel = document.getElementById('secondaryDownloadLabel');

  if (isWindows && primaryBtn && primaryLabel && secondaryBtn && secondaryLabel) {
    primaryBtn.href = windows.url;
    primaryLabel.textContent = `下載 Windows 版 (v${windows.version})`;
    if (primaryIcon) {
      primaryIcon.innerHTML = '<path fill="currentColor" d="M3 5.5 11.2 4.3v7.3H3V5.5Zm9.3-1.3L21 3v8.6h-8.7V4.2ZM3 12.6h8.2v7.3L3 18.7v-6.1Zm9.3 0H21v8.6l-8.7-1.2v-7.4Z"/>';
    }
    secondaryBtn.href = '#download-macos';
    secondaryLabel.textContent = 'macOS Apple Silicon 版';
  } else if (primaryBtn && primaryLabel && secondaryBtn && secondaryLabel) {
    primaryBtn.href = macos.url;
    primaryLabel.textContent = `下載 Mac 版 (v${macos.version})`;
    secondaryBtn.href = '#download-windows';
    secondaryLabel.textContent = 'Windows Portable 版';
  }

  if (isMac || isWindows) {
    const card = document.querySelector(`.download-card[data-platform="${detected}"]`);
    if (card) {
      card.classList.add('is-recommended');
      const tag = card.querySelector('.rec-tag');
      if (tag) tag.hidden = false;
    }
  }
}

/* ---------- 2. Theme Toggle ---------- */
function setupTheme() {
  const root = document.documentElement;
  const toggle = document.getElementById('themeToggle');
  const saved = localStorage.getItem('capto-theme');
  const prefersDark = window.matchMedia?.('(prefers-color-scheme: dark)').matches;
  const initial = saved || (prefersDark ? 'dark' : 'light');

  const apply = (mode) => {
    root.setAttribute('data-theme', mode);
    if (toggle) toggle.setAttribute('aria-pressed', String(mode === 'dark'));
  };
  apply(initial);

  toggle?.addEventListener('click', () => {
    const next = root.getAttribute('data-theme') === 'dark' ? 'light' : 'dark';
    apply(next);
    localStorage.setItem('capto-theme', next);
  });
}

/* ---------- 3. Copy SHA-256 Buttons ---------- */
function setupShaCopy() {
  document.querySelectorAll('.copy-sha-btn').forEach((btn) => {
    btn.addEventListener('click', async () => {
      const targetKey = btn.getAttribute('data-copy-target');
      const codeEl = document.querySelector(`[data-bind="${targetKey}"]`);
      if (!codeEl) return;
      const text = codeEl.textContent.trim();
      try {
        await navigator.clipboard.writeText(text);
      } catch {
        const tmp = document.createElement('textarea');
        tmp.value = text;
        tmp.style.position = 'fixed';
        tmp.style.opacity = '0';
        document.body.appendChild(tmp);
        tmp.select();
        document.execCommand('copy');
        tmp.remove();
      }
      const prev = btn.textContent;
      btn.textContent = '已複製';
      btn.classList.add('is-copied');
      setTimeout(() => {
        btn.textContent = prev;
        btn.classList.remove('is-copied');
      }, 1500);
    });
  });
}

/* ---------- 4. Interactive Capto Mini-Canvas ---------- */
function setupWorkbench() {
  const canvas = document.getElementById('demoCanvas');
  if (!canvas) return;
  const ctx = canvas.getContext('2d');

  const W = 840;
  const H = 470;
  const CARD = { x: 96, y: 54, w: 648, h: 362 };

  const textInput = document.getElementById('canvasTextInput');
  const toastEl = document.getElementById('editorToast');
  const hintEl = document.getElementById('canvasHint');
  const dimEl = document.getElementById('dimReadout');
  const crosshairOverlay = document.getElementById('crosshairOverlay');
  const recordBtn = document.getElementById('demoRecordBtn');
  const recordLabel = document.getElementById('demoRecordLabel');

  let activeTool = 'arrow';
  let activeColor = '#ff296e';
  let drawing = false;
  let draft = null;
  let toastTimer = null;
  let userHasInteracted = false;
  let whiteExpanded = false;
  let isRecording = false;
  let recSeconds = 0;
  let recTimer = null;

  // Offscreen base mockup screenshot so pixelate tool genuinely mosaics the real pixels!
  const baseCanvas = document.createElement('canvas');
  baseCanvas.width = W;
  baseCanvas.height = H;
  const baseCtx = baseCanvas.getContext('2d');

  function makeStarterAnnotations() {
    return [
      {
        type: 'highlight',
        color: '#ff932c',
        points: [
          { x: 152, y: 205 },
          { x: 268, y: 204 },
          { x: 378, y: 205 },
        ],
      },
      {
        type: 'pixelate',
        x: 152,
        y: 332,
        w: 224,
        h: 34,
      },
      {
        type: 'arrow',
        color: '#ff296e',
        x1: 486,
        y1: 234,
        x2: 598,
        y2: 334,
      },
      {
        type: 'text',
        color: '#ff296e',
        x: 418,
        y: 214,
        text: '一秒標註重點！',
      },
    ];
  }

  let annotations = makeStarterAnnotations();

  function showToast(msg) {
    if (!toastEl) return;
    toastEl.textContent = msg;
    toastEl.classList.add('is-visible');
    clearTimeout(toastTimer);
    toastTimer = setTimeout(() => toastEl.classList.remove('is-visible'), 2200);
  }

  function roundRectPath(c, x, y, w, h, r) {
    const radius = Math.min(r, Math.abs(w) / 2, Math.abs(h) / 2);
    c.beginPath();
    c.moveTo(x + radius, y);
    c.arcTo(x + w, y, x + w, y + h, radius);
    c.arcTo(x + w, y + h, x, y + h, radius);
    c.arcTo(x, y + h, x, y, radius);
    c.arcTo(x, y, x + w, y, radius);
    c.closePath();
  }

  function renderBaseMockup(expanded) {
    const c = baseCtx;
    c.clearRect(0, 0, W, H);

    // Outer subtle surround or expanded white canvas
    if (expanded) {
      c.fillStyle = '#ffffff';
      c.fillRect(0, 0, W, H);
    } else {
      c.fillStyle = '#181c22';
      c.fillRect(0, 0, W, H);
      // Subtle 24px checkerboard outside screenshot card (just like Capto's surround!)
      const sq = 20;
      c.fillStyle = 'rgba(255,255,255,0.032)';
      for (let gx = 0; gx < W; gx += sq) {
        for (let gy = 0; gy < H; gy += sq) {
          if (((gx / sq) + (gy / sq)) % 2 === 0) c.fillRect(gx, gy, sq, sq);
        }
      }
    }

    // Mock App Screenshot Card
    c.save();
    if (!expanded) {
      c.shadowColor = 'rgba(0,0,0,0.34)';
      c.shadowBlur = 24;
      c.shadowOffsetY = 10;
    }
    roundRectPath(c, CARD.x, CARD.y, CARD.w, CARD.h, 14);
    c.fillStyle = '#ffffff';
    c.fill();
    c.restore();

    c.save();
    roundRectPath(c, CARD.x, CARD.y, CARD.w, CARD.h, 14);
    c.clip();

    // Card subtle border
    c.strokeStyle = '#e2e8f0';
    c.lineWidth = 1.5;
    c.stroke();

    // Mock window header inside screenshot
    c.fillStyle = '#f8fafc';
    c.fillRect(CARD.x, CARD.y, CARD.w, 48);
    c.fillStyle = '#e2e8f0';
    c.fillRect(CARD.x, CARD.y + 48, CARD.w, 1);

    // Header badge
    roundRectPath(c, CARD.x + 24, CARD.y + 13, 24, 24, 7);
    c.fillStyle = '#0b66f5';
    c.fill();
    c.fillStyle = '#ffffff';
    c.font = '700 13px -apple-system, sans-serif';
    c.fillText('C', CARD.x + 31, CARD.y + 30);

    c.fillStyle = '#0f172a';
    c.font = '700 14px -apple-system, "PingFang TC", sans-serif';
    c.fillText('發佈檢查清單 · Release Dashboard', CARD.x + 58, CARD.y + 30);

    // Status Pill
    roundRectPath(c, CARD.x + CARD.w - 134, CARD.y + 13, 110, 24, 12);
    c.fillStyle = '#e6f7f1';
    c.fill();
    c.fillStyle = '#098561';
    c.beginPath();
    c.arc(CARD.x + CARD.w - 118, CARD.y + 25, 4, 0, Math.PI * 2);
    c.fill();
    c.font = '600 11.5px -apple-system, "PingFang TC", sans-serif';
    c.fillText('0.1.17 已驗證', CARD.x + CARD.w - 107, CARD.y + 29);

    // Left column text content
    const lx = CARD.x + 30;
    c.fillStyle = '#64748b';
    c.font = '600 11.5px ui-monospace, monospace';
    c.fillText('RELEASE NOTES · 2027-01-01', lx, CARD.y + 82);

    c.fillStyle = '#0f172a';
    c.font = '800 21px -apple-system, "PingFang TC", sans-serif';
    c.fillText('雙平台 Rust ＋ GPUI 正式就緒', lx, CARD.y + 114);

    c.fillStyle = '#334155';
    c.font = '500 14px -apple-system, "PingFang TC", sans-serif';
    c.fillText('• 十字速拍多螢幕獨立遮罩，任一螢幕立即起框', lx, CARD.y + 154);
    c.fillText('• 畫布超出邊界自動延伸白邊，不裁切標註', lx, CARD.y + 184);
    c.fillText('• 區域錄影支援 MP4 拖出，100% 本機離線處理', lx, CARD.y + 214);

    // Secret token box (begs to be pixelated!)
    roundRectPath(c, lx, CARD.y + 244, 290, 82, 10);
    c.fillStyle = '#f8fafc';
    c.fill();
    c.strokeStyle = '#e2e8f0';
    c.lineWidth = 1;
    c.stroke();

    c.fillStyle = '#64748b';
    c.font = '600 11px -apple-system, "PingFang TC", sans-serif';
    c.fillText('簽章金鑰（分享前記得打馬賽克）', lx + 14, CARD.y + 266);

    c.fillStyle = '#0f172a';
    c.font = '600 14px ui-monospace, SFMono-Regular, monospace';
    c.fillText('CAPTO_KEY_9F4A-88C2-77E1', lx + 14, CARD.y + 300);

    // Right column mini metrics chart + action button
    const rx = CARD.x + 412;
    roundRectPath(c, rx, CARD.y + 72, 206, 174, 12);
    c.fillStyle = '#f8fafc';
    c.fill();
    c.strokeStyle = '#e2e8f0';
    c.stroke();

    c.fillStyle = '#475569';
    c.font = '600 12px -apple-system, "PingFang TC", sans-serif';
    c.fillText('啟動耗時比較（越低越快）', rx + 16, CARD.y + 98);

    const bars = [
      { label: '傳統工具', h: 92, color: '#cbd5e1' },
      { label: 'Electron', h: 76, color: '#94a3b8' },
      { label: 'Capto', h: 28, color: '#0b66f5' },
    ];
    bars.forEach((b, i) => {
      const bx = rx + 24 + i * 60;
      const by = CARD.y + 210 - b.h;
      roundRectPath(c, bx, by, 36, b.h, 6);
      c.fillStyle = b.color;
      c.fill();
      c.fillStyle = i === 2 ? '#0b66f5' : '#64748b';
      c.font = '600 11px -apple-system, "PingFang TC", sans-serif';
      c.textAlign = 'center';
      c.fillText(b.label, bx + 18, CARD.y + 229);
    });
    c.textAlign = 'left';

    // Action button in bottom right of mockup card
    roundRectPath(c, rx + 44, CARD.y + 276, 162, 46, 11);
    c.fillStyle = '#0b66f5';
    c.fill();
    c.fillStyle = '#ffffff';
    c.font = '700 14px -apple-system, "PingFang TC", sans-serif';
    c.textAlign = 'center';
    c.fillText('立即複製成品 ⌘C', rx + 125, CARD.y + 304);
    c.textAlign = 'left';

    c.restore();
  }

  function drawSkitchArrow(c, x1, y1, x2, y2, color) {
    const dx = x2 - x1;
    const dy = y2 - y1;
    const len = Math.hypot(dx, dy);
    if (len < 12) return;
    const angle = Math.atan2(dy, dx);
    const headLen = Math.min(34, Math.max(20, len * 0.3));
    const headW = headLen * 0.84;
    const tailW = 4.5;
    const neckW = 10;
    const shaftLen = Math.max(0, len - headLen * 0.72);

    c.save();
    c.translate(x1, y1);
    c.rotate(angle);
    c.beginPath();
    c.moveTo(0, -tailW / 2);
    c.lineTo(shaftLen, -neckW / 2);
    c.lineTo(shaftLen - 2, -headW / 2);
    c.lineTo(len, 0);
    c.lineTo(shaftLen - 2, headW / 2);
    c.lineTo(shaftLen, neckW / 2);
    c.lineTo(0, tailW / 2);
    c.closePath();

    c.shadowColor = 'rgba(0,0,0,0.28)';
    c.shadowBlur = 7;
    c.shadowOffsetY = 3;
    c.lineJoin = 'round';
    c.strokeStyle = color === '#ffffff' ? '#0f172a' : '#ffffff';
    c.lineWidth = 4.5;
    c.stroke();

    c.shadowColor = 'transparent';
    c.fillStyle = color;
    c.fill();
    c.restore();
  }

  function drawSkitchRect(c, x, y, w, h, color) {
    const rx = Math.min(x, x + w);
    const ry = Math.min(y, y + h);
    const rw = Math.abs(w);
    const rh = Math.abs(h);
    if (rw < 6 || rh < 6) return;

    c.save();
    roundRectPath(c, rx, ry, rw, rh, 8);
    c.shadowColor = 'rgba(0,0,0,0.22)';
    c.shadowBlur = 6;
    c.shadowOffsetY = 2;
    c.strokeStyle = color === '#ffffff' ? '#0f172a' : '#ffffff';
    c.lineWidth = 8.5;
    c.stroke();

    c.shadowColor = 'transparent';
    c.strokeStyle = color;
    c.lineWidth = 4.5;
    c.stroke();
    c.restore();
  }

  function drawHighlight(c, points, color) {
    if (!points || points.length < 2) return;
    c.save();
    c.globalAlpha = 0.36;
    c.strokeStyle = color;
    c.lineWidth = 22;
    c.lineCap = 'round';
    c.lineJoin = 'round';
    c.beginPath();
    c.moveTo(points[0].x, points[0].y);
    for (let i = 1; i < points.length; i++) {
      c.lineTo(points[i].x, points[i].y);
    }
    c.stroke();
    c.restore();
  }

  function drawPixelate(c, x, y, w, h) {
    const rx = Math.max(0, Math.floor(Math.min(x, x + w)));
    const ry = Math.max(0, Math.floor(Math.min(y, y + h)));
    const rw = Math.min(W - rx, Math.floor(Math.abs(w)));
    const rh = Math.min(H - ry, Math.floor(Math.abs(h)));
    if (rw < 8 || rh < 8) return;

    const block = 9;
    const imgData = baseCtx.getImageData(rx, ry, rw, rh).data;
    c.save();
    for (let by = 0; by < rh; by += block) {
      for (let bx = 0; bx < rw; bx += block) {
        const sx = Math.min(rw - 1, bx + Math.floor(block / 2));
        const sy = Math.min(rh - 1, by + Math.floor(block / 2));
        const idx = (sy * rw + sx) * 4;
        c.fillStyle = `rgb(${imgData[idx]}, ${imgData[idx + 1]}, ${imgData[idx + 2]})`;
        c.fillRect(rx + bx, ry + by, Math.min(block, rw - bx), Math.min(block, rh - by));
      }
    }
    c.strokeStyle = 'rgba(115, 179, 255, 0.55)';
    c.lineWidth = 1;
    c.strokeRect(rx + 0.5, ry + 0.5, rw - 1, rh - 1);
    c.restore();
  }

  function drawSkitchText(c, x, y, text, color) {
    if (!text) return;
    c.save();
    c.font = '800 22px -apple-system, BlinkMacSystemFont, "PingFang TC", "Noto Sans TC", sans-serif';
    c.lineJoin = 'round';
    c.shadowColor = 'rgba(0,0,0,0.28)';
    c.shadowBlur = 7;
    c.shadowOffsetY = 2;
    c.strokeStyle = color === '#ffffff' ? '#0f172a' : '#ffffff';
    c.lineWidth = 6.5;
    c.strokeText(text, x, y);
    c.shadowColor = 'transparent';
    c.fillStyle = color;
    c.fillText(text, x, y);
    c.restore();
  }

  function checkShouldExpand(items) {
    return items.some((item) => {
      if (item.type === 'pixelate') return false;
      const outside = (px, py) => px < CARD.x || px > CARD.x + CARD.w || py < CARD.y || py > CARD.y + CARD.h;
      if (item.type === 'arrow') return outside(item.x1, item.y1) || outside(item.x2, item.y2);
      if (item.type === 'rect') return outside(item.x, item.y) || outside(item.x + item.w, item.y + item.h);
      if (item.type === 'text') return outside(item.x, item.y);
      if (item.type === 'highlight') return item.points.some((p) => outside(p.x, p.y));
      return false;
    });
  }

  function render() {
    const allItems = draft ? [...annotations, draft] : annotations;
    const nowExpanded = checkShouldExpand(allItems);
    if (nowExpanded !== whiteExpanded) {
      whiteExpanded = nowExpanded;
      renderBaseMockup(whiteExpanded);
      if (dimEl) dimEl.textContent = whiteExpanded ? '1520 × 940 px · 已擴充白邊' : '1280 × 800 px';
      if (whiteExpanded && userHasInteracted) {
        showToast('✨ 標註超出圖外，已自動擴充白色畫布');
      }
    }

    ctx.clearRect(0, 0, W, H);
    ctx.drawImage(baseCanvas, 0, 0);

    // Draw pixelation first so arrows/text stay crisp on top (matches real Capto!)
    for (const item of allItems) {
      if (item.type === 'pixelate') drawPixelate(ctx, item.x, item.y, item.w, item.h);
    }
    for (const item of allItems) {
      if (item.type === 'highlight') drawHighlight(ctx, item.points, item.color);
      else if (item.type === 'rect') drawSkitchRect(ctx, item.x, item.y, item.w, item.h, item.color);
      else if (item.type === 'arrow') drawSkitchArrow(ctx, item.x1, item.y1, item.x2, item.y2, item.color);
      else if (item.type === 'text') drawSkitchText(ctx, item.x, item.y, item.text, item.color);
    }
  }

  function getCanvasPoint(e) {
    const rect = canvas.getBoundingClientRect();
    return {
      x: ((e.clientX - rect.left) / rect.width) * W,
      y: ((e.clientY - rect.top) / rect.height) * H,
    };
  }

  function commitTextEditor() {
    if (!textInput || textInput.style.display !== 'block') return;
    const val = textInput.value.trim();
    const x = Number(textInput.dataset.x);
    const y = Number(textInput.dataset.y);
    textInput.style.display = 'none';
    textInput.value = '';
    if (val) {
      userHasInteracted = true;
      annotations.push({ type: 'text', color: activeColor, x, y, text: val });
      render();
      if (hintEl) hintEl.textContent = '很順手吧？按 ⌘Z / Ctrl+Z 可復原，或點「重置」還原示範';
    }
  }

  function openTextEditor(pt) {
    if (!textInput) return;
    const leftPct = Math.min(72, Math.max(4, (pt.x / W) * 100));
    const topPct = Math.min(82, Math.max(6, (pt.y / H) * 100));
    textInput.style.left = `${leftPct}%`;
    textInput.style.top = `${topPct}%`;
    textInput.style.display = 'block';
    textInput.dataset.x = String(pt.x);
    textInput.dataset.y = String(pt.y + 18);
    textInput.value = '';
    textInput.focus();
  }

  textInput?.addEventListener('keydown', (e) => {
    if (e.key === 'Enter') {
      e.preventDefault();
      commitTextEditor();
    } else if (e.key === 'Escape') {
      textInput.style.display = 'none';
      textInput.value = '';
    }
  });
  textInput?.addEventListener('blur', commitTextEditor);

  canvas.addEventListener('pointerdown', (e) => {
    if (e.button !== 0) return;
    commitTextEditor();
    const pt = getCanvasPoint(e);

    if (activeTool === 'text') {
      openTextEditor(pt);
      return;
    }

    canvas.setPointerCapture(e.pointerId);
    drawing = true;
    userHasInteracted = true;

    if (activeTool === 'arrow') {
      draft = { type: 'arrow', color: activeColor, x1: pt.x, y1: pt.y, x2: pt.x, y2: pt.y };
    } else if (activeTool === 'rect') {
      draft = { type: 'rect', color: activeColor, x: pt.x, y: pt.y, w: 0, h: 0 };
    } else if (activeTool === 'pixelate') {
      draft = { type: 'pixelate', x: pt.x, y: pt.y, w: 0, h: 0 };
    } else if (activeTool === 'highlight') {
      draft = { type: 'highlight', color: activeColor, points: [pt] };
    }
    render();
  });

  canvas.addEventListener('pointermove', (e) => {
    if (!drawing || !draft) return;
    const pt = getCanvasPoint(e);
    if (draft.type === 'arrow') {
      draft.x2 = pt.x;
      draft.y2 = pt.y;
    } else if (draft.type === 'rect' || draft.type === 'pixelate') {
      draft.w = pt.x - draft.x;
      draft.h = pt.y - draft.y;
    } else if (draft.type === 'highlight') {
      const last = draft.points[draft.points.length - 1];
      if (Math.hypot(pt.x - last.x, pt.y - last.y) > 4) {
        draft.points.push(pt);
      }
    }
    render();
  });

  function finishStroke() {
    if (!drawing || !draft) return;
    drawing = false;
    let valid = false;
    if (draft.type === 'arrow') valid = Math.hypot(draft.x2 - draft.x1, draft.y2 - draft.y1) > 14;
    else if (draft.type === 'rect' || draft.type === 'pixelate') valid = Math.abs(draft.w) > 10 && Math.abs(draft.h) > 10;
    else if (draft.type === 'highlight') valid = draft.points.length > 2;

    if (valid) {
      annotations.push(draft);
      if (hintEl) hintEl.textContent = '很順手吧？按 ⌘Z / Ctrl+Z 可復原，或點「重置」還原示範';
    }
    draft = null;
    render();
  }

  canvas.addEventListener('pointerup', finishStroke);
  canvas.addEventListener('pointercancel', finishStroke);

  // Tool & Swatch selection
  function selectTool(tool) {
    activeTool = tool;
    document.querySelectorAll('.tool-btn').forEach((btn) => {
      const active = btn.dataset.tool === tool;
      btn.classList.toggle('is-active', active);
      btn.setAttribute('aria-pressed', String(active));
    });
    canvas.style.cursor = tool === 'text' ? 'text' : 'crosshair';
  }

  document.querySelectorAll('.tool-btn').forEach((btn) => {
    btn.addEventListener('click', () => selectTool(btn.dataset.tool));
  });

  document.querySelectorAll('.swatch').forEach((btn) => {
    btn.addEventListener('click', () => {
      activeColor = btn.dataset.color;
      document.querySelectorAll('.swatch').forEach((s) => {
        const active = s === btn;
        s.classList.toggle('is-active', active);
        s.setAttribute('aria-pressed', String(active));
      });
    });
  });

  // Undo & Reset
  function undo() {
    if (annotations.length === 0) {
      showToast('已無可復原的標註');
      return;
    }
    annotations.pop();
    render();
    showToast('已復原上一步');
  }

  document.getElementById('demoUndoBtn')?.addEventListener('click', undo);
  document.getElementById('demoResetBtn')?.addEventListener('click', () => {
    annotations = makeStarterAnnotations();
    whiteExpanded = false;
    renderBaseMockup(false);
    if (dimEl) dimEl.textContent = '1280 × 800 px';
    render();
    showToast('已重置示範畫布');
  });

  // Copy Finished Image
  document.getElementById('demoCopyBtn')?.addEventListener('click', () => {
    if (navigator.clipboard && window.ClipboardItem && canvas.toBlob) {
      canvas.toBlob((blob) => {
        if (!blob) return showToast('已複製成品圖片（PNG）');
        navigator.clipboard.write([new ClipboardItem({ 'image/png': blob })])
          .then(() => showToast('✓ 已複製成品 PNG 到你的剪貼簿！'))
          .catch(() => showToast('✓ 已準備成品圖片（PNG）'));
      }, 'image/png');
    } else {
      showToast('✓ 已複製成品圖片（PNG）');
    }
  });

  // Crosshair Capture Animation
  document.getElementById('demoCrosshairBtn')?.addEventListener('click', () => {
    if (!crosshairOverlay) return;
    crosshairOverlay.classList.remove('is-active');
    void crosshairOverlay.offsetWidth;
    crosshairOverlay.classList.add('is-active');
    setTimeout(() => {
      crosshairOverlay.classList.remove('is-active');
      showToast('📸 十字速拍完成 · 1280 × 800 px');
    }, 860);
  });

  // Region Recording Toggle
  recordBtn?.addEventListener('click', () => {
    isRecording = !isRecording;
    recordBtn.classList.toggle('is-recording', isRecording);
    recordBtn.setAttribute('aria-pressed', String(isRecording));
    if (isRecording) {
      recSeconds = 0;
      if (recordLabel) recordLabel.textContent = '停止 00:00';
      showToast('⏺ 區域錄影中（預設靜音，按 ⌘⇧5 停止）');
      recTimer = setInterval(() => {
        recSeconds += 1;
        const mm = String(Math.floor(recSeconds / 60)).padStart(2, '0');
        const ss = String(recSeconds % 60).padStart(2, '0');
        if (recordLabel) recordLabel.textContent = `停止 ${mm}:${ss}`;
      }, 1000);
    } else {
      clearInterval(recTimer);
      if (recordLabel) recordLabel.textContent = '區域錄影';
      showToast(`🎬 已儲存 ${Math.max(1, recSeconds)} 秒 MP4 至下載資料夾`);
    }
  });

  // Keyboard shortcuts when not typing
  window.addEventListener('keydown', (e) => {
    if (e.target === textInput || ['INPUT', 'TEXTAREA'].includes(document.activeElement?.tagName)) return;
    if ((e.metaKey || e.ctrlKey) && e.key.toLowerCase() === 'z') {
      e.preventDefault();
      undo();
      return;
    }
    if (e.metaKey || e.ctrlKey || e.altKey) return;
    const map = { a: 'arrow', t: 'text', r: 'rect', h: 'highlight', p: 'pixelate' };
    const next = map[e.key.toLowerCase()];
    if (next) selectTool(next);
  });

  // Initial render
  renderBaseMockup(false);
  render();
}

applyConfigAndOS();
syncLatestGitHubRelease();
setupTheme();
setupShaCopy();
setupWorkbench();
