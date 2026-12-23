// 校园猫：失败不装空态、加载更多去重、评论成功后的刷新失败不报成发送失败。
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { stripTypeScriptTypes } from 'node:module';
import { createContext, runInNewContext, SourceTextModule, SyntheticModule } from 'node:vm';

const source = (path) => readFile(new URL(`../entry/src/main/ets/${path}`, import.meta.url), 'utf8');

async function loadCatApi(handler) {
  const context = createContext({ console, JSON, Array, encodeURIComponent });
  const http = new SyntheticModule(['HttpRequest'], function () {
    this.setExport('HttpRequest', {
      async get(url) { return handler(url); },
      async postJson(url) { return handler(url); },
      async postRawJson(url) { return handler(url); },
    });
  }, { context });
  const storage = new SyntheticModule(['AppStorage'], function () {
    this.setExport('AppStorage', { getInstance: () => ({ getAppAuthAccessToken: async () => 'token' }) });
  }, { context });
  const mod = new SourceTextModule(stripTypeScriptTypes(await source('net/CampusCatApi.ets')), { context });
  await mod.link((name) => {
    if (name === './HttpRequest') return http;
    if (name === '../store/AppStorage') return storage;
    throw new Error('unexpected import ' + name);
  });
  await mod.evaluate();
  return mod.namespace.CampusCatApi;
}

test('校园猫列表接口校验 HTTP/业务错误和畸形 data，不再当空列表', async () => {
  const loginExpired = await loadCatApi(() => ({
    response: { responseCode: 200 }, data: { code: 401, message: '请先登录' },
  }));
  await assert.rejects(loginExpired.list(1, 20), /请先登录/);

  const httpError = await loadCatApi(() => ({
    response: { responseCode: 500 }, data: { code: 500, message: '服务异常' },
  }));
  await assert.rejects(httpError.list(1, 20), /服务异常/);

  const malformed = await loadCatApi(() => ({
    response: { responseCode: 200 }, data: { code: 200, data: null },
  }));
  await assert.rejects(malformed.list(1, 20), /校园猫数据格式异常/);
});

test('校园猫详情与评论接口也拒绝空数据/错误响应', async () => {
  const detail = await loadCatApi(() => ({
    response: { responseCode: 200 }, data: { code: 200, data: null },
  }));
  await assert.rejects(detail.detail(12), /post not found/);

  const comments = await loadCatApi(() => ({
    response: { responseCode: 200 }, data: { code: 400, message: '评论暂时不可用' },
  }));
  await assert.rejects(comments.comments(12), /评论暂时不可用/);
});

async function makeCatDetail(api) {
  const pageSource = await source('pages/campus/CampusCatDetailPage.ets');
  const start = pageSource.indexOf('  private async submitReply(');
  const end = pageSource.indexOf('\n  @Builder', start);
  assert.ok(start >= 0 && end > start);
  const method = pageSource.slice(start, end).trim();
  const toasts = [];
  const marked = [];
  const code = stripTypeScriptTypes(`class P { ${method} }; P;`, { mode: 'transform' });
  const P = runInNewContext(code, {
    promptAction: { showToast: (options) => toasts.push(options.message) },
    CommunityNavigationStore: { getInstance: () => ({ markCatPostUpdated: (id) => marked.push(id) }) },
    CampusCatApi: api,
  });
  const page = new P();
  page.postId = 12;
  page.replyText = ' 新评论 ';
  page.sending = false;
  page.post = { commentCount: 0 };
  page.comments = [];
  return { page, toasts, marked };
}

test('评论发送成功后刷新列表失败，只提示刷新失败，保留成功结果', async () => {
  const { page, toasts, marked } = await makeCatDetail({
    async reply() {},
    async comments() { throw new Error('offline'); },
  });
  await page.submitReply();
  assert.deepEqual(toasts, ['评论已发送，评论列表刷新失败']);
  assert.equal(toasts.includes('评论失败，请稍后重试'), false, '已发送成功不能再提示评论失败');
  assert.equal(page.replyText, '', '发送成功后应清空草稿');
  assert.equal(page.sending, false);
  assert.deepEqual(marked, [12]);
});

test('评论接口本身失败才提示评论失败，并保留草稿供重试', async () => {
  const { page, toasts, marked } = await makeCatDetail({
    async reply() { throw new Error('offline'); },
    async comments() { throw new Error('must not refresh'); },
  });
  await page.submitReply();
  assert.deepEqual(toasts, ['评论失败，请稍后重试']);
  assert.equal(page.replyText, ' 新评论 ');
  assert.equal(page.sending, false);
  assert.deepEqual(marked, []);
});

test('评论发送且刷新成功时更新评论数与成功提示', async () => {
  const replies = [{ id: 1 }, { id: 2 }];
  const { page, toasts, marked } = await makeCatDetail({
    async reply() {},
    async comments() { return replies; },
  });
  await page.submitReply();
  assert.deepEqual(Array.from(page.comments), replies);
  assert.equal(page.post.commentCount, 2);
  assert.deepEqual(toasts, ['评论成功']);
  assert.equal(page.replyText, '');
  assert.deepEqual(marked, [12]);
});

test('加载更多按 id 去重并保留原顺序，不重复追加上一页末条', async () => {
  const pageSource = await source('pages/campus/CampusCatPage.ets');
  const start = pageSource.indexOf('  private appendUniquePosts(');
  const end = pageSource.indexOf('\n  }', start);
  assert.ok(start >= 0 && end > start);
  const method = pageSource.slice(start, end + 4);
  const P = runInNewContext(stripTypeScriptTypes(`class P { ${method} }; P;`, { mode: 'transform' }), {});
  const page = new P();
  const current = [{ id: 1, title: '旧1' }, { id: 2, title: '旧2' }];
  const result = page.appendUniquePosts(current, [
    { id: 2, title: '新2' }, { id: 3, title: '新3' }, { id: 3, title: '重复3' },
  ]);
  assert.deepEqual(Array.from(result, post => post.id), [1, 2, 3]);
  assert.equal(result[1].title, '旧2', '重复 id 不应覆盖已有帖子');
  assert.equal(current.length, 2, '不应原地修改原数组');
});

test('校园猫加载失败进入错误态并提供下拉重试，不再只显示空列表', async () => {
  const page = await source('pages/campus/CampusCatPage.ets');
  assert.match(page, /@State private loadError: string = '';/);
  assert.match(page, /this\.loadError = '校园猫加载失败，请下拉重试';/);
  assert.match(page, /else if \(this\.loadError\.length > 0\)/, 'build 未渲染 loadError');
  assert.match(page, /this\.loadError = '';/, '重新加载前应清空错误');
  assert.match(page, /this\.posts = this\.appendUniquePosts\(this\.posts, nextPosts\);/, '加载更多未去重');
});
