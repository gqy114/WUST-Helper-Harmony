import common from '@ohos.app.ability.common';
import { ScheduleWidgetRefresh } from '../../widget/ScheduleWidgetRefresh';
import { CourseReminderService } from '../../service/CourseReminderService';
/**
 * CoursePage — 课表页面（不含 @Entry，供 MainPage Tabs 嵌入）
 *
 * 文件路径：entry/src/main/ets/pages/course/CoursePage.ets
 */
import { AppStorage as PreferenceStorage } from '../../store/AppStorage';
import { TeachingSessionService } from '../../service/TeachingSessionService';
import { LaunchPrefetchService } from '../../service/LaunchPrefetchService';
import { CourseApi } from '../../net/CourseApi';
import { DynamicScheduleApi } from '../../net/DynamicScheduleApi';
import { CourseStore } from '../../store/CourseStore';
import { WeekSelector } from '../../components/WeekSelector';
import { CourseDetailCard } from '../../components/CourseDetailCard';
import { courseClassroomQuery } from '../../model/CampusMap';
import { CourseCalendar } from '../../components/CourseCalendar';
import { CourseMoreMenu } from '../../components/CourseMoreMenu';
import { CampusPicker } from '../../components/CampusPicker';
import { SemesterPicker } from '../../components/SemesterPicker';
import { WeekAdjustPicker } from '../../components/WeekAdjustPicker';
import { CourseData, isCourseInWeek, getTimeSlotsByCampus, ScheduleSettings, DEFAULT_SETTINGS } from '../../model/CourseModel';
import { mergeCustomCourses } from '../../model/CourseEditModel';
import { router, promptAction } from '@kit.ArkUI';

const TAG = 'CoursePage';

interface CourseEditRouteParams {
  mode: string;
  courseJson?: string;
  dayOfWeek?: number;
  startPeriod?: number;
}

const mockCourseList: CourseData[] = [
  { courseName: '高等数学', teacher: '张老师', location: '教1-203', dayOfWeek: 1, startPeriod: 1, endPeriod: 2, weekRanges: '1-16', color: '#FD999A' },
  { courseName: '大学物理', teacher: '李老师', location: '教2-405', dayOfWeek: 2, startPeriod: 3, endPeriod: 4, weekRanges: '1-16', color: '#66CC99' },
  { courseName: '程序设计', teacher: '王老师', location: '计科-301', dayOfWeek: 3, startPeriod: 5, endPeriod: 6, weekRanges: '1-16', color: '#66BDB0' },
  { courseName: '数据结构', teacher: '赵老师', location: '计科-205', dayOfWeek: 1, startPeriod: 3, endPeriod: 4, weekRanges: '1,3,5,7,9,11,13,15', color: '#2196F3' },
  { courseName: '线性代数', teacher: '孙老师', location: '教3-102', dayOfWeek: 2, startPeriod: 5, endPeriod: 6, weekRanges: '2,4,6,8,10,12,14,16', color: '#BF83DA' },
  { courseName: '大学英语', teacher: '周老师', location: '外语楼-201', dayOfWeek: 4, startPeriod: 1, endPeriod: 2, weekRanges: '1-16', color: '#68C4CF' },
  { courseName: '体育', teacher: '吴老师', location: '体育馆', dayOfWeek: 5, startPeriod: 3, endPeriod: 4, weekRanges: '1-16', color: '#FF5722' },
  { courseName: '形势与政策', teacher: '郑老师', location: '教4-101', dayOfWeek: 3, startPeriod: 9, endPeriod: 11, weekRanges: '5,6,7,8', color: '#00D4BB' }
]

@Entry
@Component
export struct CoursePage {
  @Prop active: boolean = true;
  registerBackHandler?: (handler: () => boolean) => void;
  @State private loading: boolean = true;
  @State private errorMsg: string = '';
  @State private empty: boolean = false;

  private isUseMockData: boolean = false;
  private store: CourseStore = CourseStore.getInstance();
  @State private courseList: CourseData[] = [];
  @State private allCourseList: CourseData[] = [];

  /** 当前周的可见课程（由 CourseCalendar 过滤） */
  @State private visibleList: CourseData[] = [];
  @State private calendarCourseList: CourseData[] = [];
  @State private showCourseDialog: boolean = false;
  @State private tappedCourse: CourseData | null = null;
  @State private detailCourseList: CourseData[] = [];
  @State private detailCourseIndex: number = 0;
  @State private currentWeek: number = 1;
  @State private actualCurrentWeek: number = 1;
  @State private weekDates: string[] = [];
  @State private monthLabel: string = '9月';
  @State private refreshKey: number = 0;
  @State private entranceKey: number = 0;
  @State private selectorHeight: number = 0;
  @State private isRefreshing: boolean = false;
  private sessionRetryTimer: number = -1;
  private weekSyncTimer: number = -1;
  @State private showMoreMenu: boolean = false;
  @State private menuAnim: boolean = false;
  @State private onlyThisWeek: boolean = false;
  @State private showCampusPicker: boolean = false;
  @State private currentCampus: string = '黄家湖校区';
  @State private showSemesterPicker: boolean = false;
  @State private showWeekAdjust: boolean = false;
  @State private currentSemester: string = '2026-2027-1';
  @StorageLink('scheduleSettings') scheduleSettings: ScheduleSettings = DEFAULT_SETTINGS;
  @StorageLink('sundayFirst') sundayFirst: boolean = false;
  @StorageLink('courseDataVersion') @Watch('onCourseDataVersionChanged') courseDataVersion: number = 0;
  private semesterStart: Date = this.fallbackTermStartDate();

  private defaultSemesterForNow(): string {
    const now = new Date();
    const m = now.getMonth() + 1;
    const d = now.getDate();
    const first = m > 8 || (m === 8 && d >= 15);
    return first ? `${now.getFullYear()}-${now.getFullYear() + 1}-1` : `${now.getFullYear() - 1}-${now.getFullYear()}-2`;
  }

  private fallbackTermStartDate(semester?: string): Date {
    const term = (semester || '').trim() || this.defaultSemesterForNow();
    const derived = PreferenceStorage.archiveTermStartForSemester(term);
    const parts = derived.split('-');
    if (parts.length === 3) {
      const y = parseInt(parts[0], 10);
      const m = parseInt(parts[1], 10);
      const d = parseInt(parts[2], 10);
      if (!isNaN(y) && !isNaN(m) && !isNaN(d)) return new Date(y, m - 1, d);
    }
    const now = new Date();
    return new Date(now.getFullYear(), now.getMonth(), now.getDate());
  }

  aboutToAppear(): void {
    this.registerBackHandler?.(() => this.handleBackPress());
    this.initializeWeek();
  }

  onBackPress(): boolean {
    return this.handleBackPress();
  }

  private handleBackPress(): boolean {
    if (this.showWeekAdjust) {
      this.showWeekAdjust = false;
      return true;
    }
    if (this.showSemesterPicker) {
      this.showSemesterPicker = false;
      return true;
    }
    if (this.showCampusPicker) {
      this.showCampusPicker = false;
      return true;
    }
    if (this.showMoreMenu) {
      this.closeMoreMenu();
      return true;
    }
    if (this.showCourseDialog) {
      animateTo({ duration: 220, curve: Curve.EaseIn }, () => {
        this.showCourseDialog = false;
      });
      return true;
    }
    if (this.selectorHeight > 0) {
      animateTo({ duration: 300, curve: Curve.EaseInOut }, () => {
        this.selectorHeight = 0;
      });
      return true;
    }
    return false;
  }

