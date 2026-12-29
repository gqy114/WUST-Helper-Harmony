/**
 * MainPage.ets — 主页（4-Tab 底部导航）
 *
 * 迁移来源：MainMvpActivity.java + activity_main.xml
 * 文件路径：entry/src/main/ets/pages/main/MainPage.ets
 */
import { AppStorage } from '../../store/AppStorage';
import { RouterUtil } from '../../utils/RouterUtil';
import { common } from '@kit.AbilityKit';
import { CoursePage } from '../course/CoursePage';
import { MinePage } from '../mine/MinePage';
import { VolunteerPage } from '../volunteer/VolunteerPage';
import { CampusPage } from '../campus/CampusPage';
import { ApiService } from '../../net/ApiService';
import { promptAction } from '@kit.ArkUI';
import router from '@ohos.router';
import { HomeBanner, HomeContentApi, HomeNotice } from '../../net/HomeContentApi';
import { BannerImageLoader } from '../../utils/BannerImageLoader';
import { CommunityNoticeService } from '../../service/CommunityNoticeService';
import { display } from '@kit.ArkUI';
import { image } from '@kit.ImageKit';
import { TeachingSessionService } from '../../service/TeachingSessionService';
import { AppUpdateService } from '../../service/AppUpdateService';
import { TeachingEvaluationReminder } from '../../service/TeachingEvaluationReminder';
import { CampusWallApi } from '../../net/CampusWallApi';

// ═══════════════════════════════════════════════ 常量 ═══════════════════════════════════════════════

const TAG = 'MainPage';


enum TabIndex { HOME = 0, VOLUNTEER = 1, COURSE = 2, CAMPUS = 3, MINE = 4 }

const TAB_LABELS: string[] = ['主页', '志愿者', '课表', '校园', '个人'];


/** 双击退出间隔 (ms) */
const EXIT_INTERVAL = 2000;

interface CardItem {
  title: string;
  desc: string;
  bgColor: string;
  titleColor: string;
  icon: Resource;
  rotated?: boolean;
  route?: string;
  url?: string;
  onCardClick?: () => void;
}

//热门功能2列Grid数组：倒计时、图书馆、培养方案、教室查询、双创学分、AI问答、主修进度
const hotFuncList: CardItem[] = [
  { title: "倒计时", desc: "鸽子模拟器 咕咕咕", bgColor: "#E3F2FD", titleColor: "#3949ab", icon: $r('app.media.ic_countdown'), route: "pages/countdown/CountdownPage" },
  { title: "图书馆", desc: "检索借阅与图书", bgColor: "#FFE5E5", titleColor: "#e53935", icon: $r('app.media.ic_library_normal'), route: "pages/library/LibraryPage" },
  { title: "培养方案", desc: "掌握修读情况", bgColor: "#FFF3E0", titleColor: "#f57c00", icon: $r('app.media.ic_credit'), route: "pages/campus/TrainingPlanPage" },
  { title: "教室查询", desc: "空教室与课程", bgColor: "#F3E5F5", titleColor: "#7b1fa2", icon: $r('app.media.ic_emptyroom'), route: "pages/campus/ClassroomQueryPage" },
  { title: "双创学分", desc: "创新创业学分", bgColor: "#E0F7FA", titleColor: "#009688", icon: $r('app.media.ic_double_create_credit'), route: "pages/campus/InnovationCreditPage" },
  { title: "AI问答", desc: "智能问答助手", bgColor: "#E8EAF6", titleColor: "#5c6bc0", icon: $r('app.media.ic_ai_chat'), route: "pages/ai/AIAssistantPage" },
  { title: "主修进度", desc: "学分完成情况", bgColor: "#F5E5DC", titleColor: "#8d6e63", icon: $r('app.media.ic_graduation_audit'), route: "pages/campus/MajorProgressPage" }
]

//小工具模块数组
const toolList: CardItem[] = [
  { title: "校车时刻", desc: "发车时间查询", bgColor: "#ffffff", titleColor: "#333333", icon: $r('app.media.ic_school_bus'), route: "pages/campus/SchoolBusPage" },
  { title: "学校校历", desc: "了解假期安排", bgColor: "#ffffff", titleColor: "#333333", icon: $r('app.media.ic_schoolcalendar'), route: "pages/campus/SchoolCalendarPage" },
  { title: "物理实验", desc: "导入实验课表", bgColor: "#ffffff", titleColor: "#333333", icon: $r('app.media.ic_physical'), route: "pages/course/PhysicalExperimentPage" },
  { title: "校园黄页", desc: "号码通讯录", bgColor: "#ffffff", titleColor: "#333333", icon: $r('app.media.ic_yellow_page'), route: "pages/campus/YellowPagesPage" },
  { title: "查电费", desc: "寝室剩余电量", bgColor: "#ffffff", titleColor: "#333333", icon: $r('app.media.electricity_bill'), route: "pages/main/ElectricityPage" },
  { title: "第二课堂", desc: "素质发展学分", bgColor: "#ffffff", titleColor: "#333333", icon: $r('app.media.second_classroom'), route: "pages/main/SecondClassroomPage" },
  { title: '校园 WiFi', desc: '连接与状态', bgColor: '#ffffff', titleColor: '#333333', icon: $r('app.media.home_campus_network'), route: 'pages/campus/CampusWifiPage' },
  { title: '学生评价', desc: '学期教学评价', bgColor: '#ffffff', titleColor: '#333333', icon: $r('app.media.home_teaching_evaluation'), route: 'pages/campus/TeachingEvaluationPage' },
  { title: '洗衣机', desc: '楼栋洗衣查询', bgColor: '#ffffff', titleColor: '#333333', icon: $r('app.media.home_laundry'), route: 'pages/campus/LaundryPage' },
  { title: '作业安排', desc: '网课作业条目', bgColor: '#ffffff', titleColor: '#333333', icon: $r('app.media.ic_homework'), route: 'pages/homework/HomeworkPage' },
  { title: '校园地图', desc: '找教学楼和教室', bgColor: '#ffffff', titleColor: '#333333', icon: $r('app.media.location_on'), route: 'pages/campus/CampusMapPage' },
  { title: "饮水机", desc: "扫码取水与结算", bgColor: "#ffffff", titleColor: "#333333", icon: $r('app.media.water_dispenser'), route: "pages/main/WaterDispenserPage" }
]

/** 新安装默认显示的工具。饮水机仍保留在工具管理中，但不再默认占用首页位置。 */
const previousDefaultToolTitles: string[] = ['校车时刻', '学校校历', '物理实验', '校园黄页', '查电费', '第二课堂', '校园 WiFi', '学生评价', '洗衣机', '作业安排'];
const defaultToolTitles: string[] = previousDefaultToolTitles.concat(['校园地图']);
const legacyDefaultToolTitles: string[] = ['校车时刻', '学校校历', '物理实验', '校园黄页', '饮水机', '查电费'];

