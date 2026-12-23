import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { stripTypeScriptTypes } from 'node:module';
import { createContext, SourceTextModule, SyntheticModule } from 'node:vm';

const source = path => readFile(new URL(`../entry/src/main/ets/${path}`, import.meta.url), 'utf8');
const transform = code => stripTypeScriptTypes(code, { mode: 'transform' });
const ok = data => ({ response: { responseCode: 200 }, data: { code: 200, data } });

async function apiHarness() {
  const mock = { calls: [], response: ok({}) };
  const http = new SyntheticModule(['HttpRequest', 'RequestResult'], function () {
    this.setExport('RequestResult', undefined);
    this.setExport('HttpRequest', {
      request: async (url, method, options) => { mock.calls.push({ url, method, options }); return mock.response; },
      postJsonPinned: async (url, body) => { mock.calls.push({ url, method: 'POST', body, pinned: true }); return mock.response; }
    });
  });
  const mod = new SourceTextModule(transform(await source('net/PasswordRecoveryApi.ets')));
  await mod.link(() => http);
  await mod.evaluate();
  return { api: mod.namespace.PasswordRecoveryApi, mock };
}

test('all stages use one pinned HTTPS backend and the correct payloads', async () => {
  const { api, mock } = await apiHarness();
  mock.response = ok({ recovery_id: 'session', image_base64: 'image' });
  await api.captcha();
  mock.response = ok({ masked_phone: '***' });
  await api.identity('session', '123', '张三', '420000199001010000', 'image-code');
  mock.response = ok({ recovery_id: 'session', image_base64: 'sms-image' });
  await api.smsCaptcha('session');
  mock.response = ok({ cooldown_seconds: 60 });
  await api.sendCode('session', '13800000000', 'sms-code');
  mock.response = ok({ verified: true });
  await api.verify('session', 'sms');
  mock.response = ok({ success: true });
  await api.reset('session', 'new-password');
  assert.deepEqual(mock.calls.map(c => c.url.split('/').at(-1)), ['captcha', 'identityAuth', 'smsCaptcha', 'sendCode', 'verify', 'reset']);
  assert.ok(mock.calls.every(c => c.url.startsWith('https://port.happylandmc.cc:52145/UnderGraduate/Support/passwordRecovery/')));
  assert.ok(mock.calls[0].url.includes('/captcha'));
  assert.ok(mock.calls.slice(1).every(c => c.pinned));
  assert.deepEqual(mock.calls[1].body, {
    recovery_id: 'session', user_id: '123', user_name: '张三',
    id_card: '420000199001010000', captcha_code: 'image-code'
  });
  assert.deepEqual(mock.calls[2].body, { recovery_id: 'session' });
  assert.deepEqual(mock.calls[3].body, { recovery_id: 'session', phone: '13800000000', captcha_code: 'sms-code' });
  assert.deepEqual(mock.calls[5].body, { recovery_id: 'session', new_password: 'new-password' });
});

test('HTTP and business failures and incomplete success responses do not advance the process', async () => {
  const { api, mock } = await apiHarness();
  for (const bad of [
    { response: { responseCode: 503 }, data: { code: 200, data: { recovery_id: 'x', image_base64: 'y' } } },
    { response: { responseCode: 200 }, data: { code: 400, message: 'error', data: {} } },
    { response: { responseCode: 200 }, data: 'html' },
    ok({ recovery_id: '', image_base64: 'y' }),
    ok({ recovery_id: 'x', image_base64: 'a'.repeat(1048577) })
  ]) { mock.response = bad; await assert.rejects(api.captcha()); }
  mock.response = ok({ verified: false });
  await assert.rejects(api.verify('session', 'sms'));
  mock.response = ok({ success: false });
  await assert.rejects(api.reset('session', 'pw'));
});

async function pageHarness(options = {}) {
  const pageSource = await source('pages/login/PasswordRecoveryPage.ets');
  const start = pageSource.indexOf('  private showError(');
  const end = pageSource.indexOf('  @Builder', start);
  assert.ok(start >= 0 && end > start);
  const methods = pageSource.slice(start, end);
  const events = [];
  const mock = {
    studentId: options.savedStudentId ?? '123', graduate: options.graduate ?? false,
    resetFails: options.resetFails ?? false, resetCode: options.resetCode, clearFails: options.clearFails ?? false,
  };
  const storage = {
    getSessionEpoch: () => 1,
    clearSavedSession: async (epoch, studentId) => {
      if (epoch !== 1 || studentId !== mock.studentId || mock.graduate) return false;
      events.push(['clear']);
      if (mock.clearFails) throw Error('store');
      return true;
    },
  };
  const PasswordRecoveryError = class extends Error { constructor(message, code) { super(message); this.code = code; } };
  const context = createContext({ Error, Date, Math, setInterval: () => 1, clearInterval: () => {},
    PreferencesStorage: { getInstance: () => storage }, promptAction: { showToast: e => events.push(['toast', e.message]) },
    PasswordRecoveryError,
    PasswordRecoveryApi: {
      captcha: async () => ({ recovery_id: 'session', image_base64: 'iVBORw0KGgo=' }),
      identity: async () => ({ account: '123', masked_phone: '138****0000' }),
    smsCaptcha: options.smsCaptcha ?? (async () => ({ recovery_id: 'session', image_base64: 'iVBORw0KGgo=' })),
      sendCode: async () => 60,
      verify: async () => {},
      reset: async (id, password) => { events.push(['reset', id, password]); if (mock.resetCode) throw new PasswordRecoveryError('timeout', mock.resetCode); if (mock.resetFails) throw Error('timeout'); }
    } });
  const mod = new SourceTextModule(transform(`export class Page {\n${methods}\n}`), { context });
  await mod.link(() => {});
  await mod.evaluate();
  const page = new mod.namespace.Page();
  Object.assign(page, { studentId: '123', studentName: '张三', idCard: '420000199001010000', newPassword: 'new-password', confirmPassword: 'new-password',
    recoveryId: 'session', busy: false, stage: 2, resultMessage: '', cooldown: 0, countdownTimer: -1,
    captchaSeq: 0, smsCaptchaSeq: 0 });
  return { page, events, PasswordRecoveryError };
}

