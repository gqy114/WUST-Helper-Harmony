// PR #129 评审修复回归：直播状态下课时间、AI 会话串台/重试重复、社团 Tab 刷新与申请类型、
// 饮水机输入门禁、二手书响应体校验、志愿分 Tab 错误、构建脚本与 CI 分支条件、MCP 防重入。
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { stripTypeScriptTypes } from 'node:module';
import { createContext, runInNewContext, SourceTextModule, SyntheticModule } from 'node:vm';

const root = new URL('../entry/src/main/', import.meta.url);
const source = (path) => readFile(new URL(path, root), 'utf8');
const file = (rel) => readFile(new URL(`../${rel}`, import.meta.url), 'utf8');

// ── 1. 课程直播：关闭持续显示时状态文案仍用真实下课时间 ──
async function loadLiveProgress() {
  const code = await source('ets/service/CourseLiveProgress.ts');
  const context = createContext({});
  const model = new SyntheticModule(['getTimeSlotsByCampus', 'isCourseInWeek', 'TOTAL_WEEKS'], function () {
    this.setExport('getTimeSlotsByCampus', () => [{ start: '08:20', end: '10:00', startPeriod: 1, endPeriod: 2 }]);
    this.setExport('isCourseInWeek', () => true);
    this.setExport('TOTAL_WEEKS', 25);
  }, { context });
  const mod = new SourceTextModule(stripTypeScriptTypes(code, { mode: 'transform' }), { context });
  await mod.link((name) => { assert.equal(name, '../model/CourseModel'); return model; });
  await mod.evaluate();
  return mod.namespace.findCourseLiveProgress;
}

test('关闭「上课期间持续显示」时，上课中的通知仍提示真实下课时间', async () => {
  const find = await loadLiveProgress();
  const course = { courseName: '高等数学', teacher: '张老师', location: '教一楼', dayOfWeek: 1,
    startPeriod: 1, endPeriod: 2, weekRanges: '1-16' };
  // 09:00 上课中，displayEndsAt 会截断到 08:25（上课后 5 分钟），状态文案必须是 10:00 下课
  const result = find([course], '2026-09-07', '黄家湖校区', 10, false, new Date(2026, 8, 7, 8, 24));
  assert.ok(result, '上课开始后 5 分钟内仍应展示');
  assert.match(result.status, /96 分钟后下课/, `状态应为真实下课时间，实际：${result.status}`);
  assert.match(result.status, /10:00/);
  // 超过显示窗口后不再展示
  assert.equal(find([course], '2026-09-07', '黄家湖校区', 10, false, new Date(2026, 8, 7, 8, 26)), undefined);
});

// ── 2. AI 会话 ──
async function loadAiPage(state, deps) {
  const code = await source('ets/pages/ai/AIAssistantPage.ets');
  const methods = ['newConversation', 'restoreHistory', 'persistHistory', 'clearHistory', 'ask', 'retryAnswer',
    'requestAnswer', 'apiHistory', 'lastQuestionBefore', 'scrollToBottom'];
  const body = methods.map((name) => {
    let at = code.indexOf(`  private async ${name}(`);
    if (at < 0) at = code.indexOf(`  private ${name}(`);
    assert.ok(at > 0, `缺少方法 ${name}`);
    const end = code.indexOf('\n  }', at);
    assert.ok(end > at, `${name} 未闭合`);
    return code.slice(at, end + 4);
  }).join('\n');
  const P = runInNewContext(stripTypeScriptTypes(`class P { ${body} }; P;`, { mode: 'transform' }), {
    console, Date, Math, setTimeout, promptAction: { showToast() {}, showDialog: async () => ({ index: 1 }) },
    // The extracted AI methods still use the real session guard. Provide a
    // minimal storage facade so these interaction tests do not depend on
    // ArkUI/AppStorage initialization.
    AppStorage: {
      getInstance: () => ({
        getSessionEpoch: () => 0,
        isSessionCurrent: () => true,
      }),
    },
    ...deps,
  });
  return Object.assign(new P(), {
    question: '', messages: [], loading: false, nextMessageId: 0, requestGeneration: 0,
    currentHistoryId: '', currentHistoryCreatedAt: 0, currentHistoryOwner: '',
    historyStore: deps.historyStore,
    getUIContext: () => ({ getPromptAction: () => ({
      showToast() {}, showDialog: async () => ({ index: 1 }),
    }) }),
    scrollToBottom() {},
    ...state,
  });
}

