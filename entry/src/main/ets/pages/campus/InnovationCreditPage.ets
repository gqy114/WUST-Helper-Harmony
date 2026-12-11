/**
 * 双创学分页面。
 *
 * 学校双创学分系统在 aTrust 网关后面，需要使用统一身份认证的 CAS 票据。
 * 流程：App 后端用保存的学号密码换取 ticket → 把 ticket 拼到 aTrust 的 CAS 服务地址上，
 * 由 Web 组件打开，网关校验票据后会自动跳转到双创学分系统。
 *
 * 之前首页入口直接指向 pages/common/WebPage 且 url 为空，必然显示“页面加载失败”。
 */
import { promptAction } from '@kit.ArkUI';
import webview from '@ohos.web.webview';
import { common, Want } from '@kit.AbilityKit';
import { HotFeatureTopBar } from '../../components/HotFeatureTopBar';
import { AppStorage } from '../../store/AppStorage';
import { InnovationCreditApi, InnovationCreditTicket } from '../../net/InnovationCreditApi';

const TAG = 'InnovationCreditPage';
/** aTrust 网关的 CAS 服务地址，与后端 innovation_credit.go 中的 service 保持一致。 */
const ATRUST_CAS_URL = 'https://atrust.wust.edu.cn:443/passport/v1/auth/cas?sfDomain=cas12226';
/** 统一身份认证网页入口（自动获取票据失败时在页内完成认证并回跳 aTrust）。 */
const CAS_WEB_LOGIN_URL = `https://auth.wust.edu.cn/authserver/login?service=${encodeURIComponent(ATRUST_CAS_URL)}`;
/** 网关前置页面，票据失效时用于人工登录。 */
const ATRUST_PORTAL_URL = 'https://atrust.wust.edu.cn';
const SYSTEM_URL = 'http://cxcy.wust.edu.cn';

@Entry
@Component
struct InnovationCreditPage {
  @State private loading: boolean = true;
  @State private loadFailed: boolean = false;
  @State private errorText: string = '';
  @State private webUrl: string = '';
  @State private manualNotice: string = '';
  @State private statusText: string = '正在获取双创学分系统登录票据…';
  private webController: webview.WebviewController = new webview.WebviewController();

  aboutToAppear(): void {
    this.start();
  }

  private readableError(rawMessage: string): string {
    if (rawMessage.indexOf('TWOVERIFY') >= 0) {
      return '该账号登录需要统一身份认证二次验证，请重试或直接在页内完成验证';
    }
    if (rawMessage.indexOf('invalid password') >= 0 || rawMessage.indexOf('PASSERROR') >= 0) {
      return '统一身份认证密码不正确，请重新登录 App';
    }
    if (rawMessage.indexOf('retry captcha') >= 0) {
      return '自动识别统一认证验证码失败，请重试或改用页内统一认证登录';
    }
    return rawMessage;
  }

  private openWebAuth(notice: string, targetUrl: string = CAS_WEB_LOGIN_URL): void {
    this.manualNotice = notice;
    this.loadFailed = false;
    this.loading = false;
    this.errorText = '';
    if (this.webUrl === targetUrl) {
      try {
        this.webController.loadUrl(targetUrl);
      } catch {
        this.webUrl = targetUrl;
      }
      return;
    }
    const hadWeb = this.webUrl.length > 0;
    this.webUrl = targetUrl;
    if (hadWeb) {
      try {
        this.webController.loadUrl(targetUrl);
      } catch {
        // Web 组件尚未挂载或正在重建，依赖 @State webUrl 驱动加载。
      }
    }
  }

  private async start(): Promise<void> {
    this.loading = true;
    this.loadFailed = false;
    this.errorText = '';
    this.manualNotice = '';
    this.webUrl = '';
    const storage = AppStorage.getInstance();
    const sid = (await storage.getStudentId()).trim();
    const password = await storage.getPassword();
    if (sid.length === 0 || password.length === 0) {
      this.loading = false;
      this.loadFailed = true;
      this.errorText = '还没有保存学号密码，请先在登录页登录后再使用双创学分';
      return;
    }
    try {
      this.statusText = '正在登录学校统一身份认证…';
      const ticket: InnovationCreditTicket = await InnovationCreditApi.getAuthTicket(sid, password);
      const value = (ticket.ticket ?? '').trim();
      if (value.length === 0) {
        throw new Error('统一身份认证未返回票据，请稍后重试');
      }
      this.webUrl = `${ATRUST_CAS_URL}&ticket=${encodeURIComponent(value)}`;
      this.statusText = '';
      this.loading = false;
      console.info(TAG, 'atrust ticket acquired, loading gateway');
    } catch (error) {
      const message = error instanceof Error ? error.message : '双创学分登录失败';
      if (message.indexOf('invalid password') >= 0 || message.indexOf('PASSERROR') >= 0) {
        this.loading = false;
        this.loadFailed = true;
        this.errorText = this.readableError(message);
        return;
      }
      const notice = message.indexOf('retry captcha') >= 0
        ? '自动识别验证码失败，请在下方完成统一身份认证后自动进入双创学分。'
        : message.indexOf('TWOVERIFY') >= 0
          ? '当前账号需二次验证，请在下方完成统一身份认证后自动进入双创学分。'
          : '自动登录暂不可用，请在下方完成统一身份认证后进入双创学分。';
      console.warn(TAG, `auto ticket failed, falling back to in-app CAS login: ${message}`);
      this.openWebAuth(notice);
    }
  }

