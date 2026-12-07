/**
 * 小组件设置页。
 *
 * 与 EntryFormAbility 共用 WidgetPrefs / WidgetData：
 *  - 设置：切换卡片内容类型、编辑倒计时、同步考试倒计时
 *  - 刷新：重新生成数据并刷新所有已添加的卡片
 *  - 添加：在系统小组件管理页打开指定卡片
 *  - 外观：自定义背景（选图 + 2:1 裁剪）、主题（滚轮选择）、背景不透明度
 */
import { promptAction, router } from '@kit.ArkUI';
import { formBindingData, formInfo, formProvider } from '@kit.FormKit';
import { common, ConfigurationConstant } from '@kit.AbilityKit';
import { photoAccessHelper } from '@kit.MediaLibraryKit';
import { image } from '@kit.ImageKit';
import { fileIo } from '@kit.CoreFileKit';
import { AppStorage as PreferencesStorage } from '../../store/AppStorage';
import { CountdownApi, CountdownItem } from '../../net/CountdownApi';
import { WeeklyWidgetCarousel } from '../../widget/WeeklyWidgetCarousel';
import { DailyWidgetCarousel } from '../../widget/DailyWidgetCarousel';
import { CountdownWidgetCarousel } from '../../widget/CountdownWidgetCarousel';
import { QuickWidgetContent } from '../../widget/QuickWidgetContent';
import {
  WidgetCountdownItem,
  WidgetData,
  WidgetPrefs,
  WidgetSnapshot,
  WidgetAppearance,
  WIDGET_MODE_COUNTDOWN,
  WIDGET_MODE_DAILY,
  WIDGET_MODE_WEEKLY,
  WIDGET_MODE_QUICK,
  WIDGET_THEME_DARK,
  WIDGET_THEME_LIGHT,
  WIDGET_THEME_SYSTEM,
  DEFAULT_BACKGROUND_OPACITY
} from '../../widget/WidgetData';

const TAG = 'WidgetSettingsPage';
const WIDGET_TABS: string[] = ['倒计时', '每日课表', '每周课表', '快捷功能'];
const TAB_MODES: string[] = [WIDGET_MODE_COUNTDOWN, WIDGET_MODE_DAILY, WIDGET_MODE_WEEKLY, WIDGET_MODE_QUICK];
const THEME_LABELS: string[] = ['跟随系统', '简洁白', '主题黑'];
const THEME_VALUES: string[] = [WIDGET_THEME_SYSTEM, WIDGET_THEME_LIGHT, WIDGET_THEME_DARK];
const BUNDLE_NAME = 'wust.linghang.wusthelper';
// 卡片默认 4:2，裁剪框按 2:1 显示。
const CROP_WIDTH = 300;
const CROP_HEIGHT = 150;
const TITLE_COLORS: string[] = ['#111111', '#FFFFFF', '#666666', '#2F80ED', '#20C997', '#F2994A', '#E5484D', '#9B51E0', '#00A6A6', '#8D6E63'];

@Entry
@Component
struct WidgetSettingsPage {
  @State private selectedTab: number = 0;
  @State private helpOpen: boolean = false;
  @State private addOpen: boolean = false;
  @State private countdownTitle: string = '';
  @State private countdownDate: string = '';
  @State private countdowns: WidgetCountdownItem[] = [];
  @State private examCountdowns: WidgetCountdownItem[] = [];
  @State private snapshot: WidgetSnapshot | null = null;
  @State private accent: string = '#61A5FA';
  @State private publishedCount: number = 0;
  @State private busy: boolean = false;

  // 外观：背景 / 不透明度 / 主题
  @State private backgroundPath: string = '';
  @State private backgroundOpacity: number = DEFAULT_BACKGROUND_OPACITY;
  @State private theme: string = WIDGET_THEME_SYSTEM;
  @State private titleColor: string = '';
  @State private titleColorOpen: boolean = false;
  @State private titleColorInput: string = '';
  private opacitySaveTimer: number = -1;

  // 裁剪器
  @State private showingCropper: boolean = false;
  @State private cropImageUri: string = '';
  @State private cropImageWidth: number = 0;
  @State private cropImageHeight: number = 0;
  @State private cropScale: number = 1;
  @State private cropOffsetX: number = 0;
  @State private cropOffsetY: number = 0;
  @State private cropperBusy: boolean = false;
  private leavingRoot: boolean = false;
  private cropStartOffsetX: number = 0;
  private cropStartOffsetY: number = 0;
  // 考试同步串行执行：旧学期保存尚未结束时，新学期同步会排在它后面。
  private examSyncChain: Promise<void> = Promise.resolve();
  // 卡片刷新排队执行：同步完成时若恰好正在刷新，会等这次结束后再刷一次。
  private refreshChain: Promise<void> = Promise.resolve();

  aboutToAppear(): void {
    const params = router.getParams() as Record<string, boolean> | undefined;
    if (params?.addCountdown || AppStorage.get<boolean>('addCountdownOnLaunch')) {
      AppStorage.delete('addCountdownOnLaunch');
      this.addOpen = true;
    }
    this.loadSettings().then(() => { if (params?.chooseTheme) this.pickTheme(); });
    this.refreshPublishedCount();
  }

  aboutToDisappear(): void {
    if (this.opacitySaveTimer !== -1) {
      clearTimeout(this.opacitySaveTimer);
      this.opacitySaveTimer = -1;
    }
  }

