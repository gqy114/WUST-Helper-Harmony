// 校园地图新 UI：顶栏校区切换/显隐、分类 chips、底部搜索与目录、最近查看、分组列表与标记排布。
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

test('顶栏使用校区胶囊与显隐开关，分类 chips 与安卓端文案一致', async () => {
  const page = await source();
  assert.match(page, /ic_arrow_left/, '缺少返回箭头');
  assert.match(page, /切换校区/, '缺少校区切换胶囊');
  assert.match(page, /ic_map_eye_off/, '缺少显隐切换图标');
  assert.doesNotMatch(page, /CampusToolHeader/, '不应再使用旧顶栏');
  for (const label of ['全部', '教学楼', '宿舍', '食堂餐饮', '场馆景观', '图书馆']) {
    assert.ok(page.includes(`label: '${label}'`), `缺少分类 ${label}`);
  }
  assert.match(page, /@Prop selected: boolean/, '分类 chip 需用 @Prop 响应选中态');
  assert.match(page, /搜楼栋、宿舍、食堂、教室号/, '搜索占位文案不一致');
  assert.match(page, /'目录'/, '缺少目录按钮');
  assert.match(page, /'收起'/, '目录页缺少收起按钮');
});

test('地图视图包含指南针、右侧工具条与 Esri 版权信息', async () => {
  const page = await source();
  for (const icon of ['ic_map_compass', 'ic_map_locate', 'ic_map_fit', 'ic_map_minus', 'ic_map_list']) {
    assert.ok(page.includes(icon), `缺少图标 ${icon}`);
  }
  assert.match(page, /Esri \$\{date\} \/ OSM/, '版权信息格式应与安卓一致');
  assert.match(page, /zoomMap\(this\.zoom \* 1\.35\)/, '缺少放大按钮逻辑');
  assert.match(page, /zoomMap\(this\.zoom \/ 1\.35\)/, '缺少缩小按钮逻辑');
  assert.match(page, /this\.resetMap\(\)/, '缺少复位按钮逻辑');
});

