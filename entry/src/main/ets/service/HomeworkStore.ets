/**
 * HomeworkStore.ets — 作业安排本地存储
 *
 * 迁移来源：AndroidWustHelper SharePreferenceLab.getHomeworkSchedule / setHomeworkSchedule
 * 数据按学号隔离：换账号后不会看到上一个账号导入的作业。
 */
import { AppStorage } from '../store/AppStorage';
import {
  HomeworkSnapshot, PlatformSyncState, CourseItem, TaskItem,
  parseSnapshot, snapshotToJson, normalizeSnapshot, clearPlatformData,
  PLATFORM_CHAOXING, PLATFORM_PTA, KIND_WORK, KIND_EXAM
} from '../model/HomeworkModels';

const SNAPSHOT_PREFIX = 'homeworkSnapshot:';
const COOKIE_PREFIX = 'homeworkCookies:';
const LOCAL_ACCOUNT = 'local';

export type HomeworkCookies = Record<string, string>;

export class HomeworkStore {
  private static instance: HomeworkStore | null = null;

  static getInstance(): HomeworkStore {
    if (!HomeworkStore.instance) HomeworkStore.instance = new HomeworkStore();
    return HomeworkStore.instance;
  }

  private async accountKey(): Promise<string> {
    try {
      const studentId = (await AppStorage.getInstance().getStudentId()).trim();
      return studentId.length > 0 ? studentId : LOCAL_ACCOUNT;
    } catch {
      return LOCAL_ACCOUNT;
    }
  }

  async loadSnapshot(): Promise<HomeworkSnapshot> {
    const storage = AppStorage.getInstance();
    const key = `${SNAPSHOT_PREFIX}${await this.accountKey()}`;
    const raw = await storage.getSettingString(key, '');
    return parseSnapshot(raw);
  }

  async saveSnapshot(snapshot: HomeworkSnapshot): Promise<void> {
    const storage = AppStorage.getInstance();
    const key = `${SNAPSHOT_PREFIX}${await this.accountKey()}`;
    await storage.setSettingString(key, snapshotToJson(snapshot));
  }

  async loadCookies(platformId: string): Promise<HomeworkCookies> {
    const storage = AppStorage.getInstance();
    const key = `${COOKIE_PREFIX}${await this.accountKey()}:${platformId}`;
    const raw = await storage.getSettingString(key, '');
    if (!raw) return {};
    try {
      return JSON.parse(raw) as HomeworkCookies;
    } catch {
      return {};
    }
  }

  async saveCookies(platformId: string, cookies: HomeworkCookies): Promise<void> {
    const storage = AppStorage.getInstance();
    const key = `${COOKIE_PREFIX}${await this.accountKey()}:${platformId}`;
    await storage.setSettingString(key, JSON.stringify(cookies ?? {}));
  }

  async clearPlatform(platformId: string): Promise<HomeworkSnapshot> {
    const current = await this.loadSnapshot();
    const cleared = clearPlatformData(current, platformId);
    await this.saveCookies(platformId, {});
    await this.saveSnapshot(cleared);
    return cleared;
  }

  /** 是否有该平台仍可用的登录凭据。 */
  hasRequiredCookies(required: string[], cookies: HomeworkCookies): boolean {
    if (!cookies) return false;
    for (let i = 0; i < required.length; i++) {
      const value = cookies[required[i]];
      if (!value || `${value}`.length === 0) return false;
    }
    return true;
  }
}

function task(platformId: string, courseId: string, courseName: string, teacher: string,
  kind: string, itemId: string, title: string, statusText: string, completed: boolean,
  timeText: string, deadlineAtMs: number, detailUrl: string): TaskItem {
  const item = new TaskItem();
  item.platformId = platformId;
  item.courseId = courseId;
  item.clazzId = courseId;
  item.courseName = courseName;
  item.teacher = teacher;
  item.kind = kind;
  item.itemId = itemId;
  item.title = title;
  item.statusText = statusText;
  item.completed = completed;
  item.timeText = timeText;
  item.deadlineAtMs = deadlineAtMs;
  item.detailUrl = detailUrl;
  return item;
}

