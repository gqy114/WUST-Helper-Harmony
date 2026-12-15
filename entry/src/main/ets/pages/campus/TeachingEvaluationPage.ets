import { router, promptAction } from '@kit.ArkUI';
import { common } from '@kit.AbilityKit';
import { CampusHomeApi, EvaluationBatch, EvaluationCourse, EvaluationForm, EvaluationQuestion, EvaluationOption }
  from '../../net/CampusHomeApi';
import { isEvaluationBatchOpen, pendingEvaluationCount } from '../../model/TeachingEvaluation';
import { TeachingEvaluationReminder } from '../../service/TeachingEvaluationReminder';

const ACCENT: string = '#107D5D';
const TOOLBAR: string = '#1BBF86';
const MUTED: Resource = $r('sys.color.ohos_id_color_text_secondary');
const CARD: Resource = $r('sys.color.ohos_id_color_background');

@Entry
@Component
struct TeachingEvaluationPage {
  @State private batches: EvaluationBatch[] = [];
  @State private courses: EvaluationCourse[] = [];
  @State private batch?: EvaluationBatch = undefined;
  @State private course?: EvaluationCourse = undefined;
  @State private form?: EvaluationForm = undefined;
  @State private answers: Record<string, string> = {};
  @State private comment: string = '';
  @State private busy: boolean = false;
  @State private message: string = '';
  @State private submitUncertain: boolean = false;

  aboutToAppear(): void { this.loadBatches(); }

  onBackPress(): boolean {
    if (!this.busy && !this.batch) return false;
    this.back();
    return true;
  }

  private async loadBatches(): Promise<void> {
    if (this.busy) return;
    this.busy = true;
    this.message = '';
    try { this.batches = await CampusHomeApi.evaluation<EvaluationBatch[]>('batches'); }
    catch (e) { this.message = (e as Error).message || '评价批次加载失败'; }
    finally { this.busy = false; }
  }

  private async openBatch(batch: EvaluationBatch): Promise<void> {
    if (this.busy) return;
    this.busy = true;
    this.message = '';
    this.batch = batch;
    this.course = undefined;
    this.form = undefined;
    this.courses = [];
    this.submitUncertain = false;
    try {
      this.courses = await CampusHomeApi.evaluation<EvaluationCourse[]>('courses', { batchQuery: batch.query });
    } catch (e) { this.message = (e as Error).message || '课程加载失败'; }
    finally { this.busy = false; }
  }

  private async openForm(course: EvaluationCourse): Promise<void> {
    const batch = this.batch;
    if (this.busy || !batch) return;
    this.busy = true;
    this.message = '';
    this.course = course;
    this.form = undefined;
    try {
      const form = await CampusHomeApi.evaluation<EvaluationForm>('form', { batchQuery: batch.query, courseQuery: course.query });
      const selections: Record<string, string> = {};
      form.questions.forEach((question: EvaluationQuestion) => {
        const selected = question.options.find((option: EvaluationOption) => option.selected === true);
        if (selected) selections[question.id] = selected.id;
      });
      this.answers = selections;
      this.comment = form.comment ?? '';
      this.form = form;
    } catch (e) { this.message = (e as Error).message || '评价表加载失败'; }
    finally { this.busy = false; }
  }

  private back(): void {
    if (this.busy) return;
    this.message = '';
    if (this.course) {
      if (this.submitUncertain && this.batch) { this.openBatch(this.batch); return; }
      this.course = undefined;
      this.form = undefined;
    } else if (this.batch) {
      this.batch = undefined;
      this.courses = [];
    } else router.back();
  }

  private reload(): void {
    if (this.submitUncertain && this.batch) this.openBatch(this.batch);
    else if (this.course) this.openForm(this.course);
    else if (this.batch) this.openBatch(this.batch);
    else this.loadBatches();
  }

  private completed(course: EvaluationCourse): boolean { return course.submitted === true; }

  private choose(question: EvaluationQuestion, option: EvaluationOption): void {
    const updated: Record<string, string> = {};
    Object.keys(this.answers).forEach((id: string) => { updated[id] = this.answers[id]; });
    updated[question.id] = option.id;
    this.answers = updated;
  }

