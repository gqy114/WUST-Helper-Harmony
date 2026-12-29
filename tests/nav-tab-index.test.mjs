// 隐藏底部导航项后，Tabs 子节点索引会前移；currentTab 必须始终是逻辑 TabIndex。
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { stripTypeScriptTypes } from 'node:module';
import { runInNewContext } from 'node:vm';

const source = () => readFile(new URL('../entry/src/main/ets/pages/main/MainPage.ets', import.meta.url), 'utf8');

function extractMethod(page, name) {
  const start = page.indexOf(`  private ${name}(`);
  assert.ok(start >= 0, `缺少 ${name}`);
  const end = page.indexOf('\n  }', start);
  assert.ok(end > start, `${name} 方法未闭合`);
  return page.slice(start, end + 4);
}

async function loadHelpers() {
  const page = await source();
  const methods = ['visibleTabs', 'visibleTabIndex', 'tabFromVisibleIndex']
    .map(name => extractMethod(page, name)).join('\n');
  const code = stripTypeScriptTypes(
    `const TabIndex = { HOME: 0, VOLUNTEER: 1, COURSE: 2, CAMPUS: 3, MINE: 4 };\n` +
    `class P { showVolunteerTab = true; showCampusTab = true;\n${methods}\n}\nP;`, { mode: 'transform' });
  return { page, P: runInNewContext(code, {}) };
}

test('隐藏志愿者/校园 Tab 后 visibleTabIndex 与 tabFromVisibleIndex 能正确互转', async () => {
  const { P } = await loadHelpers();
  const page = new P();
  assert.deepEqual(Array.from(page.visibleTabs()), [0, 1, 2, 3, 4]);
  assert.equal(page.visibleTabIndex(2), 2);
  assert.equal(page.tabFromVisibleIndex(2), 2);

  page.showVolunteerTab = false;
  assert.deepEqual(Array.from(page.visibleTabs()), [0, 2, 3, 4]);
  assert.equal(page.visibleTabIndex(2), 1, '隐藏志愿者后课表的可见索引应为 1');
  assert.equal(page.tabFromVisibleIndex(1), 2, '点击可见索引 1 应切到逻辑课表');
  assert.equal(page.visibleTabIndex(4), 3);
  assert.equal(page.tabFromVisibleIndex(3), 4);

  page.showVolunteerTab = true;
  page.showCampusTab = false;
  assert.deepEqual(Array.from(page.visibleTabs()), [0, 1, 2, 4]);
  assert.equal(page.visibleTabIndex(4), 3);

  page.showVolunteerTab = false;
  page.showCampusTab = false;
  assert.deepEqual(Array.from(page.visibleTabs()), [0, 2, 4]);
  assert.equal(page.visibleTabIndex(2), 1);
  assert.equal(page.visibleTabIndex(4), 2);
  assert.equal(page.tabFromVisibleIndex(2), 4);
  assert.equal(page.tabFromVisibleIndex(99), 0, '越界索引应回退首页');
});

test('Tabs 绑定可见索引，onChange 回调换算回逻辑 TabIndex', async () => {
  const { page } = await loadHelpers();
  assert.match(page, /index: this\.visibleTabIndex\(this\.currentTab\)/, 'Tabs.index 仍在直接使用逻辑索引');
  assert.match(page, /this\.currentTab = this\.tabFromVisibleIndex\(index\);/, 'onChange 未把可见索引换算回逻辑 TabIndex');
  assert.match(page, /if \(this\.currentTab === TabIndex\.HOME && this\.homeBanners\.length > 0/, 'onChange 里的首页判断未使用换算后的逻辑值');
  assert.match(page, /CoursePage\(\{[\s\S]*?active: this\.currentTab === TabIndex\.COURSE/, '课表 active 应继续使用逻辑 TabIndex');
});
