import { credentialVaultModule } from './helpers/credential-vault.mjs';
// 账号隔离的存储行为测试：直接跑真实 AppStorage 代码（preferences 用内存假实现）。
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { stripTypeScriptTypes } from 'node:module';
import { createContext, SourceTextModule, SyntheticModule } from 'node:vm';

const source = (path) => readFile(new URL(path, import.meta.url), 'utf8');
const transform = (code) => stripTypeScriptTypes(code, { mode: 'transform' });

async function createStorage(initial = []) {
  const store = new Map(initial);
  let holdCurrentCourses = false;
  let releasePut = null;
  const context = createContext({ console });
  const arkData = new SyntheticModule(['preferences'], function () {
    this.setExport('preferences', {
      getPreferences: async () => ({
        get: async (key, def) => (store.has(key) ? store.get(key) : def),
        put: async (key, value) => {
          if (holdCurrentCourses && key === 'currentCourses') {
            await new Promise((resolve) => { releasePut = resolve; });
          }
          store.set(key, value);
        },
        delete: async key => { store.delete(key); },
        flush: async () => {},
      }),
    });
  });
  const abilityKit = new SyntheticModule(['common'], function () {
    this.setExport('common', {});
  });
  const model = new SyntheticModule(
    ['ScheduleSettings', 'DEFAULT_SETTINGS', 'CourseArchive', 'CourseData'],
    function () {
      this.setExport('ScheduleSettings', undefined);
      this.setExport('DEFAULT_SETTINGS', undefined);
      this.setExport('CourseArchive', undefined);
      this.setExport('CourseData', undefined);
    });

  const storageModule = new SourceTextModule(transform(await source('../entry/src/main/ets/store/AppStorage.ts')));
  await storageModule.link((name) => {
    if (name === './CredentialVault') return credentialVaultModule();
    if (name === '@kit.ArkData') return arkData;
    if (name === '@kit.AbilityKit') return abilityKit;
    if (name === '../model/CourseModel') return model;
    throw new Error(`Unexpected import: ${name}`);
  });
  await storageModule.evaluate();
  const storage = storageModule.namespace.AppStorage.getInstance();
  await storage.init({});
  const control = {
    holdCurrentCourses() { holdCurrentCourses = true; },
    release() {
      holdCurrentCourses = false;
      const resolve = releasePut;
      releasePut = null;
      if (resolve) resolve();
    },
    get waiting() { return releasePut !== null; },
  };
  return { storage, store, control };
}

const courses = (name) => [{
  courseName: name, teacher: '', location: '', dayOfWeek: 1, startPeriod: 1,
  endPeriod: 2, weekRanges: '1-16', color: '#fff',
}];

const legacyData = () => [{
  id: 'archive_1', name: 'A导入的课表', semester: '2025-2026-1', courses: courses('旧课'),
}];

test('切换账号期间完成的旧写入会被丢弃，不覆盖新账号课表', async () => {
  const { storage } = await createStorage();
  await storage.setStudentId('A');
  await storage.setCurrentCourses(courses('A的课'), 'writeA');

  // A 的异步写入刚开始，就切换到 B（epoch 变化）
  const pending = storage.setCurrentCourses(courses('迟到的A课'), 'writeLate');
  await storage.setStudentId('B');
  await pending;

  const saved = await storage.getCurrentCourses();
  assert.equal(saved.some((item) => item.courseName === '迟到的A课'), false);
});

test('A 的写入卡在落盘阶段时，B 保存完成后不会被覆盖', async () => {
  const { storage, control } = await createStorage();
  await storage.setStudentId('A');
  await storage.setCurrentCourses(courses('A的课'), 'mA');

  control.holdCurrentCourses();
  const aWrite = storage.setCurrentCourses(courses('迟到的A课'), 'mA2');
  await new Promise((resolve) => setTimeout(resolve, 20));
  assert.equal(control.waiting, true, 'A 应卡在最终落盘阶段');

  await storage.setStudentId('B');
  const bWrite = storage.setCurrentCourses(courses('B的课'), 'mB');
  control.release();
  await aWrite;
  await bWrite;

  const saved = await storage.getCurrentCourses();
  assert.equal(saved.some((item) => item.courseName === 'B的课'), true, 'B 的课表应保留');
  assert.equal(saved.some((item) => item.courseName === '迟到的A课'), false, 'A 的旧数据不应残留');
});

