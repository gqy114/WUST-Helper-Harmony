import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { stripTypeScriptTypes } from 'node:module';
import { test } from 'node:test';
import { createContext, SourceTextModule, SyntheticModule } from 'node:vm';

const root = new URL('../entry/src/main/ets/', import.meta.url);
const source = async path => stripTypeScriptTypes(await readFile(new URL(path, root), 'utf8'));
const model = await import('data:text/javascript;base64,' + Buffer.from(await source('model/CourseGradeStats.ts')).toString('base64'));
const stat = {
  courseName: '高等数学', teacherName: '张老师', available: true, sampleSize: 18,
  mean: 76, median: 75, maxScore: 92, passRate: 0.8, fullGpaRate: 0.2,
};
const teacherQuery = { courseName: '', teacherName: ' 张老师 ', term: '' };

test('按教师、课程或组合筛选时只发送有内容的参数', () => {
  assert.deepEqual(Object.fromEntries(new URLSearchParams(model.courseGradeQueryString(teacherQuery))),
    { teacherName: '张老师' });
  assert.deepEqual(Object.fromEntries(new URLSearchParams(model.courseGradeQueryString({
    courseName: ' C++ & 算法 ', teacherName: ' 张老师 ', term: ' 2025-2026-2 ',
  }))), { courseName: 'C++ & 算法', teacherName: '张老师', term: '2025-2026-2' });
  assert.deepEqual(Object.fromEntries(new URLSearchParams(model.courseGradeQueryString({
    courseName: '高等数学', teacherName: '', term: '',
  }))), { courseName: '高等数学' });
  assert.throws(() => model.courseGradeQueryString({ courseName: ' ', teacherName: '', term: '2025-2026-2' }),
    /至少填写/);
  assert.deepEqual(model.courseGradeTerms(new Date(2026, 0, 10)).slice(0, 3), ['全部学期', '2025-2026-1', '2024-2025-2']);
  assert.equal(model.courseGradeTerms(new Date(2026, 2, 10))[1], '2025-2026-2');
});

test('课程分组内按所选指标排列，样本不足的教师始终置后', () => {
  const items = [
    { ...stat, teacherName: '样本不足', available: false, mean: 99, passRate: 1, median: 99 },
    { ...stat, teacherName: '及格率较高', mean: 71, passRate: 0.9, median: 70 },
    { ...stat, teacherName: '均分较高', mean: 89, median: 75 },
    { ...stat, teacherName: '中位数较高', mean: 80, median: 83 },
    { ...stat, courseName: '大学英语' },
  ];
  for (const [sort, first] of [[model.GRADE_SORT_MEAN, '均分较高'], [model.GRADE_SORT_PASS_RATE, '及格率较高'],
    [model.GRADE_SORT_MEDIAN, '中位数较高']]) {
    const groups = model.groupCourseGradeStats(items, sort);
    assert.equal(groups.length, 2);
    assert.equal(groups[0].teachers[0].teacherName, first);
    assert.equal(groups[0].teachers.at(-1).available, false);
  }
});

async function fixture(replies) {
  let epoch = 1;
  let token = 'fixture-old';
  let restores = 0;
  const calls = [];
  const storage = {
    getSessionEpoch: () => epoch,
    getStudentId: async () => 'fixture-account',
    isSessionCurrent: value => value === epoch,
    getAppAuthAccessTokenForSession: async value => value === epoch ? token : '',
  };
  const mocks = {
    '../store/AppStorage': { AppStorage: { getInstance: () => storage } },
    '../model/CourseGradeStats': model,
    './ApiService': { ApiService: { loginAppAuthFromSavedCredentials: async () => { restores++; token = 'fixture-new'; } } },
    './UndergradDeviceLogin': { DEVICE_LOGIN_BASE: 'https://fixture.invalid' },
    './HttpRequest': { HttpRequest: { request: async (url, method, options) => {
      calls.push({ url, method, options });
      const reply = replies.shift();
      if (reply.switchAccount) epoch++;
      if (reply.offline) throw new Error('offline');
      return { response: { responseCode: reply.status ?? 200 }, data: reply.data };
    } } },
  };
  const context = createContext({});
  const module = new SourceTextModule(await source('net/CourseGradeStatsApi.ts'), { context });
  await module.link(key => {
    const bindings = mocks[key];
    return new SyntheticModule(Object.keys(bindings), function () {
      for (const [name, value] of Object.entries(bindings)) this.setExport(name, value);
    }, { context });
  });
  await module.evaluate();
  return { api: module.namespace.CourseGradeStatsApi, calls, restores: () => restores };
}

test('App 会话失效时恢复一次，授权后返回统计', async () => {
  const { api, calls, restores } = await fixture([{ data: { code: 401 } }, { data: { code: 200, data: { items: [stat] } } }]);
  assert.deepEqual(await api.search(teacherQuery), [stat]);
  assert.equal(restores(), 1);
  assert.equal(calls[0].method, 'GET');
  assert.equal(calls[0].options.secure, true);
  assert.equal(calls[0].options.headers.Authorization, 'Bearer fixture-old');
  assert.equal(calls[1].options.headers.Authorization, 'Bearer fixture-new');
  assert.equal(new URL(calls[1].url).searchParams.get('teacherName'), '张老师');
});

test('拒绝权限、网络失败、空结果和切换账号分别处理', async () => {
  const denied = await fixture([{ data: { code: 403 } }]);
  await assert.rejects(denied.api.search(teacherQuery), /没有课程成绩统计查询权限/);
  assert.equal(denied.restores(), 0);
  const offline = await fixture([{ offline: true }]);
  await assert.rejects(offline.api.search(teacherQuery), /网络请求失败/);
  const empty = await fixture([{ data: { code: 200, data: { items: [] } } }]);
  assert.deepEqual(await empty.api.search(teacherQuery), []);
  const switched = await fixture([{ switchAccount: true, data: { code: 200, data: { items: [stat] } } }]);
  await assert.rejects(switched.api.search(teacherQuery), /账号已切换/);
});
