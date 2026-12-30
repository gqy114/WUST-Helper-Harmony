
/**
 * 对应原 Android 端 SharePreferenceLab + SPTool
 * 统一封装 preferences，单 store 存储
 *
 * 文件路径：entry/src/main/ets/store/AppStorage.ts
 */
import { preferences } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';
import { ScheduleSettings, DEFAULT_SETTINGS, CourseArchive, CourseData } from '../model/CourseModel';

import { CredentialVault } from './CredentialVault';

const PASSWORD_KEYS: string[] = ['password', 'physicalExperimentPassword'];
const SESSION_TOKEN_KEYS: string[] = ['token', 'appAuthAccessToken', 'appAuthRefreshToken'];

export interface WidgetSchedule {
  status?: string;
  account: string;
  archiveId: string;
  archives: CourseArchive[];
  courses: CourseData[];
  termStart: string;
  semester: string;
}

interface ElectricityCacheRoom { id: string; }

const STORE_NAME = 'wusthelper_prefs';
const LARGE_VALUE_CHUNK_SIZE = 64 * 1024;

export class AppStorage {
  private static instance: AppStorage;
  private kvStore: preferences.Preferences | null = null;
  private credentialMigration: Promise<void> | null = null;
  private initPromise: Promise<void> | null = null;
  onElectricityRoomsChanged?: () => void;
  private cachedStudentId: string = '';

  private constructor() {}

  static getInstance(): AppStorage {
    if (!AppStorage.instance) {
      AppStorage.instance = new AppStorage();
    }
    return AppStorage.instance;
  }

  async init(context: common.Context): Promise<void> {
    if (this.initPromise) return this.initPromise;
    const run = (async (): Promise<void> => {
      this.kvStore = await preferences.getPreferences(context, STORE_NAME);
      if (!this.credentialMigration) this.credentialMigration = this.migrateCredentials();
      try {
        await this.credentialMigration;
      } catch (error) {
        this.credentialMigration = null;
        throw error;
      }
      // 升级后第一次启动就确定旧档案归属，而不是等用户点开档案页。
      await this.claimLegacyArchives();
      await this.claimLegacyProfileForAccount(await this.getStudentId());
    })();
    this.initPromise = run;
    // 只保护同一轮并发初始化。完成后释放标记，允许测试/多次创建上下文时
    // 重新绑定 Preferences 实例，同时不会让并发调用重复执行迁移。
    run.then(() => {
      if (this.initPromise === run) this.initPromise = null;
    }, () => {
      if (this.initPromise === run) this.initPromise = null;
    });
    return run;
  }

  /**
   * 旧版本只有全局课表档案。认领必须发生在「首个账号启动/登录」时点，
   * 否则 A 升级后没打开档案页就切到 B，B 会误认领 A 的档案。
   * 旧数据只复制不删除。
   */
  private async claimLegacyArchives(): Promise<void> {
    const migrated = await this.getBool('courseArchivesMigrated', false);
    if (migrated) {
      return;
    }
    const sid = await this.getStudentId();
    if (!sid) {
      return;
    }
    const legacy = await this.getLargeString('courseArchives', '');
    if (legacy) {
      const scopedKey = await this.archiveKey('courseArchives');
      if (!(await this.getStr(scopedKey, ''))) {
        await this.putLargeString(scopedKey, legacy);
      }
    }
    const legacyId = await this.getStr('currentArchiveId', '');
    if (legacyId) {
      const scopedIdKey = await this.archiveKey('currentArchiveId');
      if (!(await this.getStr(scopedIdKey, ''))) {
        await this.putStr(scopedIdKey, legacyId);
      }
    }
    await this.putBool('courseArchivesMigrated', true);
  }

  // ── 低层读写 ──

  private async migrateCredentials(): Promise<void> {
    const loggedIn = await this.getBool('isLogin');
    // 旧版退出后可能仍有明文凭据；只迁移已登录账号的记录。
    let foundLegacyPassword = false;
    for (const key of PASSWORD_KEYS) {
      const old = await this.getPreferenceString(key);
      if (!old) continue;
      foundLegacyPassword = true;
      if (loggedIn && !await CredentialVault.read(key)) await CredentialVault.write(key, old);
      await this.kvStore?.delete(key);
      await this.kvStore?.flush();
    }
    if (!loggedIn && foundLegacyPassword) {
      for (const key of SESSION_TOKEN_KEYS) await this.putStr(key, '');
      for (const key of PASSWORD_KEYS) await this.putStr(key, '');
      await this.putStr('studentId', '');
    }
  }

  private async getStr(key: string, def: string = ''): Promise<string> {
    if (PASSWORD_KEYS.includes(key)) return CredentialVault.read(key);
    return this.getPreferenceString(key, def);
  }

  private async getPreferenceString(key: string, def: string = ''): Promise<string> {
    const raw = await this.kvStore?.get(key, JSON.stringify(def));
    if (raw === undefined) {
      return def;
    }
    if (typeof raw === 'string') {
      try {
        const parsed = JSON.parse(raw);
        return typeof parsed === 'string' ? parsed : def;
      } catch {
        return def;
      }
    }
    return typeof raw === 'string' ? raw : def;
  }

  private async putStr(key: string, value: string): Promise<void> {
    if (PASSWORD_KEYS.includes(key)) {
      // Remove any legacy copy before writing, including when this is a clear.
      await this.kvStore?.delete(key);
      await this.kvStore?.flush();
      await CredentialVault.write(key, value);
      return;
    }
    await this.kvStore?.put(key, JSON.stringify(value));
    await this.kvStore?.flush();
  }

  /** 大课表/档案按 64 KiB 分片，保留旧单值格式作为回退，避免触发 Preferences 单值大小限制。 */
  private async getLargeString(key: string, def: string = ''): Promise<string> {
    const count = await this.getNum(`${key}__chunks`, 0);
    if (count > 0 && count < 10000) {
      let value = '';
      for (let i = 0; i < count; i++) value += await this.getStr(`${key}__chunk_${i}`, '');
      return value || def;
    }
    return this.getStr(key, def);
  }

  private async putLargeString(key: string, value: string): Promise<void> {
    const previous = await this.getNum(`${key}__chunks`, 0);
    if (value.length <= LARGE_VALUE_CHUNK_SIZE) {
      await this.putStr(key, value);
      for (let i = 0; i < previous; i++) await this.kvStore?.delete(`${key}__chunk_${i}`);
      await this.putNum(`${key}__chunks`, 0);
      return;
    }
    await this.putStr(key, '');
    const count = Math.ceil(value.length / LARGE_VALUE_CHUNK_SIZE);
    for (let i = 0; i < count; i++) {
      const start = i * LARGE_VALUE_CHUNK_SIZE;
      await this.putStr(`${key}__chunk_${i}`, value.substring(start, start + LARGE_VALUE_CHUNK_SIZE));
    }
    for (let i = count; i < previous; i++) await this.kvStore?.delete(`${key}__chunk_${i}`);
    await this.putNum(`${key}__chunks`, count);
  }

  // ── 账号资料的分账号存储 + 串行提交 ──
  //
  // 头像/昵称按学号分 key 保存：切号期间旧账号的写入只会落到旧账号自己的数据上，
  // 不会覆盖新账号；当前账号读取时只读自己的 key，旧全局数据只迁移给升级后首个账号。
  // 写入同时串成一条链（commitProfileWrite），执行前校验 sessionEpoch，
  // 切号后尚未执行的旧写入直接丢弃。

  /** 在启动/切号时为旧全局资料确定唯一归属；只复制，不覆盖已有的分账号资料。 */
  private async claimLegacyProfileForAccount(owner: string): Promise<void> {
    const sid = (owner || '').trim();
    if (!sid) return;
    // 和资料写入共享队列，避免迁移在读取空值后覆盖同时保存的新头像或昵称。
    const run = this.profileWriteChain.then(async (): Promise<void> => {
      const keys: string[] = ['avatarUrl', 'userName', 'realName', 'college', 'major', 'classes'];
      for (let i = 0; i < keys.length; i++) {
        const key = keys[i];
        const migratedKey = `profileScopedMigrated_${key}`;
        if (await this.getBool(migratedKey)) continue;
        const scopedKey = `${key}_${sid}`;
        const existing = await this.getStr(scopedKey, '');
        if (!existing) {
          const legacy = await this.getStr(key, '');
          if (legacy) await this.putStr(scopedKey, legacy);
        }
        // 即使当前账号已有新资料，也要完成认领标记，防止其他账号再继承旧数据。
        await this.putBool(migratedKey, true);
      }
    });
    this.profileWriteChain = run.then((): void => {}, (): void => {});
    await run;
  }

