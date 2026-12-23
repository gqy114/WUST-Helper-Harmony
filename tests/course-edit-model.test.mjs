// 手动增删课程：周次转换、表单校验与课程对象生成（对齐 Android EditActivity）。
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { stripTypeScriptTypes } from 'node:module';
import { createContext, SourceTextModule, SyntheticModule } from 'node:vm';
import {
  TOTAL_WEEKS,
  courseWeekNumbers,
  weekRangesFromNumbers,
} from '../entry/src/main/ets/model/CourseModel.ts';

const context = createContext({ console });
const courseModel = new SyntheticModule(
  ['CourseData', 'TOTAL_WEEKS', 'courseWeekNumbers', 'weekRangesFromNumbers'],
  function () {
    this.setExport('CourseData', undefined);
    this.setExport('TOTAL_WEEKS', TOTAL_WEEKS);
    this.setExport('courseWeekNumbers', courseWeekNumbers);
    this.setExport('weekRangesFromNumbers', weekRangesFromNumbers);
  }, { context });
const code = await readFile(new URL('../entry/src/main/ets/model/CourseEditModel.ts', import.meta.url), 'utf8');
const module = new SourceTextModule(stripTypeScriptTypes(code, { mode: 'transform' }), { context });
await module.link((name) => {
  assert.equal(name, './CourseModel');
  return courseModel;
});
await module.evaluate();
const {
  buildCourseFromDraft,
  courseWeeksLabel,
  draftFromCourse,
  normalizeCourseWeeks,
  sameCourseContent,
} = module.namespace;

function baseCourse() {
  return {
    courseName: '高等数学', teacher: '张老师', location: '教1-203', classNo: 'A001',
    dayOfWeek: 1, startPeriod: 1, endPeriod: 2, weekRanges: '1-4,6-8', color: '#FD999A',
  };
}

const draftFor = (changes = {}) => ({
  courseName: '大学英语', teacher: ' 李老师 ', location: ' 外语楼 ', classNo: ' B002 ',
  dayOfWeek: 3, startPeriod: 5, endPeriod: 6, weeks: [1, 2, 3, 5],
  ...changes,
});

test('周次列表与周次范围能互转，并兼容单周/双周表达式', () => {
  assert.deepEqual(courseWeekNumbers('1-16'), Array.from({ length: 16 }, (_, i) => i + 1));
  assert.deepEqual(courseWeekNumbers('1-4,6-8'), [1, 2, 3, 4, 6, 7, 8]);
  assert.deepEqual(courseWeekNumbers('1-8单'), [1, 3, 5, 7]);
  assert.deepEqual(courseWeekNumbers(''), []);
  assert.equal(weekRangesFromNumbers([1, 2, 3, 5, 7, 8]), '1-3,5,7-8');
  assert.equal(weekRangesFromNumbers([1, 3, 5]), '1,3,5');
  assert.equal(weekRangesFromNumbers([]), '');
  assert.equal(weekRangesFromNumbers([0, 26, 5, 5, 3]), '3,5');
  assert.deepEqual(Array.from(normalizeCourseWeeks([5, 2, 2, 30, 1])), [1, 2, 5]);
  assert.equal(courseWeeksLabel([]), '未选择');
  assert.equal(courseWeeksLabel([1, 2, 3, 5]), '1-3,5周');
});

test('从课程生成编辑草稿，记住教学班号并展开周次', () => {
  const draft = draftFromCourse(baseCourse());
  assert.equal(draft.courseName, '高等数学');
  assert.equal(draft.classNo, 'A001');
  assert.equal(draft.teacher, '张老师');
  assert.equal(draft.dayOfWeek, 1);
  assert.equal(draft.startPeriod, 1);
  assert.equal(draft.endPeriod, 2);
  assert.deepEqual(Array.from(draft.weeks), [1, 2, 3, 4, 6, 7, 8]);
  // 兼容缺少可选字段的旧数据
  const legacy = draftFromCourse({ courseName: '旧课', teacher: '', location: '', dayOfWeek: 2, startPeriod: 3, endPeriod: 4, weekRanges: '' });
  assert.equal(legacy.classNo, '');
  assert.deepEqual(Array.from(legacy.weeks), []);
});

test('添加课程必填校验：名称、周次、星期和节次', () => {
  for (const [change, expected] of [
    [{ courseName: '   ' }, '请输入课程名称'],
    [{ weeks: [] }, '请选择上课周次'],
    [{ dayOfWeek: 0 }, '请选择星期'],
    [{ dayOfWeek: 8 }, '请选择星期'],
    [{ startPeriod: 0 }, '请选择正确的节次'],
    [{ endPeriod: 13 }, '请选择正确的节次'],
    [{ startPeriod: 6, endPeriod: 4 }, '请选择正确的节次'],
  ]) {
    const plan = buildCourseFromDraft(draftFor(change), null, '#66CC99');
    assert.equal(plan.course, null);
    assert.equal(plan.error, expected, JSON.stringify(change));
  }
});

test('添加课程生成自定义课程对象并压缩周次', () => {
  const plan = buildCourseFromDraft(draftFor({ weeks: [8, 1, 2, 3, 3, 1, 6, 7, 5] }), null, '#66CC99');
  assert.equal(plan.error, '');
  assert.deepEqual({ ...plan.course }, {
    courseName: '大学英语', teacher: '李老师', location: '外语楼', classNo: 'B002',
    dayOfWeek: 3, startPeriod: 5, endPeriod: 6, weekRanges: '1-3,5-8',
    color: '#66CC99', isCustom: true,
  });
});

test('编辑课程保留原颜色与物理实验标记，并标记为自定义课程', () => {
  const original = { ...baseCourse(), isPhysicalExperiment: true, physicalDate: '2026-10-09' };
  const plan = buildCourseFromDraft(draftFor(), original, '#000000');
  assert.equal(plan.error, '');
  assert.equal(plan.course.color, '#FD999A', '编辑后应保留原来的课程颜色');
  assert.equal(plan.course.isCustom, true);
  assert.equal(plan.course.isPhysicalExperiment, true);
  assert.equal(plan.course.physicalDate, '2026-10-09');
});

test('sameCourseContent 用于定位原记录：忽略颜色，区分教学班号与自定义标记', () => {
  const left = baseCourse();
  assert.equal(sameCourseContent(left, baseCourse()), true);
  assert.equal(sameCourseContent(left, { ...baseCourse(), color: '#000000' }), true);
  assert.equal(sameCourseContent(left, { ...baseCourse(), classNo: 'A002' }), false);
  assert.equal(sameCourseContent(left, { ...baseCourse(), isCustom: true }), false);
  assert.equal(sameCourseContent(left, { ...baseCourse(), startPeriod: 3 }), false);
  assert.equal(sameCourseContent(left, { ...baseCourse(), weekRanges: '1-16' }), false);
});
