/**
 * 智慧树作业/考试导入。
 *
 * 协议与 Android ZhihuishuAssignmentImporter 保持一致：先用 WebView 登录得到
 * CAS Cookie，再换取课程/考试模块 cKey，最后分别读取共享课和翻转课数据。
 * Cookie 只在本机内存会话中使用，不上传到武科大助手后端。
 */
import { CourseItem, TaskItem, KIND_WORK, KIND_EXAM, PLATFORM_ZHIHUISHU } from '../../model/HomeworkModels';
import { util } from '@kit.ArkTS';
import { HomeworkHttp, HomeworkResponse } from '../../net/HomeworkHttp';
import { ImportResult, HomeworkAuthExpired, ProgressListener, buildResult } from './ImportTypes';
import { aesCbcEncrypt, aesEcbEncrypt, decodeBase64, rsaPkcs1Encrypt, rsaPkcs1PublicDecrypt } from './ZhihuishuCrypto';

type Json = Record<string, Object>;

const RSA_PUBLIC_KEY_B64: string =
  'MIGfMA0GCSqGSIb3DQEBAQUAA4GNADCBiQKBgQCgfZmpLpPEpEFRKBe+ZjWJUjPe+7qg7pGqcfN3j2eg' +
  'J8H2mrKwaEqZEnPnpi2O3hN8HRyaFozDOp8gwZiYfiIZjWy0Jr/FNAiiKYh5bq0GsEn+ieMmRyJg' +
  '/+i1rqizhvCXvFdrdGhFTw5EBwTpsGdwe1utdlrvIJUAFWj9Yh4qbQIDAQAB';
const AES_CBC_IV: string = '1g3qqdh4jvbskb9x';
const RECRUIT_ECB_KEY: string = '86cc793c53dc851b';
const KEY_EXCHANGE_URL: string = 'https://appcomm-user.zhihuishu.com/app-commserv-user/c/has';
const CAS_GOLOGIN_URL: string = 'https://onlineservice-api.zhihuishu.com/gateway/f/v1/login/gologin?fromurl=https%3A%2F%2Fonlineweb.zhihuishu.com%2F';
const SHARE_COURSE_URL: string = 'https://onlineservice-api.zhihuishu.com/gateway/t/v1/student/course/share/queryShareCourseInfo';
const SHARE_HOMEWORK_URL: string = 'https://studentexam-api.zhihuishu.com/studentExam/gateway/t/v1/student/getStudentHomework';
const SHARE_FINAL_EXAM_URL: string = 'https://taurusexam-api.zhihuishu.com/taurusExam/gateway/t/v1/student/getStudentFinalExam';
const FLIPPED_COURSE_URL: string = 'https://hike-teaching-api.zhihuishu.com/gateway/t/v1/student/online/course/getCourseList';
const FLIPPED_HOMEWORK_URL: string = 'https://hiexam-server.zhihuishu.com/zhsathome/homeworkUser/List';
const FLIPPED_EXAM_URL: string = 'https://hike-examstu.zhihuishu.com/zhsathome/examStu/List';
const ONLINEWEB_ORIGIN: string = 'https://onlineweb.zhihuishu.com';
const ONLINEEXAM_ORIGIN: string = 'https://onlineexamh5new.zhihuishu.com';
const HIKE_ORIGIN: string = 'https://hike.zhihuishu.com';
const WENDA_ORIGIN: string = 'https://wenda.zhihuishu.com';
const MAX_PAGES: number = 30;

class CourseCandidate {
  course: CourseItem;
  flipped: boolean;
  constructor(course: CourseItem, flipped: boolean) {
    this.course = course;
    this.flipped = flipped;
  }
}

class ShareCoursePayload {
  status: number = 0;
  pageNo: number = 0;
  pageSize: number = 50;
}

class FlippedCoursePayload {
  pageNum: number = 0;
  pageSize: number = 50;
}

class ShareHomeworkPayload {
  recruitId: string = '';
  courseId: string | number = '';
  flag: number = 0;
  pageSize: number = 100;
  pageNum: number = 0;
}

class ShareExamPayload {
  recruitId: string = '';
  courseId: string | number = '';
  flag: number = 0;
}

function asJson(value: Object | undefined | null): Json | null {
  if (value === undefined || value === null || typeof value !== 'object') return null;
  return value as Json;
}

