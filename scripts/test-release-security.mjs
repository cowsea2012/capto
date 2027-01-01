import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { generateKeyPairSync, constants, sign } from 'node:crypto';
import { runInNewContext } from 'node:vm';

const read = path => readFileSync(new URL('../' + path, import.meta.url), 'utf8');
const source = read('site/app.js').split('/* ---------- 1. Metadata')[0];
const { verifiedDownloads, CAPTO_PUBLIC_KEY, CAPTO_CONFIG } = runInNewContext(
  source + '\n({ verifiedDownloads, CAPTO_PUBLIC_KEY, CAPTO_CONFIG })', { crypto, atob, TextEncoder });
const { privateKey, publicKey } = generateKeyPairSync('rsa', { modulusLength: 3072 });
const spki = publicKey.export({ type: 'spki', format: 'der' }).toString('base64');

function fixture(version = '1.2.3') {
  const hashes = ['a'.repeat(64), 'b'.repeat(64)];
  const message = Buffer.from(['capto-downloads-v1', version, ...hashes].join(' '));
  const signature = sign('sha256', message, { key: privateKey, padding: constants.RSA_PKCS1_PSS_PADDING, saltLength: 32 });
  const names = [`Capto-mac-${version}-arm64.zip`, `Capto-win-${version}-Portable.zip`];
  return {
    tag_name: 'v' + version, immutable: true,
    body: `notes\n\n<!-- capto-downloads-v1 ${signature.toString('base64')} -->`,
    assets: names.map((name, i) => ({ name, digest: 'sha256:' + hashes[i],
      browser_download_url: CAPTO_CONFIG.allowedDownloadPrefix + 'v' + version + '/' + name })),
  };
}

test('published site pins the same SPKI as the update client', () => {
  assert.equal(CAPTO_PUBLIC_KEY, read('windows/config/release-public-key.pem').trim().split('\n').slice(1,-1).join(''));
});
test('signed pair, key binding and version comparison', async () => {
  const release = fixture();
  assert.equal((await verifiedDownloads(release, spki)).windows.sha256, 'b'.repeat(64));
  assert.equal(await verifiedDownloads(release), undefined);
  assert.equal(await verifiedDownloads(fixture('0.1.9'), spki), undefined);
});
test('ignore mutable, incomplete, misdirected or altered downloads', async () => {
  const release = fixture();
  for (const edit of [
    r => { r.immutable = false; }, r => { r.prerelease = true; }, r => { r.body = ''; },
    r => { r.assets.pop(); }, r => { r.assets.push(r.assets[0]); },
    r => { delete r.assets[0].digest; }, r => { r.assets[1].digest = r.assets[0].digest; },
    r => { r.assets[0].browser_download_url += '?other'; }, r => { r.tag_name = 'v1.4.0'; },
  ]) {
    const modified = structuredClone(release);
    edit(modified);
    assert.equal(await verifiedDownloads(modified, spki), undefined);
  }
});
