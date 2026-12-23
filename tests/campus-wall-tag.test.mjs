// 校园社区 tag 归一到后端认可的写法：失物招领必须发 lost_found，而不是历史写法 lost。
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { stripTypeScriptTypes } from 'node:module';
import { createContext, SourceTextModule, SyntheticModule } from 'node:vm';

const source = (path) => readFile(new URL(`../entry/src/main/ets/${path}`, import.meta.url), 'utf8');

async function loadApi(handler) {
  const calls = [];
  const context = createContext({ console, encodeURIComponent, Array });
  const http = new SyntheticModule(['HttpRequest', 'RequestResult'], function () {
    this.setExport('RequestResult', undefined);
    this.setExport('HttpRequest', {
      async get(url) { calls.push(url); return handler(url); },
      async postJson() { return { data: { code: 200 } }; },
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

const okList = (url) => ({
  response: { responseCode: 200 },
  data: { code: 200, data: [{ id: 1, title: url.includes('lost_found') ? '捡到校园卡' : '旧数据', tag: 'lost_found' }] },
});

test('失物招领合法空页不再请求旧标签，所有别名被拒仍报告错误', async () => {
  const empty = await loadApi(() => ({ response: { responseCode: 200 }, data: { code: 200, data: [] } }));
  assert.equal((await empty.api.list(2, 'lost')).length, 0);
  assert.equal(empty.calls.length, 1);
  const rejected = await loadApi(() => ({
    response: { responseCode: 400 }, data: { code: 400, message: 'invalid tag' },
  }));
  await assert.rejects(rejected.api.list(1, 'lost'), /invalid tag/);
  assert.equal(rejected.calls.length, 3);
});

test('详情回显兼容当前的图片数组和历史 JSON 字符串，并过滤非字符串元素', async () => {
  const { api } = await loadApi(() => ({
    response: { responseCode: 200 },
    data: { code: 200, data: { id: 12, replies: [
      { id: 1, images: ['/uploads/reply.png'] },
      { id: 2, images: '["/uploads/reply.png",7,null]' },
    ] } },
  }));
  const result = await api.detail(12);
  assert.equal(result.replies.length, 2);
  for (const reply of result.replies) {
    assert.deepEqual(Array.from(reply.images), ['https://lyzyy.love/uploads/reply.png']);
  }
});

test('失物招领先请求 lost_found，不再用后端不认的 lost 打头', async () => {
  const { api, calls } = await loadApi(okList);
  const posts = await api.list(1, 'lost');
  assert.equal(calls.length, 1, '首个别名就应成功，不该再发后续别名');
  assert.match(calls[0], /tag=lost_found/, '应直接请求 lost_found');
  assert.equal(posts.length, 1);
  assert.equal(posts[0].title, '捡到校园卡');
});

test('后端用业务码 400 invalid tag 拒绝时，自动换下一个别名', async () => {
  const { api, calls } = await loadApi((url) => url.includes('tag=lost_found')
    ? { response: { responseCode: 200 }, data: { code: 400, message: 'invalid tag' } }
    : okList(url));
  const posts = await api.list(1, 'lost');
  assert.deepEqual(calls.map((url) => url.match(/tag=([a-z_]+)/)[1]), ['lost_found', 'lost']);
  assert.equal(posts[0].title, '旧数据');
});

test('未读数接口把 lost 归一为 lost_found', async () => {
  const { api, calls } = await loadApi(() => ({
    response: { responseCode: 200 },
    data: { code: 200, data: { count: 2 }, timestamp: 1795551111000 },
  }));
  await api.postUnreadCount('lost', 1795551111000);
  assert.match(calls[0], /tag=lost_found/);
});

test('非 tag 类错误不被当成别名问题吞掉', async () => {
  const { api, calls } = await loadApi(() => ({
    response: { responseCode: 200 }, data: { code: 400, message: 'keyword is too long' },
  }));
  await assert.rejects(api.list(1, 'help'), /keyword is too long/);
  assert.equal(calls.length, 1);
});

test('详情接口遇到登录过期、HTTP 错误或空 data 时抛错，不返回空帖子', async () => {
  const loginExpired = await loadApi(() => ({
    response: { responseCode: 200 }, data: { code: 401, message: '登录已过期' },
  }));
  await assert.rejects(loginExpired.api.detail(12), /登录已过期/);

  const httpError = await loadApi(() => ({
    response: { responseCode: 502 }, data: { code: 502, message: '网关错误' },
  }));
  await assert.rejects(httpError.api.detail(12), /网关错误/);

  const empty = await loadApi(() => ({
    response: { responseCode: 200 }, data: { code: 200, data: null },
  }));
  await assert.rejects(empty.api.detail(12), /帖子不存在或已删除/);
});
