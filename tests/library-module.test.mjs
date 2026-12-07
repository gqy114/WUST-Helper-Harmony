// 图书馆模块：接口筛选逻辑、收藏存储与页面接线测试。
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { stripTypeScriptTypes } from 'node:module';
import { createContext, SourceTextModule, SyntheticModule } from 'node:vm';

const root = '../entry/src/main/ets';
const source = (path) => readFile(new URL(path, import.meta.url), 'utf8');

const response = (data, code = 0, status = 200) => ({ data: { code, data }, response: { responseCode: status } });

async function loadApi(client = {}, storage = {}) {
  const code = stripTypeScriptTypes(await source(`${root}/net/LibraryApi.ets`), { mode: 'transform' });
  const context = createContext({ console, JSON, Array, Date, Number, String, isNaN });
  const http = new SyntheticModule(['HttpRequest', 'RequestResult'], function () {
    this.setExport('RequestResult', undefined);
    this.setExport('HttpRequest', { request: async () => response(null), ...client });
  }, { context });
  const model = new SyntheticModule(['LibraryLoanItem'], function () {
    this.setExport('LibraryLoanItem', undefined);
  }, { context });
  const app = new SyntheticModule(['AppStorage'], function () {
    this.setExport('AppStorage', {
      getInstance: () => ({ getSessionEpoch: () => 1, isSessionCurrent: epoch => epoch === 1,
        getStudentId: async () => 'test-account', getPassword: async () => ' test-password ',
        getIsLogin: async () => true, ...storage }),
    });
  }, { context });
  const mod = new SourceTextModule(code, { context });
  await mod.link((name) => {
    if (name === './HttpRequest') return http;
    if (name === '../model/LibraryLoanModel') return model;
    if (name === '../store/AppStorage') return app;
    throw new Error(`Unexpected import: ${name}`);
  });
  await mod.evaluate();
  return mod.namespace;
}

test('首页推荐只保留 show=1 且有图片/链接的条目', async () => {
  const api = await loadApi();
  const items = [
    { id: 2, pictureLink: 'a.jpg', articleLink: 'https://a', show: 1 },
    { id: 3, pictureLink: 'b.jpg', articleLink: 'https://b', show: 1 },
    { id: 22, pictureLink: 'c.jpg', articleLink: 'https://c', show: 0 },
    { id: 23, show: 1 },
  ];
  const visible = api.visibleHomeArticles(items);
  assert.deepEqual(Array.from(visible, (item) => item.id), [2, 3]);
});

test('活动资讯只保留 show=1 且有标题或链接的条目', async () => {
  const api = await loadApi();
  const rows = [
    { id: 12, title: '认识一下吧', tag: '活动', show: 1 },
    { id: 11, title: '隐藏条目', tag: '活动', show: 0 },
    { id: 5, title: '国庆开放安排', tag: '通知', show: 1 },
    { id: 9, show: 1 },
  ];
  assert.deepEqual(Array.from(api.visibleArticles(rows), (row) => row.id), [12, 5]);
});

test('标签与资源分组标题按后端取值映射', async () => {
  const api = await loadApi();
  assert.equal(api.articleTagLabel('活动'), '活动');
  assert.equal(api.articleTagLabel('讲座'), '讲座');
  assert.equal(api.articleTagLabel('通知'), '通知');
  assert.equal(api.articleTagLabel(''), '通知');
  assert.equal(api.articleTagLabel('其他'), '其他');
  assert.equal(api.resourceTypeLabel(1), '中文资源');
  assert.equal(api.resourceTypeLabel(2), '外文资源');
  assert.equal(api.resourceTypeLabel(3), '开放资源');
  assert.equal(api.resourceTypeLabel(4), '智能服务');
  assert.equal(api.resourceTypeLabel(9), '其他资源');
});

async function loadFavorites(initialRaw = '[]', options = {}) {
  const { delayedRead = false, studentId = '', token = 'wh_at_test' } = options;
  const code = stripTypeScriptTypes(await source(`${root}/store/LibraryFavorites.ets`), { mode: 'transform' });
  const store = new Map();
  // AppStorage 的 setSettingString 会再包一层 JSON，和真实存储保持一致。
  store.set('libraryFavorites', JSON.stringify(JSON.stringify(initialRaw)));
  const storage = {
    getStudentId: async () => studentId,
    getAppAuthAccessToken: async () => token,
    getSettingString: async (key, def) => {
      if (delayedRead) {
        // 模拟磁盘读取慢：页面刚打开、收藏还没读完时用户就点了收藏。
        await new Promise((resolve) => setTimeout(resolve, 10));
      }
      const raw = store.has(key) ? store.get(key) : JSON.stringify(def);
      try {
        return JSON.parse(raw);
      } catch {
        return def;
      }
    },
    setSettingString: async (key, value) => { store.set(key, JSON.stringify(value)); },
    getSettingBool: async (key, def) => {
      const raw = store.has(key) ? store.get(key) : JSON.stringify(def);
      try {
        return JSON.parse(raw) === true;
      } catch {
        return def;
      }
    },
    setSettingBool: async (key, value) => { store.set(key, JSON.stringify(value)); },
  };
  const context = createContext({ console, JSON, Array });
  const app = new SyntheticModule(['AppStorage'], function () {
    this.setExport('AppStorage', { getInstance: () => storage });
  }, { context });
  const mod = new SourceTextModule(code, { context });
  await mod.link((name) => {
    if (name === './AppStorage') return app;
    throw new Error(`Unexpected import: ${name}`);
  });
  await mod.evaluate();
  return { favorites: mod.namespace.LibraryFavorites.getInstance(), store };
}

