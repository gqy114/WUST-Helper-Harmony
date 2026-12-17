// 校园地图双指缩放：并行识别避免单指拖动抢手势，按双指中心为锚点缩放。
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { stripTypeScriptTypes } from 'node:module';
import { runInNewContext } from 'node:vm';

const source = () => readFile(new URL('../entry/src/main/ets/pages/campus/CampusMapPage.ets', import.meta.url), 'utf8');

function extract(page, name) {
  const match = page.match(new RegExp(`  (?:private )?${name}\\([^\\n]*\\n[\\s\\S]*?\\n  \\}`));
  assert.ok(match, `缺少 ${name}`);
  return match[0];
}

function probe(page, state = {}) {
  const methods = ['mapWidth', 'mapHeight', 'moveMap', 'zoomMap', 'fingerCount'].map((name) => extract(page, name)).join('\n');
  const fields = `zoom = ${state.zoom ?? 1}; panX = ${state.panX ?? 0}; panY = ${state.panY ?? 0};
    viewportWidth = ${state.viewportWidth ?? 1000}; viewportHeight = ${state.viewportHeight ?? 1000};
    imageRatio = ${state.imageRatio ?? 1};`;
  const Probe = runInNewContext(
    stripTypeScriptTypes(`class Probe { ${fields}\n${methods}\n}; Probe;`, { mode: 'transform' }));
  return new Probe();
}

test('双指缩放与单指拖动并行识别，单指拖动不再抢走双指手势', async () => {
  const page = await source();
  assert.match(page, /GestureGroup\(GestureMode\.Parallel,/, '缩放和拖动应为并行识别');
  assert.doesNotMatch(page, /GestureGroup\(GestureMode\.Exclusive,/, '互斥手势组会让拖动抢走双指缩放');
  assert.match(page, /PinchGesture\(\{ fingers: 2 \}\)/, '缺少双指缩放');
  assert.match(page, /this\.zoomMap\(this\.startZoom \* event\.scale, event\.pinchCenterX, event\.pinchCenterY\)/,
    '缩放未以双指中心为锚点');
  const pan = page.slice(page.indexOf('PanGesture('), page.indexOf('@Builder\n  private diagram()'));
  assert.match(pan, /const fingers = this\.fingerCount\(event\);/, '拖动未判断手指数');
  assert.match(pan, /if \(fingers !== 1\) \{[\s\S]*?return;/, '双指期间仍会触发拖动');
  assert.match(pan, /this\.startX = this\.panX - event\.offsetX;/, '抬起一指后未重新锚定');
});

test('以双指中心为锚点缩放时，手指下的地图位置保持不动', async () => {
  const page = await source();
  const map = probe(page);
  map.zoomMap(2, 750, 500);
  assert.equal(map.zoom, 2);
  // 缩放前屏幕 (750,500) 处的地图内容点，缩放后仍落在 (750,500)。
  const beforeX = 500 + map.panX - map.mapWidth() / 2 + 0.75 * map.mapWidth();
  assert.ok(Math.abs(beforeX - 750) < 1e-6, `锚点漂移: ${beforeX}`);
  assert.equal(map.panX, -250);
  assert.equal(map.panY, 0);
});

test('缩放围绕视口中心时保持原有行为，并限制在 1~7 倍', async () => {
  const page = await source();
  const map = probe(page, { panX: 120, panY: -80 });
  map.zoomMap(2);
  assert.equal(map.zoom, 2);
  assert.equal(map.panX, 240);
  assert.equal(map.panY, -160);
  map.zoomMap(0.1);
  assert.equal(map.zoom, 1);
  assert.equal(map.panX, 0);
  map.zoomMap(99);
  assert.equal(map.zoom, 7);
});

test('锚点缩放不会把地图拖出视口边界', async () => {
  const page = await source();
  const map = probe(page);
  map.zoomMap(2, 1000, 1000);
  assert.equal(map.zoom, 2);
  assert.equal(map.panX, -500);
  assert.equal(map.panY, -500);
  map.zoomMap(1, 0, 0);
  assert.ok(map.panX === 0 && map.panY === 0, `未回到原点: ${map.panX}, ${map.panY}`);
});

test('手指数读取兼容 fingerList 为空或缺失', async () => {
  const page = await source();
  const map = probe(page);
  assert.equal(map.fingerCount({ fingerList: [{}, {}] }), 2);
  assert.equal(map.fingerCount({ fingerList: [{}] }), 1);
  assert.equal(map.fingerCount({ fingerList: [] }), 1);
  assert.equal(map.fingerCount({}), 1);
});
