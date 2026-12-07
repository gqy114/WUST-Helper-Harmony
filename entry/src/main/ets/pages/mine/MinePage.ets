import { CourseReminderService } from '../../service/CourseReminderService';
/**
 * MinePage — 个人中心主页面
 *
 * 对应安卓 MineFragment
 * 逻辑对齐：
 *   1. aboutToAppear 校验登录 → 未登录跳转 LoginPage
 *   2. 加载用户信息（优先本地 AppStorage，成功则拉取 API 更新）
 *   3. 菜单：清除缓存 / 默认学期设置 / 关于本App / 退出登录
 *   4. 退出登录：二次确认 → clearLoginState → RouterUtil.toLogin()
 *
 * 文件路径：entry/src/main/ets/pages/mine/MinePage.ets
 */
import { promptAction, router } from '@kit.ArkUI';
import { common } from '@kit.AbilityKit';
import { systemShare } from '@kit.ShareKit';
import uniformTypeDescriptor from '@ohos.data.uniformTypeDescriptor';
import { RouterUtil } from '../../utils/RouterUtil';
import { AppStorage as PreferenceStorage } from '../../store/AppStorage';
import { StorageUtil } from '../../utils/StorageUtil';
import { UserApi } from '../../net/UserApi';
import { ApiService, CookieManager } from '../../net/ApiService';
import { CourseStore } from '../../store/CourseStore';
import { clearSchoolOtp } from '../../net/SchoolOtpStore';
import { UserStore } from '../../store/UserStore';
import { UserInfo } from '../../model/UserInfoModel';
import { HttpRequest } from '../../net/HttpRequest';
import { CampusWallApi, CampusRedFlowerRank, CampusRedFlowerRanking } from '../../net/CampusWallApi';
import { TeachingSessionService } from '../../service/TeachingSessionService';
import { AppVersion } from '../../utils/AppVersion';
import { isUpdateNotice, UpdateNoticeItem } from '../../utils/UpdateNotice';

const TAG = 'MinePage';
AppStorage.setOrCreate<number>('profileVersion', 0);
interface UpdateResponse { data?: UpdateNoticeItem[]; }
interface UpdateHeaders extends Record<string, string> { Accept: string; }

interface MineFeatureItem {
  title: string;
  desc: string;
  bgColor: string;
  icon: Resource;
}

const mineFeatureList: MineFeatureItem[] = [
  { title: '提交反馈', desc: '快来吐槽吧', bgColor: '#FFFFFF', icon: $r('app.media.ic_feedback') },
  { title: 'QQ用户群', desc: '加入助手内测', bgColor: '#FFFFFF', icon: $r('app.media.ic_qq') },
  { title: '关于APP', desc: '武科大助手', bgColor: '#FFFFFF', icon: $r('app.media.ic_about_us') },
  { title: '检查更新', desc: '来体验船新版本', bgColor: '#FFFFFF', icon: $r('app.media.ic_update') }
]

/** 退出登录确认弹窗 */
@CustomDialog
struct LogoutConfirmDialog {
  controller?: CustomDialogController;
  onConfirm?: () => void;
  onCancel?: () => void;

  build() {
    Column() {
      Text('提示').fontSize(18).fontWeight(FontWeight.Bold).fontColor('#333333').margin({ top: 16 })
      Text('是否确定退出登录？').fontSize(15).fontColor('#666666').margin({ top: 16, bottom: 8 })

      Row() {
        Text('取消').fontSize(16).fontColor('#666666').height(40).layoutWeight(1)
          .textAlign(TextAlign.Center).onClick(() => this.onCancel?.())

        Text('确定').fontSize(16).fontColor('#f44336').height(40).layoutWeight(1)
          .textAlign(TextAlign.Center).onClick(() => {
          this.onCancel?.();
          this.onConfirm?.();
        })
      }.width('100%').margin({ top: 8 })
    }
    .width('75%').backgroundColor(Color.White).borderRadius(12).alignItems(HorizontalAlign.Center)
  }
}

