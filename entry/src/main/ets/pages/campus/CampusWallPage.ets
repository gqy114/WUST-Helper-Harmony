import { animateCampusFilter, campusFilterTransition } from '../../components/CampusFilterTransition';
import router from '@ohos.router';
import { AppStorage } from '../../store/AppStorage';
import { promptAction } from '@kit.ArkUI';
import { CampusWallApi, CampusWallPost, campusWallRelativeTime } from '../../net/CampusWallApi';
import { CampusRichText } from '../../components/CampusRichText';
import { formatMentionText } from '../../utils/MentionText';
import { CommunityPostImagePreview } from '../../components/CommunityPostImagePreview';
import { CommunityNavigationStore } from '../../store/CommunityNavigationStore';

interface WallReactionOption { type: string; emoji: string; }
const WALL_REACTIONS: WallReactionOption[] = [
  { type: 'thumbs_up', emoji: '👍' }, { type: 'thumbs_down', emoji: '👎' },
  { type: 'heart', emoji: '❤️' }, { type: 'eyes', emoji: '👀' }, { type: 'rocket', emoji: '🚀' }
];

@Entry @Component
struct CampusWallPage {
  @State private posts: CampusWallPost[] = [];
  @State private avatarUrl: string = '';
  @State private searching: boolean = false;
  @State private query: string = '';
  @State private loading: boolean = true;
  @State private loadingMore: boolean = false;
  @State private currentPage: number = 1;
  @State private hasMore: boolean = true;
  private readonly pageSize: number = 20;
  // 每次刷新递增；旧的分页/首屏响应只有在代次未变时才允许写回列表和页码。
  private requestGeneration: number = 0;
  private hasLoadedSuccessfully: boolean = false;
  // 只有拿到过有效列表后，返回发布页才复用当前页面。首次加载失败需要允许重试。
  @State private filterOpen: boolean = false;
  @State private pendingCollegeFilter: string = '全部';
  @State private activeCollegeFilter: string = '全部';
  @State private selfCollege: string = '';
  @State private refreshing: boolean = false;
  private listScroller: Scroller = new Scroller();
  private pendingRestoreOffset: number = -1;
  private readonly pageKey: string = 'campus-wall';
  private async loadProfile(): Promise<void> {
    const storage = AppStorage.getInstance();
    this.avatarUrl = await storage.getAvatarUrl();
    this.selfCollege = (await storage.getCollege()).trim();
  }
  aboutToAppear(): void { this.loadProfile(); }
  onPageShow(): void {
    const navigation = CommunityNavigationStore.getInstance();
    const deletedIds = navigation.consumeDeletedCampusPostIds();
    if (deletedIds.length > 0) {
      this.posts = this.posts.filter((post: CampusWallPost) => deletedIds.indexOf(post.id || 0) < 0);
    }
    // 详情页里采纳答案/回复/表态会改变这条帖子的展示状态；只补拉这几条，
    // 不整表刷新，滚动位置和已加载的分页都能保留。
    const updatedIds = navigation.consumeUpdatedCampusPostIds();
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
    router.pushUrl({ url: 'pages/campus/CampusPostDetailPage', params: { id: String(postId) } });
  }
  private openPublish(): void {
    CommunityNavigationStore.getInstance().rememberListReturn(this.pageKey, this.listScroller.currentOffset().yOffset);
    router.pushUrl({
      url: 'pages/campus/CampusPublishPage',
      params: { tag: 'wall', label: '发布新鲜事', returnPageKey: this.pageKey }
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
        const fresh = await CampusWallApi.detail(id);
        // 登录失效时 detail() 会返回空帖子：不能用它覆盖列表里的真实数据，否则会出现空白条目。
        if ((fresh.id || 0) === id && ((fresh.title || '').length > 0 || (fresh.content || '').length > 0)) {
          this.posts = this.posts.map((post: CampusWallPost) => (post.id || 0) === id ? fresh : post);
        }
      } catch {
        // 拉取失败保留旧数据，不打断返回流程。
      }
    }
  }
  private appendUniquePosts(current: CampusWallPost[], incoming: CampusWallPost[]): CampusWallPost[] {
    const result = current.slice();
    const ids: number[] = result.map((post: CampusWallPost) => post.id || 0);
    incoming.forEach((post: CampusWallPost) => {
      const id = post.id || 0;
      if (id === 0 || ids.indexOf(id) < 0) {
        result.push(post);
        if (id > 0) ids.push(id);
      }
    });
    return result;
  }
  private async load(): Promise<void> {
    const generation = ++this.requestGeneration;
    this.hasLoadedSuccessfully = false;
    this.loading = true;
    this.loadingMore = false;
    this.posts = [];
    this.currentPage = 1;
    this.hasMore = true;
    try {
      const firstPage = await CampusWallApi.list(1, 'wall');
      if (generation !== this.requestGeneration) return;
      this.posts = firstPage;
      this.hasLoadedSuccessfully = true;
      this.hasMore = firstPage.length >= this.pageSize;
    } catch {
      if (generation !== this.requestGeneration) return;
      promptAction.showToast({ message: '校园墙信息加载失败', duration: 1500 });
    }
    this.loading = false;
    this.restoreListOffset();
  }
  private async loadMore(): Promise<void> {
    if (this.loading || this.loadingMore || !this.hasMore) return;
    const generation = this.requestGeneration;
    this.loadingMore = true;
    const nextPage = this.currentPage + 1;
    try {
      const nextPosts = await CampusWallApi.list(nextPage, 'wall');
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
  private reactionCount(post: CampusWallPost, type: string): number { return post.reactions?.[type] || 0; }
  private matchScore(post: CampusWallPost): number { const q = this.query.trim().toLowerCase(); if (!q) return 1; const text = `${post.title || ""}${post.content || ""}${post.displayName || ""}${post.realName || ""}${post.college || ""}`.toLowerCase(); let score = 0; for (let i = 0; i < q.length; i++) { if (text.includes(q.charAt(i))) score++; } return score; }
  private collegeMatch(post: CampusWallPost): boolean {
    if (this.activeCollegeFilter === '全部') return true;
    const mine = this.selfCollege.replace(/\s/g, '');
    const college = (post.college || '').trim().replace(/\s/g, '');
    if (!mine || !college) return false;
    const same = college === mine || college.indexOf(mine) >= 0 || mine.indexOf(college) >= 0;
    return this.activeCollegeFilter === '同学院' ? same : !same;
  }
  private visiblePosts(): CampusWallPost[] {
    return this.posts.filter((post: CampusWallPost) => this.collegeMatch(post) && this.matchScore(post) > 0)
      .sort((a: CampusWallPost, b: CampusWallPost) => this.matchScore(b) - this.matchScore(a));
  }
  private toggleFilter(): void {
    if (this.filterOpen) {
      this.closeFilter();
      return;
    }
    this.pendingCollegeFilter = this.activeCollegeFilter;
    animateCampusFilter(() => { this.filterOpen = true; });
  }

  private closeFilter(): void {
    animateCampusFilter(() => { this.filterOpen = false; });
  }

  build() {
    Column() {
      Row() { Text('‹').fontSize(42).fontColor('#333333').width(48).textAlign(TextAlign.Center).onClick(() => router.back()); Text('校园墙').fontSize(28).fontWeight(FontWeight.Bold).fontColor('#333333').margin({ left: 12 }); Blank().layoutWeight(1); Row() { Image($r('app.media.filter')).width(24).height(24).margin({ right: 14 }).alignSelf(ItemAlign.Center).accessibilityText(this.filterOpen ? '收起筛选' : '展开筛选').onClick(() => this.toggleFilter()); Image($r('app.media.search')).width(24).height(24).margin({ right: 18 }).onClick(() => { animateTo({ duration: 260, curve: Curve.EaseInOut }, () => { this.searching = true; }); }); }.height(48).alignItems(VerticalAlign.Center); Image(this.avatarUrl || $r('app.media.ic_default_avatar')).width(44).height(44).borderRadius(22).objectFit(ImageFit.Cover).alignSelf(ItemAlign.Center); }.width('100%').height(96).alignItems(VerticalAlign.Center).padding({ left: 14, right: 24 }).backgroundColor('#F5F6F8');
      if (this.filterOpen) {
        Column() {
          Text('选择学院范围').fontSize(18).fontWeight(FontWeight.Bold).fontColor('#555555').width('100%').margin({ bottom: 8 });
          Row() {
            ForEach(['同学院', '不同学院', '全部'], (item: string) => {
              Text(item).fontSize(18).fontColor(this.pendingCollegeFilter === item ? '#20C894' : '#777777')
                .backgroundColor(this.pendingCollegeFilter === item ? '#E7F8F2' : '#F5F5F5').borderRadius(20)
                .padding({ left: 18, right: 18, top: 9, bottom: 9 }).margin({ right: 10 })
                .onClick(() => { this.pendingCollegeFilter = item; });
            })
          }.width('100%');
          Row() {
            Text('取消').fontSize(17).fontColor('#999999').layoutWeight(1).textAlign(TextAlign.Start)
              .onClick(() => { this.closeFilter(); });
            Text('确定').fontSize(17).fontColor('#20C894').textAlign(TextAlign.End).onClick(() => {
              this.activeCollegeFilter = this.pendingCollegeFilter;
              this.closeFilter();
            });
          }.width('100%').margin({ top: 12 });
        }.width('92%').padding(16).backgroundColor(Color.White).borderRadius(16).margin({ bottom: 12 })
          .transition(campusFilterTransition())
          .gesture(TapGesture().onAction(() => this.closeFilter()));
      }
      if (this.searching) { Row() { Text('⌕').fontSize(30).fontColor('#555555'); TextInput({ placeholder: '搜索当前板块', text: this.query }).layoutWeight(1).fontSize(20).onChange((value: string) => { this.query = value; }); Text('×').fontSize(32).fontColor('#777777').onClick(() => { this.query = ''; animateTo({ duration: 260, curve: Curve.EaseInOut }, () => { this.searching = false; }); }); }.width('92%').height(58).padding({ left: 16, right: 14 }).backgroundColor(Color.White).borderRadius(30).margin({ bottom: 12 }); }
      Refresh({ refreshing: this.refreshing }) {
      List({ scroller: this.listScroller }) {
        if (this.loading) { ListItem() { Text('加载中…').fontSize(18).fontColor('#999999').margin({ top: 36 }); } }
        else if (this.visiblePosts().length === 0) { ListItem() { Text('暂无符合条件的校园墙信息').fontSize(18).fontColor('#999999').margin({ top: 36 }); } }
        else { ForEach(this.visiblePosts(), (post: CampusWallPost) => ListItem() { Column() {
          Row() { if (post.avatarUrl) { Image(post.avatarUrl).width(42).height(42).borderRadius(21).objectFit(ImageFit.Cover).margin({ right: 12 }); } else { Image($r('app.media.ic_default_avatar')).width(42).height(42).borderRadius(21).objectFit(ImageFit.Cover).margin({ right: 12 }); } Column() { Text(post.displayName || post.realName || '同学').fontSize(17).fontWeight(FontWeight.Bold).fontColor('#655C86').maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }); Text(post.college || post.major || '').fontSize(12).fontColor('#888888').margin({ top: 2 }).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }); }.alignItems(HorizontalAlign.Start).layoutWeight(1); Text((post.replyCount || 0) > 0 ? `${post.replyCount} 个回复` : '暂无回复').fontSize(13).fontColor('#777777').backgroundColor('#F1F2F4').borderRadius(20).padding({ left: 13, right: 13, top: 6, bottom: 6 }); }.width('100%');
          if (post.title) { CampusRichText({ content: post.title, fontSize: 18, textColor: '#222222', baseBold: true, lineHeight: 26 }); }
          CampusRichText({ content: formatMentionText(post.content || '', post.mentionUsers), fontSize: 15, textColor: '#333333', lineHeight: 24 }); if (post.images && post.images.length > 0) { CommunityPostImagePreview({ images: post.images }).margin({ top: 12 }); }
          Text(campusWallRelativeTime(post.createdAt)).fontSize(13).fontColor('#AAAAAA').margin({ top: 8 });
          Flex({ wrap: FlexWrap.Wrap }) {
            ForEach(WALL_REACTIONS, (option: WallReactionOption) => {
              if (this.reactionCount(post, option.type) > 0) {
                Text(`${option.emoji} ${this.reactionCount(post, option.type)}`).fontSize(14).fontColor('#655C86')
                  .padding({ left: 9, right: 9, top: 4, bottom: 4 }).backgroundColor('#ECF8F4')
                  .borderRadius(18).margin({ right: 7, top: 8 })
              }
            }, (option: WallReactionOption) => option.type)
          }.width('100%')
        }.width('100%').padding({ left: 20, right: 20, top: 14, bottom: 16 }).backgroundColor(Color.White).border({ width: { bottom: 1 }, color: '#EEEEEE' }).onClick(() => this.openDetail(post.id || 0)); }, (post: CampusWallPost) => `${post.id || post.createdAt || post.content}`); }
        if (!this.loading && this.posts.length > 0) { ListItem() { Row() { if (this.loadingMore) { LoadingProgress().width(22).height(22).color('#20C894'); Text('正在加载更多…').fontSize(15).fontColor('#888888').margin({ left: 8 }); } else if (!this.hasMore) { Text('已经到底了').fontSize(15).fontColor('#AAAAAA'); } }.width('100%').height(54).justifyContent(FlexAlign.Center); } }
      }.width('100%').layoutWeight(1).backgroundColor('#F5F6F8').onReachEnd(() => this.loadMore());
      }.width('100%').layoutWeight(1).onRefreshing((): void => { this.refreshList(); });
      Row() { Image(this.avatarUrl || $r('app.media.ic_default_avatar')).width(42).height(42).borderRadius(21).margin({ right: 12 }); Text('分享新鲜事...').fontSize(19).fontWeight(FontWeight.Bold).fontColor('#999999').layoutWeight(1); Text('+').fontSize(32).fontColor(Color.White).width(58).height(58).textAlign(TextAlign.Center).backgroundColor('#20C894').borderRadius(29); }.width('88%').height(76).padding({ left: 18, right: 14 }).backgroundColor(Color.White).borderRadius(38).shadow({ radius: 12, color: '#33000000', offsetY: 3 }).margin({ bottom: 18 }).onClick(() => this.openPublish());
    }.width('100%').height('100%').backgroundColor('#F5F6F8');
  }
}




