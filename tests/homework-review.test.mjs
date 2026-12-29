import assert from 'node:assert/strict';
import { createCipheriv, createDecipheriv, randomBytes } from 'node:crypto';
import { access, mkdtemp, open, readFile, rename, rm, unlink } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { stripTypeScriptTypes } from 'node:module';
import { test } from 'node:test';
import { createContext, runInNewContext, SourceTextModule, SyntheticModule } from 'node:vm';

async function load(path, imports) {
  const source = await readFile(new URL('../entry/src/main/ets/' + path, import.meta.url), 'utf8');
  const context = createContext({ console, setTimeout, $r: name => name });
  const module = new SourceTextModule(stripTypeScriptTypes(source, { mode: 'transform' }), { context });
  await module.link(name => {
    const binding = imports[name];
    assert.ok(binding, name);
    return new SyntheticModule(Object.keys(binding), function () {
      for (const [key, value] of Object.entries(binding)) this.setExport(key, value);
    }, { context });
  });
  await module.evaluate();
  return module.namespace;
}

test('智慧树卡片进入登录页并支持作业同步', async () => {
  const { HOMEWORK_PLATFORMS, PLATFORM_ZHIHUISHU, findPlatform } = await load('model/HomeworkModels.ets', {});
  const source = await readFile(new URL('../entry/src/main/ets/pages/homework/HomeworkPage.ets', import.meta.url), 'utf8');
  const methods = ['platformState', 'onPlatformTap', 'launchPlatformLogin'].map(name => {
    const match = source.match(new RegExp(`^  private ${name}\\([\\s\\S]*?^  \\}`, 'm'));
    assert.ok(match, name);
    return match[0];
  }).join('\n');
  const routes = [];
  const Page = runInNewContext(stripTypeScriptTypes(`(class { ${methods} })`), {
    findPlatform, findPlatformState: () => null, router: { pushUrl: route => routes.push(route) },
  });
  const page = new Page();
  page.activeAccount = () => true;
  page.store = {
    loadCookies: async () => ({}),
    isCurrent: () => true,
    hasRequiredCookies: () => false,
  };
  const spec = findPlatform(PLATFORM_ZHIHUISHU);
  page.onPlatformTap(spec);
  await new Promise(resolve => setImmediate(resolve));

  assert.equal(routes.length, 1);
  assert.equal(routes[0].url, 'pages/homework/HomeworkLoginPage');
  assert.equal(routes[0].params.platformId, spec.id);
  assert.equal(spec.supported, true);
  assert.equal(spec.websiteOnly, undefined);
  assert.equal(new URL(spec.loginUrl).origin, 'https://login.zhihuishu.com');
  assert.ok(HOMEWORK_PLATFORMS.filter(platform => platform.supported).includes(spec));
});

test('作业筛选标签按完成状态计数，搜索和类型切换时仍显示各类总数', async () => {
  const source = await readFile(new URL('../entry/src/main/ets/pages/homework/HomeworkPage.ets', import.meta.url), 'utf8');
  const methods = ['kindCount', 'matchesStatus'].map(name => {
    const match = source.match(new RegExp(`^  private ${name}\\([\\s\\S]*?^  \\}`, 'm'));
    assert.ok(match, name);
    return match[0];
  }).join('\n');
  const { isExamTask } = await load('model/HomeworkModels.ets', {});
  const Page = runInNewContext(stripTypeScriptTypes(`(class { ${methods} })`), {
    KIND_ALL: 0, STATUS_PENDING: 1, STATUS_DONE: 2, isExamTask,
  });
  const page = new Page();
  page.snapshot = { items: [
    { kind: 'work', completed: false },
    { kind: 'exam', completed: false },
    { kind: 'exam', completed: true },
  ] };
  page.kindFilter = 2;
  page.searchQuery = '未匹配的搜索词';
  assert.deepEqual([0, 1, 2].map(kind => page.kindCount(kind)), [3, 1, 2]);
  page.statusFilter = 1;
  assert.deepEqual([0, 1, 2].map(kind => page.kindCount(kind)), [2, 1, 1]);
  page.statusFilter = 2;
  assert.deepEqual([0, 1, 2].map(kind => page.kindCount(kind)), [1, 0, 1]);
});

