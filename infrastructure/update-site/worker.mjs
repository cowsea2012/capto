const versionPattern = /^\d+\.\d+\.\d+$/;
const metadataNames = new Set(['capto-manifest.json', 'capto-manifest.sig', 'releases.win.json']);
const packagePattern = /^Capto(?:-\d+\.\d+\.\d+-full\.nupkg|-win-\d+\.\d+\.\d+-Portable\.zip)$/;
const macPackagePattern = /^Capto-mac-\d+\.\d+\.\d+-arm64\.zip$/;
const safety = { 'X-Content-Type-Options': 'nosniff', 'Referrer-Policy': 'no-referrer' };

async function current(bucket, platform = 'windows') {
  const object = await bucket.get(`${platform}/latest.json`);
  if (!object) return null;
  const release = await object.json();
  if (typeof release.version !== "string" || typeof release.sha256 !== "string" || !versionPattern.test(release.version) || !/^[a-f0-9]{64}$/.test(release.sha256)) throw new Error('Invalid release pointer');
  return release;
}

function page(release, macRelease) {
  const version = release?.version;
  return `<!doctype html><html lang="zh-Hant"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>Capto · Mac 與 Windows 下載</title>
<style>:root{color-scheme:light dark;font-family:system-ui,sans-serif}body{max-width:680px;margin:12vh auto;padding:24px;line-height:1.75}h1{font-size:44px;line-height:1.2}a{color:inherit}a.download{display:inline-block;background:#1762d8;color:white;padding:12px 24px;border-radius:8px;text-decoration:none;font-weight:600}small{display:block;opacity:.75}code{overflow-wrap:anywhere}li{margin:10px 0}</style>
<main><small>截圖・標註・分享</small><h1>Capto</h1>
${macRelease ? `<h2>Mac ${macRelease.version}</h2><p>macOS 14 或以上 · Apple Silicon</p><p><a class="download" href="/macos/Capto-mac-${macRelease.version}-arm64.zip">下載 Mac 版</a></p><small>開發測試版：Apple Development 簽署，尚未完成 Apple 公證。</small><p>先正常結束現有 Capto，將解壓後的 Capto.app 放到 Applications。現有設定與恢復資料保留在 Application Support。首次需手動換上此版；之後從「Capto → 檢查更新…」下載並安裝重啟。更新前會保存目前工作。</p><small>ZIP SHA-256：<code>${macRelease.sha256}</code></small><hr>` : ''}
<h2>Windows</h2><p>Windows 10 22H2／Windows 11 · x64 · Portable</p>
${version ? `<p><a class="download" href="/windows/Capto-win-${version}-Portable.zip">下載 Capto ${version}（Rust＋GPUI）</a></p>
<small>已包含執行環境，無需另裝 .NET。此版本尚無 Windows 發行者簽章，首次啟動可能出現 SmartScreen 提示。</small>
<small>ZIP SHA-256：<code>${release.sha256}</code></small>
<h2>開始使用</h2><ol><li>若已有 Capto，請先儲存工作，再從右下角通知區圖示選「結束」。按 X 只會隱藏視窗。</li><li>將 ZIP 完整解壓到可寫入的新資料夾。如有舊版工作，請先備份並把原來的 <code>Data</code> 資料夾複製到新資料夾。</li><li>執行最外層的 <code>Capto.exe</code>。保留 <code>Update.exe</code>、<code>current</code> 和 <code>Data</code>。</li></ol>
<h2>之後如何更新</h2><p>啟動時會自動檢查更新。也可在通知區右鍵點選 Capto 圖示，選「檢查或繼續更新…」。有新版時，確認後才下載及安裝。</p>` : '<p>正在準備首個版本，請稍後再試。</p>'}
</main></html>`;
}

