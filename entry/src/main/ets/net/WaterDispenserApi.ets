import { HttpRequest } from './HttpRequest';
import { AppStorage } from '../store/AppStorage';

const BASE: string = 'https://i.ilife798.com';
interface WaterHeaders { Accept: string; ApplicationType: string; VersionCode: string; UserAgent: string; Authorization?: string; }
interface WaterLoginToken { token?: string; }
interface WaterLoginEnvelope extends WaterLoginToken { data?: WaterLoginToken; }
export class WaterDispenserApi {
  private static async request(path: string, method: 'GET' | 'POST' = 'GET', body?: Record<string, string>): Promise<string> {
    // 慧生活798 与武科大助手是独立账户体系，必须使用自己的令牌，
    // 不能读取/覆盖 WUST AppAuth 槽位。
    const token: string = (await AppStorage.getInstance().getWaterDispenserToken()).trim();
    const headers: Record<string, string> = {}; headers.Accept = 'application/json'; headers.ApplicationType = '1,1'; headers.VersionCode = '31006'; headers['User-Agent'] = 'Android_ilife798_3.1.6_minimal';
    if (token.length > 0) headers.Authorization = token;
    const result = await HttpRequest.get<string>(BASE + path, headers);
    return result.data;
  }
  static async captcha(seed: string): Promise<string> { const result = await HttpRequest.get<string>(`${BASE}/api/v1/captcha/?s=${encodeURIComponent(seed)}&r=${Date.now()}`); return result.data; }
  static async sendCode(phone: string, authCode: string, seed: string): Promise<string> { const result = await HttpRequest.postJson<string>(`${BASE}/api/v1/acc/login/code`, { un: phone, authCode, s: seed }, { Accept: 'application/json', ApplicationType: '1,1', VersionCode: '31006', 'User-Agent': 'Android_ilife798_3.1.6_minimal' }); return result.data; }
  static async login(phone: string, smsCode: string): Promise<WaterLoginEnvelope | string> { const result = await HttpRequest.postJson<WaterLoginEnvelope | string>(`${BASE}/api/v1/acc/login`, { un: phone, authCode: smsCode }, { Accept: 'application/json', ApplicationType: '1,1', VersionCode: '31006', 'User-Agent': 'Android_ilife798_3.1.6_minimal' }); if (result.response.responseCode < 200 || result.response.responseCode >= 300) {
      throw new Error('饮水机登录请求失败');
    }
    const payload = typeof result.data === 'string' ? JSON.parse(result.data) as WaterLoginEnvelope : result.data;
    const token = payload?.data?.token ?? payload?.token;
    if (typeof token !== 'string' || !token.trim()) throw new Error('饮水机登录响应缺少令牌');
    return token.trim(); }
  static async useQr(id: string): Promise<string> { return WaterDispenserApi.request(`/api/v1/qr/use?id=${encodeURIComponent(id)}`); }
  static async home(deviceId: string): Promise<string> { return WaterDispenserApi.request(`/api/v1/ui/app/dev/home/1?did=${encodeURIComponent(deviceId)}&apply=0`); }
  static async wallet(): Promise<string> { return WaterDispenserApi.request('/api/v1/acc/wallet/owner?all=true'); }
  static async start(deviceId: string): Promise<string> { return WaterDispenserApi.request(`/api/v1/dev/start?did=${encodeURIComponent(deviceId)}&upgrade=false&rcp=false&ptype=91&cnt=1&args=%7B%7D`); }
  static async end(deviceId: string): Promise<string> { return WaterDispenserApi.request(`/api/v1/dev/end?did=${encodeURIComponent(deviceId)}&rcp=false`); }
}
