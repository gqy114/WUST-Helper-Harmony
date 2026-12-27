// P3 审计修复回归：加载兜底、资源回收、数组校验、列表渲染键、表格 rowSpan 与死代码清理。
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { stripTypeScriptTypes } from 'node:module';
import { createContext, runInNewContext, SourceTextModule, SyntheticModule } from 'node:vm';

// Windows worktrees may check out text files with CRLF. Normalize here so the
// source assertions exercise ArkTS content rather than the checkout's EOL.
const source = async (path) => (await readFile(new URL(`../entry/src/main/ets/${path}`, import.meta.url), 'utf8'))
  .replace(/\r\n/g, '\n');

test('第二课堂缓存读取失败时仍继续拉取，不会永久转圈', async () => {
  const page = await source('pages/main/SecondClassroomPage.ets');
  assert.match(page, /this\.restoreCache\(\)\.then\(\(\) => this\.loadSummary\(false\), \(\) => this\.loadSummary\(false\)\);/);
});

test('志愿资料页会话变化提前返回也会结束 loading', async () => {
  const page = await source('pages/volunteer/VolunteerProfilePage.ets');
  const start = page.indexOf('  private async load(): Promise<void> {');
  const end = page.indexOf('\n  private draft():', start);
  assert.ok(start > 0 && end > start, '未找到 load()');
  const method = page.slice(start, end).trim();
  const P = runInNewContext(stripTypeScriptTypes(`class P {
    saving = false;
    sessionEpoch = 1;
    loading = false;
    errorMsg = '';
    studentId = '';
    hasProfile = false;
    profile = {};
    async stillCurrent(epoch, sid) { return false; }
    applyProfile() {}
    applyOptions() {}
    ${method}
  }; P;`, { mode: 'transform' }), {
    AppStorage: { getInstance: () => ({ getSessionEpoch: () => 1, getStudentId: async () => 'A' }) },
    VolunteerProfileApi: { load: async () => ({ profile: {}, options: {} }) },
    console,
  });
  const instance = new P();
  await instance.load();
  assert.equal(instance.loading, false, '会话切换后不能卡在加载态');
  assert.equal(instance.sessionEpoch, 1);
});

test('志愿资料换校区时清空旧楼层与门牌号', async () => {
  const page = await source('pages/volunteer/VolunteerProfilePage.ets');
  const start = page.indexOf('  private async changeCampus(campus: number): Promise<void> {');
  const end = page.indexOf('\n  private async changeProvince(', start);
  const method = page.slice(start, end);
  assert.match(method, /this\.dormitoryLayer = '';/);
  assert.match(method, /this\.dormitoryHouseNum = '';/);
});

