import test from 'node:test';
import assert from 'node:assert/strict';
import worker from './worker.mjs';

function env(entries = {}) {
  const calls = [];
  const read = async key => {
    calls.push(key);
    if (!(key in entries)) return null;
    const body = entries[key];
    return { body, size: Buffer.byteLength(body), httpEtag: '"test"', json: async () => JSON.parse(body) };
  };
  return { RELEASES: { get: read, head: read }, calls };
}
const latest = JSON.stringify({ version: '0.1.4', sha256: 'a'.repeat(64) });
const request = (path, options) => new Request('https://capto.update.kenlao.net' + path, options);

test('only readonly public paths are served', async () => {
  const store = env();
  for (const path of ['/windows/latest.json', '/Data/settings.json', '/windows/%2e%2e/secret', '/windows/releases/no/key', '/windows/release-public-key.pem']) assert.equal((await worker.fetch(request(path), store)).status, 404);
  assert.equal((await worker.fetch(request('/', { method: 'POST' }), store)).status, 405);
  assert.deepEqual(store.calls, []);
});
test('metadata comes from one selected release and is never cached', async () => {
  const store = env({ 'windows/latest.json': latest, 'windows/releases/0.1.4/releases.win.json': '{"Assets":[]}' });
  const response = await worker.fetch(request('/windows/releases.win.json'), store);
  assert.equal(response.status, 200); assert.equal(response.headers.get('cache-control'), 'no-store');
  assert.equal(await response.text(), '{"Assets":[]}');
});
test('previous versions are not served even when their R2 objects still exist', async () => {
  const store = env({ 'windows/latest.json': latest, 'macos/latest.json': latest, 'windows/packages/Capto-0.1.2-full.nupkg': 'old-package' });
  for (const path of ['/windows/Capto-0.1.2-full.nupkg','/windows/Capto-win-0.1.2-Portable.zip','/macos/Capto-mac-0.1.2-arm64.zip','/windows/releases/0.1.2/releases.win.json','/macos/releases/0.1.2/appcast.xml']) {
    for (const method of ['GET','HEAD']) assert.equal((await worker.fetch(request(path,{method}),store)).status,404);
  }
  assert.ok(store.calls.every(key=>key.endsWith('/latest.json')));
});
test('download HEAD and etag preserve metadata without a response body', async () => {
  const store = env({ 'windows/latest.json': latest, 'windows/packages/Capto-win-0.1.4-Portable.zip': 'zip' });
  const response = await worker.fetch(request('/windows/Capto-win-0.1.4-Portable.zip', { method: 'HEAD' }), store);
  assert.equal(response.headers.get('content-length'), '3'); assert.equal(await response.text(), '');
  assert.equal((await worker.fetch(request('/windows/Capto-win-0.1.4-Portable.zip', { headers: { 'If-None-Match': '"test"' } }), store)).status, 304);
});
test('unpublished or malformed release fails closed', async () => {
  assert.equal((await worker.fetch(request('/'), env())).status, 503);
  assert.equal((await worker.fetch(request('/'), env({ 'windows/latest.json': '{"version":"<script>","sha256":"bad"}' }))).status, 503);
});
test('homepage download and hash match the release pointer', async () => {
  const response = await worker.fetch(request('/'), env({ 'windows/latest.json': latest }));
  assert.equal(response.status, 200);
  const html = await response.text(); assert.match(html, /Capto-win-0\.1\.4-Portable\.zip/); assert.ok(html.includes('a'.repeat(64)));
});
test('Mac appcast serves exact signed bytes independently of Windows pointer', async () => {
  const store = env({ 'windows/latest.json': latest, 'macos/latest.json': JSON.stringify({ version: '0.1.5', sha256: 'b'.repeat(64) }), 'macos/releases/0.1.5/appcast.xml': '<rss>signed bytes</rss>' });
  const response = await worker.fetch(request('/macos/appcast.xml'), store);
  assert.equal(response.status, 200); assert.equal(await response.text(), '<rss>signed bytes</rss>');
  assert.equal(response.headers.get('cache-control'), 'no-store'); assert.match(response.headers.get('content-type'), /rss\+xml/);
  const html = await (await worker.fetch(request('/'), store)).text();
  assert.ok(html.includes('Capto-mac-0.1.5-arm64.zip')); assert.ok(html.includes('Capto-win-0.1.4-Portable.zip'));
});
test('Mac package is immutable; unavailable feed or internal paths are not public', async () => {
  const store = env({ 'macos/latest.json': JSON.stringify({ version:'0.1.5',sha256:'b'.repeat(64) }), 'macos/packages/Capto-mac-0.1.5-arm64.zip': 'mac-zip' });
  const response = await worker.fetch(request('/macos/Capto-mac-0.1.5-arm64.zip'), store);
  assert.equal(await response.text(), 'mac-zip'); assert.match(response.headers.get('cache-control'), /immutable/);
  assert.equal((await worker.fetch(request('/macos/appcast.xml'), env())).status, 503);
  assert.equal((await worker.fetch(request('/macos/latest.json'), store)).status, 404);
});

test('current versioned update resources remain available', async () => {
  const store = env({'windows/latest.json':latest, 'macos/latest.json':latest,
    'windows/packages/Capto-0.1.4-full.nupkg':'full',
    'windows/releases/0.1.4/capto-manifest.sig':'signed',
    'macos/releases/0.1.4/appcast.xml':'feed'});
  for (const [path,expected] of [['/windows/Capto-0.1.4-full.nupkg','full'],['/windows/releases/0.1.4/capto-manifest.sig','signed'],['/macos/releases/0.1.4/appcast.xml','feed']]) {
    const result=await worker.fetch(request(path),store);
    assert.equal(await result.text(),expected);
    assert.match(result.headers.get('cache-control'),/immutable/);
  }
});