  private async getProfileValue(key: string): Promise<string> {
    const epoch = this.sessionEpoch;
    const sid = (await this.getStudentId()).trim();
    if (this.sessionEpoch !== epoch) return '';
    if (!sid) {
      const legacy = await this.getStr(key, '');
      return this.sessionEpoch === epoch ? legacy : '';
    }
    await this.claimLegacyProfileForAccount(sid);
    if (this.sessionEpoch !== epoch) return '';
    const value = await this.getStr(`${key}_${sid}`, '');
    return this.sessionEpoch === epoch ? value : '';
  }

  private async setProfileValue(key: string, value: string): Promise<void> {
    const epoch = this.sessionEpoch;
    const sid = (await this.getStudentId()).trim();
    const scopedKey = sid ? `${key}_${sid}` : key;
    // 固定读取到的账号，排队后再核对会话，不能在切号后重新计算成新账号。
    await this.commitProfileWrite(epoch, () => this.putStr(scopedKey, value));
  }

  private commitProfileWrite(epoch: number, writer: () => Promise<void>): Promise<boolean> {
    const run = this.profileWriteChain.then(async (): Promise<boolean> => {
      if (this.sessionEpoch !== epoch) return false;
      await writer();
      return true;
    });
    this.profileWriteChain = run.then((): void => {}, (): void => {});
    return run;
  }

  /** 仅当会话代次未变时才写入指定账号的头像；返回是否真的写入。 */
  async setAvatarUrlForAccount(epoch: number, sid: string, value: string): Promise<boolean> {
    const account = (sid || '').trim();
    if (!account) return false;
    return this.commitProfileWrite(epoch, () => this.putStr(`avatarUrl_${account}`, value));
  }

  /** 仅当会话代次未变时才写入指定账号的昵称；返回是否真的写入。 */
  async setUserNameForAccount(epoch: number, sid: string, value: string): Promise<boolean> {
    const account = (sid || '').trim();
    if (!account) return false;
    return this.commitProfileWrite(epoch, () => this.putStr(`userName_${account}`, value));
  }

  /**
   * 仅当会话（代次 + 学号）未变时才写入整套应用认证令牌；返回是否写入。
   *
   * 认证恢复请求可能持续数秒，期间用户切号：旧请求返回后不能把旧账号的令牌
   * 写给新账号。写入走同一条串行链，且 setStudentId 会先等待链上的写入完成，
   * 因此“校验通过后开始写”的旧写入一定在新学号落盘之前结束。
   */
  async setAppAuthTokensIfSession(epoch: number, sid: string,
    accessToken: string, refreshToken: string,
    expiresAt: number, refreshExpiresAt: number): Promise<boolean> {
    const account = (sid || '').trim();
    if (!account) return false;
    return this.commitSessionWrite(epoch, account, async (): Promise<void> => {
      await this.putStr('appAuthAccessToken', accessToken);
      await this.putStr('appAuthRefreshToken', refreshToken);
      await this.putNum('appAuthExpiresAt', expiresAt);
      await this.putNum('appAuthRefreshExpiresAt', refreshExpiresAt);
    });
  }

  private commitSessionWrite(epoch: number, sid: string, writer: () => Promise<void>): Promise<boolean> {
    const account = (sid || '').trim();
    if (!account) return Promise.resolve(false);
    const run = this.profileWriteChain.then(async (): Promise<boolean> => {
      if (this.accountChangesPending > 0 || this.sessionEpoch !== epoch) return false;
      if ((await this.getStudentId()).trim() !== account) return false;
      if (this.accountChangesPending > 0 || this.sessionEpoch !== epoch) return false;
      await writer();
      return true;
    });
    this.profileWriteChain = run.then((): void => {}, (): void => {});
    return run;
  }

  private async getBool(key: string, def: boolean = false): Promise<boolean> {
    const raw = await this.kvStore?.get(key, JSON.stringify(def));
    if (raw === undefined) {
      return def;
    }
    if (typeof raw === 'boolean') {
      return raw;
    }
    if (typeof raw === 'string') {
      try {
        const parsed = JSON.parse(raw);
        return typeof parsed === 'boolean' ? parsed : def;
      } catch {
        return def;
      }
    }
    return def;
  }

  private async putBool(key: string, value: boolean): Promise<void> {
    await this.kvStore?.put(key, JSON.stringify(value));
    await this.kvStore?.flush();
  }

  private async getNum(key: string, def: number = 0): Promise<number> {
    const raw = await this.kvStore?.get(key, JSON.stringify(def));
    return raw !== undefined ? JSON.parse(raw as string) : def;
  }

  private async putNum(key: string, value: number): Promise<void> {
    await this.kvStore?.put(key, JSON.stringify(value));
    await this.kvStore?.flush();
  }

  // ── Mock 模拟开关 ──

  async getUseMock(): Promise<boolean> { return this.getBool('useMock', false); }
  async setUseMock(v: boolean): Promise<void> { return this.putBool('useMock', v); }

  /**
   * 账号/学期版本号：切换账号或学期时自增。
   * 异步任务（如启动页预取）用它判断自己的结果是否已经过期，
   * 避免把旧账号/旧学期的数据写进当前缓存。
   */
  private sessionEpoch: number = 0;
  private courseDataEpoch: number = 0;
  // 账号资料写入的串行链：见 commitProfileWrite。
  private profileWriteChain: Promise<void> = Promise.resolve();
  private accountWriteChain: Promise<void> = Promise.resolve();
  // 从发起切号到学号落盘期间，不允许认证恢复把旧账号令牌重新写入。
  private accountChangesPending: number = 0;
  private authIdentityVersion: number = 0;
  private authIdentityAppliedVersion: number = 0;

  /** 最近一次课表缓存的写入标记：异步写入者用它判断自己是否仍是最后一次写入。 */
  private courseCacheMarker: string = '';

  getSessionEpoch(): number { return this.sessionEpoch; }

  getCourseCacheMarker(): string { return this.courseCacheMarker; }

  getCourseDataEpoch(): number { return this.courseDataEpoch; }

  private isCourseDataCurrent(epoch: number): boolean {
    return this.courseDataEpoch === epoch && this.accountChangesPending === 0;
  }

  private bumpSessionEpoch(): void {
    this.sessionEpoch++;
    this.courseDataEpoch++;
  }

  // ── 学期 ──

  async getSemester(): Promise<string> { return this.getStr('semester'); }
  async setSemester(v: string): Promise<void> {
    this.courseDataEpoch++;
    return this.putStr('semester', v);
  }
  async getSelectSemester(): Promise<string> { return this.getStr('selectSemester'); }
  async setSelectSemester(v: string): Promise<void> { return this.putStr('selectSemester', v); }

  // ── 日期与周次 ──

  async getDate(): Promise<string> { return this.getStr('date'); }
  async setDate(v: string): Promise<void> { return this.putStr('date', v); }
  async getWeek(): Promise<number> { return this.getNum('week'); }
  async setWeek(v: number): Promise<void> { return this.putNum('week', v); }
  async getWeekday(): Promise<number> { return this.getNum('weekday'); }
  async setWeekday(v: number): Promise<void> { return this.putNum('weekday', v); }
  async getTermStartDate(): Promise<string> { return this.getStr('termStartDate'); }
  async setTermStartDate(v: string): Promise<void> { return this.putStr('termStartDate', v); }

  static isTermStartForSemester(value: string, semester: string): boolean {
    const date = /^(\d{4})-(\d{2})-(\d{2})$/.exec(value);
    const term = /^(\d{4})-(\d{4})-([12])$/.exec(semester);
    if (!date || !term) return false;
    const year = Number(date[1]);
    const month = Number(date[2]);
    const day = Number(date[3]);
    const parsed = new Date(year, month - 1, day);
    if (parsed.getFullYear() !== year || parsed.getMonth() !== month - 1 || parsed.getDate() !== day) return false;
    return term[3] === '1' ? date[1] === term[1] && month >= 7 : date[1] === term[2] && month <= 6;
  }

  async getAccountTermStartDate(studentId: string, semester: string): Promise<string> {
    if (!studentId || !semester) return '';
    const key = 'termStartDate_' + encodeURIComponent(studentId);
    const exact = await this.getStr(key + '_' + semester, '');
    if (AppStorage.isTermStartForSemester(exact, semester)) return exact;
    // 旧缓存只有学号，日期能确认属于所查学期时才读取。
    const legacy = await this.getStr(key, '');
    return AppStorage.isTermStartForSemester(legacy, semester) ? legacy : '';
  }

  async setAccountTermStartDate(studentId: string, semester: string, value: string): Promise<void> {
    if (!studentId || !AppStorage.isTermStartForSemester(value, semester)) return;
    await this.putStr('termStartDate_' + encodeURIComponent(studentId) + '_' + semester, value);
  }

  // ── 登录与 Token ──

