// AI 问答：服务不可用不能被当成「AI 回答」，要能探活并支持重试。
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';

const source = (path) => readFile(new URL(`../entry/src/main/ets/${path}`, import.meta.url), 'utf8');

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
  assert.match(page, /this\.ask\(question\)/, '错误气泡没有重试入口');
  assert.match(page, /this\.checkStatus\(\)/, '进入页面没有探活');
  assert.match(page, /AI 服务当前不可用/, '服务不可用时没有提示');
  // 失败必须写入 failed 标记，否则会被当成正常回答渲染。
  assert.match(page, /\{ role: 'ai', text: message, failed: true \}/, '失败消息没有标记');
});
