import { router, promptAction } from '@kit.ArkUI';
import { common } from '@kit.AbilityKit';
import { notificationManager } from '@kit.NotificationKit';
import { AppStorage as PreferencesStorage } from '../../store/AppStorage';
import { BannerImageLoader } from '../../utils/BannerImageLoader';
import { COURSE_LEAD_TIMES, CourseReminderService } from '../../service/CourseReminderService';
import { CommunityNoticeService } from '../../service/CommunityNoticeService';
import { BetaUpdateService } from '../../service/BetaUpdateService';

@Entry
@Component
struct SettingsPage {
  @State private showCampusCat: boolean = true;
  @State private atNotify: boolean = true;
  @State private replyNotify: boolean = true;
  @State private useCampusProxy: boolean = false;
  @State private cacheSize: string = '0 MB';
  @State private courseReminder: boolean = false;
  @State private courseContinuous: boolean = true;
  @State private courseLead: number = 10;
  @State private betaEnabled: boolean = false;
  @State private betaKey: string = '';
  @State private showBetaInput: boolean = false;
  @State private betaBusy: boolean = false;
  private changingNotification: boolean = false;

  aboutToAppear(): void { this.loadSettings(); }

  private async loadSettings(): Promise<void> {
    const storage = PreferencesStorage.getInstance();
    this.showCampusCat = await storage.getSettingBool('showCampusCat', true);
    this.atNotify = await storage.getSettingBool('atNotify', true);
    this.replyNotify = await storage.getSettingBool('replyNotify', true);
    this.useCampusProxy = await storage.getSettingBool('useCampusProxy', false);
    this.courseReminder = await storage.getSettingBool('courseReminderEnabled', false);
    this.courseContinuous = await storage.getSettingBool('courseReminderContinuous', true);
    const lead = await storage.getSettingNumber('courseReminderLead', 10);
    this.courseLead = COURSE_LEAD_TIMES.includes(lead) ? lead : 10;
    this.betaEnabled = await BetaUpdateService.isEnabled();
    this.betaKey = '';
    this.cacheSize = (BannerImageLoader.cacheBytes() / 1048576).toFixed(1) + ' MB';
  }

  private async saveBool(key: string, value: boolean): Promise<void> {
    await PreferencesStorage.getInstance().setSettingBool(key, value);
  }

  @Builder
  private groupTitle(title: string) {
    Text(title).fontSize(14).fontColor('#999999').width('100%')
      .padding({ left: 16, top: 16, bottom: 8 }).backgroundColor('#F5F5F5')
  }

  @Builder
  private navItem(title: string, action: () => void) {
    Row() {
      Text(title).fontSize(18).fontColor('#333333').layoutWeight(1)
      Text('>').fontSize(18).fontColor('#CCCCCC')
    }
    .width('100%').height(56).padding({ left: 16, right: 16 }).backgroundColor('#FFFFFF').onClick(() => action())
  }

  @Builder
  private switchItem(title: string, value: boolean, action: (value: boolean) => void) {
    Row() {
      Text(title).fontSize(18).fontColor('#333333').layoutWeight(1)
      Toggle({ type: ToggleType.Switch, isOn: value }).selectedColor('#82B1FF')
        .onChange((isOn: boolean) => action(isOn))
    }
    .width('100%').height(56).padding({ left: 16, right: 16 }).backgroundColor('#FFFFFF')
  }

  private async allowNotifications(): Promise<boolean> {
    if (await notificationManager.isNotificationEnabled()) return true;
    await notificationManager.requestEnableNotification(getContext(this) as common.UIAbilityContext);
    return notificationManager.isNotificationEnabled();
  }

