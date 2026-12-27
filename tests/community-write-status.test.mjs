// 社区写接口：先判 HTTP 状态再判业务码，网关错误页不能被当成“发布/删除成功”。
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { stripTypeScriptTypes } from 'node:module';
import { createContext, SourceTextModule, SyntheticModule } from 'node:vm';

const source = (path) => readFile(new URL(`../entry/src/main/ets/${path}`, import.meta.url), 'utf8');

async function loadApi(handler) {
  const calls = [];
  const context = createContext({ console, JSON, Array, URL, encodeURIComponent });
  const http = new SyntheticModule(['HttpRequest'], function () {
    this.setExport('HttpRequest', {
      async get(url, headers) {
        calls.push({ method: 'GET', url, headers });
        return handler('GET', url);
      },
      async postJson(url, body, headers) {
        calls.push({ method: 'POST', url, body, headers });
        return handler('POST', url, body);
      },
      async postRawJson(url, body, headers) {
        calls.push({ method: 'POST', url, body, headers });
        return handler('POST', url, body);
      },
    });
  }, { context });
  const storage = new SyntheticModule(['AppStorage'], function () {
    this.setExport('AppStorage', { getInstance: () => ({ getAppAuthAccessToken: async () => 'token' }) });
  }, { context });
  const mod = new SourceTextModule(stripTypeScriptTypes(await source('net/CampusWallApi.ets'), { mode: 'transform' }), { context });
  await mod.link((name) => {
    if (name === './HttpRequest') return http;
    if (name === '../store/AppStorage') return storage;
    throw new Error('unexpected import ' + name);
  });
  await mod.evaluate();
  return { api: mod.namespace.CampusWallApi, decode: mod.namespace.decodeHtmlEntities, calls };
}

const ok = (code = 0) => ({ response: { responseCode: 200 }, data: { code } });
const httpError = (status) => ({ response: { responseCode: status }, data: '<html>Bad Gateway</html>' });

test('发布/删除在网关错误页（非 JSON）时不报成功', async () => {
  for (const status of [502, 504, 500]) {
    const { api } = await loadApi(() => httpError(status));
    await assert.rejects(api.publish('标题', '正文', 'wall', '{}', []), /发布失败|HTTP/);
    await assert.rejects(api.deletePost(12), /删除帖子失败|HTTP/);
    await assert.rejects(api.deleteReply(12, 3), /删除留言失败|HTTP/);
    await assert.rejects(api.acceptReply(12, 3), /采纳留言失败|HTTP/);
    await assert.rejects(api.report('post', 12, '垃圾广告'), /举报失败|HTTP/);
  }
});

test('HTTP 200 但 body 不是 JSON 时也按失败处理', async () => {
  const { api } = await loadApi(() => ({ response: { responseCode: 200 }, data: '<html>oops</html>' }));
  await assert.rejects(api.publish('标题', '正文'), /发布失败/);
  await assert.rejects(api.deletePost(12), /删除帖子失败/);
});

test('业务码失败时抛出服务端提示，成功码（0/200/10000/11000）不报错', async () => {
  const failing = await loadApi(() => ({ response: { responseCode: 200 }, data: { code: 401, message: '登录已过期' } }));
  await assert.rejects(failing.api.publish('标题', '正文'), /登录已过期/);
  await assert.rejects(failing.api.deletePost(12), /登录已过期/);

  for (const code of [0, 200, 10000, 11000]) {
    const { api } = await loadApi(() => ok(code));
    await api.publish('标题', '正文');
    await api.deletePost(12);
    await api.deleteReply(12, 3);
    await api.acceptReply(12, 3);
    await api.report('post', 12, '原因');
  }
});

test('表态与标记已读同样校验 HTTP 状态', async () => {
  const failing = await loadApi(() => httpError(503));
  await assert.rejects(failing.api.toggleReaction(12, 'like'), /操作失败|HTTP/);
  await assert.rejects(failing.api.markNotificationsRead(9), /标记通知已读失败|HTTP/);

  const success = await loadApi(() => ({ response: { responseCode: 200 }, data: { code: 0, data: { added: true } } }));
  assert.equal(await success.api.toggleReaction(12, 'like'), true);
});

test('非法 HTML 实体不会抛 RangeError，正常实体仍可解码', async () => {
  const { decode } = await loadApi(() => ok());
  assert.equal(decode('&#1114112;'), '&#1114112;', '超出 Unicode 范围的码点应保留原文');
  assert.equal(decode('&#99999999999999999999;'), '&#99999999999999999999;');
  assert.equal(decode('&#0;'), '&#0;');
  assert.equal(decode('合法 &#65; &#x4E2D;'), '合法 A 中');
  assert.equal(decode('1 &lt; 2 &amp;&amp; 3 &gt; 2'), '1 < 2 && 3 > 2');
});
