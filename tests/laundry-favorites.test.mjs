import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { stripTypeScriptTypes } from 'node:module';
import { test } from 'node:test';
import { runInNewContext } from 'node:vm';

const source = await readFile(new URL('../entry/src/main/ets/model/LaundryFavorites.ts', import.meta.url), 'utf8');
const { migrateLaundryFavorites, isLaundryEndpointUnsupported, removeLegacyFavorite, syncLaundryFallback } = await import(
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
  assert.match(page, /Button\('取消关注'\)/, '旧关注缺少取消关注按钮');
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

test('旧关注取消、写入失败和切号时保留记录，确认删除可跨重进并同步旧界面', async () => {
  const methods = ['current', 'load', 'loadLegacy', 'saveLegacy', 'removeLegacy', 'persist'].map(name => {
    const match = page.match(new RegExp(`^  private (?:async )?${name}\\([\\s\\S]*?^  \\}`, 'm'));
    assert.ok(match, name);
    return match[0];
  }).join('\n');
  const first = washer('同名');
  const other = washer('同名', 'qingshan');
  const buildings = [{ shopId: 'huangjiahu', shopName: '黄家湖', building: '7 栋' }];
  const initial = { buildings, legacy: [first, other] };
  const data = new Map([['buildings:A', JSON.stringify(initial)], ['legacy:A', JSON.stringify(initial.legacy)]]);
  let epoch = 1;
  let sid = 'A';
  let fail = false;
  let choose = async () => ({ index: 0 });
  const storage = {
    getSessionEpoch: () => epoch,
    getStudentId: async () => sid,
    isSessionCurrent: value => value === epoch,
    getSettingString: async (key, fallback) => data.get(key) ?? fallback,
    setSettingString: async (key, value) => {
      if (fail) throw new Error('write failed');
      data.set(key, value);
    },
  };
  const Page = runInNewContext(stripTypeScriptTypes(`(class { ${methods} })`), {
    BUILDINGS_KEY: 'buildings', LEGACY_KEY: 'legacy', ACCENT: '#087854',
    AppStorage: { getInstance: () => storage }, removeLegacyFavorite, syncLaundryFallback,
    laundryBuildingKey: (shop, name) => JSON.stringify([shop, name]),
    promptAction: { showDialog: () => choose() },
  });
  async function open() {
    const view = Object.assign(new Page(), { alive: true, favorites: { buildings: [], legacy: [] },
      refresh: async () => {}, refreshLegacy: async () => {} });
    await view.load();
    return view;
  }
  const view = await open();
  await view.removeLegacy(first);
  assert.equal(data.get('buildings:A'), JSON.stringify(initial));
  choose = async () => ({ index: 1 });
  fail = true;
  await view.removeLegacy(first);
  assert.equal(view.favorites.legacy.length, 2);
  assert.equal(data.get('buildings:A'), JSON.stringify(initial));
  fail = false;
  const confirm = Promise.withResolvers();
  choose = () => confirm.promise;
  const pending = view.removeLegacy(first);
  sid = 'B';
  epoch++;
  confirm.resolve({ index: 1 });
  await pending;
  assert.equal(data.get('buildings:A'), JSON.stringify(initial));
  assert.equal(data.has('buildings:B'), false);
  sid = 'A';
  epoch++;
  choose = async () => ({ index: 1 });
  await (await open()).removeLegacy(first);
  const reopened = await open();
  const saved = JSON.parse(data.get('buildings:A'));
  assert.deepEqual(saved.legacy, [other]);
  assert.deepEqual(saved.buildings, buildings);
  assert.equal(reopened.favorites.legacy.length, 1);
  await reopened.loadLegacy();
  assert.deepEqual(JSON.parse(JSON.stringify(reopened.legacySaved)), [other]);
  fail = true;
  await reopened.saveLegacy([]);
  assert.equal(reopened.legacySaved.length, 1);
  fail = false;
  await reopened.saveLegacy([]);
  const cleared = await open();
  await cleared.loadLegacy();
  assert.equal(cleared.legacySaved.length, 0);
  assert.deepEqual(JSON.parse(data.get('buildings:A')), {
    buildings, legacy: [], removedLegacy: ['["huangjiahu","同名"]'], fallback: [],
  });
  data.set('buildings:A', JSON.stringify(initial));
  data.set('legacy:A', '[]');
  const previouslyCleared = await open();
  await previouslyCleared.loadLegacy();
  assert.equal(previouslyCleared.legacySaved.length, 0);
  assert.equal(previouslyCleared.favorites.legacy.length, 0);
  data.set('buildings:A', JSON.stringify(initial));
  data.delete('legacy:A');
  const uninitialized = await open();
  await uninitialized.loadLegacy();
  assert.equal(uninitialized.legacySaved.length, 2);
});