  private async changeNotification(key: string, enabled: boolean): Promise<void> {
    if (this.changingNotification) return;
    this.changingNotification = true;
    try {
      if (enabled && !await this.allowNotifications()) throw new Error('请先允许系统通知');
      if (key !== 'courseReminderEnabled' && enabled) {
        await PreferencesStorage.getInstance().setSettingNumber(key + ':since', Date.now());
      }
      await this.saveBool(key, enabled);
      if (key === 'courseReminderEnabled') {
        this.courseReminder = enabled;
        const total = await CourseReminderService.refresh();
        if (enabled && total === 0) promptAction.showToast({ message: '未来 7 天暂无可排程的课程，请确认课表与开学日期' });
      } else {
        if (key === 'atNotify') this.atNotify = enabled;
        else this.replyNotify = enabled;
        if (enabled) CommunityNoticeService.check();
      }
    } catch (error) {
      if (key === 'courseReminderEnabled' && enabled) {
        await this.saveBool(key, false).catch(() => {});
        CourseReminderService.refreshInBackground();
      }
      promptAction.showToast({ message: (error as Error).message || '通知设置失败，请检查系统通知权限' });
    } finally {
      this.changingNotification = false;
      await this.loadSettings();
    }
  }

  private async chooseLead(): Promise<void> {
    try {
      const picked = await promptAction.showActionMenu({ title: '提前提醒时间', buttons: [
        { text: '10 分钟', color: '#333333' }, { text: '15 分钟', color: '#333333' },
        { text: '20 分钟', color: '#333333' }, { text: '30 分钟', color: '#333333' }
      ] });
      const minutes = COURSE_LEAD_TIMES[picked.index];
      if (!minutes) return;
      await PreferencesStorage.getInstance().setSettingNumber('courseReminderLead', minutes);
      this.courseLead = minutes;
      await CourseReminderService.refresh();
    } catch {}
  }

  private async clearCache(): Promise<void> {
    try {
      const answer = await promptAction.showDialog({ title: '清理图片缓存', message: '清除首页轮播图片缓存？',
        buttons: [{ text: '取消', color: '#666666' }, { text: '清理', color: '#2778D8' }] });
      if (answer.index !== 1) return;
      BannerImageLoader.clearCache();
      this.cacheSize = '0 MB';
      promptAction.showToast({ message: '图片缓存已清理', duration: 1500 });
    } catch {}
  }

  /** 取消填写密钥：收起输入框并把开关同步回真实状态（没有已保存密钥就恢复关闭）。 */
  private async cancelBetaInput(): Promise<void> {
    this.showBetaInput = false;
    this.betaKey = '';
    this.betaEnabled = await BetaUpdateService.isEnabled();
  }

  private async saveBetaKey(): Promise<void> {
    if (this.betaBusy) return;
    this.betaBusy = true;
    try {
      await BetaUpdateService.saveKey(this.betaKey);
      this.betaEnabled = true;
      this.betaKey = '';
      this.showBetaInput = false;
      promptAction.showToast({ message: '测试版更新通道已开启', duration: 1800 });
    } catch (error) {
      promptAction.showToast({ message: (error as Error).message || '测试版密钥无效', duration: 2000 });
    } finally { this.betaBusy = false; }
  }

  private async openBetaDownload(): Promise<void> {
    try {
      await BetaUpdateService.openDownload(getContext(this) as common.UIAbilityContext);
    } catch (error) {
      promptAction.showToast({ message: (error as Error).message || '无法打开测试版下载地址', duration: 2000 });
    }
  }

