/**
 * HomeworkPage.ets — 作业安排
 *
 * 迁移来源：AndroidWustHelper b1b3787 ui/activity/HomeworkActivity.java
 *           + res/layout/activity_homework.xml
 *
 * 结构：标题栏 / 搜索与筛选 / 统计+平台横栏 / 待办列表 / 详情与平台菜单
 * 数据：本机按学号保存快照，平台 Cookie 由 HomeworkLoginPage 采集后交给导入器。
 */
import router from '@ohos.router';
import { promptAction } from '@kit.ArkUI';
import { HomeworkAccount, HomeworkStore, buildMockSnapshot } from '../../service/HomeworkStore';
import { HomeworkHttp } from '../../net/HomeworkHttp';
import { HomeworkSyncer } from '../../service/HomeworkSyncer';
import {
  HomeworkSnapshot, TaskItem, PlatformSyncState, PlatformSpec,
  HOMEWORK_PLATFORMS, KIND_EXAM,
  findPlatform, findPlatformState, hasSnapshotContent, isExamTask, isTaskOverdue,
  taskCourseKey, taskUniqueKey, formatRemainingDisplay, formatCoarseRefreshTime,
  normalizeSnapshot
} from '../../model/HomeworkModels';

const TAG = 'HomeworkPage';

const ROW_SECTION: number = 0;
const ROW_TASK: number = 1;
const ROW_COURSE: number = 2;
const ROW_EMPTY_TOGGLE: number = 3;

const STATUS_ALL: number = 0;
const STATUS_PENDING: number = 1;
const STATUS_DONE: number = 2;

const KIND_ALL: number = 0;

const COLOR_PRIMARY: Resource = $r('app.color.homework_primary');
const COLOR_SURFACE: Resource = $r('app.color.homework_surface');
const COLOR_INPUT: Resource = $r('app.color.homework_input');
const COLOR_WARN: string = '#F08519';
const COLOR_TEXT: Resource = $r('app.color.homework_text');
const COLOR_TEXT_SECONDARY: Resource = $r('app.color.homework_secondary');
const COLOR_TEXT_TERTIARY: Resource = $r('app.color.homework_tertiary');
const COLOR_DIVIDER: Resource = $r('app.color.homework_divider');

class HomeworkRow {
  type: number = ROW_TASK;
  /** ForEach 的稳定标识：内容变化时必须变化，否则列表项会复用旧内容。 */
  key: string = '';
  label: string = '';
  subLabel: string = '';
  accent: string | Resource = COLOR_PRIMARY;
  task: TaskItem | null = null;
  courseKey: string = '';
  courseName: string = '';
  courseTeacher: string = '';
  courseArchived: boolean = false;
  platformId: string = '';
  pendingCount: number = 0;
  totalCount: number = 0;
  expanded: boolean = false;
}

class CourseGroup {
  key: string = '';
  name: string = '';
  teacher: string = '';
  platformId: string = '';
  archived: boolean = false;
  tasks: TaskItem[] = [];
  pendingCount: number = 0;
}

/** 筛选胶囊：用 @Prop 保证选中态与文案随状态刷新（@Builder 按值传参不会刷新）。 */
@Component
struct HomeworkChip {
  @Prop label: string = '';
  @Prop selected: boolean = false;
  @Prop viewToggle: boolean = false;
  onTapCallback: () => void = () => {
  };

  build() {
    Text(this.label)
      .fontSize(12).height(30).textAlign(TextAlign.Center)
      .fontWeight(this.selected || this.viewToggle ? FontWeight.Bold : FontWeight.Normal)
      .fontColor(this.selected || this.viewToggle ? $r('app.color.homework_accent_text') : COLOR_TEXT_SECONDARY)
      .padding({ left: 11, right: 11 })
      .backgroundColor(this.selected ? $r('app.color.homework_selected') : COLOR_INPUT)
      .borderRadius(16).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
      .onClick(() => this.onTapCallback())
  }
}

@Entry
@Component
struct HomeworkPage {
  /** 演示数据开关：本地联调时可置为 true，仅在没有任何真实快照时生效。 */
  private isUseMockData: boolean = false;

  @State private snapshot: HomeworkSnapshot = new HomeworkSnapshot();
  @State private rows: HomeworkRow[] = [];
  @State private searchQuery: string = '';
  @State private kindFilter: number = KIND_ALL;
  @State private statusFilter: number = STATUS_ALL;
  @State private byCourse: boolean = false;
  @State private expandedKeys: string[] = [];
  @State private showEmptyCourses: boolean = false;
  @State private loading: boolean = true;
  @State private syncing: boolean = false;
  @State private syncText: string = '';
  @State private nowMs: number = Date.now();

  @State private detailVisible: boolean = false;
  @State private detailTask: TaskItem = new TaskItem();

  @State private menuVisible: boolean = false;
  @State private menuPlatformId: string = '';

  @State private chooserVisible: boolean = false;
  @State private confirmVisible: boolean = false;
  @State private confirmPlatformId: string = '';

  private store: HomeworkStore = HomeworkStore.getInstance();
  private account: HomeworkAccount | null = null;
  private showSequence: number = 0;
  private tickTimer: number = -1;
  /** 已经自动展开过的课程，避免用户手动收起后又被重新展开。 */
  private autoExpanded: string[] = [];

  aboutToAppear(): void {
    this.tickTimer = setInterval(() => {
      this.nowMs = Date.now();
    }, 30000);
  }

  aboutToDisappear(): void {
    this.showSequence++;
    if (this.tickTimer !== -1) {
      clearInterval(this.tickTimer);
      this.tickTimer = -1;
    }
  }

  onPageShow(): void {
    this.nowMs = Date.now();
    this.loadLocal();
  }