  async getIsLogin(): Promise<boolean> { return this.getBool('isLogin'); }
  async setIsLogin(v: boolean): Promise<void> {
    const previous = await this.getIsLogin();
    if (previous && !v) this.bumpSessionEpoch();
    await this.putBool('isLogin', v);
    if (previous !== v) this.onElectricityRoomsChanged?.();
  }
  async clearSavedSession(expectedEpoch: number = this.sessionEpoch, expectedStudentId: string = '',
    clearExtraCredentials?: () => Promise<void>): Promise<boolean> {
    if (!this.isSessionCurrent(expectedEpoch)) return false;
    if (expectedStudentId) {
      const sid = await this.getStudentId();
      if (sid.trim() !== expectedStudentId || await this.getIsGraduate() || !this.isSessionCurrent(expectedEpoch)) {
        return false;
      }
    }
    this.accountChangesPending++;
    this.bumpSessionEpoch();
    const clear = async (): Promise<void> => {
      await this.profileWriteChain;
      // Keep the account available for retry if secure storage cannot delete a secret.
      for (const key of SESSION_TOKEN_KEYS) await this.putStr(key, '');
      await clearExtraCredentials?.();
      for (const key of PASSWORD_KEYS) await this.putStr(key, '');
      await this.putBool('isLogin', false);
      await this.putStr('studentId', '');
      await this.putStr('login_msg', '');
      await this.putNum('token_update_time', 0);
      await this.putNum('token_last_use_time', 0);
      await this.putNum('appAuthExpiresAt', 0);
      await this.putNum('appAuthRefreshExpiresAt', 0);
      // 饮水机使用独立账户（慧生活798），退出时一并清掉它的令牌。
      await this.putStr('waterDispenserToken', '');
      await this.resetCourseCache();
    };
    const run = this.accountWriteChain.then(clear, clear);
    this.accountWriteChain = run.then((): void => {}, (): void => {});
    try {
      await run;
      return true;
    } finally {
      this.accountChangesPending--;
      this.onElectricityRoomsChanged?.();
    }
  }

  async getToken(): Promise<string> { return this.getStr('token'); }
  async setToken(v: string): Promise<void> { return this.putStr('token', v); }
  async getStudentId(): Promise<string> {
    const value = await this.getStr('studentId');
    this.cachedStudentId = value.trim();
    return value;
  }

  /** 同步读取最近一次落盘的学号，用于卡片点击时固定发起账号。 */
  getCachedStudentId(): string {
    return this.cachedStudentId;
  }
  async setStudentId(v: string): Promise<void> {
    this.accountChangesPending++;
    this.bumpSessionEpoch();
    let changed = false;
    const changeAccount = async (): Promise<void> => {
      // 等正在提交的资料/令牌写入完成：它们属于旧账号，必须在新学号落盘前写完，
      // 否则旧请求的结果可能被写到新账号下。
      await this.profileWriteChain;
      const previousSid = (await this.getStudentId()).trim();
      const identityVersion = this.authIdentityVersion;
      // 资料刷新会重复保存相同学号；只有身份确实改变时才清除令牌。
      if (previousSid !== (v || '').trim() || identityVersion !== this.authIdentityAppliedVersion) {
        await this.putStr('token', '');
        await this.putStr('password', '');
        await this.putStr('physicalExperimentPassword', '');
        await this.putStr('appAuthAccessToken', '');
        await this.putStr('appAuthRefreshToken', '');
        await this.putStr('waterDispenserToken', '');
      }
      // 先由旧账号认领旧全局资料；不能等切号后才由新账号第一次读取触发迁移。
      await this.claimLegacyProfileForAccount(await this.getStudentId());
      await this.putStr('studentId', v);
      this.cachedStudentId = (v || '').trim();
      // 登录后立即认领旧档案。
      await this.claimLegacyArchives();
      await this.claimLegacyProfileForAccount(v);
      this.authIdentityAppliedVersion = identityVersion;
      changed = previousSid !== v.trim();
    };
    const run = this.accountWriteChain.then(changeAccount, changeAccount);
    this.accountWriteChain = run.then((): void => {}, (): void => {});
    try {
      await run;
    } finally {
      this.accountChangesPending--;
      if (changed) this.onElectricityRoomsChanged?.();
    }
  }
  async getPassword(): Promise<string> { return this.getStr('password'); }
  async setPassword(v: string): Promise<void> { return this.putStr('password', v); }
  async getPhysicalExperimentPassword(): Promise<string> { return this.getStr('physicalExperimentPassword'); }
  async setPhysicalExperimentPassword(v: string): Promise<void> { return this.putStr('physicalExperimentPassword', v); }
  async getMessage(): Promise<string> { return this.getStr('login_msg'); }
  async setMessage(v: string): Promise<void> { return this.putStr('login_msg', v); }
  async getIsGraduate(): Promise<boolean> { return this.getBool('isGraduate'); }
  async setIsGraduate(v: boolean): Promise<void> {
    // 身份变化也属于“账号状态切换”：先让正在提交的令牌/资料写入完成，
    // 再清掉旧身份令牌，避免切换期间旧令牌仍可被使用。
    // 注意不要排到 accountWriteChain 上，否则会与正在等待的切号互相等待。
    this.accountChangesPending++;
    this.bumpSessionEpoch();
    try {
      await this.profileWriteChain;
      const previous = await this.getIsGraduate();
      if (previous !== v) {
        this.authIdentityVersion++;
        await this.putStr('token', '');
        await this.putStr('password', '');
        await this.putStr('physicalExperimentPassword', '');
        await this.putStr('appAuthAccessToken', '');
        await this.putStr('appAuthRefreshToken', '');
      }
      await this.putBool('isGraduate', v);
      this.authIdentityAppliedVersion = this.authIdentityVersion;
    } finally {
      this.accountChangesPending--;
    }
  }
  async getTokenUpdateTime(): Promise<number> { return this.getNum('token_update_time'); }
  async setTokenUpdateTime(v: number): Promise<void> { return this.putNum('token_update_time', v); }
  async getTokenLastUseTime(): Promise<number> { return this.getNum('token_last_use_time'); }
  async setTokenLastUseTime(v: number): Promise<void> { return this.putNum('token_last_use_time', v); }

  // ── 用户信息 ──

  async getRealName(): Promise<string> { return this.getProfileValue('realName'); }
  async setRealName(v: string): Promise<void> { await this.setProfileValue('realName', v); }
  async getUserName(): Promise<string> { return this.getProfileValue('userName'); }
  async setUserName(v: string): Promise<void> { await this.setProfileValue('userName', v); }
  async getCollege(): Promise<string> { return this.getProfileValue('college'); }
  async setCollege(v: string): Promise<void> { await this.setProfileValue('college', v); }
  async getMajor(): Promise<string> { return this.getProfileValue('major'); }
  async setMajor(v: string): Promise<void> { await this.setProfileValue('major', v); }
  async getAvatarUrl(): Promise<string> { return this.getProfileValue('avatarUrl'); }
  async setAvatarUrl(v: string): Promise<void> { await this.setProfileValue('avatarUrl', v); }
  async getClasses(): Promise<string> { return this.getProfileValue('classes'); }
  async setClasses(v: string): Promise<void> { await this.setProfileValue('classes', v); }

  // ── App Auth ──

  // ── 饮水机（慧生活798）独立会话：不能复用 WUST AppAuth 槽位 ──
  async getWaterDispenserToken(): Promise<string> { return this.getStr('waterDispenserToken'); }
  async setWaterDispenserToken(v: string): Promise<void> { return this.putStr('waterDispenserToken', v); }

  async getAppAuthAccessToken(): Promise<string> { return this.getStr('appAuthAccessToken'); }

  /**
   * 读取应用认证令牌，同时确认会话（代次 + 学号）未变。
   * 读取期间切号会返回空串，调用方不能拿新账号的令牌发送旧账号的数据。
   */
  async getAppAuthAccessTokenForSession(epoch: number, sid: string): Promise<string> {
    const account = (sid || '').trim();
    if (!account) return '';
    if (this.sessionEpoch !== epoch || this.accountChangesPending > 0) return '';
    if ((await this.getStudentId()).trim() !== account) return '';
    const token = await this.getStr('appAuthAccessToken');
    if (this.sessionEpoch !== epoch || this.accountChangesPending > 0) return '';
    return token;
  }
  async setAppAuthAccessToken(v: string): Promise<void> { return this.putStr('appAuthAccessToken', v); }
  async getAppAuthRefreshToken(): Promise<string> { return this.getStr('appAuthRefreshToken'); }
  async setAppAuthRefreshToken(v: string): Promise<void> { return this.putStr('appAuthRefreshToken', v); }
  async getAppAuthExpiresAt(): Promise<number> { return this.getNum('appAuthExpiresAt'); }
  async setAppAuthExpiresAt(v: number): Promise<void> { return this.putNum('appAuthExpiresAt', v); }
  async getAppAuthRefreshExpiresAt(): Promise<number> { return this.getNum('appAuthRefreshExpiresAt'); }
  async setAppAuthRefreshExpiresAt(v: number): Promise<void> { return this.putNum('appAuthRefreshExpiresAt',
    v); }

