import { rcp } from '@kit.RemoteCommunicationKit';
import { webSocket } from '@kit.NetworkKit';
import { http } from '@kit.NetworkKit';
import { url } from '@kit.ArkTS';
import { BusinessError } from '@kit.BasicServicesKit';
import { generateSchoolOtp } from './SchoolOtp';
import { readSchoolOtpEnrollment } from './SchoolOtpEnrollment';
import { loadSchoolOtp, saveSchoolOtp } from './SchoolOtpStore';
import { DEFAULT_RELAY_POLICY, RelayPolicy, RelayPolicyService } from './RelayPolicy';
import {
  aesGcmDecrypt, aesGcmEncrypt, base64Decode, base64Encode, bytesToString, encryptSessionKey,
  randomBytes
} from './DeviceLoginCrypto';

export const DEVICE_LOGIN_BASE: string = 'https://port.happylandmc.cc:52145';
const DEVICE_LOGIN_WS: string = 'wss://port.happylandmc.cc:52145/UnderGraduate/Support/deviceLogin/connect';
const CLIENT_AAD: string = 'wust-device-to-server-v1';
const SERVER_AAD: string = 'wust-server-to-device-v1';
const SESSION_TIMEOUT_MS: number = 180000;
const INTERACTIVE_TIMEOUT_MS: number = 600000;
const START_TIMEOUT_MS: number = 15000;
const MAX_BODY_BYTES: number = 10 * 1024 * 1024;
const TAG: string = 'DeviceLogin';
const DEVICE_NETWORK_FAILURE = '手机无法访问学校：';
const LOGIN_USER_AGENT: string =
  'Mozilla/5.0 (Phone; OpenHarmony 5.0) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/114.0.0.0 Safari/537.36 ArkWeb/4.1.6.1 Mobile';

// Only fixed university routes are emitted. Variable path segments, query, fragment and userinfo may contain secrets.
const DIAGNOSTIC_PATHS: string[] = [
  '/', '/authserver/login', '/lyuapServer/login', '/lyuapServer/logout', '/lyuapServer/v1/tickets',
  '/lyuapServer/cas/login', '/jsxsd/sso.jsp', '/jsxsd/framework/xsMain.jsp',
  '/jsxsd/framework/main.jsp', '/tryLoginUserInfo', '/portal', '/index', '/index.html',
  '/controller/v1/public/verify'
];

function diagnosticTarget(target: url.URL): string {
  const host = target.hostname;
  if (!['auth.wust.edu.cn', 'portal.wust.edu.cn', 'bkjx.wust.edu.cn', 'atrust.wust.edu.cn'].includes(host) ||
      target.username || target.password) return 'other-host';
  const path = DIAGNOSTIC_PATHS.includes(target.pathname) ? target.pathname : '/[other-path]';
  return host + path;
}

function diagnosticResponse(request: url.URL, response: RelayResponse): string {
  const headers = response.headers ?? {};
  const names = Object.keys(headers);
  const locationName = names.find(name => name.toLowerCase() === 'location');
  let redirect = 'none';
  if (locationName && headers[locationName]?.length) {
    try {
      redirect = diagnosticTarget(new url.URL(headers[locationName][0], request.href));
    } catch {
      redirect = 'invalid';
    }
  }
  let cookieCount = 0;
  for (const key of names) {
    if (key.toLowerCase() === 'set-cookie') cookieCount += headers[key].length;
  }
  return 'redirect=' + redirect + ' setCookies=' + cookieCount +
    ' bodyEncodedLength=' + (response.body_base64?.length ?? 0);
}

function diagnosticErrorCode(error: Object): string {
  const code = (error as BusinessError | undefined)?.code;
  return Number.isSafeInteger(code) ? String(code) : 'unknown';
}

export interface DeviceAppUser {
  id?: number;
  studentId?: string;
  studentType?: string;
  realName?: string;
  displayName?: string;
  avatarUrl?: string;
  college?: string;
  major?: string;
  clazz?: string;
}

export interface DeviceAppAuth {
  accessToken?: string;
  refreshToken?: string;
  expiresAt?: number;
  refreshExpiresAt?: number;
  user?: DeviceAppUser;
}