//校园墙单独通栏对象
const campusWallItem: CardItem = {
  title: "校园墙",
  desc: "查看校园新鲜事",
  bgColor: "#FFE5EC",
  titleColor: "#c2185b",
  icon: $r('app.media.ic_campus_wall'),
  route: "pages/campus/CampusWallPage"
}

const campusCommunityList: CardItem[] = [
  campusWallItem,
  { title: '失物招领', desc: '找回丢失物品', bgColor: '#E7F8E9', titleColor: '#27865D', icon: $r('app.media.campus_found'), route: 'pages/campus/CampusLostPage' },
  { title: '竞赛组队', desc: '找队友找队伍', bgColor: '#E4F3FF', titleColor: '#2478B5', icon: $r('app.media.campus_match'), route: 'pages/campus/CampusMatchPage' },
  { title: '求助', desc: '提问并采纳答案', bgColor: '#FFF0D9', titleColor: '#B56A12', icon: $r('app.media.campus_help'), route: 'pages/campus/CampusHelpPage' },
  { title: '二手书', desc: '闲置书籍买卖', bgColor: '#FFF8D8', titleColor: '#857A25', icon: $r('app.media.second_hand_book'), route: 'pages/campus/SecondHandBookPage' },
  { title: '社团门户', desc: '查找社团和小组', bgColor: '#F0E8FA', titleColor: '#704696', icon: $r('app.media.ic_campus_club_pennant'), route: 'pages/campus/ClubPortalPage' }
]


// ═══════════════════════════════════════════════ 主页组件 ═══════════════════════════════════════════════

@Entry
@Component
struct MainPage {
  // ── @State 响应式变量 ──
  /** 当前选中 Tab 索引 */
  @State private currentTab: number = 2;
  @State private catSleep: boolean = false;
  @State private catGirl: boolean = false;
  @State private showCampusCat: boolean = true;
  @State private showVolunteerTab: boolean = true;
  @State private showCampusTab: boolean = true;
  @State private visibleToolTitles: string[] = [];
  @State private homeBanners: HomeBanner[] = [];
  // 图片加载失败的 banner 不再渲染：后端配了失效/防盗链图片时，避免整块空白。
  @State private failedBannerKeys: string[] = [];
  // 自己抓取解码后的 banner 图：状态码异常但响应体是图片时也能显示。
  @State private bannerPixels: Map<string, image.PixelMap> = new Map();
  private readonly pendingBannerKeys: Set<string> = new Set();
  private bannerIndex: number = 0;
  private bannerCacheGeneration: number = BannerImageLoader.generation();
  private bannerLoading: boolean = false;
  @State private homeNoticeText: string = '公告：欢迎使用武科大助手，随时随地开启校园之旅';
  @State private campusWallUnread: number = 0;
  @State private campusLostUnread: number = 0;
  @State private campusTeamUnread: number = 0;
  @State private campusHelpUnread: number = 0;
  @State private campusBookUnread: number = 0;
  @State private communityMessageUnread: number = 0;
  /** 底部导航栏是否隐藏 */
  @State private barHidden: boolean = false;
  // ── 非 @State 内部变量 ──
  private lastBackTime: number = 0;
  private courseBackHandler?: () => boolean;
  private tabsController: TabsController = new TabsController();
  private teachingRetryTimer: number = -1;
  private communityBadgeTimer: number = -1;
  private communityBadgesLoading: boolean = false;
  private communityBadgeRefreshPending: boolean = false;
  private communityBadgeAccount: string = '';
  private communityPostsPolledAt: number = 0;
  private communityMessagesPolledAt: number = 0;
  private communityMessageRevision: number = 0;
  private communityCheckedAt: Map<string, number> = new Map();
  private readonly communityLocalSeen: Map<string, number> = new Map();
  private communitySeenRevision: Map<string, number> = new Map();

  // ═══════════════════════════════════════════════ 生命周期 ═══════════════════════════════════════════════

  aboutToAppear(): void {
    console.info(TAG, 'aboutToAppear');
    this.loadDefaultTab();
    this.loadCatVisibility();
    this.loadNavigationVisibility();
    this.loadToolLayout();
    this.loadHomeContent();
    this.updateCatState();
    this.startTeachingSessionRetry();
    console.info(TAG, `[module-debug] toolList.length=${toolList.length}`);
    console.info(TAG, `[module-debug] campusWallItem.title=${campusWallItem.title}, desc=${campusWallItem.desc}, route=${campusWallItem.route}`);
  }

  private updateCatState(): void {
    const hour = new Date().getHours();
    this.catSleep = hour >= 22 || hour < 6 || (hour >= 12 && hour < 14);
  }

  private async loadDefaultTab(): Promise<void> {
    const courseAsHome = await AppStorage.getInstance().getCourseAsHome();
    this.currentTab = courseAsHome ? TabIndex.COURSE : TabIndex.HOME;
  }

  /** onPageShow — 页面显示，校验登录态 */
  onPageShow(): void {
    console.info(TAG, 'onPageShow');
    AppUpdateService.getInstance().onStartupPageReady(this.getUIContext().getHostContext() as common.UIAbilityContext);
    this.updateCatState();
    this.loadCatVisibility();
    this.loadNavigationVisibility();
    this.loadToolLayout();
    this.refreshCatEasterEgg();
    this.verifyLoginState();
    this.startCommunityBadgeRefresh();
    // 断网恢复后返回首页 / 切回首页时：只对还没拿到图的 banner 重试一次。
    if (this.homeBanners.length > 0 && (this.bannerCacheGeneration !== BannerImageLoader.generation() ||
      this.homeBanners.some((banner: HomeBanner) => !this.bannerPixels.has(this.bannerKey(banner)) &&
        !BannerImageLoader.isPermanentlyFailed(banner.imageUrl)))) {
      BannerImageLoader.clearFailures();
      this.failedBannerKeys = [];
      this.loadBannerPixels();
    }
  }

  aboutToDisappear(): void {
    if (this.teachingRetryTimer !== -1) {
      clearInterval(this.teachingRetryTimer);
      this.teachingRetryTimer = -1;
    }
    this.onPageHide();
  }

  onPageHide(): void {
    if (this.communityBadgeTimer !== -1) {
      clearInterval(this.communityBadgeTimer);
      this.communityBadgeTimer = -1;
    }
  }

  private startTeachingSessionRetry(): void {
    if (this.teachingRetryTimer !== -1) return;
    // 只在校验中发现 Token 过期时才重新登录教务。此前每分钟强制刷新一次，
    // 会不断替换 Token 并在课表请求期间制造 401，导致课表偶发加载失败。
    this.teachingRetryTimer = setInterval(() => {
      TeachingSessionService.ensureFreshSession().then((ok: boolean) => {
        if (ok) console.info(TAG, 'teaching session keepalive ok');
      });
    }, 60_000);
  }

