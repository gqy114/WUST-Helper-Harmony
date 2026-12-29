// P2 审计修复回归：志愿接口成功码/列表错误、二手书接口校验、图表分数换算、账号隔离与课表并发保护。
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { stripTypeScriptTypes } from 'node:module';
import { createContext, runInNewContext, SourceTextModule, SyntheticModule } from 'node:vm';

const source = (path) => readFile(new URL(`../entry/src/main/ets/${path}`, import.meta.url), 'utf8');

function ok(body, code = 0) {
  return { response: { responseCode: 200 }, data: { code, data: body } };
}

// ── 志愿接口：成功码统一、列表失败可见 ──
async function loadVolunteerApi(handler) {
  const calls = [];
  const context = createContext({ console, JSON, Array, Number, encodeURIComponent });
  const http = new SyntheticModule(['HttpRequest'], function () {
    this.setExport('HttpRequest', {
      async request(url, method, options) {
        calls.push({ method, url });
        return handler('login', url);
      },
      async get(url) {
        calls.push({ method: 'GET', url });
        return handler('get', url);
      },
      async postForm(url) {
        calls.push({ method: 'FORM', url });
        return handler('postForm', url);
      },
      async postJson(url) {
        calls.push({ method: 'POST', url });
        return handler('postJson', url);
      },
    });
  }, { context });
  const storage = new SyntheticModule(['AppStorage'], function () {
    this.setExport('AppStorage', { getInstance: () => ({ getAppAuthAccessToken: async () => 'app-token' }) });
  }, { context });
  const apiService = new SyntheticModule(['ApiService'], function () { this.setExport('ApiService', {}); }, { context });
  const mod = new SourceTextModule(stripTypeScriptTypes(await source('net/VolunteerApi.ets'), { mode: 'transform' }), { context });
  await mod.link((name) => {
    if (name === './HttpRequest') return http;
    if (name === '../store/AppStorage') return storage;
    if (name === './ApiService') return apiService;
    throw new Error('unexpected import ' + name);
  });
  await mod.evaluate();
  return { api: mod.namespace.VolunteerApi, calls };
}

function volunteerRoutes(overrides = {}) {
  return (kind, url) => {
    for (const key of Object.keys(overrides)) {
      if (url.indexOf(key) >= 0) return overrides[key](kind, url);
    }
    if (url.indexOf('/login/mobile') >= 0) return ok('vol-token');
    if (url.indexOf('/public/sumTime') >= 0) return ok({ timePassed: '8', timeToBePassed: '2', activityJoined: 3 });
    if (url.indexOf('/public/volunteerTime') >= 0) return ok({ list: [{ activityName: '活动', volunteerTime: 8, volunteerStatus: 5 }], totalPage: 1 });
    if (url.indexOf('/recruit/list') >= 0) return ok([]);
    if (url.indexOf('/public/timetableInfo') >= 0) {
      return ok({ activityId: '1', volunteerCheckId: '2', activityName: '活动', volunteerTimes: [1, 2] });
    }
    if (url.indexOf('/public/time') >= 0) return ok('');
    throw new Error('unexpected url ' + url);
  };
}

test('工时码查询/认证接受同模块统一成功码（0/200/10000/11000）', async () => {
  for (const code of [0, 200, 10000, 11000]) {
    const { api } = await loadVolunteerApi(volunteerRoutes({
      '/public/timetableInfo': () => ok({
        activityId: '1', volunteerCheckId: '2', activityName: '活动', volunteerTimes: [1, 2],
      }, code),
      '/public/time': () => ({ response: { responseCode: 200 }, data: { code, data: '' } }),
    }));
    const info = await api.getHourCodeInfo('123456');
    assert.equal(info.activityName, '活动');
    await api.certifyHours('123456', 2);
  }
});

test('工时码接口 code=401 时清空令牌并重登重试一次', async () => {
  let attempts = 0;
  const { api } = await loadVolunteerApi(volunteerRoutes({
    '/public/timetableInfo': () => {
      attempts++;
      if (attempts === 1) return { response: { responseCode: 200 }, data: { code: 401, msg: '登录已过期' } };
      return ok({ activityId: '1', volunteerCheckId: '2', activityName: '活动', volunteerTimes: [1] });
    },
  }));
  const info = await api.getHourCodeInfo('123456');
  assert.equal(info.activityName, '活动');
  assert.equal(attempts, 2);
});

