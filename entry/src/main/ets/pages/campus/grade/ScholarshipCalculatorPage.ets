import { promptAction, router } from '@kit.ArkUI';
import { AppStorage } from '../../../store/AppStorage';
import { GradeBean } from '../../../model/GradeModel';
import { GradeStore } from '../../../store/GradeStore';

interface CalcCourse {
  id: string;
  name: string;
  credit: number;
  gpa: number;
  score: number;
  schoolTerm: string;
  tagLabel: string;
  selected: boolean;
  weight: number;
}

@Entry
@Component
struct ScholarshipCalculatorPage {
  @State private mode: string = 'select';
  @State private courses: CalcCourse[] = [];
  private allCourses: CalcCourse[] = [];
  @State private weightedGpa: number = 0;
  @State private showSortMenu: boolean = false;
  @State private sortMenuOpacity: number = 0;
  @State private sortMenuScale: number = 0.8;
  @State private sortMode: string = '学分';
  @State private showYearPicker: boolean = false;
  @State private termOptions: string[] = ['全部学期'];
  @State private selectedTermOption: string = '全部学期';
  @State private pendingTermIndex: number = 0;

  aboutToAppear(): void {
    this.loadCourses();
  }

  onBackPress(): boolean {
    if (this.showYearPicker) {
      this.showYearPicker = false;
      return true;
    }
    if (this.showSortMenu) {
      this.closeSortMenu();
      return true;
    }
    if (this.mode === 'result') {
      this.mode = 'select';
      return true;
    }
    return false;
  }

  private gradeTagLabel(grade: GradeBean): string {
    const nature = grade.examNature || '';
    const rawGrade = grade.grade || '';
    if (grade.rebuildTag === 1 || nature.indexOf('重修') >= 0) return '重修';
    if (grade.reExamTag === 1 || nature.indexOf('补考') >= 0) return '补考';
    if (grade.missExamTag === 1 || nature.indexOf('缺考') >= 0) return '缺考';
    if (nature.indexOf('缓考') >= 0 || rawGrade.indexOf('缓考') >= 0) return '缓考';
    return '';
  }

  private async loadCourses(): Promise<void> {
    let grades: GradeBean[] = GradeStore.getInstance().allGradeList;
    if (grades.length === 0) {
      try {
        const raw = await AppStorage.getInstance().getCachedGrades();
        if (raw) {
          const cached = JSON.parse(raw) as GradeBean[];
          if (Array.isArray(cached) && cached.length > 0) {
            grades = cached;
            GradeStore.getInstance().allGradeList = cached;
            GradeStore.getInstance().extractTerms(cached);
          }
        }
      } catch {
        grades = [];
      }
    }
    if (grades.length === 0) {
      this.allCourses = [];
      this.courses = [];
      this.termOptions = ['全部学期'];
      this.selectedTermOption = '全部学期';
      return;
    }

    const loaded: CalcCourse[] = [];
    const termSet: string[] = [];
    const yearSet: string[] = [];
    for (let i = 0; i < grades.length; i++) {
      const grade = grades[i];
      const term = (grade.schoolTerm || '').trim();
      if (term && termSet.indexOf(term) < 0) {
        termSet.push(term);
        const match = /^(\d{4}-\d{4})/.exec(term);
        if (match && yearSet.indexOf(match[1]) < 0) {
          yearSet.push(match[1]);
        }
      }
      loaded.push({
        id: `${i}_${grade.courseNum || ''}_${term}_${grade.courseName}`,
        name: grade.courseName,
        credit: parseFloat(grade.courseCredit) || 0,
        gpa: parseFloat(grade.gradePoint) || 0,
        score: parseFloat(grade.grade) || 0,
        schoolTerm: term,
        tagLabel: this.gradeTagLabel(grade),
        selected: true,
        weight: 1
      });
    }
    termSet.sort().reverse();
    yearSet.sort().reverse();
    this.allCourses = loaded;
    this.termOptions = ['全部学期'].concat(yearSet.map((year: string) => `${year}学年`)).concat(termSet);
    this.applyTermFilter('全部学期');
  }

  private cloneCourse(course: CalcCourse, selected: boolean, weight: number): CalcCourse {
    return {
      id: course.id,
      name: course.name,
      credit: course.credit,
      gpa: course.gpa,
      score: course.score,
      schoolTerm: course.schoolTerm,
      tagLabel: course.tagLabel,
      selected,
      weight
    };
  }

