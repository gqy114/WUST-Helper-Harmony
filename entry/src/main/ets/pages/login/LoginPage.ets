/**
 * LoginPage.ets — 登录页
 *
 * 迁移来源：LoginMvpActivity.java + activity_login.xml
 * + LoginPresenter.java + LoginModel.java + ErrorLoginDialog.java
 *
 * 文件路径：entry/src/main/ets/pages/login/LoginPage.ets
 */
import promptAction from '@ohos.promptAction';
import netConnection from '@ohos.net.connection';

import { AppStorage } from '../../store/AppStorage';
import { CourseStore } from '../../store/CourseStore';
import { ApiService } from '../../net/ApiService';
import { HomeContentApi } from '../../net/HomeContentApi';
import type { HomeNotice } from '../../net/HomeContentApi';
import { DeviceAppAuth, DeviceLoginData, UndergradDeviceLogin } from '../../net/UndergradDeviceLogin';
import type { SchoolChallengeField, SchoolVerificationAnswer, SchoolVerificationPrompt } from '../../net/UndergradDeviceLogin';
import { RouterUtil } from '../../utils/RouterUtil';
import { LoginHelpContent } from '../../components/LoginHelpContent';
import { AppUpdateService } from '../../service/AppUpdateService';
import { common } from '@kit.AbilityKit'
import { router } from '@kit.ArkUI';

import { BaseResponse, TokenDataContent, GraduateLoginDataContent } from '../../model/BaseResponse';
// ═══════════════════════════════════════════════ 常量 ═══════════════════════════════════════════════

const TAG = 'LoginPage';
const C_THEME = '#1ec98d';
const C_GRAY = '#d0d0d0';
const C_LINK = '#a2a1a1';
const C_CONFIRM = '#2785ef';
const TIMEOUT_LOGIN = 20_000;
const TIMEOUT_COURSE = 28_000;
const URL_VOLUNTEER = 'https://volunteer.wustlinghang.cn';

// ═══════════════════════════════════════════════ ErrorLoginDialog═══════════════════════════════════════════════

@CustomDialog
struct ErrorLoginDialog {
  controller?: CustomDialogController;
  title: string = '错误登录提醒';
  content: string = '';
  onClose?: () => void;
  onHelp?: () => void;

  build() {
    Column() {
      Text(this.title)
        .fontSize(this.title.includes('锁定') ? 22 : 19)
        .fontWeight(FontWeight.Bold)
        .fontColor(this.title.includes('锁定') ? '#C9C14239' : '#333')
        .margin({ top: 10 })
      Scroll() {
        Text(this.content)
          .fontSize(15)
          .fontColor('#666')
          .lineHeight(22)
          .textAlign(TextAlign.Start)
          .width('100%')
          .padding({ left: 16, right: 16, top: 12, bottom: 12 })
      }.height(180).width('100%')
      Row() {
        Text('暂不需要').fontSize(16).fontColor('#666').height(32).layoutWeight(1).textAlign(TextAlign.Center)
          .onClick(() => this.onClose?.())
        Text('').width(1).height(20).backgroundColor('#e0e0e0')
        Text('寻求帮助').fontSize(16).fontColor(C_CONFIRM).height(32).layoutWeight(1).textAlign(TextAlign.Center)
          .onClick(() => {
            this.onClose?.();
            // 同页浮层：不再新建页面，点击到可见变化只差一次状态刷新。
            this.onHelp?.();
          })
      }.width('100%').padding(10)
    }.width('85%').backgroundColor(Color.White).borderRadius(12)
  }
}

// ═══════════════════════════════════════════════ LoadingDialog═══════════════════════════════════════════════

@CustomDialog
struct LoadingDialog {
  controller?: CustomDialogController;
  @State message: string = '登录中...';
  onClose?: () => void;

  build() {
    Column() {
      LoadingProgress().width(40).height(40).color(C_THEME)
      Text(this.message).fontSize(15).fontColor('#333').margin({ top: 12 })
    }.padding(30).backgroundColor(Color.White).borderRadius(12)
    .shadow({ radius: 8, color: '#20000000', offsetY: 4 })
    .width(180).height(130).alignItems(HorizontalAlign.Center).justifyContent(FlexAlign.Center)
  }
}

@CustomDialog
struct TwoVerifyDialog {
  controller?: CustomDialogController;
  phone: string = '';
  onSend?: () => void;
  onSubmit?: (code: string) => void;
  @State private code: string = '';
  build() {
    Column() {
      Text('需要短信验证').fontSize(20).fontWeight(FontWeight.Bold).fontColor('#333').margin({ top: 16 })
      Text(`验证码将发送至 ${this.phone || '绑定手机号'}`).fontSize(14).fontColor('#777').margin({ top: 12 })
      Row() {
        TextInput({ placeholder: '请输入验证码' }).layoutWeight(1).height(44).onChange((v: string) => this.code = v)
        Text('发送验证码').fontSize(14).fontColor(C_THEME).margin({ left: 10 }).onClick(() => this.onSend?.())
      }.width('88%').margin({ top: 18 })
      Row() {
        Text('取消').fontSize(16).fontColor('#777').layoutWeight(1).textAlign(TextAlign.Center).onClick(() => this.controller?.close())
        Text('验证登录').fontSize(16).fontColor(C_THEME).layoutWeight(1).textAlign(TextAlign.Center)
          .onClick(() => this.onSubmit?.(this.code))
      }.width('88%').margin({ top: 22, bottom: 16 })
    }.width('84%').backgroundColor(Color.White).borderRadius(12).alignItems(HorizontalAlign.Center)
  }
}

// ═══════════════════════════════════════════════ UpdateDialog═══════════════════════════════════════════════

@CustomDialog
struct UpdateDialog {
  controller?: CustomDialogController;
  onClose?: () => void;

  build() {
    Column() {
      Text('发现新版本').fontSize(19).fontWeight(FontWeight.Bold).fontColor('#333').margin({ top: 16 })
      Text('请前往应用商店更新到最新版本').fontSize(14).fontColor('#666').padding(16)
      Text('知道了').fontSize(16).fontColor(C_THEME).onClick(() => this.onClose?.()).margin({ bottom:
      16 })
    }.width('80%').backgroundColor(Color.White).borderRadius(12).alignItems(HorizontalAlign.Center)
  }
}

// ═══════════════════════════════════════════════ LoginPage 主页面═══════════════════════════════════════════════

