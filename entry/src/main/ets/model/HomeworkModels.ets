/**
 * HomeworkModels.ets — 作业安排数据模型与平台规格
 *
 * 迁移来源：AndroidWustHelper b1b3787
 *   bean/javabean/data/HomeworkData.java
 *
 * 说明：作业数据完全在客户端聚合。各学习平台的 Cookie 由登录页采集，
 * 导入器直接访问平台接口，本机按学号分账号保存，不经过武科大助手后端。
 */

export const HOMEWORK_SCHEMA_VERSION: number = 1;

export const PLATFORM_CHAOXING: string = 'chaoxing';
export const PLATFORM_ZHIHUISHU: string = 'zhihuishu';
export const PLATFORM_YUKETANG: string = 'yuketang';
export const PLATFORM_UNIPUS: string = 'unipus';
export const PLATFORM_ICOURSE163: string = 'icourse163';
export const PLATFORM_PTA: string = 'pta';

export const KIND_WORK: string = 'work';
export const KIND_EXAM: string = 'exam';

/** 平台静态规格：登录入口、需要采集的 Cookie、品牌色。 */
export interface PlatformSpec {
  id: string;
  name: string;
  subtitle: string;
  supported: boolean;
  websiteOnly?: boolean;
  loginUrl: string;
  cookieDomains: string[];
  requiredCookies: string[];
  icon: Resource;
  primaryColor: string;
  softColor: string;
  textColor: string;
}

export const HOMEWORK_PLATFORMS: PlatformSpec[] = [
  {
    id: PLATFORM_CHAOXING,
    name: '学习通',
    subtitle: '支持课程作业与考试同步',
    supported: true,
    loginUrl: 'https://passport2.chaoxing.com/login?fid=&newversion=true&refer=https%3A%2F%2Fi.chaoxing.com',
    cookieDomains: ['i.chaoxing.com', 'passport2.chaoxing.com', 'mooc2-ans.chaoxing.com', 'mooc1.chaoxing.com'],
    requiredCookies: ['_uid', '_d', 'vc3'],
    icon: $r('app.media.ic_platform_chaoxing'),
    primaryColor: '#C9060E',
    softColor: '#FDECEC',
    textColor: '#B80810'
  },
  {
    id: PLATFORM_ZHIHUISHU,
    name: '智慧树',
    subtitle: '打开官网',
    supported: false,
    websiteOnly: true,
    loginUrl: 'https://login.zhihuishu.com/?origin=zhs',
    cookieDomains: [
      'www.zhihuishu.com', 'login.zhihuishu.com', 'passport.zhihuishu.com',
      'onlineweb.zhihuishu.com', 'onlineservice-api.zhihuishu.com',
      'studentexam-api.zhihuishu.com', 'taurusexam-api.zhihuishu.com',
      'hike-teaching-api.zhihuishu.com', 'zhihuishu.com'
    ],
    requiredCookies: ['CASTGC', 'CASLOGC', 'jt-cas'],
    icon: $r('app.media.ic_platform_zhihuishu'),
    primaryColor: '#58A83E',
    softColor: '#ECF7E8',
    textColor: '#3B8225'
  },
  {
    id: PLATFORM_PTA,
    name: 'PTA',
    subtitle: '支持题目集与考试同步',
    supported: true,
    loginUrl: 'https://pintia.cn/auth/login',
    cookieDomains: ['pintia.cn', 'passport.pintia.cn', 'www.pintia.cn', 'www.patest.cn'],
    requiredCookies: ['PTASession'],
    icon: $r('app.media.ic_platform_pta'),
    primaryColor: '#0C4991',
    softColor: '#E8F0FA',
    textColor: '#0C4991'
  },
  {
    id: PLATFORM_YUKETANG,
    name: '雨课堂',
    subtitle: '开发中...',
    supported: false,
    loginUrl: 'https://www.yuketang.cn/web',
    cookieDomains: ['yuketang.cn'],
    requiredCookies: [],
    icon: $r('app.media.ic_platform_yuketang'),
    primaryColor: '#5B96F0',
    softColor: '#EAF2FE',
    textColor: '#2E6CD0'
  },
  {
    id: PLATFORM_UNIPUS,
    name: 'U校园',
    subtitle: '开发中...',
    supported: false,
    loginUrl: 'https://u.unipus.cn/',
    cookieDomains: ['unipus.cn'],
    requiredCookies: [],
    icon: $r('app.media.ic_platform_unipus'),
    primaryColor: '#0B3253',
    softColor: '#E8EFF7',
    textColor: '#0B3253'
  },
  {
    id: PLATFORM_ICOURSE163,
    name: '中国大学MOOC',
    subtitle: '开发中...',
    supported: false,
    loginUrl: 'https://www.icourse163.org/',
    cookieDomains: ['icourse163.org'],
    requiredCookies: [],
    icon: $r('app.media.ic_platform_icourse163'),
    primaryColor: '#4FA444',
    softColor: '#EBF6EA',
    textColor: '#35802D'
  }
];