  private startCommunityBadgeRefresh(): void {
    if (this.communityBadgeTimer === -1) {
      this.communityBadgeTimer = setInterval(() => this.loadCommunityBadges(), 60_000);
    }
    if (this.communityBadgesLoading) this.communityBadgeRefreshPending = true;
    else this.loadCommunityBadges();
  }

  private async loadCommunityBadges(): Promise<void> {
    if (this.communityBadgesLoading) return;
    this.communityBadgesLoading = true;
    const storage = AppStorage.getInstance();
    const epoch = storage.getSessionEpoch();
    try {
      const account = (await storage.getStudentId()).trim();
      const active = !!account && await storage.getIsLogin();
      if (storage.getSessionEpoch() !== epoch) return;
      const badgeAccount = active ? account : '';
      if (badgeAccount !== this.communityBadgeAccount) {
        this.communityBadgeAccount = badgeAccount;
        this.communityCheckedAt.clear();
        this.communitySeenRevision.clear();
        this.communityPostsPolledAt = 0;
        this.communityMessagesPolledAt = 0;
        for (const key of ['wall', 'lost', 'team', 'help', 'book']) this.setCommunityUnread(key, 0);
        this.communityMessageUnread = 0;
      }
      if (!active || this.communityBadgeTimer === -1) return;
      const now = Date.now();
      if (now - this.communityPostsPolledAt < 60_000) return;
      this.communityPostsPolledAt = now;
      CommunityNoticeService.check();
      // 优先请求聚合接口，一次拿齐五个板块 + 通知未读数。
      try {
        // 记录请求发出时的已读代次：请求期间打开板块，旧统计结果必须丢弃。
        const revisionMap: Map<string, number> = new Map();
        for (const key of ['wall', 'lost', 'team', 'help', 'book']) {
          revisionMap.set(key, this.communitySeenRevision.get(key) ?? 0);
        }
        const messageRevision = this.communityMessageRevision;
        const sinceWall = await this.readCommunitySeen(account, 'wall');
        const sinceLost = await this.readCommunitySeen(account, 'lost');
        const sinceTeam = await this.readCommunitySeen(account, 'team');
        const sinceHelp = await this.readCommunitySeen(account, 'help');
        const sinceBook = await this.readCommunitySeen(account, 'book');
        const result = await CampusWallApi.badges(sinceWall, sinceLost, sinceTeam, sinceHelp, sinceBook);
        if (result) {
          if (!await this.isCommunityAccountCurrent(account, epoch)) return;
          const sinceMap: Map<string, number> = new Map();
          sinceMap.set('wall', sinceWall);
          sinceMap.set('lost', sinceLost);
          sinceMap.set('team', sinceTeam);
          sinceMap.set('help', sinceHelp);
          sinceMap.set('book', sinceBook);
          const countMap: Map<string, number> = new Map();
          countMap.set('wall', result.wall);
          countMap.set('lost', result.lost);
          countMap.set('team', result.team);
          countMap.set('help', result.help);
          countMap.set('book', result.book);
          for (const key of ['wall', 'lost', 'team', 'help', 'book']) {
            if ((this.communitySeenRevision.get(key) ?? 0) !== (revisionMap.get(key) ?? 0)) continue;
            const since = sinceMap.get(key) ?? 0;
            this.communityCheckedAt.set(key, result.checkedAt);
            // 首次成功取数时，用服务端时间建立账号自己的已读基线。
            if (since <= 0) await storage.setSettingNumber(this.communitySeenKey(account, key), result.checkedAt);
            // 等待落盘期间用户可能打开板块，必须再校验一次代次。
            if ((this.communitySeenRevision.get(key) ?? 0) !== (revisionMap.get(key) ?? 0)) continue;
            this.setCommunityUnread(key, since > 0 ? (countMap.get(key) ?? 0) : 0);
          }
          if (this.communityMessageRevision === messageRevision) {
            this.communityMessageUnread = result.messages;
          }
          this.communityMessagesPolledAt = now;
          return;
        }
      } catch (error) {
        // 新接口尚未部署时回退到旧的分板块接口。
        console.warn(TAG, 'community badges aggregate unavailable, fallback');
      }
      const requests: Promise<void>[] = [];
      for (const key of ['wall', 'lost', 'team', 'help', 'book']) {
        requests.push(this.loadCommunityPostBadge(account, epoch, key));
      }
      if (now - this.communityMessagesPolledAt >= 60_000) {
        this.communityMessagesPolledAt = now;
        requests.push(this.loadCommunityMessageBadge(account, epoch));
      }
      await Promise.all(requests);
    } finally {
      this.communityBadgesLoading = false;
      if (this.communityBadgeRefreshPending) {
        this.communityBadgeRefreshPending = false;
        if (this.communityBadgeTimer !== -1) this.loadCommunityBadges();
      }
    }
  }

  private async isCommunityAccountCurrent(account: string, epoch: number): Promise<boolean> {
    const storage = AppStorage.getInstance();
    return (await storage.getStudentId()).trim() === account && await storage.getIsLogin() &&
      storage.getSessionEpoch() === epoch;
  }

  private communitySeenKey(account: string, key: string): string {
    return 'communityBadgeSeenAt_' + encodeURIComponent(account) + '_' + key;
  }

  private async readCommunitySeen(account: string, key: string): Promise<number> {
    const storageKey = this.communitySeenKey(account, key);
    const persisted = await AppStorage.getInstance().getSettingNumber(storageKey, 0);
    return Math.max(persisted, this.communityLocalSeen.get(storageKey) ?? 0);
  }

  private async loadCommunityPostBadge(account: string, epoch: number, key: string): Promise<void> {
    const storage = AppStorage.getInstance();
    const revision = this.communitySeenRevision.get(key) ?? 0;
    try {
      const storageKey = this.communitySeenKey(account, key);
      const since = await this.readCommunitySeen(account, key);
      const result = await CampusWallApi.postUnreadCount(this.communityTag(key), since > 0 ? since : Date.now());
      if (!await this.isCommunityAccountCurrent(account, epoch) ||
        (this.communitySeenRevision.get(key) ?? 0) !== revision) return;
      this.communityCheckedAt.set(key, result.checkedAt);
      // 首次成功取数时，用服务端时间建立账号自己的已读基线。
      if (since <= 0) await storage.setSettingNumber(storageKey, result.checkedAt);
      if (await this.isCommunityAccountCurrent(account, epoch) &&
        (this.communitySeenRevision.get(key) ?? 0) === revision) {
        this.setCommunityUnread(key, since > 0 ? result.count : 0);
      }
    } catch {
      console.warn(TAG, 'community post count unavailable: ' + key);
    }
  }

