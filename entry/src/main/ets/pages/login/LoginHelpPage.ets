/**
 * LoginHelpPage.ets — 登录帮助（原生整页）
 *
 * 登录页的两处帮助入口改为同页浮层（见 components/LoginHelpContent.ets），
 * 本页保留为可直接跳转的原生整页，供深链/后续入口使用。
 * 两处共用同一份 FAQ 内容，避免文案分裂。
 *
 * 文件路径：entry/src/main/ets/pages/login/LoginHelpPage.ets
 */
import { router } from '@kit.ArkUI';
import { LoginHelpContent } from '../../components/LoginHelpContent';

const C_PAGE_BG = '#f5f5f5';
const C_TITLE = '#333333';

@Entry
@Component
struct LoginHelpPage {
  build() {
    Column() {
      // ── 顶部导航栏：与 WebPage 等次级页一致（48 高 / 17 Medium / 左右 12） ──
      Row() {
        Button({ type: ButtonType.Normal }) {
          Image($r('app.media.ic_arrow_left'))
            .width(24)
            .height(24)
            .objectFit(ImageFit.Contain)
        }
        .width(48)
        .height(48)
        .backgroundColor(Color.Transparent)
        .accessibilityText('返回')
        .onClick(() => router.back())

        Text('登录帮助')
          .fontSize(17)
          .fontWeight(FontWeight.Medium)
          .fontColor(C_TITLE)
          .layoutWeight(1)
          .textAlign(TextAlign.Start)
      }
      .width('100%')
      .height(48)
      .padding({ right: 12 })
      .backgroundColor(Color.White)

      Divider().height(0.5).color('#EEEEEE').width('100%')

      LoginHelpContent({ onLeave: () => {} })
        .layoutWeight(1)
        .width('100%')
    }
    .width('100%')
    .height('100%')
    .backgroundColor(C_PAGE_BG)
  }
}
