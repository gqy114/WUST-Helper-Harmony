// 第二课堂缓存按账号隔离，切号后不能读到上一账号的学分/活动记录。
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { stripTypeScriptTypes } from 'node:module';
import { runInNewContext } from 'node:vm';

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

async function loadFetchAll() {
  const page = await source();
  const start = page.indexOf('  private async fetchAllSummary(');
  const end = page.indexOf('\n  private async loadSummary(', start);
  assert.ok(start >= 0 && end > start);
  const method = page.slice(start, end).trim();
  const calls = [];
  const api = {
    async summary(pageNumber) {
      calls.push(pageNumber);
      const first = Array.from({ length: 100 }, (_, index) => ({ ID: `row-${index + 1}`, XMNR: '活动' }));
      const second = [{ ID: 'row-101', XMNR: '活动' }, { ID: 'row-102', XMNR: '活动' }];
      const rows = pageNumber === 1 ? first : second;
      return {
        total_credit: 2, evaluation: '合格', modules: [],
        activities: { totalSize: 102, pageNumber, pageSize: 100, rows },
      };
    },
  };
  const code = stripTypeScriptTypes(`class P { ${method} }; P;`, { mode: 'transform' });
  const P = runInNewContext(code, { SecondClassroomApi: api, JSON, console });
  return { instance: new P(), calls };
}

test('活动记录超过一页时逐页拉全并合并 rows', async () => {
  const { instance, calls } = await loadFetchAll();
  const summary = await instance.fetchAllSummary();
  assert.deepEqual(Array.from(calls), [1, 2]);
  assert.equal(summary.activities.rows.length, 102);
  assert.equal(summary.activities.totalSize, 102);
  assert.equal(summary.activities.rows[101].ID, 'row-102');
  assert.equal(summary.modules.length, 0);
});

test('后端忽略 page 返回重复页时提前停止，不把同一页重复塞进列表', async () => {
  const page = await source();
  const start = page.indexOf('  private async fetchAllSummary(');
  const end = page.indexOf('\n  private async loadSummary(', start);
  const method = page.slice(start, end).trim();
  let calls = 0;
  const row = Array.from({ length: 100 }, (_, index) => ({ ID: `row-${index + 1}` }));
  const api = {
    async summary(pageNumber) {
      calls++;
      return { total_credit: 1, evaluation: '', modules: [], activities: { totalSize: 300, pageNumber, pageSize: 100, rows: row } };
    },
  };
  const P = runInNewContext(stripTypeScriptTypes(`class P { ${method} }; P;`, { mode: 'transform' }),
    { SecondClassroomApi: api, JSON, console });
  const summary = await new P().fetchAllSummary();
  assert.equal(calls, 2, '第二页没有新增行时就应该停止');
  assert.equal(summary.activities.rows.length, 100);
  assert.equal(summary.activities.totalSize, 100);
});