export interface DeviceLoginData {
  token?: string;
  student_id?: string;
  student_type?: string;
  status?: string;
  appAuth?: DeviceAppAuth;
}

export interface DeviceLoginOutcome {
  code: number;
  message: string;
  data?: DeviceLoginData;
  dialog?: string;
}

export interface SchoolVerificationPrompt {
  op: string;
  phone?: string;
  message?: string;
  bound?: boolean;
  manual?: boolean;
  token?: string;
  otpUrl?: string;
  systemTime?: string | number;
  exportToken?: boolean;
  mode?: string;
  title?: string;
  subtitle?: string;
  confirm_text?: string;
  cancel_text?: string;
  image_base64?: string;
  fields?: SchoolChallengeField[];
}

export interface SchoolChallengeField {
  name: string;
  label?: string;
  hint?: string;
  type?: string;
  required?: boolean;
}

export interface SchoolVerificationAnswer {
  action: string;
  code?: string;
  token?: string;
  values?: Record<string, string>;
}

export interface DeviceLoginInteraction {
  prompt: (challenge: SchoolVerificationPrompt) => Promise<SchoolVerificationAnswer>;
  setCancel: (cancel: () => void) => void;
}

interface RelayRequest {
  kind: string;
  id?: number;
  method?: string;
  url?: string;
  headers?: Record<string, string[]>;
  body_base64?: string;
}

interface RelayResponse {
  kind: string;
  id?: number;
  status_code?: number;
  headers?: Record<string, string[]>;
  body_base64?: string;
  error?: string;
}

interface CampusRequest {
  method: string;
  url: string;
  require_agent: boolean;
  agent_id?: number;
  exclude_agents?: number[];
  headers: Record<string, string>;
  body_base64?: string;
}

interface CampusResponse {
  code?: number;
  status_code?: number;
  agent_id?: number;
  headers?: Record<string, string[]>;
  body_base64?: string;
}

interface DevicePayload extends RelayRequest { result?: DeviceLoginOutcome | SchoolVerificationPrompt; }

interface ServerMessage {
  kind?: string;
  public_key?: string;
  nonce?: string;
  data?: string;
  result?: DeviceLoginOutcome;
}

function headersToRecord(headers: Object | undefined): Record<string, string[]> {
  const result: Record<string, string[]> = {};
  if (!headers) return result;
  const source = headers as Record<string, Object>;
  const keys = Object.keys(source);
  for (let i = 0; i < keys.length; i++) {
    const key = keys[i];
    const value = source[key];
    if (Array.isArray(value)) {
      result[key] = (value as string[]).map((item: string) => `${item}`);
    } else if (value !== undefined && value !== null) {
      result[key] = [`${value}`];
    }
  }
  return result;
}

function joinHeader(values: string[], name: string): string {
  return name.toLowerCase() === 'cookie' ? values.join('; ') : values.join(', ');
}

function schoolHeaders(source: Record<string, string[]>): Record<string, string> {
  const headers: Record<string, string> = {};
  const excluded = ['host', 'content-length', 'connection', 'proxy-connection', 'keep-alive', 'transfer-encoding',
    'upgrade', 'te', 'trailer', 'proxy-authenticate', 'proxy-authorization', 'accept-encoding', 'user-agent'];
  const names = Object.keys(source);
  for (let i = 0; i < names.length; i++) {
    const name = names[i];
    if (!excluded.includes(name.toLowerCase())) headers[name] = joinHeader(source[name], name);
  }
  headers['Accept-Encoding'] = 'identity';
  // 保持整条登录链路所有学校请求使用一致的 User-Agent，避免学校 CAS 因 UA 变化作废刚签发的 CASTGC。
  headers['User-Agent'] = LOGIN_USER_AGENT;
  return headers;
}

function formatNetworkError(error: Object | undefined, fallback: string): string {
  const code = (error as BusinessError)?.code;
  return typeof code === 'number' && Number.isSafeInteger(code) ? `[${code}] ${fallback}` : fallback;
}