test('新建对话/恢复历史会放弃在途回答，旧回答不会串进新会话', async () => {
  const pending = Promise.withResolvers();
  const page = await loadAiPage({
    question: '旧问题',
    currentHistoryId: 's1', currentHistoryOwner: 'A', nextMessageId: 0, requestGeneration: 0,
  }, {
    AIUnavailableError: class extends Error {},
    AIApi: { chat: () => pending.promise },
    AIHistoryStore: { getInstance: () => ({ ownerId: async () => 'A', upsertForOwner: async () => true, list: async () => [] }) },
    historyStore: { ownerId: async () => 'A', upsertForOwner: async () => true, list: async () => [] },
  });
  const asking = page.ask();
  // 回答未返回前新建对话
  page.newConversation();
  pending.resolve('旧问题的回答');
  await asking;
  assert.deepEqual(Array.from(page.messages), [], '旧回答不能追加到新对话');
  assert.equal(page.loading, false);

  // 恢复历史同样作废在途回答
  const page2 = await loadAiPage({ question: '问题', requestGeneration: 0 }, {
    AIUnavailableError: class extends Error {},
    AIApi: { chat: () => pending.promise },
    AIHistoryStore: { getInstance: () => ({}) },
    historyStore: { ownerId: async () => 'A', upsertForOwner: async () => true, list: async () => [] },
  });
  const asking2 = page2.ask();
  await page2.restoreHistory({ id: 's2', createdAt: 1, messages: [{ role: 'user', text: '历史问题' }] });
  assert.equal(page2.loading, false, '恢复历史必须结束加载态');
  assert.deepEqual(Array.from(page2.messages, (m) => m.text), ['历史问题']);
  pending.resolve('迟到的回答');
  await asking2;
  assert.deepEqual(Array.from(page2.messages, (m) => m.text), ['历史问题'], '迟到回答不能写进恢复的会话');
});

test('重试失败气泡时 history 不再重复携带同一条用户问题', async () => {
  const histories = [];
  const page = await loadAiPage({}, {
    AIUnavailableError: class extends Error {},
    AIApi: { chat: async (question, history) => { histories.push({ question, history }); return '回答'; } },
    AIHistoryStore: { getInstance: () => ({}) },
    historyStore: { ownerId: async () => 'A', upsertForOwner: async () => true, list: async () => [] },
  });
  page.messages = [
    { id: 1, role: 'user', text: '问题一' },
    { id: 2, role: 'user', text: '问题二' },
    { id: 3, role: 'ai', text: '失败', failed: true, question: '问题二' },
  ];
  page.nextMessageId = 3;
  page.loading = false;
  await page.retryAnswer(3);
  assert.equal(histories.length, 1);
  assert.equal(histories[0].question, '问题二');
  const contents = Array.from(histories[0].history, (turn) => `${turn.role}:${turn.content}`);
  assert.deepEqual(contents, ['user:问题一'], '被重发的问题二不应再出现在 history 里');
});

test('AI 等待 ownerId 期间切换对话时，不应发送或写回旧问题', async () => {
  const owner = Promise.withResolvers();
  let chats = 0;
  const page = await loadAiPage({
    question: '旧问题',
    currentHistoryId: 'old-session',
    historyStore: {
      ownerId: () => owner.promise,
      upsertForOwner: async () => true,
      list: async () => [],
    },
  }, {
    AIUnavailableError: class extends Error {},
    AIApi: { chat: async () => { chats++; return '迟到回答'; } },
    historyStore: {
      ownerId: () => owner.promise,
      upsertForOwner: async () => true,
      list: async () => [],
    },
  });
  const asking = page.ask();
  page.newConversation();
  owner.resolve('student-A');
  await asking;
  assert.equal(chats, 0, '切换对话后不能继续发送旧问题');
  assert.deepEqual(Array.from(page.messages), []);
});

test('AI 重试等待 ownerId 期间切换对话时，不应重试旧问题', async () => {
  const owner = Promise.withResolvers();
  let chats = 0;
  const page = await loadAiPage({
    messages: [{ id: 1, role: 'user', text: '旧问题' }, { id: 2, role: 'ai', text: '失败', failed: true, question: '旧问题' }],
    historyStore: {
      ownerId: () => owner.promise,
      upsertForOwner: async () => true,
      list: async () => [],
    },
  }, {
    AIUnavailableError: class extends Error {},
    AIApi: { chat: async () => { chats++; return '迟到回答'; } },
    historyStore: {
      ownerId: () => owner.promise,
      upsertForOwner: async () => true,
      list: async () => [],
    },
  });
  const retrying = page.retryAnswer(2);
  page.newConversation();
  owner.resolve('student-A');
  await retrying;
  assert.equal(chats, 0, '切换对话后不能继续重试旧问题');
  assert.deepEqual(Array.from(page.messages), []);
});

