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
  const live = await compile('service/CourseLiveProgress.ts');
  await live.link(path => { assert.equal(path, '../model/CourseModel'); return model; });
  await live.evaluate();
  const service = await compile('service/CourseReminderService.ets');
  const imports = {
    '@kit.BackgroundTasksKit': 'reminderAgentManager',
    '@kit.NotificationKit': 'notificationManager',
    '@kit.AbilityKit': ['common', 'wantAgent'],
    '../store/AppStorage': 'AppStorage'
  };
  await service.link(path => {
    if (path === '../model/CourseModel') return model;
    if (path === './CourseLiveProgress') return live;
    const name = imports[path];
    const names = Array.isArray(name) ? name : [name];
    return new SyntheticModule(names, function () { names.forEach(item => this.setExport(item, {})); }, { context });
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