  private applyTermFilter(option: string): void {
    const targetOption = this.termOptions.indexOf(option) >= 0 ? option : '全部学期';
    this.selectedTermOption = targetOption;
    let filtered: CalcCourse[];
    if (targetOption === '全部学期') {
      filtered = this.allCourses.slice();
    } else if (targetOption.endsWith('学年')) {
      const prefix = targetOption.replace('学年', '') + '-';
      filtered = this.allCourses.filter((c: CalcCourse) => c.schoolTerm.startsWith(prefix));
    } else {
      filtered = this.allCourses.filter((c: CalcCourse) => c.schoolTerm === targetOption);
    }

    // 同一门课存在多次考试/重修记录时，遵循成绩说明规则默认只勾选非缓考中最高的一次；
    // 保留全部记录并标注学期与重修/补考标识，用户仍可手动调整勾选。
    const bestIndexByName = new Map<string, number>();
    for (let i = 0; i < filtered.length; i++) {
      const c = filtered[i];
      if (c.tagLabel === '缓考') continue;
      const key = (c.name || '').trim();
      const prevIdx = bestIndexByName.get(key);
      if (prevIdx === undefined) {
        bestIndexByName.set(key, i);
        continue;
      }
      const prev = filtered[prevIdx];
      const better = c.gpa > prev.gpa ||
        (c.gpa === prev.gpa && c.score > prev.score) ||
        (c.gpa === prev.gpa && c.score === prev.score && c.schoolTerm.localeCompare(prev.schoolTerm) > 0);
      if (better) {
        bestIndexByName.set(key, i);
      }
    }

    const result: CalcCourse[] = [];
    for (let i = 0; i < filtered.length; i++) {
      const c = filtered[i];
      const key = (c.name || '').trim();
      const isSelected = c.tagLabel !== '缓考' && bestIndexByName.get(key) === i;
      result.push(this.cloneCourse(c, isSelected, 1));
    }

    if (this.sortMode === '学分') {
      result.sort((a: CalcCourse, b: CalcCourse) => b.credit - a.credit);
    } else {
      result.sort((a: CalcCourse, b: CalcCourse) => b.gpa - a.gpa);
    }
    this.courses = result;
  }

  private courseMetaText(course: CalcCourse): string {
    const parts: string[] = [];
    if (course.schoolTerm) parts.push(course.schoolTerm);
    if (course.tagLabel) parts.push(course.tagLabel);
    parts.push(`学分: ${course.credit}`);
    return parts.join(' · ');
  }

  build() { Column() { if (this.mode === 'select') { this.selectMode(); } else { this.resultMode(); } }.width('100%').height('100%').backgroundColor('#F5F5F5'); }