test('账号会话失效后，AI 请求释放旧账号的 loading 状态', async () => {
  const page = await loadAiPage({ question: '旧问题' }, {
    AIUnavailableError: class extends Error {},
    AIApi: { chat: async () => '不应发送' },
    AppStorage: {
      getInstance: () => ({
        getSessionEpoch: () => 7,
        isSessionCurrent: () => false,
      }),
    },
    historyStore: { ownerId: async () => 'student-A', upsertForOwner: async () => true, list: async () => [] },
  });
  await page.ask();
  assert.equal(page.loading, false);
  assert.deepEqual(Array.from(page.messages), []);
});

test('清空 AI 历史会作废在途回答，迟到结果不会重新填充历史', async () => {
  const pending = Promise.withResolvers();
  let upserts = 0;
  const page = await loadAiPage({ question: '旧问题', currentHistoryId: 's1', currentHistoryOwner: 'student-A' }, {
    AIUnavailableError: class extends Error {},
    AIApi: { chat: () => pending.promise },
    historyStore: {
      ownerId: async () => 'student-A',
      upsertForOwner: async () => { upserts++; return true; },
      removeAllForOwner: async () => true,
      list: async () => [],
    },
  });
  const asking = page.ask();
  await Promise.resolve();
  await page.clearHistory();
  pending.resolve('迟到回答');
  await asking;
  assert.equal(upserts, 0);
  assert.equal(page.loading, false);
  assert.equal(page.historySessions.length, 0);
  assert.equal(page.messages.some((item) => item.text === '迟到回答'), false);
});

