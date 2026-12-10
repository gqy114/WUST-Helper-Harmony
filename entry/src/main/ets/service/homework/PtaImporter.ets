/**
 * PtaImporter.ets — PTA（拼题A）题目集与考试导入
 *
 * 迁移来源：AndroidWustHelper request/PtaAssignmentImporter.java
 *
 * 流程：PTASession → /api/u/current 校验身份 → 分页拉取题目集
 *       → 对已作答的题目集补拉作答详情（得分/完成度）→ 生成课程与待办。
 */
import { CourseItem, TaskItem, KIND_WORK, KIND_EXAM, PLATFORM_PTA } from '../../model/HomeworkModels';
import { HomeworkHttp, HomeworkResponse } from '../../net/HomeworkHttp';
import { ImportResult, HomeworkAuthExpired, ProgressListener, buildResult } from './ImportTypes';

const PASSPORT_CURRENT_URL: string = 'https://passport.pintia.cn/api/u/current';
const PROBLEM_SETS_URL: string = 'https://pintia.cn/api/problem-sets';
const PROBLEM_SET_EXAMS_URL: string = 'https://pintia.cn/api/problem-sets/%s/exams';
const PROBLEM_SET_SUMMARIES_URL: string = 'https://pintia.cn/api/problem-sets/%s/problem-summaries';
const DETAIL_URL: string = 'https://pintia.cn/problem-sets/%s/exam';
const REFERER_ACTIVE: string = 'https://pintia.cn/problem-sets/active';
const REFERER_ROOT: string = 'https://pintia.cn/';

const PAGE_SIZE: number = 100;
const MAX_PAGES: number = 20;
const MIN_INTERVAL_MS: number = 180;

type Json = Record<string, Object>;

class ProblemSetCandidate {
  id: string = '';
  name: string = '';
  type: string = '';
  timeType: string = '';
  orgName: string = '';
  ownerNickname: string = '';
  examId: string = '';
  courseId: string = '';
  courseName: string = '';
  groupArchived: boolean = false;
  startAtMs: number = 0;
  endAtMs: number = 0;
}

function asJson(value: Object | undefined | null): Json | null {
  if (value === undefined || value === null) return null;
  if (typeof value !== 'object') return null;
  return value as Json;
}

function optString(obj: Json | null, key: string): string {
  if (!obj) return '';
  const value = obj[key];
  if (value === undefined || value === null) return '';
  if (typeof value === 'string') return value;
  return `${value}`;
}

function optInt(obj: Json | null, key: string, fallback: number): number {
  if (!obj) return fallback;
  const value = obj[key];
  if (value === undefined || value === null) return fallback;
  const parsed = Number(value);
  return Number.isNaN(parsed) ? fallback : Math.floor(parsed);
}

function optDouble(obj: Json | null, key: string, fallback: number): number {
  if (!obj) return fallback;
  const value = obj[key];
  if (value === undefined || value === null) return fallback;
  const parsed = Number(value);
  return Number.isNaN(parsed) ? fallback : parsed;
}

function optBoolean(obj: Json | null, key: string, fallback: boolean): boolean {
  if (!obj) return fallback;
  const value = obj[key];
  if (value === undefined || value === null) return fallback;
  return value === true || `${value}` === 'true';
}

function optObj(obj: Json | null, key: string): Json | null {
  if (!obj) return null;
  return asJson(obj[key]);
}

function optArray(obj: Json | null, key: string): Object[] | null {
  if (!obj) return null;
  const value = obj[key];
  return Array.isArray(value) ? value as Object[] : null;
}

function parseJsonObject(raw: string): Json | null {
  if (!raw) return null;
  try {
    return asJson(JSON.parse(raw) as Object);
  } catch {
    return null;
  }
}

function sleep(ms: number): Promise<void> {
  return new Promise<void>((resolve: () => void) => {
    setTimeout(() => resolve(), ms);
  });
}

export class PtaImporter {
  private static lastRequestAt: number = 0;

  private static async paced(session: HomeworkHttp, url: string): Promise<HomeworkResponse> {
    const now = Date.now();
    const wait = PtaImporter.lastRequestAt + MIN_INTERVAL_MS - now;
    if (wait > 0) await sleep(wait);
    const response = await session.get(url, REFERER_ACTIVE);
    PtaImporter.lastRequestAt = Date.now();
    return response;
  }

