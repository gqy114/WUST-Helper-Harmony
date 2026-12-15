import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { stripTypeScriptTypes } from 'node:module';
import { test } from 'node:test';
import { createContext, SourceTextModule, SyntheticModule } from 'node:vm';

const read = path => readFile(new URL('../entry/src/main/ets/' + path, import.meta.url), 'utf8');
const model = await import('data:text/javascript;base64,' +
  Buffer.from(stripTypeScriptTypes(await read('model/TeachingEvaluation.ts'))).toString('base64'));

async function harness(initialBatches = ['a'], end = '2099-12-31') {
  let epoch = 10;
  let sid = 'first';
  let enabled = true;
  let permissionGrants = false;
  let requests = 0;
  let graduate = false;
  const settings = new Map();
  const batches = [...initialBatches];
  const courses = new Map(batches.map(batch => [batch, [{ submitted: false }]]));
  const messages = [];
  const cancelled = [];
  const calls = [];
  const storage = {
    getSessionEpoch: () => epoch, isSessionCurrent: value => value === epoch,
    getStudentId: async () => sid, getIsLogin: async () => true,
    getIsGraduate: async () => graduate, getToken: async () => 'fixture-token',
    getSettingString: async (key, fallback) => settings.get(key) ?? fallback,
    getSettingBool: async (key, fallback) => settings.get(key) ?? fallback,
    setSettingString: async (key, value) => { settings.set(key, value); },
    setSettingBool: async (key, value) => { settings.set(key, value); },
  };
  const deps = {
    '@kit.AbilityKit': { common: {}, wantAgent: {
      getWantAgent: async info => info,
      OperationType: { START_ABILITY: 0 }, WantAgentFlags: { UPDATE_PRESENT_FLAG: 0 },
    } },
    '@kit.NotificationKit': { notificationManager: {
      publish: async notice => { messages.push(notice); },
      cancel: async id => { cancelled.push(id); },
      isNotificationEnabled: async () => enabled,
      requestEnableNotification: async () => { requests++; enabled = permissionGrants; },
      SlotType: { SERVICE_INFORMATION: 0 }, ContentType: { NOTIFICATION_CONTENT_BASIC_TEXT: 0 },
    } },
    '../net/CampusHomeApi': { CampusHomeApi: { async evaluation(path, body, silent) {
      calls.push([path, silent]);
      if (path === 'batches') return batches.map(query => (end ? { query, end } : { query }));
      const result = courses.get(body.batchQuery);
      if (!result) throw new Error('offline');
      return result;
    } } },
    '../model/TeachingEvaluation': model,
    '../store/AppStorage': { AppStorage: { getInstance: () => storage } },
  };
  const context = createContext({});
  const mod = new SourceTextModule(stripTypeScriptTypes(await read('service/TeachingEvaluationReminder.ets'),
    { mode: 'transform' }), { context });
  await mod.link(name => {
    const dependency = deps[name];
    assert.ok(dependency, name);
    return new SyntheticModule(Object.keys(dependency), function () {
      for (const [key, value] of Object.entries(dependency)) this.setExport(key, value);
    }, { context });
  });
  await mod.evaluate();
  const reminder = mod.namespace.TeachingEvaluationReminder;
  reminder.setForeground(true);
  const host = { abilityInfo: { name: 'EntryAbility', bundleName: 'wust.linghang.wusthelper' } };
  return {
    batches, courses, calls, messages, cancelled, settings,
    check: () => reminder.check(host, true),
    switchAccount: () => { epoch++; sid = 'second'; },
    setGraduate: () => { graduate = true; },
    deny: () => { enabled = false; },
    enable: () => { enabled = true; },
    requests: () => requests,
  };
}

test('按北京时间判断开放期，已填写但未提交的课程仍待评', () => {
  const batch = { start: '2026-12-14 00:00', end: '2026-12-25' };
  assert.equal(model.isEvaluationBatchOpen(batch, Date.parse('2026-12-13T15:59:59Z')), false);
  assert.equal(model.isEvaluationBatchOpen(batch, Date.parse('2026-12-13T16:00:00Z')), true);
  assert.equal(model.isEvaluationBatchOpen(batch, Date.parse('2026-12-25T16:00:00Z')), false);
  assert.equal(model.pendingEvaluationCount([{ evaluated: true, submitted: false }, { submitted: true }]), 1);
  assert.equal(model.hasEvaluationDeadline({ end: '2026-12-25 23:59' }), true);
  assert.equal(model.hasEvaluationDeadline({ end: '2026-12-25' }), true);
  assert.equal(model.hasEvaluationDeadline({ end: '' }), false);
  assert.equal(model.hasEvaluationDeadline({ start: '2026-12-01' }), false);
});