@Entry
@Component
struct LoginPage {
  // ── @State 变量 ──
  @State private studentId: string = '';
  @State private password: string = '';
  @State private isPasswordVisible: boolean = false;
  @State private isGraduate: boolean = false;
  @State private showVolunteer: boolean = true;
  @State private loadingMessage: string = '登录中...';
  @State private isShowLoadingDialog: boolean = false;
  @State private isShowErrorDialog: boolean = false;
  @State private errorTitle: string = '';
  @State private errorContent: string = '';
  @State private showTwoVerifyPanel: boolean = false;
  @State private verifyCode: string = '';
  @State private schoolVerification: SchoolVerificationPrompt | undefined = undefined;
  @State private schoolCode: string = '';
  @State private useCampusProxy: boolean = false;
  @State private campusProxyReady: boolean = false;
  @State private savingCampusProxy: boolean = false;
  private challengeValues: Record<string, string> = {};
  @State private loginNotices: HomeNotice[] = [];
  @State private noticeOpen: boolean = false;
  @State private helpOpen: boolean = false;
  @State private noticeIndex: number = 0;
  private noticeRequest: number = 0;
  private noticeAutoAllowed: boolean = true;
  private answerSchoolVerification?: (answer: SchoolVerificationAnswer) => void;
  private cancelDeviceLogin?: () => void;
  private verifyState: string = '';
  private verifyStudentId: string = '';
  private verifyPassword: string = '';
  private verifying: boolean = false;
  // ── 内部状态 ──
  private errorCount: Record<string, number> = {};
  private isLoggingIn: boolean = false;
  // 每次登录尝试递增；超时/重试后旧请求的结果必须丢弃。
  private loginAttempt: number = 0;
  private courseFinished: boolean = false;
  private loginTimer?: number;
  private courseTimer?: number;
  private navigationTimer?: number;
  private semester: number = 1;
  private isPageAlive: boolean = false;
  private semesterStr: string = "";

  // ══════════ 生命周期 ══════════

  aboutToAppear(): void {
    console.info(TAG, 'aboutToAppear');
    this.isPageAlive = true;
    try {
      AppStorage.getInstance().init(getContext(this) as common.UIAbilityContext);
    } catch {
      console.warn(TAG, 'AppStorage init failed');
    }
  }

  onPageShow(): void {
    console.info(TAG, 'onPageShow');
    this.initDialogs();
    this.restoreCredentials();
    this.loadLoginNotices();
    this.loadCampusProxyPreference();
    AppUpdateService.getInstance().onStartupPageReady(this.getUIContext().getHostContext() as common.UIAbilityContext);
  }

  private async loadCampusProxyPreference(): Promise<void> {
    try {
      const enabled = await AppStorage.getInstance().getSettingBool('useCampusProxy', false);
      if (this.isPageAlive && !this.savingCampusProxy) this.useCampusProxy = enabled;
    } catch {
      console.warn(TAG, 'campus proxy preference unavailable');
    } finally {
      this.campusProxyReady = true;
    }
  }

  private async changeCampusProxyPreference(enabled: boolean): Promise<void> {
    if (!this.campusProxyReady || this.savingCampusProxy || this.isLoggingIn) return;
    const previous = this.useCampusProxy;
    this.savingCampusProxy = true;
    // 先乐观更新开关，保存失败时回滚，避免开关显示与持久化状态不一致。
    this.useCampusProxy = enabled;
    try {
      await AppStorage.getInstance().setSettingBool('useCampusProxy', enabled);
    } catch {
      this.useCampusProxy = previous;
      promptAction.showToast({ message: '校园网代理设置保存失败，请重试' });
    } finally {
      this.savingCampusProxy = false;
    }
  }

  onBackPress(): boolean {
    if (this.helpOpen) {
      this.helpOpen = false;
      return true;
    }
    if (this.noticeOpen) {
      this.dismissLoginNotice();
      return true;
    }
    if (this.isShowErrorDialog) {
      this.isShowErrorDialog = false;
      return true;
    }
    if (this.showTwoVerifyPanel) {
      this.showTwoVerifyPanel = false;
      return true;
    }
    if (this.cancelDeviceLogin) {
      this.cancelDeviceLogin();
      return true;
    }
    if (this.isLoggingIn) {
      console.info(TAG, 'back blocked - logging in');
      return true;
    }
    return false;
  }

  onPageHide(): void {
    this.clearTimers();
    this.noticeRequest++;
    this.noticeOpen = false;
  }

  aboutToDisappear(): void {
    this.clearTimers();
    this.isPageAlive = false;
    this.noticeRequest++;
    this.cancelDeviceLogin?.();
  }

  private sanitizeNoticeContent(content: string): string {
    const raw = (content || '').trim();
    const cleaned = raw
      .replace(/[^。\n！？；，,]*底部[^。\n！？；，,]*检查更新[^。\n！？；，,]*[。！？；，,]?/g, '')
      .replace(/^[，,、；：。！？\s]+/, '')
      .replace(/[ \t]{2,}/g, ' ')
      .replace(/\n{3,}/g, '\n\n')
      .trim();
    return cleaned || raw;
  }

  private noticeSignature(notices: HomeNotice[]): string {
    return notices.map((n: HomeNotice) => `${n.id}|${n.updateTime}|${n.title}|${n.content}`).join('||');
  }

  private dismissLoginNotice(): void {
    this.noticeOpen = false;
    const sig = this.noticeSignature(this.loginNotices);
    if (sig) {
      AppStorage.getInstance().setSettingString('loginNoticeSeenSig', sig).catch(() => {});
    }
  }

  private async loadLoginNotices(): Promise<void> {
    const request = ++this.noticeRequest;
    try {
      const notices = await HomeContentApi.preLoginNotices();
      if (!this.isPageAlive || this.noticeRequest !== request || this.noticeOpen) return;
      this.loginNotices = notices;
      if (notices.length && this.noticeAutoAllowed && !this.helpOpen && !this.isLoggingIn && !this.showTwoVerifyPanel &&
        !this.schoolVerification && !this.isShowErrorDialog && !this.isShowLoadingDialog) {
        const seenSig = await AppStorage.getInstance().getSettingString('loginNoticeSeenSig', '');
        if (!this.isPageAlive || this.noticeRequest !== request || this.noticeOpen || !this.noticeAutoAllowed) return;
        if (this.noticeSignature(notices) !== seenSig) {
          this.openLoginNotices();
        }
      }
    } catch {
      // An unavailable bulletin must not prevent access to the login form.
    }
  }

  private openLoginNotices(): void {
    if (this.helpOpen || this.isLoggingIn || this.schoolVerification || this.showTwoVerifyPanel ||
      this.isShowErrorDialog || this.isShowLoadingDialog) return;
    this.noticeIndex = 0;
    this.noticeAutoAllowed = false;
    this.noticeOpen = true;
  }

  private openLoginHelp(): void {
    this.noticeOpen = false;
    this.noticeAutoAllowed = false;
    this.helpOpen = true;
  }

