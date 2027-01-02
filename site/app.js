/**
 * Capto Official Static Site
 * Built-in stable release metadata with automatic signed GitHub Releases verification.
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

/* ---------- 1. Metadata, i18n & OS Detection ---------- */
const I18N = {
  en: {
    pageTitle: 'Capto — Snap, mark, paste.',
    pageDesc: 'Native Rust + GPUI screenshot, annotation, and region recording for macOS and Windows. 100% offline.',
    brandAria: 'Capto Home',
    navAria: 'Primary navigation',
    navShowcase: 'Preview',
    navFeatures: 'Features',
    navDownload: 'Download',
    langAria: 'Language switcher',
    themeAria: 'Toggle theme',
    githubAria: 'Capto on GitHub',
    headerDownload: 'Download',
    heroEyebrow: 'macOS · Windows · 100% Offline',
    heroTitle: 'Snap, <span class="mark-accent">mark<svg class="mark-swoosh" viewBox="0 0 180 18" preserveAspectRatio="none" aria-hidden="true"><path d="M4 13 C 48 4, 126 3, 176 11" fill="none" stroke="currentColor" stroke-width="4.5" stroke-linecap="round"/></svg></span>, paste.',
    heroLead: 'Native Rust + GPUI screenshot, annotation, and region recording.',
    primaryMac: (v) => `Download for Mac (v${v})`,
    secondaryMac: 'macOS Apple Silicon',
    primaryWin: (v) => `Download for Windows (v${v})`,
    secondaryWin: 'Windows Portable',
    showcaseAria: 'Capto interface showcase',
    showcaseTabsAria: 'Showcase views',
    slide0Tab: 'Annotate',
    slide1Tab: 'Live Color',
    slide2Tab: 'Windows',
    slide0Cap: 'Arrows, shapes, text & drag-out PNG in one focused window.',
    slide1Cap: 'Pick any custom color with instant preview and recent swatches.',
    slide2Cap: 'Same native Rust + GPUI editor on Windows with pixelate & JPEG.',
    slide0Alt: 'Capto macOS editor with arrow and callout annotations',
    slide1Alt: 'Capto custom color picker with live annotation preview',
    slide2Alt: 'Capto Windows unified editor with pixelate mosaic and JPEG export',
    miniCrosshair: 'Crosshair',
    miniRecord: 'Record',
    s1Title: 'Crosshair snap. Instant copy.',
    s1Desc: 'Per-display overlay with your own global shortcut on any monitor.',
    s2Title: 'Draw past the edge. Auto-expand.',
    s2Desc: 'White canvas grows outward automatically—annotations never clip.',
    s3Title: 'Record region. Drag out MP4.',
    s3Desc: 'Auto-saved H.264 with optional system audio. Drop right into chat.',
    s4Title: 'Last 20 sessions. Always editable.',
    s4Desc: 'Auto-saved locally with live layers. Undo or restore anytime.',
    dlHeading: 'Download Capto',
    dlSub: 'Free · 100% offline · Signed in-app updates',
    yourDevice: 'Your device',
    macMeta: 'macOS 14+ · Apple Silicon',
    dlMacBtn: 'Download for Mac',
    winMeta: 'Win 10 / 11 · x64 Portable',
    dlWinBtn: 'Download for Windows',
    copyBtn: 'Copy',
    copiedBtn: 'Copied',
    installNotes: 'Install notes',
    macSignWarn: 'Signed with Apple Development certificate (not yet notarized).',
    macStep1: 'Quit any running Capto, then drag <code>Capto.app</code> to Applications.',
    macStep2: 'Preferences and recovery stay in <code>Application Support</code>.',
    macStep3: 'Future updates work in-app via Capto → Check for Updates.',
    winSignWarn: 'Runtime bundled—no .NET install needed. Unsigned (SmartScreen may appear on first launch).',
    winStep1: 'If upgrading, quit Capto from the system tray first.',
    winStep2: 'Extract the full ZIP into a writable folder; keep your existing <code>Data</code> folder if migrating.',
    winStep3: 'Launch top-level <code>Capto.exe</code>; check updates from the tray menu.',
    ghTitle: 'Open source & issues on GitHub',
    ghBtn: 'View on GitHub',
    ghIssues: 'Issues',
    footerLangToggle: '繁體中文',
  },
  'zh-Hant': {
    pageTitle: 'Capto — 一拍、標註、直接貼上',
    pageDesc: 'Rust 與 GPUI 打造的極速原生截圖、標註與區域錄影工具，支援 macOS 與 Windows，100% 本機離線。',
    brandAria: 'Capto 首頁',
    navAria: '主要導覽',
    navShowcase: '介面預覽',
    navFeatures: '特色',
    navDownload: '下載',
    langAria: '切換語言',
    themeAria: '切換深淺色主題',
    githubAria: '前往 Capto GitHub',
    headerDownload: '下載',
    heroEyebrow: 'macOS · Windows · 100% 離線',
    heroTitle: '一拍、<span class="mark-accent">標註<svg class="mark-swoosh" viewBox="0 0 180 18" preserveAspectRatio="none" aria-hidden="true"><path d="M4 13 C 48 4, 126 3, 176 11" fill="none" stroke="currentColor" stroke-width="4.5" stroke-linecap="round"/></svg></span>、直接貼上。',
    heroLead: 'Rust 與 GPUI 打造的極速原生截圖與區域錄影。',
    primaryMac: (v) => `下載 Mac 版 (v${v})`,
    secondaryMac: 'macOS Apple Silicon 版',
    primaryWin: (v) => `下載 Windows 版 (v${v})`,
    secondaryWin: 'Windows 版',
    showcaseAria: 'Capto 介面預覽',
    showcaseTabsAria: '切換預覽畫面',
    slide0Tab: '快速標註',
    slide1Tab: '即時取色',
    slide2Tab: 'Windows 版',
    slide0Cap: '箭頭、框線、文字與拖出 PNG，都在同一個俐落視窗完成。',
    slide1Cap: '自選顏色即時套用並存入最近使用色票，一鍵微調不中斷。',
    slide2Cap: 'Windows 同樣採用 Rust ＋ GPUI 統一介面，像素化與 JPEG 匯出一次到位。',
    slide0Alt: 'Capto macOS 編輯器與箭頭文字標註畫面',
    slide1Alt: 'Capto 自選顏色面板與即時套用效果',
    slide2Alt: 'Capto Windows 統一介面與馬賽克像素化畫面',
    miniCrosshair: '十字速拍',
    miniRecord: '區域錄影',
    s1Title: '十字速拍，一框即複製',
    s1Desc: '支援自訂全域快捷鍵與多螢幕獨立遮罩，任一螢幕立即起框。',
    s2Title: '超出邊界，自動留白',
    s2Desc: '標註超出圖片時，畫布自動向外延伸不裁切。',
    s3Title: '區域錄影，直接拖出',
    s3Desc: 'MP4 自動存檔，整條直接拖進聊天室。',
    s4Title: '過往工作，隨時還原',
    s4Desc: '自動保留最近 20 份可編輯紀錄。',
    dlHeading: '免費下載 Capto',
    dlSub: '100% 本機離線 · 內建簽章自動更新',
    yourDevice: '你的裝置',
    macMeta: 'macOS 14+ · Apple Silicon',
    dlMacBtn: '下載 Mac 版',
    winMeta: 'Win 10 / 11 · x64 免安裝',
    dlWinBtn: '下載 Windows 版',
    copyBtn: '複製',
    copiedBtn: '已複製',
    installNotes: '安裝說明',
    macSignWarn: '開發測試版：以 Apple Development 簽署，尚未完成 Apple 公證。',
    macStep1: '先正常結束現有 Capto，將 <code>Capto.app</code> 移至「應用程式」。',
    macStep2: '既有設定與恢復資料會保留在 <code>Application Support</code>。',
    macStep3: '之後可由「Capto → 檢查更新…」一鍵下載並重啟。',
    winSignWarn: '已內含執行環境，無需另裝 .NET。尚無發行者簽章，首次啟動可能顯示 SmartScreen。',
    winStep1: '若已有 Capto，先從右下角通知區右鍵選「結束」。',
    winStep2: '完整解壓至可寫入資料夾；若有舊資料，保留原本的 <code>Data</code> 資料夾。',
    winStep3: '執行最外層 <code>Capto.exe</code>，後續可由通知區檢查更新。',
    ghTitle: 'GitHub 原始碼與問題回報',
    ghBtn: '前往 GitHub',
    ghIssues: 'Issues',
    footerLangToggle: 'English',
  },
};