test('旧预取的回滚排在新课表写入之后也不会清空新课表', async () => {
  const { storage } = await createStorage();
  await storage.setStudentId('A');
  await storage.setSemester('2025-2026-1');
  await storage.setCurrentCourses(courses('旧学期课'), 'prefetch_old');

  // 切换学期：新课表的写入先入队
  await storage.setSemester('2025-2026-2');
  const newWrite = storage.setCurrentCourses(courses('新学期课'), 'new_semester');
  // 旧预取此时才回滚：判断必须发生在队列内，看到的是新课表的标记
  const rolledBack = await storage.resetCourseCacheIfMarker('prefetch_old');
  await newWrite;

  assert.equal(rolledBack, false, '不是自己的写入就不应清空');
  const saved = await storage.getCurrentCourses();
  assert.equal(saved.some((item) => item.courseName === '新学期课'), true, '新课表不能被清空');
});

test('条件清空：仍是自己的写入时才清空', async () => {
  const { storage } = await createStorage();
  await storage.setStudentId('A');
  await storage.setCurrentCourses(courses('我的课'), 'mine');
  const rolledBack = await storage.resetCourseCacheIfMarker('mine');
  assert.equal(rolledBack, true);
  const saved = await storage.getCurrentCourses();
  assert.equal(saved.length, 0, '自己的写入应被清空');
});

test('旧档案只被升级后的第一个账号认领一次，其它账号看不到', async () => {
  const { storage, store } = await createStorage();
  store.set('courseArchives', JSON.stringify(JSON.stringify(legacyData())));

  await storage.setStudentId('A');
  const aArchives = await storage.getCourseArchives();
  assert.equal(aArchives.length, 1, '第一个账号应认领旧档案');

  await storage.setStudentId('B');
  const bArchives = await storage.getCourseArchives();
  assert.equal(bArchives.length, 0, 'B 不应看到 A 的旧档案');
});

test('登录即认领：A 没打开档案页就切到 B，B 也不会认领', async () => {
  const { storage, store } = await createStorage();
  store.set('courseArchives', JSON.stringify(JSON.stringify(legacyData())));
  await storage.setStudentId('A');
  await storage.setStudentId('B');
  const bArchives = await storage.getCourseArchives();
  assert.equal(bArchives.length, 0, 'B 不应认领 A 的旧档案');
});

test('升级时已登录：启动 init 就完成认领', async () => {
  const { storage, store } = await createStorage();
  store.set('courseArchives', JSON.stringify(JSON.stringify(legacyData())));
  store.set('studentId', JSON.stringify('A'));
  // 模拟升级后首次启动
  await storage.init({});
  await storage.setStudentId('B');
  const bArchives = await storage.getCourseArchives();
  assert.equal(bArchives.length, 0, 'B 不应认领 A 的旧档案');
});

test('未登录时不认领旧档案', async () => {
  const { storage, store } = await createStorage();
  store.set('courseArchives', JSON.stringify(JSON.stringify(legacyData())));
  const archives = await storage.getCourseArchives();
  assert.equal(archives.length, 1);
  await storage.setStudentId('C');
  const claimed = await storage.getCourseArchives();
  assert.equal(claimed.length, 1, '登录后由当前账号认领');
});

test('教务自动刷新迟到后不能覆盖新账号的教务会话', async () => {
  const { storage } = await createStorage();
  await storage.setStudentId('A');
  const epoch = storage.getSessionEpoch();
  await storage.setToken('old-A');
  await storage.setStudentId('B');
  assert.equal(await storage.getToken(), '');
  await storage.setToken('B-token');
  assert.equal(await storage.setTeachingSessionIfCurrent(epoch, 'A', 'late-A', 'A'), false);
  assert.equal(await storage.getToken(), 'B-token');
  assert.equal(await storage.setTeachingSessionIfCurrent(storage.getSessionEpoch(), 'B', 'new-B', 'B'), true);
  assert.equal(await storage.getToken(), 'new-B');
});