  private leaveSettings(): void {
    if (Number(router.getLength()) > 1) {
      router.back();
      return;
    }
    // 桌面卡片冷启动时直接加载设置页，此时路由栈没有上一页。
    if (this.leavingRoot) return;
    this.leavingRoot = true;
    router.replaceUrl({ url: 'pages/splash/LaunchPage' }).catch((error: Error) => {
      this.leavingRoot = false;
      console.warn(TAG, 'return from widget settings failed', error.message);
      promptAction.showToast({ message: '暂时无法返回，请重试' });
    });
  }

  onBackPress(): boolean {
    if (Number(router.getLength()) > 1) return false;
    this.leaveSettings();
    return true;
  }

  private async loadSettings(): Promise<void> {
    const storage = PreferencesStorage.getInstance();
    const mode = await WidgetPrefs.getMode(storage);
    this.selectedTab = mode === WIDGET_MODE_DAILY ? 1 : (mode === WIDGET_MODE_WEEKLY ? 2 : (mode === WIDGET_MODE_QUICK ? 3 : 0));
    this.accent = await WidgetPrefs.getAccent(storage);
    this.countdowns = await WidgetPrefs.getCountdowns(storage);
    const sid = (await storage.getStudentId()).trim();
    let cachedTerm = (await storage.getSemester()).trim();
    if (!cachedTerm) cachedTerm = (await storage.getSelectSemester()).trim();
    this.examCountdowns = await WidgetPrefs.getExamCountdowns(storage, sid, cachedTerm);
    await this.loadAppearance();
    this.snapshot = await WidgetData.build(storage, this.systemDark());
    // 后台同步一次考试倒计时，失败不影响页面。
    this.syncExamCountdowns(false);
  }

  private currentMode(): string {
    return TAB_MODES[this.selectedTab] || WIDGET_MODE_COUNTDOWN;
  }

  private currentAppearance(): WidgetAppearance {
    return {
      theme: this.theme,
      background: this.backgroundPath,
      opacity: this.backgroundOpacity,
      titleColor: this.titleColor
    };
  }

  private async loadAppearance(): Promise<void> {
    const appearance = await WidgetPrefs.getAppearance(PreferencesStorage.getInstance(), this.currentMode());
    this.theme = appearance.theme;
    this.backgroundPath = appearance.background;
    this.backgroundOpacity = appearance.opacity;
    this.titleColor = appearance.titleColor;
  }

  private async saveAppearance(refresh: boolean = true): Promise<void> {
    await WidgetPrefs.setAppearance(PreferencesStorage.getInstance(), this.currentMode(), this.currentAppearance());
    if (refresh) await this.refreshWidgets(false);
  }

  private systemDark(): boolean {
    try {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
      return context.config?.colorMode === ConfigurationConstant.ColorMode.COLOR_MODE_DARK;
    } catch {
      return false;
    }
  }

  /** 串行执行考试同步：旧学期的保存不会和新学期交错覆盖。 */
  private syncExamCountdowns(toast: boolean): Promise<void> {
    const run = this.examSyncChain.then((): Promise<void> => this.syncExamCountdownsInternal(toast));
    this.examSyncChain = run.then((): void => undefined, (): void => undefined);
    return run;
  }

  /** 从教务同步考试安排，写进卡片数据源。 */
  private async syncExamCountdownsInternal(toast: boolean): Promise<void> {
    const storage = PreferencesStorage.getInstance();
    try {
      // 同步期间可能切账号或切学期：先记住发起同步的账号与学期，回来后再校验。
      const sid = (await storage.getStudentId()).trim();
      let term = await storage.getSemester();
      if (!term) term = await storage.getSelectSemester();
      const exams: CountdownItem[] = await CountdownApi.listExams(term);
      if ((await storage.getStudentId()).trim() !== sid) {
        console.warn(TAG, 'account changed while syncing exams, drop result');
        return;
      }
      let currentTerm = await storage.getSemester();
      if (!currentTerm) currentTerm = await storage.getSelectSemester();
      if (currentTerm !== term) {
        console.warn(TAG, 'semester changed while syncing exams, drop stale result');
        return;
      }
      const items: WidgetCountdownItem[] = [];
      for (let i = 0; i < exams.length; i++) {
        const exam = exams[i];
        if (!exam.name || !exam.time) continue;
        const detailParts: string[] = [];
        if (exam.examType) detailParts.push(exam.examType);
        if (exam.location) detailParts.push(exam.location);
        if (exam.seatNumber) detailParts.push(`座位 ${exam.seatNumber}`);
        items.push({ title: exam.name, date: exam.time, detail: detailParts.join(' · ') });
      }
      // 落盘前再校验一次：避免“旧学期数据正在保存时切学期”把新学期覆盖掉。
      let termBeforeSave = await storage.getSemester();
      if (!termBeforeSave) termBeforeSave = await storage.getSelectSemester();
      if (termBeforeSave !== term || (await storage.getStudentId()).trim() !== sid) {
        console.warn(TAG, 'term/account changed before saving exams, drop result');
        return;
      }
      await WidgetPrefs.setExamCountdowns(storage, items, sid, term);
      this.examCountdowns = items;
      // 数据变了要把已发布的桌面卡片和预览一起刷新，否则卡片不会立即更新。
      await this.refreshWidgets(false);
      if (toast) {
        promptAction.showToast({ message: items.length > 0 ? `已同步 ${items.length} 场考试` : '暂未查到考试安排', duration: 1800 });
      }
    } catch (error) {
      console.warn(TAG, `sync exams failed: ${JSON.stringify(error)}`);
      if (toast) {
        promptAction.showToast({ message: '考试安排同步失败，请稍后重试', duration: 1800 });
      }
    }
  }

  private async refreshPublishedCount(): Promise<void> {
    try {
      const infos: formInfo.RunningFormInfo[] = await formProvider.getPublishedRunningFormInfos();
      this.publishedCount = infos.length;
    } catch (error) {
      console.warn(TAG, `get published forms failed: ${JSON.stringify(error)}`);
      this.publishedCount = 0;
    }
  }