export default {
  async fetch(request, env) {
    if (!['GET', 'HEAD'].includes(request.method)) return new Response('Method not allowed', { status: 405, headers: { ...safety, Allow: 'GET, HEAD' } });
    const url = new URL(request.url);
    if (url.protocol !== 'https:') return Response.redirect(`https://${url.host}${url.pathname}${url.search}`, 308);
    const path = url.pathname;
    try {
      if (path === '/') {
        const [release, macRelease] = await Promise.all([current(env.RELEASES), current(env.RELEASES, 'macos')]);
        return new Response(request.method === 'HEAD' ? null : page(release, macRelease), { status: release || macRelease ? 200 : 503, headers: { ...safety, 'Content-Type': 'text/html; charset=utf-8', 'Cache-Control': 'no-store', 'Content-Security-Policy': "default-src 'none'; style-src 'unsafe-inline'; base-uri 'none'; frame-ancestors 'none'" } });
      }
      let key, immutable = false;
      const parts = path.split('/');
      if (parts.length === 3 && parts[1] === 'windows' && packagePattern.test(parts[2])) {
        key = `windows/packages/${parts[2]}`; immutable = true;
      } else if (parts.length === 3 && parts[1] === 'macos' && macPackagePattern.test(parts[2])) {
        key = `macos/packages/${parts[2]}`; immutable = true;
      } else if (path === '/macos/appcast.xml') {
        const release = await current(env.RELEASES, 'macos');
        if (!release) return new Response('Release unavailable', { status: 503, headers: { ...safety, 'Cache-Control': 'no-store' } });
        key = `macos/releases/${release.version}/appcast.xml`;
      } else if (parts.length === 5 && parts[1] === 'macos' && parts[2] === 'releases' && versionPattern.test(parts[3]) && parts[4] === 'appcast.xml') {
        key = path.slice(1); immutable = true;
      } else if (parts.length === 3 && parts[1] === 'windows' && metadataNames.has(parts[2])) {
        const release = await current(env.RELEASES);
        if (!release) return new Response('Release unavailable', { status: 503, headers: { ...safety, 'Cache-Control': 'no-store' } });
        key = `windows/releases/${release.version}/${parts[2]}`;
      } else if (parts.length === 5 && parts[1] === 'windows' && parts[2] === 'releases' && versionPattern.test(parts[3]) && metadataNames.has(parts[4])) {
        key = path.slice(1); immutable = true;
      } else return new Response('Not found', { status: 404, headers: safety });
      // Historical objects stay private even when a previous download URL is known.
      if (immutable) {
        const selected = await current(env.RELEASES, parts[1]);
        const requested = parts.length === 5 ? parts[3] : parts[2].match(/\d+\.\d+\.\d+/)[0];
        if (requested !== selected?.version) return new Response('Not found', { status: 404, headers: { ...safety, 'Cache-Control': 'no-store' } });
      }
      const object = request.method === 'HEAD' ? await env.RELEASES.head(key) : await env.RELEASES.get(key);
      if (!object) return new Response('Not found', { status: 404, headers: { ...safety, 'Cache-Control': 'no-store' } });
      const headers = new Headers(safety);
      headers.set('Content-Type', key.endsWith('.xml') ? 'application/rss+xml; charset=utf-8' : key.endsWith('.json') ? 'application/json' : key.endsWith('.zip') ? 'application/zip' : 'application/octet-stream');
      headers.set('Cache-Control', immutable ? 'public, max-age=31536000, immutable' : 'no-store');
      headers.set('ETag', object.httpEtag);
      headers.set('Content-Length', String(object.size));
      if (key.endsWith('.zip')) headers.set('Content-Disposition', `attachment; filename="${parts.at(-1)}"`);
      if (request.headers.get('If-None-Match') === object.httpEtag) return new Response(null, { status: 304, headers });
      return new Response(request.method === 'HEAD' ? null : object.body, { headers });
    } catch {
      return new Response('Release temporarily unavailable', { status: 503, headers: { ...safety, 'Cache-Control': 'no-store' } });
    }
  }
};