test('电表缓存隔离账号，旧全局缓存和切号在途写入都不会泄露给新账号', async () => {
  const { storage } = await createStorage();
  await storage.setSettingString('electricityRooms', '[{"id":"legacy"}]');
  await storage.setStudentId('A');
  await storage.setIsLogin(true);
  assert.equal(await storage.getElectricityRoomsCache(), '');
  const firstSession = storage.getSessionEpoch();
  const cached = '[{"id":"A-room","remaining":"12"}]';
  assert.equal(await storage.setElectricityRoomsCache('A', firstSession, cached), true);
  assert.equal(await storage.getElectricityRoomsCache(), cached);

  await storage.setStudentId('B');
  assert.equal(await storage.getElectricityRoomsCache(), '');
  assert.equal(await storage.setElectricityRoomsCache('A', firstSession, '[{"id":"late-A"}]'), false);
  assert.equal(await storage.getElectricityRoomsCache(), '');
  const secondSession = storage.getSessionEpoch();
  assert.equal(await storage.setElectricityRoomsCache('B', secondSession, '[{"id":"B-room"}]'), true);

  await storage.setIsLogin(false);
  assert.equal(await storage.getElectricityRoomsCache(), '');
  await storage.setIsLogin(true);
  assert.equal(await storage.setElectricityRoomsCache('B', secondSession, '[]'), false);
  await storage.setStudentId('A');
  assert.equal(await storage.getElectricityRoomsCache(), cached);
});

test('共享课表启用时，个人课表写入无法覆盖已选档案的课程', async () => {
  const { storage } = await createStorage();
  await storage.setStudentId('A');
  await storage.setCurrentArchiveId('shared_example');
  const sharedCourses = courses('共享课程');
  await storage.setCourseArchives([{
    id: 'shared_example', name: '共享课表', semester: '2026-2027-1', courses: sharedCourses, isMine: false
  }]);
  await storage.setCurrentArchiveCourses('shared_example', sharedCourses);
  const originalMarker = storage.getCourseCacheMarker();
  await storage.setCurrentCourses(courses('本人课程'), 'prefetch', 'mine');
  assert.equal(await storage.getCurrentArchiveId(), 'shared_example');
  assert.equal((await storage.getCurrentCourses())[0].courseName, '共享课程');
  assert.equal(storage.getCourseCacheMarker(), originalMarker);
});

test('共享档案读取本档案的实验，刷新共享课程不丢失实验，移除后不再显示', async () => {
  const { storage } = await createStorage();
  await storage.setStudentId('A');
  await storage.setPhysicalExperimentCourses(courses('我的实验').map(course => ({
    ...course, isPhysicalExperiment: true, physicalDate: '2026-11-24'
  })));
  await storage.setCurrentCourses(courses('我的课程'));
  const id = 'shared_example';
  const save = async (name) => storage.setCourseArchives([{
    id, name: '共享档案', semester: '2026-2027-1', courses: courses(name), isMine: false
  }]);
  const names = async () => Array.from(await storage.getCurrentCourses(), course => course.courseName);
  await save('共享课程');
  await storage.setCurrentArchiveId(id);
  await storage.setPhysicalExperimentCourses(courses('导入的实验').map(course => ({
    ...course, isPhysicalExperiment: true, physicalDate: '2026-11-25'
  })));
  assert.deepEqual(await names(), ['共享课程', '导入的实验']);
  await save('刷新后的共享课程');
  assert.deepEqual(await names(), ['刷新后的共享课程', '导入的实验']);
  await storage.setCurrentArchiveCourses(id, courses('刷新后的共享课程'));
  assert.deepEqual(await names(), ['刷新后的共享课程', '导入的实验']);
  await storage.resetCourseCache();
  assert.equal(await storage.removePhysicalExperimentCourses(), 1);
  assert.deepEqual(await names(), ['刷新后的共享课程']);
});

test('删除当前共享档案前先恢复自己的课程，且保留同账号其他档案', async () => {
  const { storage } = await createStorage();
  await storage.setStudentId('A');
  const epoch = storage.getSessionEpoch();
  const mine = { id: 'mine', name: '我的课表', semester: '2026-2027-1', courses: courses('我的课程'), isMine: true };
  const shared = { id: 'shared_example', name: '同学', semester: '2025-2026-2',
    courses: courses('共享课程'), isMine: false, relation: '同学课表', termStartDate: '2026-03-02' };
  const friend = { ...shared, id: 'archive_friend', relation: '朋友课表' };
  await storage.setCourseArchives([mine, shared, friend]);
  assert.equal(await storage.activateCourseArchive(shared, epoch), true);
  assert.equal(await storage.getSharedArchiveTermStartDate(shared.id), '2026-03-02');
  assert.equal((await storage.getCurrentCourses())[0].courseName, '共享课程');
  assert.equal(await storage.removeCourseArchive(shared.id, epoch), false);
  assert.equal(await storage.activateCourseArchive(mine, epoch), true);
  assert.equal(await storage.removeCourseArchive(shared.id, epoch), true);
  assert.equal((await storage.getCurrentCourses())[0].courseName, '我的课程');
  assert.deepEqual(Array.from(await storage.getCourseArchives(), item => item.id), [mine.id, friend.id]);
});