  private async onCourseDataVersionChanged(): Promise<void> {
    await this.loadCurrentArchiveCourses();
    this.refreshKey = this.refreshKey + 1;
    // 切换档案可能换了学期：优先使用档案自己的开学日期，但不改 App 当前学期。
    const storage = PreferenceStorage.getInstance();
    const archiveId = await storage.getCurrentArchiveId();
    const sid = (await storage.getStudentId()).trim();
    const semester = await storage.getSemester();
    const cached = archiveId === 'mine'
      ? await storage.getAccountTermStartDate(sid, semester) || PreferenceStorage.archiveTermStartForSemester(semester)
      : await storage.getSharedArchiveTermStartDate(archiveId);
    if (this.applyTermStartDateFromString(cached)) {
      await this.syncActualWeekWithClock(true);
    }
  }

  private async initializeWeek(): Promise<void> {
    const storage = PreferenceStorage.getInstance();
    this.currentCampus = await storage.getSettingString('courseCampus', '黄家湖校区');
    try {
      const archiveId = (await storage.getCurrentArchiveId()).trim();
      const sid = (await storage.getStudentId()).trim();
      const savedSemester = (await storage.getSemester()).trim() || this.defaultSemesterForNow();
      this.currentSemester = savedSemester;
      const cachedStart = archiveId.length > 0 && archiveId !== 'mine'
        ? await storage.getSharedArchiveTermStartDate(archiveId)
        : (await storage.getAccountTermStartDate(sid, savedSemester) || PreferenceStorage.archiveTermStartForSemester(savedSemester));
      if (!this.applyTermStartDateFromString(cachedStart)) {
        this.semesterStart = this.fallbackTermStartDate(savedSemester);
      }
    } catch {
      this.semesterStart = this.fallbackTermStartDate(this.currentSemester);
    }
    // 课表首屏不能被非关键的学期起始日网络请求阻塞。先用缓存/默认值完成渲染，
    // 课表恢复后再刷新起始日并校正当前周。
    const autoWeek = this.calcCurrentWeek();
    const adjustedWeek = await this.getAdjustedWeek();
    const initialWeek = adjustedWeek >= 1 && adjustedWeek <= 25 ? adjustedWeek : autoWeek;
    this.actualCurrentWeek = initialWeek;
    this.currentWeek = initialWeek;
    this.store.setCurrentWeek(initialWeek);
    this.calendarCourseList = Array.isArray(this.store.courses) ? [...this.store.courses] : [];
    this.updateWeekDates();
    this.loadCalendarOrderSetting();
    this.loadScheduleSettings();
    await this.verifyAndLoad();
    await this.resolveSemesterStartAndRefreshWeek();
    this.startWeekSyncTimer();
  }

  private async resolveSemesterStartAndRefreshWeek(): Promise<void> {
    await this.resolveSemesterStart();
    await this.syncActualWeekWithClock(true);
  }

  /** 从缓存或 getData 接口解析学期起始日，覆盖 2025-09-01 的默认值。 */
  private async resolveSemesterStart(): Promise<void> {
    const s = PreferenceStorage.getInstance();
    try {
      // 当前查看的是共享档案时，优先使用该档案的开学日期，重启后也不能退回自己的学期。
      const archiveId = (await s.getCurrentArchiveId()).trim();
      if (archiveId.length > 0 && archiveId !== 'mine') {
        const epoch = s.getSessionEpoch();
        const archiveStart = await s.getSharedArchiveTermStartDate(archiveId);
        if (await s.getCurrentArchiveId() !== archiveId || s.getSessionEpoch() !== epoch) return;
        if (!this.applyTermStartDateFromString(archiveStart)) this.semesterStart = this.fallbackTermStartDate(this.currentSemester);
        return;
      }
      const epoch = s.getSessionEpoch();
      const sid = (await s.getStudentId()).trim();
      const semester = await s.getSemester();
      const cached = await s.getAccountTermStartDate(sid, semester);
      if (s.getSessionEpoch() !== epoch || await s.getCurrentArchiveId() !== archiveId) return;
      if (this.applyTermStartDateFromString(cached)) return;
      this.applyTermStartDateFromString(PreferenceStorage.archiveTermStartForSemester(semester));

      const token = await s.getToken();
      if (!token) {
        return;
      }
      const resp = await CourseApi.getTermStartDate(token);
      if (await s.getCurrentArchiveId() !== archiveId || s.getSessionEpoch() !== epoch) return;
      if (resp.code === 10000 || resp.code === 200 || resp.code === 0) {
        if (resp.data) {
          const year = resp.data.year;
          const month = resp.data.month;
          const day = resp.data.day;
          if (year > 0 && month >= 1 && month <= 12 && day >= 1 && day <= 31) {
            const mm = month < 10 ? `0${month}` : `${month}`;
            const dd = day < 10 ? `0${day}` : `${day}`;
            const termStart = `${year}-${mm}-${dd}`;
            // 接口只返回学校当前学期，查询历史课表时不能把它当成所选学期。
            if (!PreferenceStorage.isTermStartForSemester(termStart, semester)) return;
            this.applyTermStartDateFromString(termStart);
            await s.setAccountTermStartDate(sid, semester, termStart);
            CourseReminderService.refreshInBackground();
          }
        }
      }
    } catch {
      console.warn(TAG, 'resolveSemesterStart error');
    }
  }

  private applyTermStartDateFromString(value: string): boolean {
    if (!value || value.length === 0) {
      return false;
    }
    const parts = value.split('-');
    if (parts.length !== 3) {
      return false;
    }
    const year = parseInt(parts[0], 10);
    const month = parseInt(parts[1], 10);
    const day = parseInt(parts[2], 10);
    if (isNaN(year) || isNaN(month) || isNaN(day)) {
      return false;
    }
    if (month < 1 || month > 12 || day < 1 || day > 31) {
      return false;
    }
    this.semesterStart = new Date(year, month - 1, day);
    return true;
  }

  private async semesterForWeek(): Promise<string> {
    const storage = PreferenceStorage.getInstance();
    let term = (await storage.getSemester()).trim();
    if (!term) term = (await storage.getSelectSemester()).trim();
    return term;
  }

