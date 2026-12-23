// 志愿个人信息接口：路径、志愿令牌请求头、过期重登、PUT 保存。
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { stripTypeScriptTypes } from 'node:module';
import { createContext, SourceTextModule, SyntheticModule } from 'node:vm';
import { valueNumber } from '../entry/src/main/ets/model/VolunteerProfileModel.ts';

const apiSource = await readFile(new URL('../entry/src/main/ets/net/VolunteerProfileApi.ets', import.meta.url), 'utf8');

const ok = (data) => ({ response: { responseCode: 200 }, data: { code: 0, data } });

function defaultRoutes() {
  return {
    '/api/v1/volunteer/enterPage/studentInfo': () => ok({
      studentName: '张三', studentNum: '20240001', provinceId: 42, campus: 1,
      nationId: 1, politicalOutlook: 2, serverIntention: [1],
    }),
    '/api/v1/volunteer/common/politicalOutlook': () => ok([{ id: 2, politicalOutlookName: '共青团员' }]),
    '/api/v1/volunteer/common/nations': () => ok([{ id: 1, nationName: '汉族' }]),
    '/api/v1/volunteer/enterPage/provinces': () => ok([{ id: 42, provinceName: '湖北省' }]),
    '/api/v1/volunteer/common/serverIntention': () => ok([{ id: 1, serverName: '迎新' }]),
    '/api/v1/volunteer/enterPage/cities?provinceId=42': () => ok([{ id: 421, cityName: '武汉市' }]),
    '/api/v1/volunteer/common/buildings?campus=1': () => ok([{ id: 3, buildingName: '1号楼' }]),
  };
}

async function loadApi(routes = defaultRoutes(), initialToken = 'vol-token') {
  const calls = [];
  let token = initialToken;
  let invalidated = 0;
  const context = createContext({ console, JSON, Array });
  const send = async (method, url, headers) => {
    const parsed = new URL(url);
    const key = parsed.pathname + parsed.search;
    calls.push({ method, url: parsed.pathname + parsed.search, headers });
    const handler = routes[key];
    if (!handler) throw new Error(`Unexpected request ${key}`);
    return handler({ method, headers });
  };
  const http = new SyntheticModule(['HttpRequest'], function () {
    this.setExport('HttpRequest', {
      get: async (url, headers) => send('GET', url, headers),
      request: async (url, method, options) => {
        const result = await send(method, url, options?.headers);
        calls[calls.length - 1].options = options;
        return result;
      },
    });
  }, { context });
  const volunteerApi = new SyntheticModule(['VolunteerApi'], function () {
    this.setExport('VolunteerApi', {
      getProfileSessionToken: async () => token,
      invalidateProfileSession: () => {
        invalidated++;
        token = 'vol-token-next';
      },
    });
  }, { context });
  const model = new SyntheticModule(
    ['VolunteerOption', 'VolunteerProfile', 'VolunteerProfileChanges', 'VolunteerProfileOptions', 'valueNumber'],
    function () {
      for (const name of ['VolunteerOption', 'VolunteerProfile', 'VolunteerProfileChanges', 'VolunteerProfileOptions']) {
        this.setExport(name, undefined);
      }
      this.setExport('valueNumber', valueNumber);
    }, { context });
  const mod = new SourceTextModule(stripTypeScriptTypes(apiSource, { mode: 'transform' }), { context });
  await mod.link((name) => {
    if (name === './HttpRequest') return http;
    if (name === './VolunteerApi') return volunteerApi;
    if (name === '../model/VolunteerProfileModel') return model;
    throw new Error('Unexpected import ' + name);
  });
  await mod.evaluate();
  return { api: mod.namespace.VolunteerProfileApi, calls, counters: () => ({ invalidated, token }) };
}

test('加载资料：第一次带志愿 token 请求 studentInfo，并加载全部下拉选项', async () => {
  const { api, calls } = await loadApi();
  const data = await api.load();
  assert.equal(data.profile.studentName, '张三');
  assert.equal(data.profile.studentNum, '20240001');
  assert.deepEqual(Array.from(data.options.nations, (o) => ({ ...o })), [{ id: 1, nationName: '汉族' }]);
  assert.equal(data.options.politicalOutlook[0].politicalOutlookName, '共青团员');
  assert.equal(data.options.provinces[0].provinceName, '湖北省');
  assert.equal(data.options.serverIntention[0].serverName, '迎新');
  assert.equal(data.options.cities[0].cityName, '武汉市');
  assert.equal(data.options.buildings[0].buildingName, '1号楼');

  assert.deepEqual(calls.map((call) => call.url), [
    '/api/v1/volunteer/enterPage/studentInfo',
    '/api/v1/volunteer/common/politicalOutlook',
    '/api/v1/volunteer/common/nations',
    '/api/v1/volunteer/enterPage/provinces',
    '/api/v1/volunteer/common/serverIntention',
    '/api/v1/volunteer/enterPage/cities?provinceId=42',
    '/api/v1/volunteer/common/buildings?campus=1',
  ]);
  for (const call of calls) {
    assert.equal(call.method, 'GET');
    assert.equal(call.headers.token, 'vol-token');
    assert.equal(call.headers.Accept, 'application/json');
    assert.equal(call.headers.Authorization, undefined, '不能把 WUST AppAuth 当作志愿 token');
  }
});