  private nextLoginNotice(): void {
    if (this.noticeIndex + 1 < this.loginNotices.length) this.noticeIndex++;
    else this.dismissLoginNotice();
  }

  private noticeHeadline(): string {
    return this.loginNotices.map((notice: HomeNotice) =>
      ('【' + notice.title + '】' + this.sanitizeNoticeContent(notice.content)).replace(/\s+/g, ' ')).join('   ·   ');
  }
  // ══════════ 恢复凭据 & 检查协议 ══════════

  private async restoreCredentials(): Promise<void> {
    try {
      const s = AppStorage.getInstance();
      const sid = await s.getStudentId();
      if (sid?.trim()) this.studentId = sid;
    } catch {
      console.warn(TAG, 'restore error');
    }
  }

  // ══════════ 切换 研究生/本科 ══════════

  private onSwitchChanged(): void {
    this.showVolunteer = !this.isGraduate;
  }

  // ══════════ 登录按钮点击 ══════════

  private onLoginClick(): void {
    this.noticeAutoAllowed = false;
    console.info(TAG, 'onLoginClick entered');
    const sid = this.studentId.trim();
    const pwd = this.password;
    if (sid.length !== 12) {
      console.info(TAG, 'onLoginClick validation failed, sidLen=' + sid.length);
      promptAction.showToast({ message: '请输入正确的学号(12位)', duration: 2000 });
      return;
    }
    if (pwd.length <= 0) {
      console.info(TAG, 'onLoginClick validation failed, password empty');
      promptAction.showToast({ message: '请输入密码', duration: 2000 });
      return;
    }
    console.info(TAG, 'onLoginClick validation passed, calling doLogin');
    this.doLogin(sid, pwd);

  }

  // ══════════ 检查网络 ══════════

  private async checkNetwork(): Promise<boolean> {
    try {
      const netHandle = await netConnection.getDefaultNet();
      const caps = await netConnection.getNetCapabilities(netHandle);
      // 有非空 NetCapabilities 对象 → 网络可用
      if (!caps) {
        return false;
      }
      return caps !== null && caps !== undefined;
    } catch {
      console.error(TAG, 'checkNetwork: network check failed');
      // 网络不可达或未连接 → 返回 false
      return false;
    }
  }

  // ══════════ 执行登录 ══════════

  private async doLogin(sid: string, pwd: string): Promise<void> {
    if (this.isLoggingIn || this.verifying || this.savingCampusProxy) return;
    this.isLoggingIn = true;
    const attempt = ++this.loginAttempt;
    const isGraduate = this.isGraduate;
    this.semesterStr = this.calcSemester();
    await AppStorage.getInstance().setSemester(this.semesterStr);
    this.showLoading('\u767b\u5f55\u4e2d...');
    // 研究生登录需要后端现登录研究生系统（aTrust 网关 + 验证码），耗时明显更长。
    this.startLoginTimer(isGraduate ? 60000 : TIMEOUT_LOGIN);

    try {
      let resp: BaseResponse<TokenDataContent | GraduateLoginDataContent>;
      let deviceData: DeviceLoginData | undefined = undefined;
      let deviceDialog: string | undefined;
      if (isGraduate) {
        resp = await ApiService.loginGraduate(sid, pwd);
      } else if (await AppStorage.getInstance().getUseMock()) {
        resp = await ApiService.loginUndergrad(sid, pwd);
      } else {
        // 新版校外验证需要设备登录连接贯穿整个认证流程。
        try {
          let allowCampusFallback = false;
          try {
            allowCampusFallback = await AppStorage.getInstance().getSettingBool('useCampusProxy', false);
          } catch {
            console.warn(TAG, 'campus proxy preference unavailable, using direct connection');
          }
          if (!this.isPageAlive || attempt !== this.loginAttempt) return;
          const outcome = await UndergradDeviceLogin.login(sid, pwd, {
            prompt: (challenge: SchoolVerificationPrompt) => this.requestSchoolVerification(challenge),
            setCancel: (cancel: () => void) => { this.cancelDeviceLogin = cancel; }
          }, allowCampusFallback);
          if (outcome.code === 499) {
            this.clearLoginTimer();
            this.hideLoading();
            this.isLoggingIn = false;
            return;
          }
          deviceDialog = outcome.dialog;
          if (outcome.code === 200 && outcome.data?.token?.trim()) {
            deviceData = outcome.data;
            const tokenData: TokenDataContent = {
              token: outcome.data.token,
              student_id: outcome.data.student_id || sid,
              student_type: 'undergrad'
            };
            resp = { code: 200, msg: outcome.message, data: tokenData };
          } else {
            resp = outcome.code === 200
              ? { code: 502, msg: '登录响应缺少教务会话，请稍后再试' }
              : { code: outcome.code, msg: outcome.message };
          }
        } catch (deviceError) {
          if (!this.isPageAlive || attempt !== this.loginAttempt) return;
          const message = (deviceError as Error).message || '登录连接中断，请稍后再试';
          resp = { code: 503, msg: message };
        } finally {
          this.cancelDeviceLogin = undefined;
          this.resolveSchoolVerification({ action: 'cancel' });
        }
      }
      if (!this.isPageAlive || attempt !== this.loginAttempt) return;
      this.clearLoginTimer();

      if (!isGraduate) {
        const undergradData = resp.data as TokenDataContent | undefined;
        if (resp.code === 428 && undergradData?.state) {
          this.hideLoading();
          this.isLoggingIn = false;
          this.showTwoVerify(undergradData.state, undergradData.phone ?? '', sid, pwd);
          return;
        }
      }

      if (resp && (resp.code === 200 || String(resp.code) === '200' || resp.code === 0 || resp.code === 10000 || resp.code === 11000)) {
        if (!isGraduate && !(resp.data as TokenDataContent | undefined)?.token?.trim()) {
          this.hideLoading();
          this.isLoggingIn = false;
          this.handleLoginFail(sid, '登录响应缺少教务会话，请稍后再试', false);
          return;
        }
        const s = AppStorage.getInstance();
        // 切换账号/身份时必须丢掉上一个账号的课表存档，否则新账号会显示别人的课表。
        const prevSid = await s.getStudentId();
        const prevGraduate = await s.getIsGraduate();
        if (!this.isPageAlive || attempt !== this.loginAttempt) return;
        await this.prepareLoginAccount(s, sid, isGraduate, prevSid, prevGraduate);
        if (!this.isPageAlive || attempt !== this.loginAttempt) return;
        if (resp.data) {
          if (isGraduate) {
            const gdata = resp.data as GraduateLoginDataContent;
            // 先切到本次登录的账号，再读写按学号隔离的昵称。
            await this.saveLoginData(`grad_${sid}`, resp.msg ?? '登录成功', sid, pwd);
            if (gdata.name) {
              await s.setRealName(gdata.name);
              const savedNickname = await s.getUserName();
              if (!savedNickname?.trim() || savedNickname === '木有设置' || savedNickname === '未设置昵称') {
                await s.setUserName(gdata.name);
              }
            }
            if (gdata.college) await s.setCollege(gdata.college);
            if (gdata.major) await s.setMajor(gdata.major);
            // 研究生没有教务 Cookie，课表 / 培养方案都要用保存下来的学号密码现登录。
            console.info(TAG, 'graduate login, credentials saved');
          } else {
            const tdata = resp.data as TokenDataContent;
            if (tdata.token) {
              await s.setStudentId(sid);
              await s.setToken(tdata.token);
              await s.setMessage(resp.msg ?? '');
              await s.setTokenUpdateTime(Date.now());
              await s.setTokenLastUseTime(Date.now());
              await s.setPassword(pwd);
              await s.setIsLogin(true);
              if (deviceData?.appAuth) await this.saveDeviceAppAuth(deviceData.appAuth, sid);
              console.info(TAG, 'login token saved');
            }
          }
        }
        this.hideLoading();
        this.isLoggingIn = false;
        promptAction.showToast({ message: '登录成功，准备跳转', duration: 1500 });
        this.clearTimers();
        console.info(TAG, 'navigating to MainPage');
        this.navigationTimer = setTimeout(() => {
          this.navigationTimer = undefined;
          if (!this.isPageAlive || attempt !== this.loginAttempt) return;
          router.pushUrl({ url: 'pages/main/MainPage' }).catch((err: Error) => {
            console.error(TAG, 'pushUrl failed: ' + JSON.stringify(err));
          });
        }, 300);

      } else {
        this.hideLoading();
        this.isLoggingIn = false;
        if (deviceDialog) {
          this.showErrorDialog(resp.msg ?? '需要完成学校认证', deviceDialog);
        } else if (!isGraduate && (resp?.msg ?? '').indexOf('校外验证后未返回门户票据') >= 0) {
          this.showErrorDialog('校外验证后未能进入门户',
            '学校未返回继续登录所需的门户票据，本次登录会话已结束。请先在学校统一认证网页确认能否登录；如果网页能登录，请反馈失败时间和这条提示。');
        } else if (!isGraduate && String(resp?.code) === '502' && (resp?.msg ?? '').indexOf('教务系统登录失败') >= 0) {
          this.showErrorDialog('本科教务登录未完成',
            '学校认证已返回，但教务会话没有建立。请先确认学号、密码是否正确，账号是否被锁定；如果学校教务网页可以正常登录，请稍后重试，并把这条提示反馈给管理员。');
        } else if (Number(resp?.code) >= 500) {
          const rawMsg = (resp?.msg ?? '').trim();
          const isCredentialError = /密码|口令|(?:用户名|学号|账号).{0,6}(?:错误|不正确|不存在|无效|锁定|冻结|禁用)/.test(rawMsg);
          if (isCredentialError) {
            this.handleLoginFail(sid, rawMsg, true);
          } else {
            const detail = rawMsg.length > 0 && !/^[a-z0-9\s:._\-/()]+$/i.test(rawMsg)
              ? `${rawMsg}\n\n请稍后重试；如持续出现，请点击「寻求帮助」查看说明。`
              : `服务器或教务系统暂时异常（状态码 ${String(resp?.code)}），请稍后重试；如持续出现，请点击「寻求帮助」查看说明。`;
            this.showErrorDialog('登录服务暂时不可用', detail);
          }
        } else {
          this.handleLoginFail(sid, resp?.msg ?? '登录失败', resp?.code === 400 || resp?.code === 401 || resp?.code === 403);
        }
      }
    } catch {
      if (!this.isPageAlive || attempt !== this.loginAttempt) return;
      this.clearLoginTimer();
      this.hideLoading();
      this.isLoggingIn = false;
      promptAction.showToast({ message: '\u767b\u5f55\u8bf7\u6c42\u5931\u8d25\uff0c\u8bf7\u68c0\u67e5\u7f51\u7edc', duration: 3000 });
      console.error(TAG, 'login error');
    }
  }