  private async loadLocal(): Promise<void> {
    const sequence = ++this.showSequence;
    this.loading = true;
    try {
      const account = await this.store.currentAccount();
      let snapshot = account ? await this.store.loadSnapshot(account) : new HomeworkSnapshot();
      if (sequence !== this.showSequence) return;
      this.account = account && this.store.isCurrent(account) ? account : null;
      if (!this.account) snapshot = new HomeworkSnapshot();
      if (!hasSnapshotContent(snapshot) && this.isUseMockData) snapshot = buildMockSnapshot();
      this.snapshot = normalizeSnapshot(snapshot);
      this.rebuildRows();
      const pending = this.account ? this.store.takePendingSync(this.account) : [];
      if (pending.length > 0) await this.syncPlatforms(pending);
    } catch {
      if (sequence === this.showSequence) promptAction.showToast({ message: '读取作业记录失败，请稍后重试' });
    } finally {
      if (sequence === this.showSequence) this.loading = false;
    }
  }

  private activeAccount(): HomeworkAccount | null {
    const account = this.account;
    if (account && this.store.isCurrent(account)) return account;
    promptAction.showToast({ message: '请先登录武科大助手' });
    return null;
  }

  // ═══════════════════════════════ 筛选与行构建 ═══════════════════════════════

  private matchesStatus(task: TaskItem): boolean {
    if (this.statusFilter === STATUS_PENDING) return !task.completed;
    if (this.statusFilter === STATUS_DONE) return task.completed;
    return true;
  }

  private matchesKind(task: TaskItem): boolean {
    if (this.kindFilter === 1) return !isExamTask(task);
    if (this.kindFilter === 2) return isExamTask(task);
    return true;
  }

  private matchesSearch(task: TaskItem, query: string): boolean {
    if (!query) return true;
    const target = `${task.title} ${task.courseName} ${task.teacher} ${task.statusText}`.toLowerCase();
    return target.indexOf(query) >= 0;
  }

  private matchesCourseSearch(group: CourseGroup, query: string): boolean {
    if (!query) return true;
    return `${group.name} ${group.teacher}`.toLowerCase().indexOf(query) >= 0;
  }

  private pendingBucket(task: TaskItem): number {
    if (task.deadlineAtMs > this.nowMs) return 0;
    if (task.deadlineAtMs <= 0 && !isTaskOverdue(task, this.nowMs)) return 1;
    return 2;
  }

  private comparePending(a: TaskItem, b: TaskItem): number {
    const bucketA = this.pendingBucket(a);
    const bucketB = this.pendingBucket(b);
    if (bucketA !== bucketB) return bucketA - bucketB;
    if (bucketA === 0 && a.deadlineAtMs !== b.deadlineAtMs) {
      return a.deadlineAtMs - b.deadlineAtMs;
    }
    if (bucketA === 2 && a.deadlineAtMs !== b.deadlineAtMs) {
      return b.deadlineAtMs - a.deadlineAtMs;
    }
    const courseCompare = a.courseName.localeCompare(b.courseName);
    return courseCompare !== 0 ? courseCompare : a.title.localeCompare(b.title);
  }

  private rebuildRows(): void {
    const query = this.searchQuery.trim().toLowerCase();
    const filtered: TaskItem[] = [];
    for (let i = 0; i < this.snapshot.items.length; i++) {
      const item = this.snapshot.items[i];
      if (!this.matchesStatus(item) || !this.matchesKind(item) || !this.matchesSearch(item, query)) continue;
      filtered.push(item);
    }

    const rows: HomeworkRow[] = [];
    if (this.byCourse) {
      this.buildByCourseRows(rows, filtered, query);
    } else {
      this.buildTimelineRows(rows, filtered);
    }
    this.rows = rows;
  }

  private buildTimelineRows(rows: HomeworkRow[], filtered: TaskItem[]): void {
    const pending: TaskItem[] = [];
    const done: TaskItem[] = [];
    for (let i = 0; i < filtered.length; i++) {
      if (filtered[i].completed) done.push(filtered[i]);
      else pending.push(filtered[i]);
    }
    pending.sort((a: TaskItem, b: TaskItem) => this.comparePending(a, b));
    done.sort((a: TaskItem, b: TaskItem) => {
      const courseCompare = a.courseName.localeCompare(b.courseName);
      return courseCompare !== 0 ? courseCompare : a.title.localeCompare(b.title);
    });

    if (pending.length > 0) {
      rows.push(this.sectionRow('待完成', `${pending.length} 项`, COLOR_WARN));
      for (let i = 0; i < pending.length; i++) rows.push(this.taskRow(pending[i]));
    }
    if (done.length > 0) {
      rows.push(this.sectionRow('已完成', `${done.length} 项`, COLOR_PRIMARY));
      for (let i = 0; i < done.length; i++) rows.push(this.taskRow(done[i]));
    }
  }