  static async importAll(cookies: Record<string, string>, onProgress: ProgressListener): Promise<ImportResult> {
    if (!cookies || !cookies['PTASession']) {
      throw new HomeworkAuthExpired('PTA登录已失效，请重新登录');
    }
    const session = new HomeworkHttp(cookies, 'pintia.cn');
    const anchorNowMs = Date.now();

    await PtaImporter.verifyAuthenticatedUser(session);

    const candidates = await PtaImporter.fetchAllProblemSets(session);
    const total = candidates.length;
    onProgress(total === 0 ? '未发现 PTA 题目集' : `正在整理 ${total} 个题目集...`);

    const courseMap: Map<string, CourseItem> = new Map();
    const hasActive: Map<string, boolean> = new Map();
    for (let i = 0; i < candidates.length; i++) {
      const candidate = candidates[i];
      let course = courseMap.get(candidate.courseId);
      if (!course) {
        course = new CourseItem();
        course.platformId = PLATFORM_PTA;
        course.courseId = candidate.courseId;
        course.clazzId = candidate.courseId;
        course.name = candidate.courseName;
        course.teacher = candidate.ownerNickname ? candidate.ownerNickname : candidate.orgName;
        course.archived = candidate.groupArchived;
        courseMap.set(candidate.courseId, course);
        hasActive.set(candidate.courseId, false);
      } else if (!course.teacher && candidate.ownerNickname) {
        course.teacher = candidate.ownerNickname;
      }
      if (candidate.endAtMs <= 0 || candidate.endAtMs > anchorNowMs) {
        hasActive.set(candidate.courseId, true);
      }
    }

    const courses: CourseItem[] = [];
    courseMap.forEach((course: CourseItem, key: string) => {
      if (hasActive.get(key) !== true) course.archived = true;
      courses.push(course);
    });

    const items: TaskItem[] = [];
    const seen: string[] = [];
    for (let i = 0; i < candidates.length; i++) {
      const candidate = candidates[i];
      const course = courseMap.get(candidate.courseId) ?? null;
      onProgress(`正在同步 PTA (${i + 1}/${total}) ${candidate.name}`);
      const task = await PtaImporter.resolveProblemSetTask(session, candidate, course, anchorNowMs);
      if (!task) continue;
      const key = `${task.platformId}:${task.courseId}:${task.clazzId}:${task.kind}:${task.itemId}:${task.title}`;
      if (seen.indexOf(key) >= 0) continue;
      seen.push(key);
      items.push(task);
    }

    return buildResult(PLATFORM_PTA, courses, items);
  }

  private static async verifyAuthenticatedUser(session: HomeworkHttp): Promise<void> {
    const response = await session.get(PASSPORT_CURRENT_URL, REFERER_ROOT);
    if (response.code === 401 || response.code === 403) {
      throw new HomeworkAuthExpired('PTA登录已失效，请重新登录');
    }
    if (response.code < 200 || response.code >= 300) {
      throw new Error(response.code === 429 ? 'PTA访问太频繁，请稍候再试' : `连接PTA失败(${response.code})`);
    }
    const root = parseJsonObject(response.body);
    const user = optObj(root, 'user');
    const id = optString(user, 'id');
    if (!user || !id || id === '0') {
      throw new HomeworkAuthExpired('PTA登录已失效，请重新登录');
    }
  }

