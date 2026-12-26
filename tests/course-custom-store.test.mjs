// 手动添加/编辑课程在 AppStorage 中的持久化：我的课表、按学期/账号隔离与删除。
import { credentialVaultModule } from './helpers/credential-vault.mjs';
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { stripTypeScriptTypes } from 'node:module';
import { createContext, SourceTextModule, SyntheticModule } from 'node:vm';

const root = new URL('../entry/src/main/ets/', import.meta.url);

async function createStorage() {
  const store = new Map();
  const ctx = createContext({ console });
  const ark = new SyntheticModule(['preferences'], function () {
    this.setExport('preferences', {
      getPreferences: async () => ({
        get: async (key, fallback) => (store.has(key) ? store.get(key) : fallback),
        put: async (key, value) => { store.set(key, value); },
        delete: async (key) => { store.delete(key); },
        flush: async () => {},
      }),
    });
  }, { context: ctx });
  const ability = new SyntheticModule(['common'], function () { this.setExport('common', {}); }, { context: ctx });
  const model = new SyntheticModule(
    ['ScheduleSettings', 'DEFAULT_SETTINGS', 'CourseArchive', 'CourseData'],
    function () {
      this.setExport('ScheduleSettings', undefined);
      this.setExport('DEFAULT_SETTINGS', {});
      this.setExport('CourseArchive', undefined);
      this.setExport('CourseData', undefined);
    }, { context: ctx });
  const code = await readFile(new URL('store/AppStorage.ts', root), 'utf8');
  const mod = new SourceTextModule(stripTypeScriptTypes(code, { mode: 'transform' }), { context: ctx });
  await mod.link((name) => {
    if (name === './CredentialVault') return credentialVaultModule(ctx);
    if (name === '@kit.ArkData') return ark;
    if (name === '@kit.AbilityKit') return ability;
    if (name === '../model/CourseModel') return model;
    throw new Error('Unexpected import ' + name);
  });
  await mod.evaluate();
  const storage = mod.namespace.AppStorage.getInstance();
  await storage.init({});
  return { storage, store };
}

const schoolCourse = (name) => ({
  courseName: name, teacher: '张老师', location: '教1-101', dayOfWeek: 1, startPeriod: 1, endPeriod: 2,
  weekRanges: '1-16', color: '#111111',
});

const customCourse = (name, changes = {}) => ({
  courseName: name, teacher: '李老师', location: '教2-202', classNo: 'C001', dayOfWeek: 3,
  startPeriod: 5, endPeriod: 6, weekRanges: '1-4,6-8', color: '#22AA88', isCustom: true,
  ...changes,
});

async function prepared() {
  const { storage, store } = await createStorage();
  await storage.setStudentId('A');
  await storage.setSemester('2026-2027-1');
  return { storage, store };
}

test('添加自定义课程：同时进入当前课表与学期自定义列表', async () => {
  const { storage } = await prepared();
  await storage.setCurrentCourses([schoolCourse('高数')]);
  const added = customCourse('线代');
  assert.equal(await storage.saveCustomCourse(added, null), true);

  const current = await storage.getCurrentCourses();
  assert.deepEqual(Array.from(current, (item) => item.courseName), ['高数', '线代']);
  assert.equal(current[1].isCustom, true);
  assert.equal(current[1].classNo, 'C001');
  const custom = await storage.getCustomCourses();
  assert.equal(custom.length, 1);
  assert.equal(custom[0].courseName, '线代');
});

test('教务处课表覆盖 currentCourses 后，自定义课程仍保留在学期列表中', async () => {
  const { storage } = await prepared();
  await storage.setCurrentCourses([schoolCourse('高数')]);
  await storage.saveCustomCourse(customCourse('线代'), null);
  // 模拟一次教务刷新：只写回学校课表（合并点在外面，见 CoursePage 源码断言）。
  await storage.setCurrentCourses([schoolCourse('高数'), schoolCourse('大物')]);
  assert.deepEqual(Array.from(await storage.getCurrentCourses(), (item) => item.courseName), ['高数', '大物']);
  assert.deepEqual(Array.from(await storage.getCustomCourses(), (item) => item.courseName), ['线代']);
});

test('编辑自定义课程：原记录在当前课表与自定义列表都被替换，不会出现两份', async () => {
  const { storage } = await prepared();
  await storage.setCurrentCourses([schoolCourse('高数')]);
  const original = customCourse('线代');
  await storage.saveCustomCourse(original, null);
  const edited = customCourse('线性代数', {
    teacher: '王老师', location: '教3-303', startPeriod: 7, endPeriod: 8, weekRanges: '1-8',
  });
  assert.equal(await storage.saveCustomCourse(edited, original), true);

  const current = await storage.getCurrentCourses();
  assert.deepEqual(Array.from(current, (item) => item.courseName), ['高数', '线性代数']);
  assert.equal(current[1].teacher, '王老师');
  assert.equal(current[1].weekRanges, '1-8');
  const custom = await storage.getCustomCourses();
  assert.deepEqual(Array.from(custom, (item) => item.courseName), ['线性代数']);
  assert.equal(custom[0].startPeriod, 7);
});

