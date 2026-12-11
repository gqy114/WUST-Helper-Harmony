// 模拟器联调修复回归测试：校园页 LazyForEach 重载、志愿统计响应式、双创页内统一认证兜底。
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { stripTypeScriptTypes } from 'node:module';
import { runInNewContext } from 'node:vm';

const src = (path) => readFile(new URL(`../entry/src/main/ets/${path}`, import.meta.url), 'utf8');

test('校园资讯数据源统一使用 onDatasetChange，不再混用 onDataReloaded', async () => {
  const page = await src('pages/campus/CampusPage.ets');
  assert.doesNotMatch(page, /listener\.onDataReloaded\s*\(/, '不可与 onDatasetChange 混用');
  assert.match(page, /DataOperationType\.RELOAD/, '清空重拉应使用 DataOperationType.RELOAD');
  assert.match(page, /DataOperationType\.ADD/, '分页追加应使用 DataOperationType.ADD');

  const sourceBlock = page.match(/class CampusNewsSource implements IDataSource \{[\s\S]*?\n\}/)?.[0] || '';
  assert.ok(sourceBlock, '找不到 CampusNewsSource');
  const events = [];
  const DataOperationType = { RELOAD: 'RELOAD', ADD: 'ADD' };
  const CampusNewsSource = runInNewContext(
    stripTypeScriptTypes(sourceBlock + '; CampusNewsSource;'),
    { DataOperationType, Set, articleKey: (item) => item.id || item.url || item.title || '' }
  );
  const source = new CampusNewsSource();
  source.registerDataChangeListener({
    onDataReloaded() { throw new Error('不应调用 onDataReloaded'); },
    onDatasetChange(ops) { events.push(ops); }
  });
  source.append([{ id: 'a1' }, { id: 'a2' }]);
  source.clear();
  source.append([{ id: 'b1' }]);
  assert.equal(source.totalCount(), 1);
  assert.equal(events.length, 3);
  assert.equal(events[0][0].type, 'ADD');
  assert.equal(events[1][0].type, 'RELOAD');
  assert.equal(events[2][0].type, 'ADD');
});

test('校园页 reset 清空在 try 内执行，异常时 loading 会正确复位', async () => {
  const page = await src('pages/campus/CampusPage.ets');
  const loadMethod = page.match(/  private async load\(reset: boolean\): Promise<void> \{[\s\S]*?\n  \}/)?.[0] || '';
  const clearIdx = loadMethod.indexOf('this.newsSource.clear()');
  const tryIdx = loadMethod.indexOf('try {');
  assert.ok(tryIdx >= 0 && clearIdx > tryIdx, 'newsSource.clear() 必须在 try 内，确保 finally 复位 loading');
});

test('志愿工时顶部统计使用独立 @Component + @Prop 响应式渲染，不再用按值传参的 @Builder', async () => {
  const page = await src('pages/volunteer/VolunteerPage.ets');
  assert.match(page, /struct VolunteerStatItem\s*\{[\s\S]*?@Prop value:\s*string/, '统计项必须通过 @Prop 订阅变化');
  assert.match(page, /VolunteerStatItem\(\{[\s\S]*?displayedParticipatedCount\(\)/, '已参与活动未绑定 VolunteerStatItem');
  assert.match(page, /formatHours\(this\.displayedCertifiedHours\(\)\)/, '已认证工时未格式化并绑定');
  assert.match(page, /formatHours\(this\.displayedUncertifiedHours\(\)\)/, '未认证工时未格式化并绑定');
  assert.doesNotMatch(page, /private statistic\(/, '不应保留按值传递 primitive 的 @Builder statistic');
});

test('志愿工时登录缓存按当前学号隔离，切号后不会沿用旧账号 token', async () => {
  const api = await src('net/VolunteerApi.ets');
  assert.match(api, /tokenStudentId:\s*string\s*=\s*''/, '缺少 tokenStudentId 绑定');
  assert.match(api, /currentStudentId !== VolunteerApi\.tokenStudentId/, '切换学号后未重置 volunteerToken');
});

test('双创学分自动票据遇到 retry captcha 等异常时回落页内统一身份认证与可读提示', async () => {
  const page = await src('pages/campus/InnovationCreditPage.ets');
  assert.match(page, /auth\.wust\.edu\.cn\/authserver\/login\?service=/, '缺少 CAS 页内统一认证兜底地址');
  assert.match(page, /openWebAuth\(/, '缺少页内 Web 认证兜底逻辑');
  assert.match(page, /retry captcha/, '没有处理 retry captcha 提示与兜底');
  assert.match(page, /Button\('页内认证'\)/, '错误态缺少页内认证按钮');
  assert.match(page, /ATRUST_PORTAL_URL/, '缺少 aTrust 门户兜底');
});

test('提交反馈直达移动端反馈表单，不再经过产品首页的两次跳转', async () => {
  const mine = await src('pages/mine/MinePage.ets');
  const direct = mine.match(/const FEEDBACK_URL = '([^']+)'/)?.[1];
  assert.equal(direct, 'https://support.qq.com/embed/phone/776359',
    '反馈入口应使用移动端 /embed/phone/<id> 直达反馈表单');
  assert.doesNotMatch(mine, /url: 'https:\/\/support\.qq\.com\/products\//,
    '不应再使用会先加载产品壳页再 JS 跳转的 /products 地址');
  const entry = mine.slice(mine.indexOf("item.title === '提交反馈'"));
  assert.match(entry.slice(0, 400), /url: FEEDBACK_URL/, '反馈入口没有使用直达地址');
});
