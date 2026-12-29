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
  courseIdentityKey,
  courseOriginKey,
  courseWeeksLabel,
  draftFromCourse,
  isSameCourseRecord,
  mergeCustomCourses,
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
    // 新增课程以自己的身份作为来源键，后续编辑沿用同一个键。
    originKey: '大学英语|李老师|外语楼|B002|3|5|6|1-3,5-8',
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

test('编辑教务课程会记录来源键，再次编辑沿用同一个来源', () => {
  const school = baseCourse();
  const first = buildCourseFromDraft({ ...draftFromCourse(school), teacher: '王老师' }, school, '#111111');
  assert.equal(first.error, '');
  assert.equal(first.course.originKey, courseIdentityKey(school), '编辑教务课程应记录原课身份');
  const second = buildCourseFromDraft({ ...draftFromCourse(first.course), teacher: '李老师' }, first.course, '#111111');
  assert.equal(second.error, '');
  assert.equal(second.course.originKey, first.course.originKey, '再次编辑必须沿用同一来源键，不能累积副本');
  // 新添加的课程以自己的身份作为来源
  const created = buildCourseFromDraft({ ...draftFromCourse(school), teacher: '赵老师' }, null, '#111111');
  assert.equal(created.course.originKey, courseIdentityKey(created.course));
});

test('课程身份键按周次集合归一化：1-16 与展开写法视为同一门课', () => {
  const school = { ...baseCourse(), weekRanges: '1-16' };
  const sameSingleDouble = { ...baseCourse(), weekRanges: '1,3,5,7,9,11,13,15' };
  assert.notEqual(courseIdentityKey(school), courseIdentityKey(sameSingleDouble));
  assert.equal(courseIdentityKey({ ...baseCourse(), weekRanges: '1-4,6-8' }),
    courseIdentityKey({ ...baseCourse(), weekRanges: '1,2,3,4,6,7,8' }));
  assert.equal(courseIdentityKey({ ...baseCourse(), weekRanges: '1-16单' }),
    courseIdentityKey({ ...baseCourse(), weekRanges: '1,3,5,7,9,11,13,15' }));
  assert.equal(courseIdentityKey({ ...baseCourse(), weekRanges: '第1-4周,第6-8周' }),
    courseIdentityKey({ ...baseCourse(), weekRanges: '1-2,3-4,6-8' }));
});

test('合并自定义课程：编辑过的教务课被替换，不会出现原课+副本', () => {
  const school = baseCourse();
  const edited = { ...school, teacher: '王老师', isCustom: true, originKey: courseIdentityKey(school) };
  const merged = mergeCustomCourses([school, { ...school, courseName: '大学物理', teacher: '陈老师' }], [edited]);
  assert.equal(merged.length, 2, '被编辑的教务课只保留自定义版本');
  assert.equal(merged.some((item) => item.teacher === '张老师'), false, '原教务课必须被替换掉');
  assert.equal(merged.filter((item) => item.courseName === '高等数学').length, 1);
  assert.equal(merged.some((item) => item.courseName === '大学物理'), true);
});

test('合并自定义课程：同源重复只保留一条，完全相同的重复记录不重复展示', () => {
  const school = baseCourse();
  const edited = { ...school, teacher: '王老师', isCustom: true, originKey: courseIdentityKey(school) };
  const again = { ...school, teacher: '李老师', isCustom: true, originKey: courseIdentityKey(school) };
  const merged = mergeCustomCourses([school], [edited, again]);
  assert.equal(merged.length, 1, '同一来源的多条自定义记录只保留第一条');
  assert.equal(merged[0].teacher, '王老师');

  const custom = { ...baseCourse(), courseName: '线代', isCustom: true };
  const mergedSame = mergeCustomCourses([custom], [custom]);
  assert.equal(mergedSame.length, 1, '自定义课程与教务记录相同时不要出现两份');
});

test('isSameCourseRecord 同时按来源与身份匹配', () => {
  const school = baseCourse();
  const edited = { ...school, teacher: '王老师', isCustom: true, originKey: courseIdentityKey(school) };
  assert.equal(isSameCourseRecord(edited, school), true, '编辑副本应能匹配到原课');
  assert.equal(isSameCourseRecord(school, edited), true);
  assert.equal(isSameCourseRecord(school, { ...school, startPeriod: 3 }), false);
  assert.equal(courseOriginKey(edited), courseIdentityKey(school));
  assert.equal(courseOriginKey(school), courseIdentityKey(school));
});