  private requestSchoolVerification(challenge: SchoolVerificationPrompt): Promise<SchoolVerificationAnswer> {
    if (!this.isPageAlive) {
      const answer: SchoolVerificationAnswer = { action: 'cancel' };
      return Promise.resolve(answer);
    }
    this.clearLoginTimer();
    this.hideLoading();
    this.schoolCode = '';
    this.challengeValues = {};
    this.schoolVerification = challenge;
    return new Promise<SchoolVerificationAnswer>((resolve) => { this.answerSchoolVerification = resolve; });
  }

  private resolveSchoolVerification(answer: SchoolVerificationAnswer): void {
    const resolve = this.answerSchoolVerification;
    this.answerSchoolVerification = undefined;
    this.schoolVerification = undefined;
    this.schoolCode = '';
    this.challengeValues = {};
    resolve?.(answer);
  }

  private submitSchoolVerification(action: string): void {
    const code = this.schoolCode.trim();
    if ((action === 'sms' && !/^\d{4,8}$/.test(code)) || (action === 'code' && !/^\d{6}$/.test(code))) {
      const message = action === 'sms' ? '请输入 4 至 8 位短信验证码' : '请输入「数盾OTP」中的六位动态码';
      promptAction.showToast({ message, duration: 2000 });
      return;
    }
    this.showLoading(action === 'send' ? '正在获取短信验证码…' : '正在验证…');
    this.startLoginTimer();
    this.resolveSchoolVerification(action === 'send' ? { action } : { action, code });
  }

  private submitSchoolChallenge(challenge: SchoolVerificationPrompt): void {
    const values: Record<string, string> = {};
    for (const field of challenge.fields ?? []) {
      const value = this.challengeValues[field.name] ?? '';
      if (field.required !== false && value.trim().length === 0) {
        promptAction.showToast({ message: '请填写' + this.challengeText(field.label, '所需信息') });
        return;
      }
      values[field.name] = value;
    }
    this.showLoading('正在验证…');
    this.startLoginTimer();
    this.resolveSchoolVerification({ action: 'submit', values });
  }

  private challengeText(value: string | undefined, fallback: string = ''): string {
    return typeof value === 'string' ? value.slice(0, 240) : fallback;
  }

  private challengeImage(value: string | undefined): string {
    if (typeof value !== 'string' || value.length > 256 * 1024) return '';
    const encoded = value.replace(/^data:image\/png;base64,/, '');
    return /^iVBORw0KGgo[A-Za-z0-9+/=\r\n]+$/.test(encoded) ? 'data:image/png;base64,' + encoded : '';
  }

