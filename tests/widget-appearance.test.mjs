import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { stripTypeScriptTypes } from 'node:module';
import { createContext, SourceTextModule, SyntheticModule } from 'node:vm';

const source = (path) => readFile(new URL(`../entry/src/main/ets/${path}`, import.meta.url), 'utf8');
const transform = (code) => stripTypeScriptTypes(code, { mode: 'transform' });

async function loadPrefs() {
  const values = new Map();
  const storage = {
    getSettingString: async (key, fallback) => values.has(key) ? values.get(key) : fallback,
    setSettingString: async (key, value) => { values.set(key, value); },
  };
  const context = createContext({ console, JSON, Math, Date });
  const appStorage = new SyntheticModule(['AppStorage'], function () {
    this.setExport('AppStorage', {});
  });
  const courseModel = new SyntheticModule(
    ['CourseData', 'getCourseColor', 'isCourseInWeek', 'PERIOD_COUNT', 'TOTAL_WEEKS', 'getTimeSlotsByCampus'],
    function () {
      this.setExport('CourseData', undefined);
      this.setExport('getCourseColor', () => '#fff');
      this.setExport('isCourseInWeek', () => true);
      this.setExport('PERIOD_COUNT', 12);
      this.setExport('TOTAL_WEEKS', 25);
      this.setExport('getTimeSlotsByCampus', () => []);
    });
  const mod = new SourceTextModule(transform(await source('widget/WidgetData.ets')));
  await mod.link((name) => {
    if (name === '../store/AppStorage') return appStorage;
    if (name === '../model/CourseModel') return courseModel;
    throw new Error(`Unexpected import: ${name}`);
  });
  await mod.evaluate();
  return { prefs: mod.namespace.WidgetPrefs, values };
}

test('每种卡片独立保存外观，没有新配置时回退旧全局值', async () => {
  const { prefs, values } = await loadPrefs();
  values.set('widgetTheme', 'dark');
  values.set('widgetBackgroundPath', 'file://legacy.jpg');
  values.set('widgetBackgroundOpacity', '0.8');

  const daily = await prefs.getAppearance({ getSettingString: async (k, d) => values.has(k) ? values.get(k) : d }, 'daily');
  assert.equal(daily.theme, 'dark');
  assert.equal(daily.background, 'file://legacy.jpg');
  assert.equal(daily.opacity, 0.8);
  assert.equal(daily.titleColor, '');

  await prefs.setAppearance({ getSettingString: async () => '', setSettingString: async (k, v) => values.set(k, v) }, 'daily',
    { theme: 'light', background: '', opacity: 0.72, titleColor: '#2F80ED' });
  const countdown = await prefs.getAppearance({ getSettingString: async (k, d) => values.has(k) ? values.get(k) : d }, 'countdown');
  assert.equal(countdown.theme, 'dark', '修改 daily 不应影响 countdown');
  assert.equal((await prefs.getAppearance({ getSettingString: async (k, d) => values.has(k) ? values.get(k) : d }, 'daily')).titleColor, '#2F80ED');
});

test('快捷功能模式可持久化并参与模式校验', async () => {
  const { prefs, values } = await loadPrefs();
  const storage = { getSettingString: async (k, d) => values.has(k) ? values.get(k) : d,
    setSettingString: async (k, v) => values.set(k, v) };
  await prefs.setAppearance(storage, 'quick', { theme: 'system', background: '', opacity: 0.7, titleColor: '' });
  assert.equal(values.has('widgetAppearance_quick'), true);
});

test('自定义背景强制全不透明，标题颜色写入快照', async () => {
  const data = await source('widget/WidgetData.ets');
  assert.match(data, /const bgOpacity = bg\.length > 0 \? 1 : appearance\.opacity/,
    '自定义背景没有强制全不透明');
  assert.match(data, /snapshot\.titleColor = titleColor/, '快照缺少标题颜色');
  assert.match(data, /titleColor\?: string/, '快照类型缺少 titleColor');
});

test('设置页提供标题颜色选择和按模式保存', async () => {
  const page = await source('pages/profile/WidgetSettingsPage.ets');
  assert.doesNotMatch(page, /标题颜色将在后续版本开放/, '标题颜色仍是占位提示');
  assert.match(page, /TITLE_COLORS/, '缺少预设颜色');
  assert.match(page, /regex|#RRGGBB|0-9A-F/, '缺少十六进制颜色输入校验');
  assert.match(page, /widgetAppearance|saveAppearance|setAppearance/, '没有按模式保存外观');
  assert.match(page, /backgroundOpacity = this\.isDarkTheme\(value\) \? 0\.98 : 0\.72/, '主题重置默认值不符合 Android');
});

test('卡片和轮播使用独立 titleColor', async () => {
  const card = await source('widget/WidgetCard.ets');
  assert.match(card, /titleColor/);
  const daily = await source('widget/DailyWidgetCarousel.ets');
  assert.match(daily, /fontColor\(this\.titleColor\)/);
  const weekly = await source('widget/WeeklyWidgetCarousel.ets');
  assert.match(weekly, /titleColor: this\.titleColor/);
});