  async hasUsableAppAuthToken(): Promise<boolean> {
    const token = await this.getAppAuthAccessToken();
    const expiresAt = await this.getAppAuthExpiresAt();
    if (!token || token.trim().length === 0) return false;
    return expiresAt > Date.now() + 60_000;
  }

  async getScheduleSettings(): Promise<ScheduleSettings> {
    const raw = await this.getStr('scheduleSettings', '');
    if (raw) {
      return JSON.parse(raw) as ScheduleSettings;
    }
    return DEFAULT_SETTINGS;
  }

  async setScheduleSettings(settings: ScheduleSettings): Promise<void> {
    await this.putStr('scheduleSettings', JSON.stringify(settings));
  }

  // ── 课表与日程设置 ──

  async getCourseAsHome(): Promise<boolean> { return this.getBool('courseAsHome', true); }
  async setCourseAsHome(value: boolean): Promise<void> { return this.putBool('courseAsHome', value); }
  async getSundayFirst(): Promise<boolean> { return this.getBool('sundayFirst'); }
  async setSundayFirst(value: boolean): Promise<void> { return this.putBool('sundayFirst', value); }
  async getAllWeeksImported(): Promise<boolean> { return this.getBool('allWeeksImported'); }
  async setAllWeeksImported(value: boolean): Promise<void> { return this.putBool('allWeeksImported', value); }
  async getImportedEventIds(): Promise<number[]> {
    const raw = await this.getStr('importedEventIds', '');
    if (!raw) {
      return [];
    }
    try {
      const parsed = JSON.parse(raw) as number[];
      return Array.isArray(parsed) ? parsed : [];
    } catch {
      return [];
    }
  }
  async setImportedEventIds(value: number[]): Promise<void> {
    return this.putStr('importedEventIds', JSON.stringify(value));
  }

  /** 课表档案按账号隔离：同一台设备上不同学号互不可见。 */
  private async archiveKey(base: string): Promise<string> {
    const sid = await this.getStudentId();
    return sid ? `${base}_${sid}` : base;
  }

  private parseArchives(raw: string): CourseArchive[] {
    if (!raw) return [];
    try {
      const parsed = JSON.parse(raw) as CourseArchive[];
      return Array.isArray(parsed) ? parsed : [];
    } catch {
      return [];
    }
  }

  async getCourseArchives(): Promise<CourseArchive[]> {
    const sid = await this.getStudentId();
    if (!sid) {
      // 还没登录：不认领旧档案，避免升级后第一个点开档案页的账号被动接收。
      return this.parseArchives(await this.getLargeString('courseArchives', ''));
    }
    const key = await this.archiveKey('courseArchives');
    let raw = await this.getLargeString(key, '');
    if (!raw) {
      // 旧版本只有全局档案：只允许升级后首次启动的那个账号认领一次，
      // 之后其它账号不再继承，避免 A 的档案出现在 B 的列表里。
      const migrated = await this.getBool('courseArchivesMigrated', false);
      if (!migrated) {
        const legacy = await this.getLargeString('courseArchives', '');
        if (legacy) {
          await this.putLargeString(key, legacy);
          raw = legacy;
        }
        const legacyId = await this.getStr('currentArchiveId', '');
        if (legacyId) {
          await this.putStr(await this.archiveKey('currentArchiveId'), legacyId);
        }
        await this.putBool('courseArchivesMigrated', true);
      }
    }
    return this.parseArchives(raw);
  }

  async setCourseArchives(value: CourseArchive[], expectedEpoch: number = this.sessionEpoch): Promise<void> {
    const key = await this.archiveKey('courseArchives');
    if (this.sessionEpoch !== expectedEpoch) return;
    await this.putLargeString(key, JSON.stringify(value));
  }

  async getCurrentArchiveId(): Promise<string> {
    return this.getStr(await this.archiveKey('currentArchiveId'), 'mine');
  }

  /** 只更新仍然存在的档案，避免刷新共享课表时把刚删除的档案重新写回来。 */
  async updateCourseArchiveIfPresent(archive: CourseArchive, expectedEpoch: number = this.sessionEpoch): Promise<boolean> {
    return this.enqueueCourseWrite(async (): Promise<boolean> => {
      if (this.sessionEpoch !== expectedEpoch || this.accountChangesPending > 0) return false;
      const key = await this.archiveKey('courseArchives');
      if (this.sessionEpoch !== expectedEpoch) return false;
      const archives = await this.getCourseArchives();
      const index = archives.findIndex((item: CourseArchive) => item.id === archive.id);
      if (index < 0) return false;
      archives[index] = archive;
      await this.putLargeString(key, JSON.stringify(archives));
      return this.sessionEpoch === expectedEpoch;
    });
  }

  static archiveTermStartForSemester(semester: string): string {
    const parts = semester.split('-');
    if (parts.length < 3) return '';
    const year = Number(parts[0]);
    const term = parts[2].trim();
    if (!year || (term !== '1' && term !== '2')) return '';
    const start = term === '1' ? new Date(year, 8, 1) : new Date(year + 1, 1, 15);
    while (start.getDay() !== 1) start.setDate(start.getDate() + 1);
    const mm = (start.getMonth() + 1).toString().padStart(2, '0');
    const dd = start.getDate().toString().padStart(2, '0');
    return `${start.getFullYear()}-${mm}-${dd}`;
  }

  async getSharedArchiveTermStartDate(archiveId: string): Promise<string> {
    const epoch = this.sessionEpoch;
    const archive = (await this.getCourseArchives()).find(item => item.id === archiveId && !item.isMine);
    if (epoch !== this.sessionEpoch || !archive) return '';
    return archive.termStartDate || AppStorage.archiveTermStartForSemester(archive.semester);
  }

  async setCurrentArchiveId(value: string): Promise<void> {
    return this.putStr(await this.archiveKey('currentArchiveId'), value);
  }

  private async getStoredCourses(key: string): Promise<CourseData[]> {
    const raw = await this.getLargeString(key, '');
    if (!raw) {
      return [];
    }
    try {
      const parsed = JSON.parse(raw) as CourseData[];
      return Array.isArray(parsed) ? parsed : [];
    } catch {
      return [];
    }
  }

  /** 实验课缓存按档案分开存，避免别人的实验课混进自己的课表。 */
  private async physicalExperimentKey(archiveId: string): Promise<string> {
    return this.archiveKey(archiveId && archiveId !== 'mine'
      ? `physicalExperimentCourses_${archiveId}` : 'physicalExperimentCourses');
  }

  private isPhysicalExperimentCourse(course: CourseData): boolean {
    return course.isPhysicalExperiment === true || course.courseName.indexOf('物理实验') >= 0 ||
      /^实验\d+-\d+/.test(course.courseName);
  }

  private normalizePhysicalExperiment(course: CourseData): CourseData {
    return {
      courseName: course.courseName,
      teacher: course.teacher,
      location: course.location,
      dayOfWeek: course.dayOfWeek,
      startPeriod: course.startPeriod,
      endPeriod: course.endPeriod,
      weekRanges: course.weekRanges,
      color: course.color,
      isPhysicalExperiment: true,
      isCustom: course.isCustom,
      classNo: course.classNo,
      physicalDate: course.physicalDate
    };
  }

  private isSamePhysicalExperiment(left: CourseData, right: CourseData): boolean {
    if (left.courseName !== right.courseName) return false;
    if (left.physicalDate && right.physicalDate) return left.physicalDate === right.physicalDate;
    return left.dayOfWeek === right.dayOfWeek && left.startPeriod === right.startPeriod &&
      left.endPeriod === right.endPeriod && left.weekRanges === right.weekRanges && left.location === right.location;
  }

  private mergePhysicalExperiments(courses: CourseData[], experiments: CourseData[]): CourseData[] {
    const merged: CourseData[] = [];
    for (let i = 0; i < courses.length; i++) {
      merged.push(this.isPhysicalExperimentCourse(courses[i]) ?
        this.normalizePhysicalExperiment(courses[i]) : courses[i]);
    }
    for (let i = 0; i < experiments.length; i++) {
      const experiment = this.normalizePhysicalExperiment(experiments[i]);
      let duplicate = false;
      for (let j = 0; j < merged.length; j++) {
        if (this.isPhysicalExperimentCourse(merged[j]) && this.isSamePhysicalExperiment(merged[j], experiment)) {
          duplicate = true;
          break;
        }
      }
      if (!duplicate) merged.push(experiment);
    }
    return merged;
  }

  /**
   * 物理实验使用独立缓存，避免普通课表刷新或切换存档时将它们覆盖。
   * 首次读取时会自动迁移旧版本中混存在 currentCourses 里的实验课。
   *
   * 读取可能触发迁移写入，因此必须和移除操作共用同一个写入队列：
   * 否则「移除实验课」清空缓存后，并发读取会把旧课表里的实验课迁移回来。
   */
  async getPhysicalExperimentCourses(): Promise<CourseData[]> {
    return this.enqueueCourseWrite(async () => {
      const archiveId = await this.getCurrentArchiveId();
      return this.readPhysicalExperimentCoursesUnlocked(archiveId);
    });
  }