  @Builder
  private schoolChallengePanel(challenge: SchoolVerificationPrompt) {
    Stack() {
      Column().width('100%').height('100%').backgroundColor('#66000000').onClick(() => {})
      Scroll() {
        Column({ space: 12 }) {
          Text(this.challengeText(challenge.title, '学校安全验证')).fontSize(20).fontWeight(FontWeight.Bold)
          if (this.challengeText(challenge.subtitle)) Text(this.challengeText(challenge.subtitle)).fontSize(14)
          if (this.challengeText(challenge.message)) Text(this.challengeText(challenge.message)).fontSize(14)
          if (this.challengeImage(challenge.image_base64)) {
            Image(this.challengeImage(challenge.image_base64)).height(104).width('100%').objectFit(ImageFit.Contain)
          }
          ForEach(challenge.fields ?? [], (field: SchoolChallengeField) => {
            Column({ space: 4 }) {
              if (this.challengeText(field.label)) Text(this.challengeText(field.label)).fontSize(14)
              TextInput({ placeholder: this.challengeText(field.hint, '请输入') }).maxLength(256)
                .enableAutoFill(false)
                .type(field.type === 'number' ? InputType.Number : (field.type === 'password' ? InputType.Password : InputType.Normal))
                .onChange((value: string) => { this.challengeValues[field.name] = value; })
            }.width('100%').alignItems(HorizontalAlign.Start)
          }, (field: SchoolChallengeField) => field.name)
          Button(this.challengeText(challenge.confirm_text, '验证')).width('100%')
            .backgroundColor(C_THEME).onClick(() => this.submitSchoolChallenge(challenge))
          Button(this.challengeText(challenge.cancel_text, '取消')).width('100%')
            .onClick(() => this.cancelDeviceLogin?.())
        }.width('100%').padding(20)
      }.width('86%').constraintSize({ maxHeight: '76%' }).backgroundColor(Color.White).borderRadius(14)
    }.width('100%').height('100%')
  }

  private showTwoVerify(state: string, phone: string, sid: string, pwd: string): void {
    this.verifyState = state;
    this.verifyStudentId = sid;
    this.verifyPassword = pwd;
    this.verifyCode = '';
    this.showTwoVerifyPanel = true;
    this.sendVerifyCode(phone);
  }

  private async sendVerifyCode(phone: string): Promise<void> {
    try {
      const result = await ApiService.sendUndergradVerifyCode(this.verifyState);
      promptAction.showToast({ message: (result.code === 200 || String(result.code) === '200') ? `验证码已发送至 ${phone || '绑定手机'}` : (result.msg ?? '验证码发送失败'), duration: 1800 });
    } catch (error) {
      console.error(TAG, `send verify code failed: ${JSON.stringify(error)}`);
      promptAction.showToast({ message: '验证码发送失败，请稍后重试', duration: 1800 });
    }
  }

  private async submitVerifyCode(): Promise<void> {
    if (this.verifying) return;
    const code = this.verifyCode.trim();
    if (!code) {
      promptAction.showToast({ message: '请输入验证码', duration: 1200 });
      return;
    }
    this.verifying = true;
    const attempt = this.loginAttempt;
    const sid = this.verifyStudentId;
    const pwd = this.verifyPassword;
    try {
      const result = await ApiService.verifyUndergradCode(this.verifyState, code);
      if (!this.isPageAlive || attempt !== this.loginAttempt || !this.showTwoVerifyPanel) return;
      if ((result.code === 200 || String(result.code) === '200') && result.data?.token?.trim()) {
        const storage = AppStorage.getInstance();
        const prevSid = await storage.getStudentId();
        const prevGraduate = await storage.getIsGraduate();
        if (!this.isPageAlive || !this.showTwoVerifyPanel) return;
        await this.prepareLoginAccount(storage, sid, false, prevSid, prevGraduate);
        await this.saveLoginData(result.data.token, result.msg ?? '', sid, pwd);
        this.showTwoVerifyPanel = false;
        promptAction.showToast({ message: '登录成功', duration: 1500 });
        await router.pushUrl({ url: 'pages/main/MainPage' });
      } else {
        promptAction.showToast({ message: result.msg ?? '验证码错误', duration: 1800 });
      }
    } catch {
      if (!this.isPageAlive) return;
      this.showTwoVerifyPanel = false;
      promptAction.showToast({ message: '登录确认失败，请重新登录', duration: 2200 });
    } finally {
      this.verifying = false;
    }
  }
  private async loginUndergrad(sid: string, pwd: string): Promise<void> {
    try {
      const resp = await ApiService.loginUndergrad(sid, pwd);
      this.clearLoginTimer();
      if (resp && (resp.code === 200 || String(resp.code) === '200' || resp.code === 0 || resp.code === 10000 || resp.code === 11000) && resp.data?.token) {
        await this.saveLoginData(resp.data.token, resp.msg ?? '', sid, pwd);
        this.silentAppAuth(sid, pwd, false);
        this.syncOnLogin();
        this.fetchUserInfo(sid);
        this.fetchTermStart();
        await this.fetchCourse();
      } else {
        this.handleLoginFail(sid, resp?.msg ?? '登录失败');
      }
    } catch {
      this.clearLoginTimer();
      this.handleLoginFail(sid, '网络异常，请稍后重试');
    }
  }
  private async loginGraduate(sid: string, pwd: string): Promise<void> {
    try {
      const resp = await ApiService.loginGraduate(sid, pwd);
      this.clearLoginTimer();
      if (resp && (resp.code === 200 || String(resp.code) === '200' || resp.code === 0 || resp.code === 10000 || resp.code === 11000)) {
        const token = 'grad_' + sid;
        await this.saveLoginData(token, resp.msg ?? '', sid, pwd);
        if (resp.data) {
          const s = AppStorage.getInstance();
          if (resp.data.college) await s.setCollege(resp.data.college);
          if (resp.data.major) await s.setMajor(resp.data.major);
          if (resp.data.name) {
            await s.setRealName(resp.data.name);
            const nick = await s.getUserName();
            if (!nick?.trim() || nick === '木有设置') await s.setUserName(resp.data.name);
          }
        }
        this.silentAppAuth(sid, pwd, true);
        this.syncOnLogin();
        this.fetchTermStart();
        await this.fetchCourse();
      } else {
        this.handleLoginFail(sid, resp?.msg ?? '账号或密码错误');
      }
    } catch {
      this.clearLoginTimer();
      this.handleLoginFail(sid, '网络异常，请稍后重试');
    }
  }
  private handleLoginFail(sid: string, msg: string, countCredentialFailure: boolean = true): void {
    this.hideLoading();
    promptAction.showToast({ message: msg || '登录失败', duration: 2000 });
    if (!countCredentialFailure) return;
    if (!this.errorCount[sid]) this.errorCount[sid] = 0;
    this.errorCount[sid]++;
    const c = this.errorCount[sid];
    if (c === 3) {
      this.showErrorDialog('错误登录提醒',
        '该账号已三次登录"武科大助手"密码错误，您可以去帮助中心寻求帮助，也可联系相关管理员为您解决。');
    } else if (c > 4) {
      this.showErrorDialog('！账号锁定提醒',
        '该账号已五次或以上登录"武科大助手"密码错误，您可以去新版教务处官网查验此账号是否被锁定。');
    }
  }