  private static async fetchAllProblemSets(session: HomeworkHttp): Promise<ProblemSetCandidate[]> {
    const out: ProblemSetCandidate[] = [];
    const seenIds: string[] = [];

    for (let page = 0; page < MAX_PAGES; page++) {
      const url = `${PROBLEM_SETS_URL}?filter=%7B%7D&page=${page}&limit=${PAGE_SIZE}&order_by=END_AT&asc=false`;
      const response = await PtaImporter.paced(session, url);
      if (response.code === 401 || response.code === 403) {
        throw new HomeworkAuthExpired('PTA登录已失效，请重新登录');
      }
      if (response.code < 200 || response.code >= 300) {
        throw new Error(response.code === 429 ? 'PTA访问太频繁，请稍候再试' : `获取PTA题目集失败(${response.code})`);
      }
      const root = parseJsonObject(response.body);
      const problemSets = optArray(root, 'problemSets');
      if (!problemSets) throw new Error('PTA 返回的题目集格式无法识别');
      const total = optInt(root, 'total', 0);
      if (problemSets.length === 0) {
        if (total > out.length) throw new Error('PTA 题目集分页未完整返回');
        return out;
      }
      const previousCount = out.length;

      const examIdMap = optObj(root, 'examIdByProblemSetId');
      const groupsMap = optObj(root, 'userGroupsByProblemSetId');
      for (let i = 0; i < problemSets.length; i++) {
        const ps = asJson(problemSets[i]);
        if (!ps) continue;
        const id = optString(ps, 'id');
        const name = optString(ps, 'name');
        if (!id || !name || seenIds.indexOf(id) >= 0) continue;
        seenIds.push(id);

        const candidate = new ProblemSetCandidate();
        candidate.id = id;
        candidate.name = name;
        candidate.type = optString(ps, 'type');
        candidate.timeType = optString(ps, 'timeType');
        candidate.orgName = optString(ps, 'organizationName');
        candidate.ownerNickname = optString(ps, 'ownerNickname');
        candidate.examId = examIdMap ? optString(examIdMap, id) : '';

        const orgId = optString(ps, 'ownerOrganizationId');
        candidate.courseId = orgId ? `org_${orgId}` : 'pta_default';
        candidate.courseName = candidate.orgName ? candidate.orgName : 'PTA题目集';

        if (groupsMap) {
          const groupEntry = optObj(groupsMap, id);
          const groupItems = optArray(groupEntry, 'items');
          if (groupItems && groupItems.length > 0) {
            const group = asJson(groupItems[0]);
            const gid = optString(group, 'id');
            const gname = optString(group, 'name');
            if (gid) candidate.courseId = gid;
            if (gname) candidate.courseName = gname;
            candidate.groupArchived = optBoolean(group, 'archived', false);
          }
        }

        candidate.startAtMs = PtaImporter.parseIsoTimestampMs(optString(ps, 'startAt'));
        const rawEnd = PtaImporter.parseIsoTimestampMs(optString(ps, 'endAt'));
        candidate.endAtMs = PtaImporter.isPlaceholderDeadline(candidate.timeType, rawEnd) ? 0 : rawEnd;
        out.push(candidate);
      }

      if (out.length === previousCount) throw new Error('PTA 返回了重复或无效的题目集页面');
      if (total > 0 ? out.length >= total : problemSets.length < PAGE_SIZE) return out;
    }
    throw new Error('PTA 题目集超过本次同步的分页上限');
  }