  /** 重新生成卡片数据并刷新所有已添加的卡片；刷新排队执行，不会丢掉期间的新请求。 */
  private refreshWidgets(showToast: boolean = true): Promise<void> {
    const run = this.refreshChain.then((): Promise<void> => this.refreshWidgetsInternal(showToast));
    this.refreshChain = run.then((): void => undefined, (): void => undefined);
    return run;
  }

  private async refreshWidgetsInternal(showToast: boolean = true): Promise<void> {
    this.busy = true;
    const storage = PreferencesStorage.getInstance();
    const epoch = storage.getSessionEpoch();
    try {
      const previewMode = TAB_MODES[this.selectedTab];
      await this.refreshPreview(storage, previewMode);
      if (!storage.isSessionCurrent(epoch)) return;
      const defaultMode = previewMode === WIDGET_MODE_QUICK ? await WidgetPrefs.getMode(storage) : previewMode;
      const infos: formInfo.RunningFormInfo[] = await formProvider.getPublishedRunningFormInfos();
      this.publishedCount = infos.length;
      if (infos.length === 0) {
        if (showToast) {
          promptAction.showToast({ message: '还没有添加小组件，请先点“添加小组件”', duration: 2200 });
        }
        return;
      }
      let updated = 0;
      for (let i = 0; i < infos.length; i++) {
        try {
          // 每个桌面卡片按自己的类型刷新：不能统一用预览的 snapshot，否则周课表和倒计时会刷成同一种。
          const formMode = (await storage.getSettingString(
            `widgetFormMode_${infos[i].formId}`, '')).trim();
          const mode = formMode.length > 0 ? formMode : defaultMode;
          const snapshot = await WidgetData.build(storage, this.systemDark(), mode, infos[i].formId);
          if (!storage.isSessionCurrent(epoch)) return;
          const data = formBindingData.createFormBindingData(snapshot);
          await formProvider.updateForm(infos[i].formId, data);
          updated++;
        } catch (error) {
          console.warn(TAG, `update form ${infos[i].formId} failed: ${JSON.stringify(error)}`);
        }
      }
      if (showToast) {
        promptAction.showToast({ message: `已刷新 ${updated} 个小组件`, duration: 1800 });
      }
    } catch (error) {
      console.warn(TAG, `refresh widgets failed: ${JSON.stringify(error)}`);
      if (showToast) {
        promptAction.showToast({ message: '刷新小组件失败，请稍后重试', duration: 1800 });
      }
    } finally {
      this.busy = false;
    }
  }

  private async refreshPreview(storage: PreferencesStorage, mode: string): Promise<void> {
    const epoch = storage.getSessionEpoch();
    const snapshot = await WidgetData.build(storage, this.systemDark(), mode);
    if (storage.isSessionCurrent(epoch) && TAB_MODES[this.selectedTab] === mode) this.snapshot = snapshot;
  }

  private async selectTab(index: number): Promise<void> {
    this.selectedTab = index;
    const storage = PreferencesStorage.getInstance();
    const mode = TAB_MODES[index];
    await this.loadAppearance();
    if (mode === WIDGET_MODE_QUICK) {
      await this.refreshPreview(storage, mode);
      return;
    }
    await WidgetPrefs.setMode(storage, mode);
    await this.refreshWidgets(false);
  }

  private async selectAccent(color: string): Promise<void> {
    this.accent = color;
    await WidgetPrefs.setAccent(PreferencesStorage.getInstance(), color);
    await this.refreshWidgets(false);
  }

  private openAddWidget(formName: string, dimension: formInfo.FormDimension): void {
    try {
      formProvider.openFormManager({
        bundleName: BUNDLE_NAME,
        moduleName: 'entry',
        abilityName: 'EntryFormAbility',
        parameters: {
          'ohos.extra.param.key.form_name': formName,
          'ohos.extra.param.key.form_dimension': dimension,
          'ohos.extra.param.key.module_name': 'entry'
        }
      });
      // 管理页关闭后用户可能已经添加了卡片，延迟同步一次数量。
      setTimeout(() => this.refreshPublishedCount(), 1500);
    } catch (error) {
      console.warn(TAG, `open form manager failed: ${JSON.stringify(error)}`);
      promptAction.showToast({ message: '无法打开卡片添加页，请长按桌面空白处手动添加', duration: 2600 });
    }
  }

  // ── 外观：主题 / 背景 / 不透明度 ──

  private themeIndexValue(): number {
    const index = THEME_VALUES.indexOf(this.theme);
    return index >= 0 ? index : 0;
  }

  private themeLabel(): string {
    return THEME_LABELS[this.themeIndexValue()];
  }

  private pickTheme(): void {
    TextPickerDialog.show({
      range: THEME_LABELS,
      selected: this.themeIndexValue(),
      onAccept: (result: TextPickerResult) => {
        const index = result.index as number;
        const value = THEME_VALUES[index];
        if (!value) return;
        this.theme = value;
        // 与 Android 一致：切换主题时恢复该主题的默认外观。
        this.backgroundPath = '';
        this.titleColor = '';
        this.backgroundOpacity = this.isDarkTheme(value) ? 0.98 : 0.72;
        this.saveAppearance();
      }
    });
  }

  private isDarkTheme(theme: string): boolean {
    return theme === WIDGET_THEME_DARK || (theme === WIDGET_THEME_SYSTEM && this.systemDark());
  }

  private themeColors(): string[] {
    return this.isDarkTheme(this.theme) ? ['#1C1C1E', '#FFFFFF', '#B9BDC6'] : ['#FFFFFF', '#111111', '#666666'];
  }