export class CourseItem {
  platformId: string = '';
  courseId: string = '';
  clazzId: string = '';
  cpi: string = '';
  name: string = '';
  teacher: string = '';
  archived: boolean = false;
}

export class TaskItem {
  platformId: string = '';
  courseId: string = '';
  clazzId: string = '';
  courseName: string = '';
  teacher: string = '';
  courseArchived: boolean = false;
  kind: string = KIND_WORK;
  itemId: string = '';
  answerId: string = '';
  title: string = '';
  statusText: string = '';
  completed: boolean = false;
  timeText: string = '';
  deadlineAtMs: number = 0;
  detailUrl: string = '';
}

export class PlatformSyncState {
  platformId: string = '';
  connected: boolean = false;
  lastSyncAt: number = 0;
  courseCount: number = 0;
  workCount: number = 0;
  examCount: number = 0;
  pendingCount: number = 0;
}

export class HomeworkSnapshot {
  schema: number = HOMEWORK_SCHEMA_VERSION;
  updatedAt: number = 0;
  platforms: PlatformSyncState[] = [];
  courses: CourseItem[] = [];
  items: TaskItem[] = [];
}

export function findPlatform(platformId: string): PlatformSpec | null {
  for (let i = 0; i < HOMEWORK_PLATFORMS.length; i++) {
    if (HOMEWORK_PLATFORMS[i].id === platformId) return HOMEWORK_PLATFORMS[i];
  }
  return null;
}

function safe(value: string | undefined | null): string {
  return value === undefined || value === null ? '' : `${value}`.trim();
}

export function courseKeyOf(course: CourseItem): string {
  return `${safe(course.platformId)}:${safe(course.courseId)}:${safe(course.clazzId)}`;
}

export function taskCourseKey(task: TaskItem): string {
  return `${safe(task.platformId)}:${safe(task.courseId)}:${safe(task.clazzId)}`;
}

export function taskUniqueKey(task: TaskItem): string {
  return `${taskCourseKey(task)}:${safe(task.kind)}:${safe(task.itemId)}:${safe(task.title)}`;
}

export function isExamTask(task: TaskItem): boolean {
  return task.kind === KIND_EXAM;
}

export function isTaskOverdue(task: TaskItem, nowMs: number): boolean {
  if (task.completed) return false;
  const status = safe(task.statusText);
  if (status.indexOf('过期') >= 0 || status.indexOf('截止') >= 0) return true;
  return task.deadlineAtMs > 0 && task.deadlineAtMs <= nowMs;
}

/** 把「剩余 3 天 5 小时」这类文案换算成绝对截止时间。 */
export function computeDeadlineMs(timeText: string, anchorMs: number): number {
  const text = safe(timeText);
  if (!text) return 0;
  if (text.indexOf('剩余') < 0 && text.indexOf('小时') < 0 &&
    text.indexOf('分钟') < 0 && text.indexOf('天') < 0) {
    return 0;
  }
  let minutes = 0;
  let matched = false;
  const dayMatch = text.match(/(\d+)\s*天/);
  if (dayMatch) {
    minutes += Number(dayMatch[1]) * 24 * 60;
    matched = true;
  }
  const hourMatch = text.match(/(\d+)\s*小时/);
  if (hourMatch) {
    minutes += Number(hourMatch[1]) * 60;
    matched = true;
  }
  const minuteMatch = text.match(/(\d+)\s*分/);
  if (minuteMatch) {
    minutes += Number(minuteMatch[1]);
    matched = true;
  }
  if (!matched || minutes <= 0) return 0;
  return anchorMs + minutes * 60000;
}

