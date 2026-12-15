import { promptAction } from '@kit.ArkUI';
import { HotFeatureTopBar } from '../../components/HotFeatureTopBar';
import { AIApi, AIStatusData, AIUnavailableError } from '../../net/AIApi';

interface AiChatMessage {
  id: number;
  role: string;
  text: string;
  /** 服务不可用时的错误气泡：不显示「AI生成」，改为可重试。 */
  failed?: boolean;
  question?: string;
}

interface AiSuggestion {
  icon: Resource;
  text: string;
}

const AI_SUGGESTIONS: AiSuggestion[] = [
  { icon: $r('app.media.ai_ic_calendar'), text: '这周课表' },
  { icon: $r('app.media.ai_ic_exam'), text: '什么时间考试' },
  { icon: $r('app.media.ai_ic_classroom'), text: '今天有哪些空教室' },
  { icon: $r('app.media.ai_ic_notice'), text: '最近有什么公告' },
  { icon: $r('app.media.ai_ic_borrow'), text: '借阅证什么时候到期' },
  { icon: $r('app.media.ai_ic_school_calendar'), text: '校历在哪看' }
];

@Entry @Component
struct AIAssistantPage {
  @State private question: string = '';
  @State private messages: AiChatMessage[] = [];
  @State private loading: boolean = false;
  /** 探活结果：false 时在空态/顶部提示服务不可用，避免用户白问一次。 */
  @State private serviceAvailable: boolean = true;
  private nextMessageId: number = 0;
  private requestGeneration: number = 0;
  private listScroller: Scroller = new Scroller();

  aboutToAppear(): void {
    this.checkStatus();
  }

  aboutToDisappear(): void {
    this.requestGeneration++;
    this.loading = false;
  }

  private async checkStatus(): Promise<void> {
    const generation = this.requestGeneration;
    const status: AIStatusData = await AIApi.status();
    if (generation === this.requestGeneration) this.serviceAvailable = status.available !== false;
  }

  private scrollToBottom(): void {
    const generation = this.requestGeneration;
    setTimeout(() => {
      if (generation !== this.requestGeneration) return;
      try { this.listScroller.scrollToIndex(this.messages.length - 1, false); } catch { /* 列表尚未渲染 */ }
    }, 50);
  }

  @Builder
  private userBubble(text: string) {
    Row() {
      Blank()
      Text(text).fontSize(16).fontColor(Color.White).lineHeight(24)
        .padding({ left: 14, right: 14, top: 10, bottom: 10 })
        .backgroundColor('#1EC98D').borderRadius(14)
        .constraintSize({ maxWidth: '78%' })
    }.width('100%').margin({ bottom: 14 })
  }

  @Builder
  private aiBubble(text: string) {
    Column() {
      // AI 生成标识放在每条回答最前面，避免用户误当成人工回复。
      Row() {
        Text('【AI生成】')
          .fontSize(14).fontWeight(FontWeight.Bold).fontColor('#0E9F6E')
          .backgroundColor('#E7F8F2').borderRadius(8)
          .padding({ left: 10, right: 10, top: 5, bottom: 5 })
        Blank()
        Text('仅供参考').fontSize(12).fontColor('#AAAAAA')
      }.width('100%').margin({ bottom: 10 })

      Text(text).fontSize(16).fontColor('#444444').width('100%').lineHeight(25)
    }
    .width('100%').padding(16).backgroundColor(Color.White).borderRadius(16)
    .alignItems(HorizontalAlign.Start).margin({ bottom: 6 })
  }

  @Builder
  private errorBubble(text: string, messageId: number) {
    Column() {
      Row() {
        Text('未获取到回答')
          .fontSize(14).fontWeight(FontWeight.Bold).fontColor('#B25E00')
          .backgroundColor('#FFF4E5').borderRadius(8)
          .padding({ left: 10, right: 10, top: 5, bottom: 5 })
        Blank()
      }.width('100%').margin({ bottom: 10 })

      Text(text).fontSize(16).fontColor('#8A5300').width('100%').lineHeight(25)

      Row() {
        Text('重试')
          .fontSize(15).fontWeight(FontWeight.Medium).fontColor(Color.White)
          .backgroundColor('#1EC98D').borderRadius(10)
          .padding({ left: 18, right: 18, top: 8, bottom: 8 })
          .onClick(() => this.retryAnswer(messageId))
      }.width('100%').margin({ top: 12 }).justifyContent(FlexAlign.End)
    }
    .width('100%').padding(16).backgroundColor(Color.White).borderRadius(16)
    .alignItems(HorizontalAlign.Start).margin({ bottom: 6 })
  }

