/**
 * 业务 API 层，对应原 Android 端 NewApiHelper 中的部分方法
 * 仅包含 LaunchActivity 涉及的接口
 */
import { HttpRequest } from './HttpRequest';
import {
  BaseResponse,
  TokenDataContent,
  GraduateLoginDataContent,
  AppAuthDataContent,
} from '../model/BaseResponse';
import { AppStorage } from '../store/AppStorage';
import type { DeviceAppAuth, DeviceLoginOutcome } from './UndergradDeviceLogin';
import { UndergradDeviceLogin } from './UndergradDeviceLogin';

// 从 WustApi.java 抽取的常量子集
// 登录接口以 iOS 接口文档为准：本科生换取教务 Cookie，研究生直接返回个人信息。
// 当前 Go 后端与其余本科教务接口统一部署在 8081 端口；443 反向代理保留为故障回退。
export const UG_LOGIN_V2 = 'https://lyzyy.love:8081/UnderGraduate/Support/loginGetCookie';
const UG_LOGIN_V2_BACKUP = 'https://www.lyzyy.love/UnderGraduate/Support/loginGetCookie';
const GO_BACKUP_BASE = 'http://port.happylandmc.cc:52144';
const UG_LOGIN_BACKEND_BACKUP = `${GO_BACKUP_BASE}/UnderGraduate/Support/loginGetCookie`;
// 研究生登录：首选 Go 后端（与课表/培养方案同一套凭据校验），旧 8009 服务仅作回退。
export const GRADUATE_LOGIN_GO = 'https://lyzyy.love:8081/Graduate/Support/loginPage';
export const GRADUATE_LOGIN_V2 = 'https://www.lyzyy.love:8009/personal-info';
const GRADUATE_LOGIN_V2_BACKUP = 'https://lyzyy.love:8009/personal-info';
export const APP_AUTH_LOGIN = 'https://lyzyy.love:8081/api/v1/auth/login';
const APP_AUTH_LOGIN_BACKUP = 'https://www.lyzyy.love:8081/api/v1/auth/login';
const UG_TWO_VERIFY_SEND_PATH = '/UnderGraduate/Support/twoVerify/sendCode';
const UG_TWO_VERIFY_CHECK_PATH = '/UnderGraduate/Support/twoVerify/verify';

interface UndergradLoginResponse {
  code: number;
  msg?: string;
  message?: string;
  data?: TokenDataContent | string;
  dataObject?: TokenDataContent;
}

/**
 * 研究生登录响应的原始形状：
 * - Go 后端（Graduate/Support/loginPage）：data 直接是学生资料字段；
 * - 旧 8009 服务：data 是 { status, message, login_error, data } 包装层，失败时外层 code 仍是 200。
 */
interface GraduateLoginPayload {
  studentNumber?: string;
  name?: string;
  college?: string;
  major?: string;
  clazz?: string;
  birthday?: string;
  sex?: string;
  nationality?: string;
  hometown?: string;
  idNumber?: string;
  status?: string;
  message?: string;
  login_error?: string;
  data?: GraduateLoginPayload;
}

/** Go 后端把提示放在 message 而不是 msg，两种都要读。 */
interface GraduateLoginResponse<T> {
  code: number;
  msg?: string;
  message?: string;
  data?: T;
}

export class ApiService {
  private static appAuthRestore: Promise<void> | null = null;
  private static appAuthRestoreEpoch: number = -1;
  private static undergradSessionBackend: string = 'https://lyzyy.love:8081';

  static async sendUndergradVerifyCode(state: string): Promise<BaseResponse<{ cooldown_seconds?: number }>> {
    const result = await HttpRequest.postJsonPinned<BaseResponse<{ cooldown_seconds?: number }>>(
      `${ApiService.undergradSessionBackend}${UG_TWO_VERIFY_SEND_PATH}`, { state }, undefined, true);
    return result.data;
  }

  static async verifyUndergradCode(state: string, code: string): Promise<BaseResponse<TokenDataContent>> {
    const result = await HttpRequest.postJsonPinned<BaseResponse<TokenDataContent>>(
      `${ApiService.undergradSessionBackend}${UG_TWO_VERIFY_CHECK_PATH}`, { state, code }, undefined, true);
    return result.data;
  }
  /** Mock helper: wrap success response */
  private static mockSuccess<T>(data: T): BaseResponse<T> {
    return { code: 200, msg: 'ok', data };
  }

