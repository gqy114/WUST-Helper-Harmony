import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { stripTypeScriptTypes } from 'node:module';
import { createContext, SourceTextModule, SyntheticModule } from 'node:vm';

const source = (path) => readFile(new URL(`../entry/src/main/ets/${path}`, import.meta.url), 'utf8');

test('Bug 1: 学生评价顶部统计不再使用按值传参的多参数 @Builder stat', async () => {
  const page = await source('pages/campus/TeachingEvaluationPage.ets');
  assert.doesNotMatch(page, /private stat\(value: number, label: string\)/);
  assert.match(page, /Text\(String\(this\.courses\.length\)\)/);
  assert.match(page, /Text\(String\(pendingEvaluationCount\(this\.courses\)\)\)/);
  assert.match(page, /Text\(`共 \$\{this\.courses\.length\} 门`\)/);
});

test('Bug 2: 容灾备用节点升级为 HTTPS 52145，异常提示转为中文且无明文硬编码', async () => {
  const http = await source('net/HttpRequest.ts');
  assert.match(http, /'https:\/\/lyzyy\.love:8081',\s*\r?\n\s*'https:\/\/port\.happylandmc\.cc:52145'/);
  assert.match(http, /:\(\?:52144\|52145\)/);
  assert.doesNotMatch(http, /sensitive request requires https backend/);
  assert.doesNotMatch(http, /all backend nodes unavailable/);

  for (const path of [
    'net/TrainingPlanApi.ets',
    'net/CultivationPlanApi.ets',
    'net/ApiService.ts',
    'net/CampusNewsApi.ets',
  ]) {
    const code = await source(path);
    assert.doesNotMatch(code, /http:\/\/port\.happylandmc\.cc:52144/, `${path} 仍存在明文 52144`);
  }
});