  @Builder
  private selectMode() {
    Stack({ alignContent: Alignment.Center }) {
    Column() {
      Row() {
        Text('←')
          .fontSize(24)
          .fontColor('#FFFFFF')
          .margin({ left: 16 })
          .onClick(() => router.back())
        Text('请勾选计算科目')
          .fontSize(20)
          .fontWeight(FontWeight.Bold)
          .fontColor('#FFFFFF')
          .layoutWeight(1)
          .margin({ left: 16 })
        Image($r('app.media.checklist'))
          .width(24)
          .height(24)
          .fillColor('#FFFFFF')
          .margin({ right: 16 })
          .onClick(() => this.toggleAll())
      }
      .width('100%')
      .height(56)
      .backgroundColor('#23C087')
      .alignItems(VerticalAlign.Center)

      if (this.courses.length === 0) {
        Column() {
          Text('暂无成绩数据').fontSize(18).fontColor('#666666')
          Text('请先在成绩查询页加载成绩后使用').fontSize(14).fontColor('#999999').margin({ top: 8 })
          Button('返回')
            .fontColor('#FFFFFF')
            .backgroundColor('#23C087')
            .width(120)
            .height(40)
            .margin({ top: 18 })
            .onClick(() => router.back())
        }
        .width('100%')
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
        .alignItems(HorizontalAlign.Center)
      } else {
        Row() {
          Text(`当前范围：${this.selectedTermOption}`)
            .fontSize(13)
            .fontColor('#666666')
            .layoutWeight(1)
          Text(`已选 ${this.selectedCourses().length} / ${this.courses.length}`)
            .fontSize(13)
            .fontColor('#23C087')
        }
        .width('100%')
        .padding({ left: 20, right: 20, top: 10, bottom: 10 })
        .backgroundColor('#F0FAF6')

        Scroll() {
          Column() {
            ForEach(this.courses, (course: CalcCourse) => {
              Row() {
                Text(course.selected ? '✓' : '')
                  .fontSize(15)
                  .fontColor('#FFFFFF')
                  .width(26)
                  .height(26)
                  .borderRadius(13)
                  .backgroundColor(course.selected ? '#23C087' : '#CCCCCC')
                  .textAlign(TextAlign.Center)
                  .margin({ right: 16 })
                  .onClick(() => this.toggleCourse(course.id))
                Column() {
                  Text(course.name).fontSize(16).fontColor('#333333')
                  Text(this.courseMetaText(course))
                    .fontSize(12)
                    .fontColor(course.tagLabel ? '#E67E22' : '#999999')
                    .margin({ top: 4 })
                }
                .layoutWeight(1)
                .alignItems(HorizontalAlign.Start)
                Text(`绩点: ${course.gpa}`).fontSize(14).fontColor('#666666')
              }
              .width('100%')
              .padding({ left: 20, right: 20, top: 16, bottom: 16 })
              .backgroundColor('#FFFFFF')
              .border({ width: { bottom: 0.5 }, color: '#F0F0F0' })
            }, (course: CalcCourse) => `${course.id}_${course.selected ? '1' : '0'}_${course.weight}`)
          }
          .width('100%')
        }
        .layoutWeight(1)
      }

      Row() {
        Column() {
          Image($r('app.media.sort')).width(24).height(24).fillColor('#999999')
          Text('排序').fontSize(12).fontColor('#999999').margin({ top: 4 })
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Center)
        .onClick(() => this.openSortMenu())

        Column() {
          Image($r('app.media.more_horiz')).width(24).height(24).fillColor('#999999')
          Text('选择学期').fontSize(12).fontColor('#999999').margin({ top: 4 })
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Center)
        .onClick(() => this.openYearPicker())

        Button('确定')
          .fontSize(15)
          .fontColor('#FFFFFF')
          .backgroundColor('#23C087')
          .layoutWeight(2)
          .height(48)
          .borderRadius(24)
          .margin({ right: 16 })
          .onClick(() => this.calculate())
      }
      .width('100%')
      .padding(16)
      .backgroundColor('#FFFFFF')

      }

      if (this.showSortMenu) {
        Column().width('100%').height('100%').backgroundColor('#000000').opacity(0.35).onClick(() => this.closeSortMenu())
        Column() {
          Text('排序方式').fontSize(19).fontWeight(FontWeight.Bold).fontColor('#333333').margin({ top: 20, bottom: 8 })
          Text('按学分排序').fontSize(17).fontColor(this.sortMode === '学分' ? '#23C087' : '#555555').width('100%').padding({ left: 24, top: 14, bottom: 14 }).onClick(() => this.chooseSort('学分'))
          Text('按绩点排序').fontSize(17).fontColor(this.sortMode === '绩点' ? '#23C087' : '#555555').width('100%').padding({ left: 24, top: 14, bottom: 14 }).onClick(() => this.chooseSort('绩点'))
        }.width(280).backgroundColor('#FFFFFF').borderRadius(14).scale({ x: this.sortMenuScale, y: this.sortMenuScale }).opacity(this.sortMenuOpacity)
      }

      if (this.showYearPicker) {
        Column().width('100%').height('100%').backgroundColor('#000000').opacity(0.35).onClick(() => { this.showYearPicker = false; })
        Column() {
          Text('选择学期 / 学年').fontSize(19).fontWeight(FontWeight.Bold).fontColor('#333333').margin({ top: 20, bottom: 12 })
          TextPicker({ range: this.termOptions, selected: this.pendingTermIndex })
            .width(260).height(150)
            .onChange((_value: string | string[], index: number | number[]) => {
              if (typeof index === 'number') { this.pendingTermIndex = index; }
            })
          Button('确定').fontColor('#FFFFFF').backgroundColor('#23C087').width(180).height(42).margin({ top: 12, bottom: 20 }).onClick(() => {
            const option = this.termOptions[this.pendingTermIndex] || '全部学期';
            this.applyTermFilter(option);
            this.showYearPicker = false;
          })
        }.width(300).backgroundColor('#FFFFFF').borderRadius(14)
      }
    }
    .width('100%')
    .height('100%')
  }