  // ══════════ 保存登录数据 ══════════

  private async prepareLoginAccount(storage: AppStorage, sid: string, isGraduate: boolean,
    prevSid: string, prevGraduate: boolean): Promise<void> {
    await storage.setIsGraduate(isGraduate);
    if (prevSid && (prevSid !== sid || prevGraduate !== isGraduate)) {
      await storage.resetCourseCache();
      await storage.setToken('');
      CourseStore.getInstance().setCourses([]);
    }
  }

  /** 设备登录返回的 App 会话单独保存；教务 Cookie 仍然走 token 字段。 */
  private async saveDeviceAppAuth(appAuth: DeviceAppAuth, sid: string): Promise<void> {
    try {
      if (!appAuth.accessToken?.trim()) return;
      const s = AppStorage.getInstance();
      const epoch = s.getSessionEpoch();
      const saved = await s.setAppAuthTokensIfSession(epoch, sid,
        appAuth.accessToken ?? '', appAuth.refreshToken ?? '',
        appAuth.expiresAt ?? 0, appAuth.refreshExpiresAt ?? 0);
      if (!saved) return;
      if (appAuth.user?.avatarUrl) {
        await s.setAvatarUrlForAccount(epoch, sid, appAuth.user.avatarUrl);
      }
      if (appAuth.user?.realName) await s.setRealName(appAuth.user.realName);
      if (appAuth.user?.college) await s.setCollege(appAuth.user.college);
      if (appAuth.user?.major) await s.setMajor(appAuth.user.major);
    } catch (error) {
      console.warn(TAG, `save device app auth failed: ${JSON.stringify(error)}`);
    }
  }

  private async saveLoginData(token: string, msg: string, sid: string, pwd: string): Promise<void> {
    try {
    const s = AppStorage.getInstance();
    const now = Date.now();
    await s.setStudentId(sid);
    await s.setToken(token);
    await s.setTokenUpdateTime(now);
    await s.setTokenLastUseTime(now);
    await s.setMessage(msg);
    await s.setIsLogin(true);
    await s.setPassword(pwd);
    await s.setSelectSemester(this.semesterStr);
    await s.setSemester(this.semesterStr);
    const w = (await s.getWeek()) > 0 ? await s.getWeek() : 1;
    await s.setDate(this.formatToday());
    await s.setWeek(w);
    await s.setWeekday(this.weekday());
    } catch {
      console.error(TAG, 'saveLoginData failed');
    }
  }
  // ══════════ 后台任务 ══════════

private async fetchUserInfo(_sid: string): Promise<void> {
    console.info(TAG, 'fetchUserInfo stub');
  }

  private async fetchTermStart(): Promise<void> {
    console.info(TAG, 'fetchTermStart stub');
  }

  private async fetchCourse(): Promise<void> {
    this.courseFinished = false;
    this.updateLoading('登录成功，正在请求课表...');
    this.startCourseTimer();
    try {
      this.finishCourse(null);
    } catch {
      this.finishCourse('登录成功，但是课表获取失败，可能是教务处不稳定或者请求超时');
    }
  }

  private finishCourse(toast: string | null): void {
    if (this.courseFinished) return;
    this.courseFinished = true;
    this.clearCourseTimer();
    this.hideLoading();
    if (toast) promptAction.showToast({ message: toast, duration: 3000 });
    RouterUtil.toMain();
  }

  private async silentAppAuth(_sid: string, _pwd: string, _isGrad: boolean): Promise<void> {
    try {
      await ApiService.loginAppAuthFromSavedCredentials(AppStorage.getInstance());
    } catch {
      console.warn(TAG, 'appAuth err');
    }
  }

  private async syncOnLogin(): Promise<void> {
    console.info(TAG, 'syncOnLogin stub');
  }

  // ══════════ 弹窗管理 ══════════

  private showLoading(msg: string): void {
    this.loadingMessage = msg;
    this.isShowLoadingDialog = true;
  }

  private updateLoading(msg: string): void {
    this.loadingMessage = msg;
    console.info(TAG, 'updateLoading: ' + msg);
  }

  private hideLoading(): void {
    this.isShowLoadingDialog = false;
  }

  private initDialogs(): void {
    console.info(TAG, 'initDialogs migrated to @State');
  }

  private showErrorDialog(title: string, content: string): void {
    this.errorTitle = title;
    this.errorContent = content;
    this.isShowErrorDialog = true;
  }

  // ══════════ 定时器管理 ══════════

  private startLoginTimer(timeoutMs: number = TIMEOUT_LOGIN): void {
    this.clearLoginTimer();
    this.loginTimer = setTimeout(() => {
      if (!this.isPageAlive) return;
      this.updateLoading('教务系统响应较慢，仍在登录…');
    }, timeoutMs);
  }

  private clearLoginTimer(): void {
    if (this.loginTimer !== undefined && this.loginTimer !== null) {
      clearTimeout(this.loginTimer);
      this.loginTimer = undefined;
    }
  }

  private startCourseTimer(): void {
    this.clearCourseTimer();
    this.courseTimer = setTimeout(() => {
      if (!this.isPageAlive) return;
      this.finishCourse('登录成功，但是课表获取超时，可能是教务处不稳定');
    }, TIMEOUT_COURSE);
  }

  private clearCourseTimer(): void {
    if (this.courseTimer !== undefined && this.courseTimer !== null) {
      clearTimeout(this.courseTimer);
      this.courseTimer = undefined;
    }
  }

  private clearNavigationTimer(): void {
    if (this.navigationTimer !== undefined && this.navigationTimer !== null) {
      clearTimeout(this.navigationTimer);
      this.navigationTimer = undefined;
    }
  }

  private clearTimers(): void {
    this.clearLoginTimer();
    this.clearCourseTimer();
    this.clearNavigationTimer();
  }

  // ══════════ 工具方法 ══════════

