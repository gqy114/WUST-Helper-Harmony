import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { stripTypeScriptTypes } from 'node:module';
import { setImmediate } from 'node:timers/promises';
import { test } from 'node:test';
import { createContext, SourceTextModule, SyntheticModule } from 'node:vm';

async function loadService({ check, show = async () => 0 }) {
  const source = await readFile(new URL('../entry/src/main/ets/service/AppUpdateService.ets', import.meta.url), 'utf8');
  const context = createContext({});
  const service = new SourceTextModule(stripTypeScriptTypes(source, { mode: 'transform' }), { context });
  const ability = new SyntheticModule(['common'], function () {
    this.setExport('common', {});
  }, { context });
  const gallery = new SyntheticModule(['updateManager'], function () {
    this.setExport('updateManager', {
      checkAppUpdate: check,
      showUpdateDialog: show,
      UpdateAvailableCode: { LATER_VERSION_EXIST: 1, LATER_VERSION_NOT_EXIST: 0 },
      ShowUpdateResultCode: { SHOW_DIALOG_SUCCESS: 0, SHOW_DIALOG_FAILURE: 1 },
    });
  }, { context });
  await service.link(name => {
    if (name === '@kit.AbilityKit') return ability;
    assert.equal(name, '@kit.AppGalleryKit');
    return gallery;
  });
  await service.evaluate();
  return { service: service.namespace.AppUpdateService.getInstance(), result: service.namespace.AppUpdateResult };
}

test('首个页面就绪并进入前台后才自动检查，登录页切主页不会重复弹窗', async () => {
  const calls = [];
  const { service } = await loadService({
    check: async context => { calls.push(['check', context]); return { updateAvailable: 1 }; },
    show: async context => { calls.push(['show', context]); return 0; },
  });
  const host = {};
  service.onStartupPageReady(host);
  assert.deepEqual(calls, []);
  service.setForeground(true);
  await setImmediate();
  service.onStartupPageReady(host);
  service.setForeground(false);
  service.setForeground(true);
  assert.deepEqual(calls, [['check', host], ['show', host]]);
});

test('启动检测与手动检查并发时，共用检查并只展示一次更新弹窗', async () => {
  const request = Promise.withResolvers();
  let checks = 0;
  let dialogs = 0;
  const { service, result } = await loadService({
    check: () => { checks++; return request.promise; },
    show: async () => { dialogs++; return 0; },
  });
  service.setForeground(true);
  service.onStartupPageReady({});
  const manual = service.checkManually({});
  request.resolve({ updateAvailable: 1 });
  assert.equal(await manual, result.DIALOG_SHOWN);
  assert.equal(checks, 1);
  assert.equal(dialogs, 1);
});

test('检查完成时若已退后台，等下次进入前台再弹提示', async () => {
  const request = Promise.withResolvers();
  let checks = 0;
  let dialogs = 0;
  const { service } = await loadService({
    check: () => ++checks === 1 ? request.promise : Promise.resolve({ updateAvailable: 1 }),
    show: async () => { dialogs++; return 0; },
  });
  service.setForeground(true);
  service.onStartupPageReady({});
  service.setForeground(false);
  request.resolve({ updateAvailable: 1 });
  await setImmediate();
  assert.equal(dialogs, 0);
  service.setForeground(true);
  await setImmediate();
  assert.equal(checks, 2);
  assert.equal(dialogs, 1);
});

test('无更新、检查失败和系统弹窗失败，均返回正确反馈并允许手动重试', async () => {
  let checks = 0;
  let dialogs = 0;
  const { service, result } = await loadService({
    check: async () => {
      checks++;
      if (checks === 2) throw new Error('offline');
      return { updateAvailable: checks === 1 ? 0 : 1 };
    },
    show: async () => ++dialogs === 1 ? 1 : 0,
  });
  service.setForeground(true);
  assert.equal(await service.checkManually({}), result.CURRENT);
  assert.equal(await service.checkManually({}), result.UNAVAILABLE);
  assert.equal(await service.checkManually({}), result.UNAVAILABLE);
  assert.equal(await service.checkManually({}), result.DIALOG_SHOWN);
  assert.equal(dialogs, 2);
});

test('手动检查遇到 DEFERRED 后，下次回前台仍会自动重试并弹窗', async () => {
  let checks = 0;
  let dialogs = 0;
  const { service, result } = await loadService({
    check: async () => { checks++; return { updateAvailable: 1 }; },
    show: async () => { dialogs++; return 0; },
  });
  service.setForeground(false);
  assert.equal(await service.checkManually({}), result.DEFERRED);
  service.setForeground(true);
  await setImmediate();
  assert.equal(checks, 2, '回前台后应重新检查，而不是被 automaticStarted 卡住');
  assert.equal(dialogs, 1);
});