  private async confirm(): Promise<void> {
    const form = this.form;
    const batch = this.batch;
    const course = this.course;
    if (!form || !batch || !course || !isEvaluationBatchOpen(batch) || this.busy || this.submitUncertain ||
      this.completed(course)) return;
    if (!form.questions.length || form.questions.some((q: EvaluationQuestion) => !this.answers[q.id])) {
      this.message = '请完成所有评价项';
      return;
    }
    if (form.commentRequired && !this.comment.trim()) {
      this.message = '请填写评价建议';
      return;
    }
    const counts: number[] = [];
    for (const question of form.questions) {
      const index = question.options.findIndex((option: EvaluationOption) => option.id === this.answers[question.id]);
      if (index < 0) {
        this.message = '请完成所有评价项';
        return;
      }
      counts[index] = (counts[index] ?? 0) + 1;
      if ((form.sameOptionForbidden && form.questions.length > 1 && counts[index] === form.questions.length) ||
        ((form.maxSameOptionCount ?? 0) > 0 && counts[index] > form.maxSameOptionCount!)) {
        this.message = '所选档位超过学校规定的重复选择数量，请调整后提交';
        return;
      }
    }
    this.busy = true;
    let submitted = false;
    try {
      const choice = await promptAction.showDialog({ title: '提交教学评价', message: '确定提交这门课程的评价吗？',
        buttons: [{ text: '取消', color: '#666666' }, { text: '提交', color: ACCENT }] });
      if (choice.index !== 1) return;
      submitted = true;
      const result = await CampusHomeApi.evaluation<EvaluationCourse>('submit', {
        batchQuery: batch.query, courseQuery: course.query, answers: this.answers, comment: this.comment.trim()
      });
      this.courses = this.courses.map((item: EvaluationCourse) => {
        if (item.query !== course.query) return item;
        const updated: EvaluationCourse = {
          query: result.query || item.query, name: item.name, teacher: item.teacher,
          category: item.category, score: result.score || item.score, evaluated: true, submitted: true
        };
        return updated;
      });
      this.course = undefined;
      this.form = undefined;
      this.message = '已提交评价';
      TeachingEvaluationReminder.check(this.getUIContext().getHostContext() as common.UIAbilityContext, true);
    } catch (e) {
      if (submitted) {
        this.submitUncertain = true;
        this.message = ((e as Error).message || '提交失败') + '。请先刷新课程列表确认提交结果。';
      }
    } finally { this.busy = false; }
  }

  @Builder
  private evaluationHeader() {
    Row() {
      Row() {
        Image($r('app.media.ic_arrow_left')).width(24).height(24).fillColor(Color.White)
      }.width(44).height(48).justifyContent(FlexAlign.Center).accessibilityText('返回')
        .onClick(() => this.back())
      Text('学生评价').fontSize(20).fontWeight(FontWeight.Bold).fontColor(Color.White).layoutWeight(1)
      Row() {
        Image($r('app.media.refresh')).width(24).height(24).fillColor(Color.White)
      }.width(44).height(48).justifyContent(FlexAlign.Center).accessibilityText('刷新')
        .enabled(!this.busy).onClick(() => this.reload())
    }.height(56).width('100%').padding({ left: 8, right: 8 }).backgroundColor(TOOLBAR)
  }

  @Builder
  private section(title: string, detail: string = '') {
    Row({ space: 9 }) {
      Column().width(4).height(16).borderRadius(2).backgroundColor('#48A451')
      Text(title).fontSize(16).fontWeight(FontWeight.Bold).layoutWeight(1)
      if (detail) Text(detail).fontSize(13).fontColor(MUTED)
    }.width('100%')
  }

  @Builder
  private batchCard(batch: EvaluationBatch) {
    Row({ space: 8 }) {
      Column({ space: 8 }) {
        Text(batch.name || batch.term).fontSize(17).fontWeight(FontWeight.Bold).width('100%')
        if (batch.start || batch.end) {
          Text(`评价时间  ${batch.start?.slice(0, 10) || '—'} 至 ${batch.end?.slice(0, 10) || '—'}`)
            .fontSize(13).fontColor(MUTED).width('100%')
        }
      }.layoutWeight(1).alignItems(HorizontalAlign.Start)
      Text(isEvaluationBatchOpen(batch) ? '进行中' : '非开放期')
        .fontSize(12).fontWeight(FontWeight.Medium)
        .fontColor(isEvaluationBatchOpen(batch) ? ACCENT : '#925308')
        .backgroundColor(isEvaluationBatchOpen(batch) ? '#E5F4EE' : '#FFF1DA')
        .borderRadius(9).padding({ left: 8, right: 8, top: 4, bottom: 4 })
      Text('›').fontSize(22).fontColor(MUTED)
    }.width('100%').padding(16).backgroundColor(CARD).borderRadius(10)
      .enabled(!this.busy).onClick(() => this.openBatch(batch))
  }

  @Builder
  private stat(value: number, label: string) {
    Column({ space: 6 }) {
      Text(String(value)).fontSize(21).fontWeight(FontWeight.Bold).fontColor(ACCENT)
      Text(label).fontSize(13).fontColor(MUTED)
    }.layoutWeight(1)
  }

