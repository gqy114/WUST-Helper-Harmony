import { HotFeatureTopBar } from '../../components/HotFeatureTopBar';
import { AIApi, AIChatTurn, AIStatusData, AIUnavailableError } from '../../net/AIApi';
import { AIHistorySession, AIHistoryMessage, historyTitle } from '../../utils/AIHistoryModel';
import { AIHistoryStore } from '../../store/AIHistoryStore';
import { AppStorage } from '../../store/AppStorage';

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
  @State private historyVisible: boolean = false;
  @State private historySessions: AIHistorySession[] = [];
  private currentHistoryId: string = '';
  private currentHistoryCreatedAt: number = 0;
  private currentHistoryOwner: string = '';
  private historyStore: AIHistoryStore = AIHistoryStore.getInstance();
  private nextMessageId: number = 0;
  private requestGeneration: number = 0;
  private listScroller: Scroller = new Scroller();

  aboutToAppear(): void {
    this.checkStatus();
    this.loadHistory();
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

  private async loadHistory(): Promise<void> {
    const generation = this.requestGeneration;
    const storage = AppStorage.getInstance();
    const epoch = storage.getSessionEpoch();
    const owner = this.historyStore && typeof this.historyStore.ownerId === 'function'
      ? await this.historyStore.ownerId() : '';
    if (!storage.isSessionCurrent(epoch) || generation !== this.requestGeneration) return;
    const sessions = await this.historyStore.list();
    if (!storage.isSessionCurrent(epoch) || generation !== this.requestGeneration ||
      (await this.historyStore.ownerId()) !== owner) return;
    this.currentHistoryOwner = owner;
    this.historySessions = sessions;
  }

  private newConversation(): void {
    // 放弃在途回答：递增代次后旧结果既不会追加到新对话，也不会写回历史。
    this.requestGeneration++;
    this.loading = false;
    this.messages = [];
    this.question = '';
    this.currentHistoryId = '';
    this.currentHistoryCreatedAt = 0;
    this.currentHistoryOwner = '';
    this.historyVisible = false;
  }

  private openHistory(): void {
    this.historyVisible = true;
    this.loadHistory();
  }

  private async restoreHistory(session: AIHistorySession): Promise<void> {
    // 切换历史会话同样要放弃在途回答，否则旧回答会写到当前会话里。
    const storage = AppStorage.getInstance();
    const epoch = storage.getSessionEpoch();
    const owner = this.currentHistoryOwner || await this.historyStore.ownerId();
    if (!owner || !storage.isSessionCurrent(epoch) || (await this.historyStore.ownerId()) !== owner) return;
    this.requestGeneration++;
    this.loading = false;
    this.currentHistoryId = session.id;
    this.currentHistoryCreatedAt = session.createdAt;
    this.nextMessageId = 0;
    const restored: AiChatMessage[] = [];
    for (let i = 0; i < session.messages.length; i++) {
      const item = session.messages[i];
      const restoredItem: AiChatMessage = {
        id: ++this.nextMessageId,
        role: item.role,
        text: item.text,
        failed: item.failed === true,
        question: item.failed === true ? this.lastQuestionBefore(session.messages, item) : undefined
      };
      restored.push(restoredItem);
    }
    this.messages = restored;
    this.historyVisible = false;
    // 恢复后固定归属账号，后续请求会继续携带这个账号和会话代次。
    this.currentHistoryOwner = owner;
    this.scrollToBottom();
  }

  private lastQuestionBefore(items: AIHistoryMessage[], target: AIHistoryMessage): string {
    const index = items.indexOf(target);
    for (let i = index - 1; i >= 0; i--) {
      if (items[i].role === 'user') return items[i].text;
    }
    return '';
  }

  private apiHistory(items: AiChatMessage[] = this.messages): AIChatTurn[] {
    const result: AIChatTurn[] = [];
    for (let i = 0; i < items.length; i++) {
      const item = items[i];
      if (item.failed || item.text.trim().length === 0) continue;
      const turn: AIChatTurn = {
        role: item.role === 'user' ? 'user' : 'assistant',
        content: item.text
      };
      result.push(turn);
    }
    return result;
  }

  private async persistHistory(owner: string, generation: number, epoch: number): Promise<void> {
    const storage = AppStorage.getInstance();
    if (generation !== this.requestGeneration || !storage.isSessionCurrent(epoch)) return;
    if (!this.currentHistoryId || this.messages.length === 0) return;
    if (!this.historyStore || typeof this.historyStore.upsertForOwner !== 'function') return;
    // 没有归属账号就不写：绝不能退回按“当前账号”upsert 的旧路径，否则迟到结果会串号。
    if (!owner) return;
    const historyMessages: AIHistoryMessage[] = [];
    for (let i = 0; i < this.messages.length; i++) {
      const item = this.messages[i];
      const historyMessage: AIHistoryMessage = {
        role: item.role === 'user' ? 'user' : 'ai',
        text: item.text,
        failed: item.failed === true
      };
      historyMessages.push(historyMessage);
    }
    const session: AIHistorySession = {
      id: this.currentHistoryId,
      title: historyTitle(historyMessages),
      createdAt: this.currentHistoryCreatedAt || Date.now(),
      updatedAt: Date.now(),
      messages: historyMessages
    };
    if (generation !== this.requestGeneration || !storage.isSessionCurrent(epoch)) return;
    if (!await this.historyStore.upsertForOwner(owner, session)) return;
    if (generation !== this.requestGeneration || !storage.isSessionCurrent(epoch)) return;
    const sessions = await this.historyStore.list();
    if (generation !== this.requestGeneration || !storage.isSessionCurrent(epoch) ||
      (await this.historyStore.ownerId()) !== owner) return;
    this.historySessions = sessions;
  }

  private async clearHistory(): Promise<void> {
    const storage = AppStorage.getInstance();
    const epoch = storage.getSessionEpoch();
    const owner = this.currentHistoryOwner || await this.historyStore.ownerId();
    const answer = await this.getUIContext().getPromptAction().showDialog({ title: '清空 AI 历史？', message: '删除后无法恢复。',
      buttons: [{ text: '取消', color: '#666666' }, { text: '清空', color: '#D64545' }] });
    if (answer.index !== 1) return;
    if (!owner || !storage.isSessionCurrent(epoch) || (await this.historyStore.ownerId()) !== owner) return;
    // Clearing history is a user-level session boundary. Invalidate any
    // answer currently waiting on the network before deleting storage, so a
    // late response cannot repopulate the just-cleared conversation.
    this.requestGeneration++;
    this.loading = false;
    if (!await this.historyStore.removeAllForOwner(owner, epoch)) return;
    this.historySessions = [];
    this.getUIContext().getPromptAction().showToast({ message: 'AI 历史已清空', duration: 1500 });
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

  @Builder
  private historyPanel() {
    Column() {
      Row() {
        Text('历史对话').fontSize(20).fontWeight(FontWeight.Bold).fontColor('#333333').layoutWeight(1)
        Text('清空').fontSize(14).fontColor('#D64545').onClick(() => this.clearHistory())
      }.width('100%').margin({ bottom: 12 })
      if (this.historySessions.length === 0) {
        Column() {
          Text('还没有保存的对话').fontSize(16).fontColor('#888888')
          Text('完成一次 AI 问答后，会自动保存在这里').fontSize(13).fontColor('#AAAAAA').margin({ top: 8 })
        }.width('100%').padding({ top: 80 }).alignItems(HorizontalAlign.Center)
      } else {
        List() {
          ForEach(this.historySessions, (session: AIHistorySession) => {
            ListItem() {
              Row() {
                Column() {
                  Text(session.title).fontSize(16).fontColor('#333333').maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
                  Text(`${new Date(session.updatedAt).toLocaleString()} · ${session.messages.length} 条消息`)
                    .fontSize(12).fontColor('#999999').margin({ top: 6 })
                }.layoutWeight(1).alignItems(HorizontalAlign.Start)
                Text('›').fontSize(24).fontColor('#BBBBBB')
              }.width('100%').padding(14).backgroundColor(Color.White).borderRadius(12)
                .onClick(() => this.restoreHistory(session))
            }.margin({ bottom: 10 })
          }, (session: AIHistorySession) => session.id)
        }.width('100%').layoutWeight(1).scrollBar(BarState.Off)
      }
      Button('新建对话').width('100%').height(44).fontColor('#1EC98D').backgroundColor(Color.White)
        .border({ width: 1, color: '#1EC98D' }).borderRadius(10).margin({ top: 12 }).onClick(() => this.newConversation())
    }.width('100%').layoutWeight(1).padding(16).backgroundColor('#F5F6F8')
  }

  build() {
    Column() {
      HotFeatureTopBar({ title: 'AI问答' })

      Row() {
        Text(this.historyVisible ? '返回对话' : '历史对话').fontSize(14).fontColor('#1EC98D')
          .onClick(() => { this.historyVisible ? this.historyVisible = false : this.openHistory(); })
        Blank().layoutWeight(1)
        if (!this.historyVisible && this.messages.length > 0) {
          Text('新对话').fontSize(14).fontColor('#1EC98D').onClick(() => this.newConversation())
        }
      }.width('100%').height(42).padding({ left: 16, right: 16 }).backgroundColor(Color.White)

      if (this.historyVisible) {
        this.historyPanel()
      } else {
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
      }
    }.width('100%').height('100%').backgroundColor('#F5F6F8');
  }

  private async ask(): Promise<void> {
    const question = this.question.trim();
    if (!question || this.loading) return;
    const startGeneration = this.requestGeneration;
    const sessionEpoch = AppStorage.getInstance().getSessionEpoch();
    // 入口立即占用 loading：ownerId/历史读取都是异步的，否则快速连点会并发发问。
    this.loading = true;
    try {
      // 保持请求方法可独立测试，也兼容旧页面实例没有历史字段的情况。
      const history = typeof this.apiHistory === 'function' ? this.apiHistory() : [];
      const owner = this.historyStore && typeof this.historyStore.ownerId === 'function'
        ? await this.historyStore.ownerId() : this.currentHistoryOwner;
      if (startGeneration !== this.requestGeneration || !AppStorage.getInstance().isSessionCurrent(sessionEpoch)) {
        // A session switch invalidates this request. If the page generation
        // is still current, also release the loading state so the old account
        // cannot leave the send button permanently disabled.
        if (startGeneration === this.requestGeneration) this.loading = false;
        return;
      }
      this.currentHistoryOwner = owner;
      if (!this.currentHistoryId) {
        this.currentHistoryId = `${Date.now()}-${Math.floor(Math.random() * 100000)}`;
        this.currentHistoryCreatedAt = Date.now();
      }
      const message: AiChatMessage = { id: ++this.nextMessageId, role: 'user', text: question };
      this.messages = this.messages.concat([message]);
      this.question = '';
      await this.requestAnswer(question, ++this.nextMessageId, false, history, owner, sessionEpoch);
    } catch {
      if (startGeneration === this.requestGeneration) this.loading = false;
    }
  }

  private async retryAnswer(id: number): Promise<void> {
    if (this.loading) return;
    const message = this.messages.find((item: AiChatMessage) => item.id === id && item.failed === true);
    const question = message?.question;
    if (!question) return;
    const startGeneration = this.requestGeneration;
    const sessionEpoch = AppStorage.getInstance().getSessionEpoch();
    this.loading = true;
    try {
      const owner = this.historyStore && typeof this.historyStore.ownerId === 'function'
        ? await this.historyStore.ownerId() : this.currentHistoryOwner;
      if (startGeneration !== this.requestGeneration || !AppStorage.getInstance().isSessionCurrent(sessionEpoch)) {
        if (startGeneration === this.requestGeneration) this.loading = false;
        return;
      }
      this.currentHistoryOwner = owner;
      const index = this.messages.findIndex((item: AiChatMessage) => item.id === id);
      const previous: AiChatMessage[] = index >= 0 ? this.messages.slice(0, index) : this.messages;
      // 失败气泡前面就是被重发的那条用户问题：从 history 里去掉，否则后端会收到重复提问。
      while (previous.length > 0) {
        const last = previous[previous.length - 1];
        if (last.role === 'user' && last.text === question) previous.pop();
        else break;
      }
      const history = typeof this.apiHistory === 'function' ? this.apiHistory(previous) : [];
      await this.requestAnswer(question, id, true, history, owner, sessionEpoch);
    } catch {
      if (startGeneration === this.requestGeneration) this.loading = false;
    }
  }

  private async requestAnswer(question: string, id: number, replace: boolean, history: AIChatTurn[] = [],
    owner: string, sessionEpoch: number): Promise<void> {
    const generation = ++this.requestGeneration;
    this.loading = true;
    try {
      if (!replace) this.scrollToBottom();
      let result: AiChatMessage;
      try {
        const answer = await AIApi.chat(question, history);
        if (generation !== this.requestGeneration || !AppStorage.getInstance().isSessionCurrent(sessionEpoch)) return;
        result = { id, role: 'ai', text: answer };
        this.serviceAvailable = true;
      } catch (error) {
        if (generation !== this.requestGeneration || !AppStorage.getInstance().isSessionCurrent(sessionEpoch)) return;
        const message = error instanceof AIUnavailableError
          ? error.message : '网络异常，未能连接 AI 服务';
        result = { id, role: 'ai', text: message, failed: true, question };
        this.serviceAvailable = false;
      }
      this.messages = replace
        ? this.messages.map((item: AiChatMessage) => item.id === id ? result : item)
        : this.messages.concat([result]);
      if (!result.failed && typeof this.persistHistory === 'function') {
        await this.persistHistory(owner, generation, sessionEpoch);
      }
      if (result.failed) this.getUIContext().getPromptAction().showToast({ message: result.text, duration: 2000 });
    } finally {
      if (generation === this.requestGeneration) {
        this.loading = false;
        if (!replace) this.scrollToBottom();
      }
    }
  }
}