/** 转发后端要求手机访问的学校请求，原样返回状态码、响应头和响应体。 */
async function relaySchoolRequest(request: RelayRequest, policy: RelayPolicy = DEFAULT_RELAY_POLICY): Promise<RelayResponse> {
  const id = request.id ?? 0;
  const target = request.url ?? '';
  if (!policy.allowed(target)) {
    return { kind: 'response', id, error: '学校地址不受信任，已拒绝转发' };
  }
  const method = (request.method ?? 'GET').toUpperCase();
  if (method !== 'GET' && method !== 'POST') {
    return { kind: 'response', id, error: '不支持的请求方法' };
  }
  const headers = schoolHeaders(request.headers ?? {});

  let body: ArrayBuffer | undefined = undefined;
  if (request.body_base64 && request.body_base64.length > 0) {
    if (request.body_base64.length > Math.ceil(MAX_BODY_BYTES / 3) * 4) {
      return { kind: 'response', id, error: '请求体过大' };
    }
    const bytes = base64Decode(request.body_base64);
    if (bytes.length > MAX_BODY_BYTES) {
      return { kind: 'response', id, error: '请求体过大' };
    }
    body = bytes.buffer.slice(bytes.byteOffset, bytes.byteOffset + bytes.byteLength) as ArrayBuffer;
  }

  const client = rcp.createSession();
  let receivedBytes = 0;
  let tooLarge = false;
  const chunks: Uint8Array[] = [];
  try {
    const relay = new rcp.Request(target, method === 'POST' ? 'POST' : 'GET', headers, body);
    relay.configuration = {
      proxy: 'no-proxy',
      transfer: { autoRedirect: false, timeout: { connectMs: 15000, transferMs: 30000 } },
      tracing: {
        httpEventsHandler: {
          // 不依赖 Content-Length：服务端不提供总大小时，下载进度回调可能不触发。
          // 这里按收到的每个分片累计，超过 10MiB 立即取消，避免整包读进内存后才检查。
          onDataReceive: (incoming: ArrayBuffer): void => {
            if (tooLarge) return;
            receivedBytes += incoming.byteLength;
            if (receivedBytes > MAX_BODY_BYTES) {
              tooLarge = true;
              chunks.length = 0;
              client.cancel(relay);
              return;
            }
            chunks.push(new Uint8Array(incoming.slice(0)));
          }
        }
      }
    };
    const response = await client.fetch(relay);
    if (tooLarge || receivedBytes > MAX_BODY_BYTES) {
      return { kind: 'response', id, error: '响应体过大' };
    }
    let responseBody = new Uint8Array(0);
    if (chunks.length > 0) {
      responseBody = new Uint8Array(receivedBytes);
      let offset = 0;
      for (let i = 0; i < chunks.length; i++) {
        responseBody.set(chunks[i], offset);
        offset += chunks[i].byteLength;
      }
    }
    return {
      kind: 'response',
      id,
      status_code: response.statusCode,
      headers: headersToRecord(response.headers),
      body_base64: responseBody.byteLength > 0 ? base64Encode(responseBody) : ''
    };
  } catch (error) {
    console.warn(TAG, 'school relay failed nativeCode=' + diagnosticErrorCode(error as Object));
    if (tooLarge) return { kind: 'response', id, error: '响应体过大' };
    return { kind: 'response', id, error: `${DEVICE_NETWORK_FAILURE}${formatNetworkError(error as Object, '网络错误')}` };
  } finally {
    client.close();
  }
}

/** 门户请求由设备发起，教务 CAS 与后续教务请求共用同一校园网代理。 */
class LoginSchoolRelay {
  private academicExchange: boolean = false;
  private academicAgent?: number;
  private excludedAgents: number[] = [];

  readonly raw: boolean;

  constructor(private readonly policy: RelayPolicy = DEFAULT_RELAY_POLICY,
    private readonly allowCampusFallback: boolean = false) {
    this.raw = policy.supportsRaw();
  }

