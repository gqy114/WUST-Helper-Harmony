import { HttpRequest } from './HttpRequest';
import { VolunteerApi } from './VolunteerApi';
import {
  VolunteerOption,
  VolunteerProfile,
  VolunteerProfileChanges,
  VolunteerProfileOptions,
  valueNumber
} from '../model/VolunteerProfileModel';

interface VolunteerProfileEnvelope<T> {
  code?: number;
  msg?: string;
  message?: string;
  data?: T;
}

interface VolunteerProfileMessage {
  msg?: string;
  message?: string;
}

export interface VolunteerProfilePageData {
  profile: VolunteerProfile;
  options: VolunteerProfileOptions;
}

/**
 * 志愿系统“个人信息”接口。
 *
 * 这些接口与 Android 端 VolunteerProfileActivity 一致，由 Go 后端使用志愿系统令牌代理：
 * 请求头为 `token`（不是 AppAuth 的 Authorization），HTTP 方法分别为 GET / PUT。
 */
export class VolunteerProfileApi {
  private static readonly BASE: string = 'https://lyzyy.love:8081/api/v1/volunteer';

  private static isSuccess(code: number | undefined): boolean {
    return code === undefined || code === 0 || code === 200 || code === 10000 || code === 11000;
  }

  private static isExpired(code: number | undefined, responseCode: number): boolean {
    return code === 2004 || code === 401 || responseCode === 401;
  }

  private static headers(token: string): Record<string, string> {
    const headers: Record<string, string> = {};
    headers.token = token;
    headers.Accept = 'application/json';
    return headers;
  }

  private static message(body: VolunteerProfileMessage | undefined, fallback: string): string {
    if (!body) return fallback;
    return body.msg || body.message || fallback;
  }

  private static async loadEnvelope<T>(path: string, retry: boolean = true): Promise<VolunteerProfileEnvelope<T>> {
    const token: string = await VolunteerApi.getProfileSessionToken();
    const result = await HttpRequest.get<VolunteerProfileEnvelope<T>>(
      VolunteerProfileApi.BASE + path, VolunteerProfileApi.headers(token));
    if (VolunteerProfileApi.isExpired(result.data.code, result.response.responseCode) && retry) {
      VolunteerApi.invalidateProfileSession();
      return VolunteerProfileApi.loadEnvelope<T>(path, false);
    }
    if (result.response.responseCode < 200 || result.response.responseCode >= 300) {
      throw new Error(VolunteerProfileApi.message(result.data,
        `志愿资料加载失败（HTTP ${result.response.responseCode}）`));
    }
    if (!VolunteerProfileApi.isSuccess(result.data.code)) {
      throw new Error(VolunteerProfileApi.message(result.data, '志愿资料加载失败'));
    }
    return result.data;
  }

  private static async loadList(path: string): Promise<VolunteerOption[]> {
    const data: VolunteerProfileEnvelope<VolunteerOption[]> = await VolunteerProfileApi.loadEnvelope<VolunteerOption[]>(path);
    return Array.isArray(data.data) ? data.data : [];
  }

  static async cities(provinceId: number): Promise<VolunteerOption[]> {
    if (provinceId <= 0) return [];
    return VolunteerProfileApi.loadList(`/enterPage/cities?provinceId=${provinceId}`);
  }

  static async buildings(campus: number): Promise<VolunteerOption[]> {
    if (campus <= 0) return [];
    return VolunteerProfileApi.loadList(`/common/buildings?campus=${campus}`);
  }

  /** 按 Android 端顺序加载基本资料，再加载所有下拉选项。 */
  static async load(): Promise<VolunteerProfilePageData> {
    const profileResponse: VolunteerProfileEnvelope<VolunteerProfile> =
      await VolunteerProfileApi.loadEnvelope<VolunteerProfile>('/enterPage/studentInfo');
    if (!profileResponse.data) throw new Error('志愿资料数据异常');
    const profile: VolunteerProfile = profileResponse.data || {};
    const politicalOutlook: VolunteerOption[] = await VolunteerProfileApi.loadList('/common/politicalOutlook');
    const nations: VolunteerOption[] = await VolunteerProfileApi.loadList('/common/nations');
    const provinces: VolunteerOption[] = await VolunteerProfileApi.loadList('/enterPage/provinces');
    const serverIntention: VolunteerOption[] = await VolunteerProfileApi.loadList('/common/serverIntention');
    const cities: VolunteerOption[] = await VolunteerProfileApi.cities(valueNumber(profile.provinceId));
    const buildings: VolunteerOption[] = await VolunteerProfileApi.buildings(valueNumber(profile.campus));
    return {
      profile,
      options: { politicalOutlook, nations, provinces, serverIntention, cities, buildings }
    };
  }

  private static async save(changes: VolunteerProfileChanges, retry: boolean): Promise<void> {
    const token: string = await VolunteerApi.getProfileSessionToken();
    const result = await HttpRequest.request<VolunteerProfileEnvelope<Object>>(
      `${VolunteerProfileApi.BASE}/volunteer/public/personInfo`, 'PUT', {
        headers: VolunteerProfileApi.headers(token),
        rawBody: JSON.stringify(changes),
        secure: true
      });
    if (VolunteerProfileApi.isExpired(result.data.code, result.response.responseCode) && retry) {
      VolunteerApi.invalidateProfileSession();
      return VolunteerProfileApi.save(changes, false);
    }
    if (result.response.responseCode < 200 || result.response.responseCode >= 300) {
      throw new Error(VolunteerProfileApi.message(result.data, `志愿资料保存失败（HTTP ${result.response.responseCode}）`));
    }
    if (!VolunteerProfileApi.isSuccess(result.data.code)) {
      throw new Error(VolunteerProfileApi.message(result.data, '志愿资料保存失败'));
    }
  }

  static async update(changes: VolunteerProfileChanges): Promise<void> {
    await VolunteerProfileApi.save(changes, true);
  }
}