function resolveInitialLang() {
  const param = new URLSearchParams(window.location.search).get('lang');
  if (param && param.toLowerCase().startsWith('zh')) return 'zh-Hant';
  if (param && param.toLowerCase().startsWith('en')) return 'en';
  const saved = localStorage.getItem('capto-lang');
  if (saved === 'en' || saved === 'zh-Hant') return saved;
  return 'en';
}

let currentLang = resolveInitialLang();
let activeSlideIndex = 0;

function t(key) {
  return I18N[currentLang]?.[key] ?? I18N.en[key];
}

function updateShowcaseCaption() {
  const cap = document.getElementById('showcaseCaption');
  if (cap) cap.textContent = t(`slide${activeSlideIndex}Cap`);
}

function applyLanguage(lang, persist = true) {
  currentLang = lang === 'zh-Hant' ? 'zh-Hant' : 'en';
  if (persist) localStorage.setItem('capto-lang', currentLang);

  document.documentElement.lang = currentLang;
  document.title = t('pageTitle');
  const desc = document.querySelector('meta[name="description"]');
  if (desc) desc.setAttribute('content', t('pageDesc'));

  document.querySelectorAll('[data-i18n]').forEach((el) => {
    const val = t(el.getAttribute('data-i18n'));
    if (typeof val === 'string') el.textContent = val;
  });
  document.querySelectorAll('[data-i18n-html]').forEach((el) => {
    const val = t(el.getAttribute('data-i18n-html'));
    if (typeof val === 'string') el.innerHTML = val;
  });
  document.querySelectorAll('[data-i18n-aria]').forEach((el) => {
    const val = t(el.getAttribute('data-i18n-aria'));
    if (typeof val === 'string') el.setAttribute('aria-label', val);
  });
  document.querySelectorAll('[data-i18n-title]').forEach((el) => {
    const val = t(el.getAttribute('data-i18n-title'));
    if (typeof val === 'string') el.setAttribute('title', val);
  });
  document.querySelectorAll('[data-i18n-alt]').forEach((el) => {
    const val = t(el.getAttribute('data-i18n-alt'));
    if (typeof val === 'string') el.setAttribute('alt', val);
  });

  const switcher = document.querySelector('.lang-switch');
  if (switcher) switcher.setAttribute('data-active-lang', currentLang);
  document.querySelectorAll('.lang-btn').forEach((btn) => {
    const active = btn.getAttribute('data-lang') === currentLang;
    btn.classList.toggle('is-active', active);
    btn.setAttribute('aria-pressed', String(active));
  });

  updateShowcaseCaption();
  applyConfigAndOS();
}