function optString(obj: Json | null, key: string): string {
  if (!obj || obj[key] === undefined || obj[key] === null) return '';
  return `${obj[key]}`.trim();
}

function optInt(obj: Json | null, key: string, fallback: number): number {
  if (!obj || obj[key] === undefined || obj[key] === null) return fallback;
  const value = Number(obj[key]);
  return Number.isNaN(value) ? fallback : Math.floor(value);
}

function optObj(obj: Json | null, key: string): Json | null {
  return obj ? asJson(obj[key]) : null;
}

function optArray(obj: Json | null, key: string): Object[] | null {
  if (!obj || !Array.isArray(obj[key])) return null;
  return obj[key] as Object[];
}

function parseJson(raw: string): Json | null {
  if (!raw) return null;
  try {
    return asJson(JSON.parse(raw) as Object);
  } catch {
    return null;
  }
}

function firstNonEmpty(...values: string[]): string {
  for (let i = 0; i < values.length; i++) if (values[i]) return values[i];
  return '';
}

function numericOrText(value: string): string | number {
  const text = value.trim();
  const number = Number(text);
  return Number.isNaN(number) || text.length === 0 ? text : number;
}

function scoreText(value: Object | undefined): string {
  if (value === undefined || value === null) return '';
  const number = Number(value);
  if (Number.isNaN(number) || number < 0) return '';
  return `${Math.round(number * 100) / 100}`;
}

function parseDateMs(raw: string): number {
  const text = raw.trim();
  if (!text) return 0;
  if (/^\d{10,13}$/.test(text)) {
    const value = Number(text);
    return text.length === 10 ? value * 1000 : value;
  }
  const parsed = Date.parse(text);
  if (!Number.isNaN(parsed)) return parsed;
  const match = text.match(/^(\d{4})[-\/]?(\d{1,2})[-\/]?(\d{1,2})(?:\s+(\d{1,2}):(\d{2})(?::(\d{2}))?)?/);
  if (!match) return 0;
  const utc = Date.UTC(Number(match[1]), Number(match[2]) - 1, Number(match[3]),
    Number(match[4] || 0), Number(match[5] || 0), Number(match[6] || 0));
  return utc - 8 * 60 * 60 * 1000;
}

function formatShanghai(ms: number): string {
  return new Date(ms + 8 * 60 * 60 * 1000).toISOString().substring(0, 16).replace('T', ' ');
}

function decodeUrlBase64(text: string): Uint8Array {
  const normalized = text.replace(/-/g, '+').replace(/_/g, '/').padEnd(Math.ceil(text.length / 4) * 4, '=');
  return decodeBase64(normalized);
}

export class ZhihuishuImporter {
  static async importAll(cookies: Record<string, string>, onProgress: ProgressListener): Promise<ImportResult> {
    if (!cookies || !cookies['CASTGC'] || !cookies['CASLOGC'] || !cookies['jt-cas']) {
      throw new HomeworkAuthExpired('智慧树登录已失效，请重新登录');
    }
    const session = new HomeworkHttp(cookies, 'zhihuishu.com');
    const now = Date.now();
    const uuid = ZhihuishuImporter.extractUuid(cookies);
    await ZhihuishuImporter.warmup(session);
    const publicKey = decodeBase64(RSA_PUBLIC_KEY_B64);
    const courseKey = await ZhihuishuImporter.fetchModuleKey(session, publicKey, 13);
    const examKey = await ZhihuishuImporter.fetchModuleKey(session, publicKey, 3);
    const candidates: CourseCandidate[] = [];
    const seenCourses: string[] = [];
    await ZhihuishuImporter.fetchShareCourses(session, courseKey, candidates, seenCourses);
    await ZhihuishuImporter.fetchFlippedCourses(session, courseKey, candidates, seenCourses);
    onProgress(candidates.length === 0 ? '未发现智慧树课程' : `正在整理 ${candidates.length} 个智慧树课程...`);

    const items: TaskItem[] = [];
    const seenItems: string[] = [];
    for (let i = 0; i < candidates.length; i++) {
      const candidate = candidates[i];
      onProgress(`正在同步智慧树 (${i + 1}/${candidates.length}) ${candidate.course.name}`);
      const current = candidate.flipped
        ? await ZhihuishuImporter.fetchFlippedTasks(session, uuid, candidate.course, now)
        : await ZhihuishuImporter.fetchShareTasks(session, examKey, candidate.course, now);
      for (let j = 0; j < current.length; j++) {
        const item = current[j];
        const key = `${item.platformId}:${item.courseId}:${item.clazzId}:${item.kind}:${item.itemId}:${item.title}`;
        if (seenItems.indexOf(key) < 0) {
          seenItems.push(key);
          items.push(item);
        }
      }
    }
    return buildResult(PLATFORM_ZHIHUISHU, candidates.map((item: CourseCandidate) => item.course), items);
  }

