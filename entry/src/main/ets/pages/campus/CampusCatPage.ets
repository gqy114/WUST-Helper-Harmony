import { animateCampusFilter, campusFilterTransition } from '../../components/CampusFilterTransition';
import router from '@ohos.router';
import { AppStorage } from '../../store/AppStorage';
import { promptAction } from '@kit.ArkUI';
import { CampusCatApi, CampusCatPost } from '../../net/CampusCatApi';
import { campusWallRelativeTime } from '../../net/CampusWallApi';
import { CampusRichText } from '../../components/CampusRichText';
import { CommunityPostImagePreview } from '../../components/CommunityPostImagePreview';
import { CommunityNavigationStore } from '../../store/CommunityNavigationStore';

@Entry @Component
struct CampusCatPage {
  @State private posts: CampusCatPost[] = [];
  @State private avatarUrl: string = '';
  @State private loading: boolean = true;
  @State private searching: boolean = false;
  @State private query: string = "";
  @State private filterOpen: boolean = false;
  @State private pendingTags: string[] = [];
  @State private activeTags: string[] = [];
  @State private currentPage: number = 1;
  @State private loadingMore: boolean = false;
  @State private hasMore: boolean = true;
  private readonly pageSize: number = 20;
  // 每次刷新递增；旧的分页/首屏响应只有在代次未变时才允许写回列表和页码。
  private requestGeneration: number = 0;
  private hasLoadedSuccessfully: boolean = false;
  // 只有拿到过有效列表后，返回发布页才复用当前页面。首次加载失败需要允许重试。
  @State private refreshing: boolean = false;
  @State private loadError: string = '';
  private listScroller: Scroller = new Scroller();
  private pendingRestoreOffset: number = -1;
  private readonly pageKey: string = 'campus-cat';
  private async loadAvatar(): Promise<void> { this.avatarUrl = await AppStorage.getInstance().getAvatarUrl(); }
  aboutToAppear(): void { this.loadAvatar(); }
  onPageShow(): void {
    const navigation = CommunityNavigationStore.getInstance();
    const deletedIds = navigation.consumeDeletedCatPostIds();
    if (deletedIds.length > 0) {
      this.posts = this.posts.filter((post: CampusCatPost) => deletedIds.indexOf(post.id || 0) < 0);
    }
    const updatedIds = navigation.consumeUpdatedCatPostIds();
    if (updatedIds.length > 0) { this.patchUpdatedPosts(updatedIds); }
    const returnOffset = navigation.consumeListReturnOffset(this.pageKey);
    const published = navigation.consumeListPublished(this.pageKey);
    if (published) {
      this.pendingRestoreOffset = -1;
    } else if (returnOffset >= 0) {
      this.pendingRestoreOffset = returnOffset;
    }
    if (published || this.requestGeneration === 0 || (!this.hasLoadedSuccessfully && !this.loading)) {
      this.load();
    } else if (!this.loading) {
      this.restoreListOffset();
    }
  }
  private openDetail(postId: number): void {
    CommunityNavigationStore.getInstance().rememberListReturn(this.pageKey, this.listScroller.currentOffset().yOffset);
    router.pushUrl({ url: 'pages/campus/CampusCatDetailPage', params: { id: String(postId) } });
  }
  private openPublish(): void {
    CommunityNavigationStore.getInstance().rememberListReturn(this.pageKey, this.listScroller.currentOffset().yOffset);
    router.pushUrl({
      url: 'pages/campus/CampusPublishPage',
      params: { tag: 'cat', label: '发布校园猫帖子', returnPageKey: this.pageKey }
    });
  }
  private restoreListOffset(): void {
    if (this.pendingRestoreOffset < 0) return;
    const offset = this.pendingRestoreOffset;
    this.pendingRestoreOffset = -1;
    setTimeout((): void => {
      this.listScroller.scrollTo({ xOffset: 0, yOffset: offset, animation: false });
    }, 80);
  }
  private async refreshList(): Promise<void> {
    if (this.refreshing) return;
    this.refreshing = true;
    try {
      await this.load();
    } finally {
      this.refreshing = false;
    }
  }
  private async patchUpdatedPosts(ids: number[]): Promise<void> {
    for (let i = 0; i < ids.length; i++) {
      const id = ids[i];
      try {
        const fresh = await CampusCatApi.detail(id);
        // 登录失效时 detail() 会返回空帖子：不能用它覆盖列表里的真实数据，否则会出现空白条目。
        if ((fresh.id || 0) === id && ((fresh.title || '').length > 0 || (fresh.content || '').length > 0)) {
          this.posts = this.posts.map((post: CampusCatPost) => (post.id || 0) === id ? fresh : post);
        }
      } catch {
        // 拉取失败保留旧数据，不打断返回流程。
      }
    }
  }
  private async load(): Promise<void> {
    const generation = ++this.requestGeneration;
    this.hasLoadedSuccessfully = false;
    this.loading = true;
    this.loadingMore = false;
    this.loadError = '';
    this.posts = [];
    this.currentPage = 1;
    this.hasMore = true;
    try {
      const firstPage = await CampusCatApi.list(1, this.pageSize);
      if (generation !== this.requestGeneration) return;
      this.posts = firstPage;
      this.hasLoadedSuccessfully = true;
      this.hasMore = firstPage.length >= this.pageSize;
    } catch {
      if (generation !== this.requestGeneration) return;
      this.loadError = '校园猫加载失败，请下拉重试';
      this.hasMore = false;
      promptAction.showToast({ message: this.loadError, duration: 1500 });
    }
    this.loading = false;
    this.restoreListOffset();
  }
  private async loadMore(): Promise<void> {
    if (this.loading || this.loadingMore || !this.hasMore || this.loadError.length > 0) return;
    const generation = this.requestGeneration;
    this.loadingMore = true;
    const nextPage = this.currentPage + 1;
    try {
      const nextPosts = await CampusCatApi.list(nextPage, this.pageSize);
      if (generation !== this.requestGeneration) return;
      this.posts = this.appendUniquePosts(this.posts, nextPosts);
      this.currentPage = nextPage;
      this.hasMore = nextPosts.length >= this.pageSize;
    } catch {
      if (generation !== this.requestGeneration) return;
      promptAction.showToast({ message: '加载更多失败', duration: 1200 });
    }
    this.loadingMore = false;
  }
  /** 页码分页期间有新帖插入时，上一页末条可能被挤到下一页，必须按 id 去重。 */
  private appendUniquePosts(current: CampusCatPost[], incoming: CampusCatPost[]): CampusCatPost[] {
    const result = current.slice();
    const ids: number[] = result.map((post: CampusCatPost) => post.id || 0);
    for (let i = 0; i < incoming.length; i++) {
      const post = incoming[i];
      const id = post.id || 0;
      if (id === 0 || ids.indexOf(id) < 0) {
        result.push(post);
        if (id > 0) ids.push(id);
      }
    }
    return result;
  }
  private matchScore(post: CampusCatPost): number { const q = this.query.trim().toLowerCase(); if (!q) return 1; const text = `${post.title || ""}${post.content || ""}${post.authorName || ""}`.toLowerCase(); let score = 0; for (let i = 0; i < q.length; i++) { if (text.includes(q.charAt(i))) score++; } return score; }
  private togglePendingTag(tag: string): void {
    this.pendingTags = this.pendingTags.indexOf(tag) >= 0 ?
      this.pendingTags.filter((item: string) => item !== tag) : this.pendingTags.concat([tag]);
  }
  private filterMatch(post: CampusCatPost): boolean {
    if (this.activeTags.length === 0) return true;
    const postTags: string[] = post.tags || [];
    return this.activeTags.some((tag: string) => postTags.indexOf(tag) >= 0);
  }
  private visiblePosts(): CampusCatPost[] {
    return this.posts.filter((post: CampusCatPost) => this.filterMatch(post) && this.matchScore(post) > 0)
      .sort((a: CampusCatPost, b: CampusCatPost) => this.matchScore(b) - this.matchScore(a));
  }
  private toggleFilter(): void {
    if (this.filterOpen) {
      this.closeFilter();
      return;
    }
    this.pendingTags = this.activeTags.slice();
    animateCampusFilter(() => { this.filterOpen = true; });
  }