test('Bug 3: 学校校历使用二进制解码 PixelMap 并按宽高比渲染', async () => {
  const page = await source('pages/campus/SchoolCalendarPage.ets');
  assert.match(page, /HttpDataType\.ARRAY_BUFFER/);
  assert.match(page, /image\.createImageSource\(body\)/);
  assert.match(page, /\.aspectRatio\(/);
  assert.match(page, /releasePixelMap\(\)/);
});

test('Bug 4: 奖学金计算器移除假课并按学期筛选与条目 id 操作', async () => {
  const page = await source('pages/campus/grade/ScholarshipCalculatorPage.ets');
  assert.doesNotMatch(page, /高等数学A\(一\)/);
  assert.doesNotMatch(page, /changeWeight\(course\.name/);
  assert.match(page, /applyTermFilter\(/);
  assert.match(page, /getCachedGrades\(\)/);
  assert.match(page, /changeWeight\(course\.id/);
});

test('Bug 5: 社团门户筛选 Select 绑定当前选中文字 .value()', async () => {
  const page = await source('pages/campus/ClubPortalPage.ets');
  assert.match(page, /\.selected\(this\.type\)\.value\(/);
  assert.match(page, /\.selected\(this\.level\)\.value\(/);
});

test('Bug 6: 二手书脱敏学号、修正适用专业、相对资源地址补全与 404 容错', async () => {
  const detail = await source('pages/campus/SecondHandBookDetailPage.ets');
  assert.doesNotMatch(detail, /this\.book\.category \|\| this\.listing\.major/);
  assert.doesNotMatch(detail, /this\.listing\.realName \|\| this\.listing\.sellerId/);
  assert.match(detail, /Number\(this\.listing\.price \|\| 0\)\.toFixed\(2\)/);

  const api = await source('net/SecondHandBookApi.ets');
  assert.match(api, /private static fullAssetUrl\(/);
  assert.match(api, /item\.bookCover = SecondHandBookApi\.fullAssetUrl\(item\.bookCover\)/);
  assert.match(api, /当前书籍暂不支持留言，请点击“联系卖家”沟通/);
});

test('Bug 7: 社区 7 个页面筛选白色面板本体不再绑定关闭手势', async () => {
  for (const path of [
    'pages/campus/SecondHandBookPage.ets',
    'pages/campus/CampusCatPage.ets',
    'pages/campus/CampusWallPage.ets',
    'pages/campus/CampusHelpPage.ets',
    'pages/campus/CampusLostPage.ets',
    'pages/campus/CampusMatchPage.ets',
    'pages/campus/CampusPage.ets',
  ]) {
    const page = await source(path);
    assert.doesNotMatch(page, /TapGesture\(\)\.onAction\(\(\) => this\.closeFilter\(\)\)/, `${path} 仍绑定关闭手势`);
    assert.doesNotMatch(page, /TapGesture\(\)\.onAction\(\(\) => this\.cancelMajorPicker\(\)\)/, `${path} 仍绑定取消手势`);
  }
});

test('Bug 8: 多页面弹层与菜单拦截系统返回键', async () => {
  for (const path of [
    'pages/campus/grade/GradePage.ets',
    'pages/course/CoursePage.ets',
    'pages/campus/CampusPostDetailPage.ets',
    'pages/campus/SecondHandBookDetailPage.ets',
  ]) {
    const page = await source(path);
    assert.match(page, /onBackPress\(\): boolean/, `${path} 缺少 onBackPress`);
  }
  const main = await source('pages/main/MainPage.ets');
  assert.match(main, /this\.courseBackHandler\?\.\(\)/);
});

test('Bug 9 & 10 & 11-16 & P3: 关键修复回归断言', async () => {
  const course = await source('pages/course/CoursePage.ets');
  assert.doesNotMatch(course, /new Date\(2025, 8, 1\)/);

  const login = await source('pages/login/LoginPage.ets');
  assert.match(login, /WordBreak\.BREAK_ALL/);
  assert.match(login, /loginNoticeSeenSig/);
  assert.match(login, /Copyright ©2015-\$\{new Date\(\)\.getFullYear\(\)\}/);
  assert.match(login, /登录服务暂时不可用/);

  assert.match(await source('pages/course/ScheduleSetting.ets'), /Text\('课表设置'\)/);
  assert.match(await source('pages/course/BackgroundSetting.ets'), /Text\('背景与字体'\)/);
  assert.match(await source('pages/volunteer/VolunteerPage.ets'), /\.layoutWeight\(1\)\.height\(56\)/);
  assert.match(await source('pages/main/SecondClassroomPage.ets'), /this\.isPageActive/);
  assert.match(await source('pages/campus/CampusMatchPage.ets'), /this\.isPageActive/);
  assert.match(await source('pages/countdown/CountdownPage.ets'), /不要舍近求远/);
  assert.match(await source('pages/mine/MinePage.ets'), /Text\('退出登录'\)/);
  assert.match(await source('pages/main/HomeNoticePage.ets'), /isIosOnlyNotice/);
});

test('Bug 15a: BannerImageLoader 永久屏蔽 404/410 图片，clearFailures 仅清临时失败', async () => {
  const context = createContext({ console, Date, Map, Set, Math });
  const mod = new SourceTextModule(stripTypeScriptTypes(await source('utils/BannerImageLoader.ets'), {
    mode: 'transform',
  }), { context });
  let calls = 0;
  const http = {
    createHttp: () => ({
      request: async () => {
        calls++;
        return { responseCode: 404, result: new ArrayBuffer(0) };
      },
      destroy() {},
    }),
    RequestMethod: { GET: 1 },
    HttpDataType: { ARRAY_BUFFER: 1 },
  };
  const image = { createImageSource: () => { throw new Error('should not decode'); } };
  await mod.link(path => {
    const [name, dep] = path === '@kit.NetworkKit' ? ['http', http] : ['image', image];
    return new SyntheticModule([name], function () { this.setExport(name, dep); }, { context });
  });
  await mod.evaluate();
  const loader = mod.namespace.BannerImageLoader;
  const deadUrl = 'https://example.test/missing.png';
  assert.equal(await loader.load(deadUrl, 360, 150), undefined);
  assert.equal(loader.isPermanentlyFailed(deadUrl), true);
  assert.equal(calls, 1);
  loader.clearFailures();
  assert.equal(await loader.load(deadUrl, 360, 150), undefined);
  assert.equal(calls, 1);
});

async function loadHttpModule(respond) {
  const context = createContext({ console, Date, Map, Set, Math, JSON, URL, encodeURIComponent, Object, Array, Number, String, Error, Promise });
  const httpStub = {
    createHttp: () => ({
      request: async (url, options) => respond(url, options),
      destroy() {},
    }),
    RequestMethod: { GET: 'GET', POST: 'POST', PUT: 'PUT' },
    HttpDataType: { STRING: 'STRING', ARRAY_BUFFER: 'ARRAY_BUFFER' },
  };
  const appStorageStub = {
    getInstance: () => ({
      getSettingBool: async () => false,
      getSettingBoolean: async () => false,
      getSettingString: async () => '',
    }),
  };
  const mod = new SourceTextModule(stripTypeScriptTypes(await source('net/HttpRequest.ts'), {
    mode: 'transform',
  }), { context });
  await mod.link(path => {
    if (path === '@kit.NetworkKit') {
      return new SyntheticModule(['http'], function () { this.setExport('http', httpStub); }, { context });
    }
    return new SyntheticModule(['AppStorage'], function () { this.setExport('AppStorage', appStorageStub); }, { context });
  });
  await mod.evaluate();
  return { context, HttpRequest: mod.namespace.HttpRequest };
}

test('PR130 #1: 找回密码 captcha 固定 52145，503 时不切换 8081 且不改全局首选节点', async () => {
  const requested = [];
  const { context, HttpRequest } = await loadHttpModule(async (url) => {
    requested.push(url);
    return { responseCode: 503, result: JSON.stringify({ code: 503, message: 'service unavailable' }) };
  });
  const mod = new SourceTextModule(stripTypeScriptTypes(await source('net/PasswordRecoveryApi.ets'), {
    mode: 'transform',
  }), { context });
  await mod.link(() => new SyntheticModule(['HttpRequest', 'RequestResult'], function () {
    this.setExport('HttpRequest', HttpRequest);
    this.setExport('RequestResult', undefined);
  }, { context }));
  await mod.evaluate();
  await assert.rejects(() => mod.namespace.PasswordRecoveryApi.captcha(), /service unavailable/);
  assert.deepEqual(requested, ['https://port.happylandmc.cc:52145/UnderGraduate/Support/passwordRecovery/captcha']);
  assert.equal(HttpRequest.getPreferredBackendBase(), 'https://lyzyy.love:8081');
});

test('PR130 #2: 预登录公告请求 52145 返回 200 或 503 均不改变全局首选节点', async () => {
  for (const status of [200, 503]) {
    const requested = [];
    const { context, HttpRequest } = await loadHttpModule(async (url) => {
      requested.push(url);
      return {
        responseCode: status,
        result: JSON.stringify(status === 200 ? { code: 200, data: [{ newsid: 1, title: '通知', content: '内容' }] } : { code: 503 }),
      };
    });
    const mod = new SourceTextModule(stripTypeScriptTypes(await source('net/HomeContentApi.ets'), {
      mode: 'transform',
    }), { context });
    await mod.link(path => {
      if (path === './HttpRequest') {
        return new SyntheticModule(['HttpRequest'], function () { this.setExport('HttpRequest', HttpRequest); }, { context });
      }
      if (path === './CampusNewsApi') {
        return new SyntheticModule(['CampusNewsApi'], function () { this.setExport('CampusNewsApi', {}); }, { context });
      }
      return new SyntheticModule(['AppStorage'], function () { this.setExport('AppStorage', {}); }, { context });
    });
    await mod.evaluate();
    const notices = await mod.namespace.HomeContentApi.preLoginNotices();
    assert.deepEqual(requested, ['https://port.happylandmc.cc:52145/operationLog/list/preLoginButAndroid']);
    assert.equal(notices.length, status === 200 ? 1 : 0);
    assert.equal(HttpRequest.getPreferredBackendBase(), 'https://lyzyy.love:8081');
  }
});

test('PR130 #3 & #6: 登录页不再改写密码错误提示，公告清理保留后续分句且空结果回退原文', async () => {
  const login = await source('pages/login/LoginPage.ets');
  assert.doesNotMatch(login, /并非您的密码问题/);
  assert.match(login, /const isCredentialError = \/密码\|口令/);
  assert.match(login, /this\.handleLoginFail\(sid, rawMsg, true\)/);

  const match = login.match(/private sanitizeNoticeContent\(content: string\): string \{[\s\S]*?\r?\n  \}/);
  assert.ok(match, '未找到 sanitizeNoticeContent');
  const fnCode = stripTypeScriptTypes(`class T { ${match[0]} }`, { mode: 'transform' });
  const context = createContext({ String });
  const mod = new SourceTextModule(`export ${fnCode}`, { context });
  await mod.link(() => { throw new Error('unexpected import'); });
  await mod.evaluate();
  const helper = new mod.namespace.T();

  const kept = helper.sanitizeNoticeContent('如果遇到失败可以用底部的检查更新尝试更新，如果最新版依然失败可以加群寻求帮助！');
  assert.equal(kept, '如果最新版依然失败可以加群寻求帮助！');
  assert.equal(helper.sanitizeNoticeContent('请点击底部检查更新。'), '请点击底部检查更新。');
});

test('PR130 #4: 二手书详情卖家与回复脱敏 displayName 等于学号或纯长数字的情况', async () => {
  const detail = await source('pages/campus/SecondHandBookDetailPage.ets');
  const formatMatch = detail.match(/private formatPersonName\([\s\S]*?\r?\n  \}/);
  const sellerMatch = detail.match(/private sellerName\(\): string \{[\s\S]*?\r?\n  \}/);
  const replyMatch = detail.match(/private openReplyTo\(reply: SecondhandReply\): void \{[\s\S]*?\r?\n  \}/);
  assert.ok(formatMatch && sellerMatch && replyMatch, '未找到二手书姓名脱敏方法');
  assert.doesNotMatch(replyMatch[0], /formatPersonName/, 'openReplyTo 需保持自包含以兼容现有提取测试');

  const clsCode = stripTypeScriptTypes(
    `class T { listing = {}; replyTargetName = ''; replyTargetExcerpt = ''; replyOpen = false; ${formatMatch[0]} ${sellerMatch[0]} ${replyMatch[0]} }`,
    { mode: 'transform' }
  );
  const context = createContext({ String, Array, RegExp });
  const mod = new SourceTextModule(`export ${clsCode}`, { context });
  await mod.link(() => { throw new Error('unexpected import'); });
  await mod.evaluate();
  const page = new mod.namespace.T();

  page.listing = { sellerId: '202512345678', displayName: '202512345678' };
  assert.equal(page.sellerName(), '2025****5678');

  page.listing = { sellerId: '202512345678', displayName: '202599998888', realName: '小明' };
  assert.equal(page.sellerName(), '小明');

  page.openReplyTo({ studentId: '202512345678', displayName: '202512345678', content: '还在吗' });
  assert.equal(page.replyTargetName, '2025****5678');

  page.openReplyTo({ studentId: '202512345678', displayName: '小明', content: '还在' });
  assert.equal(page.replyTargetName, '小明');
});

test('PR130 #5: 二手书 mergeListing 允许 0 元价格覆盖旧价格，缺失价格时保留旧价格', async () => {
  const api = await source('net/SecondHandBookApi.ets');
  const context = createContext({ console, Date, Map, Set, Math, JSON, Object, Array, Number, String, Error, Promise });
  const mod = new SourceTextModule(stripTypeScriptTypes(api, { mode: 'transform' }), { context });
  await mod.link(path => {
    if (path === './HttpRequest') {
      return new SyntheticModule(['HttpRequest', 'RequestResult'], function () {
        this.setExport('HttpRequest', {});
        this.setExport('RequestResult', undefined);
      }, { context });
    }
    if (path === './CampusWallApi') {
      return new SyntheticModule(['CampusWallApi', 'CampusWallPost', 'CampusWallBookTrade', 'CampusWallReply', 'decodeHtmlEntities'], function () {
        this.setExport('CampusWallApi', {});
        this.setExport('CampusWallPost', undefined);
        this.setExport('CampusWallBookTrade', undefined);
        this.setExport('CampusWallReply', undefined);
        this.setExport('decodeHtmlEntities', (s) => s);
      }, { context });
    }
    return new SyntheticModule(['AppStorage'], function () { this.setExport('AppStorage', {}); }, { context });
  });
  await mod.evaluate();
  const mergeListing = mod.namespace.SecondHandBookApi.mergeListing;

  assert.equal(mergeListing({ id: 1, price: 10 }, { id: 1, price: 0 }).price, 0);
  assert.equal(mergeListing({ id: 1, price: 10 }, { id: 1, price: '0.00' }).price, 0);
  assert.equal(mergeListing({ id: 1, price: 10 }, { id: 1, note: '仅补备注' }).price, 10);
});

test('PR130 #7: 学校校历回调绑定加载 generation，旧图不能释放新图', async () => {
  const page = await source('pages/campus/SchoolCalendarPage.ets');
  assert.match(page, /private imageGeneration: number = -1;/);
  assert.match(page, /this\.imageGeneration = gen;/);
  assert.match(page, /generation === this\.loadGeneration/);
  assert.match(page, /generation === this\.imageGeneration/);
  assert.match(page, /if \(!this\.isPageActive \|\| generation !== this\.loadGeneration/);
});