  /**
   * 已持有写入队列时使用的读取实现。
   * 队列内部不能再调用会再次入队的公开方法，否则会等待自身造成死锁。
   */
  private async readPhysicalExperimentCoursesUnlocked(archiveId: string = 'mine'): Promise<CourseData[]> {
    const epoch = this.sessionEpoch;
    if (this.accountChangesPending > 0) return [];
    const key = await this.physicalExperimentKey(archiveId);
    let saved = await this.getStoredCourses(key);
    if (this.sessionEpoch !== epoch || this.accountChangesPending > 0) return [];
    // 别人的档案只读自己的缓存，绝不吸收「我的课表」数据。
    if (archiveId !== 'mine') {
      return saved;
    }
    // 旧版数据（全局 key）只迁移给它的归属账号：旧数据尚未迁移时切换账号，
    // 新账号不能认领旧账号的实验课。
    const sid = (await this.getStudentId()).trim();
    const owner = await this.getStr('physicalExperimentMigratedOwner', '');
    if (owner && owner !== sid) {
      return saved;
    }
    const migrated = await this.getStr('physicalExperimentMigrated', '');
    if (migrated) {
      return saved;
    }
    if (this.sessionEpoch !== epoch || this.accountChangesPending > 0) return [];
    if (!owner) {
      await this.putStr('physicalExperimentMigratedOwner', sid);
    }
    if (saved.length === 0 && key !== 'physicalExperimentCourses') {
      const plainLegacy = await this.getStoredCourses('physicalExperimentCourses');
      if (plainLegacy.length > 0) {
        saved = plainLegacy;
      }
    }
    // 不再从 currentCourses 提取实验课：切换档案时 currentCourses 可能是别人的课表，
    // 升级后第一次读取时会把别人的实验课迁进「我的课表」。
    const merged = saved;
    if (this.sessionEpoch !== epoch || this.accountChangesPending > 0) return [];
    if (merged.length > 0) {
      await this.putLargeString(key, JSON.stringify(merged));
    }
    if (key !== 'physicalExperimentCourses') {
      await this.putLargeString('physicalExperimentCourses', '[]');
    }
    await this.putStr('physicalExperimentMigrated', '1');
    return merged;
  }

  /**
   * 应用启动时调用：把旧版只存在当前课表里的实验课迁到档案缓存。
   * 必须在课表网络刷新之前调用，否则刷新会用没有实验课的数据覆盖 currentCourses。
   */
  async migrateLegacyExperimentsIfNeeded(): Promise<void> {
    return this.enqueueCourseWrite(async (): Promise<void> => {
      const archiveId = await this.getCurrentArchiveId();
      if (archiveId !== 'mine') return;
      const sid = (await this.getStudentId()).trim();
      const owner = await this.getStr('physicalExperimentMigratedOwner', '');
      if (owner && owner !== sid) return;
      const migrated = await this.getStr('physicalExperimentMigrated', '');
      if (migrated) return;
      if (!owner) await this.putStr('physicalExperimentMigratedOwner', sid);
      const key = await this.physicalExperimentKey('mine');
      let saved = await this.getStoredCourses(key);
      if (saved.length === 0 && key !== 'physicalExperimentCourses') {
        const plainLegacy = await this.getStoredCourses('physicalExperimentCourses');
        if (plainLegacy.length > 0) saved = plainLegacy;
      }
      const current = await this.getStoredCourses('currentCourses');
      const legacy: CourseData[] = [];
      for (let i = 0; i < current.length; i++) {
        if (this.isPhysicalExperimentCourse(current[i])) legacy.push(current[i]);
      }
      const merged = this.mergePhysicalExperiments(saved, legacy);
      if (merged.length > 0) {
        await this.putLargeString(key, JSON.stringify(merged));
      }
      if (key !== 'physicalExperimentCourses') {
        await this.putLargeString('physicalExperimentCourses', '[]');
      }
      await this.putStr('physicalExperimentMigrated', '1');
    });
  }

  async setPhysicalExperimentCourses(value: CourseData[]): Promise<void> {
    const epoch = this.courseDataEpoch;
    return this.enqueueCourseWrite(async () => {
      if (!this.isCourseDataCurrent(epoch)) return;
      const archiveId = await this.getCurrentArchiveId();
      await this.writePhysicalExperimentCoursesUnlocked(value, archiveId, epoch);
    });
  }

  private async writePhysicalExperimentCoursesUnlocked(value: CourseData[],
    archiveId: string, expectedEpoch: number): Promise<void> {
    if (!this.isCourseDataCurrent(expectedEpoch)) return;
    const key = await this.physicalExperimentKey(archiveId);
    if (!this.isCourseDataCurrent(expectedEpoch)) return;
    const experiments: CourseData[] = [];
    for (let i = 0; i < value.length; i++) {
      if (this.isPhysicalExperimentCourse(value[i])) experiments.push(this.normalizePhysicalExperiment(value[i]));
    }
    await this.putLargeString(key, JSON.stringify(experiments));
  }

  /**
   * 切换账号时使用：只清空共享的普通课表缓存。
   * 实验课缓存按学号+档案分开存，是原账号自己的数据，切回来后还要用，
   * 不能在这里清掉（否则切号后原账号的实验课会消失）。
   */
  async resetCourseCache(): Promise<void> {
    return this.enqueueCourseWrite(async () => {
      this.courseCacheMarker = `reset_${Date.now()}`;
      await this.putLargeString('currentCourses', '[]');
    });
  }

  /**
   * 条件清空：只有缓存仍然是 marker 那次写入时才清空。
   * 判断和清空必须在同一个写入队列任务里完成，否则旧任务的清空会排在
   * 新课表写入之后执行，把新学期的课表清掉。
   */
  async resetCourseCacheIfMarker(marker: string): Promise<boolean> {
    return this.enqueueCourseWrite(async () => {
      if (this.courseCacheMarker !== marker) {
        return false;
      }
      this.courseCacheMarker = `reset_${Date.now()}`;
      // 只回滚共享课表；按账号隔离的实验课缓存属于各自账号，不能一起清。
      await this.putLargeString('currentCourses', '[]');
      return true;
    });
  }

  /**
   * 读取课表。迁移/回写实验课的步骤同样在写入队列里执行，
   * 避免和「移除实验课」交错把已移除的课程又写回来。
   */
  async getCurrentCourses(): Promise<CourseData[]> {
    return this.enqueueCourseWrite(async () => {
      const archiveId = await this.getCurrentArchiveId();
      return this.readCurrentCoursesUnlocked(archiveId);
    });
  }

  // ── 手动添加/编辑的课程（按账号 + 学期隔离） ──

  private async customCoursesKey(studentId: string, semester: string): Promise<string> {
    return `customCourses_${encodeURIComponent(studentId)}_${encodeURIComponent(semester)}`;
  }

  /** 把任意周次写法（"1-16" / "1,3,5" / "1-16单"）归一化，避免仅写法不同被当成不同课程。 */
  private static normalizeWeekRanges(weekRanges: string): string {
    let text = (weekRanges || '').split(' ').join('').split('周').join('').split('第').join('');
    if (text.length === 0) return '';
    const weeks: number[] = [];
    const parts: string[] = text.split(',');
    for (let i = 0; i < parts.length; i++) {
      const part = parts[i];
      if (part.length === 0) continue;
      const dash = part.indexOf('-');
      if (dash > 0) {
        const start = parseInt(part.substring(0, dash));
        const end = parseInt(part.substring(dash + 1));
        if (isNaN(start) || isNaN(end) || start > end) continue;
        for (let week = Math.max(1, start); week <= Math.min(25, end); week++) {
          if (part.indexOf('单') >= 0 && week % 2 === 0) continue;
          if (part.indexOf('双') >= 0 && week % 2 === 1) continue;
          if (weeks.indexOf(week) < 0) weeks.push(week);
        }
      } else {
        const week = parseInt(part);
        if (!isNaN(week) && week >= 1 && week <= 25 && weeks.indexOf(week) < 0) weeks.push(week);
      }
    }
    weeks.sort((left: number, right: number) => left - right);
    const ranges: string[] = [];
    let rangeStart = 0;
    let rangeEnd = 0;
    let open = false;
    for (let k = 0; k < weeks.length; k++) {
      const week = weeks[k];
      if (open && week === rangeEnd + 1) {
        rangeEnd = week;
        continue;
      }
      if (open) ranges.push(rangeStart === rangeEnd ? `${rangeStart}` : `${rangeStart}-${rangeEnd}`);
      rangeStart = week;
      rangeEnd = week;
      open = true;
    }
    if (open) ranges.push(rangeStart === rangeEnd ? `${rangeStart}` : `${rangeStart}-${rangeEnd}`);
    return ranges.join(',');
  }

