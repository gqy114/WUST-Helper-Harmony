import { ClubAlbumImage, ClubEntry, ClubHistory, ClubSection, ClubSpace, ClubSpaceApi } from '../net/ClubSpaceApi';

const ACCENT = '#704696';
const CARD = $r('sys.color.ohos_id_color_background');
const MUTED = $r('sys.color.ohos_id_color_text_secondary');
const TABS: string[] = ['动态', '公告', '资料与相册'];
const PAGE_SIZE = 20;

@Component
export struct ClubSpacePanel {
  @Prop clubId: number = 0;
  @State private space?: ClubSpace = undefined;
  @State private tab: number = 0;
  @State private posts: ClubEntry[] = [];
  @State private board: ClubEntry[] = [];
  @State private post?: ClubEntry = undefined;
  @State private replies: ClubEntry[] = [];
  @State private busy: boolean = false;
  @State private more: boolean = false;
  @State private notice: string = '';
  @State private draft: string = '';
  @State private title: string = '';
  @State private editor: string = '';
  private active: boolean = true;

  aboutToAppear(): void { this.active = true; this.load(); }
  aboutToDisappear(): void { this.active = false; }

  private async load(append: boolean = false, refreshSpace: boolean = false): Promise<void> {
    if (this.busy) return;
    this.busy = true;
    this.notice = '';
    try {
      if (!this.space || refreshSpace) this.space = await ClubSpaceApi.space(this.clubId);
      if (!this.active) return;
      if (this.tab === 0) {
        const cursor = append ? this.posts[this.posts.length - 1]?.id ?? 0 : 0;
        const rows = await ClubSpaceApi.posts(this.clubId, cursor);
        if (!this.active) return;
        this.posts = append ? this.posts.concat(rows.filter((row: ClubEntry) => row.id < cursor)) : rows;
        this.more = rows.length === PAGE_SIZE && rows.some((row: ClubEntry) => !cursor || row.id < cursor);
      } else if (this.tab === 1) {
        this.board = await ClubSpaceApi.board(this.clubId);
      }
    } catch (e) { if (this.active) this.notice = (e as Error).message || '社团空间加载失败'; }
    finally { if (this.active) this.busy = false; }
  }

  private switchTab(index: number): void {
    this.tab = index;
    this.post = undefined;
    this.editor = '';
    this.title = '';
    this.draft = '';
    this.load();
  }

  private async openPost(post: ClubEntry): Promise<void> {
    if (this.busy) return;
    this.post = post;
    this.replies = [];
    this.notice = '';
    this.busy = true;
    try { this.replies = await ClubSpaceApi.replies(this.clubId, post.id); }
    catch (e) { this.notice = (e as Error).message || '评论加载失败'; }
    finally { this.busy = false; }
  }

  private async send(): Promise<void> {
    if (this.busy) return;
    const content = this.draft.trim();
    const title = this.title.trim();
    const post = this.post;
    const editor = this.editor;
    if (editor === 'publish' ? !title : !content) return;
    this.notice = '';
    this.busy = true;
    try {
      if (post) await ClubSpaceApi.reply(this.clubId, post.id, content);
      else if (editor === 'publish') await ClubSpaceApi.publish(this.clubId, title, content);
      else if (editor === 'claim') await ClubSpaceApi.claim(this.clubId, content);
      if (!this.active) return;
      this.draft = '';
      this.title = '';
      this.editor = '';
      if (post) {
        try {
          this.replies = await ClubSpaceApi.replies(this.clubId, post.id);
          this.notice = '评论已发送';
        } catch { this.notice = '评论已发送，重新打开评论后可查看。'; }
      } else if (editor === 'publish') {
        try {
          this.posts = await ClubSpaceApi.posts(this.clubId, 0);
          this.more = this.posts.length === PAGE_SIZE;
          this.notice = '动态已发布';
        } catch { this.notice = '动态已发布，刷新列表后可查看。'; }
      } else this.notice = '负责人申请已提交，等待审核。';
    } catch (e) { if (this.active) this.notice = (e as Error).message || '操作失败'; }
    finally { if (this.active) this.busy = false; }
  }

  @Builder
  private entry(item: ClubEntry) {
    Column({ space: 8 }) {
      if (item.title) Text(item.title).fontSize(17).fontWeight(FontWeight.Bold).width('100%')
      if (item.display_name || item.created_at) {
        Text([item.display_name, item.created_at].filter((value?: string) => !!value).join(' · '))
          .fontSize(12).fontColor(MUTED).width('100%')
      }
      if (item.content) Text(item.content).fontSize(14).width('100%').copyOption(CopyOptions.LocalDevice)
      if (item.image_url?.startsWith('https://')) {
        Image(item.image_url).width('100%').height(168).objectFit(ImageFit.Contain)
      }
      if (Array.isArray(item.images)) {
        ForEach(item.images.filter((image: string) => typeof image === 'string' && image.startsWith('https://')),
          (image: string) => { Image(image).width('100%').height(168).objectFit(ImageFit.Contain) },
          (image: string, index: number) => `${image}:${index}`)
      }
    }.width('100%').padding(12).backgroundColor(CARD).borderRadius(12)
  }

