/**
 * CourseCalendar — 课表网格画布
 *
 * 使用 Stack + 绝对定位 实现课程色块叠加效果：
 *   底层：背景网格（12 行 × 7 列）+ 节次号
 *   上层：CourseItem 色块（根据 dayOfWeek/startPeriod/endPeriod 定位）
 *
 * 每个课程色块的位置计算：
 *   x = LABEL_WIDTH + columnIndex × columnWidth
 *   columnIndex uses dayOfWeek - 1 (Monday first) or dayOfWeek % 7 (Sunday first)
 *   y = (startPeriod - 1) × PERIOD_HEIGHT
 *   width  = columnWidth
 *   height = (endPeriod - startPeriod + 1) × PERIOD_HEIGHT - 2
 *   columnWidth = (gridWidth - LABEL_WIDTH) / 7
 */
/**
 * CourseCalendar — 课表网格画布
 *
 * 文件路径：entry/src/main/ets/components/CourseCalendar.ets
 */
import { CourseData, LABEL_WIDTH, PERIOD_HEIGHT, DAY_LABELS, TIME_SLOTS, CourseTimeSlot, isCourseInWeek } from '../model/CourseModel';
import { CourseItem } from './CourseItem';
import { curves } from '@kit.ArkUI';

const PERIOD_ARRAY: number[] = [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12];
const DAYS_7: number[] = [1, 2, 3, 4, 5, 6, 7];
const WEEKDAY_NAMES_MONDAY_FIRST: string[] = ['周一', '周二', '周三', '周四', '周五', '周六', '周日'];
const WEEKDAY_NAMES_SUNDAY_FIRST: string[] = ['周日', '周一', '周二', '周三', '周四', '周五', '周六'];
const PERIOD_SLOT_HEIGHT: number = PERIOD_HEIGHT * 2 + 5;
const COURSE_ENTRANCE_DURATION = 260;
const MAX_ENTRANCE_STAGGER = 420;

interface CourseDisplayGroup {
  key: string;
  displayCourse: CourseData;
  relatedCourses: CourseData[];
  hasAlternateCourse: boolean;
  entranceDelay: number;
}

@Component
export struct CourseCalendar {
  /** 当前周的课程（已过滤） */
  @Prop @Watch('startInitialEntrance') courseList: CourseData[] = [];
  /** 当前周次 */
  @Prop currentWeek: number = 1;
  /** 周次变化时的强制刷新标记。 */
  @Prop refreshKey: number = 0;
  @Prop @Watch('onEntranceRequested') entranceKey: number = 0;
  @Prop @Watch('onVisibilityChanged') active: boolean = true;
  /** 当前周 7 天日期，由 CoursePage 计算后传入。 */
  @Prop weekDates: string[] = [];
  /** 左侧月份，由 CoursePage 根据当前周计算。 */
  @Prop monthLabel: string = '9月';
  /** 当前校区作息时间表。 */
  @Prop timeSlots: CourseTimeSlot[] = TIME_SLOTS;
  @Prop courseFontSize: number = 11;
  @Prop courseItalic: boolean = false;
  /** 是否将周日作为表头第一列。 */
  @Prop sundayFirst: boolean = false;
  /** 课程点击回调 */
  onCourseClick?: (course: CourseData, relatedCourses: CourseData[]) => void;
  /** 长按课表网格（空白格或已有课程）回调：dayOfWeek 为 1–7，startPeriod 为该大节起始节次。 */
  onSlotLongPress?: (dayOfWeek: number, startPeriod: number) => void;

  @State private gridWidth: number = 360;
  @State private columnWidth: number = 50;
  @State private coursesShown: boolean = false;
  private initialEntranceStarted: boolean = false;
  private entranceTimer: number = -1;
  private readonly entranceCurve = curves.cubicBezierCurve(0.2, 0.76, 0.32, 1.12);

  aboutToAppear(): void {
    this.calcColumnWidth();
    this.startInitialEntrance();
  }