  private buildByCourseRows(rows: HomeworkRow[], filtered: TaskItem[], query: string): void {
    const groupMap: Map<string, CourseGroup> = new Map();
    for (let i = 0; i < this.snapshot.courses.length; i++) {
      const course = this.snapshot.courses[i];
      const key = `${course.platformId}:${course.courseId}:${course.clazzId}`;
      if (groupMap.has(key)) continue;
      const group = new CourseGroup();
      group.key = key;
      group.name = course.name || '未命名课程';
      group.teacher = course.teacher;
      group.platformId = course.platformId;
      group.archived = course.archived;
      groupMap.set(key, group);
    }
    for (let i = 0; i < filtered.length; i++) {
      const task = filtered[i];
      const key = taskCourseKey(task);
      let group = groupMap.get(key);
      if (!group) {
        group = new CourseGroup();
        group.key = key;
        group.name = task.courseName || '未命名课程';
        group.teacher = task.teacher;
        group.platformId = task.platformId;
        group.archived = task.courseArchived;
        groupMap.set(key, group);
      }
      group.tasks.push(task);
    }

    const nonEmpty: CourseGroup[] = [];
    const empty: CourseGroup[] = [];
    const allGroups: CourseGroup[] = [];
    groupMap.forEach((group: CourseGroup) => allGroups.push(group));

    for (let i = 0; i < allGroups.length; i++) {
      const group = allGroups[i];
      group.tasks.sort((a: TaskItem, b: TaskItem) => {
        if (a.completed !== b.completed) return a.completed ? 1 : -1;
        if (!a.completed) return this.comparePending(a, b);
        return a.title.localeCompare(b.title);
      });
      let pendingCount = 0;
      for (let j = 0; j < group.tasks.length; j++) {
        if (!group.tasks[j].completed) pendingCount++;
      }
      group.pendingCount = pendingCount;
      if (query && group.tasks.length === 0 && !this.matchesCourseSearch(group, query)) continue;
      if (group.tasks.length === 0) empty.push(group);
      else nonEmpty.push(group);
    }

    nonEmpty.sort((a: CourseGroup, b: CourseGroup) => {
      if (a.archived !== b.archived) return a.archived ? 1 : -1;
      if (a.pendingCount !== b.pendingCount) return b.pendingCount - a.pendingCount;
      return b.tasks.length - a.tasks.length;
    });

    for (let i = 0; i < nonEmpty.length; i++) {
      const group = nonEmpty[i];
      if (this.expandedKeys.indexOf(group.key) < 0 && !group.archived && group.pendingCount > 0 &&
        this.autoExpanded.indexOf(group.key) < 0) {
        this.autoExpanded.push(group.key);
        this.expandedKeys.push(group.key);
      }
      const expanded = query.length > 0 || this.expandedKeys.indexOf(group.key) >= 0;
      rows.push(this.courseRow(group, expanded));
      if (expanded) {
        for (let j = 0; j < group.tasks.length; j++) rows.push(this.taskRow(group.tasks[j]));
      }
    }

    if (empty.length > 0 && this.statusFilter === STATUS_ALL && this.kindFilter === KIND_ALL) {
      if (query) {
        for (let i = 0; i < empty.length; i++) rows.push(this.courseRow(empty[i], false));
      } else {
        const toggle = new HomeworkRow();
        toggle.type = ROW_EMPTY_TOGGLE;
        toggle.key = `toggle-${this.showEmptyCourses ? 1 : 0}-${empty.length}`;
        toggle.label = this.showEmptyCourses ? `收起 ${empty.length} 门无作业课程` : `展开 ${empty.length} 门无作业课程`;
        toggle.expanded = this.showEmptyCourses;
        rows.push(toggle);
        if (this.showEmptyCourses) {
          for (let i = 0; i < empty.length; i++) rows.push(this.courseRow(empty[i], false));
        }
      }
    }
  }

  private sectionRow(label: string, count: string, accent: string | Resource): HomeworkRow {
    const row = new HomeworkRow();
    row.type = ROW_SECTION;
    row.key = `sec-${label}-${count}`;
    row.label = label;
    row.subLabel = count;
    row.accent = accent;
    return row;
  }

  private taskRow(task: TaskItem): HomeworkRow {
    const row = new HomeworkRow();
    row.type = ROW_TASK;
    row.key = `task-${taskUniqueKey(task)}-${task.completed ? 1 : 0}-${task.statusText}`;
    row.task = task;
    return row;
  }

  private courseRow(group: CourseGroup, expanded: boolean): HomeworkRow {
    const row = new HomeworkRow();
    row.type = ROW_COURSE;
    row.key = `course-${group.key}-${expanded ? 1 : 0}-${group.pendingCount}-${group.tasks.length}`;
    row.courseKey = group.key;
    row.courseName = group.name;
    row.courseTeacher = group.teacher;
    row.pendingCount = group.pendingCount;
    row.totalCount = group.tasks.length;
    row.platformId = group.platformId;
    row.courseArchived = group.archived;
    row.expanded = expanded;
    return row;
  }

  // ═══════════════════════════════ 交互 ═══════════════════════════════

  private selectKind(kind: number): void {
    if (this.kindFilter === kind) return;
    this.kindFilter = kind;
    this.rebuildRows();
  }

  private selectStatus(status: number): void {
    this.statusFilter = this.statusFilter === status ? STATUS_ALL : status;
    this.rebuildRows();
  }

  private toggleViewMode(): void {
    this.byCourse = !this.byCourse;
    this.rebuildRows();
  }

  private toggleCourse(key: string): void {
    const index = this.expandedKeys.indexOf(key);
    if (index >= 0) this.expandedKeys.splice(index, 1);
    else this.expandedKeys.push(key);
    this.rebuildRows();
  }

  private platformIcon(platformId: string): Resource {
    const spec = findPlatform(platformId);
    return spec ? spec.icon : $r('app.media.ic_homework');
  }

  private platformName(platformId: string): string {
    const spec = findPlatform(platformId);
    return spec ? spec.name : '作业';
  }

  private platformState(platformId: string): PlatformSyncState | null {
    return findPlatformState(this.snapshot, platformId);
  }

  private pendingTotal(): number {
    let count = 0;
    for (let i = 0; i < this.snapshot.items.length; i++) {
      if (!this.snapshot.items[i].completed) count++;
    }
    return count;
  }

  private doneTotal(): number {
    return this.snapshot.items.length - this.pendingTotal();
  }

  private openDetail(task: TaskItem): void {
    this.detailTask = task;
    this.detailVisible = true;
  }

  private openTaskLink(task: TaskItem): void {
    this.detailVisible = false;
    const spec = findPlatform(task.platformId);
    if (!spec?.supported || !HomeworkHttp.isPlatformUrl(task.detailUrl, task.platformId === 'pta'
      ? 'pintia.cn' : (task.platformId === 'zhihuishu' ? 'zhihuishu.com' : 'chaoxing.com'))) {
      promptAction.showToast({ message: '该条目没有可打开的平台链接', duration: 1800 });
      return;
    }
    if (!this.activeAccount()) return;
    router.pushUrl({
      url: 'pages/homework/HomeworkLoginPage',
      params: { platformId: task.platformId, detailUrl: task.detailUrl, title: task.title }
    });
  }

  private openPlatformMenu(platformId: string): void {
    const spec = findPlatform(platformId);
    if (!spec) return;
    if (!spec.supported) {
      promptAction.showToast({ message: `${spec.name}开发中...`, duration: 1500 });
      return;
    }
    this.menuPlatformId = platformId;
    this.menuVisible = true;
  }

  private launchPlatformLogin(platformId: string): void {
    const spec = findPlatform(platformId);
    if (!spec) return;
    if (!spec.supported && !spec.websiteOnly) {
      promptAction.showToast({ message: `${spec.name}开发中...`, duration: 1500 });
      return;
    }
    if (!this.activeAccount()) return;
    this.menuVisible = false;
    this.chooserVisible = false;
    router.pushUrl({
      url: 'pages/homework/HomeworkLoginPage',
      params: { platformId: platformId }
    });
  }