test('作业凭据只保留必需字段，长 Cookie 加密存盘，切号后旧任务不能写入', async () => {
  let epoch = 0;
  let sid = 'A';
  const prefs = new Map();
  const vault = new Map();
  const model = await load('model/HomeworkModels.ets', {});
  const files = new Map();
  const app = {
    getSessionEpoch: () => epoch,
    isSessionCurrent: value => value === epoch,
    getStudentId: async () => sid,
    getIsLogin: async () => Boolean(sid),
    getSettingString: async key => prefs.get(key) ?? '',
    setSettingString: async (key, value) => prefs.set(key, value),
  };
  const { HomeworkStore } = await load('service/HomeworkStore.ets', {
    '../store/AppStorage': { AppStorage: { getInstance: () => app } },
    '../store/CredentialVault': { CredentialVault: {
      read: async key => vault.get(key) ?? '',
      write: async (key, value) => value ? vault.set(key, value) : vault.delete(key),
    } },
    '../net/DeviceLoginCrypto': {
      randomBytes,
      base64Encode: value => Buffer.from(value).toString('base64'),
      base64Decode: value => Buffer.from(value, 'base64'),
      async aesGcmEncrypt(key, nonce, aad, value) {
        const cipher = createCipheriv('aes-256-gcm', key, nonce).setAAD(Buffer.from(aad));
        return Buffer.concat([cipher.update(value), cipher.final(), cipher.getAuthTag()]);
      },
      async aesGcmDecrypt(key, nonce, aad, data) {
        const decipher = createDecipheriv('aes-256-gcm', key, nonce).setAAD(Buffer.from(aad));
        decipher.setAuthTag(data.subarray(-16));
        return Buffer.concat([decipher.update(data.subarray(0, -16)), decipher.final()]).toString();
      },
    },
    '../model/HomeworkModels': model,
    './homework/HomeworkSnapshotFiles': { HomeworkSnapshotFiles: {
      read: async key => files.get(key) ?? null,
      write: async (key, content) => files.set(key, content),
    } },
  });
  const store = HomeworkStore.getInstance();
  const a = await store.currentAccount();
  const cookie = 'fixture-cookie-'.repeat(120);
  await Promise.all([
    store.saveCookies(a, 'pta', { PTASession: 'older' }),
    store.saveCookies(a, 'pta', { PTASession: cookie, extra: 'discard' }),
  ]);
  assert.match(prefs.get('homeworkCookies:A:pta'), /^v1:/);
  assert.doesNotMatch(prefs.get('homeworkCookies:A:pta'), /fixture-cookie|discard/);
  assert.equal(vault.get('homeworkCookies:A:pta').length, 44);
  assert.deepEqual(Object.entries(await store.loadCookies(a, 'pta')), [['PTASession', cookie]]);
  store.queueSync(a, 'pta');
  sid = 'B';
  epoch++;
  const b = await store.currentAccount();
  assert.deepEqual(Array.from(store.takePendingSync(b)), []);
  await store.mergeImport(a, 'pta', { platformId: 'pta', connected: true }, [],
    [{ platformId: 'pta', title: 'old' }]);
  await store.saveCookies(a, 'pta', {});
  assert.equal(files.size, 0);
  assert.deepEqual(Object.entries(await store.loadCookies(b, 'pta')), []);
  const tasks = [{ platformId: 'pta', courseId: 'x', itemId: '1', title: '作业' },
    { platformId: 'pta', courseId: 'x', itemId: '1', title: '作业' }];
  const first = await store.mergeImport(b, 'pta', { platformId: 'pta', connected: true, workCount: 99 }, [], tasks);
  assert.equal(first.items.length, 1);
  assert.equal(first.platforms[0].workCount, 1);
  assert.equal(first.platforms[0].pendingCount, 1);
  await assert.rejects(store.mergeImport(b, 'pta', { platformId: 'pta', connected: true }, [], []), /已保留/);
  const expired = await store.markPlatformExpired(b, 'pta');
  assert.equal(expired.items.length, 1);
  assert.equal(expired.platforms[0].connected, false);
  assert.equal(expired.platforms[0].workCount, 1);
  store.queueSync(b, 'pta');
  store.queueSync(b, 'chaoxing');
  store.queueSync(b, 'pta');
  assert.deepEqual(Array.from(store.takePendingSync(b)), ['pta', 'chaoxing']);
  assert.deepEqual(Array.from(store.takePendingSync(b)), []);

  await store.saveCookies(b, 'pta', { PTASession: 'second-account' });
  sid = '';
  epoch++;
  await store.clearAccountCredentials('B');
  assert.equal(await store.currentAccount(), null);
  assert.equal(prefs.get('homeworkCookies:B:pta'), '');
  assert.equal(vault.has('homeworkCookies:B:pta'), false);
  assert.ok(vault.has('homeworkCookies:A:pta'));
  assert.equal(files.has('B'), true);
});

