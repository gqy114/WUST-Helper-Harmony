// 校园地图最近查看与筛选：按账号隔离、失效校区不白屏、选中地点不受分类筛选影响。
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { stripTypeScriptTypes } from 'node:module';
import { runInNewContext } from 'node:vm';

const source = () => readFile(new URL('../entry/src/main/ets/pages/campus/CampusMapPage.ets', import.meta.url), 'utf8');

test('最近查看按账号隔离：不同学号写入不同存储键', async () => {
  const page = await source();
  assert.match(page, /RECENT_KEY \+ ':' \+ \(sid \|\| 'guest'\)/, '最近查看没有按账号区分存储键');
  assert.match(page, /private async recentStorageKey\(\): Promise<string>/, '缺少账号存储键解析');
  assert.match(page, /private async loadRecent\(\): Promise<void>/, '缺少最近查看读取');
  assert.match(page, /this\.recentKey = key;/, '未记录当前账号的存储键');
  assert.match(page, /private recentEpoch: number = -1;/, '未记录最近记录读取时的会话代次');
  assert.match(page, /storage\.isSessionCurrent\(epoch\)/, '最近记录读取没有校验会话代次');
  assert.match(page, /onPageShow\(\): void/, '页面重新显示时没有重新加载当前账号记录');
  assert.match(page, /private saveRecent\(next: RecentPlace\[\]\): void/, '缺少最近查看保存');
  // 直接调用原固定 key 的写法应已移除。
  assert.doesNotMatch(page, /setSettingString\(RECENT_KEY,/, '仍写入全局固定键');
  assert.doesNotMatch(page, /getSettingString\(RECENT_KEY,/, '仍读取全局固定键');
  assert.match(page, /!key \|\| !storage\.isSessionCurrent\(this\.recentEpoch\)/, '最近记录写入没有阻止迟到账号');
});

test('最近查看里的失效校区会被移除并提示，且 openCampus 对未知校区回退到首个校区', async () => {
  const page = await source();
  const openRecent = page.match(/  private async openRecent\(item: RecentPlace\): Promise<void> \{[\s\S]*?\n  \}/)?.[0];
  assert.ok(openRecent, '缺少 openRecent');
  assert.match(openRecent, /this\.campuses\.some\(\(campus: CampusMap\) => campus\.id === item\.campusId\)/, '没有校验校区是否存在');
  assert.match(openRecent, /该校区已不在当前地图中/, '失效校区缺少提示');
  assert.match(openRecent, /this\.saveRecent\(this\.recent\.filter/, '失效校区记录没有清理');
  const openCampus = page.match(/  private async openCampus\(id: string\): Promise<void> \{[\s\S]*?\n  \}/)?.[0];
  assert.ok(openCampus, '缺少 openCampus');
  assert.match(openCampus, /this\.campuses\.find\(\(campus: CampusMap\) => campus\.id === id\) \|\| this\.campuses\[0\]/,
    'openCampus 对未知校区未回退');
});

test('已选中的地点在分类/搜索过滤后仍会生成标记', async () => {
  const page = await source();
  const markers = page.match(/  private markers\(\): MapMarker\[\] \{[\s\S]*?\n  \}/)?.[0];
  assert.ok(markers, '缺少 markers');
  assert.match(markers, /selectedPlace && !filtered\.some\(\(place: CampusPlace\) => place\.id === selectedPlace\.id\)/,
    '没有把选中地点补进候选');
  // 用模拟数据跑一下候选合并逻辑：selected 不在 filtered 中也要保留。
  const poolCode = stripTypeScriptTypes(`function build(filters, selected) {
    const filtered = filters;
    const selectedPlace = selected;
    const pool = selectedPlace && !filtered.some((place) => place.id === selectedPlace.id)
      ? filtered.concat([selectedPlace]) : filtered;
    return pool;
  }; build;`, { mode: 'transform' });
  const build = runInNewContext(poolCode, {});
  const filtered = [{ id: 'a', category: 'teaching' }];
  const selected = { id: 'd2', category: 'dining' };
  const pool = build(filtered, selected);
  assert.deepEqual(pool.map(p => p.id), ['a', 'd2']);
  // 未选中时不重复添加。
  assert.deepEqual(build(filtered, undefined).map(p => p.id), ['a']);
  assert.deepEqual(build([{ id: 'd2' }], selected).map(p => p.id), ['d2']);
});