  private async getAdjustedWeek(): Promise<number> {
    const storage = PreferenceStorage.getInstance();
    const maxWeek = this.store.totalWeeks || 25;
    const term = await this.semesterForWeek();
    // 手动校准以「校准时刻 + 校准周次 + 学期」为锚点：
    // 切到新学期后旧锚点自动失效，不会把上学期的手动周次带过来。
    const anchorTs = await storage.getSettingNumber('weekAnchorTimestamp', 0);
    const anchorWeek = await storage.getSettingNumber('weekAnchorWeek', 0);
    const anchorTerm = (await storage.getSettingString('weekAnchorTerm', '')).trim();
    if (anchorTs > 0 && anchorWeek >= 1 && anchorTerm === term) {
      // 按自然周推进：校准当周保持，跨过下一个周一就 +1，而不是“满 7 天”才动。
      const anchorDate = new Date(anchorTs);
      const today = new Date();
      const startOfToday = new Date(today.getFullYear(), today.getMonth(), today.getDate()).getTime();
      const startOfAnchor = new Date(anchorDate.getFullYear(), anchorDate.getMonth(), anchorDate.getDate()).getTime();
      const passedDays = Math.floor((startOfToday - startOfAnchor) / (24 * 60 * 60 * 1000));
      // Mon=0 … Sun=6
      const anchorWeekday = (anchorDate.getDay() + 6) % 7;
      const elapsedWeeks = Math.floor((passedDays + anchorWeekday) / 7);
      return Math.min(Math.max(anchorWeek + elapsedWeeks, 1), maxWeek);
    }
    // 旧版只存了「手动校准的绝对周次」：迁移成锚点（带上当前学期），之后继续自动推进。
    const legacyWeek = await storage.getSettingNumber('adjustedCurrentWeek', 0);
    if (legacyWeek >= 1) {
      const now = Date.now();
      AppStorage.setOrCreate('weekAnchorTimestamp', now);
      AppStorage.setOrCreate('weekAnchorWeek', legacyWeek);
      await storage.setSettingNumber('weekAnchorTimestamp', now);
      await storage.setSettingNumber('weekAnchorWeek', legacyWeek);
      await storage.setSettingString('weekAnchorTerm', term);
      // 旧 key 迁移后清零：否则新学期会再次走迁移分支，把旧周次套到新学期。
      await storage.setSettingNumber('adjustedCurrentWeek', 0);
      return Math.min(Math.max(legacyWeek, 1), maxWeek);
    }
    return Math.min(Math.max(this.calcCurrentWeek(), 1), maxWeek);
  }

  private async persistWeekAnchor(week: number): Promise<void> {
    const storage = PreferenceStorage.getInstance();
    const term = await this.semesterForWeek();
    const now = Date.now();
    AppStorage.setOrCreate('weekAnchorTimestamp', now);
    AppStorage.setOrCreate('weekAnchorWeek', week);
    AppStorage.setOrCreate('adjustedWeekOffset', 0);
    await storage.setSettingNumber('weekAnchorTimestamp', now);
    await storage.setSettingNumber('weekAnchorWeek', week);
    await storage.setSettingString('weekAnchorTerm', term);
    await storage.setSettingNumber('adjustedWeekOffset', 0);
  }

  /**
   * 同步真实当前周。只有用户仍停留在旧的“本周”时才自动跟随，
   * 用户临时浏览其他周时不会被定时器强行拉回。
   */
  private async syncActualWeekWithClock(forceFollow: boolean = false): Promise<void> {
    const previousActualWeek = this.actualCurrentWeek;
    const nextActualWeek = await this.getAdjustedWeek();
    const shouldFollow = forceFollow || this.currentWeek === previousActualWeek;
    this.actualCurrentWeek = nextActualWeek;
    if (!shouldFollow) {
      return;
    }
    const weekChanged = this.currentWeek !== nextActualWeek;
    this.currentWeek = nextActualWeek;
    this.store.setCurrentWeek(nextActualWeek);
    this.updateWeekDates();
    if (weekChanged) {
      this.refreshKey = this.refreshKey + 1;
      this.applyOnlyThisWeekFilter();
    }
  }

  /** 跨天、跨周时自动推进“本周”，无需用户重新进入或手动校准。 */
  private startWeekSyncTimer(): void {
    if (this.weekSyncTimer !== -1) {
      clearInterval(this.weekSyncTimer);
    }
    this.weekSyncTimer = setInterval(() => {
      this.syncActualWeekWithClock(false);
    }, 60 * 1000);
  }

  private async loadScheduleSettings(): Promise<void> {
    try {
      const settings = await PreferenceStorage.getInstance().getScheduleSettings();
      // 整体替换对象，确保 StorageLink 和 CourseCalendar 都收到更新。
      this.scheduleSettings = {
        bgImage: settings.bgImage,
        bgOpacity: settings.bgOpacity,
        bgFullscreen: settings.bgFullscreen,
        fontSize: settings.fontSize,
        italic: settings.italic,
      };
      console.info('CoursePage', `schedule settings: fontSize=${settings.fontSize}, italic=${settings.italic}`);
    } catch {
      this.scheduleSettings = {
        bgImage: DEFAULT_SETTINGS.bgImage,
        bgOpacity: DEFAULT_SETTINGS.bgOpacity,
        bgFullscreen: DEFAULT_SETTINGS.bgFullscreen,
        fontSize: DEFAULT_SETTINGS.fontSize,
        italic: DEFAULT_SETTINGS.italic,
      };
    }
  }

  private async loadCalendarOrderSetting(): Promise<void> {
    this.sundayFirst = await PreferenceStorage.getInstance().getSundayFirst();
    this.updateWeekDates();
  }

  onPageShow(): void {
    const store = CourseStore.getInstance();
    this.syncActualWeekWithClock(false);
    this.startWeekSyncTimer();
    this.loadCurrentArchiveCourses();
    // 从背景与字体设置页返回时立即重新读取最新值。
    this.loadScheduleSettings();
    this.loadCalendarOrderSetting();
    this.calendarCourseList = Array.isArray(store.courses) ? [...store.courses] : [];
    console.info("CoursePage onPageShow len=", this.calendarCourseList.length);
  }

  aboutToDisappear(): void {
    if (this.sessionRetryTimer !== -1) {
      clearTimeout(this.sessionRetryTimer);
      this.sessionRetryTimer = -1;
    }
    if (this.weekSyncTimer !== -1) {
      clearInterval(this.weekSyncTimer);
      this.weekSyncTimer = -1;
    }
  }

  /** 优先恢复本地课表；教务不可用时不离开当前页面。 */
  private async verifyAndLoad(): Promise<void> {
    console.info(TAG, `isUseMockData=${this.isUseMockData}`);

    if (this.isUseMockData) {
      console.info(TAG, `store.currentWeek=${this.store.currentWeek}`);
      for (let i = 0; i < mockCourseList.length; i++) {
        console.info('CoursePage', `mock: ${mockCourseList[i].courseName} weekRanges=[${mockCourseList[i].weekRanges}]`);
      }
      let testCourse: CourseData | null = null;
      for (let i = 0; i < mockCourseList.length; i++) {
        if (mockCourseList[i].courseName === '线性代数') {
          testCourse = mockCourseList[i];
          break;
        }
      }
      if (testCourse !== null) {
        for (let w = 1; w <= 5; w++) {
          const result = isCourseInWeek(testCourse, w);
          console.info('CoursePage', `test isCourseInWeek: 线性代数 week=${w} result=${result} weekRanges=[${testCourse.weekRanges}]`);
        }
      }
      this.store.setCourses(mockCourseList);
      this.allCourseList = [...mockCourseList];
      this.loadCurrentArchiveCourses();
      this.applyOnlyThisWeekFilter();
      this.empty = this.allCourseList.length === 0;
      this.errorMsg = '';
      this.loading = false;
      this.filterVisibleCourses();
      this.updateWeekDates();
      console.info(TAG, `mock loaded ${this.courseList.length} courses`);
      return;
    }

    try {
      const s = PreferenceStorage.getInstance();
      await this.store.restoreFromStorage();
      // CourseStore 只恢复周次和学期，课程本身保存在 currentCourses 中，必须显式读取。
      const hasArchive = await this.loadCurrentArchiveCourses();
      if (!hasArchive) this.showCachedCourses();
      this.currentSemester = this.store.semester || this.calcSemesterFallback();
      await this.syncActualWeekWithClock(true);
      this.updateWeekDates();
      // 有缓存时立即展示，后台刷新不能再用全屏 LoadingProgress 遮住旧课表。
      this.loading = this.allCourseList.length === 0;
      const token = await s.getToken();
      if (!token) {
        this.loading = false;
        if (this.store.courses.length === 0) this.errorMsg = '教务系统暂不可用，暂无本地课表';
        this.scheduleSessionRestore();
        return;
      }
      // 预取可能刚好在页面读完缓存之后才写入：先等它结束（最多 2.5s），
      // 再用最新缓存渲染，避免停在旧数据上。
      await LaunchPrefetchService.awaitPrefetch();
      const prefetchSid = await s.getStudentId();
      const prefetchGraduate = await s.getIsGraduate();
      if (LaunchPrefetchService.coursePrefetchedRecently(prefetchSid, prefetchGraduate, this.currentSemester)) {
        // 启动页已经预取到同一账号、同一学期的课表：重新读一次存档并直接展示。
        await this.loadCurrentArchiveCourses();
        this.loading = false;
        console.info(TAG, 'reuse prefetched courses');
      } else {
        await this.fetchCourses();
        this.loading = false;
      }
    } catch {
      console.error(TAG, 'verifyAndLoad error');
      this.loading = false;
      this.showCachedCourses();
      if (this.store.courses.length === 0) this.errorMsg = '教务系统暂不可用，暂无本地课表';
    }
  }

