// 启动页预取的账号隔离测试：
// 预取请求在途时切换账号/学期，旧课表不能再写进新账号的缓存；
// 即使写入过程中发生切换，也要回滚。
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { stripTypeScriptTypes } from 'node:module';
import { createContext, SourceTextModule, SyntheticModule } from 'node:vm';

const source = (path) => readFile(new URL(path, import.meta.url), 'utf8');
const transform = (code) => stripTypeScriptTypes(code, { mode: 'transform' });
const delay = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

test('本科课表复用同会话同学期的在途请求，返回后仍可重新拉取', async () => {
  const context = createContext({ console });
  const responses = Promise.withResolvers();
  const calls = [];
  const http = new SyntheticModule(['HttpRequest'], function () {
    this.setExport('HttpRequest', {
      get: async (url, headers) => {
        calls.push([new URL(url).searchParams.get('term'), headers.Authorization]);
        await responses.promise;
        return { data: { code: 200, data: [{ name: '线性代数' }] } };
      },
    });
  }, { context });
  const code = transform(await source('../entry/src/main/ets/net/CourseApi.ets'));
  const module = new SourceTextModule(code, { context });
  await module.link((name) => {
    if (name === './HttpRequest') return http;
    const type = name.endsWith('BaseResponse') ? 'BaseResponse' : 'CourseData';
    return new SyntheticModule([type], function () { this.setExport(type, undefined); }, { context });
  });
  await module.evaluate();
  const api = module.namespace.CourseApi;
  const prefetch = api.getCourseTable('2026-2027-1', 'token-A');
  const manual = api.getCourseTable('2026-2027-1', 'token-A');
  const otherAccount = api.getCourseTable('2026-2027-1', 'token-B');
  const otherTerm = api.getCourseTable('2026-2027-2', 'token-A');
  assert.deepEqual(calls, [
    ['2026-2027-1', 'Bearer token-A'],
    ['2026-2027-1', 'Bearer token-B'],
    ['2026-2027-2', 'Bearer token-A'],
  ]);

  responses.resolve();
  const [prefetched, refreshed] = await Promise.all([prefetch, manual, otherAccount, otherTerm]);
  prefetched.data[0].courseName = '修改过的课程';
  prefetched.data.push({ courseName: '本地实验' });
  assert.equal(refreshed.data.length, 1);
  assert.equal(refreshed.data[0].courseName, '线性代数');

  await api.getCourseTable('2026-2027-1', 'token-A');
  assert.equal(calls.length, 4);
});

/**
 * scenario:
 *  - 'switch-during-request'：请求返回前切号（版本号变化）
 *  - 'switch-during-write'：写入过程中的异步阶段切号
 */
async function createService(scenario) {
  const writes = [];
  const resets = [];
  const courseCalls = [];
  let epoch = 0;
  let switched = false;
  let marker = '';
  const context = createContext({ console, setTimeout, clearTimeout });

  const storage = new SyntheticModule(['AppStorage'], function () {
    const instance = {
      getCourseDataEpoch: () => epoch,
      getCourseCacheMarker: () => marker,
      getStudentId: async () => (switched ? 'new-sid' : 'old-sid'),
      getCourseAsHome: async () => true,
      getCurrentArchiveId: async () => scenario === 'shared-at-launch' || switched && scenario === 'shared-during-request'
        ? 'shared_test' : 'mine',
      getToken: async () => 'token',
      getIsGraduate: async () => false,
      getSemester: async () => {
        if (scenario === 'switch-after-semester') {
          switched = true;
          epoch += 1;
        }
        return '2026-2027-1';
      },
      getPassword: async () => 'pwd',
      getTermStartDate: async () => '2026-08-31',
      getAccountTermStartDate: async () => '2026-08-31',
      setTermStartDate: async () => {},
      setAccountTermStartDate: async () => {},
      setCurrentCourses: async (list, writeMarker) => {
        if (scenario === 'switch-during-write') {
          // 模拟写入期间用户切号：版本号先变，写入随后落盘
          switched = true;
          epoch += 1;
        }
        await delay(10);
        writes.push(list);
        marker = writeMarker !== undefined ? writeMarker : `other_${writes.length}`;
        if (scenario === 'newer-write') {
          // 模拟 A 写完之后、回滚检查之前，B 又保存了自己的课表
          epoch += 1;
          marker = 'newer_write_from_B';
        }
      },
      // 预取写课表已改为带缓存标记守卫：标记未变时才落盘。
      setCurrentCoursesIfMarker: async (list, expectedMarker, archive, writeMarker) => {
        if (marker !== expectedMarker) return false;
        await instance.setCurrentCourses(list, writeMarker);
        return true;
      },
      resetCourseCache: async () => { resets.push(1); },
      resetCourseCacheIfMarker: async (expected) => {
        if (marker !== expected) return false;
        resets.push(1);
        marker = 'reset';
        return true;
      },
    };
    this.setExport('AppStorage', {
      getInstance: () => instance,
      isTermStartForSemester: () => true,
    });
  });
  const session = new SyntheticModule(['TeachingSessionService'], function () {
    this.setExport('TeachingSessionService', { ensureSession: async () => true });
  });
  const courseApi = new SyntheticModule(['CourseApi'], function () {
    const fetchCourses = async () => {
      courseCalls.push(1);
      if (scenario === 'shared-during-request') switched = true;
      if (scenario === 'user-edits-during-request') marker = 'user_edit';
      if (scenario === 'switch-during-request') {
        switched = true;
        epoch += 1;
      }
      await delay(20);
      return { code: 200, data: [{ courseName: '高等数学' }] };
    };
    this.setExport('CourseApi', {
      getCourseTable: fetchCourses,
      getGraduateCourseTable: fetchCourses,
      getTermStartDate: async () => ({ code: 200, data: { year: 2026, month: 8, day: 31 } }),
    });
  });
  const homeApi = new SyntheticModule(['HomeContentApi'], function () {
    this.setExport('HomeContentApi', { preload: async () => {} });
  });
  const model = new SyntheticModule(['CourseData'], function () {
    this.setExport('CourseData', undefined);
  });
  // 预取会把按学期保存的自定义课程合并回课表；这里用等价的最小实现，
  // 合并语义本身由 course-edit-model / course-custom-store 覆盖。
  const editModel = new SyntheticModule(['mergeCustomCourses'], function () {
    this.setExport('mergeCustomCourses', (serverCourses, customCourses) => {
      if (!customCourses || customCourses.length === 0) return serverCourses.slice();
      const key = (course) => [course.courseName, course.teacher, course.location, course.classNo || '',
        course.dayOfWeek, course.startPeriod, course.endPeriod, course.weekRanges].join('|');
      const result = serverCourses.slice();
      for (const custom of customCourses) {
        if (!result.some((item) => key(item) === key(custom))) result.push(custom);
      }
      return result;
    });
  });
  const reminders = new SyntheticModule(['CourseReminderService'], function () {
    this.setExport('CourseReminderService', { refreshInBackground() {} });
  });

  const service = new SourceTextModule(transform(await source('../entry/src/main/ets/service/LaunchPrefetchService.ets')));
  await service.link((name) => {
    if (name === '../store/AppStorage') return storage;
    if (name === './TeachingSessionService') return session;
    if (name === '../net/CourseApi') return courseApi;
    if (name === '../net/HomeContentApi') return homeApi;
    if (name === '../model/CourseModel') return model;
    if (name === '../model/CourseEditModel') return editModel;
    if (name === './CourseReminderService') return reminders;
    throw new Error(`Unexpected import: ${name}`);
  });
  await service.evaluate();
  return { writes, resets, courseCalls, service: service.namespace.LaunchPrefetchService, context };
}