/** 与安卓端一致的剩余时间展示：剩 n 天 n 小时 / 剩 n 小时 n 分 / 剩 n 分钟。 */
export function formatRemainingDisplay(task: TaskItem, nowMs: number): string {
  if (task.deadlineAtMs > 0) {
    const diff = task.deadlineAtMs - nowMs;
    if (diff <= 0) return task.completed ? '' : '已到截止时间';
    const totalMin = Math.floor(diff / 60000);
    const days = Math.floor(totalMin / 1440);
    const hours = Math.floor((totalMin % 1440) / 60);
    const mins = totalMin % 60;
    if (days > 0) return `剩 ${days} 天 ${hours} 小时`;
    if (hours > 0) return `剩 ${hours} 小时 ${mins} 分`;
    return `剩 ${Math.max(1, mins)} 分钟`;
  }
  return safe(task.timeText);
}

/** 平台卡片上的粗粒度刷新时间：刚刚 / 半天内 / n 天前。 */
export function formatCoarseRefreshTime(lastSyncAt: number, nowMs: number): string {
  if (!lastSyncAt || lastSyncAt <= 0) return '尚未同步';
  const diff = nowMs - lastSyncAt;
  if (diff < 0) return '刚刚';
  const minutes = Math.floor(diff / 60000);
  if (minutes < 5) return '刚刚';
  if (minutes < 60) return `${minutes} 分钟前`;
  const hours = Math.floor(minutes / 60);
  if (hours < 12) return `${hours} 小时前`;
  if (hours < 24) return '半天内';
  const days = Math.floor(hours / 24);
  if (days < 30) return `${days} 天前`;
  return '很久以前';
}

export function hasSnapshotContent(snapshot: HomeworkSnapshot | null): boolean {
  if (!snapshot) return false;
  return snapshot.platforms.length > 0 || snapshot.courses.length > 0 || snapshot.items.length > 0;
}

export function findPlatformState(snapshot: HomeworkSnapshot | null,
  platformId: string): PlatformSyncState | null {
  if (!snapshot) return null;
  for (let i = 0; i < snapshot.platforms.length; i++) {
    if (snapshot.platforms[i].platformId === platformId) return snapshot.platforms[i];
  }
  return null;
}

