import { AppStorage } from '../store/AppStorage';
import type { CourseGradeQuery, CourseGradeStat } from '../model/CourseGradeStats';
import { courseGradeQueryString } from '../model/CourseGradeStats';
import { ApiService } from './ApiService';
import { HttpRequest } from './HttpRequest';
import { DEVICE_LOGIN_BASE } from './UndergradDeviceLogin';

interface CourseGradeStatsEnvelope {
  code?: number;
  data?: CourseGradeStatsPayload | null;
}

interface CourseGradeStatsPayload {
  items?: CourseGradeStat[];
}

export class CourseGradeStatsApi {
  static async search(query: CourseGradeQuery): Promise<CourseGradeStat[]> {
    const params = courseGradeQueryString(query);
    const storage = AppStorage.getInstance();
    const epoch = storage.getSessionEpoch();
    const sid = (await storage.getStudentId()).trim();
    if (!sid || !storage.isSessionCurrent(epoch)) throw new Error('请先登录武科大助手');

    let token = await storage.getAppAuthAccessTokenForSession(epoch, sid);
    const hadToken = !!token;
    if (!token) token = await CourseGradeStatsApi.restoreToken(storage, epoch, sid);
    const url = DEVICE_LOGIN_BASE + '/api/v1/experimental/course-grade-stats?' + params;
    let result = await CourseGradeStatsApi.request(url, token);
    if (!storage.isSessionCurrent(epoch)) throw new Error('账号已切换，请重新查询');
    if (result.code === 401 && hadToken) {
      token = await CourseGradeStatsApi.restoreToken(storage, epoch, sid);
      result = await CourseGradeStatsApi.request(url, token);
      if (!storage.isSessionCurrent(epoch)) throw new Error('账号已切换，请重新查询');
    }

    if (result.code === 401) throw new Error('助手登录已失效，请重新登录');
    if (result.code === 403) throw new Error('当前账号没有课程成绩统计查询权限');
    if (result.code === 400) throw new Error('请检查课程名称、教师姓名和学期');
    const items = result.data?.items;
    if (result.code !== 200 || !Array.isArray(items) || !items.every((item: CourseGradeStat) =>
      item && typeof item.courseName === 'string' && typeof item.teacherName === 'string' &&
      (item.available === false || (item.available === true &&
        [item.sampleSize, item.mean, item.median, item.maxScore, item.passRate, item.fullGpaRate].every(Number.isFinite))))) {
      throw new Error('查询失败，请稍后重试');
    }
    return items;
  }

  private static async restoreToken(storage: AppStorage, epoch: number, sid: string): Promise<string> {
    if (!storage.isSessionCurrent(epoch)) throw new Error('账号已切换，请重新查询');
    try {
      await ApiService.loginAppAuthFromSavedCredentials(storage);
    } catch {
      throw new Error('暂时无法恢复助手登录，请稍后重试');
    }
    const token = await storage.getAppAuthAccessTokenForSession(epoch, sid);
    if (!storage.isSessionCurrent(epoch)) throw new Error('账号已切换，请重新查询');
    if (!token) throw new Error('助手登录已失效，请重新登录');
    return token;
  }

  private static async request(url: string, token: string): Promise<CourseGradeStatsEnvelope> {
    try {
      const { response, data } = await HttpRequest.request<CourseGradeStatsEnvelope>(url, 'GET', {
        headers: { Authorization: 'Bearer ' + token, Accept: 'application/json', Platform: 'harmony' },
        secure: true,
        readTimeoutMs: 25000
      });
      return response.responseCode === 200 ? (data ?? {}) : { code: response.responseCode };
    } catch {
      throw new Error('网络请求失败，请稍后重试');
    }
  }
}