  private openExternal(url: string): void {
    try {
      const context = getContext(this) as common.UIAbilityContext;
      const want: Want = {
        action: 'ohos.want.action.viewData',
        entities: ['entity.system.browsable'],
        uri: url
      };
      context.startAbility(want);
    } catch (error) {
      console.warn(TAG, `open external failed: ${JSON.stringify(error)}`);
      promptAction.showToast({ message: '未能打开浏览器', duration: 1800 });
    }
  }

  build() {
    Column() {
      HotFeatureTopBar({ title: '双创学分', onAction: () => this.start() })

      if (this.loading) {
        Column() {
          LoadingProgress().width(44).height(44).color('#1ec98d')
          Text(this.statusText || '正在加载…')
            .fontSize(14).fontColor('#888888').margin({ top: 14 })
        }
        .width('100%').layoutWeight(1)
        .justifyContent(FlexAlign.Center)
      } else if (this.loadFailed) {
        Column() {
          Text('双创学分暂时无法打开')
            .fontSize(17).fontColor('#555555')
          Text(this.errorText)
            .fontSize(13).fontColor('#999999').margin({ top: 10 })
            .textAlign(TextAlign.Center).width('84%')
          Row() {
            Button('页内认证')
              .fontSize(14).fontColor(Color.White).backgroundColor('#1ec98d').borderRadius(6)
              .onClick(() => this.openWebAuth('请在下方完成统一身份认证后进入双创学分。'))
            Button('重试')
              .fontSize(14).fontColor('#1ec98d').backgroundColor(Color.White).borderRadius(6)
              .border({ width: 1, color: '#1ec98d' }).margin({ left: 10 })
              .onClick(() => this.start())
            Button('aTrust门户')
              .fontSize(14).fontColor('#555555').backgroundColor(Color.White).borderRadius(6)
              .border({ width: 1, color: '#DDDDDD' }).margin({ left: 10 })
              .onClick(() => this.openWebAuth('请在 aTrust 门户登录后点击“创新创业”进入学分系统。', ATRUST_PORTAL_URL))
          }.margin({ top: 20 })
          Button('在浏览器打开')
            .fontSize(13).fontColor('#888888').backgroundColor(Color.Transparent)
            .margin({ top: 10 }).onClick(() => this.openExternal(SYSTEM_URL))
        }
        .width('100%').layoutWeight(1)
        .justifyContent(FlexAlign.Center).alignItems(HorizontalAlign.Center)
      } else {
        if (this.manualNotice.length > 0) {
          Row() {
            Text(this.manualNotice)
              .fontSize(12).fontColor('#167A59').layoutWeight(1)
            Text('aTrust门户')
              .fontSize(12).fontWeight(FontWeight.Medium).fontColor('#167A59').margin({ left: 10 })
              .onClick(() => this.openWebAuth('请在 aTrust 门户登录后点击“创新创业”进入学分系统。', ATRUST_PORTAL_URL))
          }
          .width('100%').padding({ left: 12, right: 12, top: 8, bottom: 8 })
          .backgroundColor('#EAF8F2').alignItems(VerticalAlign.Center)
        }
        Web({ src: this.webUrl, controller: this.webController })
          .width('100%')
          .layoutWeight(1)
          .javaScriptAccess(true)
          .domStorageAccess(true)
          .onPageEnd(() => {
            this.loading = false;
          })
          .onErrorReceive((event) => {
            const mainFrame = event?.request?.isMainFrame();
            if (mainFrame === false) return;
            this.loadFailed = true;
            this.errorText = `网关返回错误（${event?.error?.getErrorCode() ?? '未知'}），请稍后重试`;
          })
        Text('若页面停留在 aTrust 门户，请点击门户中的“创新创业”入口进入学分系统。')
          .fontSize(12).fontColor('#999999').padding(10)
          .width('100%').textAlign(TextAlign.Center)
          .backgroundColor('#F5F5F5')
      }
    }
    .width('100%').height('100%')
    .backgroundColor('#F5F5F5')
  }
}