/** 兜底清洗：丢弃空标题、空课程号，按 key 去重，字段补齐默认值。 */
export function normalizeSnapshot(input: HomeworkSnapshot | null): HomeworkSnapshot {
  const out = new HomeworkSnapshot();
  if (!input) return out;
  out.schema = input.schema && input.schema > 0 ? input.schema : HOMEWORK_SCHEMA_VERSION;
  out.updatedAt = Math.max(0, Number(input.updatedAt) || 0);

  const states = new Map<string, PlatformSyncState>();
  const platforms = input.platforms || [];
  for (let i = 0; i < platforms.length; i++) {
    const raw = platforms[i];
    if (!raw) continue;
    const platformId = safe(raw.platformId);
    if (!platformId || states.has(platformId)) continue;
    const state = new PlatformSyncState();
    state.platformId = platformId;
    state.connected = raw.connected === true;
    state.lastSyncAt = Math.max(0, Number(raw.lastSyncAt) || 0);
    out.platforms.push(state);
    states.set(platformId, state);
  }

  const courseSeen: string[] = [];
  const courses = input.courses || [];
  for (let i = 0; i < courses.length; i++) {
    const raw = courses[i];
    if (!raw) continue;
    const courseId = safe(raw.courseId);
    if (!courseId) continue;
    const course = new CourseItem();
    course.platformId = safe(raw.platformId) || PLATFORM_CHAOXING;
    course.courseId = courseId;
    course.clazzId = safe(raw.clazzId);
    course.cpi = safe(raw.cpi);
    course.name = safe(raw.name);
    course.teacher = safe(raw.teacher);
    course.archived = raw.archived === true;
    const key = courseKeyOf(course);
    if (courseSeen.indexOf(key) >= 0) continue;
    courseSeen.push(key);
    out.courses.push(course);
    const state = states.get(course.platformId);
    if (state) state.courseCount++;
  }

  const itemSeen: string[] = [];
  const items = input.items || [];
  for (let i = 0; i < items.length; i++) {
    const raw = items[i];
    if (!raw) continue;
    const title = safe(raw.title);
    if (!title) continue;
    const task = new TaskItem();
    task.platformId = safe(raw.platformId) || PLATFORM_CHAOXING;
    task.courseId = safe(raw.courseId);
    task.clazzId = safe(raw.clazzId);
    task.courseName = safe(raw.courseName);
    task.teacher = safe(raw.teacher);
    task.courseArchived = raw.courseArchived === true;
    task.kind = raw.kind === KIND_EXAM ? KIND_EXAM : KIND_WORK;
    task.itemId = safe(raw.itemId);
    task.answerId = safe(raw.answerId);
    task.title = title;
    task.statusText = safe(raw.statusText);
    task.completed = raw.completed === true;
    task.timeText = safe(raw.timeText);
    task.deadlineAtMs = Math.max(0, Number(raw.deadlineAtMs) || 0);
    task.detailUrl = safe(raw.detailUrl);
    const key = taskUniqueKey(task);
    if (itemSeen.indexOf(key) >= 0) continue;
    itemSeen.push(key);
    out.items.push(task);
    const state = states.get(task.platformId);
    if (state) {
      if (isExamTask(task)) state.examCount++;
      else state.workCount++;
      if (!task.completed) state.pendingCount++;
    }
  }
  return out;
}

export function parseSnapshot(json: string): HomeworkSnapshot {
  if (!json) return new HomeworkSnapshot();
  try {
    return normalizeSnapshot(JSON.parse(json) as HomeworkSnapshot);
  } catch (err) {
    console.warn('HomeworkModels', `snapshot parse failed: ${err}`);
    return new HomeworkSnapshot();
  }
}

export function snapshotToJson(snapshot: HomeworkSnapshot): string {
  return JSON.stringify(normalizeSnapshot(snapshot));
}

/** 只替换某个平台的数据，其余平台保持不变。 */
export function mergePlatformSnapshot(existing: HomeworkSnapshot | null, platformId: string,
  newState: PlatformSyncState | null, newCourses: CourseItem[], newItems: TaskItem[]): HomeworkSnapshot {
  const base = normalizeSnapshot(existing);
  const merged = new HomeworkSnapshot();
  merged.schema = HOMEWORK_SCHEMA_VERSION;
  merged.updatedAt = Date.now();

  for (let i = 0; i < base.platforms.length; i++) {
    if (base.platforms[i].platformId !== platformId) merged.platforms.push(base.platforms[i]);
  }
  if (newState) merged.platforms.push(newState);

  for (let i = 0; i < base.courses.length; i++) {
    if (base.courses[i].platformId !== platformId) merged.courses.push(base.courses[i]);
  }
  for (let i = 0; i < newCourses.length; i++) merged.courses.push(newCourses[i]);

  for (let i = 0; i < base.items.length; i++) {
    if (base.items[i].platformId !== platformId) merged.items.push(base.items[i]);
  }
  for (let i = 0; i < newItems.length; i++) merged.items.push(newItems[i]);

  return normalizeSnapshot(merged);
}

export function clearPlatformData(existing: HomeworkSnapshot | null, platformId: string): HomeworkSnapshot {
  return mergePlatformSnapshot(existing, platformId, null, [], []);
}

/** 汇总某平台导入结果，生成同步状态。 */
export function buildPlatformState(platformId: string, courses: CourseItem[],
  items: TaskItem[]): PlatformSyncState {
  const state = new PlatformSyncState();
  state.platformId = platformId;
  state.connected = true;
  state.lastSyncAt = Date.now();
  state.courseCount = courses.length;
  for (let i = 0; i < items.length; i++) {
    if (isExamTask(items[i])) state.examCount++;
    else state.workCount++;
    if (!items[i].completed) state.pendingCount++;
  }
  return state;
}