  private async loadCommunityMessageBadge(account: string, epoch: number): Promise<void> {
    const revision = this.communityMessageRevision;
    try {
      const result = await CampusWallApi.notificationUnreadCount();
      if (await this.isCommunityAccountCurrent(account, epoch) && this.communityMessageRevision === revision) {
        this.communityMessageUnread = result.count;
      }
    } catch {
      console.warn(TAG, 'community notification count unavailable');
    }
  }

  private setCommunityUnread(key: string, count: number): void {
    const value = Math.max(0, count);
    if (key === 'wall') this.campusWallUnread = value;
    else if (key === 'lost') this.campusLostUnread = value;
    else if (key === 'team') this.campusTeamUnread = value;
    else if (key === 'help') this.campusHelpUnread = value;
    else if (key === 'book') this.campusBookUnread = value;
  }

  private communityKey(title: string): string {
    if (title === '校园墙') return 'wall';
    if (title === '失物招领') return 'lost';
    if (title === '竞赛组队') return 'team';
    if (title === '求助') return 'help';
    if (title === '二手书') return 'book';
    return '';
  }

  private communityTag(key: string): string {
    if (key === 'lost') return 'lost_found';
    if (key === 'book') return 'book_trade';
    return key;
  }

  private communityBadgeCount(item: CardItem): number {
    const key = this.communityKey(item.title);
    if (key === 'wall') return this.campusWallUnread;
    if (key === 'lost') return this.campusLostUnread;
    if (key === 'team') return this.campusTeamUnread;
    if (key === 'help') return this.campusHelpUnread;
    if (key === 'book') return this.campusBookUnread;
    return 0;
  }

  private badgeText(count: number): string {
    return count > 99 ? '99+' : `${count}`;
  }

  private async markCommunitySeen(item: CardItem): Promise<void> {
    const key = this.communityKey(item.title);
    if (!key) return;
    const account = this.communityBadgeAccount;
    const checkedAt = this.communityCheckedAt.get(key) ?? 0;
    this.setCommunityUnread(key, 0);
    if (!account) return;
    const seenAt = checkedAt > 0 ? checkedAt : Date.now();
    const storageKey = this.communitySeenKey(account, key);
    this.communityLocalSeen.set(storageKey, seenAt);
    this.communitySeenRevision.set(key, (this.communitySeenRevision.get(key) ?? 0) + 1);
    const storage = AppStorage.getInstance();
    const epoch = storage.getSessionEpoch();
    try {
      if (await this.isCommunityAccountCurrent(account, epoch)) {
        await storage.setSettingNumber(storageKey, seenAt);
      }
    } catch {
      console.warn(TAG, 'mark community seen failed: ' + key);
    }
  }

  private openCardItem(item: CardItem): void {
    if (this.communityKey(item.title)) this.markCommunitySeen(item);
    this.openHotFeature(item);
  }

  private openCommunityMessages(): void {
    this.communityMessageRevision++;
    this.communityMessagesPolledAt = 0;
    this.communityMessageUnread = 0;
    router.pushUrl({ url: 'pages/campus/CommunityNotificationsPage' });
  }

  private async loadToolLayout(): Promise<void> {
    const storage = AppStorage.getInstance();
    const raw = await storage.getSettingString('toolLayout', '');
    const allTitles: string[] = toolList.map((item: CardItem) => item.title);
    const defaults: string[] = defaultToolTitles;
    if (raw.length === 0) { this.visibleToolTitles = defaults; return; }
    try {
      const saved = JSON.parse(raw) as string[];
      // 只迁移完全等同旧版默认布局的用户；用户手动调整过的布局继续原样保留。
      const isLegacyDefault = saved.length === legacyDefaultToolTitles.length &&
        legacyDefaultToolTitles.every((title: string) => saved.indexOf(title) >= 0);
      const isPreviousDefault = saved.length === previousDefaultToolTitles.length &&
        previousDefaultToolTitles.every((title: string, index: number) => saved[index] === title);
      if (isLegacyDefault || isPreviousDefault) {
        this.visibleToolTitles = defaults;
        await storage.setSettingString('toolLayout', JSON.stringify(defaults));
        return;
      }
      this.visibleToolTitles = allTitles.filter((title: string) => saved.indexOf(title) >= 0)
        .sort((a: string, b: string) => saved.indexOf(a) - saved.indexOf(b));
    } catch { this.visibleToolTitles = defaults; }
  }

  private bannerKey(banner: HomeBanner): string {
    return `${banner.id || 0}-${banner.imageUrl}`;
  }

  /** 只返回图片可用的 banner；全部失败时由 Swiper 显示默认渐变占位。 */
  private visibleBanners(): HomeBanner[] {
    return this.homeBanners.filter((banner: HomeBanner) => {
      if (BannerImageLoader.isPermanentlyFailed(banner.imageUrl)) return false;
      const key = this.bannerKey(banner);
      // 网络加载失败过，但自行下载解码成功：仍然显示，不能一直隐藏。
      return this.failedBannerKeys.indexOf(key) < 0 || this.bannerPixels.has(key);
    });
  }

  private markBannerFailed(banner: HomeBanner): void {
    const key = this.bannerKey(banner);
    if (this.failedBannerKeys.indexOf(key) >= 0) return;
    console.warn(TAG, `banner image load failed: ${banner.imageUrl}`);
    this.failedBannerKeys = this.failedBannerKeys.concat([key]);
  }

  private bannerPixel(banner: HomeBanner): image.PixelMap | undefined {
    const pixel = this.bannerPixels.get(this.bannerKey(banner));
    return pixel && BannerImageLoader.owns(pixel) ? pixel : undefined;
  }

  private bannerSource(banner: HomeBanner): image.PixelMap | Resource {
    return this.bannerPixel(banner) ??
      BannerImageLoader.peek(banner.imageUrl, this.bannerDecodeWidth(), this.bannerDecodeHeight()) ??
      $r('app.media.default_banner');
  }

  private bannerDecodeWidth(): number {
    try {
      const screen = display.getDefaultDisplaySync();
      return Math.max(1, Math.round(screen.width - 32 * screen.densityPixels));
    } catch (error) {
      return 0;
    }
  }

  private bannerDecodeHeight(): number {
    try {
      return Math.max(1, Math.round(150 * display.getDefaultDisplaySync().densityPixels));
    } catch (error) {
      return 0;
    }
  }

  private activeBanner(): HomeBanner | undefined {
    const banners = this.visibleBanners();
    const index = Math.max(0, Math.min(this.bannerIndex, banners.length - 1));
    return banners[index];
  }