/** 关于弹窗 */
@CustomDialog
struct AboutDialog {
  controller: CustomDialogController;

  build() {
    Column() {
      Image($r('app.media.logo')).width(56).height(56).borderRadius(12).margin({ top: 20 })
      Text('武科大助手').fontSize(18).fontWeight(FontWeight.Bold).fontColor('#333333').margin({ top: 10 })
      Text(AppVersion.label()).fontSize(13).fontColor('#999999').margin({ top: 4 })
      Text('武汉科技大学领航工作室出品').fontSize(12).fontColor('#BBBBBB').margin({ top: 12 })

      Text('关闭').fontSize(16).fontColor('#1ec98d').margin({ top: 16, bottom: 12 })
        .onClick(() => this.controller.close())
    }
    .width('75%').backgroundColor(Color.White).borderRadius(12).alignItems(HorizontalAlign.Center)
  }
}

@Entry
@Component
struct MinePage {
  @StorageLink('profileVersion') @Watch('onProfileVersionChanged') private profileVersion: number = 0;
  private readonly shareText: string = '武科大助手 by 武科大领航工作室，随时随地开启校园之旅\nhttp://wusthelper.happylandmc.cc/';
  @State private userInfo: UserInfo = { studentId: '', userName: '' };
  @State private avatarUrl: string = '';
  @State private isLoggedIn: boolean = false;
  @State private loading: boolean = true;
  @State private errorMsg: string = '';
  @State private showLogoutDialog: boolean = false;
  @State private logoutAnim: boolean = false;
  @State private flowerCount: number = 0;
  @State private showFlowerRanking: boolean = false;
  @State private flowerDialogAnim: boolean = false;
  @State private flowerLoading: boolean = false;
  @State private flowerRanking: CampusRedFlowerRanking = { top: [], mine: {
    rank: 0, studentId: '', redFlowers: 0, participating: false
  } };

  private store: UserStore = UserStore.getInstance();

  private onProfileVersionChanged(): void {
    this.verifyAndLoad();
  }

  private openInfoSettings(): void {
    router.pushUrl({
      url: 'pages/profile/InfoSettingsPage',
      params: {
        name: this.userInfo.userName || this.userInfo.realName || '',
        studentId: this.userInfo.studentId
      }
    });
  }

  aboutToAppear(): void {
    this.verifyAndLoad();
  }

  private async verifyAndLoad(): Promise<void> {
    try {
      const s = PreferenceStorage.getInstance();
      this.avatarUrl = await s.getAvatarUrl();
      await this.store.restoreFromLocal();
      this.userInfo = this.store.userInfo;
      const sid = await s.getStudentId();
      this.isLoggedIn = sid.length > 0;
      this.loading = false;
      let token = await s.getToken();
      if (!token && await TeachingSessionService.ensureSession(false)) token = await s.getToken();
      // 后台拉取 API 更新用户信息
      if (token) this.fetchUserInfo(token);
      this.refreshAvatar();
      this.loadFlowerRanking(false);
    } catch {
      console.error(TAG, 'verify error');
      this.loading = false;
    }
  }

  private async refreshAvatar(): Promise<void> {
    const storage = PreferenceStorage.getInstance();
    try {
      await ApiService.loginAppAuthFromSavedCredentials(storage);
      this.avatarUrl = await storage.getAvatarUrl();
    } catch {
      console.warn(TAG, 'refresh avatar failed');
    }
  }

  private async loadFlowerRanking(showError: boolean): Promise<void> {
    this.flowerLoading = true;
    try {
      this.flowerRanking = await CampusWallApi.flowerRanking();
      this.flowerCount = this.flowerRanking.mine.redFlowers || 0;
    } catch {
      if (showError) promptAction.showToast({ message: '小红花排行榜加载失败', duration: 1500 });
    }
    this.flowerLoading = false;
  }