  private titleColorValue(): string {
    return this.titleColor || this.themeColors()[1];
  }


  private async chooseBackground(): Promise<void> {
    try {
      const options = new photoAccessHelper.PhotoSelectOptions();
      options.MIMEType = photoAccessHelper.PhotoViewMIMETypes.IMAGE_TYPE;
      options.maxSelectNumber = 1;
      const picker = new photoAccessHelper.PhotoViewPicker();
      const result = await picker.select(options);
      if (!result.photoUris || result.photoUris.length === 0) return;
      this.cropImageUri = result.photoUris[0];
      await this.loadCropImageSize(this.cropImageUri);
      this.resetCrop();
      this.showingCropper = true;
    } catch (error) {
      console.warn(TAG, `choose background failed: ${JSON.stringify(error)}`);
      promptAction.showToast({ message: '选择图片失败', duration: 1500 });
    }
  }

  private async loadCropImageSize(uri: string): Promise<void> {
    try {
      const source = image.createImageSource(uri);
      const info = await source.getImageInfo();
      this.cropImageWidth = info.size.width;
      this.cropImageHeight = info.size.height;
      source.release();
    } catch (error) {
      console.warn(TAG, `read background size failed: ${JSON.stringify(error)}`);
      this.cropImageWidth = 0;
      this.cropImageHeight = 0;
    }
  }

  private resetCrop(): void {
    this.cropScale = 1;
    this.cropOffsetX = 0;
    this.cropOffsetY = 0;
  }

  private cancelCrop(): void {
    this.showingCropper = false;
    this.cropImageUri = '';
    this.resetCrop();
  }

  /** Cover 填充后图片的基础宽高，按 2:1 裁剪框计算。 */
  private cropBaseWidth(): number {
    if (this.cropImageWidth <= 0 || this.cropImageHeight <= 0) return CROP_WIDTH;
    return CROP_WIDTH * Math.max(1, this.cropImageWidth / this.cropImageHeight);
  }

  private cropBaseHeight(): number {
    if (this.cropImageWidth <= 0 || this.cropImageHeight <= 0) return CROP_HEIGHT;
    return CROP_HEIGHT * Math.max(1, this.cropImageHeight / this.cropImageWidth);
  }

  private cropPanLimitX(): number {
    return Math.max(0, (this.cropBaseWidth() * this.cropScale - CROP_WIDTH) / 2);
  }

  private cropPanLimitY(): number {
    return Math.max(0, (this.cropBaseHeight() * this.cropScale - CROP_HEIGHT) / 2);
  }

  private applyCropPan(offsetX: number, offsetY: number): void {
    const limitX = this.cropPanLimitX();
    const limitY = this.cropPanLimitY();
    this.cropOffsetX = Math.min(limitX, Math.max(-limitX, this.cropStartOffsetX + offsetX));
    this.cropOffsetY = Math.min(limitY, Math.max(-limitY, this.cropStartOffsetY + offsetY));
  }

  private applyCropScale(scale: number): void {
    this.cropScale = Math.min(4, Math.max(1, scale));
    const limitX = this.cropPanLimitX();
    const limitY = this.cropPanLimitY();
    this.cropOffsetX = Math.min(limitX, Math.max(-limitX, this.cropOffsetX));
    this.cropOffsetY = Math.min(limitY, Math.max(-limitY, this.cropOffsetY));
  }

  private async confirmCrop(): Promise<void> {
    if (!this.cropImageUri || this.cropperBusy) return;
    this.cropperBusy = true;
    try {
      const snapshot = await this.getUIContext().getComponentSnapshot().get('widgetCropBox');
      this.showingCropper = false;
      const packer = image.createImagePacker();
      const options: image.PackingOption = { format: 'image/jpeg', quality: 92 };
      const buffer = await packer.packing(snapshot, options);
      const context = getContext(this) as common.UIAbilityContext;
      const path = `${context.filesDir}/widget_bg_${this.currentMode()}.jpg`;
      const file = fileIo.openSync(path, fileIo.OpenMode.CREATE | fileIo.OpenMode.WRITE_ONLY | fileIo.OpenMode.TRUNC);
      try {
        fileIo.writeSync(file.fd, buffer);
      } finally {
        fileIo.closeSync(file);
      }
      const stored = `file://${path}`;
      this.backgroundPath = stored;
      await this.saveAppearance();
      promptAction.showToast({ message: '背景已更新', duration: 1500 });
    } catch (error) {
      console.warn(TAG, `set background failed: ${JSON.stringify(error)}`);
      promptAction.showToast({ message: '设置背景失败，请重试', duration: 1500 });
    } finally {
      this.cropperBusy = false;
      this.cropImageUri = '';
      this.resetCrop();
    }
  }

  private async clearBackground(): Promise<void> {
    const oldPath = this.backgroundPath;
    this.backgroundPath = '';
    await this.saveAppearance();
    // 只删除当前模式生成的文件，旧版共享 widget_bg.jpg 不能误删。
    const modeFile = `widget_bg_${this.currentMode()}.jpg`;
    if (oldPath.indexOf(modeFile) >= 0) {
      try {
        const context = getContext(this) as common.UIAbilityContext;
        fileIo.unlinkSync(`${context.filesDir}/${modeFile}`);
      } catch (error) {
        console.warn(TAG, 'remove widget background failed');
      }
    }
  }

  private changeOpacity(value: number): void {
    this.backgroundOpacity = Math.min(1, Math.max(0.2, value));
    if (this.opacitySaveTimer !== -1) clearTimeout(this.opacitySaveTimer);
    // 拖动结束 250ms 后再落盘，避免每一帧都刷新桌面卡片。
    this.opacitySaveTimer = setTimeout(() => {
      this.opacitySaveTimer = -1;
      this.saveAppearance();
    }, 250);
  }