  private async syncPlatforms(platformIds: string[]): Promise<void> {
    if (platformIds.length === 0) {
      this.chooserVisible = true;
      return;
    }
    const account = this.activeAccount();
    if (!account) return;
    if (this.syncing) {
      platformIds.forEach((id: string): void => this.store.queueSync(account, id));
      return;
    }
    this.syncing = true;
    this.syncText = '正在准备同步...';
    try {
      const result = await HomeworkSyncer.sync(account, platformIds, (text: string) => {
        if (this.store.isCurrent(account)) this.syncText = text;
      });
      if (!this.store.isCurrent(account)) return;
      this.snapshot = result.snapshot;
      this.rebuildRows();
      if (result.message) promptAction.showToast({ message: result.message, duration: 2400 });
      if (result.reloginPlatformId) this.launchPlatformLogin(result.reloginPlatformId);
    } catch {
      if (this.store.isCurrent(account)) promptAction.showToast({ message: '同步失败，请稍后重试' });
    } finally {
      this.syncing = false;
      if (this.store.isCurrent(account)) {
        const queued = this.store.takePendingSync(account);
        if (queued.length > 0) await this.syncPlatforms(queued);
      }
    }
  }

  private async quickSync(): Promise<void> {
    if (this.syncing) {
      promptAction.showToast({ message: '正在更新中，请稍候', duration: 1500 });
      return;
    }
    const account = this.activeAccount();
    if (!account) return;
    const ready: string[] = [];
    const connectedWithoutAuth: string[] = [];
    for (let i = 0; i < HOMEWORK_PLATFORMS.length; i++) {
      const spec = HOMEWORK_PLATFORMS[i];
      if (!spec.supported) continue;
      const cookies = await this.store.loadCookies(account, spec.id).catch(() => {
        promptAction.showToast({ message: '读取平台登录凭据失败，请重新登录该平台' });
        return {} as Record<string, string>;
      });
      if (!this.store.isCurrent(account)) return;
      if (this.store.hasRequiredCookies(spec.requiredCookies, cookies)) {
        ready.push(spec.id);
      } else {
        const state = this.platformState(spec.id);
        if (state && state.connected) connectedWithoutAuth.push(spec.id);
      }
    }
    if (ready.length > 0) {
      await this.syncPlatforms(ready);
    } else if (connectedWithoutAuth.length === 1) {
      await this.launchPlatformLogin(connectedWithoutAuth[0]);
    } else {
      this.chooserVisible = true;
    }
  }

  private async confirmClear(): Promise<void> {
    const platformId = this.confirmPlatformId;
    this.confirmVisible = false;
    const account = this.activeAccount();
    if (!account || this.syncing) return;
    try {
      const snapshot = await this.store.clearPlatform(account, platformId);
      if (!this.store.isCurrent(account)) return;
      this.snapshot = snapshot;
      this.autoExpanded = [];
      this.expandedKeys = [];
      this.rebuildRows();
      promptAction.showToast({ message: `已清除${this.platformName(platformId)}作业安排数据`, duration: 1800 });
    } catch {
      promptAction.showToast({ message: '清除失败，请重试' });
    }
  }

  // ═══════════════════════════════ 视图 ═══════════════════════════════

  @Builder
  private headerBar() {
    Row() {
      Row() {
        Image($r('app.media.ic_arrow_left')).width(24).height(24).objectFit(ImageFit.Contain).fillColor(Color.White)
      }.width(48).height('100%').justifyContent(FlexAlign.Center).margin({ left: 4 })
      .accessibilityText('返回').onClick(() => router.back())
      Text('作业安排').fontSize(18).fontWeight(FontWeight.Bold).fontColor(Color.White)
        .layoutWeight(1).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
      if (this.syncing) {
        Row() {
          LoadingProgress().width(16).height(16).color(Color.White)
          Text('同步中…').fontSize(14).fontColor(Color.White).margin({ left: 6 })
        }.padding({ left: 12, right: 16 })
      } else {
        Text('同步刷新').fontSize(14).fontColor(Color.White).height('100%').textAlign(TextAlign.Center)
          .constraintSize({ minWidth: 76 }).padding({ left: 12, right: 16 })
          .onClick(() => this.quickSync())
      }
    }.width('100%').height(56).backgroundColor($r('app.color.homework_toolbar'))
  }

  private onPlatformTap(spec: PlatformSpec): void {
    if (spec.websiteOnly) {
      this.launchPlatformLogin(spec.id);
      return;
    }
    if (!spec.supported) {
      promptAction.showToast({ message: `${spec.name}开发中...`, duration: 1500 });
      return;
    }
    const state = this.platformState(spec.id);
    const account = this.activeAccount();
    if (!account) return;
    this.store.loadCookies(account, spec.id).then((cookies) => {
      if (!this.store.isCurrent(account)) return;
      const hasCookies = this.store.hasRequiredCookies(spec.requiredCookies, cookies);
      if ((!state || !state.connected) && !hasCookies) {
        this.launchPlatformLogin(spec.id);
      } else {
        this.openPlatformMenu(spec.id);
      }
    }).catch(() => {
      if (this.store.isCurrent(account)) this.launchPlatformLogin(spec.id);
    });
  }