  build() {
    Column() {
      Row() {
        Text('←').fontSize(24).fontColor('#333333').onClick(() => router.back())
        Text('设置').fontSize(22).fontWeight(FontWeight.Bold).fontColor('#333333').margin({ left: 16 })
      }.width('100%').height(56).padding({ left: 16, right: 16 }).backgroundColor('#FFFFFF')

      Scroll() {
        Column() {
          this.groupTitle('账号')
          this.navItem('修改本科教务密码', () => router.pushUrl({ url: 'pages/login/PasswordRecoveryPage' }))
          this.navItem('MCP 密钥管理', () => router.pushUrl({ url: 'pages/profile/McpKeyPage' }))
          this.groupTitle('界面')
          this.navItem('底部导航自定义', () => router.pushUrl({ url: 'pages/profile/BottomNavCustomizePage' }))
          this.switchItem('显示校园猫入口', this.showCampusCat, (value: boolean) => { this.showCampusCat = value; this.saveBool('showCampusCat', value); })
          this.navItem('小组件设置', () => router.pushUrl({ url: 'pages/profile/WidgetSettingsPage' }))
          this.navItem('重置小组件', () => router.pushUrl({ url: 'pages/profile/WidgetSettingsPage', params: { chooseTheme: true } }))
          this.groupTitle('校园社区')
          this.switchItem('@我的通知', this.atNotify, (value: boolean) => { this.changeNotification('atNotify', value); })
          this.switchItem('回复我的通知', this.replyNotify, (value: boolean) => { this.changeNotification('replyNotify', value); })
          Text('在助手前台时，检查新的提及和回复。').fontSize(13).fontColor('#777777').width('100%').padding(16)
          this.groupTitle('课表')
          this.switchItem('课程实时提醒', this.courseReminder,
            (value: boolean) => { this.changeNotification('courseReminderEnabled', value); })
          this.navItem('提前提醒  ·  ' + this.courseLead + ' 分钟', () => { this.chooseLead(); })
          this.switchItem('上课期间持续显示', this.courseContinuous, (value: boolean) => {
            this.courseContinuous = value;
            this.saveBool('courseReminderContinuous', value).then(() => CourseReminderService.refreshInBackground());
          })
          this.navItem('课表二维码', () => router.pushUrl({ url: 'pages/course/CourseSharePage' }))
          this.navItem('课表档案管理', () => router.pushUrl({ url: 'pages/course/CourseArchivePage' }))
          this.groupTitle('其他')
          Row() {
            Text('清理图片缓存').fontSize(18).fontColor('#333333').layoutWeight(1)
            Text(this.cacheSize).fontSize(16).fontColor('#999999').margin({ right: 8 })
            Text('>').fontSize(18).fontColor('#CCCCCC')
          }.width('100%').height(56).padding({ left: 16, right: 16 }).backgroundColor('#FFFFFF').onClick(() => this.clearCache())
          this.switchItem('使用校园网代理', this.useCampusProxy, (value: boolean) => { this.useCampusProxy = value; this.saveBool('useCampusProxy', value); })
          Text('开启后，受支持的校内服务可通过校园网代理访问。')
            .fontSize(14).fontColor('#AAAAAA').width('100%').padding({ left: 16, right: 16, top: 12, bottom: 24 }).backgroundColor('#F5F5F5')
          this.groupTitle('更新')
          this.switchItem('接收测试版更新', this.betaEnabled, (value: boolean) => {
            if (value) {
              this.betaEnabled = true;
              this.showBetaInput = true;
            } else {
              this.betaEnabled = false;
              this.showBetaInput = false;
              this.betaKey = '';
              BetaUpdateService.disable();
            }
          })
          if (this.betaEnabled && !this.showBetaInput) this.navItem('打开测试版下载地址', () => this.openBetaDownload())
          if (this.showBetaInput) {
            Column({ space: 8 }) {
              Text('填写安卓端提供的测试版密钥，鸿蒙会保存解码后的下载地址。').fontSize(13).fontColor('#777777')
              TextInput({ placeholder: '请输入测试版密钥', text: this.betaKey }).onChange((value: string) => { this.betaKey = value; })
              Row({ space: 8 }) {
                Button('取消').layoutWeight(1).onClick(() => { this.cancelBetaInput(); })
                Button(this.betaBusy ? '保存中…' : '保存密钥').layoutWeight(1).backgroundColor('#2778D8')
                  .enabled(!this.betaBusy).onClick(() => this.saveBetaKey())
              }.width('100%')
            }.width('100%').padding(16).backgroundColor('#FFFFFF')
          }
        }.width('100%')
      }.layoutWeight(1).backgroundColor('#F5F5F5')
    }.width('100%').height('100%').backgroundColor('#FFFFFF')
  }
}
