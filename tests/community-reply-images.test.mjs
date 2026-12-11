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

test('详情页评论支持选图、上传、失败保留图片，且按板块限制入口', async () => {
  const page = await source('pages/campus/CampusPostDetailPage.ets');
  assert.match(page, /CommunityImageService\.select\(this\.replyImages, 9\)/, '缺少选图');
  assert.match(page, /CommunityImageService\.uploadAll\(getContext\(this\) as common\.Context,\s*this\.replyImages, 'wall'\)/,
    '缺少评论图片上传');
  assert.match(page, /CampusWallApi\.reply\(this\.postId, this\.replyText\.trim\(\), images\)/, '没有把图片传给接口');
  assert.match(page, /this\.replyImages = \[\];/, '发表成功后没有清空已选图片');
  assert.match(page, /private canAttachReplyImage\(\): boolean \{[\s\S]*?'book_trade'[\s\S]*?\}/,
    '没有按板块限制带图入口');
  // 先上传再发留言：上传的 await 必须早于 reply 调用。
  const submit = page.slice(page.indexOf('private async submitReply()'), page.indexOf('private dateLabel'));
  assert.ok(submit.indexOf('uploadAll') < submit.indexOf('CampusWallApi.reply'), '应先上传图片再发留言');
  assert.match(submit, /finally \{\s*this\.uploadingReplyImages = false;/, '上传状态没有复位');
});