  private closeFilter(): void {
    animateCampusFilter(() => { this.filterOpen = false; });
  }

  build() {
    Column() {
      Row() { Text('‹').fontSize(42).fontColor('#333333').width(48).textAlign(TextAlign.Center).onClick(() => router.back()); Text('校园猫').fontSize(28).fontWeight(FontWeight.Bold).fontColor('#333333').margin({ left: 12 }); Blank().layoutWeight(1); Row() { Image($r('app.media.filter')).width(24).height(24).margin({ right: 14 }).alignSelf(ItemAlign.Center).accessibilityText(this.filterOpen ? '收起筛选' : '展开筛选').onClick(() => this.toggleFilter()); Image($r('app.media.search')).width(24).height(24).margin({ right: 18 }).onClick(() => { animateTo({ duration: 260, curve: Curve.EaseInOut }, () => { this.searching = true; }); }); }.height(48).alignItems(VerticalAlign.Center); Image(this.avatarUrl || $r('app.media.ic_default_avatar')).width(44).height(44).borderRadius(22).objectFit(ImageFit.Cover).alignSelf(ItemAlign.Center); }.width('100%').height(96).alignItems(VerticalAlign.Center).padding({ left: 14, right: 24 }).backgroundColor('#F5F6F8');
      if (this.filterOpen) {
        Column() {
          Text('选择标签（可多选）').fontSize(18).fontWeight(FontWeight.Bold).fontColor('#555555').width('100%').margin({ bottom: 10 });
          Flex({ wrap: FlexWrap.Wrap }) {
            Text('全部').fontSize(17).fontWeight(FontWeight.Bold).fontColor(this.pendingTags.length === 0 ? Color.White : '#707070').textAlign(TextAlign.Center).width(88).height(44).backgroundColor(this.pendingTags.length === 0 ? '#20C894' : '#ECF8F4').borderRadius(16).margin({ right: 8, bottom: 8 }).onClick(() => { this.pendingTags = []; });
            ForEach(['流浪', '领养', '日常', '求助', '晒猫'], (tag: string) => {
              Text(tag).fontSize(17).fontWeight(FontWeight.Bold).fontColor(this.pendingTags.indexOf(tag) >= 0 ? Color.White : '#707070').textAlign(TextAlign.Center).width(88).height(44).backgroundColor(this.pendingTags.indexOf(tag) >= 0 ? '#20C894' : '#ECF8F4').borderRadius(16).margin({ right: 8, bottom: 8 }).onClick(() => this.togglePendingTag(tag));
            });
          }.width('100%');
          Row() { Text('取消').fontSize(17).fontColor('#999999').layoutWeight(1).onClick(() => { this.closeFilter(); }); Text('确定').fontSize(17).fontColor('#20C894').onClick(() => { this.activeTags = this.pendingTags.slice(); this.closeFilter(); }); }.width('100%').margin({ top: 4 });
        }.width('92%').padding(16).backgroundColor(Color.White).borderRadius(16).margin({ bottom: 12 }).transition(campusFilterTransition());
      }
      if (this.searching) {
        Row() { Text('⌕').fontSize(30).fontColor('#555555'); TextInput({ placeholder: '搜索当前板块', text: this.query }).layoutWeight(1).fontSize(20).onChange((value: string) => { this.query = value; }); Text('×').fontSize(32).fontColor('#777777').onClick(() => { this.query = ''; animateTo({ duration: 260, curve: Curve.EaseInOut }, () => { this.searching = false; }); }); }.width('92%').height(58).padding({ left: 16, right: 14 }).backgroundColor(Color.White).borderRadius(30).margin({ bottom: 12 });
      }
      Refresh({ refreshing: this.refreshing }) {
        List({ scroller: this.listScroller }) {
        if (this.loading) {
          ListItem() { Text('加载中…').fontSize(18).fontColor('#999999').width('100%').textAlign(TextAlign.Center).margin({ top: 36 }); }
        } else if (this.loadError.length > 0) {
          ListItem() { Text(this.loadError).fontSize(18).fontColor('#999999').width('100%').textAlign(TextAlign.Center).margin({ top: 36 }); }
        } else if (this.posts.length === 0) {
          ListItem() { Text('暂无校园猫信息').fontSize(18).fontColor('#999999').width('100%').textAlign(TextAlign.Center).margin({ top: 36 }); }
        } else if (this.visiblePosts().length === 0) {
          ListItem() { Text('暂无符合条件的校园猫帖子').fontSize(18).fontColor('#999999').width('100%').textAlign(TextAlign.Center).margin({ top: 36 }); }
        } else {
          ForEach(this.visiblePosts(), (post: CampusCatPost) => {
            ListItem() {
              Column() {
                Row() { if (post.authorAvatar) { Image(post.authorAvatar).width(42).height(42).sourceSize({ width: 84, height: 84 }).borderRadius(21).objectFit(ImageFit.Cover).margin({ right: 12 }); } else { Image($r('app.media.ic_default_avatar')).width(42).height(42).borderRadius(21).objectFit(ImageFit.Cover).margin({ right: 12 }); } Column() { Text(post.authorName || '同学').fontSize(17).fontWeight(FontWeight.Bold).fontColor('#655C86').maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }); }.alignItems(HorizontalAlign.Start).layoutWeight(1); Column() { Text((post.tags && post.tags.length > 0) ? post.tags.join(' · ') : '日常').fontSize(16).fontWeight(FontWeight.Bold).fontColor('#148D6D').backgroundColor('#E8F8F3').borderRadius(22).padding({ left: 16, right: 16, top: 8, bottom: 8 }); Text((post.commentCount || 0) > 0 ? `${post.commentCount} 个回答` : '校园猫动态').fontSize(13).fontColor('#777777').backgroundColor('#F1F2F4').borderRadius(20).padding({ left: 13, right: 13, top: 6, bottom: 6 }).margin({ top: 6 }); }.alignItems(HorizontalAlign.End); }.width('100%');
                if (post.title) { CampusRichText({ content: post.title, fontSize: 18, textColor: '#222222', baseBold: true, lineHeight: 26 }); }
                CampusRichText({ content: post.content || '', fontSize: 15, textColor: '#333333', lineHeight: 24 });
                if (post.images && post.images.length > 0) {
                  CommunityPostImagePreview({ images: post.images }).margin({ top: 12 })
                }
                Text(campusWallRelativeTime(post.createdAt)).fontSize(16).fontColor('#AAAAAA');
              }.width('100%').padding({ left: 20, right: 20, top: 14, bottom: 16 }).backgroundColor(Color.White)
                .border({ width: { bottom: 1 }, color: '#EEEEEE' })
                .onClick(() => this.openDetail(post.id || 0));
            }
          }, (post: CampusCatPost) => post.id ? `${post.id}` : `${post.createdAt || 'post'}-${post.title || post.content || ''}`)
          if (this.loadingMore) {
            ListItem() { Text('加载更多…').fontSize(16).fontColor('#999999').width('100%').height(52).textAlign(TextAlign.Center); }
          } else if (!this.hasMore) {
            ListItem() { Text('已经到底了').fontSize(15).fontColor('#BBBBBB').width('100%').height(46).textAlign(TextAlign.Center); }
          }
        }
        }.width('100%').layoutWeight(1).backgroundColor('#F5F6F8').onReachEnd(() => this.loadMore());
      }.width('100%').layoutWeight(1).onRefreshing((): void => { this.refreshList(); });
      Row() { Image(this.avatarUrl || $r('app.media.ic_default_avatar')).width(42).height(42).borderRadius(21).margin({ right: 12 }); Text('发布校园猫...').fontSize(19).fontWeight(FontWeight.Bold).fontColor('#999999').layoutWeight(1); Text('+').fontSize(32).onClick(() => this.openPublish()).fontColor(Color.White).width(58).height(58).textAlign(TextAlign.Center).backgroundColor('#20C894').borderRadius(29); }.width('88%').height(76).padding({ left: 18, right: 14 }).backgroundColor(Color.White).borderRadius(38).shadow({ radius: 12, color: '#33000000', offsetY: 3 }).margin({ bottom: 18 });
    }.width('100%').height('100%').backgroundColor('#F5F6F8');
  }
}



