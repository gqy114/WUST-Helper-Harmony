/**
 * 低层 HTTP 封装，对应原 Android 端 OkHttp + CommonRequest
 */
import { http } from '@kit.NetworkKit';
import { AppStorage } from '../store/AppStorage';

const TAG = 'HttpRequest';
// 统一限制 JSON/文本接口的响应体，避免异常响应占满应用内存。
// 图片、地图等大文件不经过此封装，使用各自更严格的下载上限。
const DEFAULT_MAX_RESPONSE_BYTES: number = 8 * 1024 * 1024;
const DEFAULT_CONNECT_TIMEOUT_MS: number = 10_000;
const DEFAULT_READ_TIMEOUT_MS: number = 20_000;

export type HttpMethod = 'GET' | 'POST' | 'PUT';

export interface RequestResult<T> {
  response: http.HttpResponse;
  data: T;
}

interface BackendTarget {
  url: string;
  index: number;
}

export class HttpRequest {
  private static readonly BACKENDS: string[] = [
    'https://lyzyy.love:8081',
    'https://port.happylandmc.cc:52145'
  ];
  private static preferredBackend: number = 0;

  static getPreferredBackendBase(): string {
    return HttpRequest.BACKENDS[HttpRequest.preferredBackend];
  }

  private static backendTargets(url: string, pinBackend: boolean = false,
    secure: boolean = false): BackendTarget[] {
    const mainMatch = url.match(/^https?:\/\/(?:www\.)?lyzyy\.love(?::8081)?(?=\/|$)/i);
    const backupMatch = url.match(/^https?:\/\/port\.happylandmc\.cc:(?:52144|52145)(?=\/|$)/i);
    const matched = mainMatch?.[0] || backupMatch?.[0] || '';
    let targets: BackendTarget[];
    if (!matched) {
      // 未识别的域名（例如第三方服务）保持原样，不做节点改写。
      targets = [{ url, index: -1 }];
    } else if (pinBackend) {
      targets = [{ url, index: -1 }];
    } else {
      const path = url.substring(matched.length);
      // 调用方显式传入备用节点地址时从该节点开始；否则从当前首选节点开始故障切换。
      const first = backupMatch ? 1 : HttpRequest.preferredBackend;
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
      /** 是否允许本次请求更新全局首选节点；显式备用地址或探测请求应设为 false。 */
      updatePreferredBackend?: boolean;
      /** 自定义读取超时；研究生登录/课表要后端现登录，耗时明显长于普通接口。 */
      readTimeoutMs?: number;
      /** 自定义响应体上限，单位为字节。默认 8 MiB。 */
      maxResponseBytes?: number;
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
        : (method === 'PUT' ? http.RequestMethod.PUT : http.RequestMethod.POST);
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
        console.info(TAG, `campus proxy enabled for ${method} ${url}`);
      }

      const isExplicitBackup = /^https?:\/\/port\.happylandmc\.cc:(?:52144|52145)(?=\/|$)/i.test(requestUrl);
      const allowUpdatePreferred = !(options?.pinBackend ?? false) &&
        options?.updatePreferredBackend !== false && !isExplicitBackup;
      const targets = HttpRequest.backendTargets(requestUrl, options?.pinBackend ?? false, secureRequest);
      if (targets.length === 0) {
        // 敏感请求找不到 HTTPS 节点时直接失败，绝不降级到 HTTP。
        throw new Error('当前安全请求需要 HTTPS 服务节点，请稍后重试');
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
            connectTimeout: DEFAULT_CONNECT_TIMEOUT_MS,
            readTimeout: options?.readTimeoutMs ?? DEFAULT_READ_TIMEOUT_MS,
            maxLimit: options?.maxResponseBytes ?? DEFAULT_MAX_RESPONSE_BYTES
          });
          console.info(TAG, `${method} ${target.url} responseCode=${response.responseCode}`);
          const unavailable = response.responseCode === 502 || response.responseCode === 503 || response.responseCode === 504;
          if (target.index >= 0 && unavailable && index + 1 < targets.length) {
            if (allowUpdatePreferred) {
              HttpRequest.preferredBackend = targets[index + 1].index;
            }
            // 写请求可能已经到达后端，不在公共层自动重放；下次请求使用新首选节点。
            if (method === 'GET') continue;
          } else if (target.index >= 0 && !unavailable) {
            if (allowUpdatePreferred) {
              HttpRequest.preferredBackend = target.index;
            }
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
          console.error(TAG, `网络请求异常 ${target.url}：${JSON.stringify(err)}`);
          if (target.index >= 0 && index + 1 < targets.length) {
            if (allowUpdatePreferred) {
              HttpRequest.preferredBackend = targets[index + 1].index;
            }
            if (method === 'GET') continue;
          }
          throw err;
        } finally {
          httpRequest.destroy();
        }
      }
      throw new Error('服务暂时不可用，请稍后重试');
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
}