test('目录页支持最近查看、清空与按分类分组的列表', async () => {
  const page = await source();
  assert.match(page, /最近查看/, '缺少最近查看');
  assert.match(page, /清空/, '缺少清空最近查看');
  assert.match(page, /RECENT_KEY: string = 'campusMapRecent'/, '最近查看未持久化');
  assert.match(page, /setSettingString\(key, JSON\.stringify\(next\)\)/, '最近查看未写入本地存储');
  assert.match(page, /'重点教学楼'/, '教学楼分组标题应为重点教学楼');
  assert.match(page, /处`/, '分组标题缺少数量');
  assert.match(page, /ic_map_school/, '缺少教学楼图标');
});

test('sections 按分类与搜索词生成分组', async () => {
  const page = await source();
  const sectionsMethod = extract(page, 'sections');
  const categories = [
    { id: '', label: '全部' }, { id: 'teaching', label: '教学楼' }, { id: 'dining', label: '食堂餐饮' },
  ];
  const places = [
    { id: 't1', name: '教一楼', category: 'teaching', aliases: ['恒大楼'] },
    { id: 't2', name: '教二楼', category: 'teaching', aliases: ['理学院'] },
    { id: 'd1', name: '南苑餐厅', category: 'dining', aliases: ['南苑食堂'] },
  ];
  const Probe = runInNewContext(stripTypeScriptTypes(`
    class Probe {
      campuses = [{ id: 'huangjiahu', name: '黄家湖', buildings: [], landmarks: [] }];
      query = ''; category = '';
      currentCampus() { return this.campuses[0]; }
      ${sectionsMethod}
    }; Probe;`, { mode: 'transform' }), {
    CATEGORIES: categories,
    matchesCampusPlace: (place, keyword) => place.name.includes(keyword) ||
      (place.aliases || []).some((alias) => alias.includes(keyword)),
  });
  const probe = new Probe();
  probe.campuses[0].buildings = places.slice(0, 2);
  probe.campuses[0].landmarks = places.slice(2);
  const plain = (value) => JSON.parse(JSON.stringify(value));
  const all = plain(probe.sections());
  assert.deepEqual(all.map((section) => section.title), ['重点教学楼', '食堂餐饮']);
  assert.equal(all[0].items.length, 2);
  probe.category = 'dining';
  assert.deepEqual(plain(probe.sections()).map((section) => section.title), ['食堂餐饮']);
  probe.category = '';
  probe.query = '恒大楼';
  const searched = plain(probe.sections());
  assert.equal(searched.length, 1);
  assert.equal(searched[0].title, '搜索结果');
  assert.deepEqual(searched[0].items.map((item) => item.id), ['t1']);
  probe.query = '不存在';
  assert.deepEqual(plain(probe.sections()), []);
});

test('fits 拒绝越界与重叠标记，分类图标映射完整', async () => {
  const page = await source();
  const fitsMethod = extract(page, 'fits');
  const iconMethod = extract(page, 'categoryIcon');
  const Probe = runInNewContext(
    stripTypeScriptTypes(`class Probe { ${fitsMethod}\n${iconMethod}\n}; Probe;`, { mode: 'transform' }));
  const probe = new Probe();
  const placed = [[100, 100, 80, 40]];
  assert.equal(probe.fits(200, 100, 60, 40, placed, 0, 0, 400, 400), true, '空白区域应可放置');
  assert.equal(probe.fits(150, 110, 60, 40, placed, 0, 0, 400, 400), false, '重叠应被拒绝');
  assert.equal(probe.fits(-20, 100, 60, 40, placed, 0, 0, 400, 400), false, '越界应被拒绝');
  assert.equal(probe.categoryIcon('teaching'), 'ic_map_school');
  assert.equal(probe.categoryIcon('dining'), 'ic_map_dining');
  assert.equal(probe.categoryIcon('unknown'), 'location_on');
});

test('标记优先文字标签，放不下时教学楼退化为数字圆点', async () => {
  const page = await source();
  assert.match(page, /kind: 'label'/, '缺少文字标签标记');
  assert.match(page, /kind: 'number'/, '缺少数字圆点标记');
  assert.match(page, /place\.category === 'teaching' && !!place\.number/, '仅教学楼退化数字圆点');
  assert.match(page, /markerPriority\(a\) - this\.markerPriority\(b\)/, '标记未按优先级排序');
  assert.match(page, /text\.length \* 12 \+ 20/, '标签宽度估算缺失');
});

test('列表、标记与详情优先显示地图名（如 教一楼（恒大楼））', async () => {
  const page = await source();
  assert.match(page, /private displayName\(place: CampusPlace\): string \{\s*return place\.mapName \|\| place\.name;/,
    '缺少地图名优先逻辑');
  assert.match(page, /Text\(this\.displayName\(place\)\)/, '列表标题未使用地图名');
  assert.match(page, /Text\(this\.selectedName\(\)\)/, '详情标题未使用地图名');
  assert.match(page, /name: this\.displayName\(place\)/, '最近查看未记录地图名');
});

test('贴边标签水平推回可视区并跟随圆点，低倍率不显示宿舍/餐饮/服务标记', async () => {
  const page = await source();
  assert.match(page, /const boxX = Math\.max\(visLeft \+ 4, Math\.min\(visRight - 4 - labelW, cx - labelW \/ 2\)\)/,
    '标签未做水平边界钳制');
  assert.match(page, /dotX: cx - boxX/, '标签推回后圆点未跟随原位置');
  assert.match(page, /position\(\{ x: m\.dotX - 4\.5, y: m\.height - 9 \}\)/, '圆点渲染未使用 dotX');
  assert.match(page, /place\.category === 'dining' \|\| place\.category === 'service'/, '低倍率未隐藏餐饮/服务标记');
});