  /** 本科生登录（同步风格，返回 Response 用于解析 TokenData） */
  static async loginUndergrad(
    studentId: string,
    password: string,
  ): Promise<BaseResponse<TokenDataContent>> {
        if (await AppStorage.getInstance().getUseMock()) {
      return ApiService.mockSuccess<TokenDataContent>({
        token: 'mock_token_' + studentId,
        student_id: studentId,
        student_type: 'undergrad',
      });
    }
    const endpoints: string[] = [UG_LOGIN_V2, UG_LOGIN_BACKEND_BACKUP, UG_LOGIN_V2_BACKUP];
    let data: UndergradLoginResponse | undefined = undefined;
    for (const endpoint of endpoints) {
      try {
        const result = await HttpRequest.postJson<UndergradLoginResponse>(endpoint, { username: studentId, password },
          undefined, undefined, true);
        const candidate = result.data;
        // 只有结构化业务响应才停止回退；网关 HTML、空响应等继续尝试备用入口。
        if (candidate && typeof candidate === 'object' && candidate.code !== undefined) {
          data = candidate;
          ApiService.undergradSessionBackend = HttpRequest.getPreferredBackendBase();
          break;
        }
        console.warn('ApiService', `undergrad login returned invalid response from ${endpoint}`);
      } catch (error) {
        console.warn('ApiService', `undergrad login endpoint unavailable: ${endpoint}, ${JSON.stringify(error)}`);
      }
    }
    if (!data) {
      // 作为业务失败返回，让登录页展示真实原因，而不是把服务端不可达误报为用户网络故障。
      return { code: 503, msg: '登录服务暂时无法连接，请稍后重试（不是账号密码错误）' };
    }
    console.info('ApiService', `undergrad login response code=${data.code}, hasData=${data.data !== undefined}, hasDataObject=${data.dataObject !== undefined}`);
    if (typeof data.data === 'string') {
      return {
        code: data.code,
        msg: data.msg ?? data.message ?? '',
        data: { token: data.data, student_id: studentId, student_type: 'undergrad' },
      };
    }
    return {
      code: data.code,
      msg: data.msg ?? data.message ?? '',
      data: data.data ?? data.dataObject,
    };
  }

  /** 研究生登录 */
  static async loginGraduate(
    studentId: string,
    password: string,
  ): Promise<BaseResponse<GraduateLoginDataContent>> {
        if (await AppStorage.getInstance().getUseMock()) {
      return ApiService.mockSuccess<GraduateLoginDataContent>({
        studentNumber: studentId,
        name: 'Zhang San',
        college: 'CS College',
        major: 'CS',
        clazz: 'CS2101',
        birthday: '2003-01-01',
        sex: 'M',
        nationality: 'Han',
        hometown: 'Wuhan',
        idNumber: '420106200301010000',
      });
    }
    const body: Record<string, string> = { student_id: studentId, password };
    const headers: Record<string, string> = { Platform: 'android' };
    let primary: BaseResponse<GraduateLoginDataContent> = { code: -1, msg: '登录请求失败' };
    try {
      // 研究生课表需要 Go 后端用同一份学号密码换取研究生系统 Cookie，
      // 从同一入口登录可以保证「能登录」与「能取课表」的凭据口径一致。
      const result = await HttpRequest.postJson<GraduateLoginResponse<GraduateLoginPayload>>(
        GRADUATE_LOGIN_GO, body, headers, 45000, true);
      primary = ApiService.normalizeGraduateLogin(result.data);
      if (primary.code === 200 || String(primary.code) === '200') return primary;
      console.warn('ApiService', `go graduate login failed: ${primary.msg}`);
    } catch {
      console.warn('ApiService', 'go graduate login request error');
    }

    // 主服务明确拒绝凭据（密码错误/账号被锁）时不再尝试旧服务：
    // 换一个服务重放同样的密码只会加速触发上游锁定。
    if (ApiService.isCredentialRejection(primary)) return primary;

    // 兼容旧 8009 个人信息服务：它只做研究生系统登录，失败时外层仍返回 200。
    const legacyUrls: string[] = [GRADUATE_LOGIN_V2, GRADUATE_LOGIN_V2_BACKUP];
    for (let i = 0; i < legacyUrls.length; i++) {
      try {
        const legacy = await HttpRequest.postJson<GraduateLoginResponse<GraduateLoginPayload>>(legacyUrls[i], body,
          undefined, undefined, true);
        const normalized = ApiService.normalizeGraduateLogin(legacy.data);
        if (normalized.code === 200 || String(normalized.code) === '200') return normalized;
        // 旧节点明确拒绝凭据时同样立刻停止，避免继续打下一个入口、加速账号锁定。
        if (ApiService.isCredentialRejection(normalized)) return normalized;
      } catch {
        console.warn('ApiService', 'legacy graduate login request failed');
      }
    }
    return primary;
  }

