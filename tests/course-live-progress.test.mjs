import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { stripTypeScriptTypes } from 'node:module';
import { test } from 'node:test';
import { createContext, SourceTextModule, SyntheticModule } from 'node:vm';

async function loadPolicy() {
  const source = await readFile(new URL('../entry/src/main/ets/service/CourseLiveProgress.ts', import.meta.url), 'utf8');
  const context = createContext({});
  const model = new SyntheticModule(['getTimeSlotsByCampus', 'isCourseInWeek', 'TOTAL_WEEKS'], function () {
    this.setExport('getTimeSlotsByCampus', () => [{ start: '08:20', end: '10:00', startPeriod: 1, endPeriod: 2 }]);
    this.setExport('isCourseInWeek', () => true);
    this.setExport('TOTAL_WEEKS', 25);
  }, { context });
  const module = new SourceTextModule(stripTypeScriptTypes(source, { mode: 'transform' }), { context });
  await module.link(name => { assert.equal(name, '../model/CourseModel'); return model; });
  await module.evaluate();
  return module.namespace.findCourseLiveProgress;
}

test('实时课程进度优先返回正在上的课程并显示下课倒计时', async () => {
  const find = await loadPolicy();
  const course = { courseName: '高等数学', teacher: '张老师', location: '教一楼', dayOfWeek: 1,
    startPeriod: 1, endPeriod: 2, weekRanges: '1-16' };
  const result = find([course], '2026-09-07', '黄家湖校区', 10, true, new Date(2026, 8, 7, 9, 0));
  assert.equal(result.title, '高等数学');
  assert.equal(result.detail, '08:20–10:00 · 教一楼 · 张老师');
  assert.match(result.status, /60 分钟后下课/);
});

test('实时课程进度在提前提醒窗口内返回下一门课', async () => {
  const find = await loadPolicy();
  const course = { courseName: '大学英语', teacher: '李老师', location: '外语楼', dayOfWeek: 1,
    startPeriod: 1, endPeriod: 2, weekRanges: '1-16' };
  const result = find([course], '2026-09-07', '黄家湖校区', 10, false, new Date(2026, 8, 7, 8, 12));
  assert.equal(result.title, '大学英语');
  assert.match(result.status, /8 分钟后上课/);
});