  async forward(request: RelayRequest): Promise<RelayResponse> {
    const target = request.url ?? '';
    const parsed = this.policy.allowed(target);
    if (!parsed) {
      console.warn(TAG, 'relay rejected reason=untrusted-url');
      return { kind: 'response', id: request.id ?? 0, error: '学校地址不受信任，已拒绝转发' };
    }
    const legacy = !this.raw;
    const auth = parsed.hostname === 'auth.wust.edu.cn';
    if (legacy && auth && parsed.pathname === '/lyuapServer/login') {
      const service = parsed.searchParams.get('service') ?? '';
      if (this.policy.allowed(service)?.hostname === 'bkjx.wust.edu.cn') {
        this.academicExchange = true;
      }
    }
    // raw-v1 的校园网代理回退由后端发起，手机收到后直接请求学校。
    const academic = legacy && (this.policy.campus(parsed.hostname) || (auth && this.academicExchange));
    let response = academic
      ? await this.forwardAcademic(request, parsed)
      : await relaySchoolRequest(request, this.policy);
    const method = request.method?.toUpperCase() === 'POST' ? 'POST' :
      !request.method || request.method.toUpperCase() === 'GET' ? 'GET' : 'other';
    let route = academic ? 'campus' : 'device';
    // 不重放认证请求或一次性票据，只为教务读请求提供可选的代理回退。
    if (this.raw && this.allowCampusFallback && method === 'GET' && parsed.hostname === 'bkjx.wust.edu.cn' &&
      this.policy.campus(parsed.hostname) && !parsed.searchParams.has('ticket') &&
      parsed.pathname !== '/jsxsd/sso.jsp' && response.error?.startsWith(DEVICE_NETWORK_FAILURE)) {
      response = await this.forwardAcademic(request, parsed, true);
      route = 'device-to-campus';
    }
    console.info(TAG, 'mode=' + (legacy ? 'legacy' : 'raw-v1') + ' relay=' + route + ' method=' + method +
      ' target=' + diagnosticTarget(parsed) + ' status=' + (response.status_code ?? 0) +
      ' ' + diagnosticResponse(parsed, response) + ' failed=' + !!response.error);
    if (response.error) console.warn(TAG, response.error);
    return response;
  }

  private async forwardAcademic(request: RelayRequest, target: url.URL, fallback: boolean = false): Promise<RelayResponse> {
    const id = request.id ?? 0;
    const method = (request.method ?? 'GET').toUpperCase();
    if (method !== 'GET' && method !== 'POST') return { kind: 'response', id, error: '不支持的请求方法' };
    if ((request.body_base64?.length ?? 0) > Math.ceil(MAX_BODY_BYTES / 3) * 4) {
      return { kind: 'response', id, error: '请求体过大' };
    }
    const client = http.createHttp();
    let lastError = '校园网代理暂不可用，请稍后重试';
    try {
      const attempts = fallback ? 1 : 4;
      for (let attempt = 0; attempt < attempts; attempt++) {
        const payload: CampusRequest = {
          method, url: target.href, require_agent: true, agent_id: this.academicAgent,
          exclude_agents: this.excludedAgents.length ? this.excludedAgents : undefined,
          headers: schoolHeaders(request.headers ?? {}), body_base64: request.body_base64
        };
        const result = await client.request(`${DEVICE_LOGIN_BASE}/CampusProxy/Support/request`, {
          method: http.RequestMethod.POST,
          header: { 'Content-Type': 'application/json', 'X-Wust-Proxy-Json': 'true', Platform: 'harmony' },
          extraData: JSON.stringify(payload), expectDataType: http.HttpDataType.STRING,
          connectTimeout: fallback ? 4000 : 15000, readTimeout: fallback ? 6000 : 35000,
          usingProxy: false, maxRedirects: 0, maxLimit: 15 * 1024 * 1024
        });
        if (result.responseCode !== 200 || typeof result.result !== 'string') {
          lastError = `校园网代理返回 HTTP ${result.responseCode}`;
          break;
        }
        const reply = JSON.parse(result.result) as CampusResponse;
        const status = reply.status_code ?? 0;
        const agent = reply.agent_id ?? 0;
        if (!Number.isSafeInteger(agent) || agent <= 0 || status < 100 || status > 599 ||
          (reply.body_base64?.length ?? 0) > Math.ceil(MAX_BODY_BYTES / 3) * 4) {
          if (typeof reply.code === 'number' && Number.isSafeInteger(reply.code) && reply.code !== 200) {
            lastError = `校园网代理返回业务码 ${reply.code}`;
          }
          break;
        }
        this.academicAgent = agent;
        if (method === 'GET' && target.hostname === 'auth.wust.edu.cn') {
          if (status === 404 && target.pathname === '/authserver/login') {
            this.excludedAgents.push(agent);
            this.academicAgent = undefined;
            target.pathname = '/lyuapServer/login';
            continue;
          }
          if (status === 200 && target.pathname === '/lyuapServer/login') {
            target.pathname = '/authserver/login';
            continue;
          }
        }
        return { kind: 'response', id, status_code: status, headers: reply.headers, body_base64: reply.body_base64 };
      }
    } catch (error) {
      lastError = `校园网代理连接失败：${formatNetworkError(error as Object, '网络错误')}`;
    } finally {
      client.destroy();
    }
    return { kind: 'response', id, error: lastError };
  }
}