test('每张桌面课表卡片独立保存课表，切换 App 档案不会改变已添加的卡片', async () => {
  const { storage } = await createStorage();
  await storage.setStudentId('A');
  const epoch = storage.getSessionEpoch();
  const mine = { id: 'mine', name: '我的课表', semester: '2026-2027-1',
    courses: courses('我的课程'), isMine: true, termStartDate: '2026-09-01' };
  const friend = { id: 'shared_friend', name: '朋友', semester: '2025-2026-2',
    courses: courses('朋友课程'), isMine: false, termStartDate: '2026-03-02' };
  await storage.setCourseArchives([mine, friend]);
  await storage.activateCourseArchive(friend, epoch);
  assert.equal((await storage.getWidgetSchedule('daily-1')).archiveId, friend.id);
  await storage.activateCourseArchive(mine, epoch);
  assert.equal((await storage.getWidgetSchedule('weekly-2')).archiveId, mine.id);
  assert.equal((await storage.getWidgetSchedule('daily-1')).termStart, friend.termStartDate);

  await storage.setWidgetScheduleArchive('weekly-2', friend.id);
  await storage.setWidgetScheduleArchive('daily-1', mine.id);
  await storage.setWidgetScheduleArchive('weekly-2', 'missing');
  await storage.init({});
  assert.equal((await storage.getWidgetSchedule('daily-1')).courses[0].courseName, '我的课程');
  assert.equal((await storage.getWidgetSchedule('weekly-2')).courses[0].courseName, '朋友课程');
  assert.equal(await storage.getCurrentArchiveId(), mine.id);

  await storage.removeCourseArchive(friend.id, epoch);
  assert.equal((await storage.getWidgetSchedule('weekly-2')).archiveId, mine.id);
  assert.equal((await storage.getWidgetSchedule('weekly-2')).archives.some(item => item.id === friend.id), false);
});

test('共享档案开学日期从当前账号档案取得，不读取全局缓存', async () => {
  const { storage } = await createStorage();
  await storage.setStudentId('A');
  await storage.setSettingString('archiveTermStartDate', '2025-09-01');
  await storage.setCourseArchives([{ id: 'shared_same', name: 'A 的档案', isMine: false, semester: '2025-2026-1',
    termStartDate: '2025-09-01', courses: [] }]);
  await storage.setStudentId('B');
  await storage.setCourseArchives([{ id: 'shared_same', name: 'B 的档案', isMine: false, semester: '2026-2027-1',
    courses: [] }]);
  assert.equal(await storage.getSharedArchiveTermStartDate('shared_same'), '2026-09-07');
  assert.equal(await storage.getSharedArchiveTermStartDate('shared_missing'), '');
});

test('当前我的课表在升级后采用当前课程的学期，不沿用旧档案日期', async () => {
  const { storage } = await createStorage();
  await storage.setStudentId('A');
  await storage.setSemester('2026-2027-1');
  await storage.setCourseArchives([{ id: 'mine', name: '我的课表', isMine: true, semester: '2025-2026-2',
    termStartDate: '2026-03-02', courses: courses('旧课程') }]);
  await storage.setCurrentCourses(courses('当前课表'));
  const widget = await storage.getWidgetSchedule('weekly');
  assert.equal(widget.semester, '2026-2027-1');
  assert.match(widget.termStart, /^2026-(08|09)-/);
  assert.equal(widget.courses[0].courseName, '当前课表');
});

test('同一账号切换学期后桌面周次只使用所选学期的开学日', async () => {
  const { storage } = await createStorage();
  await storage.setStudentId('A');
  await storage.setSettingString('termStartDate_A', '2026-09-07');
  await storage.setSemester('2026-2027-1');
  assert.equal((await storage.getWidgetSchedule()).termStart, '2026-09-07');
  await storage.setSemester('2026-2027-2');
  const spring = await storage.getWidgetSchedule();
  assert.equal(spring.semester, '2026-2027-2');
  assert.match(spring.termStart, /^2027-/);
  await storage.setAccountTermStartDate('A', '2026-2027-2', '2027-03-01');
  assert.equal((await storage.getWidgetSchedule()).termStart, '2027-03-01');
  await storage.setSemester('2026-2027-1');
  assert.equal((await storage.getWidgetSchedule()).termStart, '2026-09-07');
});