  aboutToDisappear(): void {
    this.cancelEntrance();
  }

  private cancelEntrance(): void {
    if (this.entranceTimer === -1) return;
    clearTimeout(this.entranceTimer);
    this.entranceTimer = -1;
  }

  private notifySlotLongPress(dayOfWeek: number, startPeriod: number): void {
    if (this.onSlotLongPress !== undefined && this.onSlotLongPress !== null) {
      this.onSlotLongPress(dayOfWeek, startPeriod);
    }
  }

  private startInitialEntrance(): void {
    if (!this.active || this.initialEntranceStarted || this.courseList.length === 0) return;
    this.initialEntranceStarted = true;
    this.playEntrance();
  }

  private onVisibilityChanged(): void {
    if (this.active) {
      this.startInitialEntrance();
    } else if (this.initialEntranceStarted) {
      this.cancelEntrance();
      this.coursesShown = true;
    }
  }

  private onEntranceRequested(): void {
    if (!this.active || this.courseList.length === 0) return;
    this.initialEntranceStarted = true;
    this.playEntrance();
  }

  private playEntrance(): void {
    this.cancelEntrance();
    this.coursesShown = false;
    // 先提交课程块的初始状态，再触发带错峰延迟的动画。
    this.entranceTimer = setTimeout(() => {
      this.entranceTimer = -1;
      this.coursesShown = true;
    }, 48);
  }

  private calcColumnWidth(): void {
    const gw = typeof this.gridWidth === 'number' && !isNaN(this.gridWidth) ? this.gridWidth : 360;
    const lw = typeof LABEL_WIDTH === 'number' && !isNaN(LABEL_WIDTH) ? LABEL_WIDTH : 36;
    const w = (gw - lw) / 7;
    this.columnWidth = (!isNaN(w) && w > 0) ? w : 50;
  }

  private todayWeekday(): number {
    const day = new Date().getDay();
    return day === 0 ? 7 : day;
  }

  private displayWeekday(day: number): number {
    return this.sundayFirst ? (day === 1 ? 7 : day - 1) : day;
  }

  private displayWeekdayName(day: number): string {
    const names = this.sundayFirst
      ? WEEKDAY_NAMES_SUNDAY_FIRST
      : WEEKDAY_NAMES_MONDAY_FIRST;
    return names[day - 1];
  }

  private getColumnIndex(dayOfWeek: number): number {
    return this.sundayFirst ? dayOfWeek % 7 : dayOfWeek - 1;
  }

  /** 同一天、相同起止节次的课程共用一个课表位置。 */
  private coursePositionKey(course: CourseData): string {
    return `${course.dayOfWeek}-${course.startPeriod}-${course.endPeriod}`;
  }

  private courseIdentity(course: CourseData): string {
    return `${course.courseName}|${course.teacher}|${course.location}`;
  }

  /**
   * 判断两个周次表达式是否真的覆盖不同教学周，避免仅因字符串写法不同误显示三角形。
   */
  private hasDifferentWeekSchedule(first: CourseData, second: CourseData): boolean {
    for (let week = 1; week <= 25; week++) {
      if (isCourseInWeek(first, week) !== isCourseInWeek(second, week)) {
        return true;
      }
    }
    return false;
  }

  /** 仅“不同课程 + 不同周次 + 相同课表位置”才属于可左右切换的课程组。 */
  private isAlternateCourseGroup(courses: CourseData[]): boolean {
    for (let i = 0; i < courses.length; i++) {
      for (let j = i + 1; j < courses.length; j++) {
        if (this.courseIdentity(courses[i]) !== this.courseIdentity(courses[j]) &&
          this.hasDifferentWeekSchedule(courses[i], courses[j])) {
          return true;
        }
      }
    }
    return false;
  }

