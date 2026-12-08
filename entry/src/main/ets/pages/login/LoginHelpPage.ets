/**
 * LoginHelpPage.ets — 登录帮助（原生页）
 *
 * 登录页「登录遇到问题？」和登录错误弹窗「寻求帮助」都进入本页。
 * 常见问题首屏由应用本地渲染，完整 FAQ 交给系统浏览器，
 * 避免 WebView 首帧拖慢「点击 → 看到内容」的时延。
 *
 * 配色沿用登录流程既有约定（LoginPage / PasswordRecoveryPage / WebPage）：
 * 页面浅灰底 + 白色卡片 + 品牌绿主按钮，不引入只有本页使用的系统色，
 * 否则深色模式下会出现「白色登录页 → 深色帮助页」的跳变。
 *
 * 文件路径：entry/src/main/ets/pages/login/LoginHelpPage.ets
 */
import { promptAction, router } from '@kit.ArkUI';
import { common, Want } from '@kit.AbilityKit';
import { RouterUtil } from '../../utils/RouterUtil';

const TAG = 'LoginHelpPage';

/** 在线 FAQ，与安卓端帮助入口指向同一地址。 */
const ONLINE_FAQ = 'https://support.qq.com/product/275699/faqs-more';
/** 官方用户群号，与 QQGroupPage 保持一致。 */
const QQ_GROUP_NUMBER = '648599822';

const C_THEME = '#1ec98d';
const C_THEME_TEXT = '#168f66';
const C_THEME_SOFT = '#e6f8f1';
const C_PAGE_BG = '#f5f5f5';
const C_TITLE = '#333333';
const C_BODY = '#666666';
const C_HINT = '#999999';

@Entry
@Component
struct LoginHelpPage {
  private async openOnlineHelp(): Promise<void> {
    try {
      const context = getContext(this) as common.UIAbilityContext;
      const want: Want = {
        action: 'ohos.want.action.viewData',
        entities: ['entity.system.browsable'],
        uri: ONLINE_FAQ
      };
      await context.startAbility(want);
    } catch (error) {
      console.warn(TAG, `open online help failed: ${JSON.stringify(error)}`);
      promptAction.showToast({ message: '无法打开浏览器，请稍后重试', duration: 2000 });
    }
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
    Column() {
      // ── 顶部导航栏：与 WebPage 等次级页一致（48 高 / 17 Medium / 左右 12） ──
      Row() {
        Image($r('app.media.ic_arrow_left'))
          .width(24)
          .height(24)
          .objectFit(ImageFit.Contain)
          .accessibilityText('返回')
          .onClick(() => router.back())

        Text('登录帮助')
          .fontSize(17)
          .fontWeight(FontWeight.Medium)
          .fontColor(C_TITLE)
          .margin({ left: 8 })
          .layoutWeight(1)
          .textAlign(TextAlign.Start)
      }
      .width('100%')
      .height(48)
      .padding({ left: 12, right: 12 })
      .backgroundColor(Color.White)

      Divider().height(0.5).color('#EEEEEE').width('100%')

      Scroll() {
        Column({ space: 12 }) {
          Text('以下为常见问题的本地解答，完整帮助可在浏览器查看。')
            .fontSize(13)
            .fontColor(C_HINT)
            .width('100%')
            .padding({ left: 4 })

          this.answer('提示账号或密码错误',
            '本科生：确认选中的是「本科生」，使用教务系统的学号和密码，注意区分大小写。\n研究生：确认选中的是「研究生」，使用研究生系统的账号密码；首次登录要经过 aTrust 网关和验证码，等待时间会明显更长。')
          this.answer('提示账号已被锁定',
            '连续五次以上密码错误会触发账号锁定提醒。请先到新版教务处官网确认账号状态，按学校要求解锁后再登录，期间不要反复尝试密码。')
          this.answer('登录时要求校外身份验证',
            '本科生在校外登录会弹出「手机验证码」或「学校校外验证」，按学校页面的提示填写即可。如果提示需要校园网，请先接入学校提供的校外访问服务再试。')
          this.answer('提示连接断开或教务登录失败',
            '教务系统响应较慢时登录会自动延长等待，请留在当前页面不要退出。可以先切换网络重试一次；如果同一账号能在学校教务网页正常登录，请带上失败时间和弹窗内容反馈给我们。')
          this.answer('提示发现新版本或需要人工协助',
            `登录页出现「发现新版本」提示时，请前往应用商店更新到最新版本后重试。仍有问题可以加入用户群反馈，群号 ${QQ_GROUP_NUMBER}。`)

          Button('找回本科生教务密码')
            .width('100%')
            .height(48)
            .borderRadius(10)
            .fontSize(16)
            .fontColor(Color.White)
            .backgroundColor(C_THEME)
            .margin({ top: 4 })
            .onClick(() => RouterUtil.push('pages/login/PasswordRecoveryPage'))

          Button('加入用户群反馈')
            .width('100%')
            .height(46)
            .borderRadius(10)
            .fontSize(15)
            .fontColor(C_THEME_TEXT)
            .backgroundColor(C_THEME_SOFT)
            .onClick(() => RouterUtil.push('pages/profile/QQGroupPage'))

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
      .layoutWeight(1)
      .width('100%')
      .scrollBar(BarState.Off)
      .align(Alignment.Top)
    }
    .width('100%')
    .height('100%')
    .backgroundColor(C_PAGE_BG)
  }
}