  private static async warmup(session: HomeworkHttp): Promise<void> {
    const response = await session.get(CAS_GOLOGIN_URL, ONLINEWEB_ORIGIN + '/');
    if (ZhihuishuImporter.authFailure(response)) throw new HomeworkAuthExpired('智慧树登录已失效，请重新登录');
  }

  private static async fetchModuleKey(session: HomeworkHttp, publicKey: Uint8Array, module: number): Promise<string> {
    const encrypted = await rsaPkcs1Encrypt(publicKey, JSON.stringify({ module }));
    const target = `${KEY_EXCHANGE_URL}?uid=${encodeURIComponent(encrypted)}`;
    const response = await session.get(target, ONLINEWEB_ORIGIN + '/');
    if (ZhihuishuImporter.authFailure(response) || response.code < 200 || response.code >= 300) {
      throw new Error('获取智慧树通信密钥失败');
    }
    const root = parseJson(response.body);
    const rt = optObj(root, 'rt');
    const sl = firstNonEmpty(optString(rt, 'sl'), optString(root, 'sl'));
    if (!sl) throw new Error('未获取到智慧树通信密钥');
    try {
      const plain = await rsaPkcs1PublicDecrypt(publicKey, decodeBase64(sl));
      const key = optString(parseJson(plain), 'cKey');
      if (!key) throw new Error('密钥为空');
      return key;
    } catch {
      throw new Error('智慧树通信密钥格式异常');
    }
  }

  private static async fetchShareCourses(session: HomeworkHttp, cKey: string,
    out: CourseCandidate[], seen: string[]): Promise<void> {
    for (let status = 0; status <= 1; status++) {
      for (let pageNo = 1; pageNo <= MAX_PAGES; pageNo++) {
        const payload = new ShareCoursePayload();
        payload.status = status;
        payload.pageNo = pageNo;
        const root = await ZhihuishuImporter.postEncrypted(session, SHARE_COURSE_URL, payload, cKey,
          ONLINEWEB_ORIGIN, ONLINEWEB_ORIGIN + '/', false);
        const result = optObj(root, 'result') || optObj(root, 'rt');
        const list = optArray(result, 'courseOpenDtos');
        if (!list || list.length === 0) break;
        for (let i = 0; i < list.length; i++) {
          const obj = asJson(list[i]);
          if (!obj) continue;
          const courseId = optString(obj, 'courseId');
          const recruitId = optString(obj, 'recruitId');
          const name = optString(obj, 'courseName');
          if (!courseId || !name) continue;
          const key = `share:${courseId}:${recruitId}`;
          if (seen.indexOf(key) >= 0) continue;
          seen.push(key);
          const course = new CourseItem();
          course.platformId = PLATFORM_ZHIHUISHU;
          course.courseId = courseId;
          course.clazzId = recruitId;
          course.name = name;
          course.teacher = optString(obj, 'teacherName');
          course.archived = status === 1;
          out.push(new CourseCandidate(course, false));
        }
        const total = optInt(result, 'totalCount', 0);
        if (total > 0 && pageNo * 50 >= total) break;
      }
    }
  }