  @Builder
  private courseCard(course: EvaluationCourse, open: boolean) {
    Column({ space: 8 }) {
      Row({ space: 8 }) {
        Text(course.name).fontSize(17).fontWeight(FontWeight.Bold).layoutWeight(1)
        Text(this.completed(course) ? '已提交' : (course.evaluated ? '已填写未提交' : (open ? '待评价' : '未提交')))
          .fontSize(12).fontWeight(FontWeight.Medium)
          .fontColor(this.completed(course) ? ACCENT : '#925308')
          .backgroundColor(this.completed(course) ? '#E5F4EE' : '#FFF1DA')
          .borderRadius(9).padding({ left: 8, right: 8, top: 4, bottom: 4 })
      }.width('100%')
      Text([course.teacher, course.category].filter((value?: string) => !!value).join('  '))
        .fontSize(13).fontColor(MUTED).width('100%')
      Row() {
        Text(this.completed(course) && course.score ? '得分  ' + course.score : '')
          .fontSize(13).fontWeight(FontWeight.Medium).fontColor(ACCENT).layoutWeight(1)
        if (course.query && (this.completed(course) || open)) {
          Text(this.completed(course) ? '查看  ›' : '去评价  ›').fontSize(13).fontColor(ACCENT)
        }
      }.width('100%')
    }.width('100%').padding(16).backgroundColor(CARD).borderRadius(10)
      .enabled(!this.busy && !!course.query && (this.completed(course) || open))
      .onClick(() => this.openForm(course))
  }

  build() {
    Column() {
      this.evaluationHeader()
      Scroll() {
        Column({ space: 14 }) {
          if (this.busy) LoadingProgress().width(34).height(34)
          if (this.message) Text(this.message).fontSize(14).width('100%')
          if (this.course) {
            Text(this.course.name + ' · ' + this.course.teacher).fontSize(18).fontWeight(FontWeight.Bold)
            if (this.form) {
              if (this.form.sameOptionForbidden) Text('各项评价不能全部选择相同档位').fontSize(13)
              if ((this.form.maxSameOptionCount ?? 0) > 0) {
                Text(`相同档位最多可选 ${this.form.maxSameOptionCount} 项`).fontSize(13)
              }
              ForEach(this.form.questions, (question: EvaluationQuestion) => {
                Column({ space: 8 }) {
                  Text(question.title).width('100%').fontWeight(FontWeight.Bold)
                  ForEach(question.options, (option: EvaluationOption) => {
                    Button((this.answers[question.id] === option.id ? '已选 · ' : '') + option.label)
                      .backgroundColor(this.answers[question.id] === option.id ? ACCENT : '#757575')
                      .width('100%').enabled(!this.busy && !this.submitUncertain && !this.completed(this.course!))
                      .onClick(() => this.choose(question, option))
                  }, (option: EvaluationOption) => option.id)
                }.width('100%').padding(12).borderRadius(12).backgroundColor($r('sys.color.ohos_id_color_background'))
              }, (question: EvaluationQuestion) => question.id)
              TextArea({ placeholder: this.form.commentRequired ? '评价建议（必填）' : '评价建议（选填）', text: this.comment })
                .enabled(!this.busy && !this.submitUncertain && !this.completed(this.course)).height(100)
                .onChange((text: string) => { this.comment = text; })
              if (this.batch && isEvaluationBatchOpen(this.batch) && !this.completed(this.course)) {
                Button('提交评价').backgroundColor(ACCENT).enabled(!this.busy && !this.submitUncertain)
                  .onClick(() => { this.confirm(); })
              }
            }
          } else if (this.batch) {
            this.section('课程评价')
            Text(this.batch.name || this.batch.term).fontSize(14).fontColor(MUTED).width('100%').padding({ left: 13 })
            Row() {
              this.stat(this.courses.length, '课程总数')
              this.stat(pendingEvaluationCount(this.courses), '待评价')
              this.stat(this.courses.length - pendingEvaluationCount(this.courses), '已提交')
            }.width('100%').padding({ top: 14, bottom: 14 }).backgroundColor(CARD).borderRadius(10)
            this.section('课程列表', `共 ${this.courses.length} 门`)
            if (!this.busy && !this.message && !this.courses.length) Text('该批次没有可显示的课程')
            ForEach(this.courses, (course: EvaluationCourse) => {
              this.courseCard(course, isEvaluationBatchOpen(this.batch!))
            }, (course: EvaluationCourse, index: number) =>
              index + ':' + course.query + ':' + this.completed(course) + ':' + (course.score || ''))
          } else {
            this.section('评价批次')
            Text(`共 ${this.batches.length} 个批次`).fontSize(13).fontColor(MUTED).width('100%').padding({ left: 13 })
            if (!this.busy && !this.message && !this.batches.length) Text('暂无教学评价批次')
            ForEach(this.batches, (batch: EvaluationBatch) => {
              this.batchCard(batch)
            }, (batch: EvaluationBatch) => batch.query)
          }
        }.width('100%').padding(14).alignItems(HorizontalAlign.Start)
      }.layoutWeight(1).width('100%').align(Alignment.TopStart)
    }.width('100%').height('100%').backgroundColor($r('sys.color.ohos_id_color_sub_background'))
  }
}