test('档案激活等待实验课写入键时切号不会覆盖新账号实验记录', async () => {
  const { storage } = await createStorage();
  const experiments = name => courses(name).map(course => ({ ...course, isPhysicalExperiment: true }));
  await storage.setStudentId('B');
  await storage.setPhysicalExperimentCourses(experiments('B 的实验'));
  await storage.setStudentId('A');
  await storage.getPhysicalExperimentCourses();
  const resolveKey = storage.physicalExperimentKey.bind(storage);
  let requests = 0;
  storage.physicalExperimentKey = async id => {
    if (++requests === 2) await storage.setStudentId('B');
    return resolveKey(id);
  };
  const epoch = storage.getSessionEpoch();
  const archive = { id: 'mine', name: 'A 的课表', courses: experiments('A 的实验') };
  assert.equal(await storage.activateCourseArchive(archive, epoch), false);
  assert.deepEqual(Array.from(await storage.getPhysicalExperimentCourses(), course => course.courseName), ['B 的实验']);
});

test('电表缓存合并时保留仍未读到的本地电表，更新云端匹配的余额', async () => {
  const { storage } = await createStorage();
  await storage.setStudentId('A');
  await storage.setIsLogin(true);
  const oldEpoch = storage.getSessionEpoch();
  await storage.setElectricityRoomsCache('A', oldEpoch, '[{"id":"local"},{"id":"shared","remaining":"10"}]');
  await storage.setStudentId('A');
  const epoch = storage.getSessionEpoch();
  assert.equal(await storage.setElectricityRoomsCache('A', epoch, '[{"id":"shared","remaining":"20"}]', true), true);
  assert.deepEqual(JSON.parse(await storage.getElectricityRoomsCache()), [
    { id: 'shared', remaining: '20' }, { id: 'local' },
  ]);
});

test('卡片点击入队后切号，旧账号的课表选择不会覆盖新账号', async () => {
  const { storage } = await createStorage();
  await storage.setStudentId('A');
  await storage.setCourseArchives([{ id: 'shared_a', name: 'A 的共享课表', isMine: false, semester: '2026-2027-1', courses: [] }]);
  const clickEpoch = storage.getSessionEpoch();
  await storage.setStudentId('B');
  await storage.setCourseArchives([{ id: 'shared_b', name: 'B 的共享课表', isMine: false, semester: '2026-2027-1', courses: [] }]);
  await storage.setSettingString('widgetScheduleArchive_form1_B', 'shared_b');
  await storage.setWidgetScheduleArchive('form1', 'mine', clickEpoch);
  assert.equal(await storage.getSettingString('widgetScheduleArchive_form1_B', ''), 'shared_b');
});

