import { HttpRequest } from './HttpRequest';
import { AppStorage } from '../store/AppStorage';

export interface WaterWalletSummary { name: string; cash: number; gift: number; total: number; }
interface WaterWalletEndpoint { name?: string; }
interface WaterWallet { ep?: WaterWalletEndpoint; olCash?: number | string; olGift?: number | string; total?: number | string; }
interface WaterWalletData { aw?: WaterWallet; eps?: WaterWallet[]; }
interface WaterWalletEnvelope { code?: number; message?: string; msg?: string; data?: WaterWalletData; }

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
    if (result.response.responseCode < 200 || result.response.responseCode >= 300) {
      throw new Error('饮水机服务请求失败');
    }
    return typeof result.data === 'string' ? result.data : JSON.stringify(result.data);
  }
  static async captcha(seed: string): Promise<string> { const result = await HttpRequest.get<string>(`${BASE}/api/v1/captcha/?s=${encodeURIComponent(seed)}&r=${Date.now()}`); return result.data; }
  static async sendCode(phone: string, authCode: string, seed: string): Promise<string> { const result = await HttpRequest.postJson<string>(`${BASE}/api/v1/acc/login/code`, { un: phone, authCode, s: seed }, { Accept: 'application/json', ApplicationType: '1,1', VersionCode: '31006', 'User-Agent': 'Android_ilife798_3.1.6_minimal' }); return result.data; }
  static async login(phone: string, smsCode: string): Promise<string> { const result = await HttpRequest.postJson<WaterLoginEnvelope | string>(`${BASE}/api/v1/acc/login`, { un: phone, authCode: smsCode }, { Accept: 'application/json', ApplicationType: '1,1', VersionCode: '31006', 'User-Agent': 'Android_ilife798_3.1.6_minimal' }); if (result.response.responseCode < 200 || result.response.responseCode >= 300) {
      throw new Error('饮水机登录请求失败');
    }
    let payload: WaterLoginEnvelope | undefined;
    if (typeof result.data === 'string') {
      try {
        payload = JSON.parse(result.data) as WaterLoginEnvelope;
      } catch {
        throw new Error('饮水机登录响应解析失败');
      }
    } else {
      payload = result.data;
    }
    if (!payload || typeof payload !== 'object') throw new Error('饮水机登录响应无效');
    const token = payload?.data?.token ?? payload?.token;
    if (typeof token !== 'string' || !token.trim()) throw new Error('饮水机登录响应缺少令牌');
    return token.trim(); }
  static async useQr(id: string): Promise<string> { return WaterDispenserApi.request(`/api/v1/qr/use?id=${encodeURIComponent(id)}`); }
  static async home(deviceId: string): Promise<string> { return WaterDispenserApi.request(`/api/v1/ui/app/dev/home/1?did=${encodeURIComponent(deviceId)}&apply=0`); }
  private static walletNumber(value: number | string | undefined): number {
    if (value === undefined || value === null || value === '') return 0;
    const number = Number(value);
    return Number.isFinite(number) ? number : 0;
  }
  private static parseWallet(raw: string): WaterWalletSummary {
    let envelope: WaterWalletEnvelope;
    try {
      envelope = JSON.parse(raw) as WaterWalletEnvelope;
    } catch {
      throw new Error('账户余额响应解析失败');
    }
    if (!envelope || typeof envelope !== 'object' || !envelope.data && envelope.code === undefined) {
      throw new Error('账户余额响应无效');
    }
    if (envelope.code !== undefined && envelope.code !== 0 && envelope.code !== 200) {
      throw new Error(envelope.message || envelope.msg || '账户余额获取失败');
    }
    const data = envelope.data;
    const wallets = data && Array.isArray(data.eps) ? data.eps : [];
    const wallet = data && data.aw ? data.aw : (wallets.length > 0 ? wallets[0] : undefined);
    if (!wallet) return { name: '', cash: 0, gift: 0, total: 0 };
    const cash = WaterDispenserApi.walletNumber(wallet.olCash);
    const gift = WaterDispenserApi.walletNumber(wallet.olGift);
    const total = wallet.total === undefined || wallet.total === null || wallet.total === ''
      ? cash + gift : WaterDispenserApi.walletNumber(wallet.total);
    return {
      name: wallet.ep && wallet.ep.name ? wallet.ep.name : '',
      cash,
      gift,
      total,
    };
  }
  static async wallet(): Promise<string> { return WaterDispenserApi.request('/api/v1/acc/wallet/owner?all=true'); }
  /** 解析 /acc/wallet/owner 的 aw / eps[0] 钱包，返回实际余额。 */
  static async walletSummary(): Promise<WaterWalletSummary> {
    return WaterDispenserApi.parseWallet(await WaterDispenserApi.wallet());
  }
  static async start(deviceId: string): Promise<string> { return WaterDispenserApi.request(`/api/v1/dev/start?did=${encodeURIComponent(deviceId)}&upgrade=false&rcp=false&ptype=91&cnt=1&args=%7B%7D`); }
  static async end(deviceId: string): Promise<string> { return WaterDispenserApi.request(`/api/v1/dev/end?did=${encodeURIComponent(deviceId)}&rcp=false`); }
}
