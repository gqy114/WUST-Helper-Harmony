import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { stripTypeScriptTypes } from 'node:module';
import { test } from 'node:test';
import { runInNewContext } from 'node:vm';

// 执行页面中的真实方法，替换 ArkUI 和网络依赖。
async function loadPage(path, methods, state, dependencies) {
  const source = await readFile(new URL(`../entry/src/main/ets/pages/${path}`, import.meta.url), 'utf8');
  const code = methods.map((method) => {
    const declaration = new RegExp(`^  (?:private )?(?:async )?${method}\\([\\s\\S]*?^  \\}`, 'm');
    const match = source.match(declaration);
    assert.ok(match, `缺少页面方法 ${method}`);
    return match[0];
  }).join('\n');
  const Page = runInNewContext(stripTypeScriptTypes(`(class { ${code} })`), {
    promptAction: { showToast() {} },
    // AIAssistantPage now guards asynchronous writes with the active account
    // session epoch. Keep extracted-method tests independent from the full
    // ArkUI runtime while providing the same storage contract.
    AppStorage: {
      getInstance: () => ({
        getSessionEpoch: () => 0,
        isSessionCurrent: () => true,
      }),
    },
    ...dependencies,
  });
  return Object.assign(new Page(), state);
}

async function campusPage({ detail = async () => ({ id: 12, tag: 'wall' }), select, upload } = {}) {
  const replies = [];
  const page = await loadPage('campus/CampusPostDetailPage.ets',
    ['load', 'canAttachReplyImage', 'chooseReplyImages', 'removeReplyImage', 'replyToSelected', 'submitReply'],
    { postId: 12, post: {}, loadedPostId: 0, detailLoadSequence: 0, replyText: '', replyImages: [], loading: true },
    {
      getContext() {},
      CommunityNavigationStore: { getInstance: () => ({ markCampusPostUpdated() {} }) },
      CommunityImageService: { select, uploadAll: upload },
      CampusWallApi: {
        detail,
        async reply(postId, text, urls) { replies.push([postId, text, Array.from(urls)]); },
      },
    });
  return { page, replies };
}

test('图片上传完成才发送，期间锁定草稿并使用点击时的文字和图片', async () => {
  const upload = Promise.withResolvers();
  const { page, replies } = await campusPage({
    upload(_context, images) {
      assert.deepEqual(Array.from(images), ['local-a']);
      return upload.promise;
    },
  });
  await page.load();
  page.replyImages = ['local-a'];
  page.replyText = ' 原始草稿 ';
  const sending = page.submitReply();
  page.replyToSelected();
  page.removeReplyImage('local-a');
  await page.submitReply();
  assert.equal(page.replyText, ' 原始草稿 ');
  assert.deepEqual(page.replyImages, ['local-a']);
  assert.equal(replies.length, 0);
  upload.resolve(['remote-a']);
  await sending;
  assert.deepEqual(replies, [[12, '原始草稿', ['remote-a']]]);
  assert.equal(page.sending, false);
  assert.equal(page.replyImages.length, 0);
});

test('登录帮助期间只缓存迟到的公告，关闭帮助后仍可手动打开', async () => {
  const request = Promise.withResolvers();
  const page = await loadPage('login/LoginPage.ets',
    ['loadLoginNotices', 'openLoginNotices', 'openLoginHelp', 'onBackPress'],
    { isPageAlive: true, noticeRequest: 0, noticeAutoAllowed: true },
    { HomeContentApi: { preLoginNotices: () => request.promise } });
  const loading = page.loadLoginNotices();
  page.openLoginHelp();
  request.resolve([{ title: '公告' }]);
  await loading;
  assert.equal(page.helpOpen, true);
  assert.equal(page.noticeOpen, false);
  assert.equal(page.loginNotices.length, 1);
  assert.equal(page.onBackPress(), true);
  page.openLoginNotices();
  assert.equal(page.noticeOpen, true);
  assert.equal(page.helpOpen, false);
});

test('AI 探活不能覆盖更新的聊天状态，离页后的回答不写回', async () => {
  const probe = Promise.withResolvers();
  const late = Promise.withResolvers();
  let calls = 0;
  const page = await loadPage('ai/AIAssistantPage.ets',
    ['ask', 'checkStatus', 'requestAnswer', 'aboutToDisappear'],
    { question: '问题一', messages: [], nextMessageId: 0, requestGeneration: 0, scrollToBottom() {} },
    { AIApi: { status: () => probe.promise, chat: () => ++calls === 1 ? Promise.resolve('已回答') : late.promise } });
  const status = page.checkStatus();
  await page.ask();
  probe.resolve({ available: false });
  await status;
  assert.equal(page.serviceAvailable, true);
  page.question = '第二问';
  const answer = page.ask();
  page.aboutToDisappear();
  late.resolve('不应显示');
  await answer;
  assert.equal(page.loading, false);
  assert.equal(page.messages.some(item => item.text === '不应显示'), false);
});

