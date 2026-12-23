// 第二课堂缓存按账号隔离，切号后不能读到上一账号的学分/活动记录。
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';

const source = () => readFile(new URL('../entry/src/main/ets/pages/main/SecondClassroomPage.ets', import.meta.url), 'utf8');

test('第二课堂缓存键带学号，不再读写全局固定 key', async () => {
  const page = await source();
  assert.match(page, /private cacheKey\(base: string\): string \{\s*return base \+ ':' \+ \(this\.accountId \|\| 'guest'\);/,
    '缓存 key 未按账号隔离');
  assert.match(page, /this\.accountId = sid;/, '未记录当前账号');
  assert.match(page, /storage\.getSettingString\(this\.cacheKey\(CACHE_KEY\), ''\)/, '恢复缓存时未使用账号 key');
  assert.match(page, /storage\.getSettingString\(this\.cacheKey\(SYNC_KEY\), '--'\)/, '同步时间未使用账号 key');
  assert.match(page, /storage\.setSettingString\(this\.cacheKey\(CACHE_KEY\), JSON\.stringify\(summary\)\)/, '写缓存未按账号');
  assert.doesNotMatch(page, /getSettingString\(CACHE_KEY,/, '仍读取全局缓存');
  assert.doesNotMatch(page, /setSettingString\(CACHE_KEY,/, '仍写入全局缓存');
});

test('在途请求返回前会核对账号与 epoch，切号后不覆盖当前页面', async () => {
  const page = await source();
  assert.match(page, /const epoch = this\.accountEpoch;\s*const accountId = this\.accountId;/, 'loadSummary 未捕获当前账号上下文');
  assert.match(page, /if \(storage\.getSessionEpoch\(\) !== epoch \|\| \(await storage\.getStudentId\(\)\)\.trim\(\) !== accountId\) return;/,
    '写回前没有校验账号是否已切换');
  assert.match(page, /if \(AppStorage\.getInstance\(\)\.getSessionEpoch\(\) !== epoch\) return;/, '异常分支没有丢弃过期账号的结果');
});

test('恢复缓存前先取当前学号，账号切换后不应用旧结果', async () => {
  const page = await source();
  assert.match(page, /const sid = \(await storage\.getStudentId\(\)\)\.trim\(\);/, 'restoreCache 未读取当前学号');
  assert.match(page, /if \(storage\.getSessionEpoch\(\) !== this\.accountEpoch\) return;\s*this\.accountId = sid;/, '恢复缓存前未校验 epoch');
});