  build() {
    Column() {
      HotFeatureTopBar({ title: 'AI问答' })

      List({ scroller: this.listScroller }) {
        if (this.messages.length === 0) {
          ListItem() {
            Column() {
              Image($r('app.media.ai_mascot'))
                .width('78%').objectFit(ImageFit.Contain).margin({ top: 0 })
              Text('有什么校园问题想问？')
                .fontSize(24).fontWeight(FontWeight.Bold).fontColor('#222222').margin({ top: 10 })
              Text('以下内容由AI生成，可能存在错误，仅供参考。')
                .fontSize(13).fontColor('#888888').margin({ top: 10 }).textAlign(TextAlign.Center)

              if (!this.serviceAvailable) {
                Text('AI 服务当前不可用，回答可能失败，可稍后重试')
                  .fontSize(13).fontColor('#B25E00')
                  .backgroundColor('#FFF4E5').borderRadius(10)
                  .padding({ left: 12, right: 12, top: 8, bottom: 8 }).margin({ top: 12 })
                  .textAlign(TextAlign.Center)
              }

              Row() {
                Text('✦').fontSize(22).fontColor('#1EC98D').margin({ right: 10, top: 1 })
                Text('我可以帮你回答课表、考试、空教室、图书馆、校历、校园公告等问题。')
                  .fontSize(15).fontColor('#3D5A50').lineHeight(22).layoutWeight(1)
              }.width('100%').padding(14).backgroundColor('#EAF8F2').borderRadius(16).margin({ top: 16 })
              .alignItems(VerticalAlign.Top)

              Row() {
                Column().width(4).height(18).backgroundColor('#1EC98D').borderRadius(2).margin({ right: 8 })
                Text('试试这些问题：').fontSize(17).fontWeight(FontWeight.Bold).fontColor('#333333')
              }.width('100%').margin({ top: 16, bottom: 10 })

              Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.SpaceBetween }) {
                ForEach(AI_SUGGESTIONS, (item: AiSuggestion) => {
                  Row() {
                    Image(item.icon).width(20).height(20).objectFit(ImageFit.Contain).margin({ right: 8 })
                    Text(item.text).fontSize(14).fontColor('#333333').maxLines(2).lineHeight(19)
                      .textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
                  }
                  .width('48%').height(52).padding({ left: 10, right: 8 })
                  .backgroundColor('#F1FAF5').borderRadius(12).margin({ bottom: 10 })
                  .onClick(() => { this.question = item.text; this.ask(); })
                }, (item: AiSuggestion) => item.text)
              }.width('100%')
            }.width('100%').padding({ left: 16, right: 16, top: 8, bottom: 24 })
            .alignItems(HorizontalAlign.Center)
          }
        }
        ForEach(this.messages, (message: AiChatMessage) => {
          ListItem() {
            if (message.role === 'user') {
              this.userBubble(message.text)
            } else if (message.failed) {
              this.errorBubble(message.text, message.id)
            } else {
              this.aiBubble(message.text)
            }
          }
        }, (message: AiChatMessage) => `${message.id}-${message.failed === true}-${message.text}`)

        if (this.loading) {
          ListItem() {
            Row() {
              LoadingProgress().width(26).height(26).color('#1EC98D')
              Text('AI 正在生成…').fontSize(14).fontColor('#999999').margin({ left: 8 })
            }.width('100%').padding({ left: 10, top: 6, bottom: 10 })
          }
        }
      }
      .width('100%').layoutWeight(1).padding(16).scrollBar(BarState.Off)
      .backgroundColor('#F5F6F8')

      Row() {
        TextInput({ placeholder: '输入你的问题', text: this.question }).layoutWeight(1).height(48)
          .backgroundColor('#F2F3F5').borderRadius(12)
          .onChange((value: string) => { this.question = value; })
          .onSubmit(() => this.ask());
        Button(this.loading ? '回答中' : '发送')
          .enabled(!this.loading && this.question.trim().length > 0)
          .height(44).margin({ left: 10 }).backgroundColor('#1EC98D')
          .onClick(() => this.ask());
      }.width('100%').padding(12).backgroundColor(Color.White);
    }.width('100%').height('100%').backgroundColor('#F5F6F8');
  }

  private async ask(): Promise<void> {
    const question = this.question.trim();
    if (!question || this.loading) return;
    const message: AiChatMessage = { id: ++this.nextMessageId, role: 'user', text: question };
    this.messages = this.messages.concat([message]);
    this.question = '';
    await this.requestAnswer(question, ++this.nextMessageId, false);
  }

  private async retryAnswer(id: number): Promise<void> {
    if (this.loading) return;
    const message = this.messages.find((item: AiChatMessage) => item.id === id && item.failed === true);
    const question = message?.question;
    if (question) await this.requestAnswer(question, id, true);
  }

  private async requestAnswer(question: string, id: number, replace: boolean): Promise<void> {
    const generation = ++this.requestGeneration;
    this.loading = true;
    try {
      if (!replace) this.scrollToBottom();
      let result: AiChatMessage;
      try {
        const answer = await AIApi.chat(question);
        if (generation !== this.requestGeneration) return;
        result = { id, role: 'ai', text: answer };
        this.serviceAvailable = true;
      } catch (error) {
        if (generation !== this.requestGeneration) return;
        const message = error instanceof AIUnavailableError
          ? error.message : '网络异常，未能连接 AI 服务';
        result = { id, role: 'ai', text: message, failed: true, question };
        this.serviceAvailable = false;
      }
      this.messages = replace
        ? this.messages.map((item: AiChatMessage) => item.id === id ? result : item)
        : this.messages.concat([result]);
      if (result.failed) promptAction.showToast({ message: result.text, duration: 2000 });
    } finally {
      if (generation === this.requestGeneration) {
        this.loading = false;
        if (!replace) this.scrollToBottom();
      }
    }
  }
}