  /**
   * 主页与课表页可能同时恢复教务会话。若当前正有恢复任务，稍后检查新 Token，
   * 成功后自动刷新课表，避免首次进入时一次竞争失败后永久停留在错误页。
   */
  private scheduleSessionRestore(attempt: number = 0): void {
    if (this.sessionRetryTimer !== -1) return;
    this.sessionRetryTimer = setTimeout(async () => {
      this.sessionRetryTimer = -1;
      const s = PreferenceStorage.getInstance();
      let token = await s.getToken();
      if (!token) {
        await TeachingSessionService.ensureSession(false);
        token = await s.getToken();
      }
      if (!token) {
        // 云测网络下登录恢复可能超过一次定时周期；有限重试，避免无限轮询。
        if (attempt < 5) this.scheduleSessionRestore(attempt + 1);
        return;
      }
      const hadCourses = this.allCourseList.length > 0;
      if (!hadCourses) this.loading = true;
      await this.fetchCourses();
      this.loading = false;
      this.refreshKey = this.refreshKey + 1;
    }, 1200);
  }

  /** 调用真实 API 获取课表 */
  private async fetchCourses(retried: boolean = false): Promise<boolean> {
    try {
      const s = PreferenceStorage.getInstance();
      const accountEpoch = s.getSessionEpoch();
      let dataEpoch = s.getCourseDataEpoch();
      if (await s.getCurrentArchiveId() !== 'mine') {
        await this.loadCurrentArchiveCourses();
        return false;
      }
      const token = await s.getToken();
      if (!token) {
        this.showCachedCourses();
        if (this.store.courses.length === 0) this.errorMsg = '教务系统暂不可用，暂无本地课表';
        return false;
      }

      // 若学期为空则从 AppStorage 读取
      let semester = this.store.semester;
      if (!semester) {
        semester = await s.getSemester();
        if (!semester) {
          semester = this.calcSemesterFallback();
          if (!s.isSessionCurrent(accountEpoch) || dataEpoch !== s.getCourseDataEpoch()) return false;
          await s.setSemester(semester);
          dataEpoch++;
        }
        this.store.setSemester(semester);
      }

      // 研究生没有可复用的教务 Cookie，必须用保存的学号密码走研究生课表接口。
      const isGraduate = await s.getIsGraduate();
      let resp: CourseData[] | null = null;
      let responseCode: number = -1;
      let responseMsg: string = '';
      if (isGraduate) {
        const sid = await s.getStudentId();
        const pwd = await s.getPassword();
        if (!s.isSessionCurrent(accountEpoch) || dataEpoch !== s.getCourseDataEpoch()) return false;
        const gradResult = await CourseApi.getGraduateCourseTable(sid, pwd);
        responseCode = gradResult.code;
        responseMsg = gradResult.msg;
        resp = gradResult.data ?? null;
        if (responseCode === 10000 || responseCode === 200 || responseCode === 0) {
          resp = resp ?? [];
        } else {
          resp = null;
        }
      } else {
        if (!s.isSessionCurrent(accountEpoch) || dataEpoch !== s.getCourseDataEpoch()) return false;
        const undergradResult = await CourseApi.getCourseTable(semester, token);
        responseCode = undergradResult.code;
        responseMsg = undergradResult.msg;
        resp = (responseCode === 10000 || responseCode === 200 || responseCode === 0)
          ? (undergradResult.data ?? []) : null;
      }

      if (await s.getCurrentArchiveId() !== 'mine' || dataEpoch !== s.getCourseDataEpoch()) return false;
      if (responseCode === 10000 || responseCode === 200 || responseCode === 0) {
        // 先记下缓存标记：刷新期间用户保存/删除课程会写入新标记，下面的写入会被放弃，
        // 避免旧快照把刚保存的课程覆盖掉。
        const snapshotMarker = s.getCourseCacheMarker();
        let list: CourseData[] = resp ? resp : [];
        const savedCourses = await s.getCurrentCourses();
        for (let i = 0; i < savedCourses.length; i++) {
          if (savedCourses[i].isPhysicalExperiment) list.push(savedCourses[i]);
        }
        // 手动添加/编辑的课程保存在按学期隔离的列表里，每次刷新教务处课表都合并回来；
        // 编辑过的教务课会用自定义版本替换原课，避免原课与副本同时出现。
        list = mergeCustomCourses(list, await s.getCustomCourses());
        if (dataEpoch !== s.getCourseDataEpoch()) return false;
        const written = await s.setCurrentCoursesIfMarker(list, snapshotMarker, 'mine');
        if (!written) {
          // 刷新与保存/删除并发：保留用户改动，直接展示最新存档。
          await this.loadCurrentArchiveCourses();
          return true;
        }
        if (dataEpoch !== s.getCourseDataEpoch()) return false;
        CourseReminderService.refreshInBackground();
        if (await s.getCurrentArchiveId() !== 'mine') {
          await this.loadCurrentArchiveCourses();
          return false;
        }
        this.store.setCourses(list);
        const colored = this.store.courses;
        this.allCourseList = Array.isArray(colored) ? [...colored] : [...list];
        this.applyOnlyThisWeekFilter();
        this.empty = list.length === 0;
        this.errorMsg = '';

        // 更新周次信息
        if (this.store.currentWeek > 0) {
          this.store.setCurrentWeek(this.store.currentWeek);
        }
        // 过滤当前周可见课程
        this.filterVisibleCourses();

        console.info(TAG, `loaded ${list.length} courses`);
        return true;
      } else if (responseCode === 401 || responseCode === 403 || responseCode === 10001 || responseCode === 30001) {
        // 研究生的 401 只可能是学校网关/研究生系统拒绝了学号密码，
        // 刷新本科教务 Token 没有任何作用，直接把后端给出的原因展示出来。
        if (!retried && !isGraduate && await TeachingSessionService.ensureSession(true)) {
          return await this.fetchCourses(true);
        }
        this.showCachedCourses();
        if (this.store.courses.length === 0) {
          this.errorMsg = responseMsg || (isGraduate
            ? '研究生课表加载失败，请确认使用统一身份认证密码登录'
            : '教务登录已失效，正在后台自动重试');
          if (!isGraduate) {
            // 登录恢复与首次课表请求经常同时发生；之前这里直接停留错误页，不再重试。
            this.scheduleSessionRestore();
          }
        }
      } else {
        this.errorMsg = responseMsg || '课表获取失败';
        // 有缓存数据时仍展示
        const cached = this.store.courses;
        if (cached.length > 0) {
          this.allCourseList = [...cached];
          this.applyOnlyThisWeekFilter();
          this.filterVisibleCourses();
          this.errorMsg = '';
        }
      }
    } catch {
      console.warn(TAG, 'fetchCourses error');
      // 网络失败：有缓存则展示缓存，无缓存提示错误
      const cached = this.store.courses;
      if (cached.length > 0) {
        this.allCourseList = [...cached];
        this.applyOnlyThisWeekFilter();
        this.filterVisibleCourses();
        this.errorMsg = '';
      } else {
        this.errorMsg = '网络请求失败，请检查网络后重试';
      }
    }
    return false;
  }

