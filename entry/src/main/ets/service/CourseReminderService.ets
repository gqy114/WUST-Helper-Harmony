import { reminderAgentManager } from '@kit.BackgroundTasksKit';
import { notificationManager } from '@kit.NotificationKit';
import { common, wantAgent } from '@kit.AbilityKit';
import { AppStorage } from '../store/AppStorage';
import type { CourseData } from '../model/CourseModel';
import { getTimeSlotsByCampus, isCourseInWeek, TOTAL_WEEKS } from '../model/CourseModel';
import { findCourseLiveProgress } from './CourseLiveProgress';

export const COURSE_LEAD_TIMES: number[] = [10, 15, 20, 30];
const REMINDER_BASE: number = 810000;
const REMINDER_LIMIT: number = 20;
const SCHEDULE_KEY: string = 'courseReminderSchedule';
const DAY_MS: number = 86400000;
const LIVE_NOTIFICATION_ID: number = 810021;
const LIVE_REFRESH_MS: number = 60000;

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
  private static foreground: boolean = false;
  private static liveTimer?: number;
  private static liveContext?: common.UIAbilityContext;

  static setForeground(value: boolean, context?: common.UIAbilityContext): void {
    CourseReminderService.foreground = value;
    if (context) CourseReminderService.liveContext = context;
    if (value) {
      if (CourseReminderService.liveTimer === undefined) {
        CourseReminderService.liveTimer = setInterval(() => {
          CourseReminderService.refreshLiveProgress().catch(() => {});
        }, LIVE_REFRESH_MS);
      }
      CourseReminderService.refreshLiveProgress().catch(() => {});
    } else if (CourseReminderService.liveTimer !== undefined) {
      clearInterval(CourseReminderService.liveTimer);
      CourseReminderService.liveTimer = undefined;
    }
  }

  static refresh(): Promise<number> {
    const run = CourseReminderService.chain.catch(() => 0).then(async () => {
      const count = await CourseReminderService.reconcile();
      if (CourseReminderService.foreground) await CourseReminderService.refreshLiveProgress();
      else await CourseReminderService.cancelLiveProgress();
      return count;
    });
    CourseReminderService.chain = run;
    return run;
  }

  static refreshInBackground(): void {
    CourseReminderService.refresh().catch(() => console.warn('CourseReminder', 'system reminder refresh failed'));
  }

  /** 更新当前课程通知。前台每分钟刷新，退后台保留最后状态，回前台后立即校准。 */
  static async refreshLiveProgress(): Promise<boolean> {
    if (!CourseReminderService.foreground || !CourseReminderService.liveContext) return false;
    const storage = AppStorage.getInstance();
    const epoch = storage.getSessionEpoch();
    try {
      const enabled = await storage.getSettingBool('courseReminderEnabled', false);
      const loggedIn = await storage.getIsLogin();
      if (!enabled || !loggedIn || !await notificationManager.isNotificationEnabled()) {
        await CourseReminderService.cancelLiveProgress();
        return false;
      }
      const schedule = await storage.getWidgetSchedule('', true);
      const lead = await storage.getSettingNumber('courseReminderLead', 10);
      const continuous = await storage.getSettingBool('courseReminderContinuous', true);
      const campus = await storage.getSettingString('courseCampus', '黄家湖校区');
      const live = schedule ? findCourseLiveProgress(schedule.courses, schedule.termStart, campus,
        COURSE_LEAD_TIMES.includes(lead) ? lead : 10, continuous, new Date()) : undefined;
      if (!CourseReminderService.isCurrent(epoch)) return false;
      if (!live) {
        await CourseReminderService.cancelLiveProgress();
        return false;
      }
      const agent = await wantAgent.getWantAgent({
        wants: [{ bundleName: CourseReminderService.liveContext.abilityInfo.bundleName,
          abilityName: CourseReminderService.liveContext.abilityInfo.name,
          parameters: { widgetRoute: 'pages/course/CoursePage' } }],
        operationType: wantAgent.OperationType.START_ABILITY,
        requestCode: LIVE_NOTIFICATION_ID,
        wantAgentFlags: [wantAgent.WantAgentFlags.UPDATE_PRESENT_FLAG]
      });
      if (!CourseReminderService.isCurrent(epoch)) return false;
      await notificationManager.publish({
        id: LIVE_NOTIFICATION_ID, wantAgent: agent, tapDismissed: false,
        notificationSlotType: notificationManager.SlotType.SERVICE_INFORMATION,
        content: { notificationContentType: notificationManager.ContentType.NOTIFICATION_CONTENT_BASIC_TEXT,
          normal: { title: live.status, text: `${live.detail} · ${live.title}` } }
      });
      return true;
    } catch (error) {
      console.warn('CourseReminder', `live progress notification failed: ${JSON.stringify(error)}`);
      return false;
    }
  }

  private static async cancelLiveProgress(): Promise<void> {
    await notificationManager.cancel(LIVE_NOTIFICATION_ID).catch(() => {});
  }

  private static isCurrent(epoch: number): boolean {
    return CourseReminderService.foreground && AppStorage.getInstance().isSessionCurrent(epoch);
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
    const previous = raw ? JSON.parse(raw) as PublishedReminder[] : [];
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