  private static async fetchFlippedCourses(session: HomeworkHttp, cKey: string,
    out: CourseCandidate[], seen: string[]): Promise<void> {
    for (let pageNum = 1; pageNum <= MAX_PAGES; pageNum++) {
      const payload = new FlippedCoursePayload();
      payload.pageNum = pageNum;
      const secret = await aesCbcEncrypt(JSON.stringify(payload), cKey, AES_CBC_IV);
      const target = `${FLIPPED_COURSE_URL}?secretStr=${encodeURIComponent(secret)}&date=${Date.now()}`;
      const response = await session.get(target, HIKE_ORIGIN + '/');
      if (ZhihuishuImporter.authFailure(response)) throw new HomeworkAuthExpired('智慧树登录已失效，请重新登录');
      const root = parseJson(response.body);
      if (!root) return;
      ZhihuishuImporter.checkJsonAuth(root);
      const rt = optObj(root, 'rt');
      const list = optArray(rt, 'pageList');
      if (!list || list.length === 0) return;
      for (let i = 0; i < list.length; i++) {
        const obj = asJson(list[i]);
        if (!obj) continue;
        const courseId = optString(obj, 'courseId');
        const name = optString(obj, 'courseName');
        if (!courseId || !name) continue;
        const key = `flipped:${courseId}`;
        if (seen.indexOf(key) >= 0) continue;
        seen.push(key);
        const course = new CourseItem();
        course.platformId = PLATFORM_ZHIHUISHU;
        course.courseId = courseId;
        course.clazzId = 'flipped';
        course.name = name;
        course.teacher = optString(obj, 'teacherName');
        course.archived = optInt(obj, 'status', 0) === 1 || optInt(obj, 'isArchive', 0) === 1;
        out.push(new CourseCandidate(course, true));
      }
      const total = optInt(rt, 'totalCount', 0);
      if ((total > 0 && pageNum * 50 >= total) || list.length < 50) return;
    }
  }

  private static async fetchShareTasks(session: HomeworkHttp, examKey: string,
    course: CourseItem, now: number): Promise<TaskItem[]> {
    const out: TaskItem[] = [];
    const detailUrl = await ZhihuishuImporter.shareDetailUrl(course.clazzId);
    for (let flag = 1; flag <= 2; flag++) {
      for (let pageNum = 0; pageNum < MAX_PAGES; pageNum++) {
        const payload = new ShareHomeworkPayload();
        payload.recruitId = course.clazzId;
        payload.flag = flag;
        payload.pageNum = pageNum;
        payload.courseId = numericOrText(course.courseId);
        const root = await ZhihuishuImporter.postEncrypted(session, SHARE_HOMEWORK_URL, payload, examKey,
          ONLINEEXAM_ORIGIN, ONLINEEXAM_ORIGIN + '/', true);
        const rt = optObj(root, 'rt');
        const list = optArray(rt, 'studentHomeworkList');
        if (!list || list.length === 0) break;
        for (let i = 0; i < list.length; i++) {
          const task = ZhihuishuImporter.parseShareTask(asJson(list[i]), course, KIND_WORK, flag, detailUrl, now);
          if (task) out.push(task);
        }
        if (list.length < 100 || optInt(rt, 'next', -1) < 0) break;
      }
    }
    for (let flag = 1; flag <= 2; flag++) {
      const payload = new ShareExamPayload();
      payload.recruitId = course.clazzId;
      payload.flag = flag;
      payload.courseId = numericOrText(course.courseId);
      const root = await ZhihuishuImporter.postEncrypted(session, SHARE_FINAL_EXAM_URL, payload, examKey,
        ONLINEEXAM_ORIGIN, ONLINEEXAM_ORIGIN + '/', true);
      const list = Array.isArray(root['rt']) ? root['rt'] as Object[] : [];
      for (let i = 0; i < list.length; i++) {
        const task = ZhihuishuImporter.parseShareTask(asJson(list[i]), course, KIND_EXAM, flag, detailUrl, now);
        if (task) out.push(task);
      }
    }
    return out;
  }

  private static async shareDetailUrl(recruitId: string): Promise<string> {
    if (!recruitId) return `${ONLINEEXAM_ORIGIN}/stuExamWeb.html#/webExamList`;
    try {
      const value = await aesEcbEncrypt(recruitId, RECRUIT_ECB_KEY);
      return `${ONLINEEXAM_ORIGIN}/stuExamWeb.html#/webExamList?recruitId=${encodeURIComponent(value)}`;
    } catch {
      return `${ONLINEEXAM_ORIGIN}/stuExamWeb.html#/webExamList`;
    }
  }

  private static async fetchFlippedTasks(session: HomeworkHttp, uuid: string,
    course: CourseItem, now: number): Promise<TaskItem[]> {
    const out: TaskItem[] = [];
    const detailUrl = `https://wenda.zhihuishu.com/stu/courseInfo/homeworkExam/?courseId=${encodeURIComponent(course.courseId)}`;
    await ZhihuishuImporter.fetchFlippedList(session, FLIPPED_HOMEWORK_URL, uuid, course, KIND_WORK, detailUrl, now, out);
    await ZhihuishuImporter.fetchFlippedList(session, FLIPPED_EXAM_URL, uuid, course, KIND_EXAM, detailUrl, now, out);
    return out;
  }

