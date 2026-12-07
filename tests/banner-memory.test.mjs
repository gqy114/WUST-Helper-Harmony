// 首页轮播图内存：按显示尺寸解码、并发合并、LRU 淘汰并释放。
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { stripTypeScriptTypes } from 'node:module';
import { createContext, SourceTextModule, SyntheticModule } from 'node:vm';

const source = (path) => readFile(new URL(`../entry/src/main/ets/${path}`, import.meta.url), 'utf8');

test('BannerImageLoader 按显示尺寸解码并合并并发请求', async () => {
  const loader = await source('utils/BannerImageLoader.ets');
  assert.match(loader, /MAX_CACHE_BYTES: number = 24 \* 1024 \* 1024/, '缺少缓存上限');
  assert.match(loader, /Math\.min\(1, decodeWidth \/ size\.width, decodeHeight \/ size\.height\)/, '没有按显示尺寸解码');
  assert.match(loader, /private static readonly inflight: Map<string, Promise<image\.PixelMap \| undefined>>/, '缺少并发请求合并');
  assert.match(loader, /BannerImageLoader\.inflight\.get\(cacheKey\)/, '并发请求没有复用');
});

test('缓存超限时按 LRU 淘汰且跳过展示中的图片', async () => {
  const loader = await source('utils/BannerImageLoader.ets');
  assert.match(loader, /setActive\(keys: string\[\]\)/, '缺少展示中 URL 标记');
  assert.match(loader, /!BannerImageLoader\.isActive\(pair\[0\]\)/, '淘汰没有跳过展示中的图片');
  assert.match(loader, /victim\.pixelMap\.release\(\)/, '淘汰时没有释放 PixelMap');
  assert.match(loader, /BannerImageLoader\.totalBytes -= victim\.bytes|totalBytes - victim\.bytes/, '没有维护缓存字节数');
});

test('MainPage 传入实际显示尺寸并标记当前轮播 URL', async () => {
  const page = await source('pages/main/MainPage.ets');
  assert.match(page, /syncActiveBanner\(\)/, '没有标记当前轮播');
  assert.match(page, /BannerImageLoader\.load\(banner\.imageUrl, width, height\)/, '没有按显示尺寸加载');
  assert.match(page, /screen\.width - 32 \* screen\.densityPixels/, '宽度未按屏幕尺寸换算');
  assert.match(page, /150 \* display\.getDefaultDisplaySync\(\)\.densityPixels/, '高度未按 150vp 换算');
});

