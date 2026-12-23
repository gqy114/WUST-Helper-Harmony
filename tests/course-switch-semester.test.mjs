// 课表切学期失败必须回滚；开启「只显示本周」时顶部切周要重新过滤。
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { stripTypeScriptTypes } from 'node:module';
import { createContext, runInNewContext } from 'node:vm';

const source = () => readFile(new URL('../entry/src/main/ets/pages/course/CoursePage.ets', import.meta.url), 'utf8');

function extract(page, startMarker, endMarker) {
  const start = page.indexOf(startMarker);
  const end = page.indexOf(endMarker, start);
  assert.ok(start >= 0 && end > start, `缺少 ${startMarker}`);
  return page.slice(start, end).trim();
}

async function loadSwitch(fetchResult) {
  const page = await source();
  const method = extract(page, '  private async switchSemester(', '  /** fallback 学期计算 */');
  const calls = { setSemester: [], setSelectSemester: [], toast: [] };
  const storage = {
    getCurrentArchiveId: async () => 'mine',
    getIsGraduate: async () => false,
    getSemester: async () => '2025-2026-2',
    getSelectSemester: async () => 'old-select',
    setSemester: async (value) => { calls.setSemester.push(value); },
    setSelectSemester: async (value) => { calls.setSelectSemester.push(value); },
  };
  const code = stripTypeScriptTypes(`class Page {
    currentSemester = '2025-2026-2';
    loading = false;
    errorMsg = '';
    refreshKey = 0;
    fetchCalled = 0;
    resolveCalled = 0;
    store = { semester: '2025-2026-2', setSemester(v) { this.semester = v; } };
    async fetchCourses() { this.fetchCalled++; return ${fetchResult}; }
    async resolveSemesterStartAndRefreshWeek() { this.resolveCalled++; }
    ${method}
  }; Page;`, { mode: 'transform' });
  const context = createContext({
    console,
    PreferenceStorage: { getInstance: () => storage },
    promptAction: { showToast: (options) => calls.toast.push(options.message) },
  });
  const Page = runInNewContext(code, context);
  return { page: new Page(), calls };
}

test('切学期请求失败时回滚旧学期与选择，不提示切换成功', async () => {
  const { page, calls } = await loadSwitch('false');
  await page.switchSemester('2026-2027-1');

  assert.equal(page.currentSemester, '2025-2026-2');
  assert.equal(page.store.semester, '2025-2026-2');
  assert.deepEqual(calls.setSemester, ['2026-2027-1', '2025-2026-2']);
  assert.equal(calls.setSelectSemester.at(-1), 'old-select');
  assert.equal(page.errorMsg, '切换学期失败，请检查网络后重试');
  assert.equal(page.resolveCalled, 0, '失败后不应解析新学期开学日/周次');
  assert.equal(page.refreshKey, 0);
  assert.equal(page.loading, false);
  assert.equal(calls.toast.some(message => message.startsWith('已切换到')), false);
  assert.ok(calls.toast.includes('切换学期失败，请检查网络后重试'));
});

test('切学期请求成功后才提示，并继续解析新学期开学日', async () => {
  const { page, calls } = await loadSwitch('true');
  await page.switchSemester('2026-2027-1');

  assert.equal(page.currentSemester, '2026-2027-1');
  assert.equal(page.store.semester, '2026-2027-1');
  assert.deepEqual(calls.setSemester, ['2026-2027-1']);
  assert.equal(calls.setSelectSemester.at(-1), '2026-2027-1');
  assert.equal(page.resolveCalled, 1);
  assert.equal(page.refreshKey, 1);
  assert.equal(page.loading, false);
  assert.equal(page.errorMsg, '');
  assert.ok(calls.toast.includes('已切换到2026-2027-1'));
});

test('顶部箭头切周会重新应用「只显示本周」过滤', async () => {
  const page = await source();
  const method = extract(page, '  private onWeekChange(', '  private async refreshSharedArchive(');
  const code = stripTypeScriptTypes(`class Page {
    currentWeek = 1;
    filterCalls = 0;
    store = { week: 1, setCurrentWeek(v) { this.week = v; } };
    updateWeekDates() { this.updated = true; }
    applyOnlyThisWeekFilter() { this.filterCalls++; }
    ${method}
  }; Page;`, { mode: 'transform' });
  const Page = runInNewContext(code, { console, TAG: 'test' });
  const pageInstance = new Page();
  pageInstance.onWeekChange(3);
  assert.equal(pageInstance.currentWeek, 3);
  assert.equal(pageInstance.store.week, 3);
  assert.equal(pageInstance.updated, true);
  assert.equal(pageInstance.filterCalls, 1, 'onWeekChange 必须调用 applyOnlyThisWeekFilter');
});
