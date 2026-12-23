// 本科设备登录协议：WebSocket + RSA-OAEP + AES-256-GCM + 学校请求转发。
import { test } from 'node:test';
import { stripTypeScriptTypes } from 'node:module';
import { createContext, SourceTextModule, SyntheticModule } from 'node:vm';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { createHmac } from 'node:crypto';

const source = (path) => readFile(new URL(`../entry/src/main/ets/net/${path}`, import.meta.url), 'utf8');

test('设备登录使用新后端、RSA-OAEP 和 AES-256-GCM', async () => {
  const ws = await source('UndergradDeviceLogin.ts');
  assert.match(ws, /wss:\/\/port\.happylandmc\.cc:52145\/UnderGraduate\/Support\/deviceLogin\/connect/);
  assert.match(ws, /Platform: 'harmony'/);
  assert.match(ws, /wust-device-to-server-v1/);
  assert.match(ws, /wust-server-to-device-v1/);
  assert.match(ws, /SESSION_TIMEOUT_MS: number = 180000/);
  const crypto = await source('DeviceLoginCrypto.ts');
  assert.match(crypto, /RSA2048\|PKCS1_OAEP\|SHA256\|MGF1_SHA256/);
  assert.match(crypto, /AES256\|GCM\|NoPadding/);
});

