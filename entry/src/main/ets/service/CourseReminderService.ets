import { reminderAgentManager } from '@kit.BackgroundTasksKit';
import { notificationManager } from '@kit.NotificationKit';
import { AppStorage } from '../store/AppStorage';
import type { CourseData } from '../model/CourseModel';
import { getTimeSlotsByCampus, isCourseInWeek, TOTAL_WEEKS } from '../model/CourseModel';

export const COURSE_LEAD_TIMES: number[] = [10, 15, 20, 30];
const REMINDER_BASE: number = 810000;
const REMINDER_LIMIT: number = 20;
const SCHEDULE_KEY: string = 'courseReminderSchedule';
const DAY_MS: number = 86400000;

interface CourseReminder {
  title: string;
  detail: string;
  fire: number;
  end: number;
}
interface PublishedReminder {
  key: string;
  notificationId: number;
}

function clockTime(day: Date, value: string): number {
  const parts = value.split(':');
  return new Date(day.getFullYear(), day.getMonth(), day.getDate(), Number(parts[0]), Number(parts[1])).getTime();
}

export function planCourseReminders(courses: CourseData[], startDate: string, campus: string,
  lead: number, continuous: boolean, now: Date): CourseReminder[] {
  const first = Date.parse(startDate.slice(0, 10) + 'T00:00:00Z');
  if (!Number.isFinite(first)) return [];
  const slots = getTimeSlotsByCampus(campus);
  const today = now.getTime();
  const results: CourseReminder[] = [];
  for (let offset = 0; offset < 7; offset++) {
    const day = new Date(now.getFullYear(), now.getMonth(), now.getDate() + offset);
    const pureDay = Date.UTC(day.getFullYear(), day.getMonth(), day.getDate());
    const week = Math.floor((pureDay - first) / (7 * DAY_MS)) + 1;
    const weekday = day.getDay() || 7;
    for (const course of courses) {
      const physical = course.physicalDate?.slice(0, 10);
      if (course.isPhysicalExperiment && physical) {
        if (physical !== new Date(pureDay).toISOString().slice(0, 10)) continue;
      } else if (course.dayOfWeek !== weekday || week < 1 || week > TOTAL_WEEKS || !isCourseInWeek(course, week)) {
        continue;
      }
      const start = slots.find(slot => course.startPeriod >= slot.startPeriod && course.startPeriod <= slot.endPeriod);
      const end = slots.find(slot => course.endPeriod >= slot.startPeriod && course.endPeriod <= slot.endPeriod);
      if (!start || !end || course.startPeriod > course.endPeriod) continue;
      const startsAt = clockTime(day, start.start);
      const endsAt = clockTime(day, end.end);
      const displayEnd = continuous ? endsAt : Math.min(endsAt, startsAt + 5 * 60000);
      if (displayEnd <= today + 3000) continue;
      const detail = [start.start + '–' + end.end, course.location, course.teacher].filter(Boolean).join(' · ');
      results.push({ title: course.courseName, detail, fire: startsAt - lead * 60000, end: displayEnd });
    }
  }
  results.sort((a: CourseReminder, b: CourseReminder) => a.fire - b.fire);
  return results.slice(0, REMINDER_LIMIT);
}

export class CourseReminderService {
  private static chain: Promise<number> = Promise.resolve(0);

  static refresh(): Promise<number> {
    const run = CourseReminderService.chain.catch(() => 0).then(() => CourseReminderService.reconcile());
    CourseReminderService.chain = run;
    return run;
  }

  static refreshInBackground(): void {
    CourseReminderService.refresh().catch(() => console.warn('CourseReminder', 'system reminder refresh failed'));
  }

