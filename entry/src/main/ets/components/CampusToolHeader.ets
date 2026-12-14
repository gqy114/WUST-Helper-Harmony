@Component
export struct CampusToolHeader {
  title: string = '';
  accent: string = '#27865D';
  back: () => void = () => {};
  refresh?: () => void;
  /** true 时使用实心主题色顶栏 + 白色图标，与安卓端校园 WiFi 页一致。 */
  filled: boolean = false;

  build() {
    Row({ space: 8 }) {
      if (this.filled) {
        Image($r('app.media.ic_arrow_left'))
          .width(26).height(26).fillColor(Color.White)
          .margin({ left: 4, right: 6 })
          .onClick(() => this.back())
      } else {
        Button('返回', { type: ButtonType.Normal }).fontSize(14).fontColor(this.accent)
          .backgroundColor(Color.Transparent).height(44).onClick(() => this.back())
      }
      Text(this.title).fontSize(22).fontWeight(FontWeight.Bold).layoutWeight(1)
        .fontColor(this.filled ? Color.White : '#333333')
      if (this.refresh) {
        if (this.filled) {
          Image($r('app.media.refresh'))
            .width(26).height(26).fillColor(Color.White)
            .onClick(() => this.refresh?.())
        } else {
          Button('刷新', { type: ButtonType.Normal }).fontSize(14).fontColor(this.accent)
            .backgroundColor(Color.Transparent).height(44).onClick(() => this.refresh?.())
        }
      }
    }
    .width('100%').height(56).padding({ left: 12, right: 16 })
    .backgroundColor(this.filled ? this.accent : Color.Transparent)
  }
}
