import { promptAction, router } from '@kit.ArkUI';
import { common } from '@kit.AbilityKit';
import { RouterUtil } from '../../utils/RouterUtil';

const ONLINE_FAQ = 'https://support.qq.com/product/275699/faqs-more';

@Entry
@Component
struct LoginHelpPage {
  private async openOnlineHelp(): Promise<void> {
    try {
      const context = getContext(this) as common.UIAbilityContext;
      await context.startAbility({
        action: 'ohos.want.action.viewData',
        entities: ['entity.system.browsable'],
        uri: ONLINE_FAQ
      });
    } catch {
      promptAction.showToast({ message: '无法打开浏览器，请稍后重试' });
    }
  }

  @Builder
  private answer(title: string, text: string) {
    Column({ space: 8 }) {
      Text(title)
        .fontSize(17)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('sys.color.font_primary'))
      Text(text)
        .fontSize(15)
        .lineHeight(24)
        .fontColor($r('sys.color.font_secondary'))
    }
    .alignItems(HorizontalAlign.Start)
    .width('100%')
    .padding(16)
    .backgroundColor($r('sys.color.comp_background_primary'))
    .borderRadius(16)
  }

  build() {
    Column() {
      Row({ space: 4 }) {
        Button({ type: ButtonType.Normal }) {
          Image($r('app.media.ic_arrow_left'))
            .width(24)
            .height(24)
            .fillColor($r('sys.color.font_primary'))
        }
        .width(48)
        .height(48)
        .backgroundColor(Color.Transparent)
        .accessibilityText('返回')
        .onClick(() => router.back())

        Text('登录帮助')
          .fontSize(22)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('sys.color.font_primary'))
      }
      .width('100%')
      .height(56)
      .padding({ left: 8, right: 16 })
      .alignItems(VerticalAlign.Center)

      Scroll() {
        Column({ space: 12 }) {
          this.answer('账号或密码提示错误', '先确认选择了本科生或研究生，并使用对应的教务学号和密码。连续失败时，先查看登录弹窗中的提示。')
          this.answer('遇到校外身份验证', '按学校页面提供的方式完成验证。如果登录提示需要校园网或校外访问服务，请先接入学校提供的服务再试。')
          this.answer('提示连接断开或教务登录失败', '可以切换网络后重试一次。如果同一账号能在学校教务网页正常登录，请通过在线帮助反馈失败时间和弹窗提示。')
          Button('找回本科生教务密码')
            .width('100%')
            .constraintSize({ minHeight: 48 })
            .onClick(() => RouterUtil.push('pages/login/PasswordRecoveryPage'))
          Button('在浏览器查看在线帮助')
            .width('100%')
            .constraintSize({ minHeight: 48 })
            .buttonStyle(ButtonStyleMode.NORMAL)
            .onClick(() => this.openOnlineHelp())
        }
        .width('100%')
        .padding({ left: 16, right: 16, top: 8, bottom: 24 })
      }
      .layoutWeight(1)
      .width('100%')
    }
    .width('100%')
    .height('100%')
    .backgroundColor($r('sys.color.background_primary'))
  }
}