  private static async fetchFlippedList(session: HomeworkHttp, base: string, uuid: string,
    course: CourseItem, kind: string, detailUrl: string, now: number, out: TaskItem[]): Promise<void> {
    for (let pageIndex = 1; pageIndex <= MAX_PAGES; pageIndex++) {
      const target = `${base}?courseId=${encodeURIComponent(course.courseId)}&pageIndex=${pageIndex}` +
        `&pageSize=50&key=&completeTab=0&uuid=${encodeURIComponent(uuid)}`;
      const response = await session.get(target, WENDA_ORIGIN + '/');
      if (ZhihuishuImporter.authFailure(response)) throw new HomeworkAuthExpired('智慧树登录已失效，请重新登录');
      const root = parseJson(response.body);
      if (!root) return;
      ZhihuishuImporter.checkJsonAuth(root);
      const rt = optObj(root, 'rt') || optObj(root, 'data');
      const list = optArray(rt, 'list');
      if (!list || list.length === 0) return;
      for (let i = 0; i < list.length; i++) {
        const task = ZhihuishuImporter.parseFlippedTask(asJson(list[i]), course, kind, detailUrl, now);
        if (task) out.push(task);
      }
      const total = Math.max(optInt(rt, 'totalCount', 0), optInt(rt, 'total', 0));
      if ((total > 0 && pageIndex * 50 >= total) || list.length < 50) return;
    }
  }

  private static parseShareTask(obj: Json | null, course: CourseItem, kind: string, flag: number,
    detailUrl: string, now: number): TaskItem | null {
    if (!obj) return null;
    const title = firstNonEmpty(optString(obj, 'examName'), kind === KIND_EXAM ? '未命名考试' : '未命名作业');
    const examId = optString(obj, 'examId');
    const itemId = firstNonEmpty(optString(obj, 'id'), examId, `${title}`);
    const state = optInt(obj, 'state', 0);
    const completed = state === 3 || state === 4 || (flag === 2 && state !== 1 && state !== 2 && state !== 5);
    const endText = optString(obj, 'endDate');
    const endMs = parseDateMs(endText);
    const score = scoreText(obj['score']);
    const task = new TaskItem();
    task.platformId = PLATFORM_ZHIHUISHU;
    task.courseId = course.courseId;
    task.clazzId = course.clazzId;
    task.courseName = course.name;
    task.teacher = course.teacher || optString(obj, 'examUserName');
    task.courseArchived = course.archived;
    task.kind = kind;
    task.itemId = itemId;
    task.answerId = examId;
    task.title = title;
    task.completed = completed;
    task.statusText = completed ? (state === 3 ? '待批阅' : score ? `${score}分` : (kind === KIND_EXAM ? '已交卷' : '已完成'))
      : (endMs > 0 && endMs <= now ? '已截止' : state === 2 ? '暂存未交' : (kind === KIND_EXAM ? '待参加' : '未提交'));
    task.deadlineAtMs = completed ? 0 : endMs;
    task.timeText = endText ? `${completed ? '截止' : '截止'} ${endText}` : '';
    task.detailUrl = detailUrl;
    return task;
  }