  @Builder
  private searchBlock() {
    Column() {
      Row() {
        Image($r('app.media.search')).width(18).height(18).objectFit(ImageFit.Contain)
          .fillColor(COLOR_TEXT_TERTIARY)
        TextInput({ text: this.searchQuery, placeholder: '搜索课程、作业、考试或教师' })
          .layoutWeight(1).height('100%').fontSize(13).placeholderFont({ size: 13 })
          .fontColor(COLOR_TEXT).placeholderColor(COLOR_TEXT_TERTIARY)
          .backgroundColor(Color.Transparent).padding({ left: 8, right: 4 })
          .onChange((value: string) => {
            this.searchQuery = value;
            this.rebuildRows();
          })
        if (this.searchQuery.length > 0) {
          Text('✕').fontSize(16).fontColor(COLOR_TEXT_TERTIARY).width(28).height(28)
            .textAlign(TextAlign.Center).accessibilityText('清除搜索')
            .onClick(() => {
              this.searchQuery = '';
              this.rebuildRows();
            })
        }
      }
      .width('100%').height(40).padding({ left: 12, right: 8 })
      .backgroundColor(COLOR_INPUT).borderRadius(12).border({ width: 1, color: COLOR_DIVIDER })

      Row({ space: 6 }) {
        HomeworkChip({ label: `全部 ${this.kindCount(KIND_ALL)}`, selected: this.kindFilter === KIND_ALL,
          onTapCallback: () => this.selectKind(KIND_ALL) })
        HomeworkChip({ label: `作业 ${this.kindCount(1)}`, selected: this.kindFilter === 1,
          onTapCallback: () => this.selectKind(1) })
        HomeworkChip({ label: `考试 ${this.kindCount(2)}`, selected: this.kindFilter === 2,
          onTapCallback: () => this.selectKind(2) })
        Blank()
        HomeworkChip({
          label: this.byCourse ? '按课程分组' : '按待办排序',
          viewToggle: true,
          onTapCallback: () => this.toggleViewMode()
        })
      }.width('100%').margin({ top: 8 }).alignItems(VerticalAlign.Center)
    }
    .width('100%').padding({ left: 12, right: 12, top: 10, bottom: 10 })
    .backgroundColor(COLOR_SURFACE)
  }

  private kindCount(kind: number): number {
    return this.snapshot.items.filter((item: TaskItem) =>
      this.matchesStatus(item) && (kind === KIND_ALL || isExamTask(item) === (kind === 2))).length;
  }

  @Builder
  private statCard() {
    Column() {
      Row() {
        Row().width(6).height(6).borderRadius(3)
          .backgroundColor(this.pendingTotal() > 0 ? COLOR_WARN : COLOR_TEXT_TERTIARY)
        Text('待完成').fontSize(12).fontColor(this.statusFilter === STATUS_PENDING ? COLOR_WARN : COLOR_TEXT_SECONDARY)
          .layoutWeight(1).margin({ left: 5 }).maxLines(1)
        Text(`${this.pendingTotal()}`).fontSize(13).fontWeight(FontWeight.Bold)
          .fontColor(this.pendingTotal() > 0 ? COLOR_WARN : COLOR_TEXT_TERTIARY)
      }
      .width('100%').padding({ top: 2, bottom: 2, left: 5, right: 5 })
      .backgroundColor(this.statusFilter === STATUS_PENDING ? '#FDF0E3' : Color.Transparent)
      .borderRadius(7)
      .onClick(() => this.selectStatus(STATUS_PENDING))

      Row() {
        Row().width(6).height(6).borderRadius(3).backgroundColor(COLOR_PRIMARY)
        Text('已完成').fontSize(12).fontColor(this.statusFilter === STATUS_DONE ? COLOR_PRIMARY : COLOR_TEXT_SECONDARY)
          .layoutWeight(1).margin({ left: 5 }).maxLines(1)
        Text(`${this.doneTotal()}`).fontSize(13).fontWeight(FontWeight.Bold).fontColor(COLOR_TEXT)
      }
      .width('100%').padding({ top: 2, bottom: 2, left: 5, right: 5 }).margin({ top: 2 })
      .backgroundColor(this.statusFilter === STATUS_DONE ? $r('app.color.homework_selected') : Color.Transparent)
      .borderRadius(7)
      .onClick(() => this.selectStatus(STATUS_DONE))
    }
    .width(116).padding({ left: 7, right: 7, top: 5, bottom: 5 }).backgroundColor(COLOR_SURFACE).borderRadius(12)
    .border({ width: 1, color: this.statusFilter === STATUS_ALL ? COLOR_DIVIDER : COLOR_PRIMARY })
    .onClick(() => {
      this.statusFilter = STATUS_ALL;
      this.rebuildRows();
    })
  }

  private isPlatformConnected(platformId: string): boolean {
    const state = this.platformState(platformId);
    return state !== null && state.connected;
  }

  private platformStatusText(spec: PlatformSpec): string {
    if (!spec.supported) return spec.subtitle;
    const state = this.platformState(spec.id);
    if (state && state.connected) return formatCoarseRefreshTime(state.lastSyncAt, this.nowMs);
    return '点击登录';
  }

  @Builder
  private railBar() {
    Scroll() {
      Row() {
        this.statCard()
        Row().width(1).height(36).backgroundColor(COLOR_DIVIDER).margin({ left: 6, right: 10 })
        ForEach(HOMEWORK_PLATFORMS, (spec: PlatformSpec) => {
          Row() {
            Column() {
              Row() {
                Image(spec.icon).width(32).height(32).objectFit(ImageFit.Contain)
                Column() {
                  Text(spec.name).fontSize(13).fontWeight(FontWeight.Bold)
                    .fontColor(this.isPlatformConnected(spec.id) ? spec.textColor : COLOR_TEXT).maxLines(1)
                  Text(this.platformStatusText(spec)).fontSize(11)
                    .fontColor(this.isPlatformConnected(spec.id) ? spec.textColor : COLOR_TEXT_SECONDARY)
                    .maxLines(1).margin({ top: 2 })
                }.alignItems(HorizontalAlign.Start).margin({ left: 8 })
              }.alignItems(VerticalAlign.Center)
            }
            .padding({ left: 10, right: 12, top: 8, bottom: 8 })
            .backgroundColor(this.isPlatformConnected(spec.id) ? spec.softColor : COLOR_SURFACE)
            .borderRadius(12)
            .border({ width: 1, color: this.isPlatformConnected(spec.id) ? spec.primaryColor : COLOR_DIVIDER })
            .opacity(spec.supported || spec.websiteOnly ? 1 : 0.88)
            .onClick(() => this.onPlatformTap(spec))
          }.margin({ right: 8 })
        }, (spec: PlatformSpec) => spec.id)
      }.padding({ left: 12, right: 12 })
    }
    .scrollable(ScrollDirection.Horizontal)
    .scrollBar(BarState.Off)
    .width('100%')
    .padding({ top: 10, bottom: 6 })
  }

