/**
 * HomeworkStore.ets — 作业安排本地存储
 *
 * 迁移来源：AndroidWustHelper SharePreferenceLab.getHomeworkSchedule / setHomeworkSchedule
 * 数据按学号隔离：换账号后不会看到上一个账号导入的作业。
 */
import { AppStorage } from '../store/AppStorage';
import { CredentialVault } from '../store/CredentialVault';
import { HomeworkSnapshotFiles } from './homework/HomeworkSnapshotFiles';
import { aesGcmDecrypt, aesGcmEncrypt, base64Decode, base64Encode, randomBytes }
  from '../net/DeviceLoginCrypto';
import {
  HomeworkSnapshot, PlatformSyncState, CourseItem, TaskItem,
  parseSnapshot, snapshotToJson, normalizeSnapshot, clearPlatformData, findPlatform, findPlatformState, mergePlatformSnapshot,
  HOMEWORK_PLATFORMS,
  PLATFORM_CHAOXING, PLATFORM_PTA, KIND_WORK, KIND_EXAM
} from '../model/HomeworkModels';

const SNAPSHOT_PREFIX = 'homeworkSnapshot:';
const COOKIE_PREFIX = 'homeworkCookies:';

export type HomeworkCookies = Record<string, string>;

export interface HomeworkAccount {
  key: string;
  epoch: number;
}

interface PendingHomeworkSync {
  account: HomeworkAccount;
  platformId: string;
}

export class HomeworkStore {
  private static instance: HomeworkStore | null = null;
  private pendingSync: PendingHomeworkSync[] = [];
  private snapshotWrites: Promise<void> = Promise.resolve();
  private credentialWrites: Promise<void> = Promise.resolve();

  static getInstance(): HomeworkStore {
    if (!HomeworkStore.instance) HomeworkStore.instance = new HomeworkStore();
    return HomeworkStore.instance;
  }

  async currentAccount(): Promise<HomeworkAccount | null> {
    const storage = AppStorage.getInstance();
    const epoch = storage.getSessionEpoch();
    if (!storage.isSessionCurrent(epoch) || !await storage.getIsLogin()) return null;
    const studentId = (await storage.getStudentId()).trim();
    if (!studentId || !storage.isSessionCurrent(epoch)) return null;
    return { key: studentId, epoch };
  }

  isCurrent(account: HomeworkAccount): boolean {
    return AppStorage.getInstance().isSessionCurrent(account.epoch);
  }

  async loadSnapshot(account: HomeworkAccount): Promise<HomeworkSnapshot> {
    if (!this.isCurrent(account)) return new HomeworkSnapshot();
    const stored = await HomeworkSnapshotFiles.read(account.key);
    const storage = AppStorage.getInstance();
    const legacy = stored === null ? await storage.getSettingString(SNAPSHOT_PREFIX + account.key, '') : '';
    return this.isCurrent(account) ? parseSnapshot(stored ?? legacy) : new HomeworkSnapshot();
  }

  private async writeSnapshot(account: HomeworkAccount, snapshot: HomeworkSnapshot): Promise<void> {
    if (!this.isCurrent(account)) return;
    await HomeworkSnapshotFiles.write(account.key, snapshotToJson(snapshot));
    await AppStorage.getInstance().setSettingString(SNAPSHOT_PREFIX + account.key, '');
  }

  private updateSnapshot(account: HomeworkAccount,
    update: (current: HomeworkSnapshot) => HomeworkSnapshot | null): Promise<HomeworkSnapshot> {
    const write = this.snapshotWrites.then(async (): Promise<HomeworkSnapshot> => {
      const current = await this.loadSnapshot(account);
      if (!this.isCurrent(account)) return current;
      const updated = update(current);
      if (updated) await this.writeSnapshot(account, updated);
      return updated ?? current;
    });
    this.snapshotWrites = write.then(() => {}, () => {});
    return write;
  }

  async mergeImport(account: HomeworkAccount, platformId: string, state: PlatformSyncState,
    courses: CourseItem[], items: TaskItem[]): Promise<HomeworkSnapshot> {
    return this.updateSnapshot(account, (current: HomeworkSnapshot): HomeworkSnapshot => {
      const hasCourses = current.courses.some((course: CourseItem): boolean => course.platformId === platformId);
      const hasItems = current.items.some((item: TaskItem): boolean => item.platformId === platformId);
      if ((courses.length === 0 && hasCourses) || (items.length === 0 && hasItems)) {
        throw new Error('本次未取得完整作业数据，已保留上次记录');
      }
      return mergePlatformSnapshot(current, platformId, state, courses, items);
    });
  }