  private showCachedCourses(): void {
    const cached = this.store.courses;
    if (cached.length === 0) return;
    this.allCourseList = [...cached];
    this.applyOnlyThisWeekFilter();
    this.empty = false;
    this.filterVisibleCourses();
    this.errorMsg = '';
  }

  /** 按当前周次过滤可见课程 */

  private applyOnlyThisWeekFilter(): void {
    if (this.onlyThisWeek) {
      const filtered: CourseData[] = [];
      for (let i = 0; i < this.allCourseList.length; i++) {
        if (isCourseInWeek(this.allCourseList[i], this.currentWeek)) {
          filtered.push(this.allCourseList[i]);
        }
      }
      this.courseList = filtered;
    } else {
      this.courseList = [...this.allCourseList];
    }
    this.visibleList = [...this.courseList];
    this.calendarCourseList = [...this.courseList];
    console.info('CoursePage', `applyOnlyThisWeekFilter only=${this.onlyThisWeek} all=${this.allCourseList.length} current=${this.currentWeek} result=${this.courseList.length}`);
  }

  private async loadCurrentArchiveCourses(): Promise<boolean> {
    const storage = PreferenceStorage.getInstance();
    const archiveId = await storage.getCurrentArchiveId();
    const currentCourses = await storage.getCurrentCourses();
    if (await storage.getCurrentArchiveId() !== archiveId) return false;
    if (currentCourses.length === 0 && archiveId === 'mine') {
      // 删掉最后一门课后缓存为空，也必须把内存里的旧课表清掉，不能继续显示已删除的课程。
      if (this.store.courses.length > 0) {
        this.store.setCourses([]);
        this.allCourseList = [];
        this.applyOnlyThisWeekFilter();
        this.empty = true;
        this.filterVisibleCourses();
      }
      return false;
    }
    this.store.setCourses(currentCourses);
    this.errorMsg = '';
    // 必须用 store 里重新上过色的列表：本地存档没有 color 字段，
    // 直接用原数组会让所有课程都落到默认绿色。
    this.allCourseList = [...this.store.courses];
    this.applyOnlyThisWeekFilter();
    this.empty = this.allCourseList.length === 0;
    this.filterVisibleCourses();
    console.info(TAG, `loaded current archive courses: ${currentCourses.length}`);
    return true;
  }

  private filterVisibleCourses(): void {
    this.visibleList = [...this.courseList];
    this.calendarCourseList = Array.isArray(this.visibleList) ? [...this.visibleList] : [];
    console.info(TAG, `filterVisibleCourses: all courses visible=${this.visibleList.length}`);
  }

  private calcCurrentWeek(): number {
    const now = new Date();
    const diffTime = now.getTime() - this.semesterStart.getTime();
    const diffDays = Math.floor(diffTime / (1000 * 60 * 60 * 24));
    let week = Math.floor(diffDays / 7) + 1;
    if (week < 1) {
      week = 1;
    }
    if (week > this.store.totalWeeks) {
      week = this.store.totalWeeks;
    }
    console.info('CoursePage', `calcCurrentWeek: now=${now.toLocaleDateString()}, diffDays=${diffDays}, week=${week}`);
    return week;
  }

  /** 根据当前教学周生成表头日期和左侧月份。 */
  private updateWeekDates(): void {
    const semesterStart = new Date(this.semesterStart);
    const weekMonday = new Date(semesterStart);
    weekMonday.setDate(semesterStart.getDate() + (this.currentWeek - 1) * 7);

    const dates: string[] = [];
    const firstDay = this.sundayFirst
      ? new Date(weekMonday.getTime() - 24 * 60 * 60 * 1000)
      : weekMonday;
    for (let i = 0; i < 7; i++) {
      const day = new Date(firstDay);
      day.setDate(firstDay.getDate() + i);
      dates.push(`${day.getMonth() + 1}/${day.getDate()}`);
    }
    this.weekDates = dates;
    this.monthLabel = `${weekMonday.getMonth() + 1}月`;
    console.info(TAG, `updateWeekDates: week=${this.currentWeek}, dates=${JSON.stringify(this.weekDates)}, month=${this.monthLabel}`);
  }

  private startScan(): void {
    router.pushUrl({ url: 'pages/course/CourseArchivePage', params: { scanOnOpen: true } });
  }

  /** 周切换回调 */
  private onWeekChange(week: number): void {
    this.store.setCurrentWeek(week);
    this.currentWeek = week;
    this.updateWeekDates();
    // 开启「只显示本周」时 courseList 是上一周过滤后的结果，切周后必须重新过滤。
    this.applyOnlyThisWeekFilter();
    console.info(TAG, `week changed to ${week}`);
  }

  private async refreshSharedArchive(archiveId: string): Promise<boolean> {
    const storage = PreferenceStorage.getInstance();
    const accountEpoch = storage.getSessionEpoch();
    const archive = await DynamicScheduleApi.getSharedSchedule(archiveId);
    const archives = await storage.getCourseArchives();
    if (await storage.getCurrentArchiveId() !== archiveId || storage.getSessionEpoch() !== accountEpoch) return false;
    const previous = archives.find(item => item.id === archive.id);
    if (!previous) return false;
    archive.relation = previous.relation;
    archive.ownerStudentId = archive.ownerStudentId || previous.ownerStudentId;
    archive.termStartDate = previous.termStartDate;
    const updated = archives.map(item => item.id === archive.id ? archive : item);
    // 按最新列表做原子更新：刷新期间档案被删除时不能把它重新写回来。
    if (!await storage.updateCourseArchiveIfPresent(archive, accountEpoch)) return false;
    if (await storage.getCurrentArchiveId() !== archiveId || storage.getSessionEpoch() !== accountEpoch) return false;
    await storage.setCurrentArchiveCourses(archiveId, archive.courses);
    AppStorage.setOrCreate('courseArchives', updated);
    const loaded = await this.loadCurrentArchiveCourses();
    ScheduleWidgetRefresh.run(getContext(this) as common.UIAbilityContext, accountEpoch);
    return loaded;
  }