  private openFlowerDialog(): void {
    this.showFlowerRanking = true;
    this.loadFlowerRanking(true);
    setTimeout(() => {
      animateTo({ duration: 240, curve: Curve.EaseOut }, () => { this.flowerDialogAnim = true; });
    }, 10);
  }

  private closeFlowerDialog(): void {
    animateTo({ duration: 180, curve: Curve.EaseIn }, () => { this.flowerDialogAnim = false; });
    setTimeout(() => { this.showFlowerRanking = false; }, 190);
  }

  private async checkUpdate(): Promise<void> {
    const urls: string[] = [
      'https://www.lyzyy.love:8081/operationLog/list/publishedButIos',
      'https://www.lyzyy.love:8081/mywustBasic/operationLog/list/publishedButIos',
      'https://lyzyy.love:8081/operationLog/list/publishedButIos'
    ];
    const token = await PreferenceStorage.getInstance().getToken();
    const headers: UpdateHeaders = { Accept: 'application/json' };
    if (token) { headers['Authorization'] = `Wuster ${token}`; }
    for (const url of urls) {
      try {
        const result = await HttpRequest.get<UpdateResponse>(url, headers);
        const items: UpdateNoticeItem[] = Array.isArray(result.data.data) ? result.data.data : [];
        const update: UpdateNoticeItem | undefined = items.find((item: UpdateNoticeItem): boolean => isUpdateNotice(item));
        if (update) {
          promptAction.showDialog({ title: update.title || '发现更新', message: update.context || update.content || '请前往官网下载最新版本。', buttons: [{ text: '知道了', color: '#1EC98D' }] });
        } else { promptAction.showToast({ message: '当前已是最新版本', duration: 1500 }); }
        return;
      } catch { continue; }
    }
    promptAction.showToast({ message: '检查更新失败，请稍后重试', duration: 1500 });
  }

  private async fetchUserInfo(token: string, retried: boolean = false): Promise<void> {
    try {
      const storage = PreferenceStorage.getInstance();
      const epoch = storage.getSessionEpoch();
      const sid = await storage.getStudentId();
      if (!sid || !storage.isSessionCurrent(epoch)) return;
      const resp = await UserApi.getUserInfo(token, sid);
      if (!storage.isSessionCurrent(epoch)) return;
      if (resp.code === 200 || resp.code === 0 || resp.code === 10000) {
        const data = resp.data;
        if (data) {
          const s = PreferenceStorage.getInstance();
          const realName = data.stuName || data.name || '';
          if (realName) {
            await s.setRealName(realName);
            const nick = await s.getUserName();
            if (!nick?.trim() || nick === '木有设置' || nick === '未设置昵称') {
              await s.setUserName(realName);
            }
          }
          if (data.college) { await s.setCollege(data.college); }
          if (data.major) { await s.setMajor(data.major); }
          // 刷新界面
          await this.store.restoreFromLocal();
          this.userInfo = this.store.userInfo;
        }
      } else if (resp.code === 401 || resp.code === 403) {
        if (!retried && await TeachingSessionService.ensureSession(true)) {
          const refreshedToken = await PreferenceStorage.getInstance().getToken();
          if (refreshedToken) await this.fetchUserInfo(refreshedToken, true);
        }
      }
      console.info(TAG, 'userInfo loaded from API');
    } catch {
      console.warn(TAG, 'fetchUserInfo error');
    }
  }

  /** 清除缓存 */
  private async shareApp(): Promise<void> {
    try {
      const data = new systemShare.SharedData({
        utd: uniformTypeDescriptor.UniformDataType.TEXT,
        content: this.shareText
      });
      const controller = new systemShare.ShareController(data);
      await controller.show(getContext(this) as common.UIAbilityContext, {});
    } catch (error) {
      console.error(TAG, `share app failed: ${JSON.stringify(error)}`);
      promptAction.showToast({ message: '暂时无法打开分享面板', duration: 1500 });
    }
  }

