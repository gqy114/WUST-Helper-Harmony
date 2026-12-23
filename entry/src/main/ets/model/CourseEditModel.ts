/**
 * 手动增删课程的表单模型与校验（对齐 Android EditActivity / CourseBean）。
 */
import {
  CourseData,
  TOTAL_WEEKS,
  courseWeekNumbers,
  weekRangesFromNumbers
} from './CourseModel';

export interface CourseEditDraft {
  courseName: string;
  teacher: string;
  location: string;
  classNo: string;
  dayOfWeek: number;
  startPeriod: number;
  endPeriod: number;
  weeks: number[];
}

export interface CourseEditPlan {
  course: CourseData | null;
  error: string;
}

export const PERIOD_COUNT: number = 12;

export function normalizeCourseWeeks(weeks: number[]): number[] {
  const result: number[] = [];
  for (let i = 0; i < weeks.length; i++) {
    const week: number = Math.floor(weeks[i]);
    if (week >= 1 && week <= TOTAL_WEEKS && result.indexOf(week) < 0) result.push(week);
  }
  result.sort((left: number, right: number) => left - right);
  return result;
}

/** 课表展示用的周次摘要："1-4,6-8周"；未选时为 "未选择"。 */
export function courseWeeksLabel(weeks: number[]): string {
  const ranges: string = weekRangesFromNumbers(normalizeCourseWeeks(weeks));
  return ranges.length > 0 ? `${ranges}周` : '未选择';
}

export function draftFromCourse(course: CourseData): CourseEditDraft {
  return {
    courseName: course.courseName || '',
    teacher: course.teacher || '',
    location: course.location || '',
    classNo: course.classNo || '',
    dayOfWeek: course.dayOfWeek,
    startPeriod: course.startPeriod,
    endPeriod: course.endPeriod,
    weeks: courseWeekNumbers(course.weekRanges || '')
  };
}

/**
 * 校验并生成课程对象。
 * - 课程名称、周次、星期 1–7、节次 1–12（结束不早于开始）为必填；
 * - 新增/编辑后的课程都标记 isCustom=true，教务处课表刷新时会被保留；
 * - 编辑时保留原颜色、物理实验标记与日期。
 */
export function buildCourseFromDraft(draft: CourseEditDraft, original: CourseData | null, color: string): CourseEditPlan {
  const name: string = draft.courseName.trim();
  if (name.length === 0) return { course: null, error: '请输入课程名称' };
  const day: number = Math.floor(draft.dayOfWeek);
  if (day < 1 || day > 7) return { course: null, error: '请选择星期' };
  const start: number = Math.floor(draft.startPeriod);
  const end: number = Math.floor(draft.endPeriod);
  if (start < 1 || end > PERIOD_COUNT || end < start) return { course: null, error: '请选择正确的节次' };
  const weeks: number[] = normalizeCourseWeeks(draft.weeks);
  if (weeks.length === 0) return { course: null, error: '请选择上课周次' };
  const course: CourseData = {
    courseName: name,
    teacher: draft.teacher.trim(),
    location: draft.location.trim(),
    classNo: draft.classNo.trim(),
    dayOfWeek: day,
    startPeriod: start,
    endPeriod: end,
    weekRanges: weekRangesFromNumbers(weeks),
    color: original && original.color ? original.color : color,
    isCustom: true
  };
  if (original && original.isPhysicalExperiment) course.isPhysicalExperiment = true;
  if (original && original.physicalDate) course.physicalDate = original.physicalDate;
  return { course, error: '' };
}

/** 判断两条记录是否是同一门课（用于编辑/删除时在存储中找到原记录，忽略颜色等展示字段）。 */
export function sameCourseContent(left: CourseData, right: CourseData, compareCustom: boolean = true): boolean {
  return left.courseName === right.courseName &&
    left.teacher === right.teacher &&
    left.location === right.location &&
    (left.classNo || '') === (right.classNo || '') &&
    left.dayOfWeek === right.dayOfWeek &&
    left.startPeriod === right.startPeriod &&
    left.endPeriod === right.endPeriod &&
    left.weekRanges === right.weekRanges &&
    (!compareCustom || (left.isCustom === true) === (right.isCustom === true));
}
