import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { test } from 'node:test';

test('仓库构建配置不再包含发布签名凭据或个人路径', async () => {
  const profile = await readFile(new URL('../build-profile.json5', import.meta.url), 'utf8');
  assert.doesNotMatch(profile, /storePassword|keyPassword|release-keystore|release-profile|release-cert/);
  assert.doesNotMatch(profile, /[A-Za-z]:[\\/]/);

  const ignore = await readFile(new URL('../.gitignore', import.meta.url), 'utf8');
  const ignored = new Set(ignore.split(/\r?\n/));
  for (const suffix of ['/*.p12', '/*.p7b', '/*.cer', '/*.jks', '/*.keystore', '/signing/']) {
    assert.ok(ignored.has(suffix), `${suffix} 未加入 .gitignore`);
  }
});
