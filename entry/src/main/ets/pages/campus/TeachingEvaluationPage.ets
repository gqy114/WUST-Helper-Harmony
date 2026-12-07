import { router, promptAction } from '@kit.ArkUI';
import { CampusHomeApi, EvaluationBatch, EvaluationCourse, EvaluationForm, EvaluationQuestion, EvaluationOption }
  from '../../net/CampusHomeApi';
import { CampusToolHeader } from '../../components/CampusToolHeader';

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

  private completed(course: EvaluationCourse): boolean { return !!course.submitted || !!course.evaluated; }

  private batchOpen(batch: EvaluationBatch): boolean {
    const today = new Date(Date.now() + 8 * 3600000).toISOString().slice(0, 10);
    const start = batch.start?.slice(0, 10) ?? '';
    const end = batch.end?.slice(0, 10) ?? '';
    const date = /^\d{4}-\d{2}-\d{2}$/;
    return (!date.test(start) || today >= start) && (!date.test(end) || today <= end);
  }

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
    if (!form || !batch || !course || !this.batchOpen(batch) || this.busy || this.submitUncertain ||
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
        buttons: [{ text: '取消', color: '#666666' }, { text: '提交', color: '#417896' }] });
      if (choice.index !== 1) return;
      submitted = true;
      await CampusHomeApi.evaluation<EvaluationCourse>('submit', {
        batchQuery: batch.query, courseQuery: course.query, answers: this.answers, comment: this.comment.trim()
      });
      this.courses = this.courses.map((item: EvaluationCourse) => {
        if (item.query !== course.query) return item;
        const updated: EvaluationCourse = {
          query: item.query, name: item.name, teacher: item.teacher, evaluated: item.evaluated, submitted: true
        };
        return updated;
      });
      this.course = undefined;
      this.form = undefined;
      this.message = '已提交评价';
    } catch (e) {
      if (submitted) {
        this.submitUncertain = true;
        this.message = ((e as Error).message || '提交失败') + '。请先刷新课程列表确认提交结果。';
      }
    } finally { this.busy = false; }
  }

  build() {
    Column() {
      CampusToolHeader({ title: '学生评价', accent: '#417896', back: () => this.back(), refresh: () => { this.reload(); } })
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
                      .backgroundColor(this.answers[question.id] === option.id ? '#417896' : '#757575')
                      .width('100%').enabled(!this.busy && !this.submitUncertain && !this.completed(this.course!))
                      .onClick(() => this.choose(question, option))
                  }, (option: EvaluationOption) => option.id)
                }.width('100%').padding(12).borderRadius(12).backgroundColor($r('sys.color.ohos_id_color_background'))
              }, (question: EvaluationQuestion) => question.id)
              TextArea({ placeholder: this.form.commentRequired ? '评价建议（必填）' : '评价建议（选填）', text: this.comment })
                .enabled(!this.busy && !this.submitUncertain && !this.completed(this.course)).height(100)
                .onChange((text: string) => { this.comment = text; })
              if (this.batch && this.batchOpen(this.batch) && !this.completed(this.course)) {
                Button('提交评价').backgroundColor('#417896').enabled(!this.busy && !this.submitUncertain)
                  .onClick(() => { this.confirm(); })
              }
            }
          } else if (this.batch) {
            Text(this.batch.name || this.batch.term).fontSize(18).fontWeight(FontWeight.Bold)
            if (!this.busy && !this.message && !this.courses.length) Text('该批次没有可显示的课程')
            ForEach(this.courses, (course: EvaluationCourse) => {
              Button(course.name + ' · ' + course.teacher + ' · ' + (this.completed(course) ? '已评' : '待评'))
                .width('100%').backgroundColor('#417896').enabled(!this.busy)
                .onClick(() => { this.openForm(course); })
            }, (course: EvaluationCourse) => course.query + ':' + this.completed(course))
          } else {
            if (!this.busy && !this.message && !this.batches.length) Text('暂无教学评价批次')
            ForEach(this.batches, (batch: EvaluationBatch) => {
              Button((batch.name || batch.term) + ' · ' + (this.batchOpen(batch) ? '进行中' : '非开放期'))
                .width('100%').backgroundColor('#417896').enabled(!this.busy).onClick(() => { this.openBatch(batch); })
            }, (batch: EvaluationBatch) => batch.query)
          }
        }.width('100%').padding(16)
      }.layoutWeight(1).width('100%')
    }.width('100%').height('100%').backgroundColor($r('sys.color.ohos_id_color_sub_background'))
  }
}