function course(platformId: string, courseId: string, name: string, teacher: string): CourseItem {
  const item = new CourseItem();
  item.platformId = platformId;
  item.courseId = courseId;
  item.clazzId = courseId;
  item.name = name;
  item.teacher = teacher;
  return item;
}

function state(platformId: string, courses: number, works: number, exams: number,
  pending: number, lastSyncAt: number): PlatformSyncState {
  const item = new PlatformSyncState();
  item.platformId = platformId;
  item.connected = true;
  item.courseCount = courses;
  item.workCount = works;
  item.examCount = exams;
  item.pendingCount = pending;
  item.lastSyncAt = lastSyncAt;
  return item;
}

/**
 * 演示数据：仅在 isUseMockData 打开且本机没有真实快照时使用，
 * 方便在没有各平台账号的设备上检查布局与交互。
 */
export function buildMockSnapshot(): HomeworkSnapshot {
  const now = Date.now();
  const hour = 3600000;
  const day = 24 * hour;
  const courses: CourseItem[] = [
    course(PLATFORM_CHAOXING, '24110001', 'Java 程序设计', '张明'),
    course(PLATFORM_CHAOXING, '24110002', '数据结构与算法', '李慧'),
    course(PLATFORM_PTA, '24130001', '程序设计基础实践', '陈磊')
  ];
  const items: TaskItem[] = [
    task(PLATFORM_CHAOXING, '24110001', 'Java 程序设计', '张明', KIND_WORK, 'w1',
      '第 5 章 面向对象编程练习', '待完成', false, '剩余 1 天 3 小时', now + day + 3 * hour,
      'https://mooc1.chaoxing.com/mooc2/work/view?workId=w1'),
    task(PLATFORM_CHAOXING, '24110001', 'Java 程序设计', '张明', KIND_EXAM, 'e1',
      '期中测验（第 1-5 章）', '待完成', false, '剩余 3 小时 20 分', now + 3 * hour + 20 * 60000,
      'https://mooc1.chaoxing.com/exam-ans/exam/test/look?examId=e1'),
    task(PLATFORM_CHAOXING, '24110002', '数据结构与算法', '李慧', KIND_WORK, 'w2',
      '第 4 章 树与二叉树作业', '已完成', true, '剩余 2 天', now + 2 * day,
      'https://mooc1.chaoxing.com/mooc2/work/view?workId=w2'),
    task(PLATFORM_CHAOXING, '24110002', '数据结构与算法', '李慧', KIND_WORK, 'w3',
      '第 3 章 栈与队列作业', '已完成', true, '剩余 1 天', now + day,
      'https://mooc1.chaoxing.com/mooc2/work/view?workId=w3'),
    task(PLATFORM_PTA, '24130001', '程序设计基础实践', '陈磊', KIND_WORK, 'p1',
      '题目集 4-1 循环结构（12 题）', '进行中', false, '剩余 22 小时', now + 22 * hour,
      'https://pintia.cn/problem-sets/24130001/exam'),
    task(PLATFORM_PTA, '24130001', '程序设计基础实践', '陈磊', KIND_WORK, 'p2',
      '题目集 3-2 分支结构（10 题）', '已完成', true, '剩余 4 天', now + 4 * day,
      'https://pintia.cn/problem-sets/24130001/exam')
  ];
  const snapshot = new HomeworkSnapshot();
  snapshot.updatedAt = now;
  snapshot.courses = courses;
  snapshot.items = items;
  snapshot.platforms = [
    state(PLATFORM_CHAOXING, 2, 3, 1, 2, now - 40 * 60000),
    state(PLATFORM_PTA, 1, 2, 0, 1, now - 3 * day)
  ];
  return normalizeSnapshot(snapshot);
}
