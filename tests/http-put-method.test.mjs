// HttpRequest 新增 PUT：志愿个人信息保存需要使用 PUT + JSON（与安卓端一致）。
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { stripTypeScriptTypes } from 'node:module';
import { createContext, SourceTextModule, SyntheticModule } from 'node:vm';

const source = await readFile(new URL('../entry/src/main/ets/net/HttpRequest.ts', import.meta.url), 'utf8');

async function loadHttpRequest() {
  const calls = [];
  const context = createContext({ console, JSON, URL, encodeURIComponent });
  const network = new SyntheticModule(['http'], function () {
    this.setExport('http', {
      HttpDataType: { STRING: 0 },
      RequestMethod: { GET: 'GET', POST: 'POST', PUT: 'PUT' },
      createHttp: () => ({
        async request(url, options) {
          calls.push({ url, options });
          return { responseCode: 200, result: JSON.stringify({ code: 0, msg: 'ok' }) };
        },
        destroy() {},
      }),
    });
  }, { context });
  const storage = new SyntheticModule(['AppStorage'], function () {
    this.setExport('AppStorage', { getInstance: () => ({ getSettingBool: async () => false }) });
  }, { context });
  const mod = new SourceTextModule(stripTypeScriptTypes(source, { mode: 'transform' }), { context });
  await mod.link((name) => {
    if (name === '@kit.NetworkKit') return network;
    if (name === '../store/AppStorage') return storage;
    throw new Error('Unexpected import ' + name);
  });
  await mod.evaluate();
  return { HttpRequest: mod.namespace.HttpRequest, calls };
}

test('HttpRequest 把 PUT 方法传给 NetworkKit，并携带 rawBody', async () => {
  const { HttpRequest, calls } = await loadHttpRequest();
  const body = JSON.stringify({ phone: '13900000000', dormitoryHouseNum: 305 });
  const result = await HttpRequest.request(
    'https://lyzyy.love:8081/api/v1/volunteer/volunteer/public/personInfo', 'PUT', {
      headers: { token: 'vol-token', Accept: 'application/json' },
      rawBody: body,
      secure: true,
    });
  assert.equal(result.data.code, 0);
  assert.equal(calls.length, 1);
  assert.equal(calls[0].options.method, 'PUT');
  assert.equal(calls[0].options.extraData, body);
  assert.equal(calls[0].options.header['Content-Type'], 'application/json');
  assert.equal(calls[0].options.header.token, 'vol-token');
});

test('GET 与 POST 的方法映射保持不变', async () => {
  const { HttpRequest, calls } = await loadHttpRequest();
  await HttpRequest.get('https://lyzyy.love:8081/api/test', { Accept: 'application/json' });
  await HttpRequest.postJson('https://lyzyy.love:8081/api/test', { a: '1' }, { Accept: 'application/json' });
  assert.deepEqual(calls.map((call) => call.options.method), ['GET', 'POST']);
});

test('所有通用请求带响应体上限，特殊接口可以显式收紧上限', async () => {
  const { HttpRequest, calls } = await loadHttpRequest();
  await HttpRequest.get('https://lyzyy.love:8081/api/default');
  await HttpRequest.request('https://lyzyy.love:8081/api/small', 'GET', {
    maxResponseBytes: 64 * 1024,
    readTimeoutMs: 5000,
  });
  assert.equal(calls[0].options.maxLimit, 8 * 1024 * 1024);
  assert.equal(calls[0].options.connectTimeout, 10_000);
  assert.equal(calls[0].options.readTimeout, 20_000);
  assert.equal(calls[1].options.maxLimit, 64 * 1024);
  assert.equal(calls[1].options.readTimeout, 5000);
});
