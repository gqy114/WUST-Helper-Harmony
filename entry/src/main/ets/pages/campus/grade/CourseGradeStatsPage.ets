import { CampusToolHeader } from '../../../components/CampusToolHeader';
import {
  CourseGradeGroup, CourseGradeQuery, CourseGradeStat, courseGradeTerms, GRADE_SORT_MEAN, groupCourseGradeStats
} from '../../../model/CourseGradeStats';
import { CourseGradeStatsApi } from '../../../net/CourseGradeStatsApi';
import { AppStorage } from '../../../store/AppStorage';

const ACCENT = '#08785B';
const TEXT = $r('sys.color.ohos_id_color_text_primary');
const MUTED = $r('sys.color.ohos_id_color_text_secondary');
const SURFACE = $r('sys.color.ohos_id_color_background');
const BACKGROUND = $r('sys.color.ohos_id_color_sub_background');
const SORT_OPTIONS: SelectOption[] = [{ value: '平均分' }, { value: '及格率' }, { value: '中位数' }];

@Entry
@Component
struct CourseGradeStatsPage {
  @State private courseName: string = '';
  @State private teacherName: string = '';
  @State private termIndex: number = 0;
  @State private sortIndex: number = GRADE_SORT_MEAN;
  @State private loading: boolean = false;
  @State private error: string = '';
  @State private conditions: string = '';
  @State private groups: CourseGradeGroup[] = [];
  private terms: string[] = courseGradeTerms(new Date());
  private termOptions: SelectOption[] = this.terms.map((value: string): SelectOption => ({ value }));
  private items: CourseGradeStat[] = [];
  private requestId: number = 0;

  aboutToDisappear(): void {
    this.requestId++;
    this.loading = false;
  }

  private async search(): Promise<void> {
    if (this.loading) return;
    const courseName = this.courseName.trim();
    const teacherName = this.teacherName.trim();
    if (!courseName && !teacherName) return;
    const query: CourseGradeQuery = { courseName, teacherName, term: this.termIndex ? this.terms[this.termIndex] : '' };
    const request = ++this.requestId;
    const storage = AppStorage.getInstance();
    const epoch = storage.getSessionEpoch();
    this.loading = true;
    this.error = '';
    this.items = [];
    this.groups = [];
    this.conditions = [courseName, teacherName, this.terms[this.termIndex]].filter((value: string) => !!value).join(' · ');
    try {
      const items = await CourseGradeStatsApi.search(query);
      if (request !== this.requestId) return;
      if (!storage.isSessionCurrent(epoch)) {
        this.error = '账号已切换，请重新查询';
        return;
      }
      this.items = items;
      this.groups = groupCourseGradeStats(items, this.sortIndex);
    } catch (error) {
      if (request === this.requestId) this.error = (error as Error).message || '查询失败，请重试';
    } finally {
      if (request === this.requestId) this.loading = false;
    }
  }

  @Builder
  private filters() {
    Column({ space: 10 }) {
      Text('填写课程名称或教师姓名，至少一项。教师姓名需与教务记录一致。')
        .fontSize(13).fontColor(MUTED).width('100%')
      TextInput({ text: this.courseName, placeholder: '课程名称关键词' })
        .height(44).width('100%').maxLength(255).enterKeyType(EnterKeyType.Search)
        .enabled(!this.loading).onChange((value: string) => { this.courseName = value; })
        .onSubmit(() => { this.search(); })
      TextInput({ text: this.teacherName, placeholder: '教师全名' })
        .height(44).width('100%').maxLength(255).enterKeyType(EnterKeyType.Search)
        .enabled(!this.loading).onChange((value: string) => { this.teacherName = value; })
        .onSubmit(() => { this.search(); })
      Row({ space: 12 }) {
        Text('学期').fontSize(14).fontColor(TEXT)
        Select(this.termOptions).selected(this.termIndex).value(this.terms[this.termIndex])
          .enabled(!this.loading).onSelect((index: number) => { this.termIndex = index; })
      }.width('100%')
      Button(this.loading ? '查询中…' : '查询').width('100%').height(42).backgroundColor(ACCENT)
        .enabled(!this.loading && (!!this.courseName.trim() || !!this.teacherName.trim()))
        .onClick(() => { this.search(); })
    }.width('100%').padding(16).backgroundColor(SURFACE).borderRadius(16)
  }