test('identity requires name and ID card before calling the backend', async () => {
  const { page } = await pageHarness();
  page.stage = 0;
  page.captchaImage = 'data:image/png;base64,fixture';
  page.studentName = '';
  page.idCard = '420000199001010000';
  page.captchaCode = 'abcd';
  await page.verifyIdentity();
  assert.equal(page.stage, 0);
  page.studentName = '张三';
  page.idCard = '';
  await page.verifyIdentity();
  assert.equal(page.stage, 0);
});

test('identity, SMS, and new password flow advances only after each successful step', async () => {
  const { page, events } = await pageHarness();
  await page.loadCaptcha();
  assert.equal(page.stage, 0);
  assert.match(page.captchaImage, /^data:image\/png;base64,/);
  page.captchaCode = 'abcd';
  await page.verifyIdentity();
  assert.equal(page.stage, 1);
  assert.equal(page.maskedPhone, '138****0000', '脱敏手机号应保留用于展示');
  assert.equal(page.phone, '', '脱敏手机号不能预填进提交字段');
  assert.equal(page.captchaImage, '');
  page.phone = '13800000000';
  page.smsCaptchaCode = 'ab12';
  await page.sendSms();
  assert.equal(page.cooldown, 60);
  page.smsCode = '123456';
  await page.verifySms();
  assert.equal(page.stage, 2);
  assert.equal(page.smsCode, '');
  page.newPassword = 'new-password';
  page.confirmPassword = 'new-password';
  await page.submitPassword();
  assert.equal(page.stage, 3);
  assert.equal(events.filter(e => e[0] === 'reset').length, 1);
});

test('successful reset clears saved credentials after the server confirms', async () => {
  const { page, events } = await pageHarness();
  await page.submitPassword();
  assert.deepEqual(events.map(e => e[0]), ['reset', 'clear']);
  assert.equal(page.stage, 3);
  assert.match(page.resultMessage, /修改成功/);
  assert.equal(page.newPassword, '');
  assert.equal(page.confirmPassword, '');
  assert.equal(page.recoveryId, '');
});

test('resetting a different account never clears the current account credentials', async () => {
  const { page, events } = await pageHarness({ savedStudentId: 'other' });
  await page.submitPassword();
  assert.deepEqual(events.map(e => e[0]), ['reset']);
});

test('a failed local cleanup still reports the confirmed reset result', async () => {
  const { page, events } = await pageHarness({ clearFails: true });
  await page.submitPassword();
  assert.deepEqual(events.map(e => e[0]), ['reset', 'clear']);
  assert.equal(page.stage, 3);
  assert.match(page.resultMessage, /本机登录信息清除失败/);
});

test('an uncertain reset is not retried or reported successful', async () => {
  const { page, events } = await pageHarness({ resetFails: true });
  await page.submitPassword();
  assert.equal(events.filter(e => e[0] === 'reset').length, 1);
  assert.equal(page.stage, 3);
  assert.match(page.resultMessage, /无法确认/);
  assert.equal(page.newPassword, '');
});

test('invalid or mismatched new passwords never reach the network or clear saved credentials', async () => {
  for (const [password, confirmation] of [['', ''], [' new ', ' new '], ['one', 'two']]) {
    const { page, events } = await pageHarness();
    page.newPassword = password;
    page.confirmPassword = confirmation;
    await page.submitPassword();
    assert.deepEqual(events.map(e => e[0]), ['toast']);
    assert.equal(page.stage, 2);
  }
});

test('HTTP 504 and JSON 504 cannot be re-submitted from the password page', async () => {
  const { api, mock } = await apiHarness();
  mock.response = { response: { responseCode: 504 }, data: { code: 400, message: 'gateway' } };
  await assert.rejects(api.reset('session', 'pw'), { code: -1 });
  const { page, events } = await pageHarness({ resetCode: 504 });
  await page.submitPassword();
  assert.equal(page.stage, 3);
  assert.equal(page.recoveryId, '');
  assert.match(page.resultMessage, /无法确认/);
  await page.submitPassword();
  assert.equal(events.filter(e => e[0] === 'reset').length, 1);
});

test('重新开始后迟到的短信图形码过期结果不清空新验证码', async () => {
  let rejectOld;
  const pending = new Promise((_resolve, reject) => { rejectOld = reject; });
  const { page, events, PasswordRecoveryError } = await pageHarness({ smsCaptcha: () => pending });
  page.stage = 1;
  const old = page.loadSmsCaptcha();
  await page.loadCaptcha();
  page.captchaCode = 'new-captcha';
  rejectOld(new PasswordRecoveryError('expired', 410));
  await old;
  assert.equal(page.captchaCode, 'new-captcha');
  assert.equal(page.stage, 0);
  assert.deepEqual(events, []);
});

test('明确的 HTTP 400 保留本机登录状态并允许修正密码', async () => {
  const { page, events } = await pageHarness({ resetCode: 400 });
  await page.submitPassword();
  assert.equal(page.stage, 2);
  assert.deepEqual(events.map(e => e[0]), ['reset', 'toast']);
});