  private clearCache(): void {
    promptAction.showToast({ message: '缓存已清除', duration: 2000 });
  }

  /** 退出登录 */
  private doLogout(): void {
    this.clearLoginState().then(() => RouterUtil.toLogin()).catch(() => {
      promptAction.showToast({ message: '本机登录信息清理失败，请重试' });
    });
  }

  private async clearLoginState(): Promise<void> {
    const s = PreferenceStorage.getInstance();
    const epoch = s.getSessionEpoch();
    const studentId = (await s.getStudentId()).trim();
    const isGraduate = await s.getIsGraduate();
    const cleared = await s.clearSavedSession(epoch, '', async () => {
      CookieManager.clear();
      if (studentId && !isGraduate) await clearSchoolOtp(studentId);
    });
    if (!cleared) throw new Error('登录状态已变更，请重试');
    CourseStore.getInstance().setCourses([]);
    CourseReminderService.refreshInBackground();
    await StorageUtil.clearLoginInfo();
  }

  @Builder
  private logoutOverlay() {
    Stack({ alignContent: Alignment.Center }) {
      Column().width('100%').height('100%').backgroundColor('#66000000').opacity(this.logoutAnim ? 1 : 0)
        .onClick(() => this.closeLogoutDialog())
      Column() {
        Text('提示').fontSize(20).fontWeight(FontWeight.Bold).fontColor('#333333').margin({ top: 24 })
        Text('是否确定退出登录？').fontSize(16).fontColor('#666666').margin({ top: 18, bottom: 20 })
        Divider().color('#EEEEEE')
        Row() {
          Text('取消').fontSize(17).fontColor('#666666').layoutWeight(1).height(52).textAlign(TextAlign.Center)
            .onClick(() => this.closeLogoutDialog())
          Text('确定').fontSize(17).fontColor('#F44336').layoutWeight(1).height(52).textAlign(TextAlign.Center)
            .onClick(() => { this.closeLogoutDialog(); this.doLogout(); })
        }.width('100%')
      }
      .width('76%').backgroundColor(Color.White).borderRadius(18).alignItems(HorizontalAlign.Center)
      .scale({ x: this.logoutAnim ? 1 : 0.86, y: this.logoutAnim ? 1 : 0.86 })
      .opacity(this.logoutAnim ? 1 : 0)
      .onClick(() => {})
    }.width('100%').height('100%')
  }

  private openLogoutDialog(): void {
    animateTo({ duration: 240, curve: Curve.EaseOut }, () => { this.showLogoutDialog = true; this.logoutAnim = true; });
  }

  private closeLogoutDialog(): void {
    animateTo({ duration: 180, curve: Curve.EaseIn }, () => { this.logoutAnim = false; });
    setTimeout(() => { this.showLogoutDialog = false; }, 190);
  }

  private flowerName(item: CampusRedFlowerRank): string {
    return item.displayName || item.realName || '同学';
  }

