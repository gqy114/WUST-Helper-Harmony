import router from '@ohos.router';
import { promptAction } from '@kit.ArkUI';
import { common } from '@kit.AbilityKit';
import { AppStorage as PreferenceStorage } from '../../store/AppStorage';
import { CourseReminderService } from '../../service/CourseReminderService';
import { ScheduleWidgetRefresh } from '../../widget/ScheduleWidgetRefresh';
import { CourseData, TOTAL_WEEKS, getCourseColor } from '../../model/CourseModel';
import {
  CourseEditDraft,
  PERIOD_COUNT,
  buildCourseFromDraft,
  courseWeeksLabel,
  draftFromCourse,
  normalizeCourseWeeks,
  sameCourseContent
} from '../../model/CourseEditModel';

interface CourseEditParams {
  mode?: string;
  courseJson?: string;
  dayOfWeek?: number;
  startPeriod?: number;
}

const WEEKDAY_LABELS: string[] = ['周一', '周二', '周三', '周四', '周五', '周六', '周日'];

/**
 * 添加 / 编辑课程页（对齐 Android EditActivity）。
 *
 * 入口：长按课表空白格（预填星期与节次）、“更多 → 添加课程”、课程详情“编辑课程”。
 * 保存后课程写入「我的课表」的当前学期；编辑页底部可删除该课程。
 */
@Entry
@Component
struct CourseEditPage {
  @State private isEdit: boolean = false;
  @State private courseName: string = '';
  @State private teacher: string = '';
  @State private location: string = '';
  @State private classNo: string = '';
  @State private weeks: number[] = [];
  @State private dayOfWeek: number = 1;
  @State private startPeriod: number = 1;
  @State private endPeriod: number = 2;
  @State private saving: boolean = false;
  private original: CourseData | null = null;

  aboutToAppear(): void {
    const params = router.getParams() as CourseEditParams;
    if (params && params.mode === 'edit' && params.courseJson) {
      try {
        const course: CourseData = JSON.parse(params.courseJson) as CourseData;
        this.original = course;
        this.isEdit = true;
        const draft: CourseEditDraft = draftFromCourse(course);
        this.courseName = draft.courseName;
        this.teacher = draft.teacher;
        this.location = draft.location;
        this.classNo = draft.classNo;
        this.weeks = draft.weeks;
        this.dayOfWeek = draft.dayOfWeek;
        this.startPeriod = draft.startPeriod;
        this.endPeriod = draft.endPeriod;
        return;
      } catch {
        promptAction.showToast({ message: '课程数据异常，请返回重试', duration: 1600 });
      }
    }
    if (params && params.dayOfWeek && params.dayOfWeek >= 1 && params.dayOfWeek <= 7) {
      this.dayOfWeek = params.dayOfWeek;
    }
    if (params && params.startPeriod && params.startPeriod >= 1 && params.startPeriod <= PERIOD_COUNT) {
      this.startPeriod = params.startPeriod;
      this.endPeriod = Math.min(PERIOD_COUNT, params.startPeriod + 1);
    }
  }

  private allWeeks(): number[] {
    const list: number[] = [];
    for (let week = 1; week <= TOTAL_WEEKS; week++) list.push(week);
    return list;
  }

  private isWeekSelected(week: number): boolean {
    return this.weeks.indexOf(week) >= 0;
  }

  private toggleWeek(week: number): void {
    const next: number[] = this.weeks.slice();
    const at: number = next.indexOf(week);
    if (at >= 0) next.splice(at, 1);
    else next.push(week);
    this.weeks = normalizeCourseWeeks(next);
  }

  private weeksLabel(): string {
    return courseWeeksLabel(this.weeks);
  }

  private periodOptions(): SelectOption[] {
    const options: SelectOption[] = [];
    for (let period = 1; period <= PERIOD_COUNT; period++) options.push({ value: `第${period}节` });
    return options;
  }

  private draft(): CourseEditDraft {
    return {
      courseName: this.courseName,
      teacher: this.teacher,
      location: this.location,
      classNo: this.classNo,
      dayOfWeek: this.dayOfWeek,
      startPeriod: this.startPeriod,
      endPeriod: this.endPeriod,
      weeks: this.weeks
    };
  }

  /** 手动增删改课程后同步上课提醒与桌面课表卡片（此前只在教务刷新时刷新）。 */
  private refreshCourseSideEffects(): void {
    CourseReminderService.refreshInBackground();
    try {
      ScheduleWidgetRefresh.run(getContext(this) as common.UIAbilityContext,
        PreferenceStorage.getInstance().getSessionEpoch());
    } catch (error) {
      console.warn('CourseEditPage', `widget refresh failed: ${JSON.stringify(error)}`);
    }
  }