/**
 * 本科设备登录：WebSocket + RSA-OAEP + AES-256-GCM。
 * 失败时抛出 Error，由调用方决定是否回退旧登录。
 */
class DeviceLoginUnavailableError extends Error {}

function supportedForm(prompt: SchoolVerificationPrompt): boolean {
  if (prompt.mode !== 'form' || !Array.isArray(prompt.fields) || !prompt.fields.length || prompt.fields.length > 8) return false;
  const names = new Set<string>();
  for (const field of prompt.fields) {
    if (!field || typeof field.name !== 'string' || !/^[A-Za-z][A-Za-z0-9_]{0,63}$/.test(field.name) ||
      field.name === 'constructor' || field.name === 'prototype' || names.has(field.name) ||
      (field.type && field.type !== 'text' && field.type !== 'number' && field.type !== 'password')) return false;
    names.add(field.name);
  }
  return true;
}

interface EnrollmentCode {
  credential: string;
  code: string;
}

async function resolveEnrollment(challenge: SchoolVerificationPrompt): Promise<EnrollmentCode> {
  const token = typeof challenge.token === 'string'
    ? challenge.token.trim().replace(/^otpauth:\/\/totp\//i, 'otpauth://totp/') : '';
  if (token.startsWith('otpauth://totp/')) {
    try {
      return { credential: token, code: await generateSchoolOtp(token, challenge.systemTime) };
    } catch {
      console.warn(TAG, 'enrollment URI unavailable, trying QR');
    }
  }
  if (typeof challenge.otpUrl !== 'string' || !challenge.otpUrl) throw new Error('缺少学校绑定信息');
  const credential = await readSchoolOtpEnrollment(challenge.otpUrl);
  return { credential, code: await generateSchoolOtp(credential, challenge.systemTime) };
}

export class UndergradDeviceLogin {
  static canFallback(error: Error): boolean {
    return error instanceof DeviceLoginUnavailableError;
  }

  static async login(studentId: string, password: string, interaction?: DeviceLoginInteraction,
    allowCampusFallback: boolean = false): Promise<DeviceLoginOutcome> {
    const username = studentId.trim();
    const socket = webSocket.createWebSocket();
    let schoolRelay = new LoginSchoolRelay();
    // A token can only be saved or exported after the school accepts its dynamic code.
    let otpToken = '';
    let otpSaved = false;
    let sessionKey: Uint8Array | undefined = undefined;
    let settled = false;
    let startSubmitted = false;
    let closed = false;
    let pendingDecodes = 0;
    let timer: number = -1;
    let startTimer: number = -1;

    return new Promise<DeviceLoginOutcome>((resolve, reject) => {
      const cleanup = (): void => {
        settled = true;
        otpToken = '';
        clearTimeout(timer);
        clearTimeout(startTimer);
        try {
          socket.close().catch((): void => {});
        } catch {}
      };
      const finish = (outcome: DeviceLoginOutcome): void => {
        if (settled) return;
        cleanup();
        resolve(outcome);
      };
      const fail = (message: string): void => {
        if (settled) return;
        console.warn(TAG, `connection ended before result startSubmitted=${startSubmitted}`);
        cleanup();
        reject(startSubmitted ? new Error(message) : new DeviceLoginUnavailableError(message));
      };
      const sendJson = async (payload: string, isStart: boolean = false): Promise<void> => {
        if (!sessionKey) throw new Error('加密通道尚未建立');
        const nonce = randomBytes(12);
        const encrypted = await aesGcmEncrypt(sessionKey, nonce, CLIENT_AAD, payload);
        if (settled) return;
        if (isStart) startSubmitted = true;
        const sent = await socket.send(JSON.stringify({ nonce: base64Encode(nonce), data: base64Encode(encrypted) }));
        if (!sent) throw new Error('登录消息发送失败');
        if (isStart) clearTimeout(startTimer);
      };

      interaction?.setCancel(() => finish({ code: 499, message: '已取消登录' }));
      timer = setTimeout(() => fail('登录超时，请重试'), interaction ? INTERACTIVE_TIMEOUT_MS : SESSION_TIMEOUT_MS);
      startTimer = setTimeout(() => fail('登录服务响应超时，请重试'), START_TIMEOUT_MS);

      socket.on('open', () => { console.info(TAG, 'relay connected'); });
      socket.on('close', () => {
        closed = true;
        // 服务端可能发出最终结果后立即关闭，先处理已经收到的消息。
        if (pendingDecodes === 0 && !settled) fail('登录连接已断开，请重试');
      });
      socket.on('error', () => {
        if (!settled) fail('无法连接登录服务，请检查网络');
      });
      socket.on('message', async (error: BusinessError, data: string | ArrayBuffer) => {
        try {
          if (settled) return;
          if (error) throw error;
          const raw = typeof data === 'string' ? data : bytesToString(new Uint8Array(data));
          const message = JSON.parse(raw) as ServerMessage;
          if (message.kind === 'key' && message.public_key && !sessionKey) {
            sessionKey = randomBytes(32);
            const encryptedKey = await encryptSessionKey(base64Decode(message.public_key), sessionKey);
            if (settled) return;
            const sent = await socket.send(JSON.stringify({ kind: 'key', encrypted_key: encryptedKey }));
            if (!sent) throw new Error('登录密钥发送失败');
            await sendJson(JSON.stringify({ kind: 'start', username, password }), true);
            return;
          }
          if (!startSubmitted || !sessionKey || !message.nonce || !message.data) return;
          pendingDecodes++;
          let payload: DevicePayload;
          try {
            const plain = await aesGcmDecrypt(sessionKey, base64Decode(message.nonce), SERVER_AAD,
              base64Decode(message.data));
            if (settled) return;
            payload = JSON.parse(plain) as DevicePayload;
            if (payload.kind === 'result' && payload.result) {
              const result = payload.result as DeviceLoginOutcome;
              console.info(TAG, `result code=${result.code}`);
              finish(payload.result as DeviceLoginOutcome);
              return;
            }
          } finally {
            pendingDecodes--;
            if (closed && pendingDecodes === 0 && !settled) fail('登录连接已断开，请重试');
          }
          if (closed || settled) return;
          if (payload.kind === 'request') {
            const response = await schoolRelay.forward(payload);
            if (settled || closed) return;
            await sendJson(JSON.stringify(response as RelayResponse));
            return;
          }
          if (payload.kind === 'challenge' && Number.isSafeInteger(payload.id) && payload.result) {
            const prompt = payload.result as SchoolVerificationPrompt;
            console.info(TAG, 'challenge route=' + (prompt.mode === 'form' ? 'form' :
              prompt.mode === 'webview' ? 'webview' : 'other') + ' interactive=' + !!interaction);
            const answer: SchoolVerificationAnswer = interaction && supportedForm(prompt)
              ? await interaction.prompt(prompt) : { action: 'cancel' };
            if (settled) return;
            const response: RelayResponse = { kind: 'response', id: payload.id, body_base64: JSON.stringify(answer) };
            await sendJson(JSON.stringify(response));
            return;
          }
          if (payload.kind === 'mfa' && payload.result && payload.id !== undefined) {
            const challenge = payload.result as SchoolVerificationPrompt;
            console.info(TAG, 'school verification requested');
            let answer: SchoolVerificationAnswer | undefined;
            if (challenge.op === 'save') {
              answer = { action: 'saved' };
              if (otpToken && !otpSaved) {
                try {
                  await saveSchoolOtp(username, otpToken);
                  otpSaved = true;
                } catch {
                  console.warn(TAG, 'school token device storage unavailable');
                }
              }
              if (challenge.exportToken && otpToken) answer.token = otpToken;
            } else {
              otpToken = '';
              otpSaved = false;
              const enrolling = challenge.op === 'enroll';
              let fallbackMessage: string | undefined;
              if (enrolling && !challenge.manual && !challenge.message) {
                try {
                  const enrollment = await resolveEnrollment(challenge);
                  if (settled) return;
                  otpToken = enrollment.credential;
                  answer = { action: 'code', code: enrollment.code };
                } catch {
                  console.warn(TAG, 'school enrollment unavailable, manual verification required');
                  fallbackMessage = '未能读取学校绑定信息。若已有「数盾OTP」动态码，请手动输入；否则请重新获取短信验证码。';
                }
              } else if (challenge.op === 'options' && challenge.bound && !challenge.manual && !challenge.message) {
                let token: string | undefined;
                try {
                  token = await loadSchoolOtp(username) || challenge.token;
                } catch {
                  token = challenge.token;
                }
                if (settled) return;
                if (token) {
                  try {
                    const code = await generateSchoolOtp(token, challenge.systemTime);
                    if (settled) return;
                    otpToken = token;
                    answer = { action: 'code', code };
                  } catch {
                    fallbackMessage = '手机验证暂时无法完成，请重新获取短信验证码';
                  }
                }
              }
              if (!answer) {
                if (settled) return;
                answer = interaction ? await interaction.prompt({
                  op: challenge.op,
                  phone: challenge.phone,
                  message: challenge.message || fallbackMessage,
                  bound: challenge.bound,
                  manual: enrolling || challenge.manual
                }) : { action: 'cancel' };
              }
            }
            if (settled) return;
            const response: RelayResponse = { kind: 'response', id: payload.id, body_base64: JSON.stringify(answer) };
            await sendJson(JSON.stringify(response));
          }
        } catch (error) {
          fail(`登录过程出错：${(error as Error).message ?? '未知错误'}`);
        }
      });

      RelayPolicyService.forLogin().then((policy: RelayPolicy): Promise<boolean> => {
        if (settled) return Promise.resolve(true);
        schoolRelay = new LoginSchoolRelay(policy, allowCampusFallback);
        const capabilities = schoolRelay.raw
          ? (interaction ? 'mfa-v2,raw-v1,challenge-v1' : 'mfa-v2,raw-v1') : 'mfa-v2';
        console.info(TAG, 'login capabilities=' + capabilities + ' interactive=' + !!interaction);
        return socket.connect(DEVICE_LOGIN_WS, { proxy: 'no-proxy', header: {
          Platform: 'harmony', 'X-Wust-Login-Capabilities': capabilities
        } });
      }).then((connected: boolean): void => {
        if (!connected) fail('无法连接登录服务，请检查网络');
      }).catch((): void => {
        fail('无法连接登录服务，请检查网络');
      });
    });
  }

  /** 用已有教务 Cookie 换取新的 App 会话；无需密码。 */
  static async complete(studentId: string, cookie: string): Promise<DeviceLoginOutcome> {
    const client = http.createHttp();
    try {
      const response = await client.request(`${DEVICE_LOGIN_BASE}/UnderGraduate/Support/deviceLogin/complete`, {
        method: http.RequestMethod.POST,
        header: {
          'Content-Type': 'application/json',
          'Platform': 'harmony',
          'Accept': 'application/json'
        },
        extraData: JSON.stringify({ student_id: studentId, cookie }),
        expectDataType: http.HttpDataType.STRING,
        connectTimeout: 15000,
        readTimeout: 30000,
        usingProxy: false,
        maxRedirects: 0
      });
      if (response.responseCode !== 200) {
        return { code: response.responseCode, message: '登录服务未能恢复会话' };
      }
      const body = typeof response.result === 'string' ? response.result : bytesToString(new Uint8Array(response.result as ArrayBuffer));
      const parsed = JSON.parse(body) as DeviceLoginOutcome;
      return parsed;
    } finally {
      client.destroy();
    }
  }
}
