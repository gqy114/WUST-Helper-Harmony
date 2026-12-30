import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';

const source = (path) => readFile(new URL(`../entry/src/main/ets/${path}`, import.meta.url), 'utf8');

test('主页使用统一视觉参数、底部导航有切换动画和卡片层次' , async () => {
  const page = await source('pages/main/MainPage.ets');
  assert.match(page, /UI_PAGE_BACKGROUND/);
  assert.match(page, /\.animationDuration\(UI_MOTION_STANDARD\)/);
  assert.match(page, /\.edgeEffect\(EdgeEffect\.Spring\)/);
  assert.match(page, /\.borderRadius\(UI_CARD_RADIUS\)/);
  assert.match(page, /\.animation\(\{ duration: UI_MOTION_STANDARD, curve: Curve\.EaseOut \}\)/);
});

test('校园筛选面板使用淡入、位移和缩放的组合过渡', async () => {
  const transition = await source('components/CampusFilterTransition.ets');
  assert.match(transition, /UI_MOTION_STANDARD/);
  assert.match(transition, /TransitionEffect\.translate\(\{ y: -10 \}\)/);
  assert.match(transition, /TransitionEffect\.scale\(\{ x: 0\.98, y: 0\.98 \}\)/);
});

test('高频列表启用弹性边缘回弹', async () => {
  for (const path of [
    'pages/library/LibraryPage.ets',
    'pages/campus/CampusPage.ets'
  ]) {
    const page = await source(path);
    assert.match(page, /\.edgeEffect\(EdgeEffect\.Spring\)/, `${path} 缺少弹性回弹`);
  }
});