test('学习平台网络层仅跟随同平台 HTTPS 跳转', async () => {
  const calls = [];
  const { HomeworkHttp } = await load('net/HomeworkHttp.ets', {
    '@kit.ArkTS': { url: { URL } },
    '../service/homework/ImportTypes': { MOBILE_USER_AGENT: 'fixture' },
    '@kit.NetworkKit': { http: {
      RequestMethod: { GET: 'GET', POST: 'POST' }, HttpDataType: { STRING: 'string' },
      createHttp: () => ({
        destroy() {},
        async request(target, options) {
          calls.push({ target, options });
          if (target.endsWith('/begin')) return { responseCode: 302, header: { location: '/continue' } };
          if (target.endsWith('/offsite')) {
            return { responseCode: 302, header: { location: 'https://example.test/next' } };
          }
          return { responseCode: 200, result: 'ok' };
        },
      }),
    } },
  });
  const session = new HomeworkHttp({ PTASession: 'fixture' }, 'pintia.cn');
  assert.equal((await session.get('https://pintia.cn/begin')).body, 'ok');
  await assert.rejects(session.get('https://pintia.cn/offsite'));
  assert.deepEqual(calls.map(call => call.target), [
    'https://pintia.cn/begin', 'https://pintia.cn/continue', 'https://pintia.cn/offsite',
  ]);
  assert.ok(calls.every(({ options }) => options.maxRedirects === 0 && !options.usingProxy));
});

test('200 条作业在文件存储中完整往返，不完整写入不覆盖旧文件', async t => {
  const dir = await mkdtemp(join(tmpdir(), 'homework-snapshot-'));
  t.after(() => rm(dir, { recursive: true, force: true }));
  const handles = new Map();
  let failWrite = false;
  const { HomeworkSnapshotFiles } = await load('service/homework/HomeworkSnapshotFiles.ets', {
    '../../net/DeviceLoginCrypto': { stringToBytes: value => Buffer.from(value, 'utf8') },
    '@kit.CoreFileKit': { fileIo: {
      OpenMode: { CREATE: 1, WRITE_ONLY: 2, TRUNC: 4 },
      access: async path => access(path).then(() => true, () => false),
      readText: path => readFile(path, 'utf8'),
      open: async path => {
        const handle = await open(path, 'w');
        handles.set(handle.fd, handle);
        return handle;
      },
      write: async (fd, data) => (await handles.get(fd).write(
        Buffer.from(data).subarray(0, failWrite ? 5 : data.byteLength),
      )).bytesWritten,
      fsync: fd => handles.get(fd).sync(),
      close: async handle => {
        handles.delete(handle.fd);
        await handle.close();
      },
      rename, unlink,
    } },
  });
  const model = await load('model/HomeworkModels.ets', {});
  HomeworkSnapshotFiles.init(dir);
  const snapshot = model.snapshotToJson({
    items: Array.from({ length: 200 }, (_, i) => ({
      itemId: String(i), title: '作业说明'.repeat(50) + i, platformId: 'pta',
    })),
  });
  assert.ok(Buffer.byteLength(snapshot) > 8192);
  assert.equal(await HomeworkSnapshotFiles.read('B'), null);
  await HomeworkSnapshotFiles.write('A', snapshot);
  assert.equal(model.parseSnapshot(await HomeworkSnapshotFiles.read('A')).items.length, 200);
  failWrite = true;
  await assert.rejects(HomeworkSnapshotFiles.write('A', '{"items":[]}'), /未完整写入/);
  assert.equal(await HomeworkSnapshotFiles.read('A'), snapshot);
});