test('明细拉取失败时返回 logsError，页面不再显示“暂无”而无重试', async () => {
  const { api } = await loadVolunteerApi(volunteerRoutes({
    '/public/volunteerTime': () => ({ response: { responseCode: 200 }, data: { code: 500, message: '工时明细服务繁忙' } }),
  }));
  const data = await api.getPageData();
  assert.equal(data.logs.length, 0);
  assert.match(data.logsError, /工时明细服务繁忙/);
  assert.equal(data.summary.certifiedHours, 8, '统计仍应保留');
});

// ── 二手书接口：状态码/业务码校验 ──
async function loadSecondHandApi(handler) {
  const context = createContext({ console, JSON, Array, Number, URL, encodeURIComponent });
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
  const wall = new SyntheticModule(
    ['CampusWallApi', 'CampusWallBookTrade', 'CampusWallPost', 'CampusWallReply', 'decodeHtmlEntities'],
    function () {
      for (const name of ['CampusWallApi', 'CampusWallBookTrade', 'CampusWallPost', 'CampusWallReply']) this.setExport(name, undefined);
      this.setExport('decodeHtmlEntities', (value) => value);
    }, { context });
  const mod = new SourceTextModule(stripTypeScriptTypes(await source('net/SecondHandBookApi.ets'), { mode: 'transform' }), { context });
  await mod.link((name) => {
    if (name === './HttpRequest') return http;
    if (name === '../store/AppStorage') return storage;
    if (name === './CampusWallApi') return wall;
    throw new Error('unexpected import ' + name);
  });
  await mod.evaluate();
  return mod.namespace.SecondHandBookApi;
}

test('二手书列表/分类遇到网关错误页或业务错误时抛错，不再变成空列表', async () => {
  const gateway = await loadSecondHandApi(() => ({ response: { responseCode: 502 }, data: '<html>Bad Gateway</html>' }));
  await assert.rejects(gateway.feed(), /二手书列表加载失败|HTTP 502/);
  await assert.rejects(gateway.categories(), /分类加载失败|HTTP 502/);

  const business = await loadSecondHandApi(() => ({ response: { responseCode: 200 }, data: { code: 401, message: '请先登录' } }));
  await assert.rejects(business.feed(), /请先登录/);
  await assert.rejects(business.categories(), /请先登录/);

  const success = await loadSecondHandApi(() => ({ response: { responseCode: 200 }, data: { code: 0, data: [{ id: 1, bookTitle: '高数' }] } }));
  const listings = await success.feed();
  assert.equal(listings.length, 1);
});

// ── 图表：等级制课程换算分数，无法换算的不参与平均 ──
test('平均成绩的分数换算覆盖等级制，通过/不通过与空值被剔除', async () => {
  const page = await source('pages/campus/grade/ChartStatisticsPage.ets');
  const start = page.indexOf('  private scoreValue(');
  const end = page.indexOf('\n  private drawDistribution', start);
  assert.ok(start > 0 && end > start, '缺少 scoreValue 方法');
  const method = page.slice(start, end);
  const P = runInNewContext(stripTypeScriptTypes(`class P { ${method} }; P;`, { mode: 'transform' }), {});
  const p = new P();
  assert.equal(p.scoreValue('优秀'), 95);
  assert.equal(p.scoreValue('良好'), 85);
  assert.equal(p.scoreValue('中等'), 75);
  assert.equal(p.scoreValue('及格'), 65);
  assert.equal(p.scoreValue('不及格'), 40);
  assert.equal(p.scoreValue('A-'), 87);
  assert.equal(p.scoreValue('92.5'), 92.5);
  assert.equal(p.scoreValue('通过'), -1, '通过无法换算成分数，不能按 0 分计入');
  assert.equal(p.scoreValue('不通过'), -1, '不通过与「通过」同样无法换算，应从平均分剔除');
  assert.equal(p.scoreValue(''), -1);
  assert.equal(p.scoreValue('未知'), -1);
  // 平均成绩必须用有效学分为分母
  assert.match(page, /if \(score < 0\) continue;/, '无法换算的课程没有从平均成绩中剔除');
  assert.match(page, /this\.avgScore = scoreCreditTotal > 0 \? scoreWeightedTotal \/ scoreCreditTotal : 0;/);
});

// ── 账号隔离：物理实验缓存、社区收藏 ──
test('物理实验课缓存按账号分 key', async () => {
  const page = await source('pages/course/PhysicalExperimentPage.ets');
  assert.match(page, /private async experimentCacheKey\(storage: PreferenceStorage\): Promise<string>/);
  assert.match(page, /physicalExperimentCourseCache_\$\{sid \|\| 'guest'\}/);
  assert.equal((page.match(/await this\.experimentCacheKey\(storage\)/g) || []).length, 2,
    '读取与写入都应使用账号 key');
});

