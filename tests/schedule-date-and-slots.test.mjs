// 课表日历：开学日按当前账号/档案读取，作息时间按校区，结束时间按 endPeriod。
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { stripTypeScriptTypes } from 'node:module';
import { runInNewContext } from 'node:vm';
import { TIME_SLOTS, getTimeSlotsByCampus } from '../entry/src/main/ets/model/CourseModel.ts';

const source = (path) => readFile(new URL(`../entry/src/main/ets/${path}`, import.meta.url), 'utf8');

function between(page, startMarker, endMarker) {
  const start = page.indexOf(startMarker);
  const end = page.indexOf(endMarker, start);
  assert.ok(start >= 0 && end > start, `缺少 ${startMarker}`);
  return page.slice(start, end).trim();
}

function isTermStartForSemester(value, semester) {
  const date = /^(\d{4})-(\d{2})-(\d{2})$/.exec(value);
  const term = /^(\d{4})-(\d{4})-([12])$/.exec(semester);
  if (!date || !term) return false;
  const year = Number(date[1]);
  const month = Number(date[2]);
  const day = Number(date[3]);
  const parsed = new Date(year, month - 1, day);
  if (parsed.getFullYear() !== year || parsed.getMonth() !== month - 1 || parsed.getDate() !== day) return false;
  return term[3] === '1' ? date[1] === term[1] && month >= 7 : date[1] === term[2] && month <= 6;
}

async function loadEnsureTermStart(options) {
  const page = await source('pages/course/PhysicalExperimentPage.ets');
  const method = between(page, '  private async ensureTermStart(', '  private toCourse(');
  const calls = [];
  const storage = {
    getStudentId: async () => 'A',
    getSemester: async () => options.semester || '2026-2027-1',
    async getAccountTermStartDate(sid, semester) {
      calls.push(['account', sid, semester]);
      return options.account || '';
    },
    async getTermStartDate() {
      calls.push(['legacy']);
      return options.legacy || '';
    },
    getToken: async () => 'token',
    async setAccountTermStartDate(sid, semester, value) {
      calls.push(['save-account', sid, semester, value]);
    },
    async setTermStartDate() { calls.push(['save-legacy']); },
  };
  const api = { calls: 0 };
  const code = stripTypeScriptTypes(`class P { ${method} }; P;`, { mode: 'transform' });
  const context = {
    console,
    PreferenceStorage: { isTermStartForSemester },
    CourseStore: { getInstance: () => ({ semester: options.storeSemester || '2026-2027-1' }) },
    CourseApi: {
      async getTermStartDate() {
        api.calls++;
        return options.api ? { data: options.api } : { data: null };
      },
    },
  };
  const P = runInNewContext(code, context);
  const pageInstance = new P();
  pageInstance.localTermStart = async () => options.local || '';
  const result = await pageInstance.ensureTermStart(storage);
  return { result, calls, apiCalls: api.calls };
}

test('物理实验优先使用当前账号+学期的开学日，不再直接信任全局旧值', async () => {
  const { result, calls, apiCalls } = await loadEnsureTermStart({ account: '2026-09-07', legacy: '2026-09-01' });
  assert.equal(result, '2026-09-07');
  assert.deepEqual(calls, [['account', 'A', '2026-2027-1']]);
  assert.equal(apiCalls, 0);
});

test('合法的旧全局开学日只迁移给当前账号，并对齐新学期', async () => {
  const { result, calls, apiCalls } = await loadEnsureTermStart({ legacy: '2026-09-01' });
  assert.equal(result, '2026-09-01');
  assert.ok(calls.some(call => call[0] === 'legacy'));
  assert.deepEqual(calls.at(-1), ['save-account', 'A', '2026-2027-1', '2026-09-01']);
  assert.equal(apiCalls, 0);
});

test('旧全局开学日属于别的学期时不使用，改用当前学期接口并按账号保存', async () => {
  const { result, calls, apiCalls } = await loadEnsureTermStart({
    legacy: '2026-02-17', api: { year: 2026, month: 9, day: 7 },
  });
  assert.equal(result, '2026-09-07');
  assert.equal(apiCalls, 1);
  assert.deepEqual(calls.at(-1), ['save-account', 'A', '2026-2027-1', '2026-09-07']);
});

