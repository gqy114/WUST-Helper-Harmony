import assert from 'node:assert/strict';
import { createCipheriv, createDecipheriv, randomBytes } from 'node:crypto';
import { readFile } from 'node:fs/promises';
import { stripTypeScriptTypes } from 'node:module';
import { test } from 'node:test';
import { createContext, SourceTextModule, SyntheticModule } from 'node:vm';

async function load(path, imports) {
  const source = await readFile(new URL('../entry/src/main/ets/' + path, import.meta.url), 'utf8');
  const context = createContext({});
  const module = new SourceTextModule(stripTypeScriptTypes(source, { mode: 'transform' }), { context });
  await module.link(name => {
    const binding = imports[name];
    assert.ok(binding, name);
    return new SyntheticModule(Object.keys(binding), function () {
      for (const [key, value] of Object.entries(binding)) this.setExport(key, value);
    }, { context });
  });
  await module.evaluate();
  return module.namespace;
}

test('作业凭据只保留必需字段，长 Cookie 加密存盘，切号后旧任务不能写入', async () => {
  let epoch = 0;
  let sid = 'A';
  const prefs = new Map();
  const vault = new Map();
  const spec = { supported: true, requiredCookies: ['PTASession'] };
  const app = {
    getSessionEpoch: () => epoch,
    isSessionCurrent: value => value === epoch,
    getStudentId: async () => sid,
    getIsLogin: async () => Boolean(sid),
    getSettingString: async key => prefs.get(key) ?? '',
    setSettingString: async (key, value) => prefs.set(key, value),
  };
  const { HomeworkStore } = await load('service/HomeworkStore.ets', {
    '../store/AppStorage': { AppStorage: { getInstance: () => app } },
    '../store/CredentialVault': { CredentialVault: {
      read: async key => vault.get(key) ?? '',
      write: async (key, value) => value ? vault.set(key, value) : vault.delete(key),
    } },
    '../net/DeviceLoginCrypto': {
      randomBytes,
      base64Encode: value => Buffer.from(value).toString('base64'),
      base64Decode: value => Buffer.from(value, 'base64'),
      async aesGcmEncrypt(key, nonce, aad, value) {
        const cipher = createCipheriv('aes-256-gcm', key, nonce).setAAD(Buffer.from(aad));
        return Buffer.concat([cipher.update(value), cipher.final(), cipher.getAuthTag()]);
      },
      async aesGcmDecrypt(key, nonce, aad, data) {
        const decipher = createDecipheriv('aes-256-gcm', key, nonce).setAAD(Buffer.from(aad));
        decipher.setAuthTag(data.subarray(-16));
        return Buffer.concat([decipher.update(data.subarray(0, -16)), decipher.final()]).toString();
      },
    },
    '../model/HomeworkModels': {
      HomeworkSnapshot: class {}, PlatformSyncState: class {}, CourseItem: class {}, TaskItem: class {},
      parseSnapshot: JSON.parse, snapshotToJson: JSON.stringify, normalizeSnapshot: value => value,
      clearPlatformData: value => value, findPlatform: () => spec,
      PLATFORM_CHAOXING: 'chaoxing', PLATFORM_PTA: 'pta', KIND_WORK: 'work', KIND_EXAM: 'exam',
    },
  });
  const store = HomeworkStore.getInstance();
  const a = await store.currentAccount();
  const cookie = 'fixture-cookie-'.repeat(120);
  await Promise.all([
    store.saveCookies(a, 'pta', { PTASession: 'older' }),
    store.saveCookies(a, 'pta', { PTASession: cookie, extra: 'discard' }),
  ]);
  assert.match(prefs.get('homeworkCookies:A:pta'), /^v1:/);
  assert.doesNotMatch(prefs.get('homeworkCookies:A:pta'), /fixture-cookie|discard/);
  assert.equal(vault.get('homeworkCookies:A:pta').length, 44);
  assert.deepEqual(Object.entries(await store.loadCookies(a, 'pta')), [['PTASession', cookie]]);
  store.queueSync(a, 'pta');
  sid = 'B';
  epoch++;
  const b = await store.currentAccount();
  assert.equal(store.takePendingSync(b), '');
  await store.saveSnapshot(a, { items: ['old'] });
  await store.saveCookies(a, 'pta', {});
  assert.equal(prefs.has('homeworkSnapshot:A'), false);
  assert.equal(prefs.has('homeworkSnapshot:B'), false);
  assert.deepEqual(Object.entries(await store.loadCookies(b, 'pta')), []);
  sid = '';
  assert.equal(await store.currentAccount(), null);
});

test('学习平台网络层仅跟随同平台 HTTPS 跳转', async () => {
  const calls = [];
  const { HomeworkHttp } = await load('net/HomeworkHttp.ets', {
    '@kit.ArkTS': { url: { URL } },
    '../service/homework/ImportTypes': { MOBILE_USER_AGENT: 'fixture' },
    '@kit.NetworkKit': { http: {
      RequestMethod: { GET: 'GET', POST: 'POST' }, HttpDataType: { STRING: 'string' },
      createHttp: () => ({
        destroy() {},
        async request(target, options) {
          calls.push({ target, options });
          if (target.endsWith('/begin')) return { responseCode: 302, header: { location: '/continue' } };
          if (target.endsWith('/offsite')) {
            return { responseCode: 302, header: { location: 'https://example.test/next' } };
          }
          return { responseCode: 200, result: 'ok' };
        },
      }),
    } },
  });
  const session = new HomeworkHttp({ PTASession: 'fixture' }, 'pintia.cn');
  assert.equal((await session.get('https://pintia.cn/begin')).body, 'ok');
  await assert.rejects(session.get('https://pintia.cn/offsite'));
  assert.deepEqual(calls.map(call => call.target), [
    'https://pintia.cn/begin', 'https://pintia.cn/continue', 'https://pintia.cn/offsite',
  ]);
  assert.ok(calls.every(({ options }) => options.maxRedirects === 0 && !options.usingProxy));
});
