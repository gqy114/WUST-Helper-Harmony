import { AppStorage } from '../store/AppStorage';
import { ApiService } from './ApiService';
import { campusJson, Club } from './CampusHomeApi';
import { DEVICE_LOGIN_BASE } from './UndergradDeviceLogin';

export interface ClubAlbumImage { image_url: string; caption?: string; }
export interface ClubSection { title: string; content: string; }
export interface ClubHistory { year: string; event: string; }
export interface ClubSpace extends Club {
  images?: ClubAlbumImage[];
  sections?: ClubSection[];
  history?: ClubHistory[];
  access?: ClubAccess;
}
interface ClubAccess { can_interact?: boolean; can_post?: boolean; role?: string; }
export interface ClubEntry {
  id: number;
  title?: string;
  content: string;
  display_name?: string;
  created_at?: string;
  image_url?: string;
  images?: string[];
}
export interface ClubApplication {
  id?: number;
  club_id?: number;
  club_name?: string;
  kind?: string;
  status?: string;
  created_at?: string;
  reason?: string;
}
export interface ClubCreatePayload {
  name: string;
  level: 'college' | 'school' | 'personal';
  college_name: string;
  emoji: string;
  badge: string;
  description: string;
  evidence: string;
  image_url: string;
}
export interface ClubInviteResult { club_id?: number; club_name?: string; already_member?: boolean; }
interface ClubEnvelope<T> { code: number; data?: T; message?: string; }

export class ClubSpaceApi {
  /** 与安卓端 WustParkApi 的门户接口保持一致。 */
  static mine(): Promise<Club[]> { return ClubSpaceApi.portalRequest<Club[]>('/mine'); }
  static applications(kind: string = 'claims'): Promise<ClubApplication[]> {
    return ClubSpaceApi.portalRequest<ClubApplication[]>(`/applications/${kind}`);
  }
  static create(payload: ClubCreatePayload): Promise<ClubApplication> {
    return ClubSpaceApi.portalRequest<ClubApplication>('/creations', JSON.stringify(payload));
  }
  static redeemInvite(token: string): Promise<ClubInviteResult> {
    return ClubSpaceApi.portalRequest<ClubInviteResult>('/invites/redeem', JSON.stringify({ token }));
  }
  static followDelta(id: number, delta: 1 | -1): Promise<{ followers?: number }> {
    return ClubSpaceApi.request<{ followers?: number }>(id, '/follow-delta', JSON.stringify({ delta }));
  }
  static space(id: number): Promise<ClubSpace> { return ClubSpaceApi.request<ClubSpace>(id, ''); }
  static board(id: number): Promise<ClubEntry[]> { return ClubSpaceApi.request<ClubEntry[]>(id, '/board'); }
  static posts(id: number, before: number): Promise<ClubEntry[]> {
    return ClubSpaceApi.request<ClubEntry[]>(id, `/posts?before=${before}`);
  }
  static replies(id: number, post: number): Promise<ClubEntry[]> {
    return ClubSpaceApi.request<ClubEntry[]>(id, `/posts/${post}/replies`);
  }
  static reply(id: number, post: number, content: string): Promise<boolean> {
    return ClubSpaceApi.request<boolean>(id, `/posts/${post}/replies`, JSON.stringify({ content }));
  }
  static publish(id: number, title: string, content: string): Promise<ClubEntry> {
    return ClubSpaceApi.request<ClubEntry>(id, '/posts', JSON.stringify({ title, content }));
  }
  static claim(id: number, evidence: string): Promise<boolean> {
    return ClubSpaceApi.request<boolean>(id, '/claims', JSON.stringify({ evidence }));
  }

  private static async portalRequest<T>(path: string, body?: string): Promise<T> {
    const storage = AppStorage.getInstance();
    const epoch = storage.getSessionEpoch();
    const sid = (await storage.getStudentId()).trim();
    if (!sid || !storage.isSessionCurrent(epoch)) throw new Error('请先登录武科大助手');
    let token = await storage.getAppAuthAccessTokenForSession(epoch, sid);
    if (!token || !await storage.hasUsableAppAuthToken()) {
      if (!storage.isSessionCurrent(epoch)) throw new Error('账号已切换，请重新登录');
      await ApiService.loginAppAuthFromSavedCredentials(storage);
      token = await storage.getAppAuthAccessTokenForSession(epoch, sid);
    }
    if (!token) throw new Error('助手会话已失效，请重新登录');
    const result = await campusJson<ClubEnvelope<T>>(`${DEVICE_LOGIN_BASE}/api/v1/clubs${path}`,
      { Authorization: 'Bearer ' + token, Platform: 'harmony', 'Content-Type': 'application/json' }, body);
    if (!storage.isSessionCurrent(epoch)) throw new Error('账号已切换，请重新登录');
    if (result.code !== 200 || result.data === null || result.data === undefined) {
      throw new Error(result.code === 401 ? '助手会话已失效，请重新登录' : result.message || '社团服务暂不可用');
    }
    return result.data;
  }

  private static async request<T>(id: number, path: string, body?: string): Promise<T> {
    if (!Number.isSafeInteger(id) || id < 1) throw new Error('社团编号无效');
    const storage = AppStorage.getInstance();
    const epoch = storage.getSessionEpoch();
    const sid = (await storage.getStudentId()).trim();
    if (!sid || !storage.isSessionCurrent(epoch)) throw new Error('请先登录武科大助手');
    let token = await storage.getAppAuthAccessTokenForSession(epoch, sid);
    if (!token || !await storage.hasUsableAppAuthToken()) {
      if (!storage.isSessionCurrent(epoch)) throw new Error('账号已切换，请重新打开社团空间');
      await ApiService.loginAppAuthFromSavedCredentials(storage);
      token = await storage.getAppAuthAccessTokenForSession(epoch, sid);
    }
    if (!token) throw new Error('助手会话已失效，请重新登录');
    const result = await campusJson<ClubEnvelope<T>>(`${DEVICE_LOGIN_BASE}/api/v1/clubs/${id}${path}`,
      { Authorization: 'Bearer ' + token, Platform: 'harmony', 'Content-Type': 'application/json' }, body);
    if (!storage.isSessionCurrent(epoch)) throw new Error('账号已切换，请重新打开社团空间');
    if (result.code !== 200 || result.data === null || result.data === undefined) {
      throw new Error(result.code === 401 ? '助手会话已失效，请重新登录' : result.message || '社团服务暂不可用');
    }
    return result.data;
  }
}
