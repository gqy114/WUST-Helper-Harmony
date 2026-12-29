import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { stripTypeScriptTypes } from 'node:module';
import { createContext, SourceTextModule, SyntheticModule } from 'node:vm';

const source = path => readFile(new URL(`../entry/src/main/${path}`, import.meta.url), 'utf8');

async function loadModel() {
  const code = await source('ets/utils/AIHistoryModel.ets');
  const mod = new SourceTextModule(stripTypeScriptTypes(code, { mode: 'transform' }), { context: createContext({ Date, Number, Array, String }) });
  await mod.link(() => { throw new Error('unexpected import'); });
  await mod.evaluate();
  return mod.namespace;
}

test('AI 历史按标题、消息数量和会话数量限制并按更新时间排序', async () => {
  const model = await loadModel();
  const long = 'a'.repeat(5000);
  const sessions = Array.from({ length: 45 }, (_, i) => ({
    id: String(i), title: '', createdAt: i, updatedAt: i,
    messages: [{ role: 'user', text: i === 44 ? `${long}` : `问题 ${i}` }, { role: 'ai', text: '回答' }]
  }));
  const limited = model.limitHistorySessions(sessions);
  assert.equal(limited.length, 40);
  assert.equal(limited[0].id, '44');
  assert.equal(limited[0].title, `${'a'.repeat(28)}…`);
  assert.equal(limited[0].messages[0].text.length, 4000);
});

test('AI 历史拒绝空会话并保留失败消息以支持重试', async () => {
  const model = await loadModel();
  assert.equal(model.sanitizeHistorySession({ id: 'empty', createdAt: 1, updatedAt: 1, messages: [] }), undefined);
  const session = model.sanitizeHistorySession({ id: 'ok', createdAt: 1, updatedAt: 2,
    messages: [{ role: 'user', text: '问题' }, { role: 'ai', text: '失败', failed: true }] });
  assert.equal(session.title, '问题');
  assert.equal(session.messages[1].failed, true);
});

test('AI 历史有总存储上限，并校验迟到结果仍属于原账号', async () => {
  const model = await loadModel();
  const sessions = Array.from({ length: 40 }, (_, i) => ({
    id: String(i), title: '', createdAt: i, updatedAt: i,
    messages: [{ role: 'user', text: 'x'.repeat(4000) }, { role: 'ai', text: 'y'.repeat(4000) }]
  }));
  const limited = model.limitHistorySessions(sessions);
  assert.ok(JSON.stringify(limited).length <= 512 * 1024);
  const store = await source('ets/store/AIHistoryStore.ets');
  assert.match(store, /upsertForOwner/);
  assert.match(store, /ownerId\(\)/);
  assert.match(store, /\(await this\.ownerId\(\)\) !== account/);
  assert.match(store, /getSessionEpoch\(\)/, '历史写入没有捕获会话代次');
  assert.match(store, /isSessionCurrent\(epoch\)/, '历史写入没有校验会话代次');
  assert.match(store, /writeChains: Map<string, Promise<void>>/, '历史并发写入没有串行化');
  assert.match(store, /async removeAllForOwner\(owner: string, epoch: number\)/);
  assert.match(store, /const previous = this\.writeChains\.get\(account\)/, '清空历史没有和写入共用串行队列');
});

test('AI 页面持久化历史并把历史轮次发送给后端', async () => {
  const page = await source('ets/pages/ai/AIAssistantPage.ets');
  const api = await source('ets/net/AIApi.ets');
  assert.match(page, /AIHistoryStore/);
  assert.match(page, /historyVisible/);
  assert.match(page, /persistHistory/);
  assert.match(page, /apiHistory/);
  assert.match(page, /currentHistoryOwner/);
  assert.match(page, /sessionEpoch/, 'AI 请求没有携带会话代次');
  assert.match(page, /removeAllForOwner/, '清空历史没有绑定账号');
  assert.match(page, /this\.requestGeneration\+\+;\s*this\.loading = false;\s*if \(!await this\.historyStore\.removeAllForOwner/, '清空历史没有作废迟到回答');
  assert.match(api, /chat\(question: string, history: AIChatTurn\[\] = \[\]\)/);
  assert.match(api, /JSON\.stringify\(\{ question, history \}\)/);
});

test('MCP 密钥页面提供生成、复制、撤销入口且不保存明文密钥', async () => {
  const page = await source('ets/pages/profile/McpKeyPage.ets');
  const api = await source('ets/net/McpKeyApi.ets');
  const settings = await source('ets/pages/profile/SettingsPage.ets');
  assert.match(settings, /pages\/profile\/McpKeyPage/);
  assert.match(page, /McpKeyApi\.generate\(\)/);
  assert.match(page, /McpKeyApi\.revoke\(\)/);
  assert.match(page, /pasteboard\.getSystemPasteboard\(\)\.setData/);
  assert.doesNotMatch(page, /setSettingString\([^)]*key/);
  assert.match(api, /\/api\/v1\/mcp\/key/);
  assert.match(api, /HttpRequest\.delete/);
  assert.match(api, /endpoint: MCP_ENDPOINT/);
});