  /** 课程身份键：忽略颜色与 isCustom，周次按归一化结果比较。 */
  private static courseKey(course: CourseData): string {
    return [course.courseName.trim(), (course.teacher || '').trim(), (course.location || '').trim(),
      (course.classNo || '').trim(), `${course.dayOfWeek}`, `${course.startPeriod}`, `${course.endPeriod}`,
      AppStorage.normalizeWeekRanges(course.weekRanges || '')].join('|');
  }

  private static courseOrigin(course: CourseData): string {
    return course.originKey && course.originKey.length > 0 ? course.originKey : AppStorage.courseKey(course);
  }

  /** 是否是“同一门课”：来源相同或内容相同（编辑教务课程后原课与副本都能命中）。 */
  private isSameCourseForEdit(left: CourseData, right: CourseData): boolean {
    return AppStorage.courseOrigin(left) === AppStorage.courseOrigin(right) ||
      AppStorage.courseKey(left) === AppStorage.courseKey(right);
  }

  /** 读取当前账号、当前学期手动添加/编辑的课程。 */
  async getCustomCourses(): Promise<CourseData[]> {
    const sid = (await this.getStudentId()).trim();
    const semester = (await this.getSemester()).trim();
    if (!sid || !semester) return [];
    return this.getStoredCourses(await this.customCoursesKey(sid, semester));
  }

  /**
   * 手动添加（original=null）或编辑课程：同步更新按学期的自定义课程与当前课表。
   * 只允许在“我的课表”中操作；切号/切学期后返回 false。
   */
  async saveCustomCourse(course: CourseData, original: CourseData | null = null): Promise<boolean> {
    const sessionEpoch = this.sessionEpoch;
    const dataEpoch = this.courseDataEpoch;
    return this.enqueueCourseWrite(async (): Promise<boolean> => {
      if (!this.isSessionCurrent(sessionEpoch) || !this.isCourseDataCurrent(dataEpoch)) return false;
      if (await this.getCurrentArchiveId() !== 'mine' || !this.isCourseDataCurrent(dataEpoch)) return false;
      const sid = (await this.getStudentId()).trim();
      const semester = (await this.getSemester()).trim();
      if (!sid || !semester || !this.isCourseDataCurrent(dataEpoch)) return false;
      const customKey = await this.customCoursesKey(sid, semester);
      const custom = await this.getStoredCourses(customKey);
      const nextCustom: CourseData[] = [];
      let customReplaced = false;
      for (let i = 0; i < custom.length; i++) {
        if (original && !customReplaced && this.isSameCourseForEdit(custom[i], original)) {
          nextCustom.push(course);
          customReplaced = true;
        } else {
          nextCustom.push(custom[i]);
        }
      }
      if (!customReplaced) nextCustom.push(course);
      const current = await this.readCurrentCoursesUnlocked('mine');
      const nextCurrent: CourseData[] = [];
      let replaced = false;
      for (let i = 0; i < current.length; i++) {
        if (original && !replaced && this.isSameCourseForEdit(current[i], original)) {
          nextCurrent.push(course);
          replaced = true;
        } else {
          nextCurrent.push(current[i]);
        }
      }
      if (original && !replaced) return false;
      if (!original) nextCurrent.push(course);
      if (!this.isCourseDataCurrent(dataEpoch)) return false;
      if (original && this.isPhysicalExperimentCourse(original)) {
        const experiments = await this.readPhysicalExperimentCoursesUnlocked('mine');
        const updated = experiments.filter((item: CourseData) => !this.isSamePhysicalExperiment(item, original));
        updated.push(this.normalizePhysicalExperiment(course));
        if (!this.isCourseDataCurrent(dataEpoch)) return false;
        await this.writePhysicalExperimentCoursesUnlocked(updated, 'mine', dataEpoch);
        if (!this.isCourseDataCurrent(dataEpoch)) return false;
      }
      await this.putLargeString(customKey, JSON.stringify(nextCustom));
      if (!this.isCourseDataCurrent(dataEpoch)) return false;
      this.courseCacheMarker = `manual_${Date.now()}`;
      await this.putLargeString('currentCourses', JSON.stringify(nextCurrent));
      return this.isCourseDataCurrent(dataEpoch);
    });
  }

  /**
   * 删除当前课表中的课程。
   *
   * 编辑过的教务课会同时存在「教务原课」与「自定义副本」两条记录，删除时必须一次清掉所有
   * 匹配记录（否则界面提示已删除、色块仍在），并且无论目标是否 isCustom 都要清理自定义缓存，
   * 否则下一次刷新会把删掉的课合并回来。
   */
  async deleteCourseFromCurrent(course: CourseData): Promise<boolean> {
    const sessionEpoch = this.sessionEpoch;
    const dataEpoch = this.courseDataEpoch;
    return this.enqueueCourseWrite(async (): Promise<boolean> => {
      if (!this.isSessionCurrent(sessionEpoch) || !this.isCourseDataCurrent(dataEpoch)) return false;
      if (await this.getCurrentArchiveId() !== 'mine' || !this.isCourseDataCurrent(dataEpoch)) return false;
      const current = await this.readCurrentCoursesUnlocked('mine');
      const next: CourseData[] = [];
      const removedExperiments: CourseData[] = [];
      let removed = false;
      for (let i = 0; i < current.length; i++) {
        if (this.isSameCourseForEdit(current[i], course)) {
          removed = true;
          if (this.isPhysicalExperimentCourse(current[i])) removedExperiments.push(current[i]);
          continue;
        }
        next.push(current[i]);
      }
      if (!removed) return false;
      if (removedExperiments.length > 0) {
        const experiments = await this.readPhysicalExperimentCoursesUnlocked('mine');
        const kept: CourseData[] = [];
        for (let i = 0; i < experiments.length; i++) {
          let dropped = false;
          for (let j = 0; j < removedExperiments.length; j++) {
            if (this.isSamePhysicalExperiment(experiments[i], removedExperiments[j])) {
              dropped = true;
              break;
            }
          }
          if (!dropped) kept.push(experiments[i]);
        }
        if (!this.isCourseDataCurrent(dataEpoch)) return false;
        await this.writePhysicalExperimentCoursesUnlocked(kept, 'mine', dataEpoch);
        if (!this.isCourseDataCurrent(dataEpoch)) return false;
      }
      const sid = (await this.getStudentId()).trim();
      const semester = (await this.getSemester()).trim();
      if (sid && semester) {
        const customKey = await this.customCoursesKey(sid, semester);
        const custom = await this.getStoredCourses(customKey);
        const nextCustom: CourseData[] = [];
        let customChanged = false;
        for (let i = 0; i < custom.length; i++) {
          if (this.isSameCourseForEdit(custom[i], course)) {
            customChanged = true;
            continue;
          }
          nextCustom.push(custom[i]);
        }
        if (customChanged) {
          await this.putLargeString(customKey, JSON.stringify(nextCustom));
          if (!this.isCourseDataCurrent(dataEpoch)) return false;
        }
      }
      if (!this.isCourseDataCurrent(dataEpoch)) return false;
      this.courseCacheMarker = `manual_remove_${Date.now()}`;
      await this.putLargeString('currentCourses', JSON.stringify(next));
      return this.isCourseDataCurrent(dataEpoch);
    });
  }

  async getWidgetSchedule(formId: string = '', ownOnly: boolean = false): Promise<WidgetSchedule> {
    const epoch = this.courseDataEpoch;
    const empty: WidgetSchedule = {
      status: 'switching', account: '', archiveId: '', archives: [], courses: [], termStart: '', semester: ''
    };
    if (!this.isCourseDataCurrent(epoch)) return empty;
    return this.enqueueCourseWrite(async () => {
      if (!this.isCourseDataCurrent(epoch)) return empty;
      const studentId = (await this.getStudentId()).trim();
      if (!this.isCourseDataCurrent(epoch)) return empty;
      if (!studentId) {
        empty.status = 'signed-out';
        return empty;
      }
      const key = await this.archiveKey('widgetScheduleArchive_' + formId);
      const current = await this.getCurrentArchiveId();
      const archives = await this.getCourseArchives();
      const saved = formId ? await this.getStr(key, '') : '';
      let archiveId = ownOnly ? 'mine' : saved || current;
      let selected = archives.find(item => item.id === archiveId);
      if (archiveId !== 'mine' && !selected) {
        archiveId = 'mine';
        selected = archives.find(item => item.id === 'mine');
      }
      let courses: CourseData[] = [];
      if (archiveId === current) {
        courses = await this.readCurrentCoursesUnlocked(current);
      } else {
        const experiments = await this.readPhysicalExperimentCoursesUnlocked(archiveId);
        courses = this.mergePhysicalExperiments(selected?.courses ?? [], experiments);
      }
      const currentSemester = archiveId === 'mine' ? await this.getSemester() : '';
      const liveOwn = archiveId === 'mine' && current === 'mine';
      const semester = liveOwn ? currentSemester
        : (selected?.semester || currentSemester);
      const ownStart = archiveId === 'mine' ? await this.getAccountTermStartDate(studentId, semester) : '';
      const archiveStart = selected?.semester === semester ? selected?.termStartDate || '' : '';
      const matchingArchiveStart = archiveId !== 'mine' || AppStorage.isTermStartForSemester(archiveStart, semester)
        ? archiveStart : '';
      const legacy = archiveId === 'mine' && !ownStart && (liveOwn || !matchingArchiveStart)
        ? await this.getTermStartDate() : '';
      const legacyStart = AppStorage.isTermStartForSemester(legacy, semester) ? legacy : '';
      const fallbackStart = liveOwn ? legacyStart || matchingArchiveStart : matchingArchiveStart || legacyStart;
      const termStart = ownStart || fallbackStart || AppStorage.archiveTermStartForSemester(semester);
      if (!this.isCourseDataCurrent(epoch)) return empty;
      // 首次生成卡片时记录当前选择；之后只有点击才能改，自动刷新不能重置旧选择。
      if (formId && !saved && archiveId) await this.putStr(key, archiveId);
      if (!this.isCourseDataCurrent(epoch)) return empty;
      return { account: studentId.trim(), archiveId, archives, courses, termStart, semester };
    });
  }

