// 登录帮助：入口直接打开原生页，页面配色/按钮/文案与登录流程保持一致。
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { stripTypeScriptTypes } from 'node:module';
import { runInNewContext } from 'node:vm';

const login = () => readFile(new URL('../entry/src/main/ets/pages/login/LoginPage.ets', import.meta.url), 'utf8');
const help = () => readFile(new URL('../entry/src/main/ets/pages/login/LoginHelpPage.ets', import.meta.url), 'utf8');
const pages = async () =>
  JSON.parse(await readFile(new URL('../entry/src/main/resources/base/profile/main_pages.json', import.meta.url), 'utf8'));

test('登录页两处帮助入口都指向原生帮助页', async () => {
  const source = await login();
  for (const label of ['登录遇到问题？', '寻求帮助']) {
    const start = source.indexOf("Text('" + label + "')");
    assert.ok(start >= 0, label);
    const click = source.slice(start).match(/\.onClick\(\(\) => (\{[\s\S]*?\})\)/)?.[1];
    assert.ok(click, label);
    const events = [];
    runInNewContext('(function () ' + click + ').call(dialog)', {
      RouterUtil: { push: route => events.push(route) },
      dialog: { onClose: () => events.push('close') },
    });
    assert.deepEqual(events, label === '寻求帮助'
      ? ['close', 'pages/login/LoginHelpPage'] : ['pages/login/LoginHelpPage']);
  }
});

test('帮助页已注册到 main_pages.json', async () => {
  const list = await pages();
  assert.ok(list.src.includes('pages/login/LoginHelpPage'), '帮助页未注册路由');
  assert.ok(list.src.includes('pages/profile/QQGroupPage'), '用户群页面未注册，加群入口会失效');
});

test('帮助页底色与卡片区分开，避免卡片看不出来', async () => {
  const source = await help();
  assert.match(source, /const C_PAGE_BG = '#f5f5f5';/, '页面底色不是浅灰');
  assert.match(source, /\.backgroundColor\(C_PAGE_BG\)/, '根容器没有使用页面底色');
  assert.match(source, /\.padding\(16\)\s*\.backgroundColor\(Color\.White\)/, '卡片不是白色底，和页面底色同色');
  assert.doesNotMatch(source, /sys\.color\.(background_primary|comp_background_primary)/,
    '又用回了与登录流程不一致的系统色');
});

test('帮助按钮文字与背景的对比度达到 4.5 比 1', async () => {
  const source = await help();
  const color = name => source.match(new RegExp("const " + name + " = '#([a-f0-9]{6})'"))?.[1];
  const luminance = hex => {
    const channels = hex.match(/../g).map(value => parseInt(value, 16) / 255)
      .map(value => value <= 0.04045 ? value / 12.92 : ((value + 0.055) / 1.055) ** 2.4);
    return channels[0] * 0.2126 + channels[1] * 0.7152 + channels[2] * 0.0722;
  };
  for (const [text, background] of [
    ['C_PRIMARY_LABEL', 'C_THEME'], ['C_THEME_TEXT', 'C_THEME_SOFT'], ['C_THEME_TEXT', 'C_PAGE_BG'],
  ]) {
    const levels = [luminance(color(text)), luminance(color(background))].sort((a, b) => b - a);
    assert.ok((levels[0] + 0.05) / (levels[1] + 0.05) >= 4.5, text);
  }
});

test('帮助文案覆盖锁定、研究生与校外验证分支', async () => {
  const source = await help();
  assert.match(source, /账号锁定提醒/, '缺少账号锁定说明');
  assert.match(source, /研究生/, '没有区分研究生登录方式');
  assert.match(source, /aTrust/, '研究生登录未说明 aTrust 网关');
  assert.match(source, /手机验证码/, '校外验证分支与实际弹窗不一致');
  assert.match(source, /数盾OTP/, '缺少安全令牌操作指引');
  assert.match(source, /找回本科生教务密码/, '缺少找回密码入口');
});

test('在线帮助启动浏览器失败会提示，连续点击不会重复发起，失败后可重试', async () => {
  const source = await help();
  const method = source.match(/  private async openOnlineHelp\(\): Promise<void> \{[\s\S]*?\n  \}/)?.[0];
  assert.ok(method);
  const faq = source.match(/const ONLINE_FAQ = '(.*?)'/)?.[1];
  const toasts = [];
  const requests = [];
  let finish;
  const browser = new Promise((_, reject) => { finish = reject; });
  const open = runInNewContext(
    stripTypeScriptTypes('new class { openingBrowser = false; ' + method + ' }', { mode: 'transform' }),
    {
      TAG: 'LoginHelpPage', ONLINE_FAQ: faq, console: { warn() {} },
      getContext: () => ({ startAbility: want => {
        requests.push(want);
        return requests.length === 1 ? browser : Promise.resolve();
      } }),
      promptAction: { showToast: toast => toasts.push(toast.message) },
    },
  );
  const first = open.openOnlineHelp();
  await open.openOnlineHelp();
  assert.equal(requests.length, 1);
  assert.equal(requests[0].uri, 'https://support.qq.com/product/275699/faqs-more');
  finish(new Error('browser unavailable'));
  await first;
  assert.deepEqual(toasts, ['无法打开浏览器，请稍后重试']);
  await open.openOnlineHelp();
  assert.equal(requests.length, 2);
});