  private calcSemester(): string {
    const now = new Date();
    const m = now.getMonth() + 1;
    const d = now.getDate();
    const first = m > 8 || (m === 8 && d >= 15);
    return first ? `${now.getFullYear()}-${now.getFullYear() + 1}-1` : `${now.getFullYear() -
      1}-${now.getFullYear()}-2`;
  }

  private formatToday(): string {
    const n = new Date();
    return `${n.getFullYear()}-${String(n.getMonth() + 1).padStart(2, '0')}-${String(n.getDate()).padStart(2,
      '0')}`;
  }

  private weekday(): number {
    const d = new Date().getDay();
    return d === 0 ? 7 : d;
  }

  // ══════════ UI 布局 ══════════

  @Builder
  schoolVerificationPanel(challenge: SchoolVerificationPrompt) {
    Stack() {
      Column().width('100%').height('100%').backgroundColor('#66000000').onClick(() => {})
      Column({ space: 14 }) {
        Text(challenge.op === 'sms' ? '手机验证码' : '学校校外验证')
          .fontSize(20).fontWeight(FontWeight.Bold).fontColor('#333')
        Text(challenge.message || (challenge.op === 'sms'
          ? '验证码已发送，请查收短信'
          : '已绑定令牌可在微信「数盾OTP」小程序查看六位动态码。未绑定或令牌丢失，可通过短信重新绑定。'))
          .fontSize(14).fontColor(challenge.message ? '#b43829' : '#666').width('100%')
        if (challenge.phone) {
          Text(`学校绑定手机号  ${challenge.phone}`).fontSize(14).fontColor('#666').width('100%')
        }
        if (challenge.op === 'sms' || challenge.bound || challenge.manual) {
          TextInput({ placeholder: challenge.op === 'sms' ? '手机验证码' : '六位动态码', text: this.schoolCode })
            .type(InputType.Number).maxLength(challenge.op === 'sms' ? 8 : 6).height(46)
            .onChange((value: string) => { this.schoolCode = value; })
          Button('验证').backgroundColor(C_THEME).width('100%')
            .onClick(() => this.submitSchoolVerification(challenge.op === 'sms' ? 'sms' : 'code'))
        }
        Row() {
          Button('取消', { type: ButtonType.Normal }).layoutWeight(1)
            .backgroundColor(Color.Transparent).fontColor('#666').onClick(() => this.cancelDeviceLogin?.())
          Button(challenge.op === 'sms' ? '重新获取' : '获取短信验证码', { type: ButtonType.Normal })
            .layoutWeight(1).backgroundColor(Color.Transparent).fontColor('#13895f')
            .onClick(() => this.submitSchoolVerification('send'))
        }.width('100%')
      }.width('84%').padding(20).backgroundColor(Color.White).borderRadius(14)
    }.width('100%').height('100%')
  }

  @Builder
  private loginNoticeBanner() {
    Row({ space: 8 }) {
      Image($r('app.media.bell')).width(17).height(17).objectFit(ImageFit.Contain)
      Marquee({ start: !this.noticeOpen, step: 2, loop: -1, src: this.noticeHeadline() })
        .fontColor('#137354').fontSize(14).layoutWeight(1)
      Text('查看 ›').fontSize(14).fontColor('#137354')
    }.width('92%').height(44).padding({ left: 12, right: 12 })
      .borderRadius(14).backgroundColor('#E5F6EE')
      .accessibilityText('登录公告，查看详情')
      .onClick(() => this.openLoginNotices())
  }

  @Builder
  private loginNoticeDialog() {
    Stack() {
      Column().width('100%').height('100%').backgroundColor('#88000000').onClick(() => {})
      Column({ space: 12 }) {
        Text(this.loginNotices[this.noticeIndex].title).fontSize(20).fontWeight(FontWeight.Bold).width('100%')
          .wordBreak(WordBreak.BREAK_ALL)
        if (this.loginNotices.length > 1) {
          Text(`${this.noticeIndex + 1} / ${this.loginNotices.length}`).fontSize(13).width('100%')
        }
        Scroll() {
          Text(this.sanitizeNoticeContent(this.loginNotices[this.noticeIndex].content)).fontSize(16).lineHeight(26)
            .textAlign(TextAlign.Start).width('100%').height('auto')
            .wordBreak(WordBreak.BREAK_ALL)
        }.width('100%').layoutWeight(1).align(Alignment.TopStart)
        Divider()
        Button(this.noticeIndex + 1 < this.loginNotices.length ? '下一条' : '我知道了',
          { type: ButtonType.Normal }).width('100%').height(44).backgroundColor(Color.Transparent)
          .fontColor('#137354').fontSize(16).onClick(() => this.nextLoginNotice())
      }.width('90%').height('49%').padding({ left: 20, right: 20, top: 22, bottom: 10 })
        .borderRadius(18).backgroundColor($r('sys.color.ohos_id_color_background'))
    }.width('100%').height('100%').zIndex(30)
  }

  @Builder
  private helpSheet() {
    Stack() {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor('#66000000')
        .onClick(() => { this.helpOpen = false; })

      Column() {
        Row() {
          Text('登录帮助')
            .fontSize(17)
            .fontWeight(FontWeight.Medium)
            .fontColor('#333333')
            .layoutWeight(1)
          Text('关闭')
            .fontSize(15)
            .fontColor('#1ec98d')
            .padding({ left: 12, right: 4, top: 6, bottom: 6 })
            .onClick(() => { this.helpOpen = false; })
        }
        .width('100%')
        .height(48)
        .padding({ left: 16, right: 12 })
        .backgroundColor(Color.White)

        Divider().height(0.5).color('#EEEEEE').width('100%')

        LoginHelpContent({ onLeave: () => { this.helpOpen = false; } })
          .layoutWeight(1)
          .width('100%')
      }
      .width('92%')
      .height('78%')
      .backgroundColor('#f5f5f5')
      .borderRadius(16)
      .clip(true)
    }
    .width('100%')
    .height('100%')
  }