test('卡片点击消息携带发起账号，执行时核对账号和会话', async () => {
  const card = await readFile(new URL('../entry/src/main/ets/widget/WidgetCard.ets', import.meta.url), 'utf8');
  assert.match(card, /params: \{ action: 'selectArchive', archiveId: id, account: this\.cardAccount \}/,
    '卡片点击没有携带账号');
  const form = await readFile(new URL('../entry/src/main/ets/entryformability/EntryFormAbility.ets', import.meta.url), 'utf8');
  assert.match(form, /applyData\(formId, event\?\.action === 'selectArchive' \? event\.archiveId : undefined,/,
    '没有把卡片消息传给 applyData');
  assert.match(form, /expectedAccount \|\| AppStorage\.getInstance\(\)\.getCachedStudentId\(\)/,
    '没有固定点击时账号');
});

test('卡片课表、选项和账号来自同一次读取，自动刷新不重置旧选择', async () => {
  const { storage } = await createStorage();
  await storage.setStudentId('A');
  const epoch = storage.getSessionEpoch();
  const mine = { id: 'mine', name: '我的课表', semester: '2026-2027-1', courses: [], isMine: true };
  const friend = { id: 'shared_b', name: 'B 的课表', semester: '2026-2027-1', courses: [], isMine: false };
  await storage.setCourseArchives([mine, friend]);
  await storage.setWidgetScheduleArchive('f1', friend.id, epoch, 'A');
  const before = await storage.getWidgetSchedule('f1');
  assert.equal(before.account, 'A');
  assert.equal(before.archiveId, friend.id);
  await storage.setSettingString('widgetScheduleArchive_f1_A', 'missing');
  const fallback = await storage.getWidgetSchedule('f1');
  assert.equal(fallback.archiveId, 'mine');
  assert.equal(await storage.getSettingString('widgetScheduleArchive_f1_A', ''), 'missing', '自动刷新重写了旧选择');
});

test('切号进行中拒绝生成混合账号的桌面课表', async () => {
  const { storage } = await createStorage();
  await storage.setStudentId('A');
  await storage.setSemester('2026-2027-1');
  await storage.setCurrentCourses(courses('A 的课程'));
  let release;
  storage.profileWriteChain = new Promise(resolve => { release = resolve; });
  const switchAccount = storage.setStudentId('B');
  try {
    const schedule = await storage.getWidgetSchedule('daily-switch');
    assert.equal(schedule.status, 'switching');
    assert.equal(schedule.account, '');
    assert.equal(schedule.courses.length, 0);
  } finally {
    release();
    await switchAccount;
  }
});

test('同一学号切换身份清除旧教务密码和令牌', async () => {
  const { storage } = await createStorage();
  await storage.setStudentId('A');
  await storage.setToken('undergrad-token');
  await storage.setPassword('undergrad-password');
  await storage.setIsGraduate(true);
  assert.equal(await storage.getToken(), '');
  assert.equal(await storage.getPassword(), '');
});

test('升级后桌面卡片沿用本学期旧版准确开学日期', async () => {
  const { storage } = await createStorage();
  await storage.setStudentId('A');
  await storage.setSemester('2026-2027-1');
  await storage.setTermStartDate('2026-09-14');
  await storage.setCourseArchives([{ id: 'mine', name: '我的课表', isMine: true,
    semester: '2026-2027-1', termStartDate: '2026-09-07', courses: [] }]);
  assert.equal((await storage.getWidgetSchedule('weekly')).termStart, '2026-09-14');
  await storage.setSemester('2026-2027-2');
  assert.match((await storage.getWidgetSchedule('daily')).termStart, /^2027-/);
});

test('自动刷新先入队，随后点击切换的档案不会被自动写入覆盖', async () => {
  const { storage, control } = await createStorage();
  await storage.setStudentId('A');
  const sid = 'A';
  const epoch = storage.getSessionEpoch();
  const archive = { id: 'shared_friend', name: '朋友的课表', isMine: false, semester: '2026-2027-1', courses: [] };
  await storage.setCourseArchives([archive]);
  control.holdCurrentCourses();
  const hold = storage.setCurrentCourses(courses('我的课程'));
  while (!control.waiting) await new Promise(resolve => setTimeout(resolve, 1));
  const refresh = storage.getWidgetSchedule('f1');
  const click = storage.setWidgetScheduleArchive('f1', archive.id, epoch, sid);
  control.release();
  await hold;
  assert.equal((await refresh).archiveId, 'mine');
  await click;
  assert.equal((await storage.getWidgetSchedule('f1')).archiveId, archive.id);
});

test('点击先入队时，后续自动刷新读取已切换的档案', async () => {
  const { storage, control } = await createStorage();
  await storage.setStudentId('A');
  const epoch = storage.getSessionEpoch();
  const archive = { id: 'shared_friend', name: '朋友的课表', isMine: false, semester: '2026-2027-1', courses: [] };
  await storage.setCourseArchives([archive]);
  control.holdCurrentCourses();
  const hold = storage.setCurrentCourses(courses('我的课程'));
  while (!control.waiting) await new Promise(resolve => setTimeout(resolve, 1));
  let queued;
  const ready = new Promise(resolve => { queued = resolve; });
  const enqueue = storage.enqueueCourseWrite.bind(storage);
  storage.enqueueCourseWrite = task => {
    const result = enqueue(task);
    queued();
    return result;
  };
  const click = storage.setWidgetScheduleArchive('f2', archive.id, epoch, 'A');
  await ready;
  const refresh = storage.getWidgetSchedule('f2');
  control.release();
  await Promise.all([hold, click]);
  assert.equal((await refresh).archiveId, archive.id);
});

test('已登录用户升级迁移明文密码，退出后清除全部凭据并拒绝迟到的会话写入', async () => {
  const { storage, store } = await createStorage([
    ['studentId', JSON.stringify('A')], ['isLogin', true],
    ['password', JSON.stringify('old-pwd')], ['physicalExperimentPassword', JSON.stringify('lab-pwd')],
  ]);
  assert.equal(await storage.getPassword(), 'old-pwd');
  assert.equal(await storage.getPhysicalExperimentPassword(), 'lab-pwd');
  assert.equal(store.has('password'), false);
  assert.equal(store.has('physicalExperimentPassword'), false);
  const epoch = storage.getSessionEpoch();
  await storage.setTeachingSessionIfCurrent(epoch, 'A', 'token-A', '');
  await storage.setAppAuthTokensIfSession(epoch, 'A', 'access-A', 'refresh-A', 100, 200);
  assert.equal(await storage.clearSavedSession(), true);
  assert.deepEqual(await Promise.all([
    storage.getStudentId(), storage.getPassword(), storage.getPhysicalExperimentPassword(),
    storage.getToken(), storage.getAppAuthAccessToken(), storage.getAppAuthRefreshToken(),
  ]), ['', '', '', '', '', '']);
  assert.equal(await storage.setTeachingSessionIfCurrent(epoch, 'A', 'late', ''), false);
});

test('安全令牌删除失败时旧会话不可用，保留账号以便重试退出', async () => {
  const { storage } = await createStorage();
  await storage.setStudentId('A');
  await storage.setIsLogin(true);
  await storage.setPassword('saved-password');
  const epoch = storage.getSessionEpoch();
  await storage.setTeachingSessionIfCurrent(epoch, 'A', 'token-A', '');
  await storage.setAppAuthTokensIfSession(epoch, 'A', 'access-A', 'refresh-A', 100, 200);
  await assert.rejects(storage.clearSavedSession(epoch, '', async () => {
    throw new Error('secure storage unavailable');
  }), /secure storage unavailable/);
  assert.equal(await storage.getStudentId(), 'A');
  assert.deepEqual(await Promise.all([
    storage.getToken(), storage.getAppAuthAccessToken(), storage.getAppAuthRefreshToken(),
  ]), ['', '', '']);
  assert.equal(await storage.setTeachingSessionIfCurrent(epoch, 'A', 'late', ''), false);
  assert.equal(await storage.clearSavedSession(), true);
  assert.equal(await storage.getStudentId(), '');
  assert.equal(await storage.getPassword(), '');
});

test('旧版退出后遗留的密码不会恢复为新版本会话', async () => {
  const { storage, store } = await createStorage([
    ['studentId', JSON.stringify('A')], ['isLogin', false],
    ['password', JSON.stringify('old-pwd')], ['appAuthAccessToken', JSON.stringify('old-token')],
  ]);
  assert.equal(await storage.getPassword(), '');
  assert.equal(await storage.getStudentId(), '');
  assert.equal(await storage.getAppAuthAccessToken(), '');
  assert.equal(store.has('password'), false);
});

test('切换学期只作废旧课表数据，允许同一账号完成在途认证', async () => {
  const { storage } = await createStorage();
  await storage.setStudentId('A');
  const accountEpoch = storage.getSessionEpoch();
  const courseEpoch = storage.getCourseDataEpoch();
  await storage.setSemester('2026-2027-2');
  assert.equal(storage.getSessionEpoch(), accountEpoch);
  assert.ok(storage.getCourseDataEpoch() > courseEpoch);
  assert.equal(await storage.setAppAuthTokensIfSession(accountEpoch, 'A', 'app-A', 'refresh-A', 100, 200), true);
});

test('超过单值大小的课表按分片存储后可完整往返', async () => {
  const { storage, store } = await createStorage();
  await storage.setStudentId('CHUNK');
  const large = Array.from({ length: 240 }, (_, index) => ({
    courseName: `课程${index}-${'内容'.repeat(220)}`,
    teacher: '教师', location: '教一楼', dayOfWeek: (index % 7) + 1,
    startPeriod: 1, endPeriod: 2, weekRanges: '1-16', color: '#fff'
  }));
  await storage.setCurrentCourses(large, 'large-courses');
  const saved = await storage.getCurrentCourses();
  assert.equal(saved.length, 240);
  assert.equal(saved[239].courseName.startsWith('课程239-'), true);
  assert.ok([...store.keys()].some(key => key.endsWith('__chunks')), '应产生分片元数据');
});
