import type { CourseData } from '../model/CourseModel';
import { getTimeSlotsByCampus, isCourseInWeek, TOTAL_WEEKS } from '../model/CourseModel';

export interface CourseLiveProgress {
  course: CourseData;
  startsAt: number;
  endsAt: number;
  displayEndsAt: number;
  title: string;
  detail: string;
  status: string;
}

function clockTime(day: Date, value: string): number {
  const parts = value.split(':');
  return new Date(day.getFullYear(), day.getMonth(), day.getDate(), Number(parts[0]), Number(parts[1])).getTime();
}

function statusText(now: number, start: number, end: number): string {
  const active = now >= start;
  const target = active ? end : start;
  const minutes = Math.max(1, Math.ceil((target - now) / 60000));
  const date = new Date(target);
  return `${minutes} 分钟后${active ? '下课' : '上课'}（${String(date.getHours()).padStart(2, '0')}:${String(date.getMinutes()).padStart(2, '0')}）`;
}

/** 找出当前课程或提前提醒窗口内的下一门课。结果只用于实时通知，不修改课表数据。 */
export function findCourseLiveProgress(courses: CourseData[], startDate: string, campus: string,
  lead: number, continuous: boolean, now: Date): CourseLiveProgress | undefined {
  const first = Date.parse(startDate.slice(0, 10) + 'T00:00:00Z');
  if (!Number.isFinite(first) || !Array.isArray(courses) || courses.length === 0) return undefined;
  const day = new Date(now.getFullYear(), now.getMonth(), now.getDate());
  const pureDay = Date.UTC(day.getFullYear(), day.getMonth(), day.getDate());
  const week = Math.floor((pureDay - first) / (7 * 86400000)) + 1;
  if (week < 1 || week > TOTAL_WEEKS) return undefined;
  const weekday = day.getDay() || 7;
  const slots = getTimeSlotsByCampus(campus);
  const candidates: CourseLiveProgress[] = [];
  for (const course of courses) {
    const physical = course.physicalDate?.slice(0, 10);
    if (course.isPhysicalExperiment && physical) {
      if (physical !== new Date(pureDay).toISOString().slice(0, 10)) continue;
    } else if (course.dayOfWeek !== weekday || !isCourseInWeek(course, week)) {
      continue;
    }
    const startSlot = slots.find(slot => course.startPeriod >= slot.startPeriod && course.startPeriod <= slot.endPeriod);
    const endSlot = slots.find(slot => course.endPeriod >= slot.startPeriod && course.endPeriod <= slot.endPeriod);
    if (!startSlot || !endSlot || course.startPeriod > course.endPeriod) continue;
    const startsAt = clockTime(day, startSlot.start);
    const endsAt = clockTime(day, endSlot.end);
    const displayEndsAt = continuous ? endsAt : Math.min(endsAt, startsAt + 5 * 60000);
    const current = now.getTime();
    if (current >= displayEndsAt || current < startsAt - lead * 60000) continue;
    const detail = [startSlot.start + '–' + endSlot.end, course.location, course.teacher].filter(Boolean).join(' · ');
    // displayEndsAt 只决定“什么时候停止展示通知”，状态文案必须用真实下课时间，
    // 否则关闭「上课期间持续显示」后会把下课时间说成上课后第 5 分钟。
    candidates.push({ course, startsAt, endsAt, displayEndsAt, title: course.courseName || '未命名课程', detail,
      status: statusText(current, startsAt, endsAt) });
  }
  candidates.sort((left: CourseLiveProgress, right: CourseLiveProgress) => left.startsAt - right.startsAt);
  const current = now.getTime();
  return candidates.find(item => current >= item.startsAt && current < item.displayEndsAt) || candidates[0];
}
