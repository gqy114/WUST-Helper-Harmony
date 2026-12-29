/**
 * HomeworkLoginPage.ets — 学习平台登录与 Cookie 采集
 *
 * 迁移来源：AndroidWustHelper ui/activity/HomeworkWebLoginActivity.java
 *           + res/layout/activity_homework_web_login.xml
 *
 * 登录在系统 WebView 内完成，用户手动点「完成」后按平台域名读取 Cookie，
 * 只保留平台需要的键，保存在本机（按学号隔离），随后通知作业页立即同步。
 */
import router from '@ohos.router';
import webview from '@ohos.web.webview';
import { promptAction } from '@kit.ArkUI';
import { url } from '@kit.ArkTS';
import { HomeworkHttp } from '../../net/HomeworkHttp';
import { HomeworkAccount, HomeworkStore } from '../../service/HomeworkStore';
import { PlatformSpec, findPlatform } from '../../model/HomeworkModels';

const TAG = 'HomeworkLoginPage';

interface LoginParams {
  platformId: string;
  detailUrl?: string;
  title?: string;
}

@Entry
@Component
struct HomeworkLoginPage {
  @State private title: string = '登录';
  private platformId: string = '';
  @State private account: HomeworkAccount | null = null;
  @State private loading: boolean = true;
  @State private progress: number = 0;
  @State private errorText: string = '';
  @State private submitting: boolean = false;
  private websiteOnly: boolean = false;

  private controller: webview.WebviewController = new webview.WebviewController();
  private loginUrl: string = '';
  private detailUrl: string = '';
  private spec: PlatformSpec | null = null;
  private loadTimer: number = -1;
  private active: boolean = false;

  aboutToAppear(): void {
    this.active = true;
    const params = router.getParams() as LoginParams;
    this.platformId = params && params.platformId ? params.platformId : '';
    this.spec = findPlatform(this.platformId);
    this.detailUrl = params?.detailUrl ?? '';
    this.websiteOnly = this.spec?.websiteOnly === true && !this.detailUrl;
    if (!this.spec || (!this.spec.supported && !this.websiteOnly)) {
      this.errorText = '未知的学习平台';
      this.loading = false;
      return;
    }
    const rootDomain = this.platformId === 'pta' ? 'pintia.cn'
      : (this.platformId === 'zhihuishu' ? 'zhihuishu.com' : 'chaoxing.com');
    if (this.detailUrl && !HomeworkHttp.isPlatformUrl(this.detailUrl, rootDomain)) {
      this.errorText = '无法打开此学习平台地址';
      this.loading = false;
      return;
    }
    this.title = this.detailUrl ? params?.title || '作业详情' : `登录${this.spec.name}`;
    this.loginUrl = this.spec.loginUrl;
    if (!this.websiteOnly) this.loadAccount();
    // 平台网页较重时，打开超时后先让 Web 区域可见。
    this.loadTimer = setTimeout(() => { this.loading = false; }, 10000);
  }

  private async loadAccount(): Promise<void> {
    try {
      const account = await HomeworkStore.getInstance().currentAccount();
      if (!this.active) return;
      if (!account) {
        this.errorText = '请先登录武科大助手';
        this.hideLoading();
        return;
      }
      this.account = account;
    } catch {
      this.errorText = '暂时无法读取账号状态，请返回后重试';
      this.hideLoading();
      return;
    }
  }

  aboutToDisappear(): void {
    this.active = false;
    if (this.loadTimer !== -1) {
      clearTimeout(this.loadTimer);
      this.loadTimer = -1;
    }
  }

  private hideLoading(): void {
    this.loading = false;
    if (this.loadTimer !== -1) {
      clearTimeout(this.loadTimer);
      this.loadTimer = -1;
    }
  }

  private parseCookieString(raw: string, out: Record<string, string>): void {
    if (!raw) return;
    const segments = raw.split(';');
    for (let i = 0; i < segments.length; i++) {
      const pair = segments[i].trim();
      const index = pair.indexOf('=');
      if (index <= 0) continue;
      const name = pair.substring(0, index).trim();
      const value = pair.substring(index + 1).trim();
      if (value && this.spec?.requiredCookies.includes(name) && !out[name]) out[name] = value;
    }
  }

  private async collectCookies(): Promise<Record<string, string>> {
    const out: Record<string, string> = {};
    if (!this.spec) return out;
    for (let i = 0; i < this.spec.cookieDomains.length; i++) {
      const domain = this.spec.cookieDomains[i];
      try {
        const raw = await webview.WebCookieManager.fetchCookie(`https://${domain}/`, true);
        this.parseCookieString(raw, out);
      } catch {
        console.warn(TAG, 'platform cookie unavailable');
      }
    }
    return out;
  }