function setupLanguageToggle() {
  document.querySelectorAll('.lang-btn').forEach((btn) => {
    btn.addEventListener('click', () => {
      const next = btn.getAttribute('data-lang');
      if (next && next !== currentLang) applyLanguage(next, true);
    });
  });

  document.getElementById('footerLangToggle')?.addEventListener('click', () => {
    applyLanguage(currentLang === 'en' ? 'zh-Hant' : 'en', true);
  });
}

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
  bindText('mac-version', `v${macos.version}`);
  bindText('mac-sha', macos.sha256);
  bindText('win-version', `v${windows.version}`);
  bindText('win-sha', windows.sha256);

  document.querySelectorAll('[data-bind="mac-url"]').forEach((el) => { el.href = macos.url; });
  document.querySelectorAll('[data-bind="win-url"]').forEach((el) => { el.href = windows.url; });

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
    primaryLabel.textContent = t('primaryWin')(windows.version);
    if (primaryIcon) {
      primaryIcon.innerHTML = '<path fill="currentColor" d="M3 5.5 11.2 4.3v7.3H3V5.5Zm9.3-1.3L21 3v8.6h-8.7V4.2ZM3 12.6h8.2v7.3L3 18.7v-6.1Zm9.3 0H21v8.6l-8.7-1.2v-7.4Z"/>';
    }
    secondaryBtn.href = '#download-macos';
    secondaryLabel.textContent = t('secondaryMac');
  } else if (primaryBtn && primaryLabel && secondaryBtn && secondaryLabel) {
    primaryBtn.href = macos.url;
    primaryLabel.textContent = t('primaryMac')(macos.version);
    secondaryBtn.href = '#download-windows';
    secondaryLabel.textContent = t('secondaryWin');
  }

  document.querySelectorAll('.download-card').forEach((card) => {
    const match = (isMac || isWindows) && card.getAttribute('data-platform') === detected;
    card.classList.toggle('is-recommended', match);
    const tag = card.querySelector('.rec-tag');
    if (tag) tag.hidden = !match;
  });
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