test('持久化历史只按发起账号写回，不退回通用 upsert', async () => {
  const page = await source('ets/pages/ai/AIAssistantPage.ets');
  assert.match(page, /this\.historyStore\.upsertForOwner\(owner, session\)/);
  assert.doesNotMatch(page, /historyStore\.upsert\(session\)/, 'persistHistory 不能退回不校验账号的 upsert');
  assert.match(page, /private async persistHistory\(owner: string, generation: number, epoch: number\)/);
  assert.match(page, /if \(generation !== this\.requestGeneration \|\| !storage\.isSessionCurrent\(epoch\)\) return;/);
  assert.match(page, /const startGeneration = this\.requestGeneration;/);
  assert.match(page, /if \(startGeneration !== this\.requestGeneration \|\| !AppStorage\.getInstance\(\)\.isSessionCurrent\(sessionEpoch\)\) \{/);
  assert.match(page, /requestAnswer\(question, \+\+this\.nextMessageId, false, history, owner, sessionEpoch\)/);
  assert.match(page, /requestAnswer\(question, id, true, history, owner, sessionEpoch\)/);
  assert.match(page, /this\.loading = true;\s*\n\s*try \{\s*\n\s*\/\/ 保持请求方法可独立测试/);
});

// ── 3. 社团空间 ──
test('社团门户：列表刷新/详情返回按当前 Tab，申请记录合并两类并按 kind 展示', async () => {
  const page = await source('ets/pages/campus/ClubPortalPage.ets');
  // 顶栏刷新和返回不再固定刷「社团广场」
  assert.match(page, /refresh: \(\) => \{ if \(this\.detail\) this\.load\(this\.detail\); else this\.loadPortalTab\(\); \}/);
  assert.match(page, /if \(this\.detail\) this\.loadPortalTab\(\);/);
  // 申请记录同时拉 claims 与 creations
  assert.match(page, /ClubSpaceApi\.applications\('claims'\)/);
  assert.match(page, /ClubSpaceApi\.applications\('creations'\)/);
  assert.match(page, /item\.kind === 'creations' \? '社团创建申请' : '负责人申请'/);
  // loadPortalTab 共用 generation 并校验数组
  assert.match(page, /const generation = \+\+this\.generation;/, '缺少 generation 防竞态');
  assert.match(page, /Array\.isArray\(clubs\)/, '我的社团缺少数组校验');
  assert.match(page, /Array\.isArray\(claims\) \|\| !Array\.isArray\(creations\)/, '申请记录缺少数组校验');
  // 院级必填学院，非院级不发送残留学院
  assert.match(page, /if \(this\.createLevel === 1 && !this\.createCollege\.trim\(\)\)/);
  assert.match(page, /college_name: level === 'college' \? this\.createCollege\.trim\(\) : ''/);
  // 关注后同步我的社团并复检会话
  assert.match(page, /this\.mineClubs = this\.mineClubs\.map\(/, '关注数没有同步到我的社团');
  assert.match(page, /if \(!storage\.isSessionCurrent\(this\.followEpoch\)\) return;/, '云端同步后没有复检会话');
});

test('社团门户：从「我的社团」详情返回会清空 detail 状态', async () => {
  const code = await source('ets/pages/campus/ClubPortalPage.ets');
  const extract = (name, asyncMethod = false) => {
    const prefix = `  private ${asyncMethod ? 'async ' : ''}${name}(`;
    const start = code.indexOf(prefix);
    assert.ok(start >= 0, `缺少方法 ${name}`);
    const end = code.indexOf('\n  }', start);
    assert.ok(end > start, `${name} 未闭合`);
    return code.slice(start, end + 4);
  };
  const P = runInNewContext(stripTypeScriptTypes(`class P { ${extract('loadPortalTab', true)} ${extract('back')} }; P;`, { mode: 'transform' }), {
    ClubSpaceApi: { mine: async () => [] },
    RouterUtil: { back() {} },
  });
  const page = Object.assign(new P(), {
    detail: { id: 7 }, portalTab: 1, generation: 0, loading: false, message: '', mineClubs: [],
  });
  page.back();
  assert.equal(page.detail, undefined, '返回我的社团列表前必须先退出详情态');
});

// ── 4. 饮水机 ──
test('饮水机：手动输入与 deviceId 分离，只有校验通过才启用启动按钮', async () => {
  const page = await source('ets/pages/main/WaterDispenserPage.ets');
  assert.match(page, /@State private qrInput: string = '';/);
  assert.match(page, /text: this\.qrInput/);
  assert.match(page, /const raw: string = this\.qrInput\.trim\(\);/);
  assert.doesNotMatch(page, /text: this\.deviceId\b/, '输入框不能再直接绑定 deviceId');
  assert.match(page, /if \(this\.loading\) return;\s*\n\s*this\.loading = true;/, 'connectDevice 缺少防重入');
  assert.match(page, /\.enabled\(!this\.loading\)/, '连接期间按钮没有禁用');
});

test('饮水机：设备类型解析回退 device.dtype，并排除 null/布尔/空串', async () => {
  const code = await source('ets/utils/WaterDispenserQr.ets');
  const context = createContext({ JSON, Number, decodeURIComponent, console });
  const mod = new SourceTextModule(stripTypeScriptTypes(code)); 
  await mod.link(() => { throw new Error('unexpected import'); });
  await mod.evaluate();
  const parse = mod.namespace.parseWaterDispenserDeviceType;
  const wrap = (dev) => JSON.stringify({ code: 0, data: { dev } });
  assert.equal(parse(wrap({ bm: {}, dtype: 5 })), 5, 'bm 无 dtype 时应回退 device.dtype');
  assert.equal(parse(wrap({ bm: { dtype: 8 } })), 8);
  assert.equal(parse(wrap({ dtype: '5' })), 5);
  assert.equal(parse(wrap({ dtype: null })), undefined);
  assert.equal(parse(wrap({ dtype: '' })), undefined);
  assert.equal(parse(wrap({ dtype: false })), undefined);
  assert.equal(parse(wrap({ bm: { dtype: null }, dtype: 5 })), 5);
  assert.equal(parse(wrap({ dtype: 0 })), 0, '0 是合法数字但会被 isWaterDispenserType 拒绝');
});

// ── 5. 二手书响应体 ──
test('二手书读接口：非对象响应体（HTML/空）不能被当成空列表', async () => {
  const code = await source('ets/net/SecondHandBookApi.ets');
  assert.match(code, /private static ensureRead\(status: number, body: Object \| string \| undefined, fallback: string\)/);
  assert.match(code, /if \(!body \|\| typeof body !== 'object'\) throw new Error\(fallback\);/);
  assert.equal((code.match(/ensureRead\(response\.response\.responseCode, response\.data, /g) || []).length, 3,
    'feed/categories/majors 都应传入整个响应体');
});

// ── 6. 构建脚本与 CI ──
test('构建脚本在 PowerShell 5.1 下不被 hvigor 的 stderr 提示打断', async () => {
  const script = await file('scripts/build-hap.ps1');
  assert.match(script, /function Invoke-Hvigor\(\[string\[\]\]\$Arguments\)/);
  assert.match(script, /\$ErrorActionPreference = 'Continue'/);
  assert.match(script, /\$ErrorActionPreference = \$previous/);
  assert.match(script, /& \$hvigor @Arguments 1>\$null 2>\$null/, '停止守护进程的输出应静默丢弃');
  assert.match(script, /& \$hvigor @Arguments \| Out-Host/, '构建日志应实时输出且不进入函数返回值');
  assert.match(script, /\$exitCode = \[int\]\$LASTEXITCODE\s*\n\s*return \$exitCode/);
  assert.doesNotMatch(script, /return \$LASTEXITCODE/, '函数不能直接返回可能被输出污染的全局变量');
  assert.match(script, /\$buildExit = Invoke-Hvigor @\('assembleHap'/);
  assert.doesNotMatch(script, /\$LASTEXITCODE -ne 0\) \{\s*\n\s*throw "Hvigor build failed with exit code \$LASTEXITCODE\./, '仍用全局 LASTEXITCODE 判定');
});

test('CI 构建任务不再硬编码临时分支', async () => {
  const workflow = await file('.github/workflows/pr-checks.yml');
  assert.doesNotMatch(workflow, /refs\/heads\/fix\/p3-audit/, 'CI 不应绑定临时分支');
  assert.match(workflow, /github\.ref == 'refs\/heads\/main'/);
});
// ── 7. 次要项 ──
test('设置页取消测试版密钥会把开关复位并在关闭时收起输入框', async () => {
  const page = await source('ets/pages/profile/SettingsPage.ets');
  assert.match(page, /private async cancelBetaInput\(\): Promise<void> \{/);
  assert.match(page, /this\.betaEnabled = await BetaUpdateService\.isEnabled\(\);/);
  assert.match(page, /Button\('取消'\)\.layoutWeight\(1\)\.onClick\(\(\) => \{ this\.cancelBetaInput\(\); \}\)/);
  assert.match(page, /this\.showBetaInput = false;\s*\n\s*this\.betaKey = '';\s*\n\s*BetaUpdateService\.disable\(\);/);
});

test('设置页填写测试版密钥前不显示下载地址入口', async () => {
  const page = await source('ets/pages/profile/SettingsPage.ets');
  assert.match(page, /if \(this\.betaEnabled && !this\.showBetaInput\) this\.navItem\('打开测试版下载地址'/);
});

test('成绩换算：不通过与「通过」一致从平均分剔除', async () => {
  const page = await source('ets/pages/campus/grade/ChartStatisticsPage.ets');
  assert.match(page, /if \(grade\.indexOf\('不通过'\) >= 0\) return -1;/);
  assert.doesNotMatch(page, /indexOf\('不及格'\) >= 0 \|\| grade\.indexOf\('不通过'\) >= 0\) return 40/);
});

test('移除实验课时保留用户自定义课程（archives 分支同样跳过）', async () => {
  const store = await source('ets/store/AppStorage.ts');
  assert.match(store, /if \(!this\.isPhysicalExperimentCourse\(courses\[j\]\) \|\| courses\[j\]\.isCustom === true\) kept\.push\(courses\[j\]\);/);
});

test('冷启动预取写入使用缓存标记守卫，避免覆盖首屏手动保存', async () => {
  const prefetch = await source('ets/service/LaunchPrefetchService.ets');
  assert.match(prefetch, /const expectedMarker = storage\.getCourseCacheMarker\(\);/);
  assert.match(prefetch, /setCurrentCoursesIfMarker\(list, expectedMarker, 'mine', writeMarker\)/);
  assert.match(prefetch, /if \(!written\) \{\s*\n\s*console\.info\(TAG, 'user course change detected, discard prefetch'\);/);
  const store = await source('ets/store/AppStorage.ts');
  assert.match(store, /expectedArchive: string = 'mine', marker\?: string\): Promise<boolean>/);
  assert.match(store, /this\.courseCacheMarker = marker !== undefined \? marker : `refresh_\$\{Date\.now\(\)\}`;/);
});

test('MCP 撤销入口防重入，响应体校验对象', async () => {
  const page = await source('ets/pages/profile/McpKeyPage.ets');
  assert.match(page, /private revoking: boolean = false;/);
  assert.match(page, /if \(this\.loading \|\| this\.revoking\) return;/);
  const api = await source('ets/net/McpKeyApi.ets');
  assert.match(api, /if \(!body \|\| typeof body !== 'object'\) throw new Error\('MCP 密钥响应格式异常'\);/);
});
