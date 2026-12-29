import { readFile } from 'node:fs/promises';
import { stripTypeScriptTypes } from 'node:module';
import { createContext, SourceTextModule, SyntheticModule } from 'node:vm';
import { test } from 'node:test';
import assert from 'node:assert/strict';

async function loadPlanner() {
  const context = createContext({});
  const root = new URL('../entry/src/main/ets/', import.meta.url);
  const compile = async file => new SourceTextModule(
    stripTypeScriptTypes(await readFile(new URL(file, root), 'utf8'), { mode: 'transform' }), { context });
  const model = await compile('model/CourseModel.ts');
  const service = await compile('service/CourseReminderService.ets');
  const imports = {
    '@kit.BackgroundTasksKit': 'reminderAgentManager',
    '@kit.NotificationKit': 'notificationManager',
    '../store/AppStorage': 'AppStorage'
  };
  await service.link(path => {
    if (path === '../model/CourseModel') return model;
    const name = imports[path];
    return new SyntheticModule([name], function () { this.setExport(name, {}); }, { context });
  });
  await service.evaluate();
  return service.namespace.planCourseReminders;
}

const course = { courseName: '数据结构', teacher: '', location: '教一', dayOfWeek: 1,
  startPeriod: 1, endPeriod: 2, weekRanges: '1' };

test('课程提醒按校区和学期周次排程，关闭持续显示时在开课五分钟后结束', async () => {
  const plan = await loadPlanner();
  const now = new Date(2026, 10, 23, 7, 0);
  const short = plan([course], '2026-11-23', '青山校区', 15, false, now);
  const full = plan([course], '2026-11-23', '黄家湖校区', 30, true, now);
  assert.equal(short.length, 1);
  assert.equal(short[0].fire, new Date(2026, 10, 23, 7, 45).getTime());
  assert.equal(short[0].end, new Date(2026, 10, 23, 8, 5).getTime());
  assert.equal(full[0].fire, new Date(2026, 10, 23, 7, 50).getTime());
  assert.equal(full[0].end, new Date(2026, 10, 23, 10, 0).getTime());
  assert.equal(plan([course], '2026-11-16', '青山校区', 15, false, now).length, 0);
});

test('一次性实验只按实际日期提醒，已结束的提醒不会重新排程', async () => {
  const plan = await loadPlanner();
  const experiment = { ...course, isPhysicalExperiment: true, physicalDate: '2026-11-25', weekRanges: '9' };
  const scheduled = plan([experiment], '2026-11-23', '青山校区', 10, true, new Date(2026, 10, 23));
  assert.equal(scheduled.length, 1);
  assert.equal(scheduled[0].fire, new Date(2026, 10, 25, 7, 50).getTime());
  assert.equal(plan([experiment], '2026-11-23', '青山校区', 10, true, new Date(2026, 10, 25, 10)).length, 0);
});

test('损坏提醒计划可自愈，且发布期间切换账号后不写回旧计划', async () => {
  const fixedNow = new Date(2026, 10, 23, 7, 0, 0);
  const RealDate = Date;
  class FixedDate extends RealDate {
    constructor(...args) {
      super(...(args.length === 0 ? [fixedNow.getTime()] : args));
    }
    static now() { return fixedNow.getTime(); }
  }
  const context = createContext({ console, Date: FixedDate });
  const writes = [];
  let current = true;
  const storage = {
    getSessionEpoch: () => 1,
    getCourseDataEpoch: () => 1,
    getSettingString: async (key, fallback) => key === 'courseReminderSchedule' ? '{broken-json' : fallback,
    getSettingBool: async (key, fallback) => key === 'courseReminderEnabled' ? true : fallback,
    getStudentId: async () => 'student-A',
    getIsLogin: async () => true,
    getIsGraduate: async () => false,
    getSettingNumber: async (_key, fallback) => fallback,
    getWidgetSchedule: async () => ({
      termStart: '2026-11-23',
      courses: [{ courseName: '数据结构', teacher: '', location: '教一', dayOfWeek: 1,
        startPeriod: 1, endPeriod: 2, weekRanges: '1-16' }]
    }),
    isSessionCurrent: () => current,
    setSettingString: async (key, value) => { writes.push([key, value]); },
  };
  const reminders = {
    ReminderType: { REMINDER_TYPE_CALENDAR: 1 },
    getAllValidReminders: async () => [],
    cancelReminder: async () => {},
    publishReminder: async () => { current = false; },
  };
  const notifications = {
    SlotType: { SERVICE_INFORMATION: 1 },
    isNotificationEnabled: async () => true,
    cancel: async () => {},
  };
  const root = new URL('../entry/src/main/ets/', import.meta.url);
  const compile = async file => new SourceTextModule(
    stripTypeScriptTypes(await readFile(new URL(file, root), 'utf8'), { mode: 'transform' }), { context });
  const service = await compile('service/CourseReminderService.ets');
  const model = new SyntheticModule(['getTimeSlotsByCampus', 'isCourseInWeek', 'TOTAL_WEEKS'], function () {
    this.setExport('getTimeSlotsByCampus', () => [{ start: '08:00', end: '09:40', startPeriod: 1, endPeriod: 2 }]);
    this.setExport('isCourseInWeek', () => true);
    this.setExport('TOTAL_WEEKS', 25);
  }, { context });
  const background = new SyntheticModule(['reminderAgentManager'], function () {
    this.setExport('reminderAgentManager', reminders);
  }, { context });
  const notification = new SyntheticModule(['notificationManager'], function () {
    this.setExport('notificationManager', notifications);
  }, { context });
  const appStorage = new SyntheticModule(['AppStorage'], function () {
    this.setExport('AppStorage', { getInstance: () => storage });
  }, { context });
  await service.link((name) => {
    if (name === '@kit.BackgroundTasksKit') return background;
    if (name === '@kit.NotificationKit') return notification;
    if (name === '../store/AppStorage') return appStorage;
    if (name === '../model/CourseModel') return model;
    throw new Error(`Unexpected import: ${name}`);
  });
  await service.evaluate();
  await service.namespace.CourseReminderService.refresh();
  assert.equal(writes.length, 0, '切换账号后的旧提醒不得写回共享计划');
});
