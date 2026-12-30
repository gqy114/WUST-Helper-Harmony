// 其余 P2：校车按日期、志愿刷新不丢、退出重入、登录跳转定时器、显式备用节点、切号凭据。
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { stripTypeScriptTypes } from 'node:module';
import { runInNewContext } from 'node:vm';

const source = (path) => readFile(new URL(`../entry/src/main/ets/${path}`, import.meta.url), 'utf8');

function between(page, startMarker, endMarker) {
  const start = page.indexOf(startMarker);
  const end = page.indexOf(endMarker, start);
  assert.ok(start >= 0 && end > start, `缺少 ${startMarker}`);
  return page.slice(start, end).trim();
}

function classFrom(sourceCode) {
  return runInNewContext(stripTypeScriptTypes(sourceCode, { mode: 'transform' }), {});
}

test('校车只有所选日期就是今天时才把已过时间标为已发车', async () => {
  const page = await source('pages/campus/SchoolBusPage.ets');
  const methods = between(page, '  private isTodaySelectedDay(', '\n  build()');
  const P = classFrom(`class P { appliedDay = ''; nowMinutes = 0; ${methods} }; P;`);
  const instance = new P();
  const today = (new Date().getDay() === 0 || new Date().getDay() === 6) ? '周末' : '工作日';
  const other = today === '周末' ? '工作日' : '周末';
  instance.nowMinutes = 24 * 60;
  instance.appliedDay = today;
  assert.equal(instance.isDeparted({ hour: 0, minute: 0 }), true);
  instance.appliedDay = other;
  assert.equal(instance.isDeparted({ hour: 0, minute: 0 }), false, '查看非今日班表不应标成已发车');
});

test('志愿页加载中再次触发加载会记录 pending，完成后自动补拉一次', async () => {
  const page = await source('pages/volunteer/VolunteerPage.ets');
  const method = between(page, '  private async load(): Promise<void> {', '\n  // 顶部统计直接');
  const first = Promise.withResolvers();
  let apiCalls = 0;
  const C = runInNewContext(stripTypeScriptTypes(`class Q {
    loadingData = false; loadPending = false; studentId = ''; name = '';
    volunteerLogs = []; volunteerActivities = []; dataError = '';
    participatedCount = 0; certifiedHours = 0; uncertifiedHours = 0;
    ${method}
  }; Q;`, { mode: 'transform' }), {
    console,
    promptAction: { showToast() {} },
    AppStorage: { getInstance: () => ({
      getStudentId: async () => 'sid',
      getRealName: async () => '同学',
      getUserName: async () => '昵称',
    }) },
    VolunteerApi: { getPageData: async () => {
      apiCalls++;
      if (apiCalls === 1) return first.promise;
      return { logs: [], activities: [], summary: { certifiedHours: 0, uncertifiedHours: 0, participatedCount: 0 } };
    } },
  });
  const volunteer = new C();
  const loading = volunteer.load();
  await new Promise(resolve => setImmediate(resolve));
  assert.equal(volunteer.loadingData, true);
  await volunteer.load();
  assert.equal(volunteer.loadPending, true, '加载中的重复请求应记为 pending');
  first.resolve({ logs: [], activities: [], summary: { certifiedHours: 0, uncertifiedHours: 0, participatedCount: 0 } });
  await loading;
  await new Promise(resolve => setTimeout(resolve, 10));
  assert.equal(apiCalls, 2, '首次加载完成后应自动补拉一次 pending 数据');
});

test('退出登录有重入保护，清理未完成时第二次点击不会再次清理', async () => {
  const page = await source('pages/mine/MinePage.ets');
  const method = between(page, '  private doLogout(): void {', '  private async clearLoginState(');
  const clearing = Promise.withResolvers();
  let clearCalls = 0;
  let toLoginCalls = 0;
  const C = runInNewContext(stripTypeScriptTypes(`class Q { loggingOut = false; ${method} }; Q;`, { mode: 'transform' }), {
    promptAction: { showToast() {} },
    RouterUtil: { toLogin: () => { toLoginCalls++; } },
  });
  const instance = new C();
  instance.clearLoginState = () => { clearCalls++; return clearing.promise; };
  instance.doLogout();
  instance.doLogout();
  assert.equal(clearCalls, 1);
  clearing.resolve();
  await new Promise(resolve => setImmediate(resolve));
  assert.equal(toLoginCalls, 1);
  assert.equal(instance.loggingOut, false, '清理结束后应允许失败重试');
});