  /** 把两种后端的研究生登录响应归一成 BaseResponse<GraduateLoginDataContent>。 */
  private static normalizeGraduateLogin(
    resp: GraduateLoginResponse<GraduateLoginPayload> | undefined,
  ): BaseResponse<GraduateLoginDataContent> {
    if (!resp) return { code: -1, msg: '登录失败' };
    const payload = resp.data;
    const successCode = resp.code === 200 || resp.code === 0 || resp.code === 10000;
    const respMsg = (resp.msg || resp.message || '').trim();
    if (payload) {
      const nested = payload.data;
      let profile: GraduateLoginPayload | undefined = undefined;
      if (nested && (nested.studentNumber || nested.name)) {
        profile = nested;
      } else if (payload.studentNumber || payload.name) {
        profile = payload;
      }
      if (successCode && profile) {
        return { code: 200, msg: respMsg || '登录成功', data: ApiService.toGraduateContent(profile) };
      }
      const failureMsg = (payload.login_error || payload.message || '').trim();
      if (!successCode || payload.status === 'failure' || failureMsg) {
        return { code: successCode ? 500 : resp.code, msg: failureMsg || respMsg || '登录失败' };
      }
    }
    if (successCode) {
      // code=200 但没有任何用户信息：按失败处理，避免登录页误判成功。
      return { code: 500, msg: respMsg || '登录响应缺少用户信息' };
    }
    return { code: resp.code, msg: respMsg || '登录失败' };
  }

  /** 是否为「凭据被明确拒绝」：这类失败换服务重试只会加速账号锁定。 */
  private static isCredentialRejection(resp: BaseResponse<GraduateLoginDataContent>): boolean {
    if (resp.code === 401 || resp.code === 403) return true;
    const msg = (resp.msg || '').toLowerCase();
    return msg.includes('invalid password') || msg.includes('密码') || msg.includes('口令') ||
      msg.includes('账号') || msg.includes('帐号') || msg.includes('锁定');
  }

  private static toGraduateContent(profile: GraduateLoginPayload): GraduateLoginDataContent {
    return {
      studentNumber: profile.studentNumber ?? '',
      name: profile.name ?? '',
      college: profile.college ?? '',
      major: profile.major ?? '',
      clazz: profile.clazz ?? '',
      birthday: profile.birthday ?? '',
      sex: profile.sex ?? '',
      nationality: profile.nationality ?? '',
      hometown: profile.hometown ?? '',
      idNumber: profile.idNumber ?? '',
    };
  }

  /** App Auth 登录 */
  static async loginAppAuth(
    studentId: string,
    password: string,
    isGraduate: boolean,
  ): Promise<BaseResponse<AppAuthDataContent>> {
        if (await AppStorage.getInstance().getUseMock()) {
      return ApiService.mockSuccess<AppAuthDataContent>({
        accessToken: 'mock_access_' + studentId,
        refreshToken: 'mock_refresh_' + studentId,
        expiresAt: Date.now() + 7 * 24 * 3600 * 1000,
        refreshExpiresAt: Date.now() + 30 * 24 * 3600 * 1000,
        user: { displayName: 'Zhang San', avatarUrl: '' },
      });
    }
    const body = {
      student_id: studentId,
      password,
      studentType: isGraduate ? 'graduate' : 'undergrad',
      platform: 'android',
    };
    const headers = { 'X-Wust-Skip-Auth-Interceptor': 'true' };
    try {
      const result = await HttpRequest.postJson<BaseResponse<AppAuthDataContent>>(APP_AUTH_LOGIN, body, headers,
        undefined, true);
      return result.data;
    } catch {
      const result = await HttpRequest.postJson<BaseResponse<AppAuthDataContent>>(APP_AUTH_LOGIN_BACKUP, body, headers,
        undefined, true);
      return result.data;
    }
  }

  /** 启动和各业务入口共享同一账号的认证恢复任务。 */
  static async loginAppAuthFromSavedCredentials(storage: AppStorage): Promise<void> {
    const sessionEpoch = storage.getSessionEpoch();
    if (!storage.isSessionCurrent(sessionEpoch)) return;
    if (ApiService.appAuthRestoreEpoch === sessionEpoch && ApiService.appAuthRestore) {
      return ApiService.appAuthRestore;
    }
    const task = ApiService.restoreAppAuth(storage, sessionEpoch);
    ApiService.appAuthRestoreEpoch = sessionEpoch;
    ApiService.appAuthRestore = task;
    try {
      await task;
    } finally {
      if (ApiService.appAuthRestore === task) ApiService.appAuthRestore = null;
    }
  }