  async loadCookies(account: HomeworkAccount, platformId: string): Promise<HomeworkCookies> {
    const spec = findPlatform(platformId);
    if (!spec?.supported || !this.isCurrent(account)) return {};
    const key = `${COOKIE_PREFIX}${account.key}:${platformId}`;
    const storage = AppStorage.getInstance();
    const stored = await storage.getSettingString(key, '');
    if (!stored || !this.isCurrent(account)) return {};
    const parts = stored.split(':');
    if (parts.length !== 3 || parts[0] !== 'v1') {
      await storage.setSettingString(key, '');
      return {};
    }
    const secret = await CredentialVault.read(key);
    if (!secret || !this.isCurrent(account)) return {};
    try {
      const clear = await aesGcmDecrypt(base64Decode(secret), base64Decode(parts[1]), key, base64Decode(parts[2]));
      return this.isCurrent(account) ? JSON.parse(clear) as HomeworkCookies : {};
    } catch {
      return {};
    }
  }

  saveCookies(account: HomeworkAccount, platformId: string, cookies: HomeworkCookies): Promise<void> {
    const write = this.credentialWrites.then(() => this.writeCookies(account, platformId, cookies));
    this.credentialWrites = write.catch(() => {});
    return write;
  }

  private async writeCookies(account: HomeworkAccount, platformId: string, cookies: HomeworkCookies): Promise<void> {
    const spec = findPlatform(platformId);
    if (!spec?.supported || !this.isCurrent(account)) return;
    const required: HomeworkCookies = {};
    for (const name of spec.requiredCookies) {
      if (cookies[name]) required[name] = cookies[name];
    }
    const key = `${COOKIE_PREFIX}${account.key}:${platformId}`;
    const storage = AppStorage.getInstance();
    if (Object.keys(required).length === 0) {
      await this.deleteCookies(account.key, platformId);
      return;
    }
    let secret = await CredentialVault.read(key);
    if (!secret) {
      secret = base64Encode(randomBytes(32));
      await CredentialVault.write(key, secret);
    }
    const nonce = randomBytes(12);
    const cipher = await aesGcmEncrypt(base64Decode(secret), nonce, key, JSON.stringify(required));
    if (this.isCurrent(account)) {
      await storage.setSettingString(key, `v1:${base64Encode(nonce)}:${base64Encode(cipher)}`);
    }
  }

  queueSync(account: HomeworkAccount, platformId: string): void {
    if (!this.isCurrent(account)) return;
    if (this.pendingSync.some((job: PendingHomeworkSync): boolean =>
      job.account.epoch === account.epoch && job.account.key === account.key && job.platformId === platformId)) return;
    this.pendingSync.push({ account, platformId });
  }

  takePendingSync(account: HomeworkAccount): string[] {
    if (!this.isCurrent(account)) return [];
    const ids = this.pendingSync.filter((job: PendingHomeworkSync): boolean =>
      job.account.epoch === account.epoch && job.account.key === account.key)
      .map((job: PendingHomeworkSync): string => job.platformId);
    this.pendingSync = [];
    return ids;
  }

  clearAccountCredentials(studentId: string): Promise<void> {
    if (!studentId) return Promise.resolve();
    this.pendingSync = this.pendingSync.filter((job: PendingHomeworkSync): boolean => job.account.key !== studentId);
    const clear = this.credentialWrites.then(async (): Promise<void> => {
      for (const platform of HOMEWORK_PLATFORMS) {
        if (platform.supported) await this.deleteCookies(studentId, platform.id);
      }
    });
    this.credentialWrites = clear.catch(() => {});
    return clear;
  }

  private async deleteCookies(studentId: string, platformId: string): Promise<void> {
    const key = `${COOKIE_PREFIX}${studentId}:${platformId}`;
    await AppStorage.getInstance().setSettingString(key, '');
    await CredentialVault.write(key, '');
  }

  async markPlatformExpired(account: HomeworkAccount, platformId: string): Promise<HomeworkSnapshot> {
    await this.saveCookies(account, platformId, {});
    return this.updateSnapshot(account, (current: HomeworkSnapshot): HomeworkSnapshot | null => {
      const platform = findPlatformState(current, platformId);
      if (!platform || !platform.connected) return null;
      platform.connected = false;
      return current;
    });
  }

  async clearPlatform(account: HomeworkAccount, platformId: string): Promise<HomeworkSnapshot> {
    await this.saveCookies(account, platformId, {});
    return this.updateSnapshot(account, (current: HomeworkSnapshot): HomeworkSnapshot =>
      clearPlatformData(current, platformId));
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