test('登录成功后的跳转定时器可被清理，且迟到回调会核对页面存活和登录代次', async () => {
  const login = await source('pages/login/LoginPage.ets');
  assert.match(login, /private navigationTimer\?: number;/);
  assert.match(login, /this\.navigationTimer = setTimeout\(\(\) => \{\s*this\.navigationTimer = undefined;\s*if \(!this\.isPageAlive \|\| attempt !== this\.loginAttempt\) return;/);
  assert.match(login, /private clearNavigationTimer\(\): void[\s\S]*?clearTimeout\(this\.navigationTimer\)/);
  assert.match(login, /private clearTimers\(\): void \{\s*this\.clearLoginTimer\(\);\s*this\.clearCourseTimer\(\);\s*this\.clearNavigationTimer\(\);/);
});

test('显式传入备用节点时从备用节点开始，标识主节点仍按当前首选节点', async () => {
  const sourceCode = await source('net/HttpRequest.ts');
  const method = between(sourceCode, '  private static backendTargets(', '  static async request<T>(');
  const choose = between(sourceCode, '  private static isBackendHealthy(', '  private static recordSuccess(');
  const chooseBackend = between(sourceCode, '  private static chooseBackend(): number {', '  private static recordSuccess(');
  const HttpRequest = classFrom(`class HttpRequest {
    static BACKENDS = ['https://lyzyy.love:8081', 'http://port.happylandmc.cc:52144'];
    static preferredBackend = 0;
    static backendHealth = [{ failures: 0, unhealthyUntil: 0, lastSuccess: 0 }, { failures: 0, unhealthyUntil: 0, lastSuccess: 0 }];
    ${choose}
    ${chooseBackend}
    ${method}
  }; HttpRequest;`);
  const backupUrl = 'http://port.happylandmc.cc:52144/api/test';
  assert.deepEqual(Array.from(HttpRequest.backendTargets(backupUrl, false, false), item => item.url), [
    backupUrl, 'https://lyzyy.love:8081/api/test',
  ]);
  assert.deepEqual(Array.from(HttpRequest.backendTargets(backupUrl, false, true), item => item.url), [
    'https://lyzyy.love:8081/api/test',
  ]);
  HttpRequest.preferredBackend = 1;
  assert.deepEqual(Array.from(HttpRequest.backendTargets('https://lyzyy.love:8081/api/test', false, false), item => item.url), [
    'http://port.happylandmc.cc:52144/api/test', 'https://lyzyy.love:8081/api/test',
  ]);
});

test('培养方案表格横向 colSpan 至少按实际列数分配宽度', async () => {
  const page = await source('pages/campus/TrainingPlanPage.ets');
  assert.match(page, /\.layoutWeight\(Math\.max\(1, item\.cell\.colSpan \|\| 1\)\)/, '列合并单元格仍固定占 1 列');
});

test('社区通知带目标路由并使用稳定命名空间 ID', async () => {
  const notice = await source('service/CommunityNoticeService.ets');
  const ability = await source('entryability/EntryAbility.ets');
  assert.match(notice, /wantAgent\.getWantAgent/);
  assert.match(notice, /notificationRoute/);
  assert.match(notice, /private static notificationId/);
  assert.doesNotMatch(notice, /900000\s*\+\s*id\s*%\s*100000/);
  assert.match(ability, /notificationRouteFromWant/);
  assert.match(ability, /notificationParams/);
});

test('页面迟到任务会核对生命周期代次，失败图片集合有上限', async () => {
  const course = await source('pages/course/CoursePage.ets');
  const main = await source('pages/main/MainPage.ets');
  const banner = await source('utils/BannerImageLoader.ets');
  assert.match(course, /lifecycleGeneration/);
  assert.match(course, /generation !== this\.lifecycleGeneration/);
  assert.match(main, /pageActive: boolean = false/);
  assert.match(main, /generation !== this\.lifecycleGeneration/);
  assert.match(banner, /MAX_FAILED_ENTRIES/);
  assert.match(banner, /pruneFailures/);
});

test('地图清单提交后清理旧缓存，课表大值使用分片存储', async () => {
  const map = await source('service/CampusMapStore.ets');
  const storage = await source('store/AppStorage.ts');
  assert.match(map, /cleanupCache\(campuses\)/);
  assert.match(map, /listFileSync/);
  assert.match(storage, /initPromise/);
  assert.match(storage, /putLargeString/);
  assert.match(storage, /LARGE_VALUE_CHUNK_SIZE/);
  assert.match(storage, /migrateLegacyExperimentsIfNeeded\(\): Promise<void>/);
});
