import { http } from '@kit.NetworkKit';
import { AppStorage } from '../store/AppStorage';
import { TeachingSessionService } from '../service/TeachingSessionService';
import { ApiService } from './ApiService';
import { DEVICE_LOGIN_BASE } from './UndergradDeviceLogin';

export const CLUB_SITE: string = 'https://mobilevc.top';
const EVALUATION: string = '/UnderGraduate/Support/teachingEvaluation';

export interface Club {
  id: number;
  name: string;
  description?: string;
  cover_image?: string;
  college_name?: string;
  category_name?: string;
  tag?: string;
  members?: number;
  followers?: number;
  contact?: string;
  join_info?: string;
}
export interface ClubResults { clubs: Club[]; }
export interface ClubDetails { club: Club; }
export interface LaundryShop { id: string; name: string; }
export interface Washer { shopId: string; shopName: string; machineName: string; }
export interface LaundryMachine { id: string; name: string; status: number; statusText: string; }
export interface LaundryBuilding {
  shopId: string;
  shopName: string;
  building: string;
  totalCount: number;
  availableCount: number;
  machines: LaundryMachine[];
}
export interface EvaluationBatch { query: string; name: string; term: string; start: string; end: string; }
export interface EvaluationCourse {
  query: string;
  name: string;
  teacher: string;
  category?: string;
  score?: string;
  evaluated?: boolean;
  submitted?: boolean;
}
export interface EvaluationOption { id: string; label: string; selected?: boolean; score?: number; }
export interface EvaluationQuestion { id: string; title: string; options: EvaluationOption[]; }
export interface EvaluationForm {
  questions: EvaluationQuestion[];
  comment?: string;
  commentRequired?: boolean;
  sameOptionForbidden?: boolean;
  maxSameOptionCount?: number;
}
export interface EvaluationPlan { answers: Record<string, string>; score: number; }
interface Envelope<T> { code: number; data?: T; message?: string; }
interface EvalRequest {
  batchQuery: string;
  courseQuery?: string;
  answers?: Record<string, string>;
  comment?: string;
  template?: Record<string, string>;
  highest?: boolean;
}

export async function campusJson<T>(target: string, headers: Record<string, string> = {},
  body?: string, timeout: number = 15000): Promise<T> {
  const client = http.createHttp();
  try {
    const response = await client.request(target, {
      method: body === undefined ? http.RequestMethod.GET : http.RequestMethod.POST,
      header: headers, extraData: body, expectDataType: http.HttpDataType.STRING,
      connectTimeout: 8000, readTimeout: timeout, maxRedirects: 0
    });
    if (response.responseCode !== 200 || typeof response.result !== 'string') {
      throw new Error(`服务请求失败（HTTP ${response.responseCode}）`);
    }
    return JSON.parse(response.result) as T;
  } finally {
    client.destroy();
  }
}

function unwrap<T>(result: Envelope<T>): T {
  if (result.code !== 200 || result.data === undefined || result.data === null) {
    throw new Error(result.message || '服务暂未返回有效数据');
  }
  return result.data;
}

export class CampusHomeApi {
  static clubs(keyword: string, type: string, level: string): Promise<ClubResults> {
    return campusJson<ClubResults>(`${CLUB_SITE}/club-api/clubs?type=${encodeURIComponent(type)}&level=${encodeURIComponent(level)}&tag=all&keyword=${encodeURIComponent(keyword)}`);
  }

  static club(id: number): Promise<ClubDetails> {
    return campusJson<ClubDetails>(`${CLUB_SITE}/club-api/clubs/${id}`);
  }

  static cover(club: Club): string {
    const cover = club.cover_image ?? '';
    if (cover.startsWith('https://')) return cover;
    if (!cover || cover.startsWith('//') || cover.includes(':')) return '';
    return CLUB_SITE + (cover.startsWith('/') ? cover : '/' + cover);
  }

  private static async laundry<T>(path: string): Promise<T> {
    const storage = AppStorage.getInstance();
    const epoch = storage.getSessionEpoch();
    const sid = await storage.getStudentId();
    if (!sid || !storage.isSessionCurrent(epoch)) throw new Error('请先登录武科大助手');
    if (!await storage.hasUsableAppAuthToken()) await ApiService.loginAppAuthFromSavedCredentials(storage);
    const access = await storage.getAppAuthAccessTokenForSession(epoch, sid);
    if (!access) throw new Error('助手会话已失效，请重新登录');
    const response = await campusJson<Envelope<T>>(DEVICE_LOGIN_BASE + '/api/v1/laundry/' + path,
      { Authorization: 'Bearer ' + access, Platform: 'harmony' });
    if (!storage.isSessionCurrent(epoch)) throw new Error('账号已切换，请重新打开洗衣机');
    return unwrap(response);
  }

  static shops(): Promise<LaundryShop[]> { return CampusHomeApi.laundry<LaundryShop[]>('shops'); }
  static machines(shopId: string): Promise<string[]> {
    return CampusHomeApi.laundry<string[]>('machines?shopId=' + encodeURIComponent(shopId));
  }

  static buildings(shopId: string, names: string[] = []): Promise<LaundryBuilding[]> {
    const buildings = names.map((name: string) => '&building=' + encodeURIComponent(name)).join('');
    return CampusHomeApi.laundry<LaundryBuilding[]>('buildings?shopId=' + encodeURIComponent(shopId) + buildings);
  }

  static async evaluation<T>(path: string, body?: EvalRequest, silent: boolean = false): Promise<T> {
    const storage = AppStorage.getInstance();
    const epoch = storage.getSessionEpoch();
    if (await storage.getIsGraduate()) throw new Error('学生评价当前仅支持本科教务');
    if ((!silent && !await TeachingSessionService.ensureSession()) || !storage.isSessionCurrent(epoch)) {
      throw new Error('教务会话已失效，请重新登录');
    }
    for (let attempt = 0; attempt < 2; attempt++) {
      const cookie = await storage.getToken();
      if (!cookie || !storage.isSessionCurrent(epoch)) throw new Error('教务会话已失效，请重新登录');
      const result = await campusJson<Envelope<T>>(DEVICE_LOGIN_BASE + EVALUATION + '/' + path,
        { Cookie: cookie, Platform: 'harmony', 'Content-Type': 'application/json', 'Cache-Control': 'no-store' },
        body ? JSON.stringify(body) : undefined, silent ? 15000 : 120000);
      if (!storage.isSessionCurrent(epoch)) throw new Error('账号已切换，请重新打开学生评价');
      if (result.code !== 401 || silent || path === 'submit' || attempt > 0) return unwrap(result);
      if (!await TeachingSessionService.ensureSession(true)) break;
    }
    throw new Error('教务会话已失效，请重新登录');
  }
}
