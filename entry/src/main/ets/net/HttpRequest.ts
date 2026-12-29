/**
 * 低层 HTTP 封装，对应原 Android 端 OkHttp + CommonRequest
 */
import { http } from '@kit.NetworkKit';
import { AppStorage } from '../store/AppStorage';

const TAG = 'HttpRequest';

export type HttpMethod = 'GET' | 'POST' | 'PUT' | 'DELETE';

export interface RequestResult<T> {
  response: http.HttpResponse;
  data: T;
}

interface BackendTarget {
  url: string;
  index: number;
}

interface BackendHealth {
  failures: number;
  unhealthyUntil: number;
  lastSuccess: number;
}

export class HttpRequest {
  private static readonly BACKENDS: string[] = [
    'https://lyzyy.love:8081',
    'http://port.happylandmc.cc:52144'
  ];
  private static preferredBackend: number = 0;
  private static readonly backendHealth: BackendHealth[] = [
    { failures: 0, unhealthyUntil: 0, lastSuccess: 0 },
    { failures: 0, unhealthyUntil: 0, lastSuccess: 0 }
  ];
  private static readonly FAILURE_THRESHOLD: number = 2;
  private static readonly UNHEALTHY_MS: number = 30_000;

  static getPreferredBackendBase(): string {
    return HttpRequest.BACKENDS[HttpRequest.chooseBackend()];
  }

  private static isBackendHealthy(index: number, now: number = Date.now()): boolean {
    return index >= 0 && index < HttpRequest.backendHealth.length &&
      HttpRequest.backendHealth[index].unhealthyUntil <= now;
  }

  private static chooseBackend(): number {
    const preferred = HttpRequest.preferredBackend;
    if (HttpRequest.isBackendHealthy(preferred)) return preferred;
    const fallback = preferred === 0 ? 1 : 0;
    if (HttpRequest.isBackendHealthy(fallback)) return fallback;
    // 两个节点都在冷却时仍然尝试原首选节点，避免永久卡死。
    return preferred;
  }

  private static recordSuccess(index: number): void {
    if (index < 0 || index >= HttpRequest.backendHealth.length) return;
    const health = HttpRequest.backendHealth[index];
    health.failures = 0;
    health.unhealthyUntil = 0;
    health.lastSuccess = Date.now();
    // 只有当前首选节点已经不可用时才提升成功节点，避免并发请求的晚到成功
    // 把刚刚选定的节点无条件改回去。
    if (!HttpRequest.isBackendHealthy(HttpRequest.preferredBackend) &&
      HttpRequest.isBackendHealthy(index)) {
      HttpRequest.preferredBackend = index;
    }
  }

  private static recordFailure(index: number): void {
    if (index < 0 || index >= HttpRequest.backendHealth.length) return;
    const health = HttpRequest.backendHealth[index];
    health.failures++;
    if (health.failures >= HttpRequest.FAILURE_THRESHOLD) {
      health.unhealthyUntil = Date.now() + HttpRequest.UNHEALTHY_MS;
      const fallback = index === 0 ? 1 : 0;
      if (HttpRequest.preferredBackend === index && HttpRequest.isBackendHealthy(fallback)) {
        HttpRequest.preferredBackend = fallback;
      }
    }
  }