  private static async reconcile(): Promise<number> {
    const storage = AppStorage.getInstance();
    const epoch = storage.getSessionEpoch();
    const dataEpoch = storage.getCourseDataEpoch();
    const raw = await storage.getSettingString(SCHEDULE_KEY, '');
    const enabled = await storage.getSettingBool('courseReminderEnabled', false);
    if (!enabled && !raw) return 0;
    const sid = await storage.getStudentId();
    const permitted = enabled && await storage.getIsLogin() && await notificationManager.isNotificationEnabled();
    const lead = await storage.getSettingNumber('courseReminderLead', 10);
    const continuous = await storage.getSettingBool('courseReminderContinuous', true);
    const schedule = permitted ? await storage.getWidgetSchedule('', true) : undefined;
    const planned = schedule ? planCourseReminders(schedule.courses, schedule.termStart,
      await storage.getSettingString('courseCampus', '黄家湖校区'), COURSE_LEAD_TIMES.includes(lead) ? lead : 10,
      continuous, new Date()) : [];
    if (!storage.isSessionCurrent(epoch) || storage.getCourseDataEpoch() !== dataEpoch) return 0;
    const keys = planned.map((item: CourseReminder) => JSON.stringify([sid, item.title, item.detail, item.fire, item.end]));
    let previous: PublishedReminder[] = [];
    if (raw) {
      try {
        const parsed = JSON.parse(raw) as Array<PublishedReminder>;
        if (Array.isArray(parsed)) {
          previous = parsed.filter((item: PublishedReminder) =>
            !!item && typeof item.key === 'string' && Number.isInteger(item.notificationId) &&
            CourseReminderService.owned(item.notificationId));
        }
      } catch {
        // 旧版本或异常中断可能留下损坏的计划。按空计划自愈，避免阻塞后续提醒刷新。
        previous = [];
      }
    }
    const valid = await reminderAgentManager.getAllValidReminders();
    const matches = valid.filter((item: reminderAgentManager.ReminderInfo) =>
      CourseReminderService.owned(item.reminderReq.notificationId ?? 0));
    const next: PublishedReminder[] = [];
    for (const old of previous) {
      if (keys.includes(old.key)) {
        next.push(old);
      } else if (CourseReminderService.owned(old.notificationId)) {
        await notificationManager.cancel(old.notificationId).catch(() => {});
      }
    }
    for (const item of matches) {
      if (!next.some(old => old.notificationId === item.reminderReq.notificationId)) {
        await reminderAgentManager.cancelReminder(item.reminderId);
      }
    }
    let lastError: Error | undefined;
    for (let i = 0; i < planned.length; i++) {
      if (!storage.isSessionCurrent(epoch) || storage.getCourseDataEpoch() !== dataEpoch) break;
      const item = planned[i];
      const old = next.find(known => known.key === keys[i]);
      if (old && (item.fire <= Date.now() || matches.some(match =>
        match.reminderReq.notificationId === old.notificationId))) continue;
      const slot = old ? old.notificationId : CourseReminderService.nextId(next);
      if (slot < 0) continue;
      const fire = new Date(Math.max(item.fire, Date.now() + 3000));
      const request: reminderAgentManager.ReminderRequestCalendar = {
        reminderType: reminderAgentManager.ReminderType.REMINDER_TYPE_CALENDAR,
        dateTime: { year: fire.getFullYear(), month: fire.getMonth() + 1, day: fire.getDate(),
          hour: fire.getHours(), minute: fire.getMinutes(), second: fire.getSeconds() },
        title: item.title, content: item.detail, notificationId: slot, ringDuration: 1,
        tapDismissed: !continuous, autoDeletedTime: item.end, slotType: notificationManager.SlotType.SERVICE_INFORMATION
      };
      try {
        await reminderAgentManager.publishReminder(request);
        if (!old) next.push({ key: keys[i], notificationId: slot });
      } catch (error) { lastError = error as Error; }
    }
    // 发布提醒是异步的，期间可能已经切换账号或学期。此时不能把旧账号的
    // next 计划写回共享设置，否则下一次刷新会继续恢复旧提醒。
    if (!storage.isSessionCurrent(epoch) || storage.getCourseDataEpoch() !== dataEpoch) return 0;
    await storage.setSettingString(SCHEDULE_KEY, next.length ? JSON.stringify(next) : '');
    if (lastError) throw lastError;
    return next.length;
  }

  private static owned(id: number): boolean { return id >= REMINDER_BASE && id < REMINDER_BASE + REMINDER_LIMIT; }

  private static nextId(used: PublishedReminder[]): number {
    for (let id = REMINDER_BASE; id < REMINDER_BASE + REMINDER_LIMIT; id++) {
      if (!used.some(item => item.notificationId === id)) return id;
    }
    return -1;
  }
}