  @Builder
  private metric(label: string, value: string) {
    Column({ space: 4 }) {
      Text(value).fontSize(16).fontWeight(FontWeight.Bold).fontColor(TEXT)
      Text(label).fontSize(12).fontColor(MUTED)
    }.layoutWeight(1).alignItems(HorizontalAlign.Start)
  }

  @Builder
  private teacher(item: CourseGradeStat) {
    Column({ space: 10 }) {
      Row({ space: 8 }) {
        Text(item.teacherName || '未标注教师').fontSize(16).fontWeight(FontWeight.Medium)
          .fontColor(TEXT).layoutWeight(1)
        Text(item.available ? `${item.sampleSize} 条有效成绩` : '样本不足')
          .fontSize(12).fontColor(MUTED)
      }.width('100%')
      if (item.available) {
        Row() {
          this.metric('平均分', item.mean.toFixed(1))
          this.metric('中位数', item.median.toFixed(1))
          this.metric('最高分', item.maxScore.toFixed(1))
        }.width('100%')
        Row() {
          this.metric('及格率', `${(item.passRate * 100).toFixed(1)}%`)
          this.metric('满绩率', `${(item.fullGpaRate * 100).toFixed(1)}%`)
          Blank().layoutWeight(1)
        }.width('100%')
      }
    }.width('100%').padding({ top: 8, bottom: 8 })
  }

  @Builder
  private results() {
    Row({ space: 10 }) {
      Text(`共 ${this.groups.length} 门课程`).fontSize(18).fontWeight(FontWeight.Bold).fontColor(TEXT).layoutWeight(1)
      Text('教师排序').fontSize(12).fontColor(MUTED)
      Select(SORT_OPTIONS).selected(this.sortIndex).value(SORT_OPTIONS[this.sortIndex].value)
        .onSelect((index: number) => {
          this.sortIndex = index;
          this.groups = groupCourseGradeStats(this.items, index);
        })
    }.width('100%')
    ForEach(this.groups, (group: CourseGradeGroup) => {
      Column({ space: 8 }) {
        Text(group.courseName).fontSize(18).fontWeight(FontWeight.Bold).fontColor(TEXT).width('100%')
        ForEach(group.teachers, (item: CourseGradeStat) => {
          Divider()
          this.teacher(item)
        }, (item: CourseGradeStat, index: number) => `${index}:${item.teacherName}`)
      }.width('100%').padding(16).backgroundColor(SURFACE).borderRadius(16)
    }, (group: CourseGradeGroup) => `${this.conditions}:${this.sortIndex}:${group.courseName}`)
  }

  build() {
    Column() {
      CampusToolHeader({ title: '课程成绩统计', accent: ACCENT, filled: true,
        back: () => { this.getUIContext().getRouter().back(); } })
      Scroll() {
        Column({ space: 14 }) {
          this.filters()
          if (this.conditions) {
            Text(this.conditions).width('100%').fontSize(13).fontColor(MUTED)
            if (this.loading) {
              LoadingProgress().width(32).height(32).color(ACCENT)
            } else if (this.error) {
              Text(this.error).width('100%').fontSize(14).fontColor(MUTED)
            } else if (!this.groups.length) {
              Text('没有找到符合条件的成绩统计').width('100%').fontSize(14).fontColor(MUTED)
            } else {
              this.results()
            }
          }
        }.width('100%').padding(16)
      }.width('100%').layoutWeight(1).align(Alignment.TopStart)
    }.width('100%').height('100%').backgroundColor(BACKGROUND)
  }
}