test('社区收藏按账号分 key，并迁移旧全局数据', async () => {
  const page = await source('pages/campus/CampusPostDetailPage.ets');
  assert.match(page, /campusFavoritePostIds_\$\{sid \|\| 'guest'\}/);
  assert.match(page, /const legacy = await storage\.getSettingString\('campusFavoritePostIds', ''\);/,
    '缺少旧全局收藏迁移');
  assert.match(page, /await storage\.setSettingString\('campusFavoritePostIds', ''\);/,
    '迁移后应清空旧全局 key，避免下一个账号认领');
  // 读写都用带账号的 key
  assert.doesNotMatch(page, /getSettingString\('campusFavoritePostIds', '\[\]'\)/);
});

// ── 手动增删改课程后刷新提醒与桌面卡片 ──
test('课程编辑/删除后刷新上课提醒与桌面卡片', async () => {
  const edit = await source('pages/course/CourseEditPage.ets');
  assert.match(edit, /CourseReminderService\.refreshInBackground\(\)/);
  assert.match(edit, /ScheduleWidgetRefresh\.run\(getContext\(this\) as common\.UIAbilityContext/);
  assert.equal((edit.match(/this\.refreshCourseSideEffects\(\);/g) || []).length, 2, '保存与删除都应触发刷新');
  const page = await source('pages/course/CoursePage.ets');
  const remove = page.slice(page.indexOf('private async removeTappedCourse'));
  assert.match(remove.slice(0, 900), /CourseReminderService\.refreshInBackground\(\)/, '详情浮层删除后也应刷新提醒');
  assert.match(remove.slice(0, 900), /ScheduleWidgetRefresh\.run\(/, '详情浮层删除后也应刷新卡片');
});

// ── 评教页：响应结构校验 ──
test('评教页校验接口结构，畸形数据给出可读提示', async () => {
  const page = await source('pages/campus/TeachingEvaluationPage.ets');
  assert.match(page, /if \(!Array\.isArray\(batches\)\) throw new Error\('评价数据格式异常，请刷新重试'\);/);
  assert.match(page, /if \(!Array\.isArray\(courses\)\) throw new Error\('评价课程数据异常，请刷新重试'\);/);
  assert.match(page, /if \(!form \|\| !Array\.isArray\(form\.questions\)\) throw new Error\('评价表数据异常，请刷新重试'\);/);
  assert.match(page, /const options: EvaluationOption\[\] = Array\.isArray\(question\.options\) \? question\.options : \[\];/);
  assert.match(page, /typeof plan\.answers !== 'object'/, '推荐选项没有校验结构');
  assert.equal((page.match(/Array\.isArray\(/g) || []).length >= 4, true);
});

// ── 图片上传：超时与任务释放 ──
test('图片上传增加超时并释放上传任务', async () => {
  const service = await source('utils/CommunityImageService.ets');
  assert.match(service, /private static readonly UPLOAD_TIMEOUT_MS: number = 60_000;/);
  assert.match(service, /const timer = setTimeout\(\(\) => \{/, '缺少上传超时兜底');
  assert.match(service, /task\.delete\(\)\.catch\(\(\) => \{\}\)/, '超时/失败后没有释放上传任务');
  assert.match(service, /clearTimeout\(timer\)/, '完成/失败后没有清除超时定时器');
  assert.match(service, /图片上传超时，请检查网络后重试/);
});

// ── 页面错误态：志愿明细、二手书列表 ──
test('志愿明细失败时显示错误与重试按钮', async () => {
  const page = await source('pages/volunteer/VolunteerPage.ets');
  // 明细与招募的错误各自保存，避免一个 Tab 的错误串到另一个 Tab。
  assert.match(page, /@State private logsError: string = '';/);
  assert.match(page, /@State private activitiesError: string = '';/);
  assert.match(page, /this\.logsError = data\.logsError \|\| '';/);
  assert.match(page, /this\.activitiesError = data\.activitiesError \|\| '';/);
  assert.match(page, /private listErrorBlock\(message: string\)/);
  assert.match(page, /if \(this\.logsError\.length > 0\) \{\s*this\.listErrorBlock\(this\.logsError\)/);
  assert.match(page, /if \(this\.activitiesError\.length > 0\) \{\s*this\.listErrorBlock\(this\.activitiesError\)/);
});

test('二手书列表失败显示错误与重试', async () => {
  const page = await source('pages/campus/SecondHandBookPage.ets');
  assert.match(page, /@State private loadError: string = '';/);
  assert.match(page, /this\.loadError = error instanceof Error \? error\.message : '二手书列表加载失败';/);
  assert.match(page, /Button\('重试'\)/);
});
