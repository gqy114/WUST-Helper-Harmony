import { CourseData } from '../model/CourseModel';

// 四张详情背景都是 941 × 1672，卡片和背景使用同一个比例。
const DETAIL_ASPECT = 941 / 1672;
const DESIGN_WIDTH = 280;

@Component
export struct CourseDetailCard {
  @Prop course: CourseData = {
    courseName: '', location: '', teacher: '', dayOfWeek: 1, startPeriod: 1, endPeriod: 1, weekRanges: '',
  };
  @Prop inWeek: boolean = true;
  @Prop inset: number = 0;
  @Prop showLocationAction: boolean = false;
  onOutsideTap: () => void = () => {};
  onLocationTap: () => void = () => {};
  @State private availableWidth: number = 0;
  @State private availableHeight: number = 0;

  private fittedWidth(): number {
    return Math.max(0, Math.min(this.availableWidth - this.inset * 2,
      (this.availableHeight - this.inset * 2) * DETAIL_ASPECT));
  }

  private scaled(value: number): number {
    return value * this.fittedWidth() / DESIGN_WIDTH;
  }

  private courseArtwork(): Resource {
    if (!this.inWeek) return $r('app.media.not_this_week_course');
    const name = this.course.courseName;
    if (this.course.isPhysicalExperiment || name.includes('物理实验') || /^实验\d+-\d+/.test(name)) {
      return $r('app.media.physics_experiment');
    }
    if (name.includes('体育')) return $r('app.media.pe_course');
    return $r('app.media.normal_course');
  }

  @Builder
  private detailContent() {
    Stack({ alignContent: Alignment.Start }) {
      Image(this.courseArtwork()).width('100%').height('100%')
        .objectFit(ImageFit.Contain).opacity(0.96)
      Column() {
        Text(this.inWeek ? '本周' : '非本周')
          .fontSize(this.scaled(18)).fontWeight(FontWeight.Bold).fontColor('#17324D')
          .margin({ bottom: this.scaled(22) })
        Text(this.course.courseName)
          .fontSize(this.scaled(26)).fontWeight(FontWeight.Bold).fontColor('#17324D')
          .minFontSize(this.scaled(16)).maxFontSize(this.scaled(26))
          .maxLines(3).textOverflow({ overflow: TextOverflow.Ellipsis })
          .margin({ bottom: this.scaled(18) })
        if (this.showLocationAction) {
          Row({ space: this.scaled(4) }) {
            Image($r('app.media.location_on')).width(this.scaled(15)).height(this.scaled(15)).fillColor('#08785B')
            Text(this.course.location)
              .fontSize(this.scaled(20)).fontWeight(FontWeight.Medium).fontColor('#08785B')
              .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
          }.width('100%').margin({ bottom: this.scaled(18) })
            .accessibilityText(`在校园地图中查看${this.course.location}`).onClick(() => this.onLocationTap())
        } else {
          Text(this.course.location)
            .fontSize(this.scaled(20)).fontWeight(FontWeight.Medium).fontColor('#17324D')
            .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
            .margin({ bottom: this.scaled(18) })
        }
        Text(this.course.teacher)
          .fontSize(this.scaled(20)).fontWeight(FontWeight.Medium).fontColor('#17324D')
          .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
          .margin({ bottom: this.scaled(18) })
        Text(`教学班 ${this.course.dayOfWeek} · 第${this.course.startPeriod}-${this.course.endPeriod}节`)
          .fontSize(this.scaled(18)).fontColor('#17324D').maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis }).margin({ bottom: this.scaled(18) })
        Text(`第${this.course.weekRanges}周`).fontSize(this.scaled(18)).fontColor('#17324D')
      }
      .alignItems(HorizontalAlign.Start).width('60%')
      .padding({ left: this.scaled(20), right: this.scaled(16), top: this.scaled(24), bottom: this.scaled(24) })
      .margin({ left: this.scaled(18) })
      .backgroundColor('#CCFFFFFF').borderRadius(this.scaled(16))
    }
    .width(this.fittedWidth()).aspectRatio(DETAIL_ASPECT)
    .borderRadius(this.scaled(14)).clip(true).backgroundColor(Color.White)
  }

  build() {
    Column() {
      Column().width('100%').layoutWeight(1).onClick(() => this.onOutsideTap())
      if (this.fittedWidth() > 0) {
        Row() {
          Column().height('100%').layoutWeight(1)
            .accessibilityText('关闭课程详情').onClick(() => this.onOutsideTap())
          this.detailContent()
          Column().height('100%').layoutWeight(1).onClick(() => this.onOutsideTap())
        }.width('100%').height(this.fittedWidth() / DETAIL_ASPECT)
      }
      Column().width('100%').layoutWeight(1).onClick(() => this.onOutsideTap())
    }
    .width('100%').height('100%')
    .onAreaChange((_previous: Area, area: Area) => {
      this.availableWidth = Number.parseFloat(String(area.width));
      this.availableHeight = Number.parseFloat(String(area.height));
    })
  }
}