test('收藏只使用本机存储，不发任何网络请求', async () => {
  const { favorites } = await loadFavorites([], { studentId: '', token: 'stale_token' });
  const item = { kind: 'article', id: 12, title: '本地收藏', link: 'https://a', tag: '活动' };

  assert.equal(await favorites.toggle(item), true);
  assert.equal(favorites.has('article', 12), true);
});

test('收藏可添加、可取消，并立即写入 preferences', async () => {
  const { favorites, store } = await loadFavorites();
  const item = { kind: 'article', id: 12, title: '认识一下吧', link: 'https://a', tag: '活动' };

  assert.equal(await favorites.toggle(item), true, '第一次应是收藏');
  assert.equal(favorites.has('article', 12), true);
  assert.deepEqual(JSON.parse(JSON.stringify(await favorites.list())), [item]);
  assert.match(store.get('libraryFavorites'), /认识一下吧/);

  assert.equal(await favorites.toggle(item), false, '再点一次应取消收藏');
  assert.equal(favorites.has('article', 12), false);
  assert.deepEqual(Array.from(await favorites.list()), []);
});

test('旧收藏还没读完就添加新收藏，不会覆盖原有收藏', async () => {
  const existing = { kind: 'resource', id: 3, title: '知网', link: 'https://x', tag: '资源' };
  const { favorites, store } = await loadFavorites([existing], { delayedRead: true });
  // 不等 list()：直接收藏，模拟「刚打开页面就点收藏」。
  assert.equal(await favorites.toggle({ kind: 'article', id: 12, title: '新收藏', link: 'https://a', tag: '活动' }), true);
  const saved = JSON.parse(JSON.parse(store.get('libraryFavorites')));
  assert.deepEqual(saved.map((item) => item.id).sort((a, b) => a - b), [3, 12], '旧收藏不能被覆盖');
});

test('连续快速点收藏，写入按顺序生效', async () => {
  const { favorites, store } = await loadFavorites();
  const first = favorites.toggle({ kind: 'article', id: 1, title: '一', link: 'https://1', tag: '通知' });
  const second = favorites.toggle({ kind: 'article', id: 2, title: '二', link: 'https://2', tag: '通知' });
  assert.deepEqual([await first, await second], [true, true]);
  const saved = JSON.parse(JSON.parse(store.get('libraryFavorites')));
  assert.deepEqual(saved.map((item) => item.id).sort((a, b) => a - b), [1, 2]);
});

test('加载时过滤非法收藏记录，重复项只保留一次', async () => {
  const { favorites } = await loadFavorites([
    { kind: 'article', id: 1, title: '有效', link: 'https://a', tag: '通知' },
    { kind: '', id: 2, title: '无 kind', link: '', tag: '' },
    { kind: 'resource', id: 0, title: '无 id', link: '', tag: '' },
  ]);
  const list = await favorites.list();
  assert.deepEqual(Array.from(list, (item) => item.id), [1]);
});

test('Go 图书馆 API 对齐搜索参数、详情与首页内容接口', async () => {
  const calls = [];
  const { LibraryApi } = await loadApi({
    request: async (url, method, options) => {
      const parsed = new URL(url);
      assert.equal(parsed.origin, 'https://port.happylandmc.cc:52145');
      assert.equal(method, 'GET');
      assert.equal(options.secure, true);
      const path = parsed.pathname.replace('/Library/Support', '');
      calls.push(path);
      if (path === '/search') {
        assert.deepEqual(Object.fromEntries(parsed.searchParams), { keyword: '计算机 & 图书', page: '2', field: 'all' });
        return response({ dataList: [{ bibId: 'book-1', title: '计算机' }], actualTotal: 40, limit: 15 });
      }
      if (path === '/book/detail') {
        assert.equal(parsed.searchParams.get('bibId'), 'book-1');
        return response({
          infos: { data: { map: { baseInfo: { map: { title: '计算机', author: '作者' } },
            detailInfo: { map: { '出版发行项': '<span>出版社</span>' } } } } },
          douban: { data: { imageUrl: '//img9.doubanio.com/example.jpg' } },
          holdings: { data: { holdings: '[{"locationName":"青山馆","barCode":"5678"}]' } },
        });
      }
      if (path === '/notices') return response({ id: 4 });
      if (path === '/resources') {
        assert.equal(parsed.searchParams.get('resourceType'), '0');
        return response({ rows: [{ id: 3 }] });
      }
      if (path === '/home-articles') return response([{ id: 2, show: 1, pictureLink: 'https://example.test/a' }]);
      return response({ rows: [{ id: 1, show: 1, title: '活动' }] });
    },
  });
  const results = await LibraryApi.search('计算机 & 图书', 2);
  assert.equal(results.hasMore, true);
  const detail = await LibraryApi.detail(results.books[0]);
  assert.equal(detail.bookNameAndAuth, '计算机 / 作者');
  assert.equal(detail.publisher, '出版社');
  assert.equal(detail.list[0].locationName, '青山馆');
  assert.match(detail.imgUrl, /Library\/Support\/resource\?url=https/);
  assert.equal((await LibraryApi.latestNotice()).id, 4);
  assert.equal((await LibraryApi.homeArticles())[0].id, 2);
  assert.equal((await LibraryApi.articles())[0].id, 1);
  assert.equal((await LibraryApi.resources(0))[0].id, 3);
  assert.deepEqual(calls, ['/search', '/book/detail', '/notices', '/home-articles', '/activity-articles', '/resources']);
});