  /** 登录页与后台续期共用同一个校园网代理开关；读取失败时保持直连。 */
  private static async campusProxyEnabled(storage: AppStorage): Promise<boolean> {
    try {
      return await storage.getSettingBool('useCampusProxy', false);
    } catch {
      return false;
    }
  }

  private static async restoreAppAuth(storage: AppStorage, sessionEpoch: number): Promise<void> {
    const studentId = (await storage.getStudentId()).trim();
    const isGraduate = await storage.getIsGraduate();
    const useMock = await storage.getUseMock();
    if (!studentId || !storage.isSessionCurrent(sessionEpoch)) return;

    if (!isGraduate && !useMock) {
      const cookie = (await storage.getToken()).trim();
      if (!storage.isSessionCurrent(sessionEpoch)) return;
      if (cookie) {
        let outcome: DeviceLoginOutcome;
        try {
          outcome = await UndergradDeviceLogin.complete(studentId, cookie);
        } catch {
          // 换取会话只提交了 Cookie，新服务不可达时可以走原有凭据恢复。
          await ApiService.restoreLegacyAppAuth(storage, sessionEpoch, studentId, isGraduate);
          return;
        }
        if (!storage.isSessionCurrent(sessionEpoch)) return;
        if (outcome.code === 200 && outcome.data?.appAuth?.accessToken?.trim()) {
          await ApiService.saveRestoredAppAuth(storage, sessionEpoch, studentId, outcome.data.appAuth);
          return;
        }
        if (outcome.code === 404 || outcome.code === 408 || (outcome.code >= 500 && outcome.code < 600)) {
          await ApiService.restoreLegacyAppAuth(storage, sessionEpoch, studentId, isGraduate);
          return;
        }
        if (outcome.code !== 401) return;
      }

      const password = await storage.getPassword();
      if (!password || !storage.isSessionCurrent(sessionEpoch)) return;
      try {
        const allowCampusFallback = await ApiService.campusProxyEnabled(storage);
        if (!storage.isSessionCurrent(sessionEpoch)) return;
        const outcome = await UndergradDeviceLogin.login(studentId, password, undefined, allowCampusFallback);
        if (outcome.code !== 200 || !outcome.data?.appAuth?.accessToken?.trim()) return;
        if (outcome.data.token?.trim()) {
          const saved = await storage.setTeachingSessionIfCurrent(sessionEpoch, studentId,
            outcome.data.token, outcome.message);
          if (!saved) return;
        }
        await ApiService.saveRestoredAppAuth(storage, sessionEpoch, studentId, outcome.data.appAuth);
      } catch (error) {
        if (!UndergradDeviceLogin.canFallback(error as Error)) throw error;
        await ApiService.restoreLegacyAppAuth(storage, sessionEpoch, studentId, isGraduate);
      }
      return;
    }
    await ApiService.restoreLegacyAppAuth(storage, sessionEpoch, studentId, isGraduate);
  }

  private static async restoreLegacyAppAuth(storage: AppStorage, sessionEpoch: number,
    studentId: string, isGraduate: boolean): Promise<void> {
    const password = await storage.getPassword();
    if (!password || !storage.isSessionCurrent(sessionEpoch)) return;
    const response = await ApiService.loginAppAuth(studentId, password, isGraduate);
    if (response?.code === 200 && response.data) {
      await ApiService.saveRestoredAppAuth(storage, sessionEpoch, studentId, response.data);
    }
  }

  private static async saveRestoredAppAuth(storage: AppStorage, sessionEpoch: number,
    studentId: string, data: DeviceAppAuth): Promise<void> {
    if (!data.accessToken?.trim()) return;
    const saved = await storage.setAppAuthTokensIfSession(sessionEpoch, studentId,
      data.accessToken, data.refreshToken ?? '', data.expiresAt ?? 0, data.refreshExpiresAt ?? 0);
    if (!saved) {
      console.warn('ApiService', 'account changed during auth restore, tokens discarded');
      return;
    }
    if (data.user?.avatarUrl?.trim()) {
      await storage.setAvatarUrlForAccount(sessionEpoch, studentId, data.user.avatarUrl.trim());
    }
  }

