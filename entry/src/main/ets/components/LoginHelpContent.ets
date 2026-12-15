/**
 * LoginHelpContent.ets — 登录帮助内容（页面与登录页浮层共用）
 *
 * 登录页「登录遇到问题？」和登录错误弹窗「寻求帮助」改为在当前页弹出本内容，
 * 不再 push 新页面：点击到界面可见变化的时延从「建页 + 转场」降到一次状态刷新。
 * 「登录帮助」整页（pages/login/LoginHelpPage）复用同一份内容，
 * 避免本地 FAQ 文案出现两份、改一处漏一处。
 *
 * 文件路径：entry/src/main/ets/components/LoginHelpContent.ets
 */
import { promptAction } from '@kit.ArkUI';
import { common, Want } from '@kit.AbilityKit';
import { RouterUtil } from '../utils/RouterUtil';

const TAG = 'LoginHelpContent';

/** 在线 FAQ，与安卓端帮助入口指向同一地址。 */
const ONLINE_FAQ = 'https://support.qq.com/product/275699/faqs-more';

const C_THEME = '#1ec98d';
const C_PRIMARY_LABEL = '#123d30';
const C_THEME_TEXT = '#137354';
const C_THEME_SOFT = '#e6f8f1';
const C_TITLE = '#333333';
const C_BODY = '#666666';

@Component
export struct LoginHelpContent {
  /** 跳转到其它页面前先关闭承载本内容的浮层，避免返回后仍盖着一层。 */
  onLeave?: () => void;
  private openingBrowser: boolean = false;

  private async openOnlineHelp(): Promise<void> {
    if (this.openingBrowser) return;
    this.openingBrowser = true;
    try {
      const context = getContext(this) as common.UIAbilityContext;
      const want: Want = {
        action: 'ohos.want.action.viewData',
        entities: ['entity.system.browsable'],
        uri: ONLINE_FAQ
      };
      await context.startAbility(want);
    } catch {
      console.warn(TAG, 'open online help failed');
      promptAction.showToast({ message: '无法打开浏览器，请稍后重试', duration: 2000 });
    } finally {
      this.openingBrowser = false;
    }
  }

  private go(url: string): void {
    this.onLeave?.();
    RouterUtil.push(url);
  }

  @Builder
  private answer(title: string, text: string) {
    Column({ space: 8 }) {
      Text(title)
        .fontSize(17)
        .fontWeight(FontWeight.Medium)
        .fontColor(C_TITLE)
      Text(text)
        .fontSize(15)
        .lineHeight(24)
        .fontColor(C_BODY)
    }
    .alignItems(HorizontalAlign.Start)
    .width('100%')
    .padding(16)
    .backgroundColor(Color.White)
    .borderRadius(14)
  }

  build() {
    Scroll() {
      Column({ space: 12 }) {
        this.answer('提示账号或密码错误',
          '本科生：确认选中的是「本科生」，使用教务系统的学号和密码，注意区分大小写。\n研究生：确认选中的是「研究生」，使用研究生系统的账号密码。登录可能需要经过 aTrust 网关和验证码校验，耗时会较长。')
        this.answer('收到账号锁定提醒',
          '多次登录失败后，助手会提示你检查账号状态。请到学校教务系统确认是否锁定；若已锁定，按学校提示解锁后再登录。')
        this.answer('登录时要求校外身份验证',
          '出现「手机验证码」时，请填写绑定手机收到的短信验证码。出现「学校校外验证」时，可在微信「数盾OTP」查看已绑定的六位动态码，或按页面提示使用短信验证。若提示需要校园网，请连接校园网或学校提供的校外访问服务后再试。')
        this.answer('提示连接断开或教务登录失败',
          '看到「教务系统响应较慢，仍在登录」时，请等当前操作结束。如果显示连接断开，可切换网络后重试一次。若学校教务网页能正常登录，请反馈失败时间和弹窗内容。')
        this.answer('提示发现新版本或需要人工协助',
          '登录页出现「发现新版本」提示时，请前往应用商店更新。仍有问题可在用户群反馈，群号可在加群页面查看。')

        Button('找回本科生教务密码')
          .width('100%')
          .height(48)
          .borderRadius(10)
          .fontSize(16)
          .fontColor(C_PRIMARY_LABEL)
          .backgroundColor(C_THEME)
          .margin({ top: 4 })
          .onClick(() => this.go('pages/login/PasswordRecoveryPage'))

        Button('加入用户群反馈')
          .width('100%')
          .height(46)
          .borderRadius(10)
          .fontSize(15)
          .fontColor(C_THEME_TEXT)
          .backgroundColor(C_THEME_SOFT)
          .onClick(() => this.go('pages/profile/QQGroupPage'))

        Button('在浏览器查看在线帮助', { type: ButtonType.Normal })
          .width('100%')
          .height(44)
          .fontSize(14)
          .fontColor(C_THEME_TEXT)
          .backgroundColor(Color.Transparent)
          .onClick(() => this.openOnlineHelp())
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 12, bottom: 24 })
    }
    .width('100%')
    .height('100%')
    .scrollBar(BarState.Off)
    .align(Alignment.Top)
  }
}
