// 洗衣机页面状态：区分数据缺失、暂无设备和正常使用/空闲。
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { stripTypeScriptTypes } from 'node:module';
import { runInNewContext } from 'node:vm';

const source = () => readFile(new URL('../entry/src/main/ets/pages/campus/LaundryPage.ets', import.meta.url), 'utf8');

async function loadStateHelpers() {
  const page = await source();
  const method = page.match(/  private buildingState\(item: LaundryFavorite\): string \{[\s\S]*?\n  \}/)?.[0];
  assert.ok(method, '缺少 buildingState');
  const missing = page.match(/  private groupMissing\(group: ShopGroup\): number \{[\s\S]*?\n  \}/)?.[0];
  assert.ok(missing);
  const total = page.match(/  private groupTotal\(group: ShopGroup\): number \{[\s\S]*?\n  \}/)?.[0];
  assert.ok(total);
  const Probe = runInNewContext(
    stripTypeScriptTypes('class Probe { snapshots = []; status(item) { return this.snapshots.find(x => x.building === item.building); } '
      + method + '\n' + missing + '\n' + total + ' }; Probe;', { mode: 'transform' }),
    {});
  return new Probe();
}

test('楼栋状态区分状态未知、暂无设备、空闲与使用中', async () => {
  const probe = await loadStateHelpers();
  probe.snapshots = [
    { building: '空楼栋', shopId: 's', totalCount: 0, availableCount: 0 },
    { building: '有闲', shopId: 's', totalCount: 8, availableCount: 3 },
    { building: '全忙', shopId: 's', totalCount: 8, availableCount: 0 },
  ];
  assert.equal(probe.buildingState({ shopId: 's', building: '未知楼' }), '状态未知');
  assert.equal(probe.buildingState({ shopId: 's', building: '空楼栋' }), '暂无设备');
  assert.equal(probe.buildingState({ shopId: 's', building: '有闲' }), '空闲');
  assert.equal(probe.buildingState({ shopId: 's', building: '全忙' }), '使用中');
});

test('部分楼栋缺数据时统计会提示未获取数量，不用局部总数假装完整', async () => {
  const probe = await loadStateHelpers();
  probe.snapshots = [
    { building: 'A', shopId: 's', totalCount: 10, availableCount: 2 },
  ];
  const group = { shopId: 's', shopName: '黄家湖', items: [
    { shopId: 's', building: 'A' }, { shopId: 's', building: 'B' }, { shopId: 's', building: 'C' },
  ] };
  assert.equal(probe.groupMissing(group), 2);
  assert.equal(probe.groupTotal(group), 10);
  const page = await source();
  assert.match(page, /个楼栋未获取/, '页面未提示缺失楼栋');
  assert.match(page, /\? `共 \$\{this\.groupTotal\(group\)\} 台（\$\{this\.groupMissing\(group\)\} 个楼栋未获取）`/, '缺少未获取提示分支');
});