  private syncActiveBanner(): void {
    const banner = this.activeBanner();
    const keys: string[] = [];
    if (banner) {
      keys.push(BannerImageLoader.displayKey(banner.imageUrl, this.bannerDecodeWidth(), this.bannerDecodeHeight()));
      const held = this.bannerPixel(banner);
      const heldKey = held ? BannerImageLoader.keyOf(held) : '';
      // 窗口变宽后旧尺寸图仍在显示，必须和新尺寸一起保护，不能被其他下载挤掉。
      if (heldKey.length > 0 && keys.indexOf(heldKey) < 0) keys.push(heldKey);
    }
    BannerImageLoader.setActive(keys);
    this.pruneBannerPixels();
  }

  private pruneBannerPixels(): void {
    const width = this.bannerDecodeWidth();
    const height = this.bannerDecodeHeight();
    const next = new Map<string, image.PixelMap>();
    let changed = false;
    // Swiper 在 onChange 之前就会绘制目标页。保留缓存仍持有的像素给动画使用。
    for (const banner of this.homeBanners) {
      const key = this.bannerKey(banner);
      const pixel = this.bannerPixel(banner) ?? BannerImageLoader.peek(banner.imageUrl, width, height);
      if (!pixel) continue;
      next.set(key, pixel);
      if (this.bannerPixels.get(key) !== pixel) changed = true;
    }
    if (changed || next.size !== this.bannerPixels.size) this.bannerPixels = next;
  }

  private async loadBannerPixels(): Promise<void> {
    const generation = BannerImageLoader.generation();
    if (generation !== this.bannerCacheGeneration) {
      this.bannerCacheGeneration = generation;
      this.bannerPixels = new Map();
      this.failedBannerKeys = [];
      this.pendingBannerKeys.clear();
    }
    this.syncActiveBanner();
    const banner = this.activeBanner();
    if (!banner) return;
    const width = this.bannerDecodeWidth();
    const height = this.bannerDecodeHeight();
    const displayKey = BannerImageLoader.displayKey(banner.imageUrl, width, height);
    const held = this.bannerPixel(banner);
    if (held && BannerImageLoader.keyOf(held) === displayKey) return;
    // 已缓存时同步挂上像素，Swiper 切换动画第一帧就能显示，不再闪占位。
    const cached = BannerImageLoader.peek(banner.imageUrl, width, height);
    if (cached) {
      const nextCached = new Map<string, image.PixelMap>(this.bannerPixels);
      nextCached.set(this.bannerKey(banner), cached);
      this.bannerPixels = nextCached;
      return;
    }
    const key = this.bannerKey(banner);
    if (this.pendingBannerKeys.has(key)) return;
    this.pendingBannerKeys.add(key);
    try {
      const pixel = await BannerImageLoader.load(banner.imageUrl, width, height);
      if (generation !== BannerImageLoader.generation()) return;
      const current = this.activeBanner();
      if (!current || this.bannerKey(current) !== key) return;
      this.pruneBannerPixels();
      if (!this.homeBanners.some((item: HomeBanner) => this.bannerKey(item) === key)) return;
      if (!pixel) {
        this.markBannerFailed(banner);
        if (this.activeBanner()) this.loadBannerPixels();
        return;
      }
      if (!BannerImageLoader.owns(pixel)) return;
      const next = new Map<string, image.PixelMap>(this.bannerPixels);
      next.set(key, pixel);
      this.bannerPixels = next;
      if (this.failedBannerKeys.indexOf(key) >= 0) {
        this.failedBannerKeys = this.failedBannerKeys.filter((value: string) => value !== key);
      }
    } finally {
      if (generation === this.bannerCacheGeneration) this.pendingBannerKeys.delete(key);
    }
  }

  private async loadHomeContent(): Promise<void> {
    try {
      this.failedBannerKeys = [];
      this.bannerPixels = new Map();
      // 每次进入首页都允许重新尝试之前失败的图片（断网恢复后不用重启 App）。
      BannerImageLoader.clearFailures();
      this.homeBanners = await HomeContentApi.banners();
      // 不阻塞公告加载：图片抓取/解码在后台进行，成功后自动替换占位。
      this.loadBannerPixels();
    } catch (error) {
      console.warn(TAG, `load home banners failed: ${JSON.stringify(error)}`);
    }
    try {
      const notices: HomeNotice[] = (await HomeContentApi.notices())
        .filter((item: HomeNotice) => !this.isIosOnlyNotice(item));
      if (notices.length > 0) {
        const latest = notices[notices.length - 1];
        const noticeText = latest.title || latest.content;
        if (noticeText) this.homeNoticeText = `公告：${noticeText}`;
      }
    } catch (error) {
      console.warn(TAG, `load home notices failed: ${JSON.stringify(error)}`);
    }
  }

  private async loadCatVisibility(): Promise<void> {
    this.showCampusCat = await AppStorage.getInstance().getSettingBool('showCampusCat', true);
  }

  private async loadNavigationVisibility(): Promise<void> {
    const s = AppStorage.getInstance();
    this.showVolunteerTab = await s.getSettingBool('navVolunteer', true);
    this.showCampusTab = await s.getSettingBool('navCampus', true);
    if (!this.showVolunteerTab && this.currentTab === TabIndex.VOLUNTEER) this.currentTab = TabIndex.HOME;
    if (!this.showCampusTab && this.currentTab === TabIndex.CAMPUS) this.currentTab = TabIndex.HOME;
  }

  private isIosOnlyNotice(item: HomeNotice): boolean {
    const text = `${item.title || ''} ${item.content || ''}`;
    if (/鸿蒙|harmony/i.test(text)) return false;
    return /\bios\b|iphone|ipad|app\s*store|苹果版|苹果端|苹果用户/i.test(text) && !/安卓|android/i.test(text);
  }

  /** onBackPress — 双击退出 */
  onBackPress(): boolean {
    if (this.currentTab === TabIndex.COURSE && this.courseBackHandler?.()) {
      return true;
    }
    return this.handleExit();
  }

  // ═══════════════════════════════════════════════ 登录校验 + 会话失效═══════════════════════════════════════════════

  /** 教务失效不退出 App，仅在后台尝试恢复。 */
  private async verifyLoginState(): Promise<void> {
    try {
      const valid = await TeachingSessionService.ensureSession(false);
      if (valid) {
        TeachingEvaluationReminder.check(this.getUIContext().getHostContext() as common.UIAbilityContext);
      }
      // Token 有效，后台静默刷新 AppAuth
      this.silentRefreshAppAuth();
    } catch {
      console.error(TAG, 'verifyLoginState error');
    }
  }

  /** 后台静默刷新 AppAuth Token */
  private async silentRefreshAppAuth(): Promise<void> {
    try {
      await ApiService.loginAppAuthFromSavedCredentials(AppStorage.getInstance());
    } catch {
      console.warn(TAG, 'silentRefreshAppAuth error');
    }
  }

  /** 教务会话失效时保留本地数据和 App 登录态。 */
  private onSessionExpired(): void {
    TeachingSessionService.ensureSession(true);
  }

