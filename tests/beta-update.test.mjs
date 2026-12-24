import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { stripTypeScriptTypes } from 'node:module';
import { test } from 'node:test';
import { createContext, SourceTextModule, SyntheticModule } from 'node:vm';

async function loadService() {
  const source = await readFile(new URL('../entry/src/main/ets/service/BetaUpdateService.ets', import.meta.url), 'utf8');
  const context = createContext({});
  const ability = new SyntheticModule(['common'], function () { this.setExport('common', {}); }, { context });
  const storage = new SyntheticModule(['AppStorage'], function () {
    this.setExport('AppStorage', { getInstance: () => ({
      getSettingBool: async () => false, getSettingString: async () => '',
      setSettingBool: async () => {}, setSettingString: async () => {}
    }) });
  }, { context });
  const crypto = new SyntheticModule(['base64Decode', 'bytesToString'], function () {
    this.setExport('base64Decode', value => Uint8Array.from(Buffer.from(value, 'base64')));
    this.setExport('bytesToString', value => Buffer.from(value).toString('utf8'));
  }, { context });
  const module = new SourceTextModule(stripTypeScriptTypes(source, { mode: 'transform' }), { context });
  await module.link(name => name === '@kit.AbilityKit' ? ability : name === '../store/AppStorage' ? storage : crypto);
  await module.evaluate();
  return module.namespace.BetaUpdateService;
}

test('测试版密钥只接受 Base64 编码的 http/https 地址', async () => {
  const service = await loadService();
  const key = Buffer.from('https://example.com/wusthelper-beta.hap').toString('base64');
  assert.equal(service.decodeUrl(key), 'https://example.com/wusthelper-beta.hap');
  assert.equal(service.decodeUrl('not-a-url'), undefined);
  assert.equal(service.decodeUrl(Buffer.from('file:///tmp/app.hap').toString('base64')), undefined);
});

test('设置页提供测试版开关和下载入口', async () => {
  const page = await readFile(new URL('../entry/src/main/ets/pages/profile/SettingsPage.ets', import.meta.url), 'utf8');
  assert.match(page, /接收测试版更新/);
  assert.match(page, /打开测试版下载地址/);
  assert.match(page, /BetaUpdateService\.saveKey/);
});
