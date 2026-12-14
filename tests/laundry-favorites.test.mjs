import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { stripTypeScriptTypes } from 'node:module';
import { test } from 'node:test';

const source = await readFile(new URL('../entry/src/main/ets/model/LaundryFavorites.ts', import.meta.url), 'utf8');
const { migrateLaundryFavorites } = await import('data:text/javascript;base64,' +
  Buffer.from(stripTypeScriptTypes(source)).toString('base64'));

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