  private async clearLoginState(): Promise<void> {
    try {
      const s = AppStorage.getInstance();
      await s.setToken('');
      await s.setTokenUpdateTime(0);
      await s.setTokenLastUseTime(0);
      await s.setIsLogin(false);
      await s.setMessage('');
    } catch {
      console.error(TAG, 'clearLoginState error');
    }
  }

  /** API 认证失败自动恢复（Token 刷新 + 重试） */
  private async onApiAuthFailure<T>(retryFunc?: () => Promise<T>): Promise<boolean> {
    try {
      const s = AppStorage.getInstance();
      const sid = await s.getStudentId();
      const pwd = await s.getPassword();
      if (!sid || !pwd) return false;
      const restored = await TeachingSessionService.ensureSession(true);
      if (!restored) return false;
      if (retryFunc) await retryFunc();
      return true;
    } catch {
      console.error(TAG, 'onApiAuthFailure');
      return false;
    }
  }

  // ═══════════════════════════════════════════════ Tab 切换 & 双击退出═══════════════════════════════════════════════

  /**
   * 当前可见的底部 Tab（按 Tabs 子节点顺序）。
   * 隐藏志愿者/校园 Tab 后子节点索引会前移，不能直接把子节点 index 当逻辑 TabIndex。
   */
  private visibleTabs(): TabIndex[] {
    const tabs: TabIndex[] = [TabIndex.HOME];
    if (this.showVolunteerTab) tabs.push(TabIndex.VOLUNTEER);
    tabs.push(TabIndex.COURSE);
    if (this.showCampusTab) tabs.push(TabIndex.CAMPUS);
    tabs.push(TabIndex.MINE);
    return tabs;
  }

  private visibleTabIndex(tab: number): number {
    const tabs = this.visibleTabs();
    for (let i = 0; i < tabs.length; i++) {
      if (tabs[i] === tab) return i;
    }
    return 0;
  }

  private tabFromVisibleIndex(index: number): number {
    const tabs = this.visibleTabs();
    return index >= 0 && index < tabs.length ? tabs[index] : TabIndex.HOME;
  }

  private onTabChange(index: number): void {
    const tab = this.tabFromVisibleIndex(index);
    if (tab !== this.currentTab) this.refreshCatEasterEgg();
    this.currentTab = tab;
    console.info(TAG, `tab → ${tab} ${TAB_LABELS[tab] ?? ''}`);
  }

  private switchToTab(tab: TabIndex): void {
    if (tab === this.currentTab) return;
    this.refreshCatEasterEgg();
    this.currentTab = tab;
  }

  private refreshCatEasterEgg(): void {
    // 每次刷新独立抽样：命中 1% 显示猫娘，否则显示普通校园猫。
    this.catGirl = Math.random() < 0.01;
  }

  private handleExit(): boolean {
    const now = Date.now();
    if (now - this.lastBackTime > EXIT_INTERVAL) {
      promptAction.showToast({ message: '再按一次退出程序', duration: 2000 });
      this.lastBackTime = now;
      return true;
    }
    try {
      (getContext(this) as common.UIAbilityContext)?.terminateSelf();
    } catch {
      console.warn(TAG, 'exit error');
    }
    return true;
  }

  private async syncOnForeground(): Promise<void> {
    await this.verifyLoginState();
  }

  /** 导航栏隐藏切换（供子页面回调） */
  private toggleNavBar(hidden: boolean): void {
    this.barHidden = hidden;
  }

  // ═══════════════════════════════════════════════ 预加载 & 同步═══════════════════════════════════════════════

  private preloadAllTabs(): void {
    console.info(TAG, `preload ${TAB_LABELS.length} tabs`);
  }

  // ═══════════════════════════════════════════════ UI 布局 ═══════════════════════════════════════════════