  /** 右上角刷新课表 */
  private async onRefresh(): Promise<void> {
    if (this.isRefreshing) {
      return;
    }
    this.isRefreshing = true;
    console.info('CoursePage', 'onRefresh start');

    let message = '刷新成功';
    try {
      let refreshed = true;
      if (this.isUseMockData) {
        this.store.setCourses(mockCourseList);
        this.allCourseList = [...mockCourseList];
        this.applyOnlyThisWeekFilter();
        this.empty = this.allCourseList.length === 0;
        this.updateWeekDates();
        console.info('CoursePage', 'mock data refreshed');
      } else {
        const archiveId = await PreferenceStorage.getInstance().getCurrentArchiveId();
        if (archiveId.startsWith('shared_')) {
          refreshed = await this.refreshSharedArchive(archiveId);
        } else if (archiveId === 'mine') {
          refreshed = await this.fetchCourses();
        } else {
          refreshed = await this.loadCurrentArchiveCourses();
        }
      }
      if (!refreshed) {
        message = this.errorMsg || '刷新未完成，请稍后重试';
      } else {
        // 课表块重建与入场动画在同一次提交里生效：刷新成功后才陆续出现，
        // 刷新失败时保留当前画面，不播“看起来成功了”的假动画。
        this.refreshKey = this.refreshKey + 1;
        this.entranceKey += 1;
      }
    } catch (error) {
      message = (error as Error).message || '课表刷新失败，请稍后重试';
    } finally {
      this.isRefreshing = false;
    }
    promptAction.showToast({ message, duration: 1500 });
  }

  /** 课程点击弹详情 */
  private onCourseTap(course: CourseData, relatedCourses: CourseData[]): void {
    this.tappedCourse = course;
    this.detailCourseList = relatedCourses.length > 0 ? [...relatedCourses] : [course];
    this.detailCourseIndex = 0;
    animateTo({ duration: 260, curve: Curve.EaseOut }, () => {
      this.showCourseDialog = true;
    });
  }

  private openCourseEditor(course: CourseData | null, dayOfWeek: number = 0, startPeriod: number = 0): void {
    const params: CourseEditRouteParams = course
      ? { mode: 'edit', courseJson: JSON.stringify(course) }
      : { mode: 'add', dayOfWeek: dayOfWeek, startPeriod: startPeriod };
    router.pushUrl({ url: 'pages/course/CourseEditPage', params: params }).catch(() => {
      promptAction.showToast({ message: '无法打开课程编辑页', duration: 1500 });
    });
  }

  /** 长按课表网格：Android 端在对应星期/节次打开添加课程页。 */
  private onCalendarSlotLongPress(dayOfWeek: number, startPeriod: number): void {
    this.openCourseEditor(null, dayOfWeek, startPeriod);
  }

  private async editTappedCourse(): Promise<void> {
    const course: CourseData | null = this.tappedCourse;
    if (!course) return;
    const archiveId = await PreferenceStorage.getInstance().getCurrentArchiveId();
    if (archiveId !== 'mine') {
      promptAction.showToast({ message: '共享课表仅支持查看，不能编辑课程', duration: 1500 });
      return;
    }
    animateTo({ duration: 200, curve: Curve.EaseIn }, () => {
      this.showCourseDialog = false;
    });
    this.openCourseEditor(course);
  }

  private async deleteTappedCourse(): Promise<void> {
    const course: CourseData | null = this.tappedCourse;
    if (!course) return;
    const archiveId = await PreferenceStorage.getInstance().getCurrentArchiveId();
    if (archiveId !== 'mine') {
      promptAction.showToast({ message: '共享课表仅支持查看，不能删除课程', duration: 1500 });
      return;
    }
    const message: string = course.isCustom
      ? `确认删除「${course.courseName}」吗？`
      : `该课程为教务处课程，确认删除吗？\n删除后刷新课表可能会重新出现。`;
    AlertDialog.show({
      title: '删除课程',
      message: message,
      primaryButton: { value: '取消', action: () => {} },
      secondaryButton: { value: '删除', action: () => { this.removeTappedCourse(course); } }
    });
  }

  private async removeTappedCourse(course: CourseData): Promise<void> {
    const removed = await PreferenceStorage.getInstance().deleteCourseFromCurrent(course);
    if (!removed) {
      promptAction.showToast({ message: '删除失败，请稍后重试', duration: 1500 });
      return;
    }
    this.showCourseDialog = false;
    this.tappedCourse = null;
    this.detailCourseList = [];
    this.refreshKey = this.refreshKey + 1;
    await this.loadCurrentArchiveCourses();
    CourseReminderService.refreshInBackground();
    ScheduleWidgetRefresh.run(getContext(this) as common.UIAbilityContext,
      PreferenceStorage.getInstance().getSessionEpoch());
    promptAction.showToast({ message: '课程已删除', duration: 1500 });
  }

  @Builder
  private courseDetailOverlay() {
    Stack({ alignContent: Alignment.Center }) {
      Column()
        .width('100%').height('100%')
        .backgroundColor('#99000000')
        .onClick(() => {
          animateTo({ duration: 220, curve: Curve.EaseIn }, () => {
            this.showCourseDialog = false;
          });
        })

      Column() {
        Swiper() {
          ForEach(this.detailCourseList, (detailCourse: CourseData) => {
            Row() {
              CourseDetailCard({
                course: detailCourse,
                inWeek: isCourseInWeek(detailCourse, this.currentWeek),
                showLocationAction: !!courseClassroomQuery(detailCourse.location),
                onLocationTap: () => {
                  router.pushUrl({
                    url: 'pages/campus/CampusMapPage',
                    params: { classroom: courseClassroomQuery(detailCourse.location) }
                  }).catch(() => promptAction.showToast({ message: '校园地图暂时无法打开，请重试' }));
                }
              })
                .width('76%')
            }
            .width('100%').height('100%')
            .justifyContent(FlexAlign.Center)
          }, (detailCourse: CourseData, index: number) => `${index}-${detailCourse.courseName}-${detailCourse.teacher}-${detailCourse.location}-${detailCourse.weekRanges}`)
        }
        .index(this.detailCourseIndex)
        .loop(false)
        .indicator(this.detailCourseList.length > 1)
        .onChange((index: number) => {
          this.detailCourseIndex = index;
          this.tappedCourse = this.detailCourseList[index];
        })
        .width('100%').layoutWeight(1)
        .onClick(() => {})
        .transition(TransitionEffect.OPACITY.combine(TransitionEffect.scale({ x: 0.86, y: 0.86 })))

        Row({ space: 14 }) {
          Button('编辑课程').layoutWeight(1).height(48).fontSize(16).fontWeight(FontWeight.Bold)
            .fontColor('#333333').backgroundColor('#F1F3F4').borderRadius(24)
            .onClick(() => { this.editTappedCourse(); })
          Button('删除课程').layoutWeight(1).height(48).fontSize(16).fontWeight(FontWeight.Bold)
            .fontColor('#D0442F').backgroundColor('#FDECEA').borderRadius(24)
            .onClick(() => { this.deleteTappedCourse(); })
        }
        .width('82%').margin({ top: 10, bottom: 8 })
      }
      .width('100%').height('78%').alignItems(HorizontalAlign.Center).onClick(() => {})
    }
    .width('100%').height('100%').transition(TransitionEffect.OPACITY)
  }

  private backgroundAspect: number = 0;

