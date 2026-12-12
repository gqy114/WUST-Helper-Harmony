// 校园社区评论区发图：接口带 images、页面按板块限制、先上传后发表。
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { stripTypeScriptTypes } from 'node:module';
import { createContext, SourceTextModule, SyntheticModule } from 'node:vm';

const source = (path) => readFile(new URL(`../entry/src/main/ets/${path}`, import.meta.url), 'utf8');

async function loadApi() {
  const calls = [];
  const context = createContext({ console, encodeURIComponent, JSON });
  const http = new SyntheticModule(['HttpRequest', 'RequestResult'], function () {
    this.setExport('RequestResult', undefined);
    this.setExport('HttpRequest', {
      async get() { return { response: { responseCode: 200 }, data: { code: 200, data: [] } }; },
      async postJson(url, body) {
        calls.push({ url, body });
        return { response: { responseCode: 200 }, data: { code: 200, data: {} } };
      },
    });
  });
  const storage = new SyntheticModule(['AppStorage'], function () {
    this.setExport('AppStorage', { getInstance: () => ({ getAppAuthAccessToken: async () => 'token' }) });
  });
  const mod = new SourceTextModule(stripTypeScriptTypes(await source('net/CampusWallApi.ets')));
  await mod.link((name) => {
    if (name === './HttpRequest') return http;
    if (name === '../store/AppStorage') return storage;
    throw new Error('unexpected import ' + name);
  });
  await mod.evaluate();
  return { api: mod.namespace.CampusWallApi, calls };
}

test('留言接口把图片地址以 JSON 字符串提交给后端', async () => {
  const { api, calls } = await loadApi();
  await api.reply(12, '这张图能看到吗', ['https://oss.example/a.jpg', 'https://oss.example/b.png']);
  assert.equal(calls.length, 1);
  assert.match(calls[0].url, /\/posts\/12\/replies$/);
  assert.equal(calls[0].body.content, '这张图能看到吗');
  assert.deepEqual(JSON.parse(calls[0].body.images),
    ['https://oss.example/a.jpg', 'https://oss.example/b.png']);
});

test('没有图片时仍然传空数组，保持与发布接口一致的请求体', async () => {
  const { api, calls } = await loadApi();
  await api.reply(7, '纯文字');
  assert.deepEqual(JSON.parse(calls[0].body.images), []);
});