  private static async resolveProblemSetTask(session: HomeworkHttp, candidate: ProblemSetCandidate,
    course: CourseItem | null, anchorNowMs: number): Promise<TaskItem | null> {
    const isExamKind = PtaImporter.isExamProblemSet(candidate.type, candidate.name);
    const kind = isExamKind ? KIND_EXAM : KIND_WORK;
    const detailUrl = DETAIL_URL.replace('%s', candidate.id);

    let hasStartedExam = candidate.examId.length > 0;
    let score = -1;
    let acceptCount = 0;
    let examEnded = false;
    let hideScore = false;
    let psStatus = '';
    let examStatus = '';
    let effectiveEndMs = candidate.endAtMs;
    let totalScore = 0;
    let totalProbs = 0;

    if (hasStartedExam) {
      const examResponse = await PtaImporter.paced(session, PROBLEM_SET_EXAMS_URL.replace('%s', candidate.id));
      if (examResponse.code === 401 || examResponse.code === 403) {
        throw new HomeworkAuthExpired('PTA登录已失效，请重新登录');
      }
      if (examResponse.code < 200 || examResponse.code >= 300) {
        throw new Error(examResponse.code === 429 ? 'PTA访问太频繁，请稍候再试' : `获取PTA作答详情失败(${examResponse.code})`);
      }
      const examRoot = parseJsonObject(examResponse.body);
      if (examRoot) {
        psStatus = optString(examRoot, 'status');
        const problemSetObj = optObj(examRoot, 'problemSet');
        const configObj = optObj(problemSetObj, 'problemSetConfig');
        hideScore = optBoolean(configObj, 'hideScore', false);

        const examObj = optObj(examRoot, 'exam');
        if (examObj) {
          score = optDouble(examObj, 'score', 0);
          acceptCount = optInt(examObj, 'acceptCount', 0);
          examEnded = optBoolean(examObj, 'ended', false);
          examStatus = optString(examObj, 'status');
          const examEndMs = PtaImporter.parseIsoTimestampMs(optString(examObj, 'endAt'));
          if (effectiveEndMs <= 0 && !PtaImporter.isPlaceholderDeadline(candidate.timeType, examEndMs)) {
            effectiveEndMs = examEndMs;
          }
        } else {
          hasStartedExam = false;
        }
      }

      const prelimEnded = examEnded || psStatus.toUpperCase() === 'END' ||
        examStatus.toUpperCase() === 'END' || (effectiveEndMs > 0 && effectiveEndMs <= anchorNowMs);

      if (hasStartedExam && !prelimEnded && !hideScore && (score > 0 || acceptCount > 0)) {
        const sumResponse = await PtaImporter.paced(session,
          PROBLEM_SET_SUMMARIES_URL.replace('%s', candidate.id));
        if (sumResponse.code >= 200 && sumResponse.code < 300) {
          const sumRoot = parseJsonObject(sumResponse.body);
          const summaries = optObj(sumRoot, 'summaries');
          if (summaries) {
            const keys = Object.keys(summaries);
            for (let i = 0; i < keys.length; i++) {
              const item = asJson(summaries[keys[i]]);
              if (!item) continue;
              totalProbs += optInt(item, 'total', 0);
              totalScore += optDouble(item, 'totalScore', 0);
            }
          }
        }
      }
    }

    const ended = examEnded || psStatus.toUpperCase() === 'END' || examStatus.toUpperCase() === 'END' ||
      (effectiveEndMs > 0 && effectiveEndMs <= anchorNowMs);
    const isFull = hasStartedExam && ((totalScore > 0 && score >= totalScore) ||
      (totalProbs > 0 && acceptCount >= totalProbs));

    let completed = false;
    let statusText = '';
    if (!hasStartedExam) {
      completed = false;
      if (effectiveEndMs > 0 && effectiveEndMs <= anchorNowMs) statusText = '已截止';
      else if (candidate.startAtMs > anchorNowMs) statusText = '未开放';
      else statusText = '未作答';
    } else if (isFull) {
      completed = true;
      statusText = hideScore ? (isExamKind ? '已交卷' : '已完成') : `${PtaImporter.formatScore(score)}分`;
    } else if (ended) {
      if (score > 0 || examEnded) {
        completed = true;
        statusText = hideScore ? (isExamKind ? '已交卷' : '已完成') : `${PtaImporter.formatScore(score)}分`;
      } else {
        completed = false;
        statusText = '已截止';
      }
    } else {
      completed = false;
      if (!hideScore && score > 0 && totalScore > 0) {
        statusText = `${PtaImporter.formatScore(score)}/${PtaImporter.formatScore(totalScore)}分`;
      } else if (acceptCount > 0 && totalProbs > 0) {
        statusText = `已做 ${acceptCount}/${totalProbs}`;
      } else {
        statusText = '作答中';
      }
    }

    const task = new TaskItem();
    task.platformId = PLATFORM_PTA;
    task.courseId = course ? course.courseId : candidate.courseId;
    task.clazzId = course ? course.clazzId : candidate.courseId;
    task.courseName = course ? course.name : candidate.courseName;
    task.teacher = candidate.ownerNickname ? candidate.ownerNickname : candidate.orgName;
    task.courseArchived = course ? course.archived : candidate.groupArchived;
    task.kind = kind;
    task.itemId = candidate.id;
    task.answerId = candidate.examId;
    task.title = candidate.name;
    task.statusText = statusText;
    task.completed = completed;
    if (completed) {
      task.deadlineAtMs = 0;
      if (effectiveEndMs > 0) task.timeText = `截止 ${PtaImporter.formatDisplayTime(effectiveEndMs)}`;
    } else {
      task.deadlineAtMs = effectiveEndMs;
      if (effectiveEndMs > 0) task.timeText = `截止 ${PtaImporter.formatDisplayTime(effectiveEndMs)}`;
      else if (candidate.startAtMs > 0) task.timeText = `开始 ${PtaImporter.formatDisplayTime(candidate.startAtMs)}`;
    }
    task.detailUrl = detailUrl;
    return task;
  }

  private static isExamProblemSet(type: string, name: string): boolean {
    const upper = type.toUpperCase();
    if (upper === 'EXAM' || upper === 'COMPETITION') return true;
    if (!name) return false;
    const keywords: string[] = ['考试', '测验', '选拔', '联考', '新生赛', '月考', '竞赛'];
    for (let i = 0; i < keywords.length; i++) {
      if (name.indexOf(keywords[i]) >= 0) return true;
    }
    return false;
  }

  private static isPlaceholderDeadline(timeType: string, endAtMs: number): boolean {
    if (timeType.toUpperCase() === 'ALWAYS_AVAILABLE' || endAtMs <= 0) return true;
    return new Date(endAtMs).getFullYear() >= 2037;
  }

  private static parseIsoTimestampMs(raw: string): number {
    if (!raw) return 0;
    const parsed = Date.parse(raw);
    return Number.isNaN(parsed) ? 0 : parsed;
  }

  private static formatDisplayTime(epochMs: number): string {
    const date = new Date(epochMs);
    const pad = (value: number): string => value < 10 ? `0${value}` : `${value}`;
    return `${pad(date.getMonth() + 1)}-${pad(date.getDate())} ${pad(date.getHours())}:${pad(date.getMinutes())}`;
  }

  private static formatScore(value: number): string {
    if (value < 0) return '0';
    const rounded = Math.round(value * 100) / 100;
    return Number.isInteger(rounded) ? `${rounded}` : `${rounded}`;
  }
}