test('没有省份/校区时不请求城市和宿舍楼选项', async () => {
  const routes = defaultRoutes();
  routes['/api/v1/volunteer/enterPage/studentInfo'] = () => ok({ studentName: '李四', provinceId: 0, campus: 0 });
  delete routes['/api/v1/volunteer/enterPage/cities?provinceId=42'];
  delete routes['/api/v1/volunteer/common/buildings?campus=1'];
  const { api, calls } = await loadApi(routes);
  const data = await api.load();
  assert.equal(data.options.cities.length, 0);
  assert.equal(data.options.buildings.length, 0);
  assert.equal(calls.some((call) => call.url.includes('cities')), false);
  assert.equal(calls.some((call) => call.url.includes('buildings')), false);
});

test('志愿 token 过期时清空会话并重登重试一次', async () => {
  const routes = defaultRoutes();
  let attempts = 0;
  routes['/api/v1/volunteer/enterPage/studentInfo'] = ({ headers }) => {
    attempts++;
    if (attempts === 1) return { response: { responseCode: 200 }, data: { code: 2004, msg: '志愿登录已过期' } };
    assert.equal(headers.token, 'vol-token-next');
    return ok({ studentName: '张三' });
  };
  const { api, calls, counters } = await loadApi(routes);
  const data = await api.load();
  assert.equal(data.profile.studentName, '张三');
  assert.equal(counters().invalidated, 1);
  const studentCalls = calls.filter((call) => call.url.endsWith('/enterPage/studentInfo'));
  assert.deepEqual(studentCalls.map((call) => call.headers.token), ['vol-token', 'vol-token-next']);
});

test('重试仍失败时抛出后端提示，不吞错误', async () => {
  const routes = defaultRoutes();
  routes['/api/v1/volunteer/enterPage/studentInfo'] = () => ({
    response: { responseCode: 200 }, data: { code: 2004, msg: '志愿登录已过期' },
  });
  const { api, counters } = await loadApi(routes);
  await assert.rejects(api.load(), /志愿登录已过期/);
  assert.equal(counters().invalidated, 1);
});

test('保存资料使用 PUT /volunteer/public/personInfo，JSON body 与志愿 token 头', async () => {
  const routes = defaultRoutes();
  routes['/api/v1/volunteer/volunteer/public/personInfo'] = () => ok(null);
  const { api, calls } = await loadApi(routes);
  const changes = { phone: '13900000000', dormitoryHouseNum: 305, serverIntention: [1, 3] };
  await api.update(changes);
  assert.equal(calls.length, 1);
  const call = calls[0];
  assert.equal(call.method, 'PUT');
  assert.equal(call.url, '/api/v1/volunteer/volunteer/public/personInfo');
  assert.equal(call.options.headers.token, 'vol-token');
  assert.equal(call.options.headers.Accept, 'application/json');
  assert.equal(call.options.secure, true);
  assert.deepEqual(JSON.parse(call.options.rawBody), changes);
});

test('保存接口业务失败时抛出后端 message，不当作保存成功', async () => {
  const routes = defaultRoutes();
  routes['/api/v1/volunteer/volunteer/public/personInfo'] = () => ({
    response: { responseCode: 200 }, data: { code: 500, msg: '宿舍楼不存在' },
  });
  const { api } = await loadApi(routes);
  await assert.rejects(api.update({ dormitoryHouseNum: 101 }), /宿舍楼不存在/);
});

test('保存接口 HTTP 失败时抛错', async () => {
  const routes = defaultRoutes();
  routes['/api/v1/volunteer/volunteer/public/personInfo'] = () => ({
    response: { responseCode: 502 }, data: { code: 502, msg: '网关错误' },
  });
  const { api } = await loadApi(routes);
  await assert.rejects(api.update({ dormitoryHouseNum: 101 }), /网关错误/);
});

test('cities/buildings 传入 0 时不发请求', async () => {
  const { api, calls } = await loadApi();
  assert.deepEqual(Array.from(await api.cities(0)), []);
  assert.deepEqual(Array.from(await api.buildings(0)), []);
  assert.equal(calls.length, 0);
});

test('加载接口 HTTP 失败或 studentInfo 无数据时抛错，不显示空白资料', async () => {
  const routes = defaultRoutes();
  routes['/api/v1/volunteer/enterPage/studentInfo'] = () => ({
    response: { responseCode: 500 }, data: { code: 500, msg: '志愿系统维护中' },
  });
  const failed = await loadApi(routes);
  await assert.rejects(failed.api.load(), /志愿系统维护中/);

  const empty = defaultRoutes();
  empty['/api/v1/volunteer/enterPage/studentInfo'] = () => ok(null);
  const blank = await loadApi(empty);
  await assert.rejects(blank.api.load(), /志愿资料数据异常/);
});