  private pickTitleColor(color: string): void {
    this.titleColor = color;
    this.titleColorOpen = false;
    // 选色后固定为当前明暗主题，避免系统切换覆盖用户选择。
    this.theme = this.isDarkTheme(this.theme) ? WIDGET_THEME_DARK : WIDGET_THEME_LIGHT;
    this.saveAppearance();
  }

  private openTitleColor(): void {
    this.titleColorInput = this.titleColorValue();
    this.titleColorOpen = true;
  }

  private applyTitleColorInput(): void {
    const color = this.titleColorInput.trim().toUpperCase();
    if (!/^#[0-9A-F]{6}$/.test(color)) {
      promptAction.showToast({ message: '请输入 #RRGGBB 格式的颜色', duration: 1800 });
      return;
    }
    this.pickTitleColor(color);
  }

  private pickDate(): void {
    const today = new Date();
    const oneYearLater = new Date(today.getFullYear() + 2, today.getMonth(), today.getDate());
    DatePickerDialog.show({
      start: today,
      end: oneYearLater,
      selected: today,
      onDateAccept: (value: Date) => {
        const month = value.getMonth() + 1;
        const day = value.getDate();
        this.countdownDate = `${value.getFullYear()}-${month < 10 ? '0' + month : month}-${day < 10 ? '0' + day : day}`;
      }
    });
  }

  private async addCountdown(): Promise<void> {
    const title = this.countdownTitle.trim();
    if (title.length === 0) {
      promptAction.showToast({ message: '请填写倒计时名称', duration: 1600 });
      return;
    }
    if (!/^\d{4}-\d{2}-\d{2}$/.test(this.countdownDate)) {
      promptAction.showToast({ message: '请选择目标日期', duration: 1600 });
      return;
    }
    const items: WidgetCountdownItem[] = [];
    for (let i = 0; i < this.countdowns.length; i++) items.push(this.countdowns[i]);
    items.push({ title, date: this.countdownDate, startedOn: WidgetData.formatDate(new Date()) });
    await WidgetPrefs.setCountdowns(PreferencesStorage.getInstance(), items);
    this.countdowns = items;
    this.countdownTitle = '';
    this.countdownDate = '';
    this.addOpen = false;
    await this.refreshWidgets(false);
    promptAction.showToast({ message: '已添加倒计时', duration: 1600 });
  }

  private async removeCountdown(index: number): Promise<void> {
    const items: WidgetCountdownItem[] = [];
    for (let i = 0; i < this.countdowns.length; i++) {
      if (i !== index) items.push(this.countdowns[i]);
    }
    await WidgetPrefs.setCountdowns(PreferencesStorage.getInstance(), items);
    this.countdowns = items;
    await this.refreshWidgets(false);
  }

  private backgroundSource(): string {
    return this.backgroundPath;
  }

  @Builder
  private appearanceRow(title: string, value: string, showArrow: boolean, action: () => void) {
    Row() {
      Text(title).fontSize(16).fontColor('#222222').layoutWeight(1)
      if (value.length > 0) {
        Text(value).fontSize(14).fontColor('#999999').margin({ right: 6 })
      }
      if (showArrow) {
        Image($r('app.media.ic_arrow_right')).width(18).height(18).fillColor('#BBBBBB')
      }
    }
    .width('100%')
    .height(54)
    .padding({ left: 16, right: 16 })
    .onClick(action)
  }

  @Builder
  private colorAppearanceRow(title: string, value: string, color: string, action: () => void) {
    Row() {
      Text(title).fontSize(16).fontColor('#222222').layoutWeight(1)
      Text(value).fontSize(13).fontColor('#999999').margin({ right: 8 })
      Row().width(24).height(24).borderRadius(7).backgroundColor(color)
        .border({ width: 1, color: '#E4E4E4' }).margin({ right: 8 })
      Image($r('app.media.ic_arrow_right')).width(18).height(18).fillColor('#BBBBBB')
    }
    .width('100%').height(54).padding({ left: 16, right: 16 })
    .onClick(action)
  }