  private orderRelatedCourses(courses: CourseData[], displayCourse: CourseData): CourseData[] {
    const ordered: CourseData[] = [displayCourse];
    for (let i = 0; i < courses.length; i++) {
      if (courses[i] !== displayCourse) {
        ordered.push(courses[i]);
      }
    }
    return ordered;
  }

  /**
   * 先按课表位置合并课程，当前位置优先展示本周课程；没有本周课程时展示第一门。
   * 这样非本周课程不会覆盖当前周正在上的课程。
   */
  private getDisplayGroups(): CourseDisplayGroup[] {
    const groupedCourses: CourseData[][] = [];
    const groupKeys: string[] = [];
    for (let i = 0; i < this.courseList.length; i++) {
      const course = this.courseList[i];
      const key = this.coursePositionKey(course);
      let groupIndex = groupKeys.indexOf(key);
      if (groupIndex < 0) {
        groupKeys.push(key);
        groupedCourses.push([]);
        groupIndex = groupedCourses.length - 1;
      }
      groupedCourses[groupIndex].push(course);
    }

    const result: CourseDisplayGroup[] = [];
    for (let i = 0; i < groupedCourses.length; i++) {
      const courses = groupedCourses[i];
      let displayCourse = courses[0];
      for (let j = 0; j < courses.length; j++) {
        if (isCourseInWeek(courses[j], this.currentWeek)) {
          displayCourse = courses[j];
          break;
        }
      }
      const hasAlternateCourse = this.isAlternateCourseGroup(courses);
      result.push({
        key: groupKeys[i],
        displayCourse: displayCourse,
        relatedCourses: hasAlternateCourse ? this.orderRelatedCourses(courses, displayCourse) : [displayCourse],
        hasAlternateCourse: hasAlternateCourse,
        entranceDelay: 0,
      });
    }
    const entranceOrder = result.slice().sort((left: CourseDisplayGroup, right: CourseDisplayGroup) =>
      left.displayCourse.startPeriod - right.displayCourse.startPeriod ||
      this.getColumnIndex(left.displayCourse.dayOfWeek) - this.getColumnIndex(right.displayCourse.dayOfWeek) ||
      left.displayCourse.endPeriod - right.displayCourse.endPeriod);
    const stagger = Math.min(34, MAX_ENTRANCE_STAGGER / Math.max(1, entranceOrder.length - 1));
    entranceOrder.forEach((group: CourseDisplayGroup, index: number) => {
      group.entranceDelay = Math.round(index * stagger);
    });
    return result;
  }