test('编辑教务处课程后它变为自定义课程并保留，刷新时不会丢掉修改', async () => {
  const { storage } = await prepared();
  const original = schoolCourse('高数');
  await storage.setCurrentCourses([original]);
  const edited = customCourse('高等数学', { isCustom: true, startPeriod: 3, endPeriod: 4 });
  assert.equal(await storage.saveCustomCourse(edited, original), true);
  assert.deepEqual(Array.from(await storage.getCustomCourses(), (item) => item.courseName), ['高等数学']);
  assert.deepEqual(Array.from(await storage.getCurrentCourses(), (item) => item.courseName), ['高等数学']);
  assert.equal((await storage.getCurrentCourses())[0].isCustom, true);
});

test('删除自定义课程同时从当前课表和学期列表移除；删除最后一门后当前课表为空', async () => {
  const { storage } = await prepared();
  const only = customCourse('线代');
  assert.equal(await storage.saveCustomCourse(only, null), true);
  assert.equal(await storage.deleteCourseFromCurrent(only), true);
  assert.equal((await storage.getCurrentCourses()).length, 0);
  assert.equal((await storage.getCustomCourses()).length, 0);
  assert.equal(await storage.deleteCourseFromCurrent(only), false, '已删除的课程不能重复删除成功');
});

test('删除教务处课程不会删掉自定义课程；删除共享课表里的课程会被拒绝', async () => {
  const { storage } = await prepared();
  const school = schoolCourse('高数');
  await storage.setCurrentCourses([school]);
  await storage.saveCustomCourse(customCourse('线代'), null);
  assert.equal(await storage.deleteCourseFromCurrent(school), true);
  const current = await storage.getCurrentCourses();
  assert.deepEqual(Array.from(current, (item) => item.courseName), ['线代']);
  assert.deepEqual(Array.from(await storage.getCustomCourses(), (item) => item.courseName), ['线代']);

  await storage.setCurrentArchiveId('shared_x');
  assert.equal(await storage.saveCustomCourse(customCourse('新课程'), null), false);
  assert.equal(await storage.deleteCourseFromCurrent(customCourse('线代')), false);
});

test('自定义课程按学期隔离：切学期后读不到，切回来还在', async () => {
  const { storage } = await prepared();
  await storage.setCurrentCourses([schoolCourse('高数')]);
  await storage.saveCustomCourse(customCourse('线代'), null);
  await storage.setSemester('2026-2027-2');
  await storage.setCurrentCourses([]);
  assert.equal((await storage.getCustomCourses()).length, 0);
  await storage.saveCustomCourse(customCourse('下学期课程'), null);
  assert.deepEqual(Array.from(await storage.getCustomCourses(), (item) => item.courseName), ['下学期课程']);

  await storage.setSemester('2026-2027-1');
  assert.deepEqual(Array.from(await storage.getCustomCourses(), (item) => item.courseName), ['线代']);
});

test('自定义课程按账号隔离，切号后看不到上一账号的课程', async () => {
  const { storage } = await prepared();
  await storage.setCurrentCourses([schoolCourse('高数')]);
  await storage.saveCustomCourse(customCourse('A 的课程'), null);
  await storage.setStudentId('B');
  await storage.setSemester('2026-2027-1');
  assert.equal((await storage.getCustomCourses()).length, 0);
});

test('删除物理实验课程时同步从实验缓存移除，不会马上又被合并回来', async () => {
  const { storage } = await prepared();
  const experiment = {
    courseName: '实验12-3', teacher: '实验老师', location: '实验楼', dayOfWeek: 2,
    startPeriod: 5, endPeriod: 6, weekRanges: '3', isPhysicalExperiment: true, physicalDate: '2026-10-09',
  };
  await storage.setCurrentCourses([]);
  // 走普通保存（自定义列表）会保留 isPhysicalExperiment 字段，和真实编辑流程一致。
  await storage.saveCustomCourse({ ...experiment, isCustom: true }, null);
  const before = await storage.getCurrentCourses();
  assert.equal(before.some((item) => item.courseName === '实验12-3'), true);
  assert.equal(await storage.deleteCourseFromCurrent(before.find((item) => item.courseName === '实验12-3')), true);
  const after = await storage.getCurrentCourses();
  assert.equal(after.some((item) => item.courseName === '实验12-3'), false);
  assert.equal(after.some((item) => item.isPhysicalExperiment === true), false);
});

// AppStorage 内部按归一化周次比较，这里给出与 courseIdentityKey 一致的手写来源键。
const SCHOOL_KEY = '高等数学|张老师|教1-101||1|1|2|1-16';

function customKeyOf(sid, semester) {
  return `customCourses_${encodeURIComponent(sid)}_${encodeURIComponent(semester)}`;
}