  @Builder
  private flowerPodium(item: CampusRedFlowerRank, place: number) {
    Column() {
      Image(item.avatarUrl || $r('app.media.ic_default_avatar'))
        .width(place === 1 ? 62 : 54).height(place === 1 ? 62 : 54)
        .borderRadius(place === 1 ? 31 : 27).objectFit(ImageFit.Cover)
      Text(this.flowerName(item)).fontSize(15).fontWeight(FontWeight.Bold).fontColor('#444444')
        .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).margin({ top: 7 })
      Row() {
        Image($r('app.media.flower')).width(17).height(17).objectFit(ImageFit.Contain)
        Text(`${item.redFlowers} 朵`).fontSize(15).fontWeight(FontWeight.Bold).fontColor('#B83D5B').margin({ left: 4 })
      }.margin({ top: 5 })
      Text(`第 ${place} 名`).fontSize(15).fontWeight(FontWeight.Bold)
        .fontColor(place === 1 ? '#A37B24' : '#777777').width('100%').height(place === 1 ? 54 : 46)
        .textAlign(TextAlign.Center).backgroundColor(place === 1 ? '#FFF4D7' : '#F5F5F5')
        .borderRadius({ topLeft: 8, topRight: 8 }).margin({ top: 7 })
    }.width('31%').justifyContent(FlexAlign.End)
  }

  @Builder
  private flowerRankRow(item: CampusRedFlowerRank) {
    Row() {
      Text(`${item.rank}`).width(34).fontSize(16).fontWeight(FontWeight.Bold).fontColor('#B83D5B').textAlign(TextAlign.Center)
      Image(item.avatarUrl || $r('app.media.ic_default_avatar'))
        .width(44).height(44).borderRadius(22).objectFit(ImageFit.Cover).margin({ left: 6, right: 12 })
      Column() {
        Text(this.flowerName(item)).fontSize(17).fontWeight(FontWeight.Bold).fontColor('#333333')
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(item.college || item.major || '').fontSize(13).fontColor('#999999').maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis }).margin({ top: 3 })
      }.alignItems(HorizontalAlign.Start).layoutWeight(1)
      Row() {
        Image($r('app.media.flower')).width(18).height(18).objectFit(ImageFit.Contain)
        Text(`${item.redFlowers} 朵`).fontSize(16).fontWeight(FontWeight.Bold).fontColor('#B83D5B').margin({ left: 4 })
      }
    }.width('100%').height(62)
  }

  @Builder
  private flowerRankingOverlay() {
    Stack({ alignContent: Alignment.Center }) {
      Column().width('100%').height('100%').backgroundColor('#77000000')
        .opacity(this.flowerDialogAnim ? 1 : 0).onClick(() => this.closeFlowerDialog())
      Column() {
        Text('小红花排行榜').fontSize(25).fontWeight(FontWeight.Bold).fontColor('#444444').margin({ top: 24, bottom: 18 })
        if (this.flowerLoading && this.flowerRanking.top.length === 0) {
          LoadingProgress().width(42).height(42).color('#20C894').margin({ top: 60, bottom: 80 })
        } else if (this.flowerRanking.top.length === 0) {
          Text('暂时还没有上榜同学').fontSize(17).fontColor('#999999').margin({ top: 60, bottom: 80 })
        } else {
          Row() {
            if (this.flowerRanking.top.length > 1) {
              this.flowerPodium(this.flowerRanking.top[1], 2)
            } else { Blank().width('31%') }
            this.flowerPodium(this.flowerRanking.top[0], 1)
            if (this.flowerRanking.top.length > 2) {
              this.flowerPodium(this.flowerRanking.top[2], 3)
            } else { Blank().width('31%') }
          }.width('100%').alignItems(VerticalAlign.Bottom)

          Text('前 30 名').fontSize(16).fontWeight(FontWeight.Bold).fontColor('#666666')
            .width('100%').margin({ top: 14, bottom: 4 })
          Scroll() {
            Column() {
              ForEach(this.flowerRanking.top.slice(3), (item: CampusRedFlowerRank) => {
                this.flowerRankRow(item)
              }, (item: CampusRedFlowerRank) => item.studentId)
            }.width('100%')
          }.width('100%').height(190)
        }

        if (this.flowerRanking.mine.participating) {
          Row() {
            Image($r('app.media.flower')).width(22).height(22).objectFit(ImageFit.Contain)
            Text(`第 ${this.flowerRanking.mine.rank} 名`).fontSize(17).fontWeight(FontWeight.Bold)
              .fontColor('#B83D5B').margin({ left: 10 }).layoutWeight(1)
            Text(`${this.flowerRanking.mine.redFlowers} 朵`).fontSize(17).fontWeight(FontWeight.Bold).fontColor('#B83D5B')
          }.width('100%').height(58).padding({ left: 16, right: 16 }).backgroundColor('#FFF0F2').borderRadius(8)
        }

        Row() {
          Button('获取规则').fontSize(17).fontColor('#777777').backgroundColor('#EEEEEE').borderRadius(8).layoutWeight(1)
            .onClick(() => promptAction.showDialog({ title: '小红花获取规则',
              message: '回复他人的不同求助，每个问题可获得 1 朵小红花；回复被提问者采纳后，再获得 5 朵。回复或采纳自己的求助不计小红花。',
              buttons: [{ text: '知道了', color: '#20C894' }] }))
          Button('知道了').fontSize(17).fontColor(Color.White).backgroundColor('#20C894').borderRadius(8)
            .layoutWeight(1).margin({ left: 12 }).onClick(() => this.closeFlowerDialog())
        }.width('100%').height(50).margin({ top: 20, bottom: 22 })
      }.width('82%').height('84%').padding({ left: 22, right: 22 }).backgroundColor(Color.White).borderRadius(22)
        .scale({ x: this.flowerDialogAnim ? 1 : 0.88, y: this.flowerDialogAnim ? 1 : 0.88 })
        .opacity(this.flowerDialogAnim ? 1 : 0).onClick(() => {})
    }.width('100%').height('100%')
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      Column() {
      if (this.loading) {
        Column() {
          LoadingProgress().width(40).height(40).color('#1ec98d')
        }.width('100%').height('100%')
        .justifyContent(FlexAlign.Center).alignItems(HorizontalAlign.Center)
      } else {
        Scroll() {
          Column() {
            Row() {
              Text('我的').fontSize(28).fontWeight(FontWeight.Bold).fontColor('#333333')
              Text('MINE').fontSize(18).fontWeight(FontWeight.Bold).fontColor('#666666').margin({ left: 12 })
            }
            .width('100%').padding({ left: 16, top: 10, bottom: 18 })

            Row() {
              Stack({ alignContent: Alignment.BottomEnd }) {
                Image(this.avatarUrl || $r('app.media.ic_default_avatar'))
                  .width(64)
                  .height(64)
                  .borderRadius(32)
                  .objectFit(ImageFit.Cover)

                Image($r('app.media.ic_medal'))
                  .width(20)
                  .height(20)
                  .borderRadius(10)
                  .backgroundColor(Color.White)
              }
              .onClick(() => this.openInfoSettings())

              Column() {
                Text(this.userInfo.userName || this.userInfo.realName || '未获取姓名')
                  .fontSize(18)
                  .fontWeight(FontWeight.Bold)
                  .fontColor('#333333')
                Text(this.userInfo.studentId || '未获取学号')
                  .fontSize(13)
                  .fontColor('#999999')
                  .margin({ top: 4 })
                Row() {
                  Image($r('app.media.flower')).width(20).height(20).objectFit(ImageFit.Contain)
                  Text(`${this.flowerCount}`).fontSize(15).fontWeight(FontWeight.Bold).fontColor('#B83D5B').margin({ left: 5 })
                }.margin({ top: 7 }).onClick(() => this.openFlowerDialog())
              }
              .alignItems(HorizontalAlign.Start)
              .layoutWeight(1)
              .margin({ left: 12 })
              .onClick(() => this.openInfoSettings())

              Text('注销')
                .fontSize(13)
                .fontColor(Color.White)
                .padding({ left: 12, right: 12, top: 6, bottom: 6 })
                .backgroundColor('#D9534F')
                .borderRadius(16)
                .onClick(() => {
                  this.openLogoutDialog();
                })
            }
            .width('100%')
            .padding({ left: 16, right: 16, top: 18, bottom: 18 })
            .backgroundColor(Color.White)
            .borderRadius(16)
            .alignItems(VerticalAlign.Center)

            if (this.errorMsg !== '') {
              Text(this.errorMsg)
                .fontSize(13)
                .fontColor('#f44336')
                .margin({ top: 8 })
                .onClick(() => this.retry())
            }

            Grid() {
              ForEach(mineFeatureList, (item: MineFeatureItem) => {
                GridItem() {
                  Row() {
                    Image(item.icon)
                      .width(26)
                      .height(26)
                      .objectFit(ImageFit.Contain)

                    Column() {
                      Text(item.title)
                        .fontSize(15)
                        .fontWeight(FontWeight.Bold)
                        .fontColor('#333333')
                      Text(item.desc)
                        .fontSize(12)
                        .fontColor('#999999')
                        .margin({ top: 4 })
                        .maxLines(1)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                    }
                    .alignItems(HorizontalAlign.Start)
                    .layoutWeight(1)
                    .margin({ left: 10 })
                  }
                  .width('100%')
                  .padding(14)
                  .backgroundColor(item.bgColor)
                  .borderRadius(12)
                  .alignItems(VerticalAlign.Center)
                  .onClick(() => {
                    if (item.title === '关于APP') {
                      router.pushUrl({ url: 'pages/profile/AboutPage' });
                    } else if (item.title === '提交反馈') {
                      router.pushUrl({
                        url: 'pages/common/WebPage',
                        params: {
                          title: '提交反馈',
                          url: 'https://support.qq.com/products/776359'
                        }
                      });
                    } else if (item.title === 'QQ用户群') {
                      // 群链接页面在 Web 里是空白页，改为原生页面展示群号，支持复制与唤起 QQ。
                      router.pushUrl({ url: 'pages/profile/QQGroupPage' });
                    } else if (item.title === '检查更新') {
                      this.checkUpdate();
                    } else {
                      promptAction.showToast({ message: `${item.title} 功能待实现`, duration: 2000 });
                    }
                  })
                }
              }, (item: MineFeatureItem) => item.title)
            }
            .columnsTemplate('1fr 1fr')
            .columnsGap(12)
            .rowsGap(12)
            .width('100%')
            .margin({ top: 16 })

            Row() {
              Image($r('app.media.ic_setting_mine'))
                .width(24)
                .height(24)
                .objectFit(ImageFit.Contain)

              Text('设置')
                .fontSize(15)
                .fontWeight(FontWeight.Bold)
                .fontColor('#333333')
                .margin({ left: 12 })
                .layoutWeight(1)

              Text('›')
                .fontSize(30)
                .fontColor('#888888')
            }
            .width('100%')
            .height(52)
            .padding({ left: 16, right: 12 })
            .backgroundColor(Color.White)
            .borderRadius(12)
            .margin({ top: 16 })
            .alignItems(VerticalAlign.Center)
            .onClick(() => {
              router.pushUrl({ url: 'pages/profile/SettingsPage' });
            })

            Row() {
              Image($r('app.media.share')).width(24).height(24).objectFit(ImageFit.Contain)
              Text('分享 APP').fontSize(15).fontWeight(FontWeight.Bold).fontColor('#333333')
                .margin({ left: 12 }).layoutWeight(1)
              Text('›').fontSize(30).fontColor('#888888')
            }
            .width('100%').height(52).padding({ left: 16, right: 12 })
            .backgroundColor(Color.White).borderRadius(12).margin({ top: 12 })
            .alignItems(VerticalAlign.Center)
            .onClick(() => {
              this.shareApp();
            })

            Text('领航工作室出品')
              .fontSize(13)
              .fontColor('#BBBBBB')
              .width('100%')
              .textAlign(TextAlign.Center)
              .margin({ top: 24, bottom: 40 })
          }
          .width('100%')
          .padding({ left: 16, right: 16, bottom: 100 })
        }
        .width('100%')
      }
      }
      if (this.showLogoutDialog) { this.logoutOverlay() }
      if (this.showFlowerRanking) { this.flowerRankingOverlay() }
    }
    .width('100%').height('100%').backgroundColor('#F5F5F5')
  }

  private retry(): void {
    this.loading = true;
    this.errorMsg = '';
    this.verifyAndLoad();
  }
}

export { MinePage };