  private onMoreMenuItemClick(index: number): void {
    if (index === 0) {
      this.onlyThisWeek = !this.onlyThisWeek;
      this.applyOnlyThisWeekFilter();
      this.refreshKey = this.refreshKey + 1;
      promptAction.showToast({
        message: this.onlyThisWeek ? '已只显示本周课程' : '已显示全部课程',
        duration: 1500
      });
      console.info('CoursePage', `onlyThisWeek=${this.onlyThisWeek}`);
      return;
    }
    if (index === 1) {
      this.openSemesterPicker();
      return;
    }
    if (index === 2) {
      this.showCampusPicker = true;
      return;
    }
    if (index === 3) {
      this.showWeekAdjust = true;
      this.showMoreMenu = false;
      return;
    }
    if (index === 4) {
      router.pushUrl({ url: 'pages/course/CourseArchivePage' });
      return;
    }
    if (index === 5) {
      router.pushUrl({ url: 'pages/course/ScheduleSetting' });
      return;
    }
    if (index === 6) {
      router.pushUrl({ url: 'pages/course/BackgroundSetting', params: { aspect: this.backgroundAspect } });
      return;
    }
    if (index === 7) {
      this.openCourseEditor(null);
      return;
    }
    console.info('CoursePage', `more menu clicked index=${index}`);
  }

  private closeMoreMenu(): void {
    this.menuAnim = false;
    setTimeout(() => {
      this.showMoreMenu = false;
    }, 250);
  }

  /** 重试加载 */
  private retry(): void {
    this.loading = true;
    this.errorMsg = '';
    this.fetchCourses().finally(() => { this.loading = false; });
  }

  private async openSemesterPicker(): Promise<void> {
    if (await PreferenceStorage.getInstance().getCurrentArchiveId() !== 'mine') {
      promptAction.showToast({ message: '导入的课表按分享学期显示，请先切回我的课表再切换学期' });
      return;
    }
    this.showSemesterPicker = true;
  }

  /** 保存所选学期并重新请求该学期课表；请求失败时回滚，不能把旧课标成新学期。 */
  private async switchSemester(semester: string): Promise<void> {
    if (await PreferenceStorage.getInstance().getCurrentArchiveId() !== 'mine') return;
    if (!semester || semester === this.store.semester) {
      this.currentSemester = semester || this.currentSemester;
      return;
    }

    const s = PreferenceStorage.getInstance();
    const isGraduate = await s.getIsGraduate();
    if (isGraduate) {
      // 研究生课表接口不接收 term（后端只按默认学期返回），不能假装切换成功。
      promptAction.showToast({ message: '研究生课表暂不支持切换学期', duration: 2000 });
      this.currentSemester = this.store.semester;
      return;
    }
    const previousSemester = this.store.semester || this.currentSemester;
    const previousStored = await s.getSemester();
    const previousSelect = await s.getSelectSemester();
    this.currentSemester = semester;
    this.store.setSemester(semester);
    await s.setSemester(semester);
    await s.setSelectSemester(semester);

    this.loading = true;
    this.errorMsg = '';
    try {
      const loaded = await this.fetchCourses();
      if (!loaded) {
        // 有旧缓存时 fetchCourses 会清掉 errorMsg，必须用返回值判断；失败后恢复旧学期。
        this.currentSemester = previousSemester;
        this.store.setSemester(previousSemester);
        await s.setSemester(previousStored || previousSemester);
        await s.setSelectSemester(previousSelect || previousStored || previousSemester);
        this.errorMsg = '切换学期失败，请检查网络后重试';
        promptAction.showToast({ message: this.errorMsg, duration: 1500 });
        return;
      }
      await this.resolveSemesterStartAndRefreshWeek();
      this.refreshKey = this.refreshKey + 1;
      if (!this.errorMsg) {
        promptAction.showToast({ message: `已切换到${semester}`, duration: 1500 });
      }
    } finally {
      this.loading = false;
    }
  }

  /** fallback 学期计算 */
  private calcSemesterFallback(): string {
    const now = new Date();
    const m = now.getMonth() + 1;
    const d = now.getDate();
    const first = m > 8 || (m === 8 && d >= 15);
    return first
      ? `${now.getFullYear()}-${now.getFullYear() + 1}-1`
      : `${now.getFullYear() - 1}-${now.getFullYear()}-2`;
  }