  @Builder
  private titleColorPicker() {
    Column()
      .width('100%').height('100%').backgroundColor('#66000000')
      .onClick(() => { this.titleColorOpen = false; })

    Column() {
      Text('标题颜色').fontSize(22).fontWeight(FontWeight.Bold).fontColor('#333333')
        .width('100%').textAlign(TextAlign.Center).margin({ bottom: 16 })
      Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.SpaceBetween }) {
        ForEach(TITLE_COLORS, (color: string) => {
          Row()
            .width(42).height(42).borderRadius(11).backgroundColor(color)
            .border({ width: this.titleColor === color ? 3 : 1,
              color: this.titleColor === color ? '#20C997' : '#E4E4E4' })
            .margin({ bottom: 10 })
            .onClick(() => { this.pickTitleColor(color); })
        }, (color: string) => color)
      }.width('100%')
      Row({ space: 8 }) {
        TextInput({ text: this.titleColorInput, placeholder: '#RRGGBB' })
          .layoutWeight(1).height(44).enableAutoFill(false)
          .onChange((value: string) => { this.titleColorInput = value; })
        Button('应用').height(44).fontSize(15).fontColor(Color.White)
          .backgroundColor('#20C997').borderRadius(8)
          .onClick(() => { this.applyTitleColorInput(); })
      }.width('100%').margin({ top: 8 })
      Button('取消').width('100%').height(44).fontSize(16).fontColor('#666666')
        .backgroundColor('#F0F0F0').borderRadius(8).margin({ top: 12 })
        .onClick(() => { this.titleColorOpen = false; })
    }
    .width('82%').padding(22).backgroundColor('#FFFFFF').borderRadius(20)
  }

  @Builder
  private previewCard() {
    Stack() {
      Row().width('100%').height('100%').backgroundColor(this.themeColors()[0])
      if (this.backgroundPath.length > 0) {
        Image(this.backgroundSource())
          .width('100%').height('100%').objectFit(ImageFit.Cover)
          .opacity(this.backgroundPath.length > 0 ? 1 : this.backgroundOpacity)
      }
      Column() {
        if (this.selectedTab === 2) {
          Row() {
            Blank()
            Image($r('app.media.setting')).width(24).height(24).fillColor(this.themeColors()[2])
              .onClick(() => { this.addOpen = true; })
            Image($r('app.media.refresh')).width(24).height(24).fillColor(this.themeColors()[2])
              .margin({ left: 8, right: 8 })
              .onClick(() => { this.refreshWidgets(true); })
            Image($r('app.media.add')).width(24).height(24).fillColor(this.themeColors()[2])
              .onClick(() => { this.addOpen = true; })
          }
          .width('100%')
          .height(36)
        }

        if (this.selectedTab === 1) {
          DailyWidgetCarousel({
            dateText: this.snapshot?.title ?? '',
            weekText: this.snapshot?.dailyWeekday ?? '',
            courses: this.snapshot?.dailyCourses ?? '',
            emptyText: this.snapshot?.subtitle ?? '正在加载数据…',
            accent: this.accent,
            textColor: this.themeColors()[1],
            subColor: this.themeColors()[2],
            titleColor: this.titleColorValue(),
            onSettings: () => { this.helpOpen = true; },
            onRefresh: () => { this.refreshWidgets(true); }
          })
        } else if (this.selectedTab === 2) {
          WeeklyWidgetCarousel({
            pagesJson: this.snapshot?.weeklyPages ?? '',
            currentWeek: this.snapshot?.weeklyCurrentWeek ?? 1,
            title: this.snapshot?.title ?? '周课表',
            courses: this.snapshot?.weeklyCourses ?? '',
            campus: this.snapshot?.campus ?? '黄家湖校区',
            subtitle: this.snapshot?.subtitle ?? '正在加载数据…',
            textColor: this.themeColors()[1],
            subColor: this.themeColors()[2],
            titleColor: this.titleColorValue()
          }).layoutWeight(1)
        } else if (TAB_MODES[this.selectedTab] === WIDGET_MODE_QUICK) {
          QuickWidgetContent({
            title: this.snapshot && this.snapshot.mode === WIDGET_MODE_QUICK ? this.snapshot.title : '电量',
            subtitle: this.snapshot && this.snapshot.mode === WIDGET_MODE_QUICK ? this.snapshot.subtitle : '—',
            accent: this.accent,
            textColor: this.themeColors()[1],
            titleColor: this.titleColorValue(),
            onSettings: () => { this.helpOpen = true; }
          })
        } else {
          CountdownWidgetCarousel({
            slides: this.snapshot?.countdownSlides ?? '',
            emptyText: this.snapshot?.subtitle ?? '正在加载数据…',
            accent: this.accent,
            textColor: this.themeColors()[1],
            subColor: this.themeColors()[2],
            titleColor: this.titleColorValue(),
            onSettings: () => { this.helpOpen = true; },
            onRefresh: () => { this.refreshWidgets(true); },
            onAdd: () => { this.addOpen = true; }
          })
        }
      }
      .width('100%')
      .height('100%')
      .padding(this.selectedTab === 0 ? 0 : 16)
    }
    .width('100%')
    .aspectRatio(this.selectedTab === 2 ? 1 : 2)
    .borderRadius(14)
    .clip(true)
    .border({ width: 1, color: '#E4E4E4' })
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      Column() {
        Row() {
          Image($r('app.media.ic_arrow_left')).width(27).height(27).fillColor('#222222').accessibilityText('返回').onClick(() => this.leaveSettings())
          Text('小组件设置').fontSize(25).fontWeight(FontWeight.Bold).fontColor('#222222').margin({ left: 17 })
          Blank()
          Image($r('app.media.help')).width(29).height(29).fillColor('#777777')
            .onClick(() => { this.helpOpen = true; })
        }.width('100%').height(70).padding({ left: 18, right: 20 }).backgroundColor('#FFFFFF')

        Row() {
          ForEach(WIDGET_TABS, (tab: string, index: number) => {
            Column() {
              Text(tab).fontSize(16).minFontSize(12).maxLines(1).fontWeight(FontWeight.Bold)
                .fontColor(this.selectedTab === index ? '#20C997' : '#111111')
                .width('100%').height(52).textAlign(TextAlign.Center)
              Divider().strokeWidth(3).color(this.selectedTab === index ? '#20C997' : '#FFFFFF')
            }.layoutWeight(1).onClick(() => { this.selectTab(index); })
          })
        }.width('100%').height(56).backgroundColor('#FFFFFF')

        Scroll() {
          Column() {
            Text('效果预览').fontSize(15).fontWeight(FontWeight.Medium).fontColor('#A7ABB3')
              .width('100%').margin({ bottom: 10 })
            this.previewCard()

            Row() {
              Button('添加倒计时卡片')
                .layoutWeight(1).height(46).fontSize(15).fontColor(Color.White)
                .backgroundColor('#20C997').borderRadius(10)
                .onClick(() => this.openAddWidget('wust_widget', formInfo.FormDimension.Dimension_2_4))
              Button('添加周课表卡片')
                .layoutWeight(1).height(46).fontSize(15).fontColor(Color.White)
                .backgroundColor('#2F80ED').borderRadius(10)
                .margin({ left: 10 })
                .onClick(() => this.openAddWidget('wust_weekly', formInfo.FormDimension.Dimension_4_4))
            }.width('100%').margin({ top: 16 })

            Row() {
              Button('添加日课表卡片')
                .layoutWeight(1).height(46).fontSize(15).fontColor(Color.White)
                .backgroundColor('#F2994A').borderRadius(10)
                .onClick(() => this.openAddWidget('wust_daily', formInfo.FormDimension.Dimension_2_4))
              Button('添加快捷功能卡片')
                .layoutWeight(1).height(46).fontSize(15).fontColor(Color.White)
                .backgroundColor('#9B51E0').borderRadius(10)
                .margin({ left: 10 })
                .onClick(() => this.openAddWidget('wust_quick', formInfo.FormDimension.Dimension_2_4))
            }.width('100%').margin({ top: 10 })

            Text('倒计时').fontSize(15).fontWeight(FontWeight.Medium).fontColor('#A7ABB3')
              .width('100%').margin({ top: 22, bottom: 8 })
            Column() {
              if (this.countdowns.length === 0) {
                Text('还没有倒计时，点击下方按钮添加')
                  .fontSize(14).fontColor('#999999').padding(16)
              }
              ForEach(this.countdowns, (item: WidgetCountdownItem, index: number) => {
                Row() {
                  Column() {
                    Text(item.title).fontSize(16).fontColor('#222222')
                    Text(item.date).fontSize(12).fontColor('#999999').margin({ top: 3 })
                  }.alignItems(HorizontalAlign.Start).layoutWeight(1)
                  Text('删除').fontSize(14).fontColor('#E5484D')
                    .onClick(() => { this.removeCountdown(index); })
                }
                .width('100%').padding({ left: 16, right: 16, top: 12, bottom: 12 })
                Divider().color('#F0F0F0')
              }, (item: WidgetCountdownItem, index: number) => `${index}-${item.title}-${item.date}`)
            }
            .width('100%').backgroundColor('#FFFFFF').borderRadius(13).clip(true)

            Button('添加倒计时')
              .width('100%').height(46).fontSize(15).fontColor('#20C997')
              .backgroundColor('#FFFFFF').borderRadius(10)
              .border({ width: 1, color: '#20C997' })
              .margin({ top: 12 })
              .onClick(() => { this.addOpen = true })

            Text('考试倒计时').fontSize(15).fontWeight(FontWeight.Medium).fontColor('#A7ABB3')
              .width('100%').margin({ top: 22, bottom: 8 })
            Column() {
              Row() {
                Text(this.examCountdowns.length > 0 ? `已同步 ${this.examCountdowns.length} 场考试，卡片每 20 秒轮换` : '还没有同步考试安排')
                  .fontSize(14).fontColor('#666666').layoutWeight(1)
                Text('同步').fontSize(14).fontColor('#20C997')
                  .onClick(() => { this.syncExamCountdowns(true).then(() => this.refreshWidgets(false)); })
              }
              .width('100%').padding(16)
              Divider().color('#F0F0F0')
              ForEach(this.examCountdowns.slice(0, 3), (item: WidgetCountdownItem, index: number) => {
                Column() {
                  Text(item.title).fontSize(15).fontColor('#222222').width('100%')
                  Text(item.date).fontSize(12).fontColor('#999999').margin({ top: 3 }).width('100%')
                }
                .width('100%').padding({ left: 16, right: 16, top: 10, bottom: 10 })
              }, (item: WidgetCountdownItem, index: number) => `exam-${index}-${item.title}`)
            }
            .width('100%').backgroundColor('#FFFFFF').borderRadius(13).clip(true)

            Text('外观').fontSize(15).fontWeight(FontWeight.Medium).fontColor('#A7ABB3')
              .width('100%').margin({ top: 22, bottom: 8 })
            Column() {
              this.appearanceRow('自定义背景', this.backgroundPath.length > 0 ? '已设置' : '', true, () => {
                this.chooseBackground();
              })
              Divider().color('#F0F0F0').margin({ left: 16 })
              this.appearanceRow('默认主题', this.themeLabel(), true, () => {
                this.pickTheme();
              })
              Divider().color('#F0F0F0').margin({ left: 16 })
              this.colorAppearanceRow('标题颜色', this.titleColor.length > 0 ? this.titleColor : '默认',
                this.titleColorValue(), () => { this.openTitleColor(); })
              Divider().color('#F0F0F0').margin({ left: 16 })
              Row() {
                Text('不透明度').fontSize(16).fontColor('#222222').width(110)
                Slider({
                  value: Math.round(this.backgroundOpacity * 100),
                  min: 20,
                  max: 100,
                  step: 1,
                  style: SliderStyle.OutSet
                })
                  .layoutWeight(1)
                  .selectedColor('#20C997')
                  .onChange((value: number) => {
                    this.changeOpacity(value / 100);
                  })
                Text(`${Math.round(this.backgroundOpacity * 100)}%`)
                  .fontSize(15).fontColor('#20C997').width(56).textAlign(TextAlign.End)
              }
              .width('100%').height(58).padding({ left: 16, right: 16 })
              if (this.backgroundPath.length > 0) {
                Divider().color('#F0F0F0').margin({ left: 16 })
                this.appearanceRow('清除背景', '', true, () => { this.clearBackground(); })
              }
            }
            .width('100%').backgroundColor('#FFFFFF').borderRadius(13).clip(true)

            Text('提示：不透明度只影响背景图片，不影响文字；“跟随系统”主题会随系统深浅色切换。修改后点预览右上角刷新按钮即可同步到桌面。')
              .fontSize(12).fontColor('#999999').lineHeight(18)
              .width('100%').margin({ top: 16, bottom: 30 })
          }.width('100%').padding({ left: 16, right: 16, top: 14, bottom: 30 })
        }.layoutWeight(1).width('100%').backgroundColor('#F5F6F8')
      }.width('100%').height('100%').backgroundColor('#FFFFFF')

      if (this.addOpen) {
        Column()
          .width('100%')
          .height('100%')
          .backgroundColor('#66000000')
          .onClick(() => { this.addOpen = false; })

        Column() {
          Text('添加倒计时')
            .fontSize(22).fontWeight(FontWeight.Bold).fontColor('#333333')
            .width('100%').textAlign(TextAlign.Center).margin({ bottom: 18 })
          TextInput({ placeholder: '名称，例如：放寒假', text: this.countdownTitle })
            .width('100%').height(46)
            .onChange((value: string) => { this.countdownTitle = value; })
          Row() {
            Text(this.countdownDate.length > 0 ? this.countdownDate : '选择目标日期')
              .fontSize(15).fontColor(this.countdownDate.length > 0 ? '#333333' : '#999999')
              .layoutWeight(1)
            Text('选择').fontSize(14).fontColor('#20C997').onClick(() => this.pickDate())
          }
          .width('100%').height(46).padding({ left: 12, right: 12 })
          .backgroundColor('#F5F6F8').borderRadius(8).margin({ top: 12 })

          Row() {
            Button('取消')
              .layoutWeight(1).height(44).fontSize(16).fontColor('#666666')
              .backgroundColor('#F0F0F0').borderRadius(8)
              .onClick(() => { this.addOpen = false; })
            Button('添加')
              .layoutWeight(1).height(44).fontSize(16).fontColor(Color.White)
              .backgroundColor('#20C997').borderRadius(8)
              .margin({ left: 12 })
              .onClick(() => { this.addCountdown(); })
          }.width('100%').margin({ top: 22 })
        }
        .width('80%')
        .padding(22)
        .backgroundColor('#FFFFFF')
        .borderRadius(20)
      }

      if (this.showingCropper) {
        Column() {
          Row() {
            Text('×').fontSize(40).fontColor('#111111').width(60).textAlign(TextAlign.Center)
              .onClick(() => this.cancelCrop())
            Text('裁剪背景').fontSize(22).fontWeight(FontWeight.Bold).fontColor('#111111').layoutWeight(1)
            Text('✓').fontSize(38).fontColor('#111111').width(60).textAlign(TextAlign.Center)
              .onClick(() => this.confirmCrop())
          }
          .width('100%').height(80).padding({ left: 8, right: 8 })

          Stack({ alignContent: Alignment.Center }) {
            Column().width(CROP_WIDTH).height(CROP_HEIGHT).backgroundColor('#111111')
            Image(this.cropImageUri)
              .width(this.cropBaseWidth() * this.cropScale)
              .height(this.cropBaseHeight() * this.cropScale)
              .objectFit(ImageFit.Fill)
              .translate({ x: this.cropOffsetX, y: this.cropOffsetY })
          }
          .width(CROP_WIDTH)
          .height(CROP_HEIGHT)
          .clip(true)
          .id('widgetCropBox')
          .gesture(
            GestureGroup(GestureMode.Parallel,
              PanGesture({ fingers: 1 })
                .onActionStart(() => {
                  this.cropStartOffsetX = this.cropOffsetX;
                  this.cropStartOffsetY = this.cropOffsetY;
                })
                .onActionUpdate((event: GestureEvent) => {
                  this.applyCropPan(event.offsetX, event.offsetY);
                }),
              PinchGesture({ fingers: 2 })
                .onActionUpdate((event: GestureEvent) => {
                  this.applyCropScale(event.scale);
                })
            )
          )
          .borderRadius(8)

          Text('拖动调整位置，双指缩放；卡片比例为 2:1')
            .fontSize(13).fontColor('#888888').margin({ top: 18 })
        }
        .width('100%')
        .height('100%')
        .backgroundColor('#F5F5F5')
        .justifyContent(FlexAlign.Start)
      }

      if (this.titleColorOpen) {
        this.titleColorPicker()
      }

      if (this.helpOpen) {
        Column()
          .width('100%')
          .height('100%')
          .backgroundColor('#66000000')
          .onClick(() => { this.helpOpen = false; })

        Column() {
          Text('小组件设置说明')
            .fontSize(22).fontWeight(FontWeight.Bold).fontColor('#555555')
            .width('100%').textAlign(TextAlign.Center).margin({ bottom: 18 })
          Text('1. 倒计时卡片展示教务同步的考试安排；多场考试每 20 秒轮换，考试当天仍会显示。')
            .fontSize(15).fontColor('#777777').lineHeight(24).width('100%').margin({ bottom: 14 })
          Text('2. 点击对应的添加按钮，在系统卡片页面选择“添加至桌面”。')
            .fontSize(15).fontColor('#777777').lineHeight(24).width('100%').margin({ bottom: 14 })
          Text('3. 自定义背景会按卡片比例裁剪；不透明度只影响背景图片，不影响文字。')
            .fontSize(15).fontColor('#777777').lineHeight(24).width('100%').margin({ bottom: 20 })
          Button('知道了')
            .fontSize(16).fontWeight(FontWeight.Bold).fontColor(Color.White)
            .width(140).height(46).backgroundColor('#20C997').borderRadius(8)
            .onClick(() => { this.helpOpen = false; })
        }
        .width('80%')
        .padding(24)
        .backgroundColor('#FFFFFF')
        .borderRadius(20)
      }
    }.width('100%').height('100%')
  }
}
