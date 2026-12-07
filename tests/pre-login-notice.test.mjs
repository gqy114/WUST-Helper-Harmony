import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { stripTypeScriptTypes } from 'node:module';
import { SourceTextModule, SyntheticModule } from 'node:vm';

async function loadApi(reply) {
  const source = await readFile(new URL('../entry/src/main/ets/net/HomeContentApi.ets', import.meta.url), 'utf8');
  const module = new SourceTextModule(stripTypeScriptTypes(source, { mode: 'transform' }));
  const http = new SyntheticModule(['HttpRequest'], function () {
    this.setExport('HttpRequest', {
      async request(url, method, options) {
        assert.equal(url, 'https://port.happylandmc.cc:52145/operationLog/list/preLoginButAndroid');
        assert.equal(method, 'GET');
        assert.equal(options.secure, true);
        assert.equal(options.headers.Authorization, undefined);
        return reply;
      },
    });
  });
  await module.link(() => http);
  await module.evaluate();
  return module.namespace.HomeContentApi;
}

test('登录前公告读取无需登录，过滤空消息并把正文作为纯文本显示', async () => {
  const api = await loadApi({ response: { responseCode: 200 },
    data: { code: 200, data: [
      { newsid: 38, title: '<b>教务登录 &amp; 帮助</b>', content: '<p>第一行</p><p>第二行</p><script>ignored()</script>' },
      { title: '<br>', content: '&nbsp;' },
      null,
    ] } });
  const notices = await api.preLoginNotices();
  assert.equal(notices.length, 1);
  assert.equal(notices[0].title, '教务登录 & 帮助');
  assert.equal(notices[0].content, '第一行\n第二行');
});

test('公告服务返回失败状态时没有可展示内容', async () => {
  const api = await loadApi({ response: { responseCode: 503 },
    data: { code: 200, data: [{ title: '旧公告' }] } });
  assert.deepEqual(await api.preLoginNotices(), []);
});
