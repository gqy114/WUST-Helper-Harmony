import { createContext, SourceTextModule, SyntheticModule } from 'node:vm';
import { createPublicKey, generateKeyPairSync, sign, verify } from 'node:crypto';
import { stripTypeScriptTypes } from 'node:module';
import { readFile } from 'node:fs/promises';
import { test } from 'node:test';
import assert from 'node:assert/strict';

test('签名教务域名策略验签，拒绝篡改、过期与非学校域名', async () => {
  const { publicKey, privateKey } = generateKeyPairSync('ec', { namedCurve: 'prime256v1' });
  const fixtureKey = publicKey.export({ type: 'spki', format: 'der' }).toString('base64');
  const raw = await readFile(new URL('../entry/src/main/ets/net/RelayPolicy.ts', import.meta.url), 'utf8');
  const code = stripTypeScriptTypes(raw.replace(/'MFkw[A-Za-z0-9+/=]+'/, JSON.stringify(fixtureKey)), { mode: 'transform' });
  const context = createContext({});
  const module = new SourceTextModule(code, { context });
  const imports = {
    '@kit.ArkTS': { url: { URL } },
    '@kit.NetworkKit': { http: {} },
    '@kit.CryptoArchitectureKit': { cryptoFramework: {
      createAsyKeyGenerator: () => ({
        convertKey: async blob => ({ pubKey: createPublicKey({ key: blob.data, type: 'spki', format: 'der' }) }),
      }),
      createVerify: () => {
        let pub;
        return { init: async key => { pub = key; }, verify: async (data, sig) => verify('sha256', data.data, pub, sig.data) };
      },
    } },
    '../store/AppStorage': { AppStorage: {} },
    './DeviceLoginCrypto': { base64Decode: input => Buffer.from(input, 'base64'), stringToBytes: input => Buffer.from(input) },
  };
  await module.link(path => {
    const binding = imports[path];
    return new SyntheticModule(Object.keys(binding), function () {
      for (const [key, value] of Object.entries(binding)) this.setExport(key, value);
    }, { context });
  });
  await module.evaluate();
  const { verifyRelayPolicy, DEFAULT_RELAY_POLICY } = module.namespace;
  const now = Math.floor(Date.now() / 1000);
  const config = { version: 1, issued_at: now - 60, expires_at: now + 3600,
    allowed_hosts: ['auth.wust.edu.cn', 'teaching.wust.edu.cn'], campus_hosts: ['teaching.wust.edu.cn'] };
  const signed = data => {
    const relayPolicy = JSON.stringify(data);
    return { relayPolicy, relayPolicySig: sign('sha256', Buffer.from(relayPolicy), privateKey).toString('base64') };
  };
  const envelope = signed(config);
  const policy = await verifyRelayPolicy(envelope, now);
  assert.ok(policy?.supportsRaw());
  assert.equal(policy.allowed('https://teaching.wust.edu.cn/path').hostname, 'teaching.wust.edu.cn');
  assert.equal(policy.campus('teaching.wust.edu.cn'), true);
  for (const target of ['https://other.wust.edu.cn/', 'http://teaching.wust.edu.cn/', 'https://x@teaching.wust.edu.cn/',
    'https://teaching.wust.edu.cn:444/', 'https://teaching.wust.edu.cn.example.net/']) {
    assert.equal(policy.allowed(target), undefined, target);
  }
  assert.equal(await verifyRelayPolicy(envelope, config.expires_at), undefined);
  assert.equal(await verifyRelayPolicy({ ...envelope, relayPolicy: envelope.relayPolicy + ' ' }, now), undefined);
  assert.equal(await verifyRelayPolicy(signed({ ...config, allowed_hosts: ['example.net'] }), now), undefined);
  assert.equal(await verifyRelayPolicy(signed({ ...config, campus_hosts: ['other.wust.edu.cn'] }), now), undefined);
  assert.equal(DEFAULT_RELAY_POLICY.supportsRaw(), false);
});