/* ---------- 3. Copy SHA-256 Buttons & Smooth Accordions ---------- */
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
      btn.textContent = t('copiedBtn');
      btn.classList.add('is-copied');
      setTimeout(() => {
        btn.textContent = t('copyBtn');
        btn.classList.remove('is-copied');
      }, 1500);
    });
  });
}

function setupAccordions() {
  document.querySelectorAll('.t-acc').forEach((acc) => {
    const trigger = acc.querySelector('.t-acc-trigger');
    trigger?.addEventListener('click', () => {
      const open = acc.getAttribute('data-open') === 'true';
      acc.setAttribute('data-open', String(!open));
      trigger.setAttribute('aria-expanded', String(!open));
    });
  });
}

/* ---------- 4. Scroll-Driven Showcase & Story Motion Engine ---------- */
function setupScrollMotion() {
  const root = document.documentElement;
  const header = document.getElementById('siteHeader');
  const track = document.getElementById('showcase');
  const showcaseShell = document.getElementById('showcaseShell');
  const slides = Array.from(document.querySelectorAll('.showcase-slide'));
  const tabs = Array.from(document.querySelectorAll('.showcase-tab'));
  const scenes = Array.from(document.querySelectorAll('.scroll-scene'));
  const captureBadge = document.getElementById('captureDimBadge');
  const expandBadge = document.getElementById('expandPxBadge');
  const reducedMotion = window.matchMedia?.('(prefers-reduced-motion: reduce)').matches;
  const slideCount = slides.length;

  function setSlide(index, localFill = 1) {
    const clamped = Math.max(0, Math.min(slideCount - 1, index));
    if (clamped !== activeSlideIndex) {
      activeSlideIndex = clamped;
      track?.setAttribute('data-active', String(clamped));
      slides.forEach((s, i) => s.classList.toggle('is-active', i === clamped));
      tabs.forEach((btn, i) => {
        const active = i === clamped;
        btn.classList.toggle('is-active', active);
        btn.setAttribute('aria-selected', String(active));
        if (!active) btn.style.setProperty('--fill', '0');
      });
      updateShowcaseCaption();
    }
    const activeTab = tabs[clamped];
    if (activeTab) activeTab.style.setProperty('--fill', localFill.toFixed(3));
  }

  // Click any showcase tab: scroll to that chapter on sticky desktop, or switch directly on mobile/reduced-motion
  tabs.forEach((btn) => {
    btn.addEventListener('click', () => {
      const idx = Number(btn.dataset.slideTarget);
      if (!track || reducedMotion || window.innerWidth <= 900) {
        setSlide(idx, 1);
        return;
      }
      const rect = track.getBoundingClientRect();
      const trackTop = rect.top + window.scrollY;
      const travel = Math.max(1, track.offsetHeight - window.innerHeight);
      const targetProgress = (idx + 0.35) / slideCount;
      window.scrollTo({
        top: Math.max(0, trackTop + travel * targetProgress - 78),
        behavior: 'smooth',
      });
    });
  });

  // Reveal observer for calm entrance text & download cards
  const reveals = document.querySelectorAll('.reveal-up');
  if (reducedMotion || !('IntersectionObserver' in window)) {
    reveals.forEach((el) => el.classList.add('is-in'));
    scenes.forEach((s) => s.style.setProperty('--p', '1'));
    setSlide(0, 1);
    return;
  }

  const io = new IntersectionObserver(
    (entries) => {
      entries.forEach((entry) => {
        if (entry.isIntersecting) {
          entry.target.classList.add('is-in');
          io.unobserve(entry.target);
        }
      });
    },
    { threshold: 0.16, rootMargin: '0px 0px -6% 0px' }
  );
  reveals.forEach((el) => io.observe(el));

  const clamp01 = (v) => Math.max(0, Math.min(1, v));
  const easeOutCubic = (x) => 1 - Math.pow(1 - x, 3);

  let ticking = false;

  function updateScroll() {
    ticking = false;
    const scrollY = window.scrollY || 0;
    const maxScroll = Math.max(1, document.documentElement.scrollHeight - window.innerHeight);
    const progress = clamp01(scrollY / maxScroll);

    root.style.setProperty('--scroll-progress', progress.toFixed(4));
    root.style.setProperty('--scroll-y', `${scrollY.toFixed(1)}px`);
    header?.classList.toggle('is-scrolled', scrollY > 12);

    const vh = window.innerHeight || 800;

    // 3D perspective lift & sticky slide switching on desktop
    if (track && showcaseShell) {
      const rect = track.getBoundingClientRect();
      const entry = clamp01((vh * 0.92 - rect.top) / (vh * 0.52));
      const easedEntry = easeOutCubic(entry);
      const tilt = (1 - easedEntry) * 5.5;
      const scale = 0.965 + easedEntry * 0.035;
      const lift = (1 - easedEntry) * 14;
      showcaseShell.style.setProperty('--wb-tilt', `${tilt.toFixed(2)}deg`);
      showcaseShell.style.setProperty('--wb-scale', scale.toFixed(4));
      showcaseShell.style.setProperty('--wb-lift', `${lift.toFixed(1)}px`);

      if (window.innerWidth > 900) {
        const travel = Math.max(1, track.offsetHeight - vh);
        const sp = clamp01((-rect.top + 78) / travel);
        const scaled = sp * slideCount;
        const idx = Math.min(slideCount - 1, Math.floor(scaled));
        const localFill = clamp01(scaled - idx);
        setSlide(idx, idx === slideCount - 1 && sp >= 0.99 ? 1 : Math.max(0.12, localFill));
      } else {
        setSlide(activeSlideIndex, 1);
      }
    }

    // Scrub each kinetic story scene continuously with viewport travel
    for (const scene of scenes) {
      const rect = scene.getBoundingClientRect();
      const raw = clamp01((vh * 0.88 - rect.top) / (vh * 0.56));
      const p = easeOutCubic(raw);
      scene.style.setProperty('--p', p.toFixed(4));

      const kind = scene.dataset.scene;
      if (kind === 'capture' && captureBadge) {
        const w = Math.round(420 + p * 860);
        const h = Math.round(260 + p * 540);
        captureBadge.textContent = `${w} × ${h}`;
      } else if (kind === 'expand' && expandBadge) {
        const px = Math.round(p * 240);
        expandBadge.textContent = `+${px} px`;
      }
    }
  }

  function requestUpdate() {
    if (!ticking) {
      ticking = true;
      requestAnimationFrame(updateScroll);
    }
  }

  window.addEventListener('scroll', requestUpdate, { passive: true });
  window.addEventListener('resize', requestUpdate, { passive: true });
  updateScroll();

  // Interactive shutter flash on 01 / CAPTURE click
  const captureScreen = document.querySelector('#captureStage .mini-screen');
  captureScreen?.addEventListener('click', () => {
    captureScreen.classList.remove('is-flashing');
    void captureScreen.offsetWidth;
    captureScreen.classList.add('is-flashing');
  });
}

setupLanguageToggle();
applyLanguage(currentLang, false);
syncLatestGitHubRelease();
setupTheme();
setupShaCopy();
setupAccordions();
setupScrollMotion();
