import { promptAction } from '@kit.ArkUI';
import { common } from '@kit.AbilityKit';
import { CLUB_INVITE_QR_PREFIX, ClubAlbumImage, ClubEntry, ClubHistory, ClubMember, ClubMemberMeta, ClubReview, ClubSection, ClubSpace, ClubSpaceApi } from '../net/ClubSpaceApi';
import { CommunityImageService } from '../utils/CommunityImageService';

const ACCENT = '#704696';
const CARD = $r('sys.color.ohos_id_color_background');
const MUTED = $r('sys.color.ohos_id_color_text_secondary');
const TABS: string[] = ['动态', '公告', '资料与相册'];
const PAGE_SIZE = 20;

interface ClubSectionUpdate { title: string; content: string; sort_order: number; }
interface ClubImageUpdate { image_url: string; caption: string; sort_order: number; }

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
  @State private selectedImages: string[] = [];
  @State private managerOpen: boolean = false;
  @State private inviteToken: string = '';
  @State private inviteExpiresAt: string = '';
  @State private members: ClubMember[] = [];
  @State private memberStudentId: string = '';
  @State private lookupResult?: ClubMember = undefined;
  @State private memberBusy: boolean = false;
  @State private boardEditorOpen: boolean = false;
  @State private boardEditingId: number = 0;
  @State private boardTitle: string = '';
  @State private boardContent: string = '';
  @State private boardImage: string = '';
  @State private sectionTitle: string = '';
  @State private sectionContent: string = '';
  @State private sectionEditIndex: number = -1;
  @State private historyYear: string = '';
  @State private historyEvent: string = '';
  @State private historyEditIndex: number = -1;
  @State private profileEditorOpen: boolean = false;
  @State private albumCaption: string = '';
  @State private albumUris: string[] = [];
  @State private profileBusy: boolean = false;
  @State private reviewOpen: boolean = false;
  @State private reviewKind: 'claims' | 'creations' | 'banners' = 'claims';
  @State private reviews: ClubReview[] = [];
  @State private reviewBusy: boolean = false;
  @State private isAdmin: boolean = false;
  private active: boolean = true;

  aboutToAppear(): void { this.active = true; this.load(); this.loadAdmin(); }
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
    this.selectedImages = [];
    this.load();
  }

  private canManage(): boolean {
    return this.space?.access?.can_manage === true || this.space?.access?.role === 'manager' ||
      this.space?.access?.role === 'admin';
  }

  private async generateInvite(): Promise<void> {
    if (this.busy || !this.canManage()) return;
    this.busy = true;
    try {
      const result = await ClubSpaceApi.createInvite(this.clubId);
      if (!this.active) return;
      this.inviteToken = (result.token || '').trim();
      this.inviteExpiresAt = result.expires_at || '';
      if (!this.inviteToken) throw new Error('服务端未返回邀请凭证');
      promptAction.showToast({ message: '邀请二维码已生成，24 小时内有效', duration: 1800 });
    } catch (e) {
      if (this.active) promptAction.showToast({ message: (e as Error).message || '二维码生成失败', duration: 2000 });
    } finally { if (this.active) this.busy = false; }
  }

  private async loadMembers(): Promise<void> {
    if (!this.canManage()) return;
    this.memberBusy = true;
    try {
      const result = await ClubSpaceApi.members(this.clubId, true);
      if (!this.active) return;
      this.members = Array.isArray(result) ? result : (result as ClubMemberMeta).members || [];
    } catch (e) {
      if (this.active) promptAction.showToast({ message: (e as Error).message || '成员列表加载失败', duration: 2000 });
    } finally { if (this.active) this.memberBusy = false; }
  }

  private async lookupMember(): Promise<void> {
    const studentId = this.memberStudentId.trim();
    if (!studentId || this.memberBusy) return;
    this.memberBusy = true;
    try {
      const matches = await ClubSpaceApi.lookupMember(this.clubId, studentId);
      const member = matches[0];
      if (!member) throw new Error('未找到可加入的账号');
      this.lookupResult = member;
      if (this.active) promptAction.showToast({ message: '已找到账号，请确认后添加', duration: 1600 });
    } catch (e) {
      this.lookupResult = undefined;
      if (this.active) promptAction.showToast({ message: (e as Error).message || '未找到可加入的账号', duration: 2000 });
    } finally { if (this.active) this.memberBusy = false; }
  }

  private async addLookupMember(): Promise<void> {
    const member = this.lookupResult;
    if (!member || this.memberBusy) return;
    this.memberBusy = true;
    try {
      await ClubSpaceApi.addMember(this.clubId, member.user_id);
      this.lookupResult = undefined;
      this.memberStudentId = '';
      await this.loadMembers();
      if (this.active) promptAction.showToast({ message: '成员已添加', duration: 1600 });
    } catch (e) {
      if (this.active) promptAction.showToast({ message: (e as Error).message || '添加成员失败', duration: 2000 });
    } finally { if (this.active) this.memberBusy = false; }
  }

  private async changeMemberRole(member: ClubMember): Promise<void> {
    if (this.memberBusy || !member.user_id) return;
    this.memberBusy = true;
    try {
      await ClubSpaceApi.setMemberRole(this.clubId, member.user_id, member.role === 'manager' ? 'member' : 'manager');
      await this.loadMembers();
    } catch (e) {
      if (this.active) promptAction.showToast({ message: (e as Error).message || '成员角色更新失败', duration: 2000 });
    } finally { if (this.active) this.memberBusy = false; }
  }

  private async removeMember(member: ClubMember): Promise<void> {
    if (this.memberBusy || !member.user_id) return;
    this.memberBusy = true;
    try {
      await ClubSpaceApi.removeMember(this.clubId, member.user_id);
      await this.loadMembers();
      if (this.active) promptAction.showToast({ message: '成员已移除', duration: 1600 });
    } catch (e) {
      if (this.active) promptAction.showToast({ message: (e as Error).message || '移除成员失败', duration: 2000 });
    } finally { if (this.active) this.memberBusy = false; }
  }

  private async chooseImages(): Promise<void> {
    if (this.busy) return;
    try {
      this.selectedImages = await CommunityImageService.select(this.selectedImages, 9);
    } catch (e) {
      if (this.active) promptAction.showToast({ message: (e as Error).message || '图片选择失败', duration: 1800 });
    }
  }

  private async deletePost(post: ClubEntry): Promise<void> {
    if (this.busy || !this.canManage()) return;
    this.busy = true;
    try {
      await ClubSpaceApi.deletePost(this.clubId, post.id);
      if (this.active) {
        this.posts = this.posts.filter((item: ClubEntry) => item.id !== post.id);
        this.notice = '动态已删除';
      }
    } catch (e) {
      if (this.active) this.notice = (e as Error).message || '动态删除失败';
    } finally { if (this.active) this.busy = false; }
  }

  private canAdmin(): boolean {
    return this.isAdmin || this.space?.access?.is_admin === true;
  }

  private async loadAdmin(): Promise<void> {
    try {
      const permissions = await ClubSpaceApi.permissions();
      if (this.active) this.isAdmin = permissions.is_admin === true;
    } catch (_) {
      if (this.active) this.isAdmin = false;
    }
  }

  private beginBoardCreate(): void {
    this.boardEditorOpen = true;
    this.boardEditingId = 0;
    this.boardTitle = '';
    this.boardContent = '';
    this.boardImage = '';
  }

  private beginBoardEdit(item: ClubEntry): void {
    this.boardEditorOpen = true;
    this.boardEditingId = item.id;
    this.boardTitle = item.title || '';
    this.boardContent = item.content || '';
    this.boardImage = item.image_url || '';
  }

  private async chooseBoardImage(): Promise<void> {
    if (this.busy) return;
    try {
      const uris = await CommunityImageService.select([], 1);
      if (uris.length === 0) return;
      const urls = await CommunityImageService.uploadAll(getContext(this) as common.Context, uris, 'club');
      this.boardImage = urls[0] || '';
    } catch (e) {
      if (this.active) promptAction.showToast({ message: (e as Error).message || '公告图片上传失败', duration: 2000 });
    }
  }

  private async saveBoard(): Promise<void> {
    const title = this.boardTitle.trim();
    const content = this.boardContent.trim();
    if (!title || !content || this.busy || !this.canManage()) return;
    this.busy = true;
    try {
      if (this.boardEditingId > 0) {
        await ClubSpaceApi.updateBoard(this.clubId, this.boardEditingId, title, content, this.boardImage.trim());
      } else {
        await ClubSpaceApi.createBoard(this.clubId, title, content, this.boardImage.trim());
      }
      this.boardEditorOpen = false;
      this.boardEditingId = 0;
      const rows = await ClubSpaceApi.board(this.clubId);
      if (this.active) {
        this.board = rows;
        promptAction.showToast({ message: '公告已保存', duration: 1600 });
      }
    } catch (e) {
      if (this.active) promptAction.showToast({ message: (e as Error).message || '公告保存失败', duration: 2000 });
    } finally { if (this.active) this.busy = false; }
  }

  private async removeBoard(item: ClubEntry): Promise<void> {
    if (this.busy || !this.canManage()) return;
    this.busy = true;
    try {
      await ClubSpaceApi.deleteBoard(this.clubId, item.id);
      if (this.active) {
        this.board = this.board.filter((row: ClubEntry) => row.id !== item.id);
        this.notice = '公告已删除';
      }
    } catch (e) {
      if (this.active) this.notice = (e as Error).message || '公告删除失败';
    } finally { if (this.active) this.busy = false; }
  }

  private beginSectionEdit(index: number = -1): void {
    this.sectionEditIndex = index;
    const item = index >= 0 ? (this.space?.sections || [])[index] : undefined;
    this.sectionTitle = item?.title || '';
    this.sectionContent = item?.content || '';
  }

  private saveSectionDraft(): void {
    const title = this.sectionTitle.trim();
    const content = this.sectionContent.trim();
    if (!title || !content || !this.space) return;
    const next = (this.space.sections || []).slice();
    const row: ClubSection = { title, content, sort_order: this.sectionEditIndex >= 0 ? next[this.sectionEditIndex]?.sort_order : next.length };
    if (this.sectionEditIndex >= 0) next[this.sectionEditIndex] = row;
    else next.push(row);
    this.replaceSpace(next, undefined);
    this.sectionTitle = '';
    this.sectionContent = '';
    this.sectionEditIndex = -1;
  }

  private removeSection(index: number): void {
    if (!this.space) return;
    const next = (this.space.sections || []).filter((_item: ClubSection, row: number) => row !== index);
    this.replaceSpace(next, undefined);
    this.sectionEditIndex = -1;
  }

  private beginHistoryEdit(index: number = -1): void {
    this.historyEditIndex = index;
    const item = index >= 0 ? (this.space?.history || [])[index] : undefined;
    this.historyYear = item?.year || '';
    this.historyEvent = item?.event || '';
  }

  private saveHistoryDraft(): void {
    const year = this.historyYear.trim();
    const event = this.historyEvent.trim();
    if (!year || !event || !this.space) return;
    const next = (this.space.history || []).slice();
    const row: ClubHistory = { year, event };
    if (this.historyEditIndex >= 0) next[this.historyEditIndex] = row;
    else next.push(row);
    this.replaceSpace(undefined, undefined, next);
    this.historyYear = '';
    this.historyEvent = '';
    this.historyEditIndex = -1;
  }

  private removeHistory(index: number): void {
    if (!this.space) return;
    const next = (this.space.history || []).filter((_item: ClubHistory, row: number) => row !== index);
    this.replaceSpace(undefined, undefined, next);
    this.historyEditIndex = -1;
  }

  private async chooseAlbumImage(): Promise<void> {
    if (this.profileBusy) return;
    try {
      this.albumUris = await CommunityImageService.select(this.albumUris, 9);
    } catch (e) {
      if (this.active) promptAction.showToast({ message: (e as Error).message || '相册图片选择失败', duration: 1800 });
    }
  }

  private removeAlbum(index: number): void {
    if (!this.space) return;
    const next = (this.space.images || []).filter((_item: ClubAlbumImage, row: number) => row !== index);
    this.replaceSpace(undefined, next);
  }

  private replaceSpace(sections?: ClubSection[], images?: ClubAlbumImage[], history?: ClubHistory[]): void {
    if (!this.space) return;
    const current = this.space;
    const updated: ClubSpace = {
      id: current.id,
      name: current.name,
      description: current.description,
      cover_image: current.cover_image,
      college_name: current.college_name,
      category_name: current.category_name,
      tag: current.tag,
      members: current.members,
      followers: current.followers,
      contact: current.contact,
      join_info: current.join_info,
      images: images === undefined ? current.images : images,
      sections: sections === undefined ? current.sections : sections,
      history: history === undefined ? current.history : history,
      access: current.access
    };
    this.space = updated;
  }

  private async saveClubProfile(): Promise<void> {
    if (!this.space || this.profileBusy || !this.canManage()) return;
    this.profileBusy = true;
    try {
      const uploaded = this.albumUris.length > 0
        ? await CommunityImageService.uploadAll(getContext(this) as common.Context, this.albumUris, 'club')
        : [];
      const currentImages: ClubImageUpdate[] = (this.space.images || []).map((item: ClubAlbumImage, index: number): ClubImageUpdate => ({
        image_url: item.image_url, caption: item.caption || '', sort_order: item.sort_order ?? index
      }));
      const additions: ClubImageUpdate[] = uploaded.map((url: string, index: number): ClubImageUpdate => ({
        image_url: url, caption: this.albumCaption.trim(), sort_order: currentImages.length + index
      }));
      const sections: ClubSectionUpdate[] = (this.space.sections || []).map((item: ClubSection, index: number): ClubSectionUpdate => ({
        title: item.title.trim(), content: item.content.trim(), sort_order: item.sort_order ?? index
      }));
      const history: ClubHistory[] = (this.space.history || []).map((item: ClubHistory): ClubHistory => ({
        year: item.year.trim(), event: item.event.trim()
      }));
      await ClubSpaceApi.updateClub(this.clubId, {
        sections,
        history,
        images: currentImages.concat(additions)
      });
      this.albumUris = [];
      this.albumCaption = '';
      await this.load(false, true);
      if (this.active) promptAction.showToast({ message: '资料与相册已保存', duration: 1800 });
    } catch (e) {
      if (this.active) promptAction.showToast({ message: (e as Error).message || '资料保存失败', duration: 2200 });
    } finally { if (this.active) this.profileBusy = false; }
  }

  private async loadReviews(): Promise<void> {
    if (!this.canAdmin() || this.reviewBusy) return;
    this.reviewBusy = true;
    try {
      this.reviews = await ClubSpaceApi.adminReviews(this.reviewKind);
    } catch (e) {
      if (this.active) promptAction.showToast({ message: (e as Error).message || '审核列表加载失败', duration: 2000 });
    } finally { if (this.active) this.reviewBusy = false; }
  }

  private async reviewItem(item: ClubReview, approve: boolean): Promise<void> {
    if (this.reviewBusy || !item.id || !this.canAdmin()) return;
    this.reviewBusy = true;
    try {
      await ClubSpaceApi.reviewAdmin(this.reviewKind, item.id, approve, approve ? '通过' : '鸿蒙端审核拒绝');
      this.reviews = this.reviews.filter((row: ClubReview) => row.id !== item.id);
      if (this.active) promptAction.showToast({ message: approve ? '已通过审核' : '已拒绝审核', duration: 1600 });
    } catch (e) {
      if (this.active) promptAction.showToast({ message: (e as Error).message || '审核操作失败', duration: 2000 });
    } finally { if (this.active) this.reviewBusy = false; }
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
      else if (editor === 'publish') {
        const images = this.selectedImages.length > 0
          ? await CommunityImageService.uploadAll(getContext(this) as common.Context, this.selectedImages, 'club')
          : [];
        await ClubSpaceApi.publishWithImages(this.clubId, title, content, images);
      }
      else if (editor === 'claim') await ClubSpaceApi.claim(this.clubId, content);
      if (!this.active) return;
      this.draft = '';
      this.title = '';
      this.selectedImages = [];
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
    if (this.editor === 'publish') {
      Row({ space: 8 }) {
        Button('添加图片').enabled(!this.busy && this.selectedImages.length < 9)
          .onClick(() => this.chooseImages())
        if (this.selectedImages.length > 0) Text(`已选 ${this.selectedImages.length} 张`).fontSize(13).fontColor(MUTED)
      }.width('100%')
    }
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
            Row({ space: 8 }) {
              Button('查看评论').layoutWeight(1).enabled(!this.busy).onClick(() => { this.draft = ''; this.editor = ''; this.openPost(item); })
              if (this.canManage()) Button('删除').fontColor('#b42318').enabled(!this.busy)
                .onClick(() => this.deletePost(item))
            }.width('100%')
          }.width('100%')
        }, (item: ClubEntry) => String(item.id))
        if (this.more) Button('加载更多').enabled(!this.busy).onClick(() => { this.load(true); })
      } else if (this.tab === 1) {
        if (this.canManage()) {
          Button(this.boardEditorOpen ? '收起公告编辑' : '新增公告').enabled(!this.busy)
            .onClick(() => this.boardEditorOpen ? (this.boardEditorOpen = false) : this.beginBoardCreate())
          if (this.boardEditorOpen) {
            Column({ space: 8 }) {
              Text(this.boardEditingId > 0 ? '编辑公告' : '新增公告').fontSize(16).fontWeight(FontWeight.Bold)
              TextInput({ placeholder: '公告标题', text: this.boardTitle }).enabled(!this.busy)
                .onChange((value: string) => { this.boardTitle = value; })
              TextArea({ placeholder: '公告正文', text: this.boardContent }).height(110).enabled(!this.busy)
                .onChange((value: string) => { this.boardContent = value; })
              Row({ space: 8 }) {
                Button('选择公告图片').enabled(!this.busy).onClick(() => this.chooseBoardImage())
                if (this.boardImage) Text('已添加图片').fontSize(13).fontColor(MUTED)
              }.width('100%')
              Button(this.busy ? '保存中…' : '保存公告').width('100%').backgroundColor(ACCENT)
                .enabled(!this.busy && !!this.boardTitle.trim() && !!this.boardContent.trim())
                .onClick(() => this.saveBoard())
            }.width('100%').padding(12).backgroundColor(CARD).borderRadius(12)
          }
        }
        if (!this.busy && !this.board.length && !this.notice) Text('暂无社团公告').fontColor(MUTED)
        ForEach(this.board, (item: ClubEntry) => {
          Column({ space: 4 }) {
            this.entry(item)
            if (this.canManage()) {
              Row({ space: 8 }) {
                Button('编辑').layoutWeight(1).enabled(!this.busy).onClick(() => this.beginBoardEdit(item))
                Button('删除').layoutWeight(1).fontColor('#b42318').enabled(!this.busy)
                  .onClick(() => this.removeBoard(item))
              }.width('100%')
            }
          }.width('100%')
        }, (item: ClubEntry) => String(item.id))
      } else if (this.space) {
        if (this.canManage()) {
          Button(this.profileEditorOpen ? '收起资料编辑' : '编辑栏目与相册').enabled(!this.profileBusy)
            .onClick(() => { this.profileEditorOpen = !this.profileEditorOpen; })
          if (this.profileEditorOpen) {
            Column({ space: 8 }) {
              Text('栏目维护').fontSize(16).fontWeight(FontWeight.Bold)
              ForEach(this.space.sections ?? [], (item: ClubSection, index: number) => {
                Row({ space: 8 }) {
                  Text(item.title).layoutWeight(1).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
                  Button('编辑').fontSize(12).onClick(() => this.beginSectionEdit(index))
                  Button('删除').fontSize(12).fontColor('#b42318').onClick(() => this.removeSection(index))
                }.width('100%')
              }, (item: ClubSection, index: number) => `${index}-${item.title}`)
              TextInput({ placeholder: this.sectionEditIndex >= 0 ? '编辑栏目标题' : '新栏目标题', text: this.sectionTitle })
                .onChange((value: string) => { this.sectionTitle = value; })
              TextArea({ placeholder: '栏目内容', text: this.sectionContent }).height(86)
                .onChange((value: string) => { this.sectionContent = value; })
              Row({ space: 8 }) {
                Button(this.sectionEditIndex >= 0 ? '更新栏目' : '添加栏目').layoutWeight(1)
                  .enabled(!!this.sectionTitle.trim() && !!this.sectionContent.trim())
                  .onClick(() => this.saveSectionDraft())
                if (this.sectionEditIndex >= 0) Button('取消').onClick(() => this.beginSectionEdit())
              }.width('100%')
              Divider().height(1).color('#EEEEEE')
              Text('发展历程维护').fontSize(16).fontWeight(FontWeight.Bold)
              ForEach(this.space.history ?? [], (item: ClubHistory, index: number) => {
                Row({ space: 8 }) {
                  Text(item.year + ' · ' + item.event).layoutWeight(1).maxLines(2)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                  Button('编辑').fontSize(12).onClick(() => this.beginHistoryEdit(index))
                  Button('删除').fontSize(12).fontColor('#b42318').onClick(() => this.removeHistory(index))
                }.width('100%')
              }, (item: ClubHistory, index: number) => `${index}-${item.year}-${item.event}`)
              TextInput({ placeholder: this.historyEditIndex >= 0 ? '编辑年份' : '年份（如 2026）', text: this.historyYear })
                .onChange((value: string) => { this.historyYear = value; })
              TextArea({ placeholder: '事件描述', text: this.historyEvent }).height(70)
                .onChange((value: string) => { this.historyEvent = value; })
              Row({ space: 8 }) {
                Button(this.historyEditIndex >= 0 ? '更新历程' : '添加历程').layoutWeight(1)
                  .enabled(!!this.historyYear.trim() && !!this.historyEvent.trim())
                  .onClick(() => this.saveHistoryDraft())
                if (this.historyEditIndex >= 0) Button('取消').onClick(() => this.beginHistoryEdit())
              }.width('100%')
              Divider().height(1).color('#EEEEEE')
              Text('相册维护').fontSize(16).fontWeight(FontWeight.Bold)
              ForEach(this.space.images ?? [], (item: ClubAlbumImage, index: number) => {
                Row({ space: 8 }) {
                  Text(item.caption || `图片 ${index + 1}`).layoutWeight(1)
                  Button('删除').fontSize(12).fontColor('#b42318').onClick(() => this.removeAlbum(index))
                }.width('100%')
              }, (item: ClubAlbumImage, index: number) => `${index}-${item.image_url}`)
              Button('选择相册图片').enabled(!this.profileBusy && this.albumUris.length < 9)
                .onClick(() => this.chooseAlbumImage())
              if (this.albumUris.length > 0) {
                Text(`待上传 ${this.albumUris.length} 张图片`).fontSize(13).fontColor(MUTED)
                TextInput({ placeholder: '这些图片的说明（可选）', text: this.albumCaption })
                  .onChange((value: string) => { this.albumCaption = value; })
              }
              Button(this.profileBusy ? '保存中…' : '保存资料与相册').width('100%').backgroundColor(ACCENT)
                .enabled(!this.profileBusy).onClick(() => this.saveClubProfile())
            }.width('100%').padding(12).backgroundColor(CARD).borderRadius(12)
          }
        }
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
      if (this.canManage()) {
        Button(this.managerOpen ? '收起管理工具' : '社团管理').width('100%').backgroundColor(ACCENT)
          .enabled(!this.busy && !this.memberBusy).onClick(() => {
            this.managerOpen = !this.managerOpen;
            if (this.managerOpen) this.loadMembers();
          })
        if (this.managerOpen) {
          Column({ space: 8 }) {
            Text('负责人管理').fontSize(16).fontWeight(FontWeight.Bold)
            Button('生成邀请二维码').width('100%').enabled(!this.busy).onClick(() => this.generateInvite())
            if (this.inviteToken) {
              QRCode(CLUB_INVITE_QR_PREFIX + this.inviteToken).width(220).height(220).backgroundColor(Color.White)
              Text('请让新成员使用武科大助手扫码加入').fontSize(13).fontColor(MUTED)
              Text(this.inviteToken).fontSize(11).fontColor(MUTED).copyOption(CopyOptions.LocalDevice)
              if (this.inviteExpiresAt) Text(`有效期至 ${this.inviteExpiresAt}`).fontSize(12).fontColor(MUTED)
            }
            Row({ space: 8 }) {
              TextInput({ placeholder: '输入完整学号', text: this.memberStudentId }).layoutWeight(1)
                .enabled(!this.memberBusy).onChange((value: string) => { this.memberStudentId = value; })
              Button('查找').enabled(!this.memberBusy).onClick(() => this.lookupMember())
            }.width('100%')
            if (this.lookupResult) {
              Row({ space: 8 }) {
                Text(this.lookupResult.display_name || `用户 ${this.lookupResult.user_id}`).layoutWeight(1)
                Button('添加').enabled(!this.memberBusy).onClick(() => this.addLookupMember())
              }.width('100%')
            }
            if (this.memberBusy) LoadingProgress().width(24).height(24)
            ForEach(this.members, (member: ClubMember) => {
              Row({ space: 8 }) {
                Text(member.display_name || `用户 ${member.user_id}`).layoutWeight(1)
                Text(member.role === 'manager' ? '负责人' : '成员').fontSize(12).fontColor(MUTED)
                Button(member.role === 'manager' ? '撤销负责人' : '设为负责人').fontSize(12)
                  .enabled(!this.memberBusy && !member.is_self).onClick(() => this.changeMemberRole(member))
                Button('移除').fontSize(12).fontColor('#b42318').enabled(!this.memberBusy && !member.is_self)
                  .onClick(() => this.removeMember(member))
              }.width('100%').padding(8).backgroundColor(CARD).borderRadius(8)
            }, (member: ClubMember) => String(member.user_id))
            if (this.canAdmin()) {
              Divider().height(1).color('#EEEEEE')
              Button(this.reviewOpen ? '收起负责人审核' : '负责人审核').width('100%')
                .enabled(!this.memberBusy && !this.reviewBusy).onClick(() => {
                  this.reviewOpen = !this.reviewOpen;
                  if (this.reviewOpen) this.loadReviews();
                })
              if (this.reviewOpen) {
                Select([{ value: '负责人申请' }, { value: '社团创建' }, { value: '轮播预约' }])
                  .selected(this.reviewKind === 'claims' ? 0 : (this.reviewKind === 'creations' ? 1 : 2))
                  .onSelect((index: number) => {
                    this.reviewKind = index === 0 ? 'claims' : (index === 1 ? 'creations' : 'banners');
                    this.loadReviews();
                  })
                if (!this.reviewBusy && this.reviews.length === 0) Text('暂无待审核记录').fontSize(13).fontColor(MUTED)
                ForEach(this.reviews, (item: ClubReview) => {
                  Column({ space: 5 }) {
                    Text(item.club_name || item.name || item.title || `申请 #${item.id}`)
                      .fontSize(15).fontWeight(FontWeight.Bold).width('100%')
                    Text([item.title, item.description, item.content, item.evidence, item.reason, item.student_id]
                      .filter((value?: string) => !!value).join(' · '))
                      .fontSize(12).fontColor(MUTED).maxLines(3).textOverflow({ overflow: TextOverflow.Ellipsis })
                    Row({ space: 8 }) {
                      Button('通过').layoutWeight(1).backgroundColor('#27865D').fontColor(Color.White)
                        .enabled(!this.reviewBusy).onClick(() => this.reviewItem(item, true))
                      Button('拒绝').layoutWeight(1).fontColor('#b42318').enabled(!this.reviewBusy)
                        .onClick(() => this.reviewItem(item, false))
                    }.width('100%')
                  }.width('100%').padding(10).backgroundColor(CARD).borderRadius(8)
                }, (item: ClubReview) => String(item.id))
              }
            }
          }.width('100%').padding(12).backgroundColor(CARD).borderRadius(12)
        }
      }
      if (!this.post) Button('刷新社团空间').enabled(!this.busy).onClick(() => { this.load(false, true); })
    }.width('100%').alignItems(HorizontalAlign.Start)
  }
}
