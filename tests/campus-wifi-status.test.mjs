// 校园 WiFi 页面：与安卓对齐的三态（查询中 / 未连接 / 已连接）与说明文案。
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { stripTypeScriptTypes } from 'node:module';
import { runInNewContext } from 'node:vm';

const source = () => readFile(new URL('../entry/src/main/ets/pages/campus/CampusWifiPage.ets', import.meta.url), 'utf8');

test('状态环展示查询中/未连接/已连接三态，说明文案与安卓一致', async () => {
  const page = await source();
  assert.match(page, /PHASE_CHECKING = 'checking'/, '缺少查询中状态');
  assert.match(page, /PHASE_DISCONNECTED = 'disconnected'/, '缺少未连接状态');
  assert.match(page, /PHASE_ONLINE = 'online'/, '缺少已连接状态');
  assert.match(page, /phase === PHASE_CHECKING \? '查询中' : phase === PHASE_ONLINE \? '已连接' : '未连接'/,
    '圆环大字不是三态映射');
  assert.match(page, /'正在查询在线状态'/, '查询中说明文案不一致');
  assert.match(page, /'非武科大校园 WiFi'/, '非校园网说明文案不一致');
  assert.match(page, /'校园网已登录'/, '已登录说明文案缺失');
  assert.match(page, /private statusCircle\(\)/, '缺少环形状态卡');
  assert.match(page, /borderRadius\(115\)/, '状态卡不是圆形');
  assert.match(page, /filled: true/, '顶栏应改为安卓同款实心主题色');
  assert.doesNotMatch(page, /fillColor\(ACCENT\)/, '图标不应被染色成实心圆');
});

test('applyPhase 同时更新大字与说明，且不破坏原有探活顺序', async () => {
  const page = await source();
  const method = page.match(/  private applyPhase\(phase: string, subtitle: string\): void \{[\s\S]*?\n  \}/)?.[0];
  assert.ok(method, '缺少 applyPhase');
  const Probe = runInNewContext(
    stripTypeScriptTypes('class Probe { phaseText = ""; subtitle = ""; phase = ""; ' + method + ' }; Probe;', { mode: 'transform' }),
    { PHASE_CHECKING: 'checking', PHASE_ONLINE: 'online', PHASE_DISCONNECTED: 'disconnected' });
  const probe = new Probe();
  probe.applyPhase('checking', '正在查询在线状态');
  assert.deepEqual([probe.phaseText, probe.subtitle], ['查询中', '正在查询在线状态']);
  probe.applyPhase('online', '校园网已登录');
  assert.deepEqual([probe.phaseText, probe.subtitle], ['已连接', '校园网已登录']);
  probe.applyPhase('disconnected', '非武科大校园 WiFi');
  assert.deepEqual([probe.phaseText, probe.subtitle], ['未连接', '非武科大校园 WiFi']);

  // 探活顺序：先判 WLAN，再识别门户标题，最后查在线状态。
  const refresh = page.slice(page.indexOf('private async refresh()'), page.indexOf('private applyPhase'));
  assert.ok(refresh.indexOf('BEARER_WIFI') < refresh.indexOf('/api/config'), '应先判断是否 WLAN');
  assert.ok(refresh.indexOf('/api/config') < refresh.indexOf('/api/account/status'), '应先识别门户再查在线状态');
  assert.match(page, /'武汉科技大学'/, '缺少门户标题校验');
});