test('PTA fixture：服务端把页大小限制到 1 条时仍继续，拒绝无效分页', async () => {
  const model = await load('model/HomeworkModels.ets', {});
  const types = await load('service/homework/ImportTypes.ets', { '../../model/HomeworkModels': model });
  const pages = [];
  let duplicate = false;
  class Http {
    async get(target) {
      const url = new URL(target);
      if (url.pathname === '/api/u/current') {
        return { code: 200, body: JSON.stringify({ user: { id: '1' } }) };
      }
      const page = Number(url.searchParams.get('page'));
      pages.push(page);
      return { code: 200, body: JSON.stringify({
        total: 2, problemSets: [{ id: duplicate ? 'ps0' : 'ps' + page, name: '题目集' + page }],
      }) };
    }
  }
  const { PtaImporter } = await load('service/homework/PtaImporter.ets', {
    '../../model/HomeworkModels': model, './ImportTypes': { ...types, ProgressListener: undefined },
    '../../net/HomeworkHttp': { HomeworkHttp: Http, HomeworkResponse: undefined },
  });
  const result = await PtaImporter.importAll({ PTASession: 'fixture' }, () => {});
  assert.deepEqual(pages, [0, 1]);
  assert.equal(result.items.length, 2);
  assert.equal(result.state.workCount, 2);
  duplicate = true;
  await assert.rejects(PtaImporter.importAll({ PTASession: 'fixture' }, () => {}), /重复或无效/);
});

test('学习通 fixture：两页作业合并且保留作业状态', async () => {
  const model = await load('model/HomeworkModels.ets', {});
  const types = await load('service/homework/ImportTypes.ets', { '../../model/HomeworkModels': model });
  const dom = await load('utils/HtmlDom.ets', {});
  const calls = [];
  const list = (index, state) => `<div class="bottomList"><ul><li data="/work?workId=${index}">
    <div class="right-content"><p class="overHidden2">作业${index}</p><p class="status">${state}</p></div>
    </li></ul></div>`;
  class Http {
    static isPlatformUrl(target) { return new URL(target).hostname.endsWith('.chaoxing.com'); }
    async postForm() {
      return { code: 200, body: '<div class="course"><input class="courseId" value="1">' +
        '<input class="clazzId" value="2"><span class="course-name">课程</span></div>' };
    }
    async get(target) {
      calls.push(target);
      if (target.includes('archivecourse')) return { code: 200, body: '<ul></ul>' };
      if (target.includes('stucoursemiddle')) return { code: 200, body: '<input id="workEnc" value="fixture">' };
      if (target.includes('pageNum=2')) return { code: 200, body: list(2, '已提交') };
      return { code: 200, body: list(1, '待完成') + '<script>$("#page").paging({pageNum: 2});</script>' };
    }
  }
  const { ChaoxingImporter } = await load('service/homework/ChaoxingImporter.ets', {
    '@kit.ArkTS': { url: { URL } }, '../../model/HomeworkModels': model, './ImportTypes': { ...types, ProgressListener: undefined }, '../../utils/HtmlDom': dom,
    '../../net/HomeworkHttp': { HomeworkHttp: Http, HomeworkResponse: undefined },
  });
  const result = await ChaoxingImporter.importAll({ _uid: 'u', _d: 'd', vc3: 'v' }, () => {});
  assert.ok(calls.some(target => target.includes('pageNum=2')));
  assert.deepEqual(Array.from(result.items, task => [task.itemId, task.completed]), [['1', false], ['2', true]]);
  assert.equal(result.items[0].detailUrl, 'https://mooc1.chaoxing.com/work?workId=1');
});

test('HTML 解析器对未闭合 script/style 不会回到起点死循环', async () => {
  const { parseHtml } = await load('utils/HtmlDom.ets', {});
  for (const html of [
    '<script>alert(1)',
    '<style>.x{color:red}',
    '<script>alert(1)</script',
    '<style>.x{color:red}</style',
    '<div>ok</div><script>tail',
  ]) {
    assert.doesNotThrow(() => parseHtml(html), `解析失败: ${html}`);
  }
});

test('考试 data 外链必须经过平台 HTTPS 同域校验', async () => {
  const source = await readFile(new URL('../entry/src/main/ets/service/homework/ChaoxingImporter.ets', import.meta.url), 'utf8');
  assert.match(source, /new url\.URL\(dataAttr, listUrl\)\.href/, 'data 属性没有按基础 URL 归一化');
  assert.match(source, /HomeworkHttp\.isPlatformUrl\(target, 'chaoxing\.com'\)/,
    '考试外链没有复用平台同域校验');
  assert.doesNotMatch(source, /dataAttr\.startsWith\('http'\)/, '仍在使用仅判断 http 前缀的旧逻辑');
});