test('证书保存异常路径释放 PixelMap、关闭文件并清理临时文件', async () => {
  const page = await source('pages/volunteer/VolunteerCertificatePage.ets');
  assert.match(page, /let pixelMap: image\.PixelMap \| undefined = undefined;/);
  assert.match(page, /if \(pixelMap\) await pixelMap\.release\(\)\.catch\(\(\) => \{\}\);/);
  assert.match(page, /let path: string = '';/);
  assert.match(page, /if \(path\.length > 0\) \{/, '临时文件应在 finally 中清理');
  // copyToUri：target 打开失败也要关闭 source
  const copy = page.slice(page.indexOf('  private copyToUri('), page.indexOf('  private async saveCertificate('));
  assert.match(copy, /const source = fileIo\.openSync\(sourcePath, fileIo\.OpenMode\.READ_ONLY\);/);
  const targetIndex = copy.indexOf('const target = fileIo.openSync(targetUri');
  const sourceCloseIndex = copy.lastIndexOf('fileIo.closeSync(source);');
  assert.ok(targetIndex > 0 && sourceCloseIndex > targetIndex, 'source 必须在 target 外层 finally 关闭');
});

test('社团列表与洗衣机机器列表做数组校验，畸形数据不会在渲染期抛错', async () => {
  const club = await source('pages/campus/ClubPortalPage.ets');
  assert.match(club, /if \(!data \|\| !Array\.isArray\(data\.clubs\)\) throw new Error\('社团数据格式异常，请刷新重试'\);/);
  const laundry = await source('pages/campus/LaundryPage.ets');
  assert.match(laundry, /Array\.isArray\(machines\)/, '洗衣机机器列表没有数组校验');
  assert.match(laundry, /machines\.filter\(\(name: string\): boolean => typeof name === 'string'\)/);
});

test('二手书社区帖并发查询所有板块别名并去重', async () => {
  let active = 0;
  let maxActive = 0;
  const askedTags = [];
  const context = createContext({ console, JSON, Array, Number, URL, encodeURIComponent, Promise, Set, setTimeout });
  const http = new SyntheticModule(['HttpRequest'], function () {
    this.setExport('HttpRequest', {
      async get() { return { response: { responseCode: 200 }, data: { code: 0, data: [] } }; },
      async postJson() { return { response: { responseCode: 200 }, data: { code: 0 } }; },
      async postRawJson() { return { response: { responseCode: 200 }, data: { code: 0 } }; },
    });
  }, { context });
  const storage = new SyntheticModule(['AppStorage'], function () {
    this.setExport('AppStorage', { getInstance: () => ({ getAppAuthAccessToken: async () => 'token' }) });
  }, { context });
  const wall = new SyntheticModule(
    ['CampusWallApi', 'CampusWallBookTrade', 'CampusWallPost', 'CampusWallReply', 'decodeHtmlEntities'],
    function () {
      this.setExport('CampusWallApi', {
        async list(page, tag) {
          askedTags.push(tag);
          active++;
          maxActive = Math.max(maxActive, active);
          await new Promise((resolve) => setTimeout(resolve, 15));
          active--;
          // 各别名返回同一条帖子，用于验证去重
          return [{ id: 7, title: '高等数学', content: '九成新', tag: 'book_trade' }];
        },
      });
      for (const name of ['CampusWallBookTrade', 'CampusWallPost', 'CampusWallReply']) this.setExport(name, undefined);
      this.setExport('decodeHtmlEntities', (value) => value);
    }, { context });
  const mod = new SourceTextModule(stripTypeScriptTypes(await source('net/SecondHandBookApi.ets'), { mode: 'transform' }), { context });
  await mod.link((name) => {
    if (name === './HttpRequest') return http;
    if (name === '../store/AppStorage') return storage;
    if (name === './CampusWallApi') return wall;
    throw new Error('unexpected import ' + name);
  });
  await mod.evaluate();
  const listings = await mod.namespace.SecondHandBookApi.communityFeed(2);
  assert.equal(askedTags.length, 5, '应查询全部板块别名');
  assert.ok(maxActive > 1, '多个别名应并发请求，而不是串行等待');
  assert.equal(listings.length, 1, '同一帖子被多个别名返回时按 id 去重');
});

test('校园猫列表的 ForEach key 不再包含下标', async () => {
  const page = await source('pages/campus/CampusCatPage.ets');
  assert.match(page, /\(post: CampusCatPost\) => post\.id \? `\$\{post\.id\}` : `\$\{post\.createdAt \|\| 'post'\}-\$\{post\.title \|\| post\.content \|\| ''\}`/);
});

test('培养方案表格展开 rowSpan：被跨行覆盖的列插入占位，保证列对齐', async () => {
  const page = await source('pages/campus/TrainingPlanPage.ets');
  const start = page.indexOf('  private expandTableRows(rows: TrainingPlanRow[]): TableGridCell[][] {');
  const end = page.indexOf('\n  @Builder\n  private tableBlock(', start);
  assert.ok(start > 0 && end > start, '缺少 expandTableRows');
  const method = page.slice(start, end).trim();
  const P = runInNewContext(stripTypeScriptTypes(`class P { ${method} }; P;`, { mode: 'transform' }), {});
  const instance = new P();
  const grid = instance.expandTableRows([
    { cells: [{ text: '学期', rowSpan: 3 }, { text: '课程', colSpan: 2 }] },
    { cells: [{ text: '高数' }, { text: '必修' }] },
    { cells: [{ text: '大物' }, { text: '必修' }] },
  ]);
  // 第二、三行首列是占位；列数保持 3
  assert.equal(grid.length, 3);
  assert.deepEqual(Array.from(grid[0], (item) => item.placeholder), [false, false]);
  assert.deepEqual(Array.from(grid[1], (item) => item.placeholder), [true, false, false]);
  assert.deepEqual(Array.from(grid[2], (item) => item.placeholder), [true, false, false]);
  assert.equal(grid[1][1].cell.text, '高数');
  assert.equal(grid[2][1].cell.text, '大物');
  // 没有跨行时不插占位
  const plain = instance.expandTableRows([{ cells: [{ text: 'a' }, { text: 'b' }] }]);
  assert.deepEqual(Array.from(plain[0], (item) => item.placeholder), [false, false]);
});

test('培养方案表格按展开后的行渲染，不再直接遍历原始 cells', async () => {
  const page = await source('pages/campus/TrainingPlanPage.ets');
  assert.match(page, /ForEach\(this\.expandTableRows\(rows\)/);
  assert.match(page, /if \(item\.cell\) \{/);
});

test('社区详情页删除了解码顺序相反的死代码 formattedContent', async () => {
  const page = await source('pages/campus/CampusPostDetailPage.ets');
  assert.doesNotMatch(page, /formattedContent\(/, 'formattedContent 应已删除');
  assert.doesNotMatch(page, /interface FormattedRun/, 'FormattedRun 应已删除');
  // 正文仍走统一的富文本组件
  assert.match(page, /CampusRichText\(\{ content: this\.displayMentions/);
});