test('预取期间切换账号/学期时不写课表缓存', async () => {
  const { writes, service } = await createService('switch-during-request');
  service.start();
  await service.awaitPrefetch(3000);
  assert.equal(writes.length, 0, `不应写入 ${writes.length} 次课表缓存`);
  assert.equal(service.coursePrefetchedRecently('new-sid', false, '2026-2027-1'), false);
});

test('预取在途用户修改课程后放弃预取落盘', async () => {
  const { writes, service } = await createService('user-edits-during-request');
  service.start();
  await service.awaitPrefetch(3000);
  assert.equal(writes.length, 0, '用户修改后的缓存标记变化时不得覆盖课程');
});

test('写入过程中切换账号时回滚预取结果', async () => {
  const { writes, resets, service } = await createService('switch-during-write');
  service.start();
  await service.awaitPrefetch(3000);
  assert.equal(resets.length >= 1, true, '切号后应清空刚写入的课表');
  assert.equal(service.coursePrefetchedRecently('new-sid', false, '2026-2027-1'), false);
});

test('新账号随后已保存课表时，旧预取不得回滚清空', async () => {
  const { resets, service } = await createService('newer-write');
  service.start();
  await service.awaitPrefetch(3000);
  assert.equal(resets.length, 0, '检测到更新的写入时不应调用 resetCourseCache');
  assert.equal(service.coursePrefetchedRecently('new-sid', false, '2026-2027-1'), false);
});

test('预取状态绑定账号、身份和学期', async () => {
  const code = await source('../entry/src/main/ets/service/LaunchPrefetchService.ets');
  assert.match(code, /static coursePrefetchedRecently\(sid: string, graduate: boolean, semester: string\)/);
  assert.match(code, /prefetchedSid === sid/);
  assert.match(code, /prefetchedSemester === semester/);
  assert.match(code, /getCourseDataEpoch\(\) !== epoch/);
  // 回滚必须走「条件清空」，判断和清空在同一个写入队列任务里完成。
  assert.match(code, /resetCourseCacheIfMarker\(writeMarker\)/);
});

test('课表页先等预取结束再决定是否复用', async () => {
  const code = await source('../entry/src/main/ets/pages/course/CoursePage.ets');
  assert.match(code, /await LaunchPrefetchService\.awaitPrefetch\(\)/);
  assert.match(code, /await this\.loadCurrentArchiveCourses\(\)/);
});

test('选中共享档案时启动或预取在途都不覆盖共享课表', async () => {
  for (const scenario of ['shared-at-launch', 'shared-during-request']) {
    const { writes, service } = await createService(scenario);
    service.start();
    await service.awaitPrefetch(3000);
    assert.equal(writes.length, 0);
    assert.equal(service.coursePrefetchedRecently('old-sid', false, '2026-2027-1'), false);
  }
});

test('读取学期后切号时，不再用新账号凭据发起课表请求', async () => {
  const { writes, courseCalls, service } = await createService('switch-after-semester');
  service.start();
  await service.awaitPrefetch(3000);
  assert.equal(courseCalls.length, 0, '切号后不应继续在旧预取任务里请求课表');
  assert.equal(writes.length, 0);
  assert.equal(service.coursePrefetchedRecently('old-sid', false, '2026-2027-1'), false);
});