test('图书馆并发查询共享登录，401 只恢复一次并通过专用令牌续借', async () => {
  let logins = 0;
  const { LibraryApi } = await loadApi({
    postJson: async (url, body, _headers, timeout, secure) => {
      assert.match(url, /Library\/Support\/login$/);
      assert.equal(body.username, 'test-account');
      assert.equal(body.password, ' test-password ');
      assert.equal(secure, true);
      assert.equal(timeout, 90_000);
      return response('library-token-' + ++logins);
    },
    request: async (url, method, options) => {
      const parsed = new URL(url);
      const token = options.headers['X-Library-Token'];
      assert.equal(options.headers.Authorization, undefined);
      assert.equal(options.secure, true);
      if (token === 'library-token-1') return response(null, 401, 401);
      assert.equal(token, 'library-token-2');
      if (parsed.pathname.endsWith('/patron')) {
        return response({ displayName: '读者', idCode: '123', maxLoanCount: 10 });
      }
      if (parsed.pathname.endsWith('/overdue')) {
        assert.equal(parsed.searchParams.get('beforeDays'), '7');
        return response({ items: [{ title: '到期图书', barCode: 'xy&1', bibNo: 567 }] });
      }
      if (parsed.pathname.endsWith('/renew')) {
        assert.equal(parsed.searchParams.get('barCode'), 'xy&1');
        assert.equal(method, 'GET');
      }
      if (parsed.pathname.endsWith('/history')) {
        assert.deepEqual(Object.fromEntries(parsed.searchParams), { currentPage: '2', pageSize: '20' });
      }
      return response([]);
    },
  });
  const [patron, expiring] = await Promise.all([LibraryApi.getReaderInfo(), LibraryApi.getExpiringLoans()]);
  assert.equal(patron.data.name, '读者');
  assert.equal(patron.data.maxLoanCount, 10);
  assert.equal(expiring.data[0].bibNo, '567');
  assert.equal(logins, 2);
  assert.equal((await LibraryApi.renew(expiring.data[0].barCode)).code, 0);
  await LibraryApi.getHistory(2, 20);
  assert.equal(logins, 2);
});

test('切号后丢弃旧图书馆登录结果，新账号只读到自己的借阅', async () => {
  let account = 'A';
  let epoch = 1;
  let releaseA;
  let loginAStarted;
  const started = new Promise(resolve => { loginAStarted = resolve; });
  const { LibraryApi } = await loadApi({
    postJson: async (_url, body) => {
      if (body.username === 'A') {
        loginAStarted();
        await new Promise(resolve => { releaseA = resolve; });
      }
      return response('token-' + body.username);
    },
    request: async (_url, _method, options) => {
      assert.equal(options.headers['X-Library-Token'], 'token-B');
      return response([{ title: 'B 的图书' }]);
    },
  }, {
    getSessionEpoch: () => epoch,
    isSessionCurrent: value => value === epoch,
    getStudentId: async () => account,
  });
  const old = LibraryApi.getLoanList();
  await started;
  account = 'B';
  epoch++;
  assert.equal((await LibraryApi.getLoanList()).data[0].title, 'B 的图书');
  releaseA();
  assert.match((await old).msg, /账号已切换/);
  assert.equal((await LibraryApi.getLoanList()).data[0].title, 'B 的图书');
});

test('馆藏、借阅历史和书籍详情可从现有图书馆入口到达', async () => {
  const page = await source(root + '/pages/library/LibraryPage.ets');
  const borrowing = await source(root + '/pages/library/LibraryBorrowingPage.ets');
  const catalog = await source(root + '/pages/library/LibraryCatalogPage.ets');
  assert.match(page, /pages\/library\/LibraryCatalogPage/);
  assert.match(borrowing, /pages\/library\/LibraryHistoryPage/);
  assert.match(catalog, /pages\/library\/LibraryBookDetailPage/);
  assert.match(page, /LibraryFavorites\.getInstance\(\)/);
  for (const title of ['我的收藏', '公告通知', '首页推荐', '活动资讯', '资源导航']) {
    assert.match(page, new RegExp("'" + title + "'"));
  }
});