test('接口返回别的学期时不使用，退回当前账号有效开学日', async () => {
  const { result, calls } = await loadEnsureTermStart({
    account: '', legacy: '', api: { year: 2027, month: 2, day: 17 }, local: '2026-09-14',
  });
  assert.equal(result, '2026-09-14');
  assert.deepEqual(calls.at(-1), ['save-account', 'A', '2026-2027-1', '2026-09-14']);
});

test('没有可确认属于该学期的开学日时返回空，不臆造 1 月值', async () => {
  const { result } = await loadEnsureTermStart({ account: '', legacy: '2026-02-17', api: null, local: '2027-01-01' });
  assert.equal(result, '');
});

async function loadCreateEvent() {
  const page = await source('pages/course/ScheduleSetting.ets');
  const methods = between(page, '  private getMondayOfWeek(', '  private isPhysicalExperiment(');
  const code = stripTypeScriptTypes(`class P {
    semesterStart = new Date(2026, 8, 7);
    timingSlots = TIME_SLOTS;
    ${methods}
  }; P;`, { mode: 'transform' });
  const context = { TIME_SLOTS, calendarManager: { EventType: { NORMAL: 1 } } };
  const P = runInNewContext(code, context);
  return new P();
}

test('日历事件结束时间按 endPeriod 取槽，不再只看 startPeriod', async () => {
  const pageInstance = await loadCreateEvent();
  pageInstance.timingSlots = getTimeSlotsByCampus('黄家湖校区');
  const event = pageInstance.createEvent({
    courseName: '形势与政策', teacher: '老师', location: '一区', dayOfWeek: 1,
    startPeriod: 9, endPeriod: 11, weekRanges: '1-16',
  }, 1);
  const start = new Date(event.startTime);
  const end = new Date(event.endTime);
  assert.deepEqual([start.getHours(), start.getMinutes()], [18, 40]);
  assert.deepEqual([end.getHours(), end.getMinutes()], [22, 10], '第 9-11 节应到 22:10，而不是 20:20');
});

test('日历导入的作息时间按已保存校区读取（青山校区早 20 分钟）', async () => {
  const page = await source('pages/course/ScheduleSetting.ets');
  assert.match(page, /getSettingString\('courseCampus', '黄家湖校区'\)/, '未读取保存的校区');
  assert.match(page, /getTimeSlotsByCampus\(campus\)/, '未按校区选择作息时间');
  const pageInstance = await loadCreateEvent();
  pageInstance.timingSlots = getTimeSlotsByCampus('青山校区');
  const event = pageInstance.createEvent({
    courseName: '高数', teacher: '老师', location: '青山', dayOfWeek: 1,
    startPeriod: 1, endPeriod: 2, weekRanges: '1-16',
  }, 1);
  const start = new Date(event.startTime);
  const end = new Date(event.endTime);
  assert.deepEqual([start.getHours(), start.getMinutes()], [8, 0], '青山校区第 1 节应 08:00 开始');
  assert.deepEqual([end.getHours(), end.getMinutes()], [9, 40]);
});

test('日历导入的开学日读取账号/共享档案并校验当前学期', async () => {
  const page = await source('pages/course/ScheduleSetting.ets');
  assert.match(page, /await this\.resolveSemesterStart\(this\.semester\)/, 'loadSettings 未等待解析开学日');
  assert.match(page, /getAccountTermStartDate\(sid, semester\)/, '未读取当前账号的开学日');
  assert.match(page, /getSharedArchiveTermStartDate\(archiveId\)/, '共享档案未读取档案自己的开学日');
  assert.match(page, /PreferencesStorage\.isTermStartForSemester\(legacy, semester\)/, '未校验旧全局开学日属于当前学期');
  assert.match(page, /defaultSemesterStart\(semester\)/, '解析失败缺少默认回退');
});
