@Component
export struct CampusToolHeader {
  title: string = '';
  accent: string = '#27865D';
  back: () => void = () => {};
  refresh?: () => void;

  build() {
    Row({ space: 8 }) {
      Button('返回', { type: ButtonType.Normal }).fontSize(14).fontColor(this.accent)
        .backgroundColor(Color.Transparent).height(44).onClick(() => this.back())
      Text(this.title).fontSize(22).fontWeight(FontWeight.Bold).layoutWeight(1)
      if (this.refresh) {
        Button('刷新', { type: ButtonType.Normal }).fontSize(14).fontColor(this.accent)
          .backgroundColor(Color.Transparent).height(44).onClick(() => this.refresh?.())
      }
    }.width('100%').height(56).padding({ left: 4, right: 8 })
  }
}