  build() {
    Stack() {
      Column().width('100%').height('100%').backgroundColor(Color.White)

      Scroll() {
        Column() {
          Row() {
            if (this.loginNotices.length > 0) {
              this.loginNoticeBanner()
            }
          }.width('100%').height(56).padding({ top: 12 }).justifyContent(FlexAlign.Center)
          // ── Logo + 标题 ──
          Row() {
            Image($r('app.media.logo')).width(60).height(60).borderRadius(8).objectFit(ImageFit.Contain)
            Column() {
              Text('武科大助手').fontSize(24).fontWeight(FontWeight.Bold).fontColor('#484747')
              Text('随时随地  开启校园之旅').fontSize(14).fontColor('#979797').margin({ top: 5 })
            }.alignItems(HorizontalAlign.Start).margin({ left: 10 })
          }.justifyContent(FlexAlign.Center).width('100%').margin({ top: '8%' })

          // ── 本科生/研究生 切换 ──
          Stack({ alignContent: Alignment.Start }) {
            // 绿色滑块：跟随 isGraduate 左右平移，切换时做平滑过渡
            Row()
              .width(140).height(40)
              .backgroundColor(C_THEME)
              .borderRadius(20)
              .translate({ x: this.isGraduate ? 140 : 0 })
              .animation({ duration: 260, curve: Curve.EaseInOut })
            Row() {
              Text('本科生').fontSize(14)
                .fontColor(this.isGraduate ? '#f0f0f0' : Color.White)
                .width(140).height(40).textAlign(TextAlign.Center)
                .animation({ duration: 260, curve: Curve.EaseInOut })
              Text('研究生').fontSize(14)
                .fontColor(this.isGraduate ? Color.White : '#f0f0f0')
                .width(140).height(40).textAlign(TextAlign.Center)
                .animation({ duration: 260, curve: Curve.EaseInOut })
            }.width(280).height(40)
          }
          .width(280).height(40).backgroundColor(C_GRAY).borderRadius(20).margin({ top: 40 })
          .onClick(() => { this.isGraduate = !this.isGraduate; this.onSwitchChanged(); })

          // ── 输入区 ──
          Column() {
            TextInput({ text: this.studentId, placeholder: '学号' })
              .onFocus(() => { this.noticeAutoAllowed = false; })
              .enableAutoFill(true)
              .fontSize(16).height(48).backgroundColor('#f5f5f5').borderRadius(8)
              .onChange((v: string) => { this.studentId = v; })

            Row() {
              TextInput({ text: this.password, placeholder: '教务处密码' })
                .onFocus(() => { this.noticeAutoAllowed = false; })
                .enableAutoFill(true)
                .fontSize(16).height(48)
                .type(this.isPasswordVisible ? InputType.Normal : InputType.Password)
                .backgroundColor('#f5f5f5').borderRadius(8).padding({ left: 16 }).placeholderColor('#bbb')
                .layoutWeight(1).onChange((v: string) => { this.password = v; })
            }.margin({ top: 16 }).height(48).backgroundColor('#f5f5f5').borderRadius(8)
          }.width('100%').padding({ left: 25, right: 25 }).margin({ top: 30 })

          // ── 登录按钮 ──
          Button('登录').fontSize(17).fontColor(Color.White).backgroundColor(C_THEME)
            .width('90%').height(48).borderRadius(10).margin({ top: 30 })
            .enabled(!this.savingCampusProxy)
            .onClick(() => this.onLoginClick())

          // ── 底部链接 ──
          Row() {
            if (this.showVolunteer) {
              Text('工时系统').fontSize(14).fontWeight(FontWeight.Bold).fontColor(C_THEME).margin({ left: 30 })
                .onClick(() => { RouterUtil.push('pages/common/WebPage', { title: '工时系统', url: URL_VOLUNTEER }); })
            }
            if (this.showVolunteer) { Blank() } else { Blank().layoutWeight(1) }
            Text('找回密码').fontSize(14).fontColor(C_THEME).margin({ right: 18 })
              .onClick(() => { RouterUtil.push('pages/login/PasswordRecoveryPage'); })
            Text('登录遇到问题？').fontSize(14).fontColor(C_LINK).margin({ right: 30 })
              .onClick(() => { this.openLoginHelp(); })
          }.width('100%').margin({ top: 13 })

          Row() {
            Text('校园网代理').fontSize(14).fontColor('#555555').layoutWeight(1)
            Toggle({ type: ToggleType.Switch, isOn: this.useCampusProxy })
              .selectedColor(C_THEME)
              .accessibilityText('校园网代理')
              .enabled(this.campusProxyReady && !this.savingCampusProxy && !this.isLoggingIn)
              .onChange((enabled: boolean) => this.changeCampusProxyPreference(enabled))
          }.width('90%').height(44).margin({ top: 8 }).padding({ left: 12, right: 12 })
          Text('用于受支持的教务访问，校外验证仍按学校提示完成。')
            .fontSize(12).fontColor('#666666').textAlign(TextAlign.Start)
            .width('90%').padding({ left: 12, right: 12, bottom: 34 })
        }.width('100%')
      }.width('100%').height('100%')

      // ── 底部版权 ──
      Column() {
        Text(`Copyright ©2015-${new Date().getFullYear()}`).fontSize(13).fontColor(C_LINK)
        Text('LingHang Studio.武科大领航工作室').fontSize(13).fontColor(C_LINK).margin({ top: 2 })
      }.width('100%').alignItems(HorizontalAlign.Center).position({ x: 0, y: '92%' })

      if (this.isShowLoadingDialog) {
        LoadingDialog({
          message: this.loadingMessage,
          onClose: () => { this.isShowLoadingDialog = false; }
        })
      }

      if (this.showTwoVerifyPanel) {
        Column() {
          Text('需要短信验证').fontSize(20).fontWeight(FontWeight.Bold).fontColor('#333')
          Text('验证码已发送，请输入短信验证码').fontSize(14).fontColor('#777').margin({ top: 12 })
          TextInput({ placeholder: '请输入验证码', text: this.verifyCode })
            .width('86%').height(46).margin({ top: 18 })
            .onChange((value: string) => this.verifyCode = value)
          Row() {
            Text('取消').fontSize(16).fontColor('#777').layoutWeight(1).textAlign(TextAlign.Center)
              .onClick(() => this.showTwoVerifyPanel = false)
            Text('验证登录').fontSize(16).fontColor(C_THEME).layoutWeight(1).textAlign(TextAlign.Center)
              .onClick(() => this.submitVerifyCode())
          }.width('86%').margin({ top: 20 })
        }
        .position({ x: '8%', y: '36%' }).width('84%').padding(24)
        .backgroundColor(Color.White).borderRadius(14).shadow({ radius: 12, color: '#40000000' })
        .zIndex(20)
      }

      if (this.schoolVerification) {
        if (this.schoolVerification.mode === 'form') {
          this.schoolChallengePanel(this.schoolVerification)
        } else {
          this.schoolVerificationPanel(this.schoolVerification)
        }
      }

      if (this.isShowErrorDialog) {
        ErrorLoginDialog({
          title: this.errorTitle,
          content: this.errorContent,
          onClose: () => { this.isShowErrorDialog = false; },
          onHelp: () => this.openLoginHelp()
        })
      }
      if (this.noticeOpen && this.loginNotices.length > 0) {
        this.loginNoticeDialog()
      }
      if (this.helpOpen) {
        this.helpSheet()
      }
    }.width('100%').height('100%')
  }
}