  private static parseFlippedTask(obj: Json | null, course: CourseItem, kind: string,
    detailUrl: string, now: number): TaskItem | null {
    if (!obj) return null;
    const title = firstNonEmpty(optString(obj, 'title'), optString(obj, 'homeworkTitle'), optString(obj, 'examName'), optString(obj, 'name'));
    if (!title) return null;
    const id = firstNonEmpty(optString(obj, 'id'), optString(obj, 'homeworkId'), optString(obj, 'examId'), title);
    const state = optInt(obj, 'completeStatus', optInt(obj, 'submitStatus', optInt(obj, 'state', optInt(obj, 'status', 0))));
    const stateName = firstNonEmpty(optString(obj, 'completeStatusName'), optString(obj, 'statusName'), optString(obj, 'stateName'));
    const completed = [3, 4, 5].indexOf(state) >= 0 || optString(obj, 'isComplete') === '1' ||
      stateName.indexOf('已完成') >= 0 || stateName.indexOf('已提交') >= 0 || stateName.indexOf('已批阅') >= 0 || stateName.indexOf('已交') >= 0;
    const endText = firstNonEmpty(optString(obj, 'endTime'), optString(obj, 'endDate'), optString(obj, 'deadline'), optString(obj, 'homeworkEndDate'));
    const endMs = parseDateMs(endText);
    const score = optInt(obj, 'isShowScore', 1) !== 0 ? scoreText(obj['answerScore'] ?? obj['score']) : '';
    const ended = optInt(obj, 'isEndSubmit', 0) === 1 || optInt(obj, 'examDateStatus', 0) === 3;
    const task = new TaskItem();
    task.platformId = PLATFORM_ZHIHUISHU;
    task.courseId = course.courseId;
    task.clazzId = course.clazzId;
    task.courseName = course.name;
    task.teacher = course.teacher;
    task.courseArchived = course.archived;
    task.kind = kind;
    task.itemId = id;
    task.title = title;
    task.completed = completed;
    task.statusText = completed ? (state === 3 && !score ? '待批阅' : score ? `${score}分` : (stateName || (kind === KIND_EXAM ? '已交卷' : '已完成')))
      : (ended || (endMs > 0 && endMs <= now) ? '已截止' : state === 2 ? '被打回' : (stateName || (kind === KIND_EXAM ? '待参加' : '未提交')));
    task.deadlineAtMs = completed ? 0 : endMs;
    task.timeText = endText ? `截止 ${endMs > 0 ? formatShanghai(endMs) : endText}` : '';
    task.detailUrl = detailUrl;
    return task;
  }

  private static async postEncrypted(session: HomeworkHttp, target: string, payload: Object,
    key: string, origin: string, referer: string, retry: boolean): Promise<Json> {
    const attempts = retry ? 2 : 1;
    for (let attempt = 0; attempt < attempts; attempt++) {
      const secret = await aesCbcEncrypt(JSON.stringify(payload), key, AES_CBC_IV);
      const form = new Map<string, string>();
      form.set('secretStr', secret);
      form.set('date', `${Date.now()}`);
      const headers: Record<string, string> = {};
      headers['Origin'] = origin;
      const response = await session.postForm(target, form, referer, headers);
      if (ZhihuishuImporter.authFailure(response)) throw new HomeworkAuthExpired('智慧树登录已失效，请重新登录');
      const root = parseJson(response.body);
      if (!root) throw new Error('智慧树返回数据异常');
      const message = firstNonEmpty(optString(root, 'message'), optString(root, 'msg'));
      const code = optInt(root, 'code', 0);
      if (attempt === 0 && retry && code === 500 && message.toLowerCase().indexOf('aes') >= 0) continue;
      ZhihuishuImporter.checkJsonAuth(root);
      if (response.code < 200 || response.code >= 300) throw new Error(message || `智慧树请求失败(${response.code})`);
      return root;
    }
    throw new Error('智慧树会话参数初始化失败，请重试');
  }

  private static checkJsonAuth(root: Json): void {
    const code = optInt(root, 'code', 0);
    const status = optString(root, 'status');
    const message = firstNonEmpty(optString(root, 'message'), optString(root, 'msg'));
    if (code === 401 || status === '401' || /未登录|重新登录|登录失效|登录已过期/.test(message)) {
      throw new HomeworkAuthExpired('智慧树登录已失效，请重新登录');
    }
  }

  private static authFailure(response: HomeworkResponse): boolean {
    if (response.code === 401 || response.code === 403) return true;
    const body = response.body || '';
    return /login\.zhihuishu\.com|passport\.zhihuishu\.com/i.test(body) && body.trim().startsWith('<');
  }

  private static extractUuid(cookies: Record<string, string>): string {
    try {
      const decoded = decodeURIComponent(cookies['CASLOGC'] || '');
      const obj = parseJson(decoded);
      const uuid = firstNonEmpty(optString(obj, 'uuid'), optString(obj, 'userId'));
      if (uuid) return uuid;
    } catch {
      // 继续尝试 jt-cas JWT。
    }
    const parts = (cookies['jt-cas'] || '').split('.');
    if (parts.length >= 2) {
      try {
        const payload = parseJson(util.TextDecoder.create('utf-8').decodeToString(decodeUrlBase64(parts[1])));
        return firstNonEmpty(optString(payload, 'uid'), optString(payload, 'nid'));
      } catch {
        return '';
      }
    }
    return '';
  }
}
