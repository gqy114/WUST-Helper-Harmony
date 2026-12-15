// AI 问答：服务不可用不能被当成「AI 回答」，要能探活并支持重试。
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { stripTypeScriptTypes } from 'node:module';
import { SourceTextModule, SyntheticModule } from 'node:vm';

const source = (path) => readFile(new URL(`../entry/src/main/ets/${path}`, import.meta.url), 'utf8');

test('非成功 HTTP 和空响应都不会成为 AI 回答', async () => {
  let reply = { response: { responseCode: 503 }, data: { data: { answer: '错误响应里的文字' } } };
  const ai = new SourceTextModule(stripTypeScriptTypes(await source('net/AIApi.ets')));
  await ai.link(name => {
    if (name === './HttpRequest') {
      return new SyntheticModule(['HttpRequest'], function () {
        this.setExport('HttpRequest', { get: async () => reply, postRawJson: async () => reply });
      });
    }
    assert.equal(name, '../store/AppStorage');
    return new SyntheticModule(['AppStorage'], function () {
      this.setExport('AppStorage', { getInstance: () => ({ getAppAuthAccessToken: async () => '' }) });
    });
  });
  await ai.evaluate();
  const { AIApi, AIUnavailableError } = ai.namespace;
  await assert.rejects(AIApi.chat('测试'), error => error instanceof AIUnavailableError && error.code === 503);
  assert.equal((await AIApi.status()).available, false);
  reply = { response: { responseCode: 200 }, data: undefined };
  await assert.rejects(AIApi.chat('测试'), AIUnavailableError);
});

test('AIApi 把业务错误码转成 AIUnavailableError，不再当回答返回', async () => {
  const api = await source('net/AIApi.ets');
  assert.match(api, /export class AIUnavailableError extends Error/, '缺少可识别的错误类型');
  assert.match(api, /if \(code !== undefined && code !== 0 && code !== 200\) \{[\s\S]*?throw new AIUnavailableError/,
    '业务错误码没有抛错');
  assert.match(api, /if \(!answer\) throw new AIUnavailableError/, '空回答没有抛错');
  assert.match(api, /api\/v1\/ai\/status/, '缺少 /ai/status 探活');
});

test('AI 页面区分错误气泡与 AI 回答，并提供重试与服务状态提示', async () => {
  const page = await source('pages/ai/AIAssistantPage.ets');
  assert.match(page, /private errorBubble\(/, '缺少错误气泡');
  assert.match(page, /Text\('未获取到回答'\)/, '错误气泡标题不对');
  assert.match(page, /message\.failed\) \{\s*this\.errorBubble/, '错误消息没有走错误气泡');
  assert.match(page, /this\.retryAnswer\(messageId\)/, '错误气泡没有重试入口');
  assert.match(page, /this\.checkStatus\(\)/, '进入页面没有探活');
  assert.match(page, /AI 服务当前不可用/, '服务不可用时没有提示');
});