  async setWidgetScheduleArchive(formId: string, archiveId: string,
    expectedEpoch: number = this.sessionEpoch, expectedAccount: string = ''): Promise<void> {
    if (!formId || !archiveId || !this.isSessionCurrent(expectedEpoch)) return;
    const epoch = expectedEpoch;
    const writeAccount = (await this.getStudentId()).trim();
    if (!writeAccount) return;
    if (expectedAccount && writeAccount !== expectedAccount.trim()) return;
    return this.enqueueCourseWrite(async () => {
      if (!this.isSessionCurrent(epoch)) return;
      const account = (await this.getStudentId()).trim();
      // 排队期间切号：旧账号未完成的卡片设置不能写到新账号。
      if (!writeAccount || account !== writeAccount || !this.isSessionCurrent(epoch)) return;
      // 键必须固定为发起操作时的账号，不能在等待期间按新账号重新计算。
      const key = 'widgetScheduleArchive_' + formId + '_' + writeAccount;
      const archives = await this.getCourseArchives();
      if (!this.isSessionCurrent(epoch) || (await this.getStudentId()).trim() !== writeAccount) return;
      if (archiveId === 'mine' || archives.some(item => item.id === archiveId)) await this.putStr(key, archiveId);
    });
  }

  private async readCurrentCoursesUnlocked(archiveId: string = 'mine'): Promise<CourseData[]> {
    if (archiveId.startsWith('shared_')) {
      const archives = await this.getCourseArchives();
      const shared = archives.find(archive => archive.id === archiveId);
      const experiments = await this.readPhysicalExperimentCoursesUnlocked(archiveId);
      return this.mergePhysicalExperiments(shared?.courses ?? [], experiments);
    }
    const current = await this.getStoredCourses('currentCourses');
    // 别人的课表只用自己的数据：绝不把自己的实验课合进去。
    if (archiveId !== 'mine') {
      return current;
    }
    const experiments = await this.readPhysicalExperimentCoursesUnlocked(archiveId);
    const merged = this.mergePhysicalExperiments(current, experiments);
    if (merged.length !== current.length) {
      await this.putLargeString('currentCourses', JSON.stringify(merged));
    }
    return merged;
  }

  /**
   * 课表缓存写入串行化：两次异步写入不能交错，
   * 否则 A 的写入可能在 B 保存完成后才落盘，把 B 的数据覆盖掉。
   */
  private courseWriteChain: Promise<void> = Promise.resolve();

  async getElectricityRoomsCache(): Promise<string> {
    const epoch = this.sessionEpoch;
    if (this.accountChangesPending > 0 || !await this.getIsLogin()) return '';
    const account = (await this.getStudentId()).trim();
    if (!account || this.sessionEpoch !== epoch || this.accountChangesPending > 0) return '';
    // 旧的全局缓存没有所有者，不能将它自动归给当前登录用户。
    const value = await this.getStr('electricityRooms_' + account, '');
    return this.sessionEpoch === epoch && this.accountChangesPending === 0 ? value : '';
  }

  async setElectricityRoomsCache(account: string, epoch: number, value: string,
    preserveLocal: boolean = false): Promise<boolean> {
    const sid = account.trim();
    const key = 'electricityRooms_' + sid;
    let written = false;
    const saved = await this.commitSessionWrite(epoch, sid, async (): Promise<void> => {
      if (!await this.getIsLogin() || this.sessionEpoch !== epoch) return;
      let next = value;
      if (preserveLocal) {
        const existing = this.parseElectricityRooms(await this.getStr(key, ''));
        const incoming = this.parseElectricityRooms(value);
        next = JSON.stringify(incoming.concat(existing.filter(room =>
          !incoming.some(updated => updated.id === room.id))));
      }
      if (this.sessionEpoch !== epoch) return;
      await this.putStr(key, next);
      written = true;
    });
    if (!saved || !written || this.sessionEpoch !== epoch) return false;
    this.onElectricityRoomsChanged?.();
    return true;
  }

  isSessionCurrent(epoch: number): boolean {
    return this.accountChangesPending === 0 && this.sessionEpoch === epoch;
  }

  async setTeachingSessionIfCurrent(epoch: number, sid: string, token: string, message: string): Promise<boolean> {
    return this.commitSessionWrite(epoch, sid, async (): Promise<void> => {
      const now = Date.now();
      await this.setToken(token);
      await this.setTokenUpdateTime(now);
      await this.setTokenLastUseTime(now);
      await this.setMessage(message);
      await this.setIsLogin(true);
    });
  }

  private parseElectricityRooms(value: string): ElectricityCacheRoom[] {
    try {
      const rooms = JSON.parse(value) as ElectricityCacheRoom[];
      return Array.isArray(rooms) ? rooms : [];
    } catch {
      return [];
    }
  }

  private enqueueCourseWrite<T>(task: () => Promise<T>): Promise<T> {
    const run = this.courseWriteChain.then(task, task);
    this.courseWriteChain = run.then(() => {}, () => {});
    return run;
  }

  async setCurrentCourses(value: CourseData[], marker?: string, expectedArchive: string = ''): Promise<void> {
    // 写入是异步的：期间若切换账号/学期，就放弃这次写入，
    // 避免旧请求的结果覆盖新账号刚保存的课表。
    const epochAtStart = this.courseDataEpoch;
    return this.enqueueCourseWrite(async () => {
      if (this.courseDataEpoch !== epochAtStart || this.accountChangesPending > 0) return;
      const archiveId = await this.getCurrentArchiveId();
      if (expectedArchive && archiveId !== expectedArchive) return;
      const savedExperiments = await this.readPhysicalExperimentCoursesUnlocked(archiveId);
      const incomingExperiments: CourseData[] = [];
      for (let i = 0; i < value.length; i++) {
        if (this.isPhysicalExperimentCourse(value[i])) incomingExperiments.push(value[i]);
      }
      const experiments = this.mergePhysicalExperiments(savedExperiments, incomingExperiments);
      if (this.courseDataEpoch !== epochAtStart || this.accountChangesPending > 0) return;
      await this.writePhysicalExperimentCoursesUnlocked(experiments, archiveId, epochAtStart);
      if (this.courseDataEpoch !== epochAtStart || this.accountChangesPending > 0) return;
      if (expectedArchive && await this.getCurrentArchiveId() !== expectedArchive) return;
      if (this.courseDataEpoch !== epochAtStart || this.accountChangesPending > 0) return;
      const merged = this.mergePhysicalExperiments(value, experiments);
      // 记录这次写入的标记，异步任务可以用它判断自己是不是「最后一次写入」。
      this.courseCacheMarker = marker !== undefined ? marker : `courses_${Date.now()}`;
      await this.putLargeString('currentCourses', JSON.stringify(merged));
    });
  }

