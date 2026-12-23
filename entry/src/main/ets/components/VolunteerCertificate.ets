/**
 * 志愿者（服务）证书画面。
 *
 * 背景图使用 Android 端同款 `bg_certificate_real.png`，所有文字坐标按 Axml
 * `layout_volunteer_certificate.xml` 的 853 × 1208 设计稿等比缩放。
 */

const DESIGN_WIDTH: number = 853;
const DESIGN_HEIGHT: number = 1208;

@Component
export struct VolunteerCertificate {
  @Prop name: string = '';
  @Prop studentId: string = '';
  @Prop hoursText: string = '';
  @Prop dateText: string = '';
  @Prop certWidth: number = 340;

  private sx(value: number): number {
    return value * this.certWidth / DESIGN_WIDTH;
  }

  private certHeight(): number {
    return this.sx(DESIGN_HEIGHT);
  }

  build() {
    Stack({ alignContent: Alignment.TopStart }) {
      Image($r('app.media.volunteer_certificate_bg'))
        .width(this.certWidth).height(this.certHeight()).objectFit(ImageFit.Fill).draggable(false)
      // 姓名
      Text(this.name)
        .position({ x: this.sx(68), y: this.sx(445) })
        .width(this.sx(190)).height(this.sx(48)).lineHeight(this.sx(48))
        .textAlign(TextAlign.Center).fontSize(this.sx(24)).fontWeight(FontWeight.Bold)
        .fontColor('#222222').maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
      // 学号（右对齐）
      Text(this.studentId)
        .position({ x: this.sx(480), y: this.sx(445) })
        .width(this.sx(220)).height(this.sx(42)).lineHeight(this.sx(42))
        .textAlign(TextAlign.End).fontSize(this.sx(25)).fontColor('#222222').maxLines(1)
      // 正文中的工时
      Text(this.hoursText)
        .position({ x: this.sx(330), y: this.sx(558) })
        .width(this.sx(128)).height(this.sx(58)).lineHeight(this.sx(58))
        .textAlign(TextAlign.Center).fontSize(this.sx(34)).fontWeight(FontWeight.Bold)
        .fontColor('#C03A3A').maxLines(1)
      // 英文段落中的工时
      Text(this.hoursText)
        .position({ x: this.sx(420), y: this.sx(678) })
        .width(this.sx(128)).height(this.sx(58)).lineHeight(this.sx(58))
        .textAlign(TextAlign.Center).fontSize(this.sx(32)).fontWeight(FontWeight.Bold)
        .fontColor('#C03A3A').maxLines(1)
      // 发证日期（右对齐）
      Text(this.dateText)
        .position({ x: this.sx(486), y: this.sx(1066) })
        .width(this.sx(240)).height(this.sx(46)).lineHeight(this.sx(46))
        .textAlign(TextAlign.End).fontSize(this.sx(30)).fontColor('#222222').maxLines(1)
    }
    .width(this.certWidth).height(this.certHeight())
  }
}