test('编辑教务课程后保存：自定义列表记录来源键，重复编辑不会累积副本', async () => {
  const { storage, store } = await prepared();
  const school = schoolCourse('高等数学');
  await storage.setCurrentCourses([school]);
  const edited = { ...customCourse('高等数学'), originKey: SCHOOL_KEY, weekRanges: '1-16' };
  assert.equal(await storage.saveCustomCourse(edited, school), true);
  let custom = await storage.getCustomCourses();
  assert.equal(custom.length, 1);
  assert.equal(custom[0].originKey, SCHOOL_KEY, '编辑教务课程应记录来源键');

  const editedAgain = { ...customCourse('高等数学'), teacher: '李老师', originKey: SCHOOL_KEY, weekRanges: '1-16' };
  assert.equal(await storage.saveCustomCourse(editedAgain, custom[0]), true);
  custom = await storage.getCustomCourses();
  assert.equal(custom.length, 1, '再次编辑应替换同源记录而不是追加');
  assert.equal(custom[0].teacher, '李老师');
  assert.equal((await storage.getCurrentCourses()).length, 1);
});

test('删除教务课程时一并删掉自定义副本与自定义缓存', async () => {
  const { storage, store } = await prepared();
  const school = schoolCourse('高等数学');
  const edited = { ...customCourse('高等数学'), originKey: SCHOOL_KEY, weekRanges: '1-16' };
  // 模拟旧版本遗留状态：原课与副本同时存在
  await storage.setCurrentCourses([school, edited]);
  store.set(customKeyOf('A', '2026-2027-1'), JSON.stringify([edited]));

  assert.equal(await storage.deleteCourseFromCurrent(school), true);
  assert.equal((await storage.getCurrentCourses()).length, 0, '原课与副本必须一起删除');
  assert.equal((await storage.getCustomCourses()).length, 0, '自定义缓存必须一起清理，否则刷新会合并回来');
});

test('自定义副本与教务课内容完全相同时，删除也能清掉自定义缓存', async () => {
  const { storage, store } = await prepared();
  const school = schoolCourse('高数');
  const sameContent = { ...school, isCustom: true };
  // 旧合并逻辑会保留教务那条、把自定义留在缓存里（没有 isCustom 标记可删）
  await storage.setCurrentCourses([school]);
  store.set(customKeyOf('A', '2026-2027-1'), JSON.stringify([sameContent]));

  assert.equal(await storage.deleteCourseFromCurrent(school), true);
  assert.equal((await storage.getCurrentCourses()).length, 0);
  assert.equal((await storage.getCustomCourses()).length, 0);
});

test('一键移除实验课程不会误删用户手动添加的实验课', async () => {
  const { storage } = await prepared();
  const manual = { ...customCourse('物理实验A'), isCustom: true };
  await storage.setCurrentCourses([]);
  assert.equal(await storage.saveCustomCourse(manual, null), true);
  const removed = await storage.removePhysicalExperimentCourses();
  assert.equal(removed, 0, '自定义课程不属于教务处实验课，不应被一键移除');
  const current = await storage.getCurrentCourses();
  assert.equal(current.some((item) => item.courseName === '物理实验A'), true);
  assert.equal((await storage.getCustomCourses()).length, 1);
});

test('刷新写入带缓存标记守卫：期间保存课程时放弃旧快照，不覆盖用户改动', async () => {
  const { storage } = await prepared();
  await storage.setCurrentCourses([schoolCourse('高数')]);
  const marker = storage.getCourseCacheMarker();
  assert.equal(typeof marker, 'string');
  assert.ok(marker.length > 0, '读取课表后应有缓存标记');

  // 刷新期间用户保存了新课程（标记随之改变）
  assert.equal(await storage.saveCustomCourse(customCourse('线代'), null), true);

  // 刷新拿旧快照写回应被拒绝
  assert.equal(await storage.setCurrentCoursesIfMarker([schoolCourse('高数')], marker, 'mine'), false);
  let current = await storage.getCurrentCourses();
  assert.equal(current.some((item) => item.courseName === '线代'), true, '不能覆盖刚保存的课程');

  // 标记未变化时正常写入并更新标记
  const freshMarker = storage.getCourseCacheMarker();
  assert.equal(await storage.setCurrentCoursesIfMarker(
    [schoolCourse('高数'), schoolCourse('大物')], freshMarker, 'mine'), true);
  current = await storage.getCurrentCourses();
  assert.deepEqual(Array.from(current, (item) => item.courseName).sort(), ['大物', '高数']);
  assert.notEqual(storage.getCourseCacheMarker(), freshMarker, '写入后应更新缓存标记');
});

test('刷新写入守卫在切换档案时拒绝写入', async () => {
  const { storage } = await prepared();
  await storage.setCurrentCourses([schoolCourse('高数')]);
  const marker = storage.getCourseCacheMarker();
  await storage.setCurrentArchiveId('shared_x');
  assert.equal(await storage.setCurrentCoursesIfMarker([schoolCourse('高数')], marker, 'mine'), false);
});
