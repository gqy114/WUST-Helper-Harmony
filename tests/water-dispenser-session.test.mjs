// 饮水机（慧生活798）使用独立会话令牌，不能读写 WUST 的 appAuthAccessToken。
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { stripTypeScriptTypes } from 'node:module';
import { createContext, SourceTextModule, SyntheticModule } from 'node:vm';

const source = (path) => readFile(new URL(`../entry/src/main/ets/${path}`, import.meta.url), 'utf8');

async function loadWaterApi(handler = async () => '{}', status = 200) {
  const calls = [];
  const context = createContext({ console, encodeURIComponent, JSON, Date });
  const http = new SyntheticModule(['HttpRequest'], function () {
    this.setExport('HttpRequest', {
      async postJson(url, body, headers) { return { response: { responseCode: status }, data: await handler(url, headers) }; },
      async get(url, headers) {
        calls.push({ url, headers });
        return { data: '{}' };
      },
    });
  }, { context });
  const storage = new SyntheticModule(['AppStorage'], function () {
    this.setExport('AppStorage', {
      getInstance: () => ({
        async getWaterDispenserToken() { return ' water-token '; },
        async getAppAuthAccessToken() { throw new Error('must not read WUST AppAuth token'); },
      }),
    });
  }, { context });
  const mod = new SourceTextModule(stripTypeScriptTypes(await source('net/WaterDispenserApi.ets')), { context });
  await mod.link((name) => {
    if (name === './HttpRequest') return http;
    if (name === '../store/AppStorage') return storage;
    throw new Error('unexpected import ' + name);
  });
  await mod.evaluate();
  return { api: mod.namespace.WaterDispenserApi, calls };
}

test('饮水机接口使用独立 token，不读取 WUST AppAuth', async () => {
  const { api, calls } = await loadWaterApi();
  await api.useQr('qr-id');
  assert.equal(calls.length, 1);
  assert.equal(calls[0].headers.Authorization, 'water-token');
  assert.match(calls[0].url, /i\.ilife798\.com/);
});

test('饮水机页面只写自己的令牌，没解析到 token 不能算登录成功', async () => {
  const page = await source('pages/main/WaterDispenserPage.ets');
  assert.match(page, /getWaterDispenserToken\(\)/, '页面未读取饮水机自己的 token');
  assert.match(page, /setWaterDispenserToken\(token\)/, '登录成功后未写入饮水机 token');
  assert.doesNotMatch(page, /setAppAuthAccessToken/, '仍然覆盖 WUST AppAuth token');
  assert.match(page, /private async restoreLogin\(\): Promise<void>/, '重新进入页面没有恢复饮水机登录态');
});

test('AppStorage 提供独立饮水机令牌读写方法', async () => {
  const store = await source('store/AppStorage.ts');
  assert.match(store, /async getWaterDispenserToken\(\): Promise<string> \{ return this\.getStr\('waterDispenserToken'\); \}/);
  assert.match(store, /async setWaterDispenserToken\(v: string\): Promise<void> \{ return this\.putStr\('waterDispenserToken', v\); \}/);
  assert.match(store, /await this\.putStr\('waterDispenserToken', ''\);/, '退出/切号时应清理饮水机令牌');
});

test('登录兼容已解析对象和 JSON，并拒绝 HTTP 错误或缺少令牌', async () => {
  for (const data of [{ data: { token: 'fixture-token' } }, '{"token":"fixture-token"}']) {
    const { api } = await loadWaterApi(async () => data);
    assert.equal(await api.login('fixture-phone', 'fixture-code'), 'fixture-token');
  }
  const missing = await loadWaterApi(async () => ({}));
  await assert.rejects(missing.api.login('fixture-phone', 'fixture-code'), /缺少令牌/);
  const rejected = await loadWaterApi(async () => ({ token: 'fixture-token' }), 500);
  await assert.rejects(rejected.api.login('fixture-phone', 'fixture-code'), /请求失败/);
});
