// 校园 WiFi 返回：页面是路由栈根页面（应用恢复/直达打开）时回主页，而不是直接退回手机桌面。
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { stripTypeScriptTypes } from 'node:module';
import { createContext, SourceTextModule, SyntheticModule } from 'node:vm';

const source = (path) => readFile(new URL(`../entry/src/main/ets/${path}`, import.meta.url), 'utf8');

async function loadRouterUtil(state) {
  const calls = [];
  const router = {
    getState: () => {
      if (state.throwOnGetState) throw new Error('router not ready');
      return { index: state.index, name: 'pages/campus/CampusWifiPage', path: 'pages/campus/CampusWifiPage' };
    },
    back: () => calls.push(['back']),
    replaceUrl: (options) => calls.push(['replaceUrl', options]),
    pushUrl: (options) => calls.push(['pushUrl', options]),
  };
  const context = createContext({ console });
  const arkUi = new SyntheticModule(['router'], function () {
    this.setExport('router', router);
  }, { context });
  const code = stripTypeScriptTypes((await source('utils/RouterUtil.ts')).replace(/^\uFEFF/, ''), { mode: 'transform' });
  const mod = new SourceTextModule(code, { context });
  await mod.link((name) => {
    assert.equal(name, '@kit.ArkUI');
    return arkUi;
  });
  await mod.evaluate();
  return { RouterUtil: mod.namespace.RouterUtil, calls };
}

test('路由栈有上一页时 RouterUtil.back 正常后退', async () => {
  const { RouterUtil, calls } = await loadRouterUtil({ index: 2 });
  assert.equal(RouterUtil.canGoBack(), true);
  RouterUtil.back();
  assert.deepEqual(calls, [['back']]);
});

test('根页面时 RouterUtil.back 改为替换到主页，不再退出应用', async () => {
  const { RouterUtil, calls } = await loadRouterUtil({ index: 1 });
  assert.equal(RouterUtil.canGoBack(), false);
  RouterUtil.back();
  assert.equal(calls.length, 1);
  assert.equal(calls[0][0], 'replaceUrl');
  assert.equal(calls[0][1].url, 'pages/main/MainPage');
});

test('读取路由状态失败时按根页面处理，仍回主页', async () => {
  const { RouterUtil, calls } = await loadRouterUtil({ index: 1, throwOnGetState: true });
  assert.equal(RouterUtil.canGoBack(), false);
  RouterUtil.back();
  assert.equal(calls.length, 1);
  assert.equal(calls[0][0], 'replaceUrl');
  assert.equal(calls[0][1].url, 'pages/main/MainPage');
});

test('校园 WiFi 顶栏与系统返回都走根页面兜底', async () => {
  const page = await source('pages/campus/CampusWifiPage.ets');
  assert.match(page, /import \{ RouterUtil \} from '\.\.\/\.\.\/utils\/RouterUtil'/, '未引入 RouterUtil');
  assert.match(page, /if \(!this\.onBackPress\(\)\) RouterUtil\.back\(\)/, '顶栏返回箭头未使用根页面兜底');
  assert.doesNotMatch(page, /router\.back\(\)/, '页面仍直接调用 router.back()');
  const onBack = page.match(/onBackPress\(\): boolean \{[\s\S]*?\n  \}/)?.[0];
  assert.ok(onBack, '缺少 onBackPress');
  assert.match(onBack, /if \(RouterUtil\.canGoBack\(\)\) return false;/, '有上一页时应交给系统正常返回');
  assert.match(onBack, /RouterUtil\.back\(\);[\s\S]*return true;/, '根页面时应用兜底返回并消费事件');
});

test('共用实心顶栏的校园工具页同样接入根页面兜底', async () => {
  for (const file of ['CampusMapPage.ets']) {
    const page = await source(`pages/campus/${file}`);
    assert.match(page, /if \(!this\.onBackPress\(\)\) RouterUtil\.back\(\)/, `${file} 顶栏返回未兜底`);
    assert.doesNotMatch(page, /router\.back\(\)/, `${file} 仍直接调用 router.back()`);
  }
  const club = await source('pages/campus/ClubPortalPage.ets');
  assert.match(club, /else RouterUtil\.back\(\);/, '社团门户返回未兜底');
  // 洗衣机页已改为自定义绿色顶栏：返回改走 RouterUtil，系统返回在根页面也要兜底。
  const laundry = await source('pages/campus/LaundryPage.ets');
  assert.doesNotMatch(laundry, /router\.back\(\)/, '洗衣机页仍直接调用 router.back()');
  assert.match(laundry, /RouterUtil\.back\(\);/, '洗衣机页返回未兜底');
  const laundryBack = laundry.match(/onBackPress\(\): boolean \{[\s\S]*?\n  \}/)?.[0];
  assert.ok(laundryBack, '洗衣机页缺少 onBackPress');
  assert.match(laundryBack, /RouterUtil\.canGoBack\(\)\) return false;/, '洗衣机页有上一页时应交给系统正常返回');
  assert.match(laundryBack, /RouterUtil\.back\(\);\s*return true;/, '洗衣机页根页面时应兜底回主页');
});