  @Builder
  private resultMode() {
    Column() {
      Column() {
        Row() {
          Text('←').fontSize(24).fontColor('#FFFFFF').margin({ left: 16 }).onClick(() => { this.mode = 'select'; });
          Blank();
          Text('重选科目').fontSize(16).fontColor('#FFFFFF').margin({ right: 16 }).onClick(() => { this.mode = 'select'; });
        }.width('100%').margin({ top: 16 });
        Text(this.selectedTermOption).fontSize(22).fontWeight(FontWeight.Bold).fontColor('#FFFFFF').margin({ top: 16 });
        Text(`${this.weightedGpa.toFixed(5)}`).fontSize(48).fontWeight(FontWeight.Bold).fontColor('#FFFFFF').margin({ top: 8, bottom: 24 });
      }.width('100%').backgroundColor('#7B68EE').borderRadius({ bottomLeft: 24, bottomRight: 24 });
      Scroll() {
        Column() {
          ForEach(this.selectedCourses(), (course: CalcCourse) => {
            Row() {
              Text(course.name.charAt(0)).fontSize(20).fontColor('#FFFFFF').width(48).height(48).borderRadius(24).backgroundColor('#9370DB').textAlign(TextAlign.Center).margin({ right: 12 });
              Column() {
                Text(course.name).fontSize(16).fontWeight(FontWeight.Medium).fontColor('#333333');
                Text(`${this.courseMetaText(course)}  绩点: ${course.gpa}`).fontSize(13).fontColor('#999999').margin({ top: 4 });
              }.layoutWeight(1).alignItems(HorizontalAlign.Start);
              Column() {
                Text(`${course.weight.toFixed(1)}`).fontSize(28).fontColor('#666666');
                Row() {
                  Text('+').width(26).height(28).backgroundColor('#E0E0E0').textAlign(TextAlign.Center).onClick(() => this.changeWeight(course.id, 0.1));
                  Text('-').width(26).height(28).backgroundColor('#E0E0E0').textAlign(TextAlign.Center).margin({ left: 4 }).onClick(() => this.changeWeight(course.id, -0.1));
                }.margin({ top: 4 });
              }.alignItems(HorizontalAlign.Center);
            }.width('100%').padding(16).backgroundColor('#FFFFFF').margin({ bottom: 1 });
          }, (course: CalcCourse) => `${course.id}_${course.weight}`)
        }.width('100%');
      }.layoutWeight(1);
    }.width('100%').height('100%').backgroundColor('#F5F5F5');
  }

  private openSortMenu(): void {
    this.showSortMenu = true;
    animateTo({ duration: 200, curve: Curve.EaseOut }, () => {
      this.sortMenuOpacity = 1;
      this.sortMenuScale = 1;
    });
  }

  private closeSortMenu(): void {
    animateTo({ duration: 200, curve: Curve.EaseIn }, () => {
      this.sortMenuOpacity = 0;
      this.sortMenuScale = 0.8;
    });
    setTimeout(() => { this.showSortMenu = false; }, 200);
  }

  private chooseSort(mode: string): void {
    this.sortMode = mode;
    const sorted: CalcCourse[] = this.courses.slice();
    if (mode === '学分') {
      sorted.sort((a: CalcCourse, b: CalcCourse) => b.credit - a.credit);
    } else {
      sorted.sort((a: CalcCourse, b: CalcCourse) => b.gpa - a.gpa);
    }
    this.courses = sorted;
    this.closeSortMenu();
  }

  private openYearPicker(): void {
    const idx = this.termOptions.indexOf(this.selectedTermOption);
    this.pendingTermIndex = idx >= 0 ? idx : 0;
    this.showYearPicker = true;
  }

  private selectedCourses(): CalcCourse[] { const result: CalcCourse[] = []; for (let i = 0; i < this.courses.length; i++) { if (this.courses[i].selected) result.push(this.courses[i]); } return result; }
  private toggleAll(): void {
    if (this.courses.length === 0) return;
    const allSelected = this.courses.every((course: CalcCourse) => course.selected);
    const newList: CalcCourse[] = [];
    for (let i = 0; i < this.courses.length; i++) {
      const course = this.courses[i];
      newList.push(this.cloneCourse(course, !allSelected, course.weight));
    }
    this.courses = newList;
  }

  private toggleCourse(id: string): void {
    const newList: CalcCourse[] = [];
    for (let i = 0; i < this.courses.length; i++) {
      const course = this.courses[i];
      newList.push(this.cloneCourse(course, course.id === id ? !course.selected : course.selected, course.weight));
    }
    this.courses = newList;
  }
  private calculate(): void { if (this.selectedCourses().length === 0) { promptAction.showToast({ message: '请至少选择一门课程', duration: 1500 }); return; } this.recalculate(); this.mode = 'result'; }
  private changeWeight(id: string, delta: number): void {
    const newList: CalcCourse[] = [];
    for (let i = 0; i < this.courses.length; i++) {
      const course = this.courses[i];
      const nextWeight = course.id === id ? Math.max(0.1, Number((course.weight + delta).toFixed(1))) : course.weight;
      newList.push(this.cloneCourse(course, course.selected, nextWeight));
    }
    this.courses = newList;
    this.recalculate(true);
  }
  /** 与安卓 ScholarshipPresenter 一致：权重只作用于分子，分母仍为原始总学分。 */
  private recalculate(animated: boolean = false): void {
    const selected = this.selectedCourses();
    let weighted = 0;
    let totalCredits = 0;
    for (let i = 0; i < selected.length; i++) {
      weighted += selected[i].gpa * selected[i].credit * selected[i].weight;
      totalCredits += selected[i].credit;
    }
    const target = totalCredits > 0 ? weighted / totalCredits : 0;
    if (animated) {
      animateTo({ duration: 350, curve: Curve.EaseOut }, () => { this.weightedGpa = target; });
    } else {
      this.weightedGpa = target;
    }
  }
}