test('上传失败保留文字和图片，恢复发送状态', async () => {
  const { page, replies } = await campusPage({ upload: async () => { throw new Error('offline'); } });
  await page.load();
  page.replyText = '待发送';
  page.replyImages = ['local-a'];
  await page.submitReply();
  assert.equal(page.replyText, '待发送');
  assert.deepEqual(page.replyImages, ['local-a']);
  assert.equal(page.uploadingReplyImages, false);
  assert.equal(page.sending, false);
  assert.equal(replies.length, 0);
});

test('只有已确认的校园墙或失物招领可以选图，其他板块可正常发送纯文字', async () => {
  for (const tag of [undefined, 'new_board', 'book_trade', 'help', 'team', 'wall', 'lost_found']) {
    let picks = 0;
    let uploads = 0;
    const { page, replies } = await campusPage({
      detail: async () => ({ id: 12, tag }),
      select: async () => { picks++; return []; },
      upload: async () => { uploads++; return []; },
    });
    await page.chooseReplyImages();
    assert.equal(picks, 0);
    await page.load();
    await page.chooseReplyImages();
    if (tag === 'wall' || tag === 'lost_found') {
      assert.equal(picks, 1);
      continue;
    }
    assert.equal(picks, 0);
    page.replyText = '纯文字';
    page.replyImages = ['leftover'];
    await page.submitReply();
    assert.equal(replies.length, 0);
    assert.equal(uploads, 0);
    page.removeReplyImage('leftover');
    await page.submitReply();
    assert.deepEqual(replies, [[12, '纯文字', []]]);
  }
});

test('帖子切换后丢弃迟到的选图结果', async () => {
  const picker = Promise.withResolvers();
  const { page } = await campusPage({ select: () => picker.promise });
  await page.load();
  const picking = page.chooseReplyImages();
  page.postId = 13;
  picker.resolve(['stale']);
  await picking;
  assert.equal(page.replyImages.length, 0);
  assert.equal(page.pickingReplyImages, false);
});

test('详情返回空对象或错误 id 时不能标记为已加载，避免对错误帖子回复', async () => {
  for (const detail of [async () => ({}), async () => ({ id: 99, tag: 'wall' })]) {
    const { page } = await campusPage({ detail });
    await page.load();
    assert.equal(page.loadedPostId, 0, '空/错 id 详情不应视为加载成功');
    assert.equal(page.canAttachReplyImage(), false);
  }
  const { page } = await campusPage({ detail: async () => ({ id: 12, tag: 'wall' }) });
  await page.load();
  assert.equal(page.loadedPostId, 12);
  assert.equal(page.canAttachReplyImage(), true);
});

test('重试较早的 AI 失败消息只替换对应气泡，保留新草稿及消息顺序', async () => {
  class AIUnavailableError extends Error {}
  const calls = [];
  const page = await loadPage('ai/AIAssistantPage.ets', ['ask', 'retryAnswer', 'requestAnswer'],
    { question: '问题一', messages: [], nextMessageId: 0, requestGeneration: 0, scrollToBottom() {} },
    {
      AIUnavailableError,
      AIApi: {
        async chat(question) {
          calls.push(question);
          if (calls.length !== 4) throw new AIUnavailableError(`失败 ${calls.length}`);
          return '问题一的回答';
        },
      },
    });
  await page.ask();
  assert.equal(page.question, '');
  assert.equal(page.messages[0].role, 'user');
  page.question = '问题二';
  await page.ask();
  const originalIds = Array.from(page.messages, (message) => message.id);
  const failedId = originalIds[1];
  page.question = '尚未发送的草稿';
  await page.retryAnswer(failedId);
  assert.equal(page.messages[1].text, '失败 3');
  assert.equal(page.loading, false);
  await page.retryAnswer(failedId);
  assert.deepEqual(calls, ['问题一', '问题二', '问题一', '问题一']);
  assert.deepEqual(Array.from(page.messages, (message) => message.id), originalIds);
  assert.deepEqual(Array.from(page.messages, (message) => message.text),
    ['问题一', '问题一的回答', '问题二', '失败 2']);
  assert.equal(page.question, '尚未发送的草稿');
  assert.equal(page.messages[1].failed, undefined);
  assert.equal(page.messages[3].failed, true);
  assert.equal(page.loading, false);
});
