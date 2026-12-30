import { AppStorage } from '../store/AppStorage';
import { ApiService } from './ApiService';
import { campusJson, Club } from './CampusHomeApi';
import { http } from '@kit.NetworkKit';
import { DEVICE_LOGIN_BASE } from './UndergradDeviceLogin';

/** 社团邀请二维码协议，与 Android 端保持一致。 */
export const CLUB_INVITE_QR_PREFIX = 'wusthelper://club-invite/';

export interface ClubAlbumImage { image_url: string; caption?: string; sort_order?: number; }
export interface ClubSection { title: string; content: string; sort_order?: number; }
export interface ClubHistory { year: string; event: string; }
export interface ClubSpace extends Club {
  images?: ClubAlbumImage[];
  sections?: ClubSection[];
  history?: ClubHistory[];
  access?: ClubAccess;
}
export interface ClubAccess {
  can_interact?: boolean;
  can_post?: boolean;
  can_manage?: boolean;
  role?: string;
  is_member?: boolean;
  is_hidden?: boolean;
  is_admin?: boolean;
}
export interface ClubMember {
  user_id: number;
  display_name?: string;
  avatar?: string;
  role?: string;
  hidden?: boolean;
  is_self?: boolean;
  badge?: string;
  emoji?: string;
}
export interface ClubMemberMeta {
  members: ClubMember[];
  hidden_count?: number;
  total_count?: number;
  can_manage?: boolean;
}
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
export interface ClubInviteResult {
  club_id?: number;
  club_name?: string;
  token?: string;
  expires_at?: string;
  already_member?: boolean;
}
export interface ClubReview {
  id: number;
  club_id?: number;
  club_name?: string;
  name?: string;
  title?: string;
  content?: string;
  description?: string;
  evidence?: string;
  image_url?: string;
  student_id?: string;
  status?: string;
  reason?: string;
  created_at?: string;
  start_date?: string;
  end_date?: string;
}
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
    const normalizedToken = ClubSpaceApi.extractInviteToken(token);
    return ClubSpaceApi.portalRequest<ClubInviteResult>('/invites/redeem', JSON.stringify({ token: normalizedToken }));
  }
  static extractInviteToken(value: string): string {
    const text = value.trim();
    const token = text.startsWith(CLUB_INVITE_QR_PREFIX)
      ? text.substring(CLUB_INVITE_QR_PREFIX.length).trim()
      : text;
    if (!token) throw new Error('邀请二维码内容为空');
    return token;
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
  static publishWithImages(id: number, title: string, content: string, images: string[]): Promise<ClubEntry> {
    return ClubSpaceApi.request<ClubEntry>(id, '/posts', JSON.stringify({ title, content, images }));
  }
  static claim(id: number, evidence: string): Promise<boolean> {
    return ClubSpaceApi.request<boolean>(id, '/claims', JSON.stringify({ evidence }));
  }
  static createInvite(id: number): Promise<ClubInviteResult> {
    return ClubSpaceApi.request<ClubInviteResult>(id, '/invites', '{}', http.RequestMethod.POST);
  }
  static members(id: number, includeMeta: boolean = true): Promise<ClubMemberMeta | ClubMember[]> {
    return ClubSpaceApi.request<ClubMemberMeta | ClubMember[]>(id,
      includeMeta ? '/members?include_meta=1' : '/members');
  }
  static lookupMember(id: number, studentId: string): Promise<ClubMember[]> {
    return ClubSpaceApi.request<ClubMember[]>(id, `/member-lookup?student_id=${encodeURIComponent(studentId)}`);
  }
  static addMember(id: number, userId: number): Promise<boolean> {
    return ClubSpaceApi.request<boolean>(id, `/members/${userId}`, '{}', http.RequestMethod.PUT);
  }
  static removeMember(id: number, userId: number): Promise<boolean> {
    return ClubSpaceApi.request<boolean>(id, `/members/${userId}`, undefined, http.RequestMethod.DELETE);
  }
  static setMemberRole(id: number, userId: number, role: 'manager' | 'member'): Promise<boolean> {
    return ClubSpaceApi.request<boolean>(id, `/members/${userId}/role`, JSON.stringify({ role }), http.RequestMethod.PUT);
  }
  static setMemberVisibility(id: number, hidden: boolean): Promise<boolean> {
    return ClubSpaceApi.request<boolean>(id, '/member-visibility', JSON.stringify({ hidden }), http.RequestMethod.PUT);
  }
  static deletePost(id: number, postId: number): Promise<boolean> {
    return ClubSpaceApi.request<boolean>(id, `/posts/${postId}`, undefined, http.RequestMethod.DELETE);
  }
  static deleteReply(id: number, postId: number, replyId: number): Promise<boolean> {
    return ClubSpaceApi.request<boolean>(id, `/posts/${postId}/replies/${replyId}`, undefined, http.RequestMethod.DELETE);
  }
  static updateClub(id: number, fields: Record<string, Object>): Promise<boolean> {
    return ClubSpaceApi.request<boolean>(id, '', JSON.stringify(fields), http.RequestMethod.PUT);
  }
  static createBoard(id: number, title: string, content: string, imageUrl: string = ''): Promise<boolean> {
    return ClubSpaceApi.request<boolean>(id, '/board', JSON.stringify({ title, content, image_url: imageUrl }), http.RequestMethod.POST);
  }
  static updateBoard(id: number, postId: number, title: string, content: string, imageUrl: string = ''): Promise<boolean> {
    return ClubSpaceApi.request<boolean>(id, `/board/${postId}`,
      JSON.stringify({ title, content, image_url: imageUrl }), http.RequestMethod.PUT);
  }
  static deleteBoard(id: number, postId: number): Promise<boolean> {
    return ClubSpaceApi.request<boolean>(id, `/board/${postId}`, undefined, http.RequestMethod.DELETE);
  }
  static permissions(): Promise<{ is_admin?: boolean }> {
    return ClubSpaceApi.portalRequest<{ is_admin?: boolean }>('/permissions');
  }
  static adminReviews(kind: 'claims' | 'creations' | 'banners'): Promise<ClubReview[]> {
    return ClubSpaceApi.portalRequest<ClubReview[]>(`/admin/reviews/${kind}`);
  }
  static reviewAdmin(kind: 'claims' | 'creations' | 'banners', id: number,
    approve: boolean, reason: string = ''): Promise<boolean> {
    return ClubSpaceApi.portalRequest<boolean>(`/admin/reviews/${kind}/${id}`,
      JSON.stringify({ approve, reason }));
  }

  private static async portalRequest<T>(path: string, body?: string, method?: http.RequestMethod): Promise<T> {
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
      { Authorization: 'Bearer ' + token, Platform: 'harmony', 'Content-Type': 'application/json' }, body, 15000, method);
    if (!storage.isSessionCurrent(epoch)) throw new Error('账号已切换，请重新登录');
    if (result.code !== 200 || result.data === null || result.data === undefined) {
      throw new Error(result.code === 401 ? '助手会话已失效，请重新登录' : result.message || '社团服务暂不可用');
    }
    return result.data;
  }

  private static async request<T>(id: number, path: string, body?: string,
    method?: http.RequestMethod): Promise<T> {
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
      { Authorization: 'Bearer ' + token, Platform: 'harmony', 'Content-Type': 'application/json' }, body, 15000, method);
    if (!storage.isSessionCurrent(epoch)) throw new Error('账号已切换，请重新打开社团空间');
    if (result.code !== 200 || result.data === null || result.data === undefined) {
      throw new Error(result.code === 401 ? '助手会话已失效，请重新登录' : result.message || '社团服务暂不可用');
    }
    return result.data;
  }
}