  private async save(): Promise<void> {
    if (this.saving) return;
    const storage = PreferenceStorage.getInstance();
    if (await storage.getCurrentArchiveId() !== 'mine') {
      promptAction.showToast({ message: '共享课表仅支持查看，不能修改课程', duration: 1500 });
      return;
    }
    this.saving = true;
    try {
      const currentCourses: CourseData[] = await storage.getCurrentCourses();
      const color: string = this.original && this.original.color
        ? this.original.color : getCourseColor(currentCourses.length);
      const plan = buildCourseFromDraft(this.draft(), this.isEdit ? this.original : null, color);
      if (plan.error.length > 0 || !plan.course) {
        promptAction.showToast({ message: plan.error || '请检查课程信息', duration: 1500 });
        return;
      }
      if (this.isEdit) {
        if (!this.original) return;
        let exists = false;
        for (let i = 0; i < currentCourses.length; i++) {
          if (sameCourseContent(currentCourses[i], this.original)) { exists = true; break; }
        }
        if (!exists) {
          promptAction.showToast({ message: '课程已变化，请返回课表重试', duration: 1500 });
          return;
        }
      }
      const saved: boolean = await storage.saveCustomCourse(plan.course, this.isEdit ? this.original : null);
      if (!saved) {
        promptAction.showToast({ message: '保存失败，请稍后重试', duration: 1500 });
        return;
      }
      this.refreshCourseSideEffects();
      promptAction.showToast({ message: this.isEdit ? '课程已修改' : '课程已添加', duration: 1200 });
      AppStorage.setOrCreate('courseDataVersion', (AppStorage.get<number>('courseDataVersion') ?? 0) + 1);
      router.back();
    } catch (error) {
      console.warn('CourseEditPage', `save course failed: ${JSON.stringify(error)}`);
      promptAction.showToast({ message: '保存失败，请稍后重试', duration: 1500 });
    } finally {
      this.saving = false;
    }
  }

  private confirmDelete(): void {
    if (!this.original || this.saving) return;
    const course: CourseData = this.original;
    AlertDialog.show({
      title: '删除课程',
      message: `确认删除「${course.courseName}」吗？`,
      primaryButton: { value: '取消', action: () => {} },
      secondaryButton: { value: '删除', action: () => { this.deleteCourse(course); } }
    });
  }

  private async deleteCourse(course: CourseData): Promise<void> {
    if (this.saving) return;
    const storage = PreferenceStorage.getInstance();
    if (await storage.getCurrentArchiveId() !== 'mine') {
      promptAction.showToast({ message: '共享课表仅支持查看，不能删除课程', duration: 1500 });
      return;
    }
    this.saving = true;
    try {
      const removed: boolean = await storage.deleteCourseFromCurrent(course);
      if (!removed) {
        promptAction.showToast({ message: '删除失败，请稍后重试', duration: 1500 });
        return;
      }
      this.refreshCourseSideEffects();
      promptAction.showToast({ message: '课程已删除', duration: 1200 });
      AppStorage.setOrCreate('courseDataVersion', (AppStorage.get<number>('courseDataVersion') ?? 0) + 1);
      router.back();
    } catch (error) {
      console.warn('CourseEditPage', `delete course failed: ${JSON.stringify(error)}`);
      promptAction.showToast({ message: '删除失败，请稍后重试', duration: 1500 });
    } finally {
      this.saving = false;
    }
  }