  @Builder
  private sectionView(row: HomeworkRow) {
    Row() {
      Row().width(3.5).height(14).borderRadius(2).backgroundColor(row.accent)
      Text(row.label).fontSize(13).fontWeight(FontWeight.Bold).fontColor(COLOR_TEXT).margin({ left: 8 }).layoutWeight(1)
      Text(row.subLabel).fontSize(12).fontColor(COLOR_TEXT_TERTIARY).margin({ left: 8 })
    }.width('100%').padding({ left: 4, right: 4, top: 14, bottom: 4 }).alignItems(VerticalAlign.Center)
  }

  @Builder
  private taskView(task: TaskItem) {
    Row() {
      Column() {
        Text(task.title).fontSize(15).fontWeight(FontWeight.Bold)
          .fontColor(task.completed ? COLOR_TEXT_TERTIARY : COLOR_TEXT)
          .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
        Row() {
          Image(this.platformIcon(task.platformId)).width(15).height(15).objectFit(ImageFit.Contain)
          Text(isExamTask(task) ? '考试' : '作业').fontSize(11).fontWeight(FontWeight.Bold)
            .fontColor(isExamTask(task) ? '#B80810' : COLOR_TEXT_SECONDARY)
            .backgroundColor(isExamTask(task) ? '#FDECEC' : COLOR_INPUT)
            .borderRadius(5).padding({ left: 5, right: 5, top: 1, bottom: 1 }).margin({ left: 6 })
          Text(`${task.courseName}${task.teacher ? ` · ${task.teacher}` : ''}`)
            .fontSize(12).fontColor(COLOR_TEXT_TERTIARY).layoutWeight(1)
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).margin({ left: 6 })
        }.width('100%').margin({ top: 6 }).alignItems(VerticalAlign.Center)
      }.layoutWeight(1).alignItems(HorizontalAlign.Start).margin({ right: 10 })
      Column({ space: 4 }) {
          Text(this.remainingText(task)).fontSize(12)
            .fontColor(task.completed ? COLOR_TEXT_TERTIARY : (isTaskOverdue(task, this.nowMs) ? '#E5484D' : COLOR_WARN))
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          Text(task.statusText || '未知').fontSize(11).fontWeight(FontWeight.Medium)
            .fontColor(task.completed ? $r('app.color.homework_accent_text') :
              (isTaskOverdue(task, this.nowMs) ? '#B80810' : COLOR_TEXT_SECONDARY))
            .backgroundColor(task.completed ? $r('app.color.homework_selected') :
              (isTaskOverdue(task, this.nowMs) ? '#FDECEC' : COLOR_INPUT))
            .borderRadius(12).padding({ left: 8, right: 8, top: 3, bottom: 3 })
      }.constraintSize({ maxWidth: '42%' }).alignItems(HorizontalAlign.End)
    }
    .width('100%').padding({ left: 14, right: 14, top: 12, bottom: 12 })
    .backgroundColor(COLOR_SURFACE).borderRadius(12).margin({ top: 5, bottom: 3 })
    .border({ width: 1, color: COLOR_DIVIDER })
    .onClick(() => this.openDetail(task))
  }

  private remainingText(task: TaskItem): string {
    if (task.completed) return task.timeText ? task.timeText : '已完成';
    return formatRemainingDisplay(task, this.nowMs);
  }

  @Builder
  private courseHeaderView(row: HomeworkRow) {
    Row() {
      Image(this.platformIcon(row.platformId)).width(28).height(28).objectFit(ImageFit.Contain)
      Column() {
        Text(row.courseName).fontSize(15).fontWeight(FontWeight.Bold).fontColor(COLOR_TEXT)
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(`${row.courseTeacher ? `${row.courseTeacher} · ` : ''}${row.totalCount} 项${row.courseArchived ? ' · 已结束' : ''}`)
          .fontSize(12).fontColor(COLOR_TEXT_TERTIARY).maxLines(1)
      }.layoutWeight(1).alignItems(HorizontalAlign.Start).margin({ left: 8 })
      if (row.pendingCount > 0) {
        Text(`待办 ${row.pendingCount}`).fontSize(12).fontWeight(FontWeight.Bold).fontColor(COLOR_WARN)
          .backgroundColor('#FDF0E3').borderRadius(8).padding({ left: 7, right: 7, top: 2, bottom: 2 })
      }
      Image($r('app.media.ic_arrow_left')).width(20).height(20).fillColor(COLOR_TEXT_TERTIARY)
        .rotate({ angle: row.expanded ? 90 : 270 }).margin({ left: 6 })
        .accessibilityText(row.expanded ? '收起课程' : '展开课程')
    }
    .width('100%').padding(12)
    .backgroundColor(COLOR_SURFACE).borderRadius(12).margin({ top: 8, bottom: 2 })
    .border({ width: 1, color: COLOR_DIVIDER })
    .onClick(() => this.toggleCourse(row.courseKey))
  }

  @Builder
  private emptyToggleView(row: HomeworkRow) {
    Text(row.label).fontSize(14).fontColor(COLOR_TEXT_SECONDARY)
      .width('100%').textAlign(TextAlign.Center)
      .padding({ top: 14, bottom: 14 })
      .onClick(() => {
        this.showEmptyCourses = !this.showEmptyCourses;
        this.rebuildRows();
      })
  }

  @Builder
  private rowView(row: HomeworkRow) {
    if (row.type === ROW_SECTION) {
      this.sectionView(row)
    } else if (row.type === ROW_TASK && row.task) {
      this.taskView(row.task)
    } else if (row.type === ROW_COURSE) {
      this.courseHeaderView(row)
    } else if (row.type === ROW_EMPTY_TOGGLE) {
      this.emptyToggleView(row)
    }
  }

  @Builder
  private emptyState() {
    Column() {
      Image($r('app.media.ic_platform_chaoxing')).width(52).height(52).objectFit(ImageFit.Contain)
      Text(hasSnapshotContent(this.snapshot) ? '当前筛选条件下暂无内容' : '还没有课程作业')
        .fontSize(16).fontWeight(FontWeight.Bold).fontColor(COLOR_TEXT).margin({ top: 12 })
      Text(hasSnapshotContent(this.snapshot)
        ? '试试点击上方卡片切换筛选状态，或清空搜索关键词。'
        : '选择支持的学习平台登录后，会自动获取全部课程作业与考试，并保存记录以便下次打开直接查看。')
        .fontSize(13).fontColor(COLOR_TEXT_SECONDARY).textAlign(TextAlign.Center)
        .margin({ top: 6 })
      if (!hasSnapshotContent(this.snapshot)) {
        Text('登录学习平台').fontSize(14).fontWeight(FontWeight.Bold).fontColor(Color.White)
          .height(40).textAlign(TextAlign.Center).padding({ left: 22, right: 22 })
          .backgroundColor($r('app.color.homework_toolbar')).borderRadius(20).margin({ top: 16 })
          .onClick(() => { this.chooserVisible = true; })
      }
    }
    .width('100%').padding(24)
    .backgroundColor(COLOR_SURFACE).borderRadius(12).border({ width: 1, color: COLOR_DIVIDER })
  }

  @Builder
  private syncOverlay() {
    Column() {
      Column() {
        LoadingProgress().width(44).height(44).color(COLOR_PRIMARY)
        Text(this.syncText || '加载中...').fontSize(15).fontColor(COLOR_TEXT_SECONDARY)
          .margin({ top: 14 }).textAlign(TextAlign.Center).maxLines(2)
      }
      .padding({ left: 26, right: 26, top: 24, bottom: 24 })
      .backgroundColor(COLOR_SURFACE).borderRadius(16).width(260)
    }
    .width('100%').height('100%').backgroundColor('#66000000')
    .justifyContent(FlexAlign.Center).alignItems(HorizontalAlign.Center)
    .onClick(() => { /* 同步中禁止点击穿透 */ })
  }

  @Builder
  private detailOverlay() {
    Column() {
      Column() {
        Text(this.detailTask.title).fontSize(19).fontWeight(FontWeight.Bold).fontColor(COLOR_TEXT)
          .width('100%').maxLines(3)
        Row() {
          Image(this.platformIcon(this.detailTask.platformId)).width(16).height(16).objectFit(ImageFit.Contain)
          Text(this.platformName(this.detailTask.platformId)).fontSize(13).fontColor(COLOR_TEXT_SECONDARY)
            .margin({ left: 5 })
          Text(isExamTask(this.detailTask) ? '考试' : '作业').fontSize(11).fontWeight(FontWeight.Bold)
            .fontColor(COLOR_TEXT_SECONDARY).backgroundColor('#F2F3F5').borderRadius(5)
            .padding({ left: 5, right: 5, top: 1, bottom: 1 }).margin({ left: 8 })
        }.width('100%').margin({ top: 10 }).alignItems(VerticalAlign.Center)

        this.detailLine('课程', this.detailTask.courseName || '--')
        if (this.detailTask.teacher) this.detailLine('教师', this.detailTask.teacher)
        this.detailLine('状态', this.detailTask.statusText || '未知')
        this.detailLine('时间', this.remainingText(this.detailTask))
        if (this.detailTask.courseArchived) this.detailLine('课程', '已结束课程')

        Row() {
          Text('关闭').fontSize(16).fontColor(COLOR_TEXT_SECONDARY).layoutWeight(1).textAlign(TextAlign.Center)
            .padding({ top: 12, bottom: 12 }).onClick(() => { this.detailVisible = false; })
          Divider().vertical(true).height(22).color(COLOR_DIVIDER)
          Text('在平台中打开').fontSize(16).fontWeight(FontWeight.Bold).fontColor(COLOR_PRIMARY)
            .layoutWeight(1).textAlign(TextAlign.Center).padding({ top: 12, bottom: 12 })
            .onClick(() => this.openTaskLink(this.detailTask))
        }.width('100%').margin({ top: 18 })
      }
      .width('86%').padding({ left: 22, right: 22, top: 22, bottom: 8 })
      .backgroundColor(COLOR_SURFACE).borderRadius(18)
    }
    .width('100%').height('100%').backgroundColor('#66000000')
    .justifyContent(FlexAlign.Center).alignItems(HorizontalAlign.Center)
    .onClick(() => { this.detailVisible = false; })
  }

  @Builder
  private detailLine(label: string, value: string) {
    Row() {
      Text(label).fontSize(14).fontColor(COLOR_TEXT_TERTIARY).width(52)
      Text(value).fontSize(14).fontColor(COLOR_TEXT).layoutWeight(1).maxLines(2)
    }.width('100%').margin({ top: 12 }).alignItems(VerticalAlign.Top)
  }

  @Builder
  private menuOverlay() {
    Column() {
      Column() {
        Row() {
          Image(this.platformIcon(this.menuPlatformId)).width(30).height(30).objectFit(ImageFit.Contain)
          Column() {
            Text(this.platformName(this.menuPlatformId)).fontSize(17).fontWeight(FontWeight.Bold).fontColor(COLOR_TEXT)
            Text(this.menuSubtitle()).fontSize(13).fontColor(COLOR_TEXT_SECONDARY)
          }.alignItems(HorizontalAlign.Start).margin({ left: 10 })
        }.width('100%').alignItems(VerticalAlign.Center)

        Text('立即同步').fontSize(16).fontWeight(FontWeight.Medium).fontColor(COLOR_TEXT)
          .width('100%').textAlign(TextAlign.Center).padding({ top: 14, bottom: 14 })
          .onClick(() => {
            this.menuVisible = false;
            this.syncPlatforms([this.menuPlatformId]);
          })
        Divider().color(COLOR_DIVIDER)
        Text('重新登录').fontSize(16).fontWeight(FontWeight.Medium).fontColor(COLOR_TEXT)
          .width('100%').textAlign(TextAlign.Center).padding({ top: 14, bottom: 14 })
          .onClick(() => { this.launchPlatformLogin(this.menuPlatformId); })
        Divider().color(COLOR_DIVIDER)
        Text(`清除已保存的${this.platformName(this.menuPlatformId)}记录`).fontSize(16).fontColor('#E5484D')
          .width('100%').textAlign(TextAlign.Center).padding({ top: 14, bottom: 14 })
          .onClick(() => {
            this.confirmPlatformId = this.menuPlatformId;
            this.menuVisible = false;
            this.confirmVisible = true;
          })
        Divider().color(COLOR_DIVIDER)
        Text('取消').fontSize(16).fontColor(COLOR_TEXT_SECONDARY)
          .width('100%').textAlign(TextAlign.Center).padding({ top: 14, bottom: 14 })
          .onClick(() => { this.menuVisible = false; })
      }
      .width('84%').padding({ left: 20, right: 20, top: 20, bottom: 6 })
      .backgroundColor(COLOR_SURFACE).borderRadius(18)
    }
    .width('100%').height('100%').backgroundColor('#66000000')
    .justifyContent(FlexAlign.Center).alignItems(HorizontalAlign.Center)
    .onClick(() => { this.menuVisible = false; })
  }

  private menuSubtitle(): string {
    const state = this.platformState(this.menuPlatformId);
    if (state && state.connected) {
      return `上次同步 ${formatCoarseRefreshTime(state.lastSyncAt, this.nowMs)}`;
    }
    return '已登录';
  }

  @Builder
  private chooserOverlay() {
    Column() {
      Column() {
        Text('选择学习平台').fontSize(19).fontWeight(FontWeight.Bold).fontColor(COLOR_TEXT).width('100%')
        Text('登录后自动导入课程作业与考试，Cookie 只保存在本机。')
          .fontSize(13).fontColor(COLOR_TEXT_SECONDARY).width('100%').margin({ top: 6 })

        Column() {
          ForEach(HOMEWORK_PLATFORMS.filter((spec: PlatformSpec) => spec.supported),
            (spec: PlatformSpec) => {
              Row() {
                Image(spec.icon).width(30).height(30).objectFit(ImageFit.Contain)
                Column() {
                  Text(spec.name).fontSize(16).fontWeight(FontWeight.Bold).fontColor(COLOR_TEXT)
                  Text(spec.subtitle).fontSize(12).fontColor(COLOR_TEXT_SECONDARY)
                }.layoutWeight(1).alignItems(HorizontalAlign.Start).margin({ left: 10 })
                Text(this.isPlatformConnected(spec.id) ? '重新登录' : '去登录')
                  .fontSize(13).fontWeight(FontWeight.Bold).fontColor(spec.textColor)
                  .backgroundColor(spec.softColor).borderRadius(10)
                  .padding({ left: 10, right: 10, top: 5, bottom: 5 })
              }
              .width('100%').padding({ top: 12, bottom: 12 })
              .onClick(() => this.launchPlatformLogin(spec.id))
            }, (spec: PlatformSpec) => spec.id)
        }.width('100%').margin({ top: 8 })

        Text('取消').fontSize(16).fontColor(COLOR_TEXT_SECONDARY).width('100%')
          .textAlign(TextAlign.Center).padding({ top: 14, bottom: 8 })
          .onClick(() => { this.chooserVisible = false; })
      }
      .width('86%').padding({ left: 22, right: 22, top: 22, bottom: 8 })
      .backgroundColor(COLOR_SURFACE).borderRadius(18)
    }
    .width('100%').height('100%').backgroundColor('#66000000')
    .justifyContent(FlexAlign.Center).alignItems(HorizontalAlign.Center)
    .onClick(() => { this.chooserVisible = false; })
  }

  @Builder
  private confirmOverlay() {
    Column() {
      Column() {
        Text(`清除${this.platformName(this.confirmPlatformId)}记录`).fontSize(19)
          .fontWeight(FontWeight.Bold).fontColor(COLOR_TEXT).width('100%')
        Text(`清除后将移除已保存的${this.platformName(this.confirmPlatformId)}课程与作业记录，之后可随时重新登录获取。是否继续？`)
          .fontSize(15).fontColor(COLOR_TEXT_SECONDARY).width('100%').margin({ top: 10 })
        Row() {
          Text('取消').fontSize(16).fontColor(COLOR_TEXT_SECONDARY).layoutWeight(1).textAlign(TextAlign.Center)
            .padding({ top: 14, bottom: 10 }).onClick(() => { this.confirmVisible = false; })
          Text('确认清除').fontSize(16).fontWeight(FontWeight.Bold).fontColor('#E5484D')
            .layoutWeight(1).textAlign(TextAlign.Center).padding({ top: 14, bottom: 10 })
            .onClick(() => this.confirmClear())
        }.width('100%').margin({ top: 16 })
      }
      .width('84%').padding({ left: 22, right: 22, top: 22, bottom: 6 })
      .backgroundColor(COLOR_SURFACE).borderRadius(18)
    }
    .width('100%').height('100%').backgroundColor('#66000000')
    .justifyContent(FlexAlign.Center).alignItems(HorizontalAlign.Center)
  }

  build() {
    Stack() {
      Column() {
        this.headerBar()
        this.searchBlock()
        Divider().color(COLOR_DIVIDER).strokeWidth(1)
        if (this.loading) {
          Column() {
            LoadingProgress().width(42).height(42).color(COLOR_PRIMARY)
            Text('正在读取作业安排…').fontSize(15).fontColor(COLOR_TEXT_SECONDARY).margin({ top: 14 })
          }.layoutWeight(1).width('100%').justifyContent(FlexAlign.Center)
        } else if (this.rows.length === 0) {
          this.railBar()
          Stack() {
            Scroll() {
              Column() { this.emptyState() }.width('100%').padding({ left: 28, right: 28 })
            }.width('100%').scrollBar(BarState.Off)
          }.layoutWeight(1).width('100%').alignContent(Alignment.Center)
        } else {
          List() {
            ListItem() { this.railBar() }
            ForEach(this.rows, (row: HomeworkRow) => {
              ListItem() { this.rowView(row) }
                .padding({ left: 12, right: 12 })
            }, (row: HomeworkRow) => row.key)
          }
          .layoutWeight(1).width('100%')
          .padding({ bottom: 24 })
          .scrollBar(BarState.Off)
        }
      }.width('100%').height('100%').backgroundColor($r('app.color.homework_background'))

      if (this.syncing) this.syncOverlay()
      if (this.detailVisible) this.detailOverlay()
      if (this.menuVisible) this.menuOverlay()
      if (this.chooserVisible) this.chooserOverlay()
      if (this.confirmVisible) this.confirmOverlay()
    }.width('100%').height('100%')
  }
}