test('没有截止日期的批次不请求课程、不提醒', async () => {
  const h = await harness(['a'], '');
  await h.check();
  assert.equal(h.messages.length, 0);
  assert.ok(h.calls.every(([path]) => path === 'batches'), '无截止日期的批次不应继续请求课程');
});

test('批次交完或关闭后从去重记录移除，再次出现待评课程会重新提醒', async () => {
  const h = await harness(['a']);
  await h.check();
  assert.equal(h.messages.length, 1);
  h.courses.set('a', [{ submitted: true }]);
  await h.check();
  assert.deepEqual(h.settings.get('teachingEvaluationNotified:first'), '[]');
  // 同一批次新增待评课程（剩余课程再次出现）应重新提醒一次。
  h.courses.set('a', [{ submitted: false }]);
  await h.check();
  assert.equal(h.messages.length, 2);
  // 仍待评时再次检查不重复提醒。
  await h.check();
  assert.equal(h.messages.length, 2);
});

test('课程拉取失败时保留已提醒记录，恢复后不重复提醒', async () => {
  const h = await harness(['a']);
  await h.check();
  assert.equal(h.messages.length, 1);
  h.courses.delete('a');
  await h.check();
  assert.equal(h.settings.get('teachingEvaluationNotified:first'), '["a"]', '拉取失败不应清掉去重记录');
  h.courses.set('a', [{ submitted: false }]);
  await h.check();
  assert.equal(h.messages.length, 1, '恢复后同一批次仍待评不应重复提醒');
});

test('页面：批次显示开放状态，已填写未提交文案统一', async () => {
  const page = await readFile(new URL('../entry/src/main/ets/pages/campus/TeachingEvaluationPage.ets', import.meta.url), 'utf8');
  assert.match(page, /isEvaluationBatchOpen\(batch\) \? '进行中' : '非开放期'/, '批次卡缺少状态标签');
  assert.match(page, /course\.evaluated \? '已填写未提交'/, '已填写未提交文案缺失');
});

test('新批次发一次通知并直达学生评价，部分失败时保留提醒，全部交完后撤销', async () => {
  const h = await harness();
  await h.check();
  await h.check();
  assert.equal(h.messages.length, 1);
  assert.equal(h.messages[0].wantAgent.wants[0].parameters.widgetRoute, 'pages/campus/TeachingEvaluationPage');
  h.batches.push('b');
  h.courses.set('a', [{ submitted: true }]);
  await h.check();
  assert.equal(h.cancelled.length, 0);
  h.courses.set('b', [{ submitted: false }]);
  await h.check();
  assert.equal(h.messages.length, 2);
  h.courses.set('b', [{ submitted: true }]);
  await h.check();
  assert.deepEqual(h.cancelled, [h.messages[1].id]);
  assert.ok(h.calls.every(([, silent]) => silent));
});

test('权限被拒绝时只申请一次，授权后仍能通知此前未提醒的批次', async () => {
  const h = await harness();
  h.deny();
  await h.check();
  await h.check();
  assert.equal(h.requests(), 1);
  assert.equal(h.messages.length, 0);
  h.enable();
  await h.check();
  assert.equal(h.messages.length, 1);
});

test('切号期间迟到的旧结果不提醒，新账号独立去重，研究生跳过请求', async () => {
  const h = await harness();
  const oldCourses = Promise.withResolvers();
  h.courses.set('a', oldCourses.promise);
  const checking = h.check();
  while (h.calls.length < 2) await new Promise(resolve => setImmediate(resolve));
  h.switchAccount();
  oldCourses.resolve([{ submitted: false }]);
  await checking;
  assert.equal(h.messages.length, 0);
  await h.check();
  assert.equal(h.messages.length, 1);
  assert.equal(h.settings.has('teachingEvaluationNotified:first'), false);
  h.setGraduate();
  const requests = h.calls.length;
  await h.check();
  assert.equal(h.calls.length, requests);
});
