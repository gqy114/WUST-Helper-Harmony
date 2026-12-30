// 课表长按添加、课程详情编辑/删除入口与课程编辑页的路由接线（参考 Android EditActivity）。
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { stripTypeScriptTypes } from 'node:module';
import { runInNewContext } from 'node:vm';

const root = '../entry/src/main/ets/';
const source = (path) => readFile(new URL(root + path, import.meta.url), 'utf8');

test('课表网格支持长按：空白格和已有课程都会上报星期与起始节次', async () => {
  const page = await source('components/CourseCalendar.ets');
  assert.match(page, /onSlotLongPress\?: \(dayOfWeek: number, startPeriod: number\) => void;/);
  assert.match(page, /LongPressGesture\(\)\.onAction\(\(\) => \{\s*this\.notifySlotLongPress\(this\.displayWeekday\(day\), slot\.startPeriod\);/,
    '空白格没有长按手势');
  assert.match(page, /LongPressGesture\(\)\.onAction\(\(\) => \{\s*this\.notifySlotLongPress\(group\.displayCourse\.dayOfWeek, group\.displayCourse\.startPeriod\);/,
    '已有课程块没有长按手势');
  assert.match(page, /private notifySlotLongPress\(dayOfWeek: number, startPeriod: number\): void \{[\s\S]*?this\.onSlotLongPress\(dayOfWeek, startPeriod\)/);
});

test('更多菜单新增“添加课程”，CoursePage 处理 index 7 并传入长按回调', async () => {
  const menu = await source('components/CourseMoreMenu.ets');
  assert.match(menu, /\{ icon: \$r\('app\.media\.add'\), text: '添加课程', hasCheckbox: false \}/);
  const page = await source('pages/course/CoursePage.ets');
  assert.match(page, /if \(index === 7\) \{\s*this\.openCourseEditor\(null\);\s*return;\s*\}/);
  assert.match(page, /onSlotLongPress: \(dayOfWeek: number, startPeriod: number\) => this\.onCalendarSlotLongPress\(dayOfWeek, startPeriod\)/);
});

test('课程详情浮层增加编辑/删除按钮，删除前确认且共享课表不可修改', async () => {
  const page = await source('pages/course/CoursePage.ets');
  assert.match(page, /Button\('编辑课程'\)[\s\S]{0,260}?this\.editTappedCourse\(\)/);
  assert.match(page, /Button\('删除课程'\)[\s\S]{0,260}?this\.deleteTappedCourse\(\)/);
  assert.match(page, /共享课表仅支持查看，不能编辑课程/);
  assert.match(page, /共享课表仅支持查看，不能删除课程/);
  assert.match(page, /该课程为教务处课程，确认删除吗？/);
  assert.match(page, /AlertDialog\.show\(\{[\s\S]{0,200}?'删除课程'[\s\S]{0,600}?this\.removeTappedCourse\(course\)/);
  assert.match(page, /deleteCourseFromCurrent\(course\)/);
});

test('refresh 时合并按学期的自定义课程；删除最后一门后同步清空内存旧课表', async () => {
  const page = await source('pages/course/CoursePage.ets');
  assert.match(page, /list = mergeCustomCourses\(list, await s\.getCustomCourses\(\)\)/);
  assert.match(page, /if \(currentCourses\.length === 0 && archiveId === 'mine'\) \{[\s\S]{0,300}?this\.store\.setCourses\(\[\]\);[\s\S]{0,200}?this\.empty = true;/);
});

test('课程编辑页覆盖添加/编辑/保存/删除流程，并注册到 main_pages', async () => {
  const page = await source('pages/course/CourseEditPage.ets');
  for (const label of ['课程名称', '教学班号', '老师', '教室', '星期', '开始节次', '结束节次', '上课周次', '保存', '删除课程']) {
    assert.ok(page.includes(`'${label}'`) || page.includes(`\`${label}\``) || page.includes(label), `缺少 ${label}`);
  }
  assert.match(page, /Select\(WEEKDAY_LABELS\.map\(/);
  assert.match(page, /this\.toggleWeek\(week\)/);
  assert.match(page, /buildCourseFromDraft\(this\.draft\(\), this\.isEdit \? this\.original : null, color\)/);
  assert.match(page, /storage\.saveCustomCourse\(plan\.course, this\.isEdit \? this\.original : null\)/);
  assert.match(page, /storage\.deleteCourseFromCurrent\(course\)/);
  assert.match(page, /mode === 'edit' && params\.courseJson/);
  const routes = JSON.parse(await readFile(
    new URL('../entry/src/main/resources/base/profile/main_pages.json', import.meta.url), 'utf8'));
  assert.ok(routes.src.includes('pages/course/CourseEditPage'));
  const coursePage = await source('pages/course/CoursePage.ets');
  assert.match(coursePage, /router\.pushUrl\(\{ url: 'pages\/course\/CourseEditPage', params: params \}\)/);
});

test('课程存储保留 classNo/isCustom，启动预取不会丢掉自定义课程', async () => {
  const store = await source('store/CourseStore.ets');
  assert.match(store, /classNo: raw\.classNo,/);
  assert.match(store, /isCustom: raw\.isCustom,/);
  const prefetch = await source('service/LaunchPrefetchService.ets');
  assert.match(prefetch, /await storage\.getCustomCourses\(\)/);
  assert.match(prefetch, /list = mergeCustomCourses\(list, custom\)/);
  assert.match(store, /originKey: raw\.originKey,/);
});

test('移除实验课先读取当前档案的合并结果，不能漏掉独立实验课缓存', async () => {
  const store = await source('store/AppStorage.ts');
  const method = store.slice(store.indexOf('async removePhysicalExperimentCourses'),
    store.indexOf('/** 成绩缓存按学号隔离', store.indexOf('async removePhysicalExperimentCourses')));
  assert.match(method, /const current = await this\.readCurrentCoursesUnlocked\(archiveId\);/,
    '移除实验课不能只读全局 currentCourses');
});

test('删除共享档案实验课不写回全局 currentCourses', async () => {
  const store = await source('store/AppStorage.ts');
  const method = store.slice(store.indexOf('async removePhysicalExperimentCourses'),
    store.indexOf('/** 成绩缓存按学号隔离', store.indexOf('async removePhysicalExperimentCourses')));
  assert.match(method, /if \(archiveId === 'mine'\) await this\.put(?:LargeString|Str)\('currentCourses', JSON\.stringify\(remaining\)\);/,
    '共享档案删除不能覆盖我的课表缓存');
});

test('openCourseEditor 根据是否有原课程传 add/edit 参数', async () => {
  const page = await source('pages/course/CoursePage.ets');
  const start = page.indexOf('  private openCourseEditor(');
  const end = page.indexOf('  private async editTappedCourse(', start);
  assert.ok(start >= 0 && end > start);
  const methods = page.slice(start, end);
  const calls = [];
  const router = { pushUrl: (options) => { calls.push(options); return Promise.resolve(); } };
  const P = runInNewContext(stripTypeScriptTypes(`class P { ${methods} }; P;`, { mode: 'transform' }), {
    router,
    promptAction: { showToast() {} },
    console,
  });
  const pageInstance = new P();
  pageInstance.openCourseEditor(null, 3, 5);
  pageInstance.onCalendarSlotLongPress(2, 7);
  const course = {
    courseName: '高数', teacher: '张老师', location: '教1-101', dayOfWeek: 1, startPeriod: 1, endPeriod: 2, weekRanges: '1-16',
  };
  pageInstance.openCourseEditor(course);
  assert.equal(calls.length, 3);
  assert.equal(calls[0].url, 'pages/course/CourseEditPage');
  assert.deepEqual({ ...calls[0].params }, { mode: 'add', dayOfWeek: 3, startPeriod: 5 });
  assert.deepEqual({ ...calls[1].params }, { mode: 'add', dayOfWeek: 2, startPeriod: 7 });
  assert.equal(calls[2].params.mode, 'edit');
  assert.deepEqual(JSON.parse(calls[2].params.courseJson), course);
});
