/**
 * HomeworkHttp.ets — 第三方学习平台的 Cookie 会话请求
 *
 * 迁移来源：AndroidWustHelper HomeworkAssignmentSupport.buildCookieClient
 * （OkHttp CookieJar → 这里用显式的 Cookie 头维护，避免依赖系统 Cookie 存储）
 *
 * 用途：登录页采集到的 Cookie 只保存在本机，导入器直接访问各平台接口，
 * 不经过武科大助手后端，因此不能复用 HttpRequest 的后端节点改写。
 */
import { http } from '@kit.NetworkKit';
import { url } from '@kit.ArkTS';
import { MOBILE_USER_AGENT } from '../service/homework/ImportTypes';

export interface HomeworkResponse {
  code: number;
  body: string;
  headers: Record<string, string>;
}

export class HomeworkHttp {
  private cookies: Map<string, string> = new Map();
  private readonly rootDomain: string;

  constructor(cookies: Record<string, string>, rootDomain: string) {
    this.rootDomain = rootDomain;
    if (cookies) {
      const keys = Object.keys(cookies);
      for (let i = 0; i < keys.length; i++) {
        const value = cookies[keys[i]];
        if (keys[i] && value) this.cookies.set(keys[i], `${value}`);
      }
    }
  }

  cookieHeader(): string {
    const parts: string[] = [];
    this.cookies.forEach((value: string, key: string) => {
      parts.push(`${key}=${value}`);
    });
    return parts.join('; ');
  }

  static isPlatformUrl(target: string, rootDomain: string): boolean {
    try {
      const parsed = new url.URL(target);
      return parsed.protocol === 'https:' && !parsed.port && !parsed.username && !parsed.password &&
        (parsed.hostname === rootDomain || parsed.hostname.endsWith('.' + rootDomain));
    } catch {
      return false;
    }
  }

  async get(url: string, referer: string = '',
    extraHeaders?: Record<string, string>): Promise<HomeworkResponse> {
    return this.request(url, 'GET', referer, '', '', extraHeaders);
  }

  async postForm(url: string, body: Map<string, string>, referer: string = '',
    extraHeaders?: Record<string, string>): Promise<HomeworkResponse> {
    const parts: string[] = [];
    body.forEach((value: string, key: string) => {
      parts.push(`${encodeURIComponent(key)}=${encodeURIComponent(value)}`);
    });
    return this.request(url, 'POST', referer, parts.join('&'), 'application/x-www-form-urlencoded',
      extraHeaders);
  }

  async postJson(url: string, jsonBody: string, referer: string = '',
    extraHeaders?: Record<string, string>): Promise<HomeworkResponse> {
    return this.request(url, 'POST', referer, jsonBody, 'application/json', extraHeaders);
  }

  private async request(target: string, method: string, referer: string, body: string,
    contentType: string = '', extraHeaders?: Record<string, string>): Promise<HomeworkResponse> {
    for (let hop = 0; hop <= 5; hop++) {
      if (!HomeworkHttp.isPlatformUrl(target, this.rootDomain)) throw new Error('学习平台地址无效');
      const response = await this.requestOnce(target, method, referer, body, contentType, extraHeaders);
      const location = response.headers['location'];
      if (!location || ![301, 302, 303, 307, 308].includes(response.code)) return response;
      if (response.code === 303 || ((response.code === 301 || response.code === 302) && method === 'POST')) {
        method = 'GET';
        body = '';
        contentType = '';
      }
      target = new url.URL(location, target).href;
    }
    throw new Error('学习平台跳转次数过多');
  }

  private async requestOnce(target: string, method: string, referer: string, body: string,
    contentType: string, extraHeaders?: Record<string, string>): Promise<HomeworkResponse> {
    const header: Record<string, string> = {
      'User-Agent': MOBILE_USER_AGENT,
      'Accept-Language': 'zh-CN,zh;q=0.9'
    };
    if (extraHeaders) {
      const extraKeys = Object.keys(extraHeaders);
      for (let i = 0; i < extraKeys.length; i++) header[extraKeys[i]] = extraHeaders[extraKeys[i]];
    }
    const cookie = this.cookieHeader();
    if (cookie) header['Cookie'] = cookie;
    if (referer) header['Referer'] = referer;
    if (body && contentType) header['Content-Type'] = contentType;
    if (method === 'POST' && !header['Content-Type']) {
      header['Content-Type'] = 'application/x-www-form-urlencoded';
    }

    const client = http.createHttp();
    try {
      const response = await client.request(target, {
        method: method === 'POST' ? http.RequestMethod.POST : http.RequestMethod.GET,
        header: header,
        extraData: body ? body : undefined,
        expectDataType: http.HttpDataType.STRING,
        connectTimeout: 20000,
        readTimeout: 25000,
        usingCache: false,
        usingProxy: false,
        maxRedirects: 0,
        maxLimit: 8 * 1024 * 1024
      });
      const headers = HomeworkHttp.flattenHeaders(response.header);
      this.absorbCookies(headers['set-cookie']);
      return {
        code: response.responseCode,
        body: response.result as string,
        headers: headers
      };
    } finally {
      client.destroy();
    }
  }

  private static flattenHeaders(raw: Object | undefined): Record<string, string> {
    const out: Record<string, string> = {};
    if (!raw) return out;
    const record = raw as Record<string, Object>;
    const keys = Object.keys(record);
    for (let i = 0; i < keys.length; i++) {
      // 数组型响应头（Set-Cookie）用逗号拼接，交给 absorbCookies 拆分。
      out[keys[i].toLowerCase()] = `${record[keys[i]]}`;
    }
    return out;
  }

  private absorbCookies(setCookie: string): void {
    if (!setCookie) return;
    const segments = setCookie.split(/,(?=[^;]+=[^;]+)/);
    for (let i = 0; i < segments.length; i++) {
      const pair = segments[i].split(';')[0];
      const index = pair.indexOf('=');
      if (index <= 0) continue;
      const name = pair.substring(0, index).trim();
      const value = pair.substring(index + 1).trim();
      if (!name) continue;
      if (!value || value === 'deleted') this.cookies.delete(name);
      else this.cookies.set(name, value);
    }
  }
}
