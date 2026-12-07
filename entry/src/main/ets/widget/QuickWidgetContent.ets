@Component
export struct QuickWidgetContent {
  @Prop title: string = '未绑定房间';
  @Prop subtitle: string = '—';
  @Prop accent: string = '#61A5FA';
  @Prop textColor: string = '#111111';
  onSettings: () => void = (): void => {};
  onOpen?: (route: string) => void;

  @Builder
  private quickTile(label: string, icon: Resource, route: string) {
    Column({ space: 3 }) {
      Image(icon).width(24).height(24).objectFit(ImageFit.Contain)
      Text(label).fontSize(11).fontColor('#123A66').maxLines(1).minFontSize(9)
    }
    .layoutWeight(1)
    .height('100%')
    .justifyContent(FlexAlign.Center)
    .backgroundColor(this.accent)
    .borderRadius(11)
    .accessibilityText(label)
    .onClick(() => {
      this.onOpen?.(route);
    })
  }

  build() {
    Column({ space: 5 }) {
      Row() {
        Text('快捷功能').fontSize(16).fontWeight(FontWeight.Bold).fontColor(this.textColor).layoutWeight(1)
        Image($r('app.media.setting')).width(26).height(24).padding(3)
          .objectFit(ImageFit.Contain).fillColor(this.textColor).accessibilityText('小组件设置')
          .onClick(() => {
            this.onSettings();
          })
      }.width('100%').height(25)

      Row({ space: 5 }) {
        Row({ space: 8 }) {
          Image($r('app.media.quick_widget_electricity')).width(25).height(25).objectFit(ImageFit.Contain)
          Column({ space: 2 }) {
            Text(this.title).fontSize(11).fontColor('#123A66').maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
            Text(this.subtitle).fontSize(18).fontWeight(FontWeight.Medium).fontColor('#123A66')
              .maxLines(1).minFontSize(12).textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
          }.layoutWeight(1).alignItems(HorizontalAlign.Start)
        }
        .layoutWeight(2)
        .height('100%')
        .padding({ left: 9, right: 7 })
        .alignItems(VerticalAlign.Center)
        .backgroundColor(this.accent)
        .borderRadius(11)
        .accessibilityText('电量 ' + this.title + ' ' + this.subtitle)
        .onClick(() => {
          this.onOpen?.('pages/main/ElectricityPage');
        })
        this.quickTile('成绩查询', $r('app.media.quick_widget_grades'), 'pages/campus/grade/GradePage')
        this.quickTile('校园墙', $r('app.media.quick_widget_campus_wall'), 'pages/campus/CampusWallPage')
      }.width('100%').layoutWeight(1)

      Row({ space: 5 }) {
        this.quickTile('教室查询', $r('app.media.quick_widget_classroom'), 'pages/campus/ClassroomQueryPage')
        this.quickTile('图书馆', $r('app.media.quick_widget_library'), 'pages/library/LibraryPage')
        this.quickTile('培养方案', $r('app.media.quick_widget_plan'), 'pages/campus/TrainingPlanPage')
        Blank().layoutWeight(1)
      }.width('100%').layoutWeight(1)
    }.width('100%').height('100%')
  }
}