  private async openDetail(): Promise<void> {
    const account = this.account;
    const spec = this.spec;
    if (!account || !spec || !this.detailUrl) return;
    const store = HomeworkStore.getInstance();
    try {
      const cookies = await store.loadCookies(account, spec.id);
      if (!this.active || !store.isCurrent(account)) return;
      if (!store.hasRequiredCookies(spec.requiredCookies, cookies)) {
        this.errorText = '平台登录已失效，请返回作业安排重新登录';
        this.hideLoading();
        return;
      }
      const origin = new url.URL(this.detailUrl).origin + '/';
      for (const name of spec.requiredCookies) {
        if (!this.active || !store.isCurrent(account)) return;
        const value = cookies[name];
        if (/[\x00-\x20\x7f;,]/.test(value)) throw new Error('平台登录凭据格式异常');
        await webview.WebCookieManager.configCookie(origin, `${name}=${value}; Path=/; Secure; HttpOnly`, true, true);
      }
      if (this.active && store.isCurrent(account)) this.controller.loadUrl(this.detailUrl);
    } catch {
      if (!this.active) return;
      this.errorText = '无法打开作业详情，请重新登录平台后重试';
      this.hideLoading();
    }
  }

  private async submit(): Promise<void> {
    const spec = this.spec;
    const account = this.account;
    const store = HomeworkStore.getInstance();
    if (this.websiteOnly || !spec || !account || this.submitting) return;
    if (!store.isCurrent(account)) {
      promptAction.showToast({ message: '账号已切换，请重新打开平台登录页' });
      return;
    }
    this.submitting = true;
    try {
      const cookies = await this.collectCookies();
      if (!this.active || !store.isCurrent(account)) return;
      if (!store.hasRequiredCookies(spec.requiredCookies, cookies)) {
        promptAction.showToast({ message: '请先完成平台登录，再点击完成', duration: 2200 });
        return;
      }
      await store.saveCookies(account, spec.id, cookies);
      if (!this.active || !store.isCurrent(account)) return;
      store.queueSync(account, spec.id);
      router.back();
    } catch {
      if (this.active) promptAction.showToast({ message: '保存平台登录状态失败，请重试' });
    } finally {
      this.submitting = false;
    }
  }

  build() {
    Column() {
      Row() {
        Image($r('app.media.ic_arrow_left')).width(26).height(26).objectFit(ImageFit.Contain)
          .fillColor(Color.White).onClick(() => router.back())
        Text(this.title).fontSize(24).fontWeight(FontWeight.Bold).fontColor(Color.White)
          .margin({ left: 16 }).layoutWeight(1).maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        if (this.submitting) {
          LoadingProgress().width(24).height(24).color(Color.White)
        } else if (this.account && !this.errorText && !this.detailUrl) {
          Text('完成').fontSize(17).fontWeight(FontWeight.Medium).fontColor(Color.White)
            .padding({ left: 14, right: 14, top: 6, bottom: 6 })
            .borderRadius(14).backgroundColor('#33FFFFFF')
            .onClick(() => this.submit())
        }
      }.width('100%').height(88).padding({ left: 22, right: 18 }).backgroundColor('#20C894')

      if (!this.detailUrl) {
        Row() {
          Text(this.websiteOnly ? '此入口可打开智慧树官网，作业同步暂未开放。' :
            '登录完成后点右上角「完成」，只保存本平台所需的登录凭据。')
            .fontSize(13).fontColor('#5F6267').layoutWeight(1).maxLines(2)
        }.width('100%').padding({ left: 16, right: 16, top: 8, bottom: 8 }).backgroundColor('#FFF7E6')
      }

      Stack() {
        if (this.websiteOnly || this.account) {
          Web({ src: this.detailUrl ? 'about:blank' : this.loginUrl, controller: this.controller, incognitoMode: true })
            .onControllerAttached(() => { if (this.detailUrl) this.openDetail(); })
            .javaScriptAccess(true)
            .domStorageAccess(true)
            .databaseAccess(true)
            .multiWindowAccess(false)
            .onPageBegin((event) => {
              if (this.detailUrl && event?.url === 'about:blank') return;
              this.errorText = '';
              this.hideLoading();
            })
            .onPageEnd((event) => { if (!this.detailUrl || event?.url !== 'about:blank') this.hideLoading(); })
            .onErrorReceive((event) => {
              if (!event?.request?.isMainFrame()) return;
              this.errorText = '登录页加载失败，请检查网络后重试';
              this.hideLoading();
            })
            .width('100%').height('100%')
        }
        if (this.errorText) {
          Column({ space: 12 }) {
            Text(this.errorText).fontSize(16).fontColor('#5F6267')
            if (this.websiteOnly || this.account) {
              Button('重试').onClick(() => {
                if (this.detailUrl) this.openDetail();
                else this.controller.loadUrl(this.loginUrl);
              })
            }
          }.width('100%').height('100%').justifyContent(FlexAlign.Center).backgroundColor(Color.White)
        }
        if (this.loading && !this.errorText) {
          Column() {
            LoadingProgress().width(42).height(42).color('#20C894')
            Text('正在打开登录页…').fontSize(15).fontColor('#5F6267').margin({ top: 12 })
          }.width('100%').height('100%').justifyContent(FlexAlign.Center).backgroundColor(Color.White)
        }
      }.layoutWeight(1).width('100%')
    }.width('100%').height('100%').backgroundColor('#F4F5F7')
  }
}