  build() {
    Column() {
      Row() {
        Text('‹').fontSize(36).fontColor('#222222').width(34).height(44).textAlign(TextAlign.Center)
          .onClick(() => { if (!this.saving) router.back(); })
        Text(this.isEdit ? '编辑课程' : '添加课程').fontSize(20).fontWeight(FontWeight.Bold).fontColor('#222222')
          .layoutWeight(1).margin({ left: 6 })
        Text(this.saving ? '保存中…' : '保存').fontSize(17).fontWeight(FontWeight.Bold)
          .fontColor(this.saving ? '#999999' : '#20C894').padding({ left: 10, right: 4, top: 8, bottom: 8 })
          .onClick(() => { this.save(); })
      }.width('100%').height(56).padding({ left: 10, right: 12 }).backgroundColor(Color.White)
        .alignItems(VerticalAlign.Center)

      Scroll() {
        Column() {
          Column() {
            Text('课程名称').fontSize(13).fontColor('#888888').width('100%')
            TextInput({ text: this.courseName, placeholder: '请输入课程名称' })
              .fontSize(16).fontColor('#333333').backgroundColor('#F7F8F9').borderRadius(10)
              .height(46).margin({ top: 6 }).enableAutoFill(false)
              .onChange((value: string) => { this.courseName = value; })
            Text('教学班号').fontSize(13).fontColor('#888888').width('100%').margin({ top: 14 })
            TextInput({ text: this.classNo, placeholder: '选填' })
              .fontSize(16).fontColor('#333333').backgroundColor('#F7F8F9').borderRadius(10)
              .height(46).margin({ top: 6 }).enableAutoFill(false)
              .onChange((value: string) => { this.classNo = value; })
          }.width('100%').padding({ left: 16, right: 16, top: 14, bottom: 16 })
            .backgroundColor(Color.White).borderRadius(14)

          Column() {
            Text('老师').fontSize(13).fontColor('#888888').width('100%')
            TextInput({ text: this.teacher, placeholder: '选填' })
              .fontSize(16).fontColor('#333333').backgroundColor('#F7F8F9').borderRadius(10)
              .height(46).margin({ top: 6 }).enableAutoFill(false)
              .onChange((value: string) => { this.teacher = value; })
            Text('教室').fontSize(13).fontColor('#888888').width('100%').margin({ top: 14 })
            TextInput({ text: this.location, placeholder: '选填，如 教1-203' })
              .fontSize(16).fontColor('#333333').backgroundColor('#F7F8F9').borderRadius(10)
              .height(46).margin({ top: 6 }).enableAutoFill(false)
              .onChange((value: string) => { this.location = value; })
          }.width('100%').padding({ left: 16, right: 16, top: 14, bottom: 16 })
            .backgroundColor(Color.White).borderRadius(14).margin({ top: 12 })

          Column() {
            Text('上课时间').fontSize(15).fontWeight(FontWeight.Bold).fontColor('#333333').width('100%')
            Row() {
              Text('星期').fontSize(14).fontColor('#888888').width(64)
              Select(WEEKDAY_LABELS.map((label: string): SelectOption => ({ value: label })))
                .value(WEEKDAY_LABELS[Math.max(0, Math.min(6, this.dayOfWeek - 1))])
                .selected(Math.max(0, Math.min(6, this.dayOfWeek - 1)))
                .font({ size: 15 }).fontColor('#333333').layoutWeight(1).height(42)
                .backgroundColor('#F7F8F9').borderRadius(8)
                .onSelect((index: number) => { this.dayOfWeek = index + 1; })
            }.width('100%').margin({ top: 8 }).alignItems(VerticalAlign.Center)
            Row() {
              Text('开始节次').fontSize(14).fontColor('#888888').width(64)
              Select(this.periodOptions())
                .value(`第${this.startPeriod}节`)
                .selected(Math.max(0, Math.min(PERIOD_COUNT - 1, this.startPeriod - 1)))
                .font({ size: 15 }).fontColor('#333333').layoutWeight(1).height(42)
                .backgroundColor('#F7F8F9').borderRadius(8)
                .onSelect((index: number) => {
                  this.startPeriod = index + 1;
                  if (this.endPeriod < this.startPeriod) this.endPeriod = this.startPeriod;
                })
            }.width('100%').margin({ top: 8 }).alignItems(VerticalAlign.Center)
            Row() {
              Text('结束节次').fontSize(14).fontColor('#888888').width(64)
              Select(this.periodOptions())
                .value(`第${this.endPeriod}节`)
                .selected(Math.max(0, Math.min(PERIOD_COUNT - 1, this.endPeriod - 1)))
                .font({ size: 15 }).fontColor('#333333').layoutWeight(1).height(42)
                .backgroundColor('#F7F8F9').borderRadius(8)
                .onSelect((index: number) => {
                  this.endPeriod = index + 1;
                  if (this.startPeriod > this.endPeriod) this.startPeriod = this.endPeriod;
                })
            }.width('100%').margin({ top: 8 }).alignItems(VerticalAlign.Center)
          }.width('100%').padding({ left: 16, right: 16, top: 14, bottom: 16 })
            .backgroundColor(Color.White).borderRadius(14).margin({ top: 12 })

          Column() {
            Row() {
              Text('上课周次').fontSize(15).fontWeight(FontWeight.Bold).fontColor('#333333').layoutWeight(1)
              Text(this.weeksLabel()).fontSize(14).fontColor('#20A878')
            }.width('100%')
            Flex({ wrap: FlexWrap.Wrap }) {
              ForEach(this.allWeeks(), (week: number) => {
                Text(`${week}`).width(44).height(36).textAlign(TextAlign.Center).fontSize(15)
                  .fontColor(this.isWeekSelected(week) ? Color.White : '#555555')
                  .backgroundColor(this.isWeekSelected(week) ? '#20C894' : '#F1F3F4')
                  .borderRadius(8).margin({ right: 6, bottom: 6 })
                  .onClick(() => { this.toggleWeek(week); })
              }, (week: number) => `${week}`)
            }.width('100%').margin({ top: 10 })
            Text('点击选择上课周次；长按课表空白格可快速添加对应位置的课程')
              .fontSize(12).fontColor('#999999').width('100%').lineHeight(18).margin({ top: 4 })
          }.width('100%').padding({ left: 16, right: 16, top: 14, bottom: 16 })
            .backgroundColor(Color.White).borderRadius(14).margin({ top: 12 })

          if (this.isEdit) {
            Button(this.saving ? '处理中…' : '删除课程').enabled(!this.saving)
              .width('100%').height(48).fontSize(16).fontWeight(FontWeight.Bold)
              .fontColor('#D0442F').backgroundColor('#FDECEA').borderRadius(24).margin({ top: 18 })
              .onClick(() => { this.confirmDelete(); })
          }
        }.width('100%').padding({ left: 14, right: 14, top: 12, bottom: 28 })
      }.layoutWeight(1).width('100%').scrollBar(BarState.Off)
    }.width('100%').height('100%').backgroundColor('#F5F6F8')
  }
}
