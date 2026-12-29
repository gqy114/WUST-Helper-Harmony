/**
 * 校园卡挂失入口。
 *
 * 这是独立的校园卡服务页面，和 CampusLostPage 的失物招领社区保持分离。
 * 登录凭证通过 WebView Cookie 传给 lost.wustlinghang.cn，页面本身仍由服务端维护。
 */
import webview from '@ohos.web.webview';
import { router } from '@kit.ArkUI';
import { AppStorage } from '../../store/AppStorage';

const LOST_CARD_URL = 'https://lost.wustlinghang.cn';
const TAG = 'CampusLostCardPage';

@Entry
@Component
struct CampusLostCardPage {
  @State private loading: boolean = true;
  @State private error: string = '';
  @State private ready: boolean = false;
  @State private hasToken: boolean = true;
  private controller: webview.WebviewController = new webview.WebviewController();
  private active: boolean = true;
  private webAttached: boolean = false;
  private pendingLoad: boolean = false;

  aboutToAppear(): void {
    this.active = true;
    this.prepareWebView();
  }

  aboutToDisappear(): void {
    this.active = false;
  }

  onBackPress(): boolean {
    try {
      if (this.controller.accessBackward()) {
        this.controller.backward();
        return true;
      }
    } catch (e) {
      console.warn(TAG, `backward failed: ${JSON.stringify(e)}`);
    }
    router.back();
    return true;
  }

  private async prepareWebView(): Promise<void> {
    const token = (await AppStorage.getInstance().getToken()).trim();
    if (!this.active) return;
    if (!token) {
      this.hasToken = false;
      this.loading = false;
      this.error = '请先登录教务系统，再使用校园卡挂失';
      return;
    }
    try {
      await webview.WebCookieManager.configCookie(
        LOST_CARD_URL + '/',
        `token=${encodeURIComponent(token)}; Domain=wustlinghang.cn; Path=/; Secure`,
        true,
        true
      );
      if (!this.active) return;
      this.ready = true;
      if (this.webAttached) this.loadCardPage();
    } catch (e) {
      console.warn(TAG, `cookie setup failed: ${JSON.stringify(e)}`);
      if (!this.active) return;
      this.loading = false;
      this.error = '校园卡服务暂时无法打开，请稍后重试';
    }
  }

  private retry(): void {
    this.error = '';
    this.loading = true;
    if (!this.hasToken) {
      this.prepareWebView();
      return;
    }
    this.loadCardPage();
  }

  private loadCardPage(): void {
    if (!this.active) return;
    if (!this.webAttached) {
      this.pendingLoad = true;
      return;
    }
    try {
      this.pendingLoad = false;
      this.controller.loadUrl(LOST_CARD_URL);
    } catch {
      this.loading = false;
      this.error = '校园卡服务暂时无法打开';
    }
  }

  build() {
    Column() {
      Row() {
        Text('‹').fontSize(36).fontColor('#333333').width(44).textAlign(TextAlign.Center)
          .onClick(() => this.onBackPress())
        Text('校园卡挂失').fontSize(19).fontWeight(FontWeight.Bold).fontColor('#333333').layoutWeight(1)
        Text('刷新').fontSize(15).fontColor('#1ec98d').onClick(() => this.retry())
      }.width('100%').height(52).padding({ left: 8, right: 14 }).backgroundColor(Color.White)
      Divider().height(0.5).color('#EEEEEE')
      if (!this.ready) {
        Column({ space: 12 }) {
          if (this.loading) LoadingProgress().width(36).height(36).color('#1ec98d')
          Text(this.error || '正在准备校园卡服务…').fontSize(15).fontColor('#666666')
          if (this.error) Button('重试').backgroundColor('#1ec98d').fontColor(Color.White).onClick(() => this.retry())
          Button('返回').backgroundColor(Color.Transparent).fontColor('#999999').onClick(() => router.back())
        }.layoutWeight(1).width('100%').justifyContent(FlexAlign.Center).alignItems(HorizontalAlign.Center)
      } else {
        Stack() {
          Web({ src: 'about:blank', controller: this.controller, incognitoMode: true })
            .width('100%').height('100%').javaScriptAccess(true).domStorageAccess(true)
            .onControllerAttached(() => {
              if (!this.active) return;
              this.webAttached = true;
              if (this.ready || this.pendingLoad) this.loadCardPage();
            })
            .onPageBegin(() => { this.loading = true; this.error = ''; })
            .onPageEnd(() => { this.loading = false; })
            .onErrorReceive((event) => {
              if (event?.request?.isMainFrame() === false) return;
              this.loading = false;
              this.error = '校园卡服务加载失败，请检查网络后重试';
            })
          if (this.loading) {
            Column({ space: 10 }) {
              LoadingProgress().width(36).height(36).color('#1ec98d')
              Text('正在打开校园卡服务…').fontSize(13).fontColor('#999999')
            }.width('100%').height('100%').backgroundColor(Color.White)
              .justifyContent(FlexAlign.Center).alignItems(HorizontalAlign.Center)
          }
          if (this.error) {
            Column({ space: 10 }) {
              Text(this.error).fontSize(15).fontColor('#666666')
              Button('重试').backgroundColor('#1ec98d').fontColor(Color.White).onClick(() => this.retry())
            }.width('100%').height('100%').backgroundColor(Color.White)
              .justifyContent(FlexAlign.Center).alignItems(HorizontalAlign.Center)
          }
        }.layoutWeight(1).width('100%')
      }
    }.width('100%').height('100%').backgroundColor('#F5F5F5')
  }
}