  build() {
    Stack({ alignContent: Alignment.TopEnd }) {
      if (this.scheduleSettings.bgImage) {
        Image(this.scheduleSettings.bgImage)
          .width('100%')
          .height('100%')
          .objectFit(ImageFit.Cover)
          .opacity(this.scheduleSettings.bgOpacity)
      }

      Column() {
      Stack({ alignContent: Alignment.TopEnd }) {
        Row() {
        Row() {
          Text('‹')
            .fontSize(24)
            .fontColor('#999999')
            .onClick(() => {
              if (this.currentWeek > 1) {
                this.onWeekChange(this.currentWeek - 1);
              }
            })

          Text(`第${this.currentWeek}周`)
            .fontSize(20)
            .fontWeight(FontWeight.Bold)
            .fontColor('#333333')
            .margin({ left: 10 })

          Image($r('app.media.keyboard_arrow_down'))
            .width(20)
            .height(20)
            .fillColor('#333333')
            .rotate({ angle: this.selectorHeight > 0 ? 180 : 0 })
            .animation({ duration: 200 })
            .margin({ left: 2 })

          if (this.currentWeek !== this.actualCurrentWeek) {
            Text('（非本周）')
              .fontSize(13)
              .fontColor('#B0B0B0')
              .fontWeight(FontWeight.Normal)
              .margin({ left: 6 })
              .lineHeight(18)
          }
        }
        .onClick(() => {
          const isExpanded = this.selectorHeight > 0;
          animateTo({ duration: 300, curve: Curve.EaseInOut }, () => {
            this.selectorHeight = isExpanded ? 0 : 104;
          });
        })

        Row() {
          Image($r('app.media.qrcode_scanner'))
            .width(22)
            .height(22)
            .fillColor('#333333')
            .margin({ right: 8 })
            .onClick(() => {
              this.startScan();
            })

          Stack() {
            if (this.isRefreshing) {
              LoadingProgress().width(22).height(22).color('#1EC98D')
            } else {
              Image($r('app.media.refresh')).width(22).height(22).fillColor('#333333')
            }
          }
          .width(22)
          .height(22)
          .margin({ right: 8 })
          .accessibilityText(this.isRefreshing ? '正在刷新课表' : '刷新课表')
          .onClick(() => { this.onRefresh(); })

          Image($r('app.media.more_vert'))
            .width(22)
            .height(22)
            .fillColor('#333333')
            .onClick(() => {
              if (this.showMoreMenu) {
                this.closeMoreMenu();
              } else {
                this.showMoreMenu = true;
                setTimeout(() => {
                  this.menuAnim = true;
                }, 10);
              }
            })
        }
        .alignItems(VerticalAlign.Center)
        .height(32)
        }
        .width('100%')
        .justifyContent(FlexAlign.SpaceBetween)
        .alignItems(VerticalAlign.Center)
        .padding({ left: 16, right: 16, top: 12, bottom: 12 })
        .backgroundColor(Color.White)

      }
      .width('100%')
      .height(48)

      Column() {
        if (this.selectorHeight > 0) {
          WeekSelector({
            currentWeek: this.currentWeek,
            actualCurrentWeek: this.actualCurrentWeek,
            totalWeeks: this.store.totalWeeks,
            courseList: this.allCourseList,
            onWeekSelect: (week: number) => {
              console.info('CoursePage', `onWeekSelect: ${week}`);
              this.currentWeek = week;
              this.store.setCurrentWeek(week);
              this.updateWeekDates();
              this.refreshKey = this.refreshKey + 1;
              this.applyOnlyThisWeekFilter();
              let la: CourseData | null = null;
              for (let i = 0; i < this.courseList.length; i++) {
                if (this.courseList[i].courseName === '线性代数') {
                  la = this.courseList[i];
                  break;
                }
              }
              if (la !== null) {
                const r = isCourseInWeek(la, week);
                console.info('CoursePage', `onWeekSelect week=${week} 线性代数 inWeek=${r} weekRanges=${la.weekRanges}`);
              }
            }
          })
        }
      }
      .width('100%')
      .height(this.selectorHeight)
      .clip(true)
      .animation({ duration: 300, curve: Curve.EaseInOut })

      // 主内容区
      if (this.loading) {
        Column() {
          LoadingProgress().width(40).height(40).color('#1ec98d')
          Text('课表加载中...').fontSize(14).fontColor('#999999').margin({ top: 12 })
        }
        .width('100%').height('100%')
        .justifyContent(FlexAlign.Center).alignItems(HorizontalAlign.Center)
      } else if (this.errorMsg && this.courseList.length === 0) {
        // 错误状态（无缓存数据）
        Column() {
          Text('课表加载失败').fontSize(16).fontColor('#666666')
          Text(this.errorMsg).fontSize(13).fontColor('#999999').margin({ top: 8 })
          Button('重试').fontSize(14).fontColor(Color.White)
            .backgroundColor('#1ec98d').borderRadius(6)
            .margin({ top: 16 }).onClick(() => this.retry())
        }
        .width('100%').height('100%')
        .justifyContent(FlexAlign.Center).alignItems(HorizontalAlign.Center)
      } else if (this.empty && this.visibleList.length === 0) {
        // 空课表
        Column() {
          Text('本周暂无课程安排').fontSize(16).fontColor('#999999')
          Text('点击上方箭头切换教学周查看').fontSize(13).fontColor('#BBBBBB').margin({ top: 8 })
          Text('长按课表空白格可添加课程').fontSize(13).fontColor('#BBBBBB').margin({ top: 8 })
        }
        .width('100%').height('100%')
        .justifyContent(FlexAlign.Center).alignItems(HorizontalAlign.Center)
      } else {
        // 正常课表网格
        CourseCalendar({
          currentWeek: this.currentWeek,
          refreshKey: this.refreshKey,
          entranceKey: this.entranceKey,
          active: this.active,
          onCourseClick: (course: CourseData, relatedCourses: CourseData[]) => this.onCourseTap(course, relatedCourses),
          onSlotLongPress: (dayOfWeek: number, startPeriod: number) => this.onCalendarSlotLongPress(dayOfWeek, startPeriod),
          courseList: this.courseList,
          weekDates: this.weekDates,
          monthLabel: this.monthLabel,
          timeSlots: getTimeSlotsByCampus(this.currentCampus),
          sundayFirst: this.sundayFirst,
          courseFontSize: this.scheduleSettings.fontSize,
          courseItalic: this.scheduleSettings.italic,
        })
          .layoutWeight(1)
      }
      }
      .width('100%').height('100%')
      .backgroundColor(this.scheduleSettings.bgImage ? '#00F5F5F5' : '#F5F5F5')

      if (this.showCourseDialog && this.tappedCourse) {
        this.courseDetailOverlay()
      }

      if (this.showMoreMenu) {
        Stack({ alignContent: Alignment.TopEnd }) {
          Column()
            .width('100%')
            .height('100%')
            .backgroundColor('#40000000')
            .opacity(this.menuAnim ? 1 : 0)
            .animation({ duration: 250, curve: Curve.EaseOut })
            .onClick(() => {
              this.closeMoreMenu();
            })

          CourseMoreMenu({
            onlyThisWeek: this.onlyThisWeek,
            onMenuItemClick: (index: number) => {
              this.onMoreMenuItemClick(index);
            },
            onClose: () => {
              this.closeMoreMenu();
            }
          })
          .scale({ x: this.menuAnim ? 1 : 0.85, y: this.menuAnim ? 1 : 0.85 })
          .opacity(this.menuAnim ? 1 : 0)
          .translate({ x: this.menuAnim ? 0 : 20, y: this.menuAnim ? 0 : -15 })
          .animation({ duration: 250, curve: Curve.EaseOut })
          .margin({ top: 56, right: 12 })
        }
        .width('100%')
        .height('100%')
        .position({ x: 0, y: 0 })
      }

      CampusPicker({
        visible: this.showCampusPicker,
        selectedCampus: this.currentCampus,
        onCancel: () => {
          this.showCampusPicker = false;
        },
        onConfirm: (campus: string) => {
          this.currentCampus = campus;
          PreferenceStorage.getInstance().setSettingString('courseCampus', campus).then(() => CourseReminderService.refreshInBackground());
          this.showCampusPicker = false;
          promptAction.showToast({ message: `已切换到${campus}`, duration: 1500 });
        }
      })

      SemesterPicker({
        visible: this.showSemesterPicker,
        selectedSemester: this.currentSemester,
        onCancel: () => {
          this.showSemesterPicker = false;
        },
        onConfirm: (semester: string) => {
          this.showSemesterPicker = false;
          this.switchSemester(semester);
        }
      })

      WeekAdjustPicker({
        visible: this.showWeekAdjust,
        currentWeek: this.currentWeek,
        onConfirm: (week: number) => {
          this.actualCurrentWeek = week;
          this.currentWeek = week;
          // 用「校准时刻 + 校准周次 + 学期」记录，跨学期自动失效。
          this.persistWeekAnchor(week);
          this.store.setCurrentWeek(week);
          this.updateWeekDates();
          this.refreshKey = this.refreshKey + 1;
          if (this.onlyThisWeek) {
            this.applyOnlyThisWeekFilter();
          }
          this.showWeekAdjust = false;
          promptAction.showToast({ message: `已校准为第${week}周`, duration: 1500 });
        },
        onCancel: () => {
          this.showWeekAdjust = false;
        }
      })

      // 回到本周定位按钮（仅非本周时显示）
      if (this.currentWeek !== this.actualCurrentWeek) {
        Column() {
          Image($r('app.media.location_on'))
            .width(24)
            .height(24)
            .fillColor('#666666')
        }
        .width(44)
        .height(44)
        .borderRadius(12)
        .backgroundColor('#F0F0F0')
        .justifyContent(FlexAlign.Center)
        .shadow({
          radius: 6,
          color: '#30000000',
          offsetX: 0,
          offsetY: 2
        })
        .position({ x: '86%', y: '72%' })
        .onClick(() => {
          this.currentWeek = this.actualCurrentWeek;
          this.store.setCurrentWeek(this.actualCurrentWeek);
          this.updateWeekDates();
          this.refreshKey = this.refreshKey + 1;
          if (this.onlyThisWeek) {
            this.applyOnlyThisWeekFilter();
          }
          promptAction.showToast({ message: '已经回到当前周', duration: 1500 });
        })
      }
    }
    .width('100%').height('100%')
    .onAreaChange((_, area) => {
      const width = Number.parseFloat(String(area.width));
      const height = Number.parseFloat(String(area.height));
      if (width > 0 && height > 0) this.backgroundAspect = width / height;
    })
  }
}
