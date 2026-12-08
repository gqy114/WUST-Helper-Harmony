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
import { HomeworkStore } from '../../service/HomeworkStore';
import { AppStorage } from '../../store/AppStorage';
import { PlatformSpec, findPlatform } from '../../model/HomeworkModels';

const TAG = 'HomeworkLoginPage';
const PENDING_SYNC_KEY = 'homeworkPendingSync';

interface LoginParams {
  platformId: string;
}

@Entry
@Component
struct HomeworkLoginPage {
  @State private title: string = '登录';
  @State private platformId: string = '';
  @State private loading: boolean = true;
  @State private progress: number = 0;
  @State private errorText: string = '';
  @State private submitting: boolean = false;

  private controller: webview.WebviewController = new webview.WebviewController();
  private loginUrl: string = '';
  private spec: PlatformSpec | null = null;
  private loadTimer: number = -1;

  aboutToAppear(): void {
    const params = router.getParams() as LoginParams;
    this.platformId = params && params.platformId ? params.platformId : '';
    this.spec = findPlatform(this.platformId);
    if (!this.spec) {
      this.errorText = '未知的学习平台';
      this.loading = false;
      return;
    }
    this.title = `登录${this.spec.name}`;
    this.loginUrl = this.spec.loginUrl;
    // 页面首帧可能迟迟不结束（平台首页较重），超时后先让 Web 区域可见。
    this.loadTimer = setTimeout(() => { this.loading = false; }, 10000);
  }

  aboutToDisappear(): void {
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
      if (name && value) out[name] = value;
    }
  }

  private async collectCookies(): Promise<Record<string, string>> {
    const out: Record<string, string> = {};
    if (!this.spec) return out;
    for (let i = 0; i < this.spec.cookieDomains.length; i++) {
      const domain = this.spec.cookieDomains[i];
      const urls: string[] = [`https://${domain}/`, `https://www.${domain}/`];
      for (let j = 0; j < urls.length; j++) {
        try {
          const raw = await webview.WebCookieManager.fetchCookie(urls[j], false);
          this.parseCookieString(raw, out);
        } catch (err) {
          console.warn(TAG, `fetchCookie ${urls[j]} failed: ${err}`);
        }
      }
    }
    return out;
  }

  private async submit(): Promise<void> {
    if (this.submitting || !this.spec) return;
    this.submitting = true;
    const cookies = await this.collectCookies();
    const missing: string[] = [];
    for (let i = 0; i < this.spec.requiredCookies.length; i++) {
      const name = this.spec.requiredCookies[i];
      if (!cookies[name]) missing.push(name);
    }
    if (missing.length > 0) {
      this.submitting = false;
      promptAction.showToast({ message: '登录状态还未完成确认，请重新登录试试', duration: 2200 });
      return;
    }
    const store = HomeworkStore.getInstance();
    await store.saveCookies(this.platformId, cookies);
    await AppStorage.getInstance().setSettingString(PENDING_SYNC_KEY, this.platformId);
    this.submitting = false;
    promptAction.showToast({ message: `${this.spec.name}登录成功，正在同步作业`, duration: 1500 });
    router.back();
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
        } else {
          Text('完成').fontSize(17).fontWeight(FontWeight.Medium).fontColor(Color.White)
            .padding({ left: 14, right: 14, top: 6, bottom: 6 })
            .borderRadius(14).backgroundColor('#33FFFFFF')
            .onClick(() => this.submit())
        }
      }.width('100%').height(88).padding({ left: 22, right: 18 }).backgroundColor('#20C894')

      Row() {
        Text('登录完成后点右上角「完成」，只保存本平台所需的登录凭据。')
          .fontSize(13).fontColor('#5F6267').layoutWeight(1).maxLines(2)
      }.width('100%').padding({ left: 16, right: 16, top: 8, bottom: 8 }).backgroundColor('#FFF7E6')

      Stack() {
        if (this.errorText) {
          Column() {
            Text(this.errorText).fontSize(16).fontColor('#5F6267')
          }.width('100%').height('100%').justifyContent(FlexAlign.Center)
        } else {
          Web({ src: this.loginUrl, controller: this.controller })
            .javaScriptAccess(true)
            .domStorageAccess(true)
            .databaseAccess(true)
            .multiWindowAccess(false)
            .onPageBegin(() => { this.hideLoading(); })
            .onPageEnd(() => { this.hideLoading(); })
            .onErrorReceive(() => {
              this.errorText = '登录页加载失败，请检查网络后重试';
            })
            .width('100%').height('100%')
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