  /**
   * 教务刷新写入：只有缓存标记仍等于刷新开始读取时的标记才覆盖。
   *
   * 刷新会在写入队列外先读 currentCourses + 自定义课程再整体写回；若期间用户保存/删除课程，
   * 那里会写入新的标记，此处检测到变化就放弃旧快照，避免把刚保存的课程覆盖掉。
   */
  async setCurrentCoursesIfMarker(value: CourseData[], expectedMarker: string,
    expectedArchive: string = 'mine', marker?: string): Promise<boolean> {
    const epochAtStart = this.courseDataEpoch;
    return this.enqueueCourseWrite(async (): Promise<boolean> => {
      if (this.courseDataEpoch !== epochAtStart || this.accountChangesPending > 0) return false;
      if (this.courseCacheMarker !== expectedMarker) return false;
      const archiveId = await this.getCurrentArchiveId();
      if (archiveId !== expectedArchive) return false;
      const savedExperiments = await this.readPhysicalExperimentCoursesUnlocked(archiveId);
      const incomingExperiments: CourseData[] = [];
      for (let i = 0; i < value.length; i++) {
        if (this.isPhysicalExperimentCourse(value[i])) incomingExperiments.push(value[i]);
      }
      const experiments = this.mergePhysicalExperiments(savedExperiments, incomingExperiments);
      if (!this.isCourseDataCurrent(epochAtStart)) return false;
      await this.writePhysicalExperimentCoursesUnlocked(experiments, archiveId, epochAtStart);
      if (!this.isCourseDataCurrent(epochAtStart)) return false;
      if (await this.getCurrentArchiveId() !== expectedArchive) return false;
      if (this.courseCacheMarker !== expectedMarker) return false;
      const merged = this.mergePhysicalExperiments(value, experiments);
      this.courseCacheMarker = marker !== undefined ? marker : `refresh_${Date.now()}`;
      await this.putLargeString('currentCourses', JSON.stringify(merged));
      return this.isCourseDataCurrent(epochAtStart);
    });
  }

  /**
   * 切换课表档案：实验课缓存必须一起替换成该档案自己的内容。
   * 否则切到别人的档案再切回来时，别人的实验课会留在全局缓存里、混进自己的课表。
   */
  async setCurrentArchiveCourses(archiveId: string, value: CourseData[]): Promise<void> {
    const epochAtStart = this.courseDataEpoch;
    return this.enqueueCourseWrite(async () => {
      if (!this.isCourseDataCurrent(epochAtStart)) return;
      await this.writeArchiveCoursesUnlocked(archiveId, value, epochAtStart);
    });
  }

  async activateCourseArchive(archive: CourseArchive, expectedEpoch: number): Promise<boolean> {
    const dataEpoch = this.courseDataEpoch;
    return this.enqueueCourseWrite(async () => {
      if (!this.isSessionCurrent(expectedEpoch) || !this.isCourseDataCurrent(dataEpoch)) return false;
      const idKey = await this.archiveKey('currentArchiveId');
      if (!this.isCourseDataCurrent(dataEpoch)) return false;
      await this.writeArchiveCoursesUnlocked(archive.id, archive.courses, dataEpoch);
      if (!this.isCourseDataCurrent(dataEpoch)) return false;
      await this.putStr(idKey, archive.id);
      return this.isCourseDataCurrent(dataEpoch);
    });
  }

  async removeCourseArchive(id: string, expectedEpoch: number): Promise<boolean> {
    return this.enqueueCourseWrite(async () => {
      if (id === 'mine' || this.sessionEpoch !== expectedEpoch || await this.getCurrentArchiveId() === id) return false;
      const archivesKey = await this.archiveKey('courseArchives');
      const experimentsKey = await this.physicalExperimentKey(id);
      const archives = await this.getCourseArchives();
      if (this.sessionEpoch !== expectedEpoch) return false;
      await this.putLargeString(archivesKey, JSON.stringify(archives.filter(item => item.id !== id)));
      if (this.sessionEpoch !== expectedEpoch) return false;
      await this.putLargeString(experimentsKey, '[]');
      return this.sessionEpoch === expectedEpoch;
    });
  }

  private async writeArchiveCoursesUnlocked(archiveId: string, value: CourseData[],
    epochAtStart: number): Promise<void> {
    // 该档案自己的实验课缓存要保留：切回自己的档案时不能把已有实验课清掉。
    if (!this.isCourseDataCurrent(epochAtStart)) return;
    const savedExperiments = await this.readPhysicalExperimentCoursesUnlocked(archiveId);
    const incomingExperiments: CourseData[] = [];
    for (let i = 0; i < value.length; i++) {
      if (this.isPhysicalExperimentCourse(value[i])) {
        incomingExperiments.push(this.normalizePhysicalExperiment(value[i]));
      }
    }
    const experiments = this.mergePhysicalExperiments(savedExperiments, incomingExperiments);
    await this.writePhysicalExperimentCoursesUnlocked(experiments, archiveId, epochAtStart);
    if (!this.isCourseDataCurrent(epochAtStart)) return;
    const merged = this.mergePhysicalExperiments(value, experiments);
    this.courseCacheMarker = `archive_${archiveId}_${Date.now()}`;
    await this.putLargeString('currentCourses', JSON.stringify(merged));
  }

  /**
   * 一键移除课表里的实验课程。
   *
   * 必须在一个写任务里同时清空实验缓存并重写普通课表：之前分两步做，
   * 第二步 setCurrentCourses() 会调用 getPhysicalExperimentCourses()，
   * 把刚清掉的实验课又从 currentCourses 里迁移回实验缓存并合并回课表。
   */
  async removePhysicalExperimentCourses(): Promise<number> {
    return this.enqueueCourseWrite(async () => {
      const archiveId = await this.getCurrentArchiveId();
      // 始终从当前档案读取合并后的课表。我的课表中的实验课可能只存在
      // 在按账号隔离的 physicalExperimentCourses_* 缓存里，不能只读全局
      // currentCourses，否则删除会返回 0，独立缓存也不会被清理。
      const current = await this.readCurrentCoursesUnlocked(archiveId);
      const remaining: CourseData[] = [];
      let removed = 0;
      for (let i = 0; i < current.length; i++) {
        // 用户手动添加/编辑的课程属于用户数据，即使名字像实验课也不能被「移除实验课」清掉，
        // 否则移除后它们还会从自定义列表合并回来，表现为删不掉。
        if (this.isPhysicalExperimentCourse(current[i]) && current[i].isCustom !== true) {
          removed++;
          continue;
        }
        remaining.push(current[i]);
      }
      if (removed === 0) return 0;
      this.courseCacheMarker = `remove_experiments_${Date.now()}`;
      // 只清当前档案的实验课缓存；在别人的课表里删除，不能动「我的课表」。
      await this.putLargeString(await this.physicalExperimentKey(archiveId), '[]');
      // 同时清掉旧版全局缓存，避免下次读取把已删除的实验课重新迁移回来。
      const archiveKey = await this.physicalExperimentKey(archiveId);
      if (archiveKey !== 'physicalExperimentCourses') {
        await this.putLargeString('physicalExperimentCourses', '[]');
        await this.putStr('physicalExperimentMigrated', '1');
      }
      // 档案数据里如果还混着实验课，一并剔除，切回该档案时不会再出现。
      const archivesRaw = await this.getLargeString(await this.archiveKey('courseArchives'), '');
      const archives = this.parseArchives(archivesRaw);
      let archivesChanged = false;
      for (let i = 0; i < archives.length; i++) {
        if (archives[i].id !== archiveId) continue;
        const kept: CourseData[] = [];
        const courses = archives[i].courses || [];
        for (let j = 0; j < courses.length; j++) {
          // 与 currentCourses 分支一致：用户手动添加/编辑的课程不能被「移除实验课」清掉。
          if (!this.isPhysicalExperimentCourse(courses[j]) || courses[j].isCustom === true) kept.push(courses[j]);
        }
        if (kept.length !== courses.length) {
          archives[i].courses = kept;
          archivesChanged = true;
        }
      }
      if (archivesChanged) {
        await this.putLargeString(await this.archiveKey('courseArchives'), JSON.stringify(archives));
      }
      // 共享档案已经在上面的 archives 数据中更新，不能把共享内容写入
      // 全局 currentCourses，否则会覆盖“我的课表”。
      if (archiveId === 'mine') await this.putLargeString('currentCourses', JSON.stringify(remaining));
      return removed;
    });
  }

  /** 成绩缓存按学号隔离，切号后不能读到上一账号的成绩。 */
  private async scopedGradesKey(): Promise<string> {
    const sid = (await this.getStudentId()).trim();
    return `cachedGrades_${sid || 'guest'}`;
  }
  async getCachedGrades(): Promise<string> { return this.getStr(await this.scopedGradesKey(), ''); }
  async setCachedGrades(value: string): Promise<void> { return this.putStr(await this.scopedGradesKey(), value); }

  async getSettingBool(key: string, defaultValue: boolean): Promise<boolean> {
    return this.getBool(key, defaultValue);
  }

  async setSettingBool(key: string, value: boolean): Promise<void> {
    return this.putBool(key, value);
  }

  async getSettingNumber(key: string, defaultValue: number = 0): Promise<number> {
    return this.getNum(key, defaultValue);
  }

  async setSettingNumber(key: string, value: number): Promise<void> {
    return this.putNum(key, value);
  }

  async getSettingString(key: string, defaultValue: string = ''): Promise<string> {
    return this.getStr(key, defaultValue);
  }

  async setSettingString(key: string, value: string): Promise<void> {
    return this.putStr(key, value);
  }
}
