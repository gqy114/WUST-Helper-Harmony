import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { stripTypeScriptTypes } from 'node:module';
import { createContext, SourceTextModule } from 'node:vm';

async function loadQr() {
  const source = await readFile(new URL('../entry/src/main/ets/utils/WaterDispenserQr.ets', import.meta.url), 'utf8');
  const context = createContext({ JSON, Number, decodeURIComponent, console });
  const module = new SourceTextModule(stripTypeScriptTypes(source), { context });
  await module.link(() => { throw new Error('unexpected import'); });
  await module.evaluate();
  return module.namespace;
}

test('饮水机二维码解析与安卓端格式一致', async () => {
  const qr = await loadQr();
  assert.equal(qr.parseWaterDispenserQr('https://i.hnkzy.com/q/1/867926075577302'), '867926075577302');
  assert.equal(qr.parseWaterDispenserQr('https://example.com/open?id=867926075606481'), '867926075606481');
  assert.equal(qr.parseWaterDispenserQr('q=ABC123'), 'ABC123');
  assert.equal(qr.parseWaterDispenserQr('id=ABC123'), 'ABC123');
  assert.equal(qr.parseWaterDispenserQr('867926075577302'), '867926075577302');
  assert.equal(qr.parseWaterDispenserQr('https://example.com/not-a-water-code'), '');
  assert.equal(qr.parseWaterDispenserQr('arbitrary qr text'), '');
  assert.equal(qr.parseWaterDispenserQr('id=https%3A%2F%2Fexample.com'), '');
});

test('饮水机扫码响应提取设备 ID 并限制设备类型', async () => {
  const qr = await loadQr();
  const response = JSON.stringify({ code: 0, data: { dev: { id: 'device-1', bm: { dtype: 8 } } } });
  assert.equal(qr.parseWaterDispenserDeviceId(response), 'device-1');
  assert.equal(qr.parseWaterDispenserDeviceType(response), 8);
  assert.equal(qr.isWaterDispenserResponseSuccess(response), true);
  assert.equal(qr.isWaterDispenserResponseSuccess('{"code":-1,"msg":"无效二维码"}'), false);
  assert.equal(qr.isWaterDispenserType(5), true);
  assert.equal(qr.isWaterDispenserType(8), true);
  assert.equal(qr.isWaterDispenserType(6), false);
  assert.equal(qr.parseWaterDispenserDeviceId(JSON.stringify({ data: { dev: { id: 'not valid id!' } } })), '');
});

test('饮水机页面使用系统扫码并保留手动输入备用入口', async () => {
  const page = await readFile(new URL('../entry/src/main/ets/pages/main/WaterDispenserPage.ets', import.meta.url), 'utf8');
  assert.match(page, /scanBarcode\.startScanForResult/);
  assert.match(page, /ohos\.permission\.CAMERA/);
  assert.match(page, /WaterDispenserApi\.useQr\(qrId\)/);
  assert.match(page, /parseWaterDispenserDeviceId\(qrResponse\)/);
  assert.match(page, /parseWaterDispenserDeviceType\(detail\)/);
  assert.match(page, /使用输入的二维码ID/);
});