  @Builder
  private composer() {
    if (this.editor === 'publish') {
      TextInput({ text: this.title, placeholder: '动态标题' }).maxLength(100)
        .enabled(!this.busy).onChange((value: string) => { this.title = value; })
    }
    TextArea({ text: this.draft, placeholder: this.editor === 'claim' ? '填写负责人身份说明' :
      (this.editor === 'publish' ? '动态正文' : '写评论') }).height(98)
      .maxLength(this.editor === 'publish' ? 7500 : 1250)
      .enabled(!this.busy).onChange((value: string) => { this.draft = value; })
    Button(this.editor === 'claim' ? '提交负责人申请' : (this.editor === 'publish' ? '发布动态' : '发送评论'))
      .backgroundColor(ACCENT).enabled(!this.busy &&
        (this.editor === 'publish' ? !!this.title.trim() : !!this.draft.trim())).onClick(() => { this.send(); })
  }

  build() {
    Column({ space: 10 }) {
      Row({ space: 8 }) {
        ForEach(TABS, (tab: string, index: number) => {
          Button(tab).layoutWeight(1).fontSize(13).fontColor(this.tab === index ? Color.White : ACCENT)
            .backgroundColor(this.tab === index ? ACCENT : CARD).enabled(!this.busy)
            .onClick(() => this.switchTab(index))
        }, (tab: string) => tab)
      }.width('100%')
      if (this.busy) LoadingProgress().width(30).height(30)
      if (this.notice) Text(this.notice).fontSize(13).width('100%')
      if (this.post) {
        Button('返回动态').enabled(!this.busy).onClick(() => this.switchTab(0))
        this.entry(this.post)
        Text('评论').fontWeight(FontWeight.Bold).width('100%')
        if (!this.busy && !this.replies.length && !this.notice) Text('暂无评论').fontSize(13).fontColor(MUTED)
        ForEach(this.replies, (reply: ClubEntry) => { this.entry(reply) }, (reply: ClubEntry) => String(reply.id))
        if (this.space?.access?.can_interact) this.composer()
      } else if (this.tab === 0) {
        if (this.space?.access?.can_post) {
          Button(this.editor === 'publish' ? '收起发布' : '写动态').enabled(!this.busy)
            .onClick(() => { this.editor = this.editor === 'publish' ? '' : 'publish'; })
          if (this.editor === 'publish') this.composer()
        }
        if (!this.busy && !this.posts.length && !this.notice) Text('暂无社团动态').fontColor(MUTED)
        ForEach(this.posts, (item: ClubEntry) => {
          Column({ space: 4 }) {
            this.entry(item)
            Button('查看评论').enabled(!this.busy).onClick(() => { this.draft = ''; this.editor = ''; this.openPost(item); })
          }.width('100%')
        }, (item: ClubEntry) => String(item.id))
        if (this.more) Button('加载更多').enabled(!this.busy).onClick(() => { this.load(true); })
      } else if (this.tab === 1) {
        if (!this.busy && !this.board.length && !this.notice) Text('暂无社团公告').fontColor(MUTED)
        ForEach(this.board, (item: ClubEntry) => { this.entry(item) }, (item: ClubEntry) => String(item.id))
      } else if (this.space) {
        ForEach(this.space.sections ?? [], (item: ClubSection) => {
          Text(item.title).fontSize(16).fontWeight(FontWeight.Bold).width('100%')
          Text(item.content).fontSize(14).width('100%')
        })
        ForEach(this.space.history ?? [], (item: ClubHistory) => {
          Text(item.year + ' · ' + item.event).fontSize(14).width('100%')
        })
        ForEach(this.space.images ?? [], (item: ClubAlbumImage) => {
          if (item.image_url?.startsWith('https://')) {
            Image(item.image_url).width('100%').height(190).objectFit(ImageFit.Contain)
            if (item.caption) Text(item.caption).fontSize(13).fontColor(MUTED)
          }
        })
        if (this.space.access?.can_interact && this.space.access.role !== 'manager') {
          Button(this.editor === 'claim' ? '收起申请' : '申请成为负责人').enabled(!this.busy)
            .onClick(() => { this.editor = this.editor === 'claim' ? '' : 'claim'; })
          if (this.editor === 'claim') this.composer()
        }
      }
      if (!this.post) Button('刷新社团空间').enabled(!this.busy).onClick(() => { this.load(false, true); })
    }.width('100%').alignItems(HorizontalAlign.Start)
  }
}