  /** 本科生 Token 刷新（含持久化） */
  static async refreshUndergradToken(
    storage: AppStorage,
    studentId: string,
    password: string,
    epoch: number,
  ): Promise<boolean | string> {
    if (!storage.isSessionCurrent(epoch)) return false;
    try {
      try {
        if (!await storage.getUseMock()) {
          if (!storage.isSessionCurrent(epoch)) return false;
          const allowCampusFallback = await ApiService.campusProxyEnabled(storage);
          if (!storage.isSessionCurrent(epoch)) return false;
          const outcome = await UndergradDeviceLogin.login(studentId, password, undefined, allowCampusFallback);
          if (outcome.code === 200 && outcome.data?.token?.trim()) {
            return await storage.setTeachingSessionIfCurrent(epoch, studentId, outcome.data.token, outcome.message);
          }
          return ApiService.isTeachingCredentialRejection(outcome.code, outcome.message)
            ? 'credentials-rejected' : false;
        }
      } catch (error) {
        if (!UndergradDeviceLogin.canFallback(error as Error)) return false;
      }
      // 设备登录服务未部署/不可用时，旧 HTTP 登录仍可恢复教务会话。
      if (!storage.isSessionCurrent(epoch)) return false;
      const resp = await ApiService.loginUndergrad(studentId, password);
      if (resp && ApiService.isTeachingCredentialRejection(resp.code, resp.msg ?? '')) {
        return 'credentials-rejected';
      }
      if (resp && resp.data?.token) {
        return await storage.setTeachingSessionIfCurrent(epoch, studentId, resp.data.token, resp.msg ?? '');
      }
      return false;
    } catch {
      console.warn('ApiService', 'refreshUndergradToken error');
      return false;
    }
  }

  /** 研究生 Token 刷新 */
  static async refreshGraduateToken(
    storage: AppStorage,
    studentId: string,
    password: string,
    epoch: number,
  ): Promise<boolean | string> {
    if (!storage.isSessionCurrent(epoch)) return false;
    try {
      const resp = await ApiService.loginGraduate(studentId, password);
      if (resp && ApiService.isTeachingCredentialRejection(resp.code, resp.msg ?? '')) {
        return 'credentials-rejected';
      }
      if (resp && resp.code === 200) {
        return await storage.setTeachingSessionIfCurrent(epoch, studentId, 'grad_' + studentId, resp.msg ?? '');
      }
      return false;
    } catch {
      console.warn('ApiService', 'refreshGraduateToken error');
      return false;
    }
  }

  private static isTeachingCredentialRejection(code: number, message: string): boolean {
    if (code === 401 || code === 403) return true;
    return code < 500 && /密码错误|密码不正确|凭据无效|账号锁定|帐号锁定|invalid (password|credentials)/i.test(message);
  }
}



// net/CookieManager.ts

/**
 * Cookie 管理器
 * 对应原 Android 端校园门户登录的会话 Cookie 持久化
 * 在鸿蒙网络请求中需要手动管理 Set-Cookie / Cookie 头
 */

const TAG = 'CookieManager';

export class CookieManager {
  private static cookies: Map<string, string> = new Map();

  static setCookie(domain: string, cookie: string): void {
    CookieManager.cookies.set(domain, cookie);
    // Cookie 可直接重放，日志只保留长度，绝不输出任何令牌片段。
    console.info(TAG, `set cookie for ${domain}, length=${cookie.length}`);
  }

  static getCookie(domain: string): string {
    return CookieManager.cookies.get(domain) ?? '';
  }

  static clear(): void {
    CookieManager.cookies.clear();
  }

  /**
   * 从响应头中提取 Set-Cookie 并保存
   */
  static extractAndSave(headers: Record<string, string | number>, domain: string): void {
    const setCookie = headers['Set-Cookie'] ?? headers['set-cookie'];
    if (setCookie && typeof setCookie === 'string') {
      // 取第一个完整 cookie 条目（截止到第一个 ; 之后可只保留 key=value 部分）
      const cookieValue = setCookie.split(';')[0];
      if (cookieValue) {
        CookieManager.setCookie(domain, cookieValue);
      }
    }
  }
}
// ── 课表 API ──

/** 本科生课表查询 —— 对应 WustApi.UG_COURSE_TABLE_V2 */
export const UG_COURSE_TABLE_V2 = 'https://lyzyy.love:8081/UnderGraduate/Support/getCoursesPage';

export interface CourseApiItem {
  id?: number;
  courseName: string;
  teacher: string;
  location: string;
  dayOfWeek: number;
  startPeriod: number;
  endPeriod: number;
  weekRanges: string;
  term: string;
}

/** 课表 API 统一返回结构 */
export interface CourseApiResponse {
  list: CourseApiItem[];
  semester: string;
  currentWeek: number;
  totalWeeks: number;
}