  build() {
    Stack({ alignContent: Alignment.BottomEnd }) {
      Tabs({
        barPosition: BarPosition.End,
        index: this.visibleTabIndex(this.currentTab),
        controller: this.tabsController,
      }) {
        // ── Tab 0：主页 ──
        TabContent() {
          this.HomePage()
        }
        .tabBar(this.TabBarBuilder(TabIndex.HOME))

        // ── Tab 1：志愿者 ──
        if (this.showVolunteerTab) {
          TabContent() { VolunteerPage() }.tabBar(this.TabBarBuilder(TabIndex.VOLUNTEER))
        }

        // ── Tab 2：课表 ──
        TabContent() {
          CoursePage({
            active: this.currentTab === TabIndex.COURSE,
            registerBackHandler: (handler: () => boolean) => { this.courseBackHandler = handler; }
          })
        }
        .tabBar(this.TabBarBuilder(TabIndex.COURSE))

        // ── Tab 3：校园 ──
        if (this.showCampusTab) {
          TabContent() { CampusPage() }.tabBar(this.TabBarBuilder(TabIndex.CAMPUS))
        }

        // ── Tab 4：个人中心 ──
        TabContent() {
          MinePage()
        }
        .tabBar(this.TabBarBuilder(TabIndex.MINE))

      }
      .vertical(false)
      .scrollable(false)
      .barHeight(64)
      .barMode(BarMode.Fixed)
      .shadow({ radius: 4, color: '#0D000000', offsetY: -2 })
      .width('100%')
      .height('100%')
      .onChange((index: number) => {
        this.currentTab = this.tabFromVisibleIndex(index);
        // 底部 Tab 切回首页时，补一次失败轮播图重试（页面不会重新走 onPageShow）。
        if (this.currentTab === TabIndex.HOME && this.homeBanners.length > 0 &&
          this.homeBanners.some((banner: HomeBanner) => !this.bannerPixels.has(this.bannerKey(banner)) &&
            !BannerImageLoader.isPermanentlyFailed(banner.imageUrl))) {
          BannerImageLoader.clearFailures();
          this.loadBannerPixels();
        }
      })
      if (this.currentTab === TabIndex.HOME && this.showCampusCat) {
        Image(this.catGirl
          ? (this.catSleep ? $r('app.media.campus_cat_girl_sleep') : $r('app.media.campus_cat_girl'))
          : (this.catSleep ? $r('app.media.campus_cat_sleep') : $r('app.media.campus_cat')))
          .width(64).height(64).objectFit(ImageFit.Contain)
          .margin({ right: 4, bottom: 66 })
          .zIndex(10)
          .onClick(() => { this.refreshCatEasterEgg(); router.pushUrl({ url: 'pages/campus/CampusCatPage' }); });
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor('#F5F6F8')
  }

  // ═══════════════════════════════════════════════ @Builder ═══════════════════════════════════════════════

  @Builder
  private TabBarBuilder(tab: TabIndex) {
    Column() {
      Image(this.tabIcon(tab))
        .width(24).height(24).objectFit(ImageFit.Contain)
      Text(TAB_LABELS[tab])
        .fontSize(10)
        .fontColor(this.currentTab === tab ? '#1EC98D' : '#999999')
        .margin({ top: 2 })
    }
    .width('100%').height('100%')
    .justifyContent(FlexAlign.Center)
    .alignItems(HorizontalAlign.Center)
  }

  private tabIcon(tab: TabIndex): Resource {
    const map: string[] = [
      this.currentTab === tab ? 'ic_home_checked' : 'ic_home_normal',
      this.currentTab === tab ? 'ic_volunteering_checked' : 'ic_volunteering_normal',
      this.currentTab === tab ? 'ic_course_checked' : 'ic_course_normal',
      this.currentTab === tab ? 'ic_campus_checked' : 'ic_campus_normal',
      this.currentTab === tab ? 'ic_mine_checked' : 'ic_mine_normal',
    ];
    return $r('app.media.' + (map[tab] ?? 'ic_course_normal'));
  }

  /** 热门功能卡片统一跳转 */
  private openHotFeature(item: CardItem): void {
    if (item.onCardClick) {
      item.onCardClick();
      return;
    }
    if (!item.route) {
      promptAction.showToast({ message: `${item.title} 功能开发中`, duration: 2000 });
      return;
    }

    if (item.route === 'pages/common/WebPage') {
      router.pushUrl({
        url: item.route,
        params: { title: item.title, url: item.url ?? '' }
      });
      return;
    }

    router.pushUrl({ url: item.route });
  }

  /** 主页内容 */

  /** 主页内容 */
  @Builder
  private HomePage() {
    Scroll() {
      Column() {
        Row() {
          Text('主页').fontSize(28).fontWeight(FontWeight.Bold).fontColor('#333333')
          Text('HOME').fontSize(18).fontWeight(FontWeight.Bold).fontColor('#666666').margin({ left: 12 })
        }
        // 内容区已有 16vp 留白，标题再内收 12vp，与志愿工时页对齐。
        .width('100%').padding({ left: 12, right: 12, top: 30, bottom: 22 })

        // ── Banner ──
        Swiper() {
          if (this.visibleBanners().length > 0) {
            ForEach(this.visibleBanners(), (banner: HomeBanner) => {
              // 默认 banner 垫底：接口图片还没加载/失败时也不会出现白块。
              Stack() {
                Image($r('app.media.default_banner')).width('100%').height('100%').objectFit(ImageFit.Cover)
                Image(this.bannerSource(banner)).width('100%').height('100%').objectFit(ImageFit.Cover)
                  .onError(() => this.markBannerFailed(banner))
              }.width('100%').height('100%')
            }, (banner: HomeBanner, index: number) => this.bannerKey(banner))
          } else {
            Image($r('app.media.default_banner')).width('100%').height('100%').objectFit(ImageFit.Cover)
          }
        }
        .width('100%')
        .height(150)
        .onChange((index: number) => {
          this.bannerIndex = index;
          this.loadBannerPixels();
        })
        .autoPlay(this.visibleBanners().length > 1)
        .interval(4500)
        .loop(this.visibleBanners().length > 1)
        .borderRadius(16)
        .clip(true)

        // ── 公告栏 ──
        Row() {
          // 使用矢量资源替代 emoji，避免鸿蒙设备缺少 emoji 字体时显示黑方块。
          Image($r('app.media.notifications')).width(20).height(20).objectFit(ImageFit.Contain).margin({ right: 8 })
          Text(this.homeNoticeText).fontSize(13).fontColor('#666666').maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
        }
        .width('100%')
        .padding({
          left: 16,
          right: 16,
          top: 12,
          bottom: 12
        })
        .backgroundColor('#FFFFFF')
        .borderRadius(12)
        .margin({ top: 12 })
        .onClick(() => router.pushUrl({ url: 'pages/main/HomeNoticePage' }))

          // ── 热门功能标题 ──
          Text('热门功能')
            .fontSize(20)
            .fontWeight(FontWeight.Bold)
            .fontColor('#333333')
            .width('100%')
            .textAlign(TextAlign.Start)
            .margin({ top: 24 })

          // ── 成绩查询（通栏） ──
          Column() {
            this.HotWideCard({
              title: '成绩查询',
              desc: '成绩查询 绩点计算 平均绩点',
              bgColor: '#E7F6E9',
              titleColor: '#4CAF50',
              icon: $r('app.media.ic_grade_normal'),
              onCardClick: () => {
                console.info(TAG, '成绩查询卡片点击，准备跳转 GradePage');
                router.pushUrl({ url: 'pages/campus/grade/GradePage' });
              }
            })
          }
          .width('100%')
          .margin({ top: 12 })


          // ── 倒计时跨两行，右侧图书馆与培养方案 ──
          Row() {
            this.HotCountdownCard(hotFuncList[0])
            Column() {
              this.HotSmallCard(hotFuncList[1])
              Column() {
                this.HotSmallCard(hotFuncList[2])
              }
              .margin({ top: 12 })
            }
            .layoutWeight(1)
          }
          .width('100%')
          .margin({ top: 16 })

          Row() {
            Column() {
              this.HotSmallCard(hotFuncList[3])
            }
            .layoutWeight(1)
            .margin({ right: 12 })
            Column() {
              this.HotSmallCard(hotFuncList[4])
            }
            .layoutWeight(1)
          }
            .width('100%')
            .margin({ top: 16 })

          Row() {
            Column() {
              this.HotSmallCard(hotFuncList[6])
            }
            .layoutWeight(1)
            .margin({ right: 12 })
            Column() {
              this.HotSmallCard(hotFuncList[5])
            }
            .layoutWeight(1)
          }
          .width('100%')
          .margin({ top: 16 })

          // ── 校园社区标题 ──
          Row() {
            Text('校园社区').fontSize(20).fontWeight(FontWeight.Bold).fontColor('#333333').layoutWeight(1)
            Row() {
              Image($r('app.media.info')).width(42).height(42).padding(8).backgroundColor('#EEEEEE').borderRadius(21)
                .onClick(() => this.showCommunityRules())
              Stack({ alignContent: Alignment.TopEnd }) {
                Image($r('app.media.notifications'))
                  .width(42)
                  .height(42)
                  .padding(8)
                  .backgroundColor('#EEEEEE')
                  .borderRadius(21)
                if (this.communityMessageUnread > 0) {
                  Text(this.badgeText(this.communityMessageUnread))
                    .fontSize(11)
                    .fontWeight(FontWeight.Bold)
                    .fontColor(Color.White)
                    .textAlign(TextAlign.Center)
                    .constraintSize({ minWidth: 21 })
                    .height(21)
                    .padding({ left: 5, right: 5 })
                    .backgroundColor('#F04444')
                    .borderRadius(11)
                    .translate({ x: 5, y: -5 })
                }
              }
              .width(42)
              .height(42)
              .margin({ left: 10 })
              .onClick(() => this.openCommunityMessages())
            }
          }.width('100%').margin({ top: 24 })

          Grid() {
            ForEach(campusCommunityList, (item: CardItem) => {
              GridItem() { this.CardItem(item) }
            }, (item: CardItem) => item.title)
          }
          .columnsTemplate('1fr 1fr').columnsGap(12).rowsGap(12)
          .width('100%').margin({ top: 12 })

          Column() {
            // ── 小工具标题 ──
            Row() {
              Text('小工具').fontSize(20).fontWeight(FontWeight.Bold).fontColor('#333333').layoutWeight(1)
              Image($r('app.media.edit_tools')).width(42).height(42).padding(8).backgroundColor('#EEEEEE').borderRadius(21)
                .onClick(() => router.pushUrl({ url: 'pages/main/EditToolsPage' }))
            }.width('100%').margin({ top: 24 })

            // ── 小工具网格 ──
            Grid() {
              ForEach(toolList.filter((item: CardItem) => this.visibleToolTitles.indexOf(item.title) >= 0)
                .sort((a: CardItem, b: CardItem) => this.visibleToolTitles.indexOf(a.title) - this.visibleToolTitles.indexOf(b.title)), (item: CardItem) => {
                GridItem() {
                  this.CardItem(item)
                }
              }, (item: CardItem) => item.title)
            }
            .columnsTemplate('1fr 1fr')
            .columnsGap(12)
            .rowsGap(12)
            .width('100%')
            .margin({ top: 12 })

          }.width('100%')

          // ── 底部版权 ──
          Text('领航工作室出品')
            .fontSize(13)
            .fontColor('#BBBBBB')
            .width('100%')
            .textAlign(TextAlign.Center)
            .margin({ top: 24, bottom: 40 })

      }.width('100%').padding({ left: 16, right: 16 }).backgroundColor('#F5F6F8')
    }
    .padding({ bottom: 100 })
  }

  private showCommunityRules(): void {
    promptAction.showDialog({
      title: '校园社区规则',
      message: '1. 遵守法律法规：不发布违法、诈骗、色情、侵权或泄露隐私的内容。\n\n2. 友善交流：禁止人身攻击、歧视、骚扰、引战、刷屏和恶意举报。\n\n3. 请按板块发布真实、准确的信息：不发布广告或重复内容。\n\n4. 谨慎公开联系方式；线下认领、组队和求助时请核实身份，注意人身与财产安全。\n\n5. 违规内容可能被删除，严重违规将限制使用。',
      buttons: [{ text: '知道了', color: '#55D600' }]
    });
  }

    /** 热门功能：通栏成绩卡片 */
    @Builder
    private HotWideCard(item: CardItem) {
      Row() {
        Column() {
          Text(item.title)
            .fontSize(22)
            .fontWeight(FontWeight.Bold)
            .fontColor(item.titleColor)
          Text(item.desc)
            .fontSize(11)
            .fontWeight(FontWeight.Medium)
            .fontColor(item.titleColor)
            .maxLines(1)
            .margin({ top: 6 })
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)
        Image(item.icon)
          .width(128)
          .height(128)
          .objectFit(ImageFit.Contain)
          .translate({ x: 16, y: 20 })
      }
      .width('100%')
      .height(144)
      .padding({ left: 18, right: 4 })
      .backgroundColor(item.bgColor)
      .borderRadius(12)
      .clip(true)
      .alignItems(VerticalAlign.Center)
      .onClick(() => this.openHotFeature(item))
    }

    /** 热门功能：左侧跨两行的倒计时卡片 */
    @Builder
    private HotCountdownCard(item: CardItem) {
      Column() {
        Image(item.icon)
          .width(70)
          .height(70)
          .objectFit(ImageFit.Contain)
        Text(item.title)
          .fontSize(21)
          .fontWeight(FontWeight.Bold)
          .fontColor(item.titleColor)
          .margin({ top: 12 })
        Text(item.desc)
          .fontSize(11)
          .fontColor(item.titleColor)
          .maxLines(1)
          .margin({ top: 4 })
      }
      .layoutWeight(1)
      .height(212)
      .backgroundColor(item.bgColor)
      .borderRadius(12)
      .justifyContent(FlexAlign.Center)
      .alignItems(HorizontalAlign.Center)
      .margin({ right: 12 })
      .onClick(() => this.openHotFeature(item))
    }

    /** 热门功能：两列常规卡片 */
    @Builder
    private HotSmallCard(item: CardItem) {
      Row() {
        Column() {
          Text(item.title)
            .fontSize(18)
            .fontWeight(FontWeight.Bold)
            .fontColor(item.titleColor)
            .maxLines(1)
          Text(item.desc)
            .fontSize(11)
            .fontColor(item.titleColor)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .margin({ top: 5 })
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)
        Image(item.icon)
          .width(54)
          .height(54)
          .objectFit(ImageFit.Contain)
          .margin({ left: 2 })

      }
      .width('100%')
      .height(100)
      .padding({ left: 12, right: 8 })
      .backgroundColor(item.bgColor)
      .borderRadius(12)
      .alignItems(VerticalAlign.Center)
      .onClick(() => this.openHotFeature(item))
    }

    /** 通用卡片组件 */
    @Builder
    private CardItem(item: CardItem) {
      Stack({ alignContent: Alignment.TopEnd }) {
        Row() {
          Column() {
            Text(item.title)
              .fontSize(18)
              .fontWeight(FontWeight.Bold)
              .fontColor(item.titleColor)
            Text(item.desc)
              .fontSize(11)
              .fontColor(item.titleColor)
              .margin({ top: 3 })
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)
          Image(item.icon)
            .width(54)
            .height(54)
            .objectFit(ImageFit.Contain)
            .rotate({ angle: item.rotated ? -45 : 0 })
        }
        .width('100%')
        .height('100%')
        .padding({ left: 12, right: 8, top: 14, bottom: 14 })
        .alignItems(VerticalAlign.Center)

        if (this.communityBadgeCount(item) > 0) {
          Text(this.badgeText(this.communityBadgeCount(item)))
            .fontSize(12)
            .fontWeight(FontWeight.Bold)
            .fontColor(Color.White)
            .textAlign(TextAlign.Center)
            .constraintSize({ minWidth: 24 })
            .height(24)
            .padding({ left: 6, right: 6 })
            .backgroundColor('#F04444')
            .borderRadius(12)
            .margin({ top: 8, right: 8 })
        }
      }
      .width('100%')
      .height(100)
      .backgroundColor(item.bgColor)
      .borderRadius(12)
      .onClick(() => {
        if (item.onCardClick) {
          item.onCardClick();
          return;
        }
        if (item.route) {
          this.openCardItem(item)
        }
      })
    }
  }






