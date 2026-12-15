import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { stripTypeScriptTypes } from 'node:module';
import { test } from 'node:test';

const source = await readFile(new URL('../entry/src/main/ets/model/LaundryFavorites.ts', import.meta.url), 'utf8');
const { migrateLaundryFavorites, isLaundryEndpointUnsupported, removeLegacyFavorite } = await import(
  'data:text/javascript;base64,' + Buffer.from(stripTypeScriptTypes(source)).toString('base64'));
const page = await readFile(new URL('../entry/src/main/ets/pages/campus/LaundryPage.ets', import.meta.url), 'utf8');

const building = (name, ...machines) => ({
  shopId: 'huangjiahu', shopName: '黄家湖', building: name, machines: machines.map(name => ({ name })),
});
const washer = (machineName, shopId = 'huangjiahu') => ({ shopId, shopName: shopId, machineName });

test('旧关注按实际楼栋归并，同一楼栋的多台机器只生成一张卡', () => {
  const favorites = { buildings: [], legacy: [washer('南楼7-1'), washer('南楼7-2'), washer('人和三栋*一楼洗衣机')] };
  const next = migrateLaundryFavorites(favorites, 'huangjiahu', [
    building('南楼7', '南楼7-1', '南楼7-2'), building('三栋', '一楼洗衣机'),
  ]);
  assert.deepEqual(next.buildings.map(item => item.building), ['南楼7', '三栋']);
  assert.deepEqual(next.legacy, []);
  assert.equal(favorites.legacy.length, 3);
});

test('跨校区记录和无法唯一匹配的旧记录保留，已保存楼栋不会重复添加', () => {
  const other = washer('南楼7-1', 'qingshan');
  const unknown = washer('洗衣机一号');
  const previous = { shopId: 'huangjiahu', shopName: '黄家湖', building: '南楼7' };
  const next = migrateLaundryFavorites({
    buildings: [previous], legacy: [washer('南楼7-1'), other, unknown],
  }, 'huangjiahu', [
    building('南楼7', '南楼7-1'), building('北楼1', '洗衣机一号'), building('北楼2', '洗衣机一号'),
  ]);
  assert.deepEqual(next.buildings, [previous]);
  assert.deepEqual(next.legacy, [other, unknown]);
  assert.deepEqual(migrateLaundryFavorites(next, 'huangjiahu', []), next);
});

test('楼栋接口不存在时识别为可降级错误，其它错误不误判', () => {
  assert.equal(isLaundryEndpointUnsupported(new Error('服务请求失败（HTTP 404）')), true);
  assert.equal(isLaundryEndpointUnsupported(new Error('服务请求失败（HTTP 405）')), true);
  assert.equal(isLaundryEndpointUnsupported(new Error('服务请求失败（HTTP 501）')), true);
  assert.equal(isLaundryEndpointUnsupported(new Error('not found')), true);
  assert.equal(isLaundryEndpointUnsupported(new Error('洗衣机服务暂不支持')), true);
  assert.equal(isLaundryEndpointUnsupported(new Error('服务请求失败（HTTP 401）')), false);
  assert.equal(isLaundryEndpointUnsupported(new Error('请求超时')), false);
  assert.equal(isLaundryEndpointUnsupported(new Error('服务暂未返回有效数据')), false);
  assert.equal(isLaundryEndpointUnsupported('timeout'), false);
  assert.equal(isLaundryEndpointUnsupported(undefined), false);
});

test('旧关注可单独移除，已保存楼栋和其它旧记录不受影响', () => {
  const favorite = { shopId: 'huangjiahu', shopName: '黄家湖', building: '南楼7' };
  const first = washer('南楼7-1');
  const second = washer('洗衣机一号', 'qingshan');
  const current = { buildings: [favorite], legacy: [first, second] };
  const next = removeLegacyFavorite(current, first);
  assert.deepEqual(next.buildings, [favorite]);
  assert.deepEqual(next.legacy, [second]);
  assert.equal(current.legacy.length, 2);
  // 匹配不到时原样返回，不误删。
  assert.equal(removeLegacyFavorite(current, washer('不存在')), current);
});

test('页面：返回恢复 alive、旧关注有移除、接口不存在时回退旧版、打断刷新会补刷', () => {
  assert.match(page, /aboutToAppear\(\): void \{\s*this\.alive = true;/, '进入页面应重置 alive');
  assert.match(page, /Button\('移除'\)/, '旧关注缺少移除按钮');
  assert.match(page, /removeLegacyFavorite\(this\.favorites, item\)/, '旧关注移除没有走过滤函数');
  assert.match(page, /isLaundryEndpointUnsupported\(error\)/, '没有识别楼栋接口不可用');
  assert.match(page, /this\.legacyMode = true;/, '缺少降级到旧版关注');
  assert.match(page, /legacyBoard\(/, '缺少旧版关注界面');
  assert.match(page, /refreshLegacy\(\)/, '旧版界面缺少刷新');
  assert.match(page, /this\.pendingShops = list\.slice\(index\)/, '打断后没有记录待补刷洗衣点');
  assert.match(page, /private async drainPending\(\): Promise<void>/, '缺少补刷方法');
  assert.match(page, /this\.drainPending\(\);/, '退出选择器后没有调用补刷');
  // 降级后不再继续请求楼栋接口。
  assert.match(page, /if \(this\.busy \|\| !this\.current\(\) \|\| this\.legacyMode\) return;/, '降级后仍会请求楼栋接口');
  // 降级错误才切旧版，普通错误仍走提示。
  assert.match(page, /!this\.fallbackToLegacy\(error as Error\)\) \{[\s\S]*?this\.failures/, '普通错误不应切换旧版');
});