  private static safeUrl(url: string): string {
    const match = /^([a-z][a-z0-9+.-]*:\/\/[^/?#]+)([^?#]*)/i.exec(url);
    return match ? `${match[1]}${match[2]}` : url.split('?')[0].split('#')[0];
  }

  private static backendTargets(url: string, pinBackend: boolean = false,
    secure: boolean = false): BackendTarget[] {
    const mainMatch = url.match(/^https?:\/\/(?:www\.)?lyzyy\.love(?::8081)?(?=\/|$)/i);
    const backupMatch = url.match(/^http:\/\/port\.happylandmc\.cc:52144(?=\/|$)/i);
    const matched = mainMatch?.[0] || backupMatch?.[0] || '';
    let targets: BackendTarget[];
    if (!matched) {
      // 未识别的域名（例如第三方服务）保持原样，不做节点改写。
      targets = [{ url, index: -1 }];
    } else if (pinBackend) {
      targets = [{ url, index: backupMatch ? 1 : 0 }];
    } else {
      const path = url.substring(matched.length);
      // 调用方显式传入备用节点地址时从该节点开始；否则从当前首选节点开始故障切换。
      const first = backupMatch ? 1 : HttpRequest.chooseBackend();
      const second = first === 0 ? 1 : 0;
      targets = [
        { url: `${HttpRequest.BACKENDS[first]}${path}`, index: first },
        { url: `${HttpRequest.BACKENDS[second]}${path}`, index: second }
      ];
    }
    if (!secure) return targets;
    // 含学号/密码/令牌的请求只允许走证书校验过的 HTTPS：
    // 既排除切换后的 HTTP 备用节点，也排除调用方直接传入的 http:// 地址。
    return targets.filter((item: BackendTarget) => item.url.startsWith('https://'));
  }

  static async request<T>(
    url: string,
    method: HttpMethod,
    options?: {
      headers?: Record<string, string>;
      body?: Record<string, string>;
      rawBody?: string;
      expectDataType?: http.HttpDataType;
      /** form表单，true代表application/x‑www‑form‑urlencoded */
      isForm?: boolean;
      /** 多步骤会话必须固定在创建会话的节点，不参与故障切换。 */
      pinBackend?: boolean;
      /** 自定义读取超时；研究生登录/课表要后端现登录，耗时明显长于普通接口。 */
      readTimeoutMs?: number;
      /** 敏感请求（学号、密码、令牌）：只允许 HTTPS 节点。 */
      secure?: boolean;
    },
  ): Promise<RequestResult<T>> {
    {
      let header: Record<string, string> = {
        Platform: 'android',
        ...options?.headers,
      };

      let extraData: string | undefined;
      if (options?.rawBody !== undefined) {
        header['Content-Type'] = 'application/json';
        extraData = options.rawBody;
      } else if (options?.body) {
        if (options.isForm) {
          // form‑urlencoded表单格式，用于登录
          header['Content-Type'] = 'application/x-www-form-urlencoded';
          extraData = Object.entries(options.body)
            .map(([k, v]) => `${encodeURIComponent(k)}=${encodeURIComponent(v)}`)
            .join('&');
        } else {
          header['Content-Type'] = 'application/json';
          extraData = JSON.stringify(options.body);
        }
      }

      let requestUrl = url;
      let requestMethod = method === 'GET' ? http.RequestMethod.GET
        : (method === 'PUT' ? http.RequestMethod.PUT
          : (method === 'DELETE' ? http.RequestMethod.DELETE : http.RequestMethod.POST));
      // 代理请求会把原始 header（可能含令牌/Cookie）打包进 body，
      // 所以要在改写之前先判断是否敏感。
      let secureRequest = HttpRequest.needsSecure(options, header);
      if (await HttpRequest.shouldUseCampusProxy(url)) {
        extraData = JSON.stringify({ method, url, headers: header, body: extraData ?? '' });
        requestUrl = 'https://lyzyy.love:8081/CampusProxy/Support/request';
        requestMethod = http.RequestMethod.POST;
        header = { 'Content-Type': 'application/json' };
        // 信封里带着原始认证信息，代理请求一律只走 HTTPS 节点。
        secureRequest = true;
        console.info(TAG, `campus proxy enabled for ${method} ${HttpRequest.safeUrl(url)}`);
      }

      const targets = HttpRequest.backendTargets(requestUrl, options?.pinBackend ?? false, secureRequest);
      if (targets.length === 0) {
        // 敏感请求找不到 HTTPS 节点时直接失败，绝不降级到 HTTP。
        throw new Error('sensitive request requires https backend');
      }
      for (let index = 0; index < targets.length; index++) {
        const target = targets[index];
        const httpRequest = http.createHttp();
        try {
          const response = await httpRequest.request(target.url, {
            method: requestMethod,
            header,
            extraData,
            expectDataType: options?.expectDataType ?? http.HttpDataType.STRING,
            // 多节点按顺序尝试，单节点连接超时不宜过长。
            connectTimeout: 10000,
            readTimeout: options?.readTimeoutMs ?? 20000
          });
          console.info(TAG, `${method} ${HttpRequest.safeUrl(target.url)} responseCode=${response.responseCode}`);
          const unavailable = response.responseCode === 502 || response.responseCode === 503 || response.responseCode === 504;
          if (target.index >= 0 && unavailable) HttpRequest.recordFailure(target.index);
          if (target.index >= 0 && unavailable && index + 1 < targets.length) {
            // 写请求可能已经到达后端，不在公共层自动重放；下次请求使用新首选节点。
            if (method === 'GET') continue;
          } else if (target.index >= 0 && !unavailable) {
            HttpRequest.recordSuccess(target.index);
          }
          let data: T;
          try {
            data = JSON.parse(response.result as string) as T;
          } catch {
            // 教务取数接口在解析链第一步返回 HTML 页面串，不是 JSON。
            data = response.result as T;
          }
          return { response, data };
        } catch (err) {
          const errorType = err instanceof Error ? err.name : typeof err;
          console.error(TAG, `网络请求异常 ${HttpRequest.safeUrl(target.url)}：${errorType}`);
          if (target.index >= 0) HttpRequest.recordFailure(target.index);
          if (target.index >= 0 && index + 1 < targets.length) {
            if (method === 'GET') continue;
          }
          throw err;
        } finally {
          httpRequest.destroy();
        }
      }
      throw new Error('all backend nodes unavailable');
    }
  }

  /**
   * 是否按敏感请求处理：显式 secure，或请求头里带了认证信息。
   * 这样新增的接口即使忘了传 secure，也不会把令牌/Cookie 发到 HTTP 节点。
   */
  private static needsSecure(options: { secure?: boolean } | undefined,
    header: Record<string, string>): boolean {
    if (options?.secure === true) return true;
    const keys = Object.keys(header);
    for (let i = 0; i < keys.length; i++) {
      const key = keys[i].toLowerCase();
      if (key === 'authorization' || key === 'cookie' || key === 'token') return true;
    }
    return false;
  }

  private static async shouldUseCampusProxy(url: string): Promise<boolean> {
    const enabled = await AppStorage.getInstance().getSettingBool('useCampusProxy', false);
    return enabled && /^https:\/\/([a-z0-9-]+\.)*wust\.edu\.cn(?::\d+)?(?:\/|$)/i.test(url);
  }

  /** post json请求 */
  static async postJson<T>(
    url: string,
    body: Record<string, string>,
    extraHeaders?: Record<string, string>,
    readTimeoutMs?: number,
    secure: boolean = false,
  ): Promise<RequestResult<T>> {
    return HttpRequest.request<T>(url, 'POST', {
      body,
      headers: extraHeaders,
      isForm:false,
      readTimeoutMs,
      secure
    });
  }

  /** 发送到 URL 指定的节点，用于必须保持同一服务端会话的多步骤请求。 */
  static async postJsonPinned<T>(
    url: string,
    body: Record<string, string>,
    extraHeaders?: Record<string, string>,
    secure: boolean = false,
  ): Promise<RequestResult<T>> {
    return HttpRequest.request<T>(url, 'POST', {
      body,
      headers: extraHeaders,
      isForm: false,
      pinBackend: true,
      secure
    });
  }

  /** post form表单，登录要用这个！ */
  static async postForm<T>(
    url: string,
    body: Record<string, string>,
    extraHeaders?: Record<string, string>,
    secure: boolean = false,
  ): Promise<RequestResult<T>> {
    return HttpRequest.request<T>(url, 'POST', {
      body,
      headers: extraHeaders,
      isForm:true,
      secure
    });
  }

  static async get<T>(
    url: string,
    extraHeaders?: Record<string, string>,
    secure: boolean = false,
  ): Promise<RequestResult<T>> {
    return HttpRequest.request<T>(url, 'GET', { headers: extraHeaders, secure });
  }

  static async postRawJson<T>(url: string, jsonBody: string, extraHeaders?: Record<string, string>,
    secure: boolean = false): Promise<RequestResult<T>> {
    return HttpRequest.request<T>(url, 'POST', {
      headers: extraHeaders,
      expectDataType: http.HttpDataType.STRING,
      rawBody: jsonBody,
      secure
    });
  }

  static async delete<T>(
    url: string,
    extraHeaders?: Record<string, string>,
    secure: boolean = false,
  ): Promise<RequestResult<T>> {
    return HttpRequest.request<T>(url, 'DELETE', { headers: extraHeaders, secure });
  }
}