test('学校请求转发只允许指定教务域名且不跟随重定向', async () => {
  const ws = await source('UndergradDeviceLogin.ts');
  const policy = await source('RelayPolicy.ts');
  for (const host of ['auth.wust.edu.cn', 'portal.wust.edu.cn', 'bkjx.wust.edu.cn']) {
    assert.match(policy, new RegExp(host.replace(/\./g, '\\.')));
  }
  assert.match(ws, /autoRedirect: false/);
  assert.match(ws, /Accept-Encoding'\] = 'identity'/);
  assert.match(ws, /MAX_BODY_BYTES: number = 10 \* 1024 \* 1024/);
});

test('本科手动登录使用设备登录，模拟模式保留旧入口，Cookie 可换 App 会话', async () => {
  const page = await readFile(new URL('../entry/src/main/ets/pages/login/LoginPage.ets', import.meta.url), 'utf8');
  assert.match(page, /UndergradDeviceLogin\.login\(sid, pwd, \{/);
  assert.match(page, /getUseMock\(\)\) \{\s*resp = await ApiService\.loginUndergrad\(sid, pwd\)/);
  assert.doesNotMatch(page, /UndergradDeviceLogin\.canFallback/);
  assert.match(page, /saveDeviceAppAuth/, '没有保存设备登录返回的 App 会话');
  const restore = await source('ApiService.ts');
  assert.match(restore, /UndergradDeviceLogin\.complete\(studentId, cookie\)/);
  assert.match(restore, /if \(outcome\.code !== 401\) return;/);
  const launch = await readFile(new URL('../entry/src/main/ets/pages/splash/LaunchPage.ets', import.meta.url), 'utf8');
  assert.match(launch, /ApiService\.loginAppAuthFromSavedCredentials\(storage\)/);
});

async function loadApi(device, storage) {
  const context = createContext({ console });
  const code = stripTypeScriptTypes(await source('ApiService.ts'), { mode: 'transform' });
  const module = new SourceTextModule(code, { context });
  const dependencies = {
    './UndergradDeviceLogin': { UndergradDeviceLogin: device },
    '../store/AppStorage': { AppStorage: { getInstance: () => storage } },
    './HttpRequest': { HttpRequest: {} },
    '../model/BaseResponse': { BaseResponse: undefined, TokenDataContent: undefined,
      GraduateLoginDataContent: undefined, AppAuthDataContent: undefined },
  };
  await module.link(path => {
    const exports = dependencies[path];
    assert.ok(exports, path);
    return new SyntheticModule(Object.keys(exports), function () {
      for (const [name, value] of Object.entries(exports)) this.setExport(name, value);
    }, { context });
  });
  await module.evaluate();
  return module.namespace.ApiService;
}

test('启动和业务并发恢复时共用一次 Cookie 换会话，无需保存密码', async () => {
  const events = [];
  const storage = {
    getSessionEpoch: () => 1,
    isSessionCurrent: epoch => epoch === 1,
    getStudentId: async () => 'A',
    getIsGraduate: async () => false,
    getUseMock: async () => false,
    getToken: async () => 'cookie-A',
    getPassword: async () => assert.fail('Cookie 已恢复，不应读密码'),
    setAppAuthTokensIfSession: async (...args) => { events.push(args); return true; },
  };
  const api = await loadApi({
    complete: async (...args) => {
      events.push(args);
      return { code: 200, data: { appAuth: { accessToken: 'app-A' } } };
    },
  }, storage);
  await Promise.all([api.loginAppAuthFromSavedCredentials(storage), api.loginAppAuthFromSavedCredentials(storage)]);
  assert.deepEqual(events, [['A', 'cookie-A'], [1, 'A', 'app-A', '', 0, 0]]);
});

test('Cookie 失效时走新设备登录，切号后不读取密码', async () => {
  for (const switched of [false, true]) {
    let epoch = 1;
    let logins = 0;
    const storage = {
      getSessionEpoch: () => epoch,
      isSessionCurrent: requested => requested === epoch,
      getStudentId: async () => 'A',
      getIsGraduate: async () => false,
      getUseMock: async () => false,
      getToken: async () => 'expired-cookie',
      getPassword: async () => {
        assert.equal(switched, false);
        return 'pwd-A';
      },
      setTeachingSessionIfCurrent: async (_epoch, _sid, token) => token === 'new-cookie',
      setAppAuthTokensIfSession: async (_epoch, _sid, accessToken) => accessToken === 'app-A',
    };
    const api = await loadApi({
      complete: async () => {
        if (switched) epoch++;
        return { code: 401 };
      },
      login: async (sid, password) => {
        assert.deepEqual([sid, password], ['A', 'pwd-A']);
        logins++;
        return { code: 200, data: { token: 'new-cookie', appAuth: { accessToken: 'app-A' } } };
      },
    }, storage);
    await api.loginAppAuthFromSavedCredentials(storage);
    assert.equal(logins, switched ? 0 : 1);
  }
});

async function loadDeviceLogin(socket, remote = {}, exposeRelay = false,
  decrypt = () => assert.fail('unexpected decrypt'), encrypt = async () => new Uint8Array(16),
  generateOtp = () => assert.fail('unexpected OTP request'), campusHttp = {},
  otpStore = { loadSchoolOtp: async () => '', saveSchoolOtp: async () => {} }, raw = false, logger = console) {
  const context = createContext({ console: logger, setTimeout, clearTimeout });
  const sourceCode = await source('UndergradDeviceLogin.ts');
  const code = stripTypeScriptTypes(sourceCode + '\nexport { relaySchoolRequest, LoginSchoolRelay };', { mode: 'transform' });
  const module = new SourceTextModule(code, { context });
  const policy = {
    supportsRaw: () => raw,
    campus: host => host === 'bkjx.wust.edu.cn',
    allowed: value => {
      try {
        const parsed = new URL(value);
        return parsed.protocol === 'https:' && !parsed.port && !parsed.username && !parsed.password &&
          ['auth.wust.edu.cn','portal.wust.edu.cn','bkjx.wust.edu.cn'].includes(parsed.hostname) ? parsed : undefined;
      } catch { return undefined; }
    },
  };
  const imports = {
    '@kit.NetworkKit': { webSocket: { createWebSocket: () => socket }, http: campusHttp },
    '@kit.ArkTS': { url: { URL } },
    '@kit.RemoteCommunicationKit': { rcp: remote },
    '@kit.BasicServicesKit': { BusinessError: undefined },
    './SchoolOtp': { generateSchoolOtp: generateOtp },
    './SchoolOtpEnrollment': { readSchoolOtpEnrollment: async value => {
      assert.equal(value, 'data:image/png;base64,mock');
      return 'mock-enrollment-token';
    } },
    './SchoolOtpStore': otpStore,
    './RelayPolicy': { DEFAULT_RELAY_POLICY: policy, RelayPolicy: undefined, RelayPolicyService: { forLogin: async () => policy } },
    './DeviceLoginCrypto': {
      aesGcmDecrypt: decrypt,
      aesGcmEncrypt: encrypt,
      base64Decode: () => new Uint8Array(16),
      base64Encode: () => 'encoded',
      bytesToString: () => assert.fail('unexpected binary frame'),
      encryptSessionKey: async () => 'encrypted-key',
      randomBytes: length => new Uint8Array(length),
      stringToBytes: value => new TextEncoder().encode(value),
    },
  };
  await module.link(path => {
    const exports = imports[path];
    assert.ok(exports, path);
    return new SyntheticModule(Object.keys(exports), function () {
      for (const [name, value] of Object.entries(exports)) this.setExport(name, value);
    }, { context });
  });
  await module.evaluate();
  if (exposeRelay === 'campus') return module.namespace.LoginSchoolRelay;
  return exposeRelay ? module.namespace.relaySchoolRequest : module.namespace.UndergradDeviceLogin;
}

test('本科设备登录在同一个加密连接完成短信验证、令牌绑定和结果返回', async () => {
  const callbacks = new Map();
  const sent = [];
  const incoming = [];
  const steps = [];
  const saved = [];
  let connectionHeaders;
  const device = await loadDeviceLogin({
    on: (event, callback) => callbacks.set(event, callback),
    connect: async (_url, options) => { connectionHeaders = options.header; return true; },
    send: async () => true,
    close: async () => true,
  }, {}, false, async () => JSON.stringify(incoming.shift()),
  async (_key, _nonce, _aad, plaintext) => {
    sent.push(JSON.parse(plaintext));
    return new Uint8Array(16);
  }, async (token, time) => {
    assert.equal(token, 'mock-enrollment-token');
    assert.equal(time, 1796444800000);
    return '654321';
  }, {}, { loadSchoolOtp: async () => '', saveSchoolOtp: async (...args) => saved.push(args) });
  const login = device.login(' 123456789012 ', ' test password ', {
    setCancel: () => {},
    prompt: async challenge => {
      steps.push(challenge.op);
      assert.equal(challenge.token, undefined);
      return challenge.op === 'options' ? { action: 'send' } : { action: 'sms', code: '123456' };
    },
  });
  const onMessage = callbacks.get('message');
  await onMessage(undefined, '{"kind":"key","public_key":"mock"}');
  assert.equal(connectionHeaders['X-Wust-Login-Capabilities'], 'mfa-v2');
  for (const [id, result] of [
    [1, { op: 'options', bound: false, phone: '123****4567' }],
    [2, { op: 'sms', phone: '123****4567' }],
    [3, { op: 'enroll', otpUrl: 'data:image/png;base64,mock', systemTime: 1796444800000 }],
    [4, { op: 'save' }],
    [5, { op: 'save', exportToken: true }],
  ]) {
    incoming.push({ kind: 'mfa', id, result });
    await onMessage(undefined, '{"nonce":"mock","data":"mock"}');
    if (id === 3) assert.deepEqual(saved, [], '学校确认之前不能保存令牌');
  }
  incoming.push({ kind: 'result', result: { code: 200, data: { token: 'mock-cookie' } } });
  await onMessage(undefined, '{"nonce":"mock","data":"mock"}');
  assert.equal((await login).data.token, 'mock-cookie');
  assert.deepEqual(steps, ['options', 'sms']);
  assert.deepEqual(saved, [['123456789012', 'mock-enrollment-token']]);
  assert.deepEqual(sent.shift(), { kind: 'start', username: '123456789012', password: ' test password ' });
  assert.deepEqual(sent.map(frame => [frame.kind, frame.id, JSON.parse(frame.body_base64)]), [
    ['response', 1, { action: 'send' }],
    ['response', 2, { action: 'sms', code: '123456' }],
    ['response', 3, { action: 'code', code: '654321' }],
    ['response', 4, { action: 'saved' }],
    ['response', 5, { action: 'saved', token: 'mock-enrollment-token' }],
  ]);
});

async function simulateSchoolVerification(challenges, generateOtp) {
  const callbacks = new Map();
  const sent = [];
  const prompts = [];
  const saved = [];
  let incoming;
  const device = await loadDeviceLogin({
    on: (event, callback) => callbacks.set(event, callback),
    connect: async () => true,
    send: async () => true,
    close: async () => true,
  }, {}, false, async () => JSON.stringify(incoming), async (_key, _nonce, _aad, plaintext) => {
    const frame = JSON.parse(plaintext);
    if (frame.kind === 'response') sent.push(JSON.parse(frame.body_base64));
    return new Uint8Array(16);
  }, generateOtp, {}, {
    loadSchoolOtp: async () => '',
    saveSchoolOtp: async (_account, token) => saved.push(token),
  });
  const login = device.login('test-account', 'test-password', {
    setCancel: () => {},
    prompt: async challenge => {
      prompts.push(challenge);
      return { action: 'code', code: '123456' };
    },
  });
  const receive = callbacks.get('message');
  await receive(undefined, '{"kind":"key","public_key":"mock"}');
  for (const [index, result] of challenges.entries()) {
    incoming = { kind: 'mfa', id: index + 1, result };
    await receive(undefined, '{"nonce":"mock","data":"mock"}');
  }
  incoming = { kind: 'result', result: { code: 200 } };
  await receive(undefined, '{"nonce":"mock","data":"mock"}');
  await login;
  return { sent, prompts, saved };
}

test('首次短信绑定优先使用标准令牌，不依赖二维码识别或已有会话', async () => {
  const token = 'otpauth://totp/test?secret=JBSWY3DPEHPK3PXP';
  for (const otpUrl of [undefined, 'data:image/png;base64,mock']) {
    const { sent, prompts, saved } = await simulateSchoolVerification([
      { op: 'enroll', token, otpUrl, systemTime: 1796444800000 },
      { op: 'save' },
      { op: 'save', exportToken: true },
    ], async (credential, time) => {
      assert.equal(credential, token);
      assert.equal(time, 1796444800000);
      return '654321';
    });
    assert.deepEqual(prompts, []);
    assert.deepEqual(sent, [{ action: 'code', code: '654321' }, { action: 'saved' }, { action: 'saved', token }]);
    assert.deepEqual(saved, [token]);
  }
});

test('绑定附带学校提示时不自动取码，保留原提示并等待手动验证', async () => {
  const message = '动态码未通过，请手动验证';
  for (const token of ['otpauth://totp/test?secret=JBSWY3DPEHPK3PXP', undefined]) {
    let generated = 0;
    const { prompts, sent, saved } = await simulateSchoolVerification([
      { op: 'enroll', message, token, otpUrl: token ? 'data:image/png;base64,mock' : undefined },
      { op: 'save', exportToken: true },
    ], async () => {
      generated++;
      return '654321';
    });
    assert.equal(generated, 0);
    assert.equal(prompts.length, 1);
    assert.equal(prompts[0].message, message);
    assert.equal(prompts[0].manual, true);
    assert.deepEqual(sent, [{ action: 'code', code: '123456' }, { action: 'saved' }]);
    assert.deepEqual(saved, []);
  }
});

test('绑定令牌仅规范协议和主机前缀及首尾空白，保留路径与参数大小写', async () => {
  const expected = 'otpauth://totp/TestAccount?secret=JBSWY3DPEHPK3PXP&algorithm=SHA256';
  const { prompts, sent, saved } = await simulateSchoolVerification([
    { op: 'enroll', token: '  ' + expected.replace('otpauth://totp/', 'OtpAuth://TOTP/') + '\n' },
    { op: 'save' },
  ], async credential => {
    assert.equal(credential, expected);
    return '654321';
  });
  assert.deepEqual(prompts, []);
  assert.deepEqual(sent, [{ action: 'code', code: '654321' }, { action: 'saved' }]);
  assert.deepEqual(saved, [expected]);
});

test('绑定令牌解析失败回退二维码，只有被学校确认的凭据可以保存', async () => {
  const { sent, saved } = await simulateSchoolVerification([
    { op: 'enroll', token: 'otpauth://totp/bad', otpUrl: 'data:image/png;base64,mock' },
    { op: 'save' },
  ], async credential => {
    if (credential !== 'mock-enrollment-token') throw new Error('invalid token');
    return '654321';
  });
  assert.deepEqual(sent, [{ action: 'code', code: '654321' }, { action: 'saved' }]);
  assert.deepEqual(saved, ['mock-enrollment-token']);
});

test('绑定资料不可用时可手动输入，不能把上一次尝试的令牌保存或传给界面', async () => {
  const { sent, prompts, saved } = await simulateSchoolVerification([
    { op: 'options', bound: true, token: 'previous' },
    { op: 'enroll', token: 'invalid', otpUrl: 'unreadable' },
    { op: 'save', exportToken: true },
  ], async credential => {
    if (credential !== 'previous') throw new Error('invalid token');
    return '654321';
  });
  assert.equal(prompts.length, 1);
  assert.equal(prompts[0].manual, true);
  assert.match(prompts[0].message, /未能读取学校绑定信息/);
  assert.equal(prompts[0].token, undefined);
  assert.equal(prompts[0].otpUrl, undefined);
  assert.deepEqual(saved, []);
  assert.deepEqual(sent.at(-1), { action: 'saved' });
});

test('自动验证先使用当前账号的本机令牌，学校拒绝后可手动验证且不会回传旧令牌', async () => {
  const callbacks = new Map();
  const incoming = [];
  const sent = [];
  const device = await loadDeviceLogin({
    on: (event, callback) => callbacks.set(event, callback),
    connect: async () => true,
    send: async () => true,
    close: async () => true,
  }, {}, false, async () => JSON.stringify(incoming.shift()), async (_key, _nonce, _aad, plaintext) => {
    sent.push(JSON.parse(plaintext));
    return new Uint8Array(16);
  }, async token => {
    assert.equal(token, 'mock-device-token');
    return '654321';
  }, {}, {
    loadSchoolOtp: async studentId => {
      assert.equal(studentId, 'test-account');
      return 'mock-device-token';
    },
    saveSchoolOtp: async () => assert.fail('rejected token must not be saved'),
  });
  const login = device.login('test-account', 'test-password', {
    setCancel: () => {},
    prompt: async challenge => {
      assert.equal(challenge.manual, true);
      assert.equal(challenge.message, '动态码未通过');
      return { action: 'code', code: '123456' };
    },
  });
  const onMessage = callbacks.get('message');
  await onMessage(undefined, '{"kind":"key","public_key":"mock"}');
  for (const [id, result] of [
    [1, { op: 'options', bound: true, token: 'mock-server-token' }],
    [2, { op: 'options', manual: true, message: '动态码未通过' }],
    [3, { op: 'save', exportToken: true }],
  ]) {
    incoming.push({ kind: 'mfa', id, result });
    await onMessage(undefined, '{"nonce":"mock","data":"mock"}');
  }
  incoming.push({ kind: 'result', result: { code: 200 } });
  await onMessage(undefined, '{"nonce":"mock","data":"mock"}');
  assert.equal((await login).code, 200);
  assert.deepEqual(sent.slice(1).map(frame => JSON.parse(frame.body_base64)), [
    { action: 'code', code: '654321' }, { action: 'code', code: '123456' }, { action: 'saved' }
  ]);
});

test('学校安全令牌按 RFC 6238 计算六位动态码，识别北京时间字符串和时间戳', async () => {
  const context = createContext({ setTimeout: callback => callback() });
  const code = stripTypeScriptTypes(await source('SchoolOtp.ts'), { mode: 'transform' });
  const module = new SourceTextModule(code, { context });
  const packages = {
    '@kit.ArkTS': { url: { URL } },
    '@kit.CryptoArchitectureKit': {
      cryptoFramework: {
        createSymKeyGenerator: () => ({ convertKey: async blob => blob.data }),
        createMac: ({ mdName }) => {
          let hmac;
          return {
            init: async key => { hmac = createHmac(mdName, key); },
            update: async blob => hmac.update(blob.data),
            doFinal: async () => ({ data: hmac.digest() }),
          };
        },
      },
    },
  };
  await module.link(path => {
    const bindings = packages[path];
    return new SyntheticModule(Object.keys(bindings), function () {
      for (const [key, value] of Object.entries(bindings)) this.setExport(key, value);
    }, { context });
  });
  await module.evaluate();
  const generate = module.namespace.generateSchoolOtp;
  const token = 'otpauth://totp/test?secret=GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ';
  assert.equal(await generate(token, 1234567890), '005924');
  assert.equal(await generate(token, '1234567890000'), '005924');
  assert.equal(await generate(token, '2009-02-14 07:31:30'), '005924');
  assert.equal(await generate(token, '2009-02-14 07:31:29'), '005924');
  await assert.rejects(generate(token, 'invalid time'));
  await assert.rejects(generate(token + '&period=0', 1234567890));
});

test('教务 CAS 通过安卓同一校园网代理接口保持节点，失败节点按协议排除', async () => {
  const requests = [];
  const replies = [[200, 10], [404, 10], [200, 20], [302, 20], [200, 20]];
  const campusHttp = {
    RequestMethod: { POST: 'POST' },
    HttpDataType: { STRING: 'string' },
    createHttp: () => ({
      destroy() {},
      async request(endpoint, options) {
        assert.equal(endpoint, 'https://port.happylandmc.cc:52145/CampusProxy/Support/request');
        assert.equal(options.header['X-Wust-Proxy-Json'], 'true');
        assert.equal(options.maxRedirects, 0);
        const payload = JSON.parse(options.extraData);
        assert.equal(payload.require_agent, true);
        requests.push(payload);
        const [status_code, agent_id] = replies.shift();
        return { responseCode: 200, result: JSON.stringify({
          status_code, agent_id, headers: { 'Set-Cookie': ['a=1', 'b=2'] }, body_base64: ''
        }) };
      }
    })
  };
  const Relay = await loadDeviceLogin({}, {}, 'campus', undefined, undefined, undefined, campusHttp);
  const relay = new Relay();
  const service = encodeURIComponent('https://bkjx.wust.edu.cn/academic');
  const auth = await relay.forward({ id: 1, kind: 'request', url: 'https://auth.wust.edu.cn/lyuapServer/login?service=' + service });
  const academic = await relay.forward({ id: 2, kind: 'request', url: 'https://bkjx.wust.edu.cn/academic' });
  assert.ok((await relay.forward({ id: 3, kind: 'request', url: 'https://example.com' })).error);
  assert.equal(auth.status_code, 302);
  assert.equal(auth.headers['Set-Cookie'].join(';'), 'a=1;b=2');
  assert.equal(academic.status_code, 200);
  assert.deepEqual(requests.map(req => [new URL(req.url).pathname, req.agent_id, req.exclude_agents]), [
    ['/lyuapServer/login', undefined, undefined], ['/authserver/login', 10, undefined],
    ['/lyuapServer/login', undefined, [10]], ['/authserver/login', 20, [10]], ['/academic', 20, [10]]
  ]);
});

test('设备登录只在发送凭据前断开时允许回退', async () => {
  for (const submitted of [false, true]) {
    const callbacks = new Map();
    let sent = 0;
    const device = await loadDeviceLogin({
      on: (event, callback) => callbacks.set(event, callback),
      connect: async () => {
        if (submitted) await callbacks.get('message')(undefined, '{"kind":"key","public_key":"test"}');
        else callbacks.get('error')();
        return true;
      },
      send: async () => {
        if (++sent === 2) callbacks.get('close')();
        return true;
      },
      close: async () => true,
    });
    await assert.rejects(device.login('test-id', 'test-password'), error =>
      device.canFallback(error) === !submitted);
    assert.equal(sent, submitted ? 2 : 0);
  }
});

test('新版登录协商原生挑战，转发手动填写内容并拒绝网页脚本模式', async () => {
  const callbacks = new Map();
  const received = [];
  const sent = [];
  let capability;
  const device = await loadDeviceLogin({
    on: (event, callback) => callbacks.set(event, callback),
    connect: async (_endpoint, options) => {
      capability = options.header['X-Wust-Login-Capabilities'];
      return true;
    },
    send: async () => true,
    close: async () => true,
  }, {}, false, async () => JSON.stringify(received.shift()), async (_key, _nonce, _aad, payload) => {
    sent.push(JSON.parse(payload));
    return new Uint8Array(16);
  }, undefined, {}, undefined, true);
  let prompts = 0;
  const login = device.login('test-account', 'test-password', {
    setCancel: () => {},
    prompt: async prompt => {
      prompts++;
      assert.equal(prompt.fields[0].name, 'code');
      return { action: 'submit', values: { code: '012345' } };
    },
  });
  const message = callbacks.get('message');
  await message(undefined, '{"kind":"key","public_key":"mock"}');
  assert.equal(capability, 'mfa-v2,raw-v1,challenge-v1');
  received.push({ kind: 'challenge', id: 1, result: { mode: 'form', fields: [{ name: 'code', type: 'number' }] } });
  await message(undefined, '{"nonce":"mock","data":"mock"}');
  received.push({ kind: 'challenge', id: 2, result: { mode: 'webview' } });
  await message(undefined, '{"nonce":"mock","data":"mock"}');
  received.push({ kind: 'result', result: { code: 200 } });
  await message(undefined, '{"nonce":"mock","data":"mock"}');
  assert.equal((await login).code, 200);
  assert.equal(prompts, 1);
  assert.deepEqual(sent.slice(1).map(entry => JSON.parse(entry.body_base64)), [
    { action: 'submit', values: { code: '012345' } }, { action: 'cancel' },
  ]);
});

test('设备登录正常关闭时仍处理已收到但尚未解密的结果', async () => {
  const callbacks = new Map();
  const outcome = { code: 200, message: 'test result' };
  const decoded = Promise.withResolvers();
  let sent = 0;
  const device = await loadDeviceLogin({
    on: (event, callback) => callbacks.set(event, callback),
    connect: async () => {
      await callbacks.get('message')(undefined, '{"kind":"key","public_key":"test"}');
      const received = callbacks.get('message')(undefined, '{"nonce":"nonce","data":"encrypted"}');
      callbacks.get('close')(undefined, { code: 1000 });
      decoded.resolve(JSON.stringify({ kind: 'result', result: outcome }));
      await received;
      return true;
    },
    send: async () => { sent++; return true; },
    close: async () => true,
  }, {}, false, () => decoded.promise);

  const result = await device.login('test-id', 'test-password');
  assert.equal(result.code, outcome.code);
  assert.equal(result.message, outcome.message);
  assert.equal(sent, 2);
});

test('新接口超时或返回 503 时回退旧 App 登录，切号后不提交保存的密码', async () => {
  for (const outage of ['timeout', '503', 'account changed']) {
    let epoch = 1;
    let fallbackCalls = 0;
    const storage = {
      getSessionEpoch: () => epoch,
      isSessionCurrent: requested => requested === epoch,
      getStudentId: async () => 'A',
      getIsGraduate: async () => false,
      getUseMock: async () => false,
      getToken: async () => 'cookie-A',
      getPassword: async () => 'pwd-A',
      setAppAuthTokensIfSession: async (_epoch, _sid, access) => access === 'legacy-token',
    };
    const api = await loadApi({ complete: async () => {
      if (outage === '503') return { code: 503 };
      if (outage === 'account changed') epoch++;
      throw new Error('timeout');
    } }, storage);
    api.loginAppAuth = async (sid, password) => {
      assert.deepEqual([sid, password], ['A', 'pwd-A']);
      fallbackCalls++;
      return { code: 200, data: { accessToken: 'legacy-token' } };
    };
    await api.loginAppAuthFromSavedCredentials(storage);
    assert.equal(fallbackCalls, outage === 'account changed' ? 0 : 1);
  }
});

test('设备代理把 302、Location 和多个 Cookie 原样交给后端', async () => {
  const calls = [];
  const remote = {
    Request: class {},
    createSession: () => ({
      fetch: async request => {
        calls.push(request.configuration.transfer.autoRedirect);
        return { statusCode: 302, headers: { location: '/next', 'set-cookie': ['a=1', 'b=2'] } };
      },
      close() {},
    }),
  };
  const relay = await loadDeviceLogin({}, remote, true);
  const result = await relay({ id: 1, url: 'https://auth.wust.edu.cn/start', method: 'POST' });
  assert.equal(result.status_code, 302);
  assert.deepEqual(Array.from(result.headers.location), ['/next']);
  assert.deepEqual(Array.from(result.headers['set-cookie']), ['a=1', 'b=2']);
  assert.deepEqual(calls, [false]);
});

test('raw-v1 教务请求直接由设备转发，保留跳转和脱敏网络错误', async () => {
  const logged = [];
  const logger = { info: (...args) => logged.push(args.join(' ')), warn: (...args) => logged.push(args.join(' ')) };
  const targets = [];
  const remote = {
    Request: class {
      constructor(target) { this.target = target; }
    },
    createSession: () => ({
      async fetch(request) {
        targets.push(request.target);
        if (targets.length === 2) {
          throw { code: 1007900028, message: 'connect timeout: ' + request.target };
        }
        return { statusCode: 302, headers: { location: ['/jsxsd/framework/xsMain.jsp'] } };
      },
      close() {},
    }),
  };
  const campusHttp = { createHttp: () => assert.fail('raw-v1 must not call the campus proxy again') };
  const Relay = await loadDeviceLogin({}, remote, 'campus', undefined, undefined, undefined,
    campusHttp, undefined, true, logger);
  const relay = new Relay();
  const url = 'https://bkjx.wust.edu.cn/jsxsd/sso.jsp?ticket=ST-private';
  const request = { id: 1, kind: 'request', url };
  const redirected = await relay.forward(request);
  assert.equal(redirected.status_code, 302);
  assert.equal(redirected.headers.location[0], '/jsxsd/framework/xsMain.jsp');
  assert.equal((await relay.forward(request)).error, '手机无法访问学校：[1007900028] 网络错误');
  assert.deepEqual(targets, [url, url]);
  assert.match(logged.join(' '), /1007900028/);
  assert.doesNotMatch(logged.join(' '), /ST-private|connect timeout/);
});

test('旧版教务代理失败时保留业务错误码，且不会重复提交 POST', async () => {
  let count = 0;
  const campusHttp = {
    RequestMethod: { POST: 'POST' },
    HttpDataType: { STRING: 'string' },
    createHttp: () => ({
      destroy() {},
      async request() {
        count++;
        return { responseCode: 200, result: JSON.stringify({ code: 502, message: 'ST-private' }) };
      },
    }),
  };
  const remote = { createSession: () => assert.fail('legacy proxy failure must not repeat the POST') };
  const Relay = await loadDeviceLogin({}, remote, 'campus', undefined, undefined, undefined, campusHttp);
  const result = await new Relay().forward({
    id: 1, kind: 'request', url: 'https://bkjx.wust.edu.cn/jsxsd/sso.jsp', method: 'POST',
  });
  assert.equal(count, 1);
  assert.equal(result.error, '校园网代理返回业务码 502');
});

test('交互式登录与设备登录保留密码原值，日志不包含学号或密码', async () => {
  const url = new URL('../entry/src/main/ets/pages/login/LoginPage.ets', import.meta.url);
  const page = await readFile(url, 'utf8');
  const method = page.match(/  private onLoginClick\(\): void \{[\s\S]*?\r?\n  \}/)?.[0];
  assert.ok(method);
  const logs = [];
  const context = createContext({ TAG: 'LoginPage', console: { info: (...args) => logs.push(args.join(' ')) } });
  const module = new SourceTextModule(stripTypeScriptTypes('export class Page { ' + method + ' }', {
    mode: 'transform',
  }), { context });
  await module.link(() => {});
  await module.evaluate();
  const form = new module.namespace.Page();
  const credentials = [];
  Object.assign(form, { studentId: ' 123456789012 ', password: ' secret ', doLogin: (...args) => credentials.push(args) });
  form.onLoginClick();
  assert.deepEqual(credentials, [['123456789012', ' secret ']]);
  assert.doesNotMatch(logs.join(' '), /123456789012|secret/);

  const callbacks = new Map();
  let sent = 0;
  const messages = [];
  const device = await loadDeviceLogin({
    on: (name, callback) => callbacks.set(name, callback),
    connect: async () => {
      await callbacks.get('message')(undefined, '{"kind":"key","public_key":"test"}');
      return true;
    },
    send: async () => {
      if (++sent === 2) callbacks.get('close')();
      return true;
    },
    close: async () => true,
  }, {}, false, undefined, async (_key, _nonce, _aad, plaintext) => {
    messages.push(JSON.parse(plaintext));
    return new Uint8Array(16);
  });
  await assert.rejects(device.login(...credentials[0]));
  assert.deepEqual(messages, [{ kind: 'start', username: '123456789012', password: ' secret ' }]);
});

test('设备登录诊断只输出白名单路径，不输出查询、片段和 Cookie', async () => {
  const logs = [];
  const remote = {
    Request: class {},
    createSession: () => ({
      fetch: async () => ({
        statusCode: 302,
        headers: { Location: ['/unknown/private-token?ticket=secret-query#secret-fragment'],
          'Set-Cookie': ['session=secret-cookie'] },
      }),
      close() {},
    }),
  };
  const Relay = await loadDeviceLogin({}, remote, 'campus', undefined, undefined, undefined,
    undefined, undefined, true, { info: (_tag, message) => logs.push(message), warn: (_tag, message) => logs.push(message) });
  const relay = new Relay();
  const response = await relay.forward({ kind: 'request', method: 'GET',
    url: 'https://auth.wust.edu.cn/authserver/login?service=secret-service' });
  assert.equal(response.status_code, 302);
  assert.ok(logs.join(' ').includes('authserver/login status=302'));
  assert.ok(logs.join(' ').includes('redirect=auth.wust.edu.cn/[other-path] setCookies=1'));
  assert.doesNotMatch(logs.join(' '), /secret|private-token/);
});

test('手动开启校园网代理只为教务读取的网络错误回退，认证和一次性票据不重放', async () => {
  const calls = [];
  const proxy = {
    RequestMethod: { POST: 'POST' }, HttpDataType: { STRING: 'string' },
    createHttp: () => ({
      destroy() {},
      async request(_, options) {
        const payload = JSON.parse(options.extraData);
        calls.push([payload.method, new URL(payload.url).pathname]);
        return { responseCode: 200, result: JSON.stringify({ status_code: 200, agent_id: 1 }) };
      },
    }),
  };
  let connected = false;
  const direct = {
    Request: class {},
    createSession: () => ({
      close() {},
      async fetch() {
        if (!connected) throw { code: 1007900028 };
        return { statusCode: 302, headers: { location: ['/authserver/login'] } };
      },
    }),
  };
  const Relay = await loadDeviceLogin({}, direct, 'campus', undefined, undefined, undefined, proxy, undefined, true);
  const route = 'https://bkjx.wust.edu.cn/jsxsd/framework/xsMain.jsp';
  assert.ok((await new Relay().forward({ url: route })).error);
  assert.equal(calls.length, 0);

  const optedIn = new Relay(undefined, true);
  assert.equal((await optedIn.forward({ url: route })).status_code, 200);
  for (const request of [
    { url: route, method: 'POST' },
    { url: route + '?ticket=ST-fixture' },
    { url: 'https://bkjx.wust.edu.cn/jsxsd/sso.jsp' },
    { url: 'https://auth.wust.edu.cn/authserver/login' },
  ]) {
    assert.ok((await optedIn.forward(request)).error);
  }
  connected = true;
  assert.equal((await optedIn.forward({ url: route })).status_code, 302);
  assert.deepEqual(calls, [['GET', '/jsxsd/framework/xsMain.jsp']]);
});

test('后台续期沿用登录页的校园网代理开关', async () => {
  const page = await readFile(new URL('../entry/src/main/ets/pages/login/LoginPage.ets', import.meta.url), 'utf8');
  assert.match(page, /const previous = this\.useCampusProxy;/, '开关保存失败时没有保存旧值');
  assert.match(page, /this\.useCampusProxy = previous;/, '开关保存失败时没有回滚 UI');
  assert.match(page, /campus proxy preference unavailable, using direct connection/,
    '设置读取失败时没有回退直连');

  const calls = [];
  const storage = {
    getSessionEpoch: () => 1,
    isSessionCurrent: epoch => epoch === 1,
    getStudentId: async () => 'A',
    getIsGraduate: async () => false,
    getUseMock: async () => false,
    getSettingBool: async (key, fallback) => key === 'useCampusProxy' ? true : fallback,
    getPassword: async () => 'pwd-A',
    setTeachingSessionIfCurrent: async () => true,
  };
  const api = await loadApi({
    login: async (...args) => {
      calls.push(args);
      return { code: 200, data: { token: 'new-cookie' } };
    },
  }, storage);
  assert.equal(await api.refreshUndergradToken(storage, 'A', 'pwd-A', 1), true);
  assert.equal(calls[0][3], true, '后台续期没有把 useCampusProxy 传给设备登录');
});

test('设备登录中继统一所有学校请求的 User-Agent，避免 CAS 会话因 UA 变化失效', async () => {
  const sentHeaders = [];
  const remote = {
    Request: class {
      constructor(_target, _method, headers) { this.headers = headers; }
    },
    createSession: () => ({
      close() {},
      async fetch(request) {
        sentHeaders.push(request.headers);
        return { statusCode: 302, headers: { location: ['/next'] } };
      },
    }),
  };
  const relay = await loadDeviceLogin({}, remote, true);
  await relay({
    id: 1, url: 'https://auth.wust.edu.cn/authserver/login', method: 'POST',
    headers: { 'User-Agent': ['Mozilla/5.0 WustPortalPython/1.0'], Cookie: ['JSESSIONID=1', 'route=2'] },
  });
  await relay({
    id: 2, url: 'https://auth.wust.edu.cn/authserver/login?service=https%3A%2F%2Fbkjx.wust.edu.cn%2Fjsxsd%2Fsso.jsp',
    method: 'GET', headers: { Cookie: ['CASTGC=tgt'] },
  });
  await relay({
    id: 3, url: 'https://bkjx.wust.edu.cn/jsxsd/sso.jsp', method: 'GET',
    headers: { 'user-agent': ['Go-http-client/1.1'] },
  });

  assert.equal(sentHeaders.length, 3);
  const firstUa = sentHeaders[0]['User-Agent'];
  assert.ok(firstUa && firstUa.includes('OpenHarmony'), '应使用统一的鸿蒙浏览器 User-Agent');
  for (const hdr of sentHeaders) {
    const uaKeys = Object.keys(hdr).filter(k => k.toLowerCase() === 'user-agent');
    assert.deepEqual(uaKeys, ['User-Agent'], '不应出现重复或大小写不一致的 User-Agent 头');
    assert.equal(hdr['User-Agent'], firstUa, '同一登录会话中所有中继请求必须保持同一 User-Agent');
  }
  assert.equal(sentHeaders[0].Cookie, 'JSESSIONID=1; route=2');
  assert.equal(sentHeaders[1].Cookie, 'CASTGC=tgt');
});
