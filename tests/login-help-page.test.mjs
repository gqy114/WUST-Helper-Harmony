// 登录帮助：入口直接打开原生页，页面配色/按钮/文案与登录流程保持一致。
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';

const login = () => readFile(new URL('../entry/src/main/ets/pages/login/LoginPage.ets', import.meta.url), 'utf8');
const help = () => readFile(new URL('../entry/src/main/ets/pages/login/LoginHelpPage.ets', import.meta.url), 'utf8');
const pages = async () =>
  JSON.parse(await readFile(new URL('../entry/src/main/resources/base/profile/main_pages.json', import.meta.url), 'utf8'));

test('登录页两处帮助入口都指向原生帮助页', async () => {
  const source = await login();
  const hits = source.match(/RouterUtil\.push\('pages\/login\/LoginHelpPage'\)/g) || [];
  assert.equal(hits.length, 2, '登录页与错误弹窗应各有一处原生帮助入口');
  assert.doesNotMatch(source, /URL_HELP/, '登录页仍残留旧的帮助地址常量');
  assert.doesNotMatch(source, /RouterUtil\.push\('pages\/common\/WebPage', \{ title: '帮助'/, '帮助入口还在跳 WebPage');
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

test('主按钮使用品牌绿，不用系统默认蓝', async () => {
  const source = await help();
  assert.match(source, /\.backgroundColor\(C_THEME\)/, '主按钮没有使用品牌绿');
  assert.match(source, /const C_THEME = '#1ec98d';/, '品牌绿取值与登录页不一致');
});

test('帮助文案覆盖锁定、研究生与校外验证分支', async () => {
  const source = await help();
  assert.match(source, /账号已被锁定/, '缺少账号锁定说明');
  assert.match(source, /研究生/, '没有区分研究生登录方式');
  assert.match(source, /aTrust/, '研究生登录未说明 aTrust 网关');
  assert.match(source, /手机验证码/, '校外验证分支与实际弹窗不一致');
  assert.match(source, /648599822/, '缺少用户群号');
  assert.match(source, /找回本科生教务密码/, '缺少找回密码入口');
});