  build() {
    Column() {
      // ── 日头 ──
      Row() {
        Text(this.monthLabel).width(LABEL_WIDTH).fontSize(12).fontColor('#666666')
          .fontWeight(FontWeight.Medium).textAlign(TextAlign.Center)
        ForEach(DAYS_7, (day: number) => {
          Column() {
            Text(this.displayWeekdayName(day)).fontSize(13).fontWeight(FontWeight.Medium)
              .fontColor(this.displayWeekday(day) === this.todayWeekday() ? '#2196F3' : '#666666')
            Text(this.weekDates[day - 1] ? this.weekDates[day - 1] : '').fontSize(10)
              .fontColor(this.displayWeekday(day) === this.todayWeekday() ? '#2196F3' : '#999999')
              .margin({ top: 3 })
          }
          .width(this.columnWidth)
          .alignItems(HorizontalAlign.Center)
        }, (day: number) => `header-${day}`)
      }.width('100%').height(52).backgroundColor(Color.White).border({
        width: { bottom: 0.5 },
        color: '#E0E0E0',
      })

      // ── 课表网格 ──
      Scroll() {
        Stack() {
          // 背景网格
          Column() {
            ForEach(this.timeSlots, (slot: CourseTimeSlot) => {
              Column() {
                Row() {
                  Column() {
                    Text(slot.start).fontSize(10).fontColor('#999999')
                    Text('|').fontSize(10).fontColor('#CCCCCC').margin({ top: 2, bottom: 2 })
                    Text(slot.end).fontSize(10).fontColor('#999999')
                  }
                  .width(LABEL_WIDTH)
                  .height(PERIOD_SLOT_HEIGHT)
                  .justifyContent(FlexAlign.Center)
                  .alignItems(HorizontalAlign.Center)
                  ForEach(DAYS_7, (day: number) => {
                    Text('').width(this.columnWidth - 1).height(PERIOD_SLOT_HEIGHT)
                      .gesture(LongPressGesture().onAction(() => {
                        this.notifySlotLongPress(this.displayWeekday(day), slot.startPeriod);
                      }))
                  }, (day: number) => `grid-${slot.start}-${slot.end}-${day}`)
                }.width('100%').height(PERIOD_SLOT_HEIGHT)
                Divider().height(0.5).color('#EEEEEE').width('100%')
              }
            }, (slot: CourseTimeSlot, index: number) => `slot-${index}-${slot.start}-${slot.end}`)
          }
          .width('100%')

          // 课程色块（绝对定位）
          ForEach(this.getDisplayGroups(), (group: CourseDisplayGroup) => {
            Stack() {
              CourseItem({
                courseName: group.displayCourse.courseName,
                teacher: group.displayCourse.teacher,
                location: group.displayCourse.location,
                color: group.displayCourse.color ? group.displayCourse.color : '#66cc99',
                isDimmed: !isCourseInWeek(group.displayCourse, this.currentWeek),
                hasAlternateCourse: group.hasAlternateCourse,
                fontSize: this.courseFontSize,
                italic: this.courseItalic,
                bgImage: null,
                onItemTap: () => {
                  if (this.onCourseClick !== undefined && this.onCourseClick !== null) {
                    this.onCourseClick(group.displayCourse, group.relatedCourses);
                  }
                },
              })
            }
              .opacity(this.coursesShown ? 1 : 0)
              .scale({ x: this.coursesShown ? 1 : 0.85, y: this.coursesShown ? 1 : 0.85 })
              .translate({ y: this.coursesShown ? 0 : 10 })
              .animation({
                duration: this.coursesShown ? COURSE_ENTRANCE_DURATION : 0,
                delay: this.coursesShown ? group.entranceDelay : 0,
                curve: this.entranceCurve
              })
              .gesture(LongPressGesture().onAction(() => {
                this.notifySlotLongPress(group.displayCourse.dayOfWeek, group.displayCourse.startPeriod);
              }))
              .hitTestBehavior(this.coursesShown ? HitTestMode.Default : HitTestMode.None)
              .position({
              x: (typeof LABEL_WIDTH === 'number' ? LABEL_WIDTH : 36) +
                this.getColumnIndex(group.displayCourse.dayOfWeek) * this.columnWidth + 1,
              y: (group.displayCourse.startPeriod - 1) * ((typeof PERIOD_HEIGHT === 'number' ? PERIOD_HEIGHT : 60) + 5) + 1,
            })
            .width(this.columnWidth - 3)
            .height((group.displayCourse.endPeriod - group.displayCourse.startPeriod + 1) * ((typeof PERIOD_HEIGHT === 'number' ? PERIOD_HEIGHT : 60) + 5) - 3)
          }, (group: CourseDisplayGroup) => `${this.refreshKey}-${group.key}-${group.displayCourse.courseName}-${group.displayCourse.teacher}-${group.displayCourse.weekRanges}`)
        }
        .width('100%')
        .height(this.timeSlots.length * PERIOD_SLOT_HEIGHT + 10)
        .onAreaChange((_old: Area, newArea: Area) => {
          const raw = newArea.width;
          const w = typeof raw === 'number' && !isNaN(raw) && raw > 0 ? raw : 360;
          if (Math.abs(w - this.gridWidth) > 0.5) {
            this.gridWidth = w;
            this.calcColumnWidth();
          }
        })
      }
      .width('100%')
    }
    .width('100%')
  }
}