test('只加载当前横幅，未解码时用本地占位，404 错误图不解码', async () => {
  const page = await source('pages/main/MainPage.ets');
  const loader = await source('utils/BannerImageLoader.ets');
  assert.match(loader, /response\.responseCode < 200 \|\| response\.responseCode >= 300/);
  assert.match(page, /const banner = this\.activeBanner\(\)/);
  assert.match(page, /this\.pendingBannerKeys\.has\(key\)/);
  assert.match(page, /return this\.bannerPixel\(banner\) \?\?[\s\S]*?BannerImageLoader\.peek\([\s\S]*?\?\?[\s\S]*?\$r\('app\.media\.default_banner'\)/);
});

test('同一图片更换解码尺寸时只保护当前尺寸，旧尺寸按上限释放', async () => {
  const context = createContext({ console });
  const mod = new SourceTextModule(stripTypeScriptTypes(await source('utils/BannerImageLoader.ets'), {
    mode: 'transform',
  }), { context });
  const http = {
    createHttp: () => ({ request: async () => ({ responseCode: 200, result: new ArrayBuffer(10) }), destroy() {} }),
    RequestMethod: { GET: 1 }, HttpDataType: { ARRAY_BUFFER: 1 },
  };
  let released = 0;
  let releaseDecode;
  let holdDecode = false;
  const sizes = [];
  const image = { createImageSource: () => ({
    getImageInfo: async () => ({ size: { width: 1200, height: 600 } }),
    createPixelMap: async options => {
      if (holdDecode) await new Promise(resolve => { releaseDecode = resolve; });
      sizes.push([options.desiredSize.width, options.desiredSize.height]);
      return { getPixelBytesNumber: () => 9 * 1024 * 1024, release: () => released++ };
    },
    release() {},
  }) };
  await mod.link(path => {
    const [name, dependency] = path === '@kit.NetworkKit' ? ['http', http] : ['image', image];
    return new SyntheticModule([name], function () { this.setExport(name, dependency); }, { context });
  });
  await mod.evaluate();
  const loader = mod.namespace.BannerImageLoader;
  const url = 'https://example.test/banner';
  for (const width of [700, 900, 1100]) {
    loader.setActive([loader.displayKey(url, width, 300)]);
    const bitmap = await loader.load(url, width, 300);
    assert.ok(loader.owns(bitmap));
    assert.ok(loader.totalBytes <= 24 * 1024 * 1024);
  }
  assert.equal(released, 1);
  assert.deepEqual(sizes, [[600, 300], [600, 300], [600, 300]]);

  loader.setActive([900, 1100, 1200].map(width => loader.displayKey(url, width, 300)));
  assert.equal(await loader.load(url, 1200, 300), undefined);
  assert.equal(loader.cacheBytes(), 18 * 1024 * 1024);
  assert.equal(released, 2, '预算不足时只释放刚解码的图');

  holdDecode = true;
  const stale = loader.load(url, 1200, 300);
  while (!releaseDecode) await new Promise(resolve => setImmediate(resolve));
  loader.clearCache();
  assert.equal(loader.cacheBytes(), 0);
  assert.equal(released, 2, '仍在展示的图等待页面释放引用');
  holdDecode = false;
  const current = await loader.load(url, 1200, 300);
  releaseDecode();
  assert.equal(await stale, undefined);
  assert.equal(loader.peek(url, 1200, 300), current);
  assert.equal(loader.cacheBytes(), 9 * 1024 * 1024);
  assert.equal(released, 3);
});

test('连续加载十张图片时只保留当前页，缓存不超过 24MiB', async () => {
  const context = createContext({ console });
  const mod = new SourceTextModule(stripTypeScriptTypes(await source('utils/BannerImageLoader.ets'), {
    mode: 'transform',
  }), { context });
  const http = {
    createHttp: () => ({ request: async () => ({ responseCode: 200, result: new ArrayBuffer(10) }), destroy() {} }),
    RequestMethod: { GET: 1 }, HttpDataType: { ARRAY_BUFFER: 1 },
  };
  let released = 0;
  const image = { createImageSource: () => ({
    getImageInfo: async () => ({ size: { width: 1200, height: 600 } }),
    createPixelMap: async () => ({
      getPixelBytesNumber: () => 4 * 1024 * 1024, release: () => released++
    }),
    release() {},
  }) };
  await mod.link(path => {
    const [name, dependency] = path === '@kit.NetworkKit' ? ['http', http] : ['image', image];
    return new SyntheticModule([name], function () { this.setExport(name, dependency); }, { context });
  });
  await mod.evaluate();
  const loader = mod.namespace.BannerImageLoader;
  for (let i = 0; i < 10; i++) {
    const url = `https://example.test/banner-${i}`;
    loader.setActive([loader.displayKey(url, 600, 300)]);
    const bitmap = await loader.load(url, 600, 300);
    assert.ok(loader.owns(bitmap));
    assert.ok(loader.totalBytes <= 24 * 1024 * 1024, `第 ${i + 1} 张后缓存超限`);
  }
  assert.ok(released >= 4, '应淘汰至少 6 张旧图');
});

test('切回缓存图片时同步取像素，窗口变宽时新旧尺寸都受保护', async () => {
  const page = await source('pages/main/MainPage.ets');
  const loader = await source('utils/BannerImageLoader.ets');
  assert.match(loader, /static peek\(/, '缺少同步缓存读取');
  assert.match(page, /BannerImageLoader\.peek\(banner\.imageUrl, width, height\)/, '切回缓存没有首帧取图');
  assert.match(page, /keyOf\(held\)/, '窗口变宽后没有保护正在显示的旧尺寸图');
});

test('Swiper 渲染目标页早于 onChange 时直接使用缓存，不显示占位', async () => {
  const page = await source('pages/main/MainPage.ets');
  const method = page.slice(page.indexOf('  private bannerSource('), page.indexOf('  private bannerDecodeWidth('));
  const cached = {};
  const context = createContext({ BannerImageLoader: { peek: url => url === 'cached' ? cached : undefined },
    $r: () => 'placeholder' });
  const mod = new SourceTextModule(stripTypeScriptTypes('export class Page { ' + method + ' }', { mode: 'transform' }), { context });
  await mod.link(() => {});
  await mod.evaluate();
  const instance = new mod.namespace.Page();
  instance.bannerPixel = () => undefined;
  instance.bannerDecodeWidth = () => 600;
  instance.bannerDecodeHeight = () => 300;
  assert.equal(instance.bannerSource({ imageUrl: 'cached' }), cached);
  assert.equal(instance.bannerSource({ imageUrl: 'uncached' }), 'placeholder');
});
