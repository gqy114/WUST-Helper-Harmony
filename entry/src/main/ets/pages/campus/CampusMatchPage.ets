import { animateCampusFilter, campusFilterTransition } from '../../components/CampusFilterTransition';
import router from '@ohos.router';
import { AppStorage } from '../../store/AppStorage';
import { promptAction } from '@kit.ArkUI';
import { CampusWallApi, CampusWallPost, campusWallExtra, campusWallRelativeTime } from '../../net/CampusWallApi';
import { CampusRichText } from '../../components/CampusRichText';
import { formatMentionText } from '../../utils/MentionText';
import { CommunityPostImagePreview } from '../../components/CommunityPostImagePreview';
import { CommunityNavigationStore } from '../../store/CommunityNavigationStore';

@Entry @Component
struct CampusMatchPage {
  @State private posts: CampusWallPost[] = [];
  @State private avatarUrl: string = '';
  @State private loading: boolean = true;
  @State private loadingMore: boolean = false;
  @State private currentPage: number = 1;
  @State private hasMore: boolean = true;
  private readonly pageSize: number = 20;
  // 每次刷新递增；旧的分页/首屏响应只有在代次未变时才允许写回列表和页码。
  private requestGeneration: number = 0;
  private hasLoadedSuccessfully: boolean = false;
  // 只有拿到过有效列表后，返回发布页才复用当前页面。首次加载失败需要允许重试。
  @State private searching: boolean = false;
  @State private query: string = "";
  @State private filterOpen: boolean = false;
  @State private pendingCollegeFilter: string = "全部";
  @State private pendingTeamFilter: string = "全部";
  @State private activeCollegeFilter: string = "全部";
  @State private activeTeamFilter: string = "全部";
  @State private selfCollege: string = "";
  @State private refreshing: boolean = false;
  private listScroller: Scroller = new Scroller();
  private pendingRestoreOffset: number = -1;
  private readonly pageKey: string = 'campus-match';
  private isPageActive: boolean = false;

  private async loadAvatar(): Promise<void> { this.avatarUrl = await AppStorage.getInstance().getAvatarUrl(); }
  aboutToAppear(): void { this.isPageActive = true; this.loadAvatar(); }
  onPageHide(): void { this.isPageActive = false; }
  aboutToDisappear(): void { this.isPageActive = false; }
  onPageShow(): void {
    this.isPageActive = true;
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
      params: { tag: 'team', label: '发布组队信息', returnPageKey: this.pageKey }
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
  private async load(): Promise<void> {
    const generation = ++this.requestGeneration;
    this.hasLoadedSuccessfully = false;
    this.loading = true;
    this.loadingMore = false;
    this.posts = [];
    this.currentPage = 1;
    this.hasMore = true;
    try { this.selfCollege = await AppStorage.getInstance().getCollege(); } catch {}
    if (generation !== this.requestGeneration) return;
    try {
      const firstPage = await CampusWallApi.list(1, 'team');
      if (generation !== this.requestGeneration) return;
      this.posts = firstPage;
      this.hasLoadedSuccessfully = true;
      this.hasMore = firstPage.length >= this.pageSize;
    }
    catch {
      if (generation !== this.requestGeneration) return;
      if (this.isPageActive) promptAction.showToast({ message: '组队信息加载失败', duration: 1500 });
    }
    this.loading = false;
    this.restoreListOffset();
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

  private async loadMore(): Promise<void> {
    if (this.loading || this.loadingMore || !this.hasMore) return;
    const generation = this.requestGeneration;
    this.loadingMore = true;
    const nextPage = this.currentPage + 1;
    try {
      const nextPosts = await CampusWallApi.list(nextPage, 'team');
      if (generation !== this.requestGeneration) return;
      this.posts = this.appendUniquePosts(this.posts, nextPosts);
      this.currentPage = nextPage;
      this.hasMore = nextPosts.length >= this.pageSize;
    } catch {
      if (generation !== this.requestGeneration) return;
      if (this.isPageActive) promptAction.showToast({ message: '加载更多失败', duration: 1200 });
    }
    this.loadingMore = false;
  }

  private matchScore(post: CampusWallPost): number { const q = this.query.trim().toLowerCase(); if (!q) return 1; const text = `${post.title || ""}${post.content || ""}${post.displayName || ""}${post.realName || ""}${post.college || ""}`.toLowerCase(); let score = 0; for (let i = 0; i < q.length; i++) { if (text.includes(q.charAt(i))) score++; } return score; }
  private async toggleLike(post: CampusWallPost): Promise<void> {
    if (!post.id) return;
    try {
      const added = await CampusWallApi.toggleReaction(post.id);
      post.likeCount = Math.max(0, (post.likeCount || 0) + (added ? 1 : -1));
      this.posts = this.posts.slice();
    } catch { if (this.isPageActive) promptAction.showToast({ message: '操作失败，请稍后重试', duration: 1200 }); }
  }
  private filterMatch(post: CampusWallPost): boolean {
    const teamOk: boolean = this.activeTeamFilter === '全部' || this.teamLabel(post) === this.activeTeamFilter;
    const same: boolean = this.selfCollege.length > 0 && (post.college || '').includes(this.selfCollege);
    const collegeOk: boolean = this.activeCollegeFilter === '全部' || (this.activeCollegeFilter === '同学院' ? same : !same);
    return teamOk && collegeOk;
  }
  private teamLabel(post: CampusWallPost): string {
    const value = (campusWallExtra(post).type || post.noticeType || post.type || post.category || '').toLowerCase();
    return value === 'member' || value.indexOf('队伍') >= 0 || value.indexOf('join') >= 0 ? '找队伍' : '找队友';
  }

  private toggleFilter(): void {
    if (this.filterOpen) {
      this.closeFilter();
      return;
    }
    this.pendingCollegeFilter = this.activeCollegeFilter;
    this.pendingTeamFilter = this.activeTeamFilter;
    animateCampusFilter(() => { this.filterOpen = true; });
  }

  private closeFilter(): void {
    animateCampusFilter(() => { this.filterOpen = false; });
  }

  build() {
    Column() {
      Row() {
        Text('‹').fontSize(42).fontColor('#333333').width(48).textAlign(TextAlign.Center)
          .onClick(() => router.back());
        Text('竞赛组队').fontSize(26).fontWeight(FontWeight.Bold).fontColor('#333333').margin({ left: 12 });
        Blank().layoutWeight(1); Row() { Image($r('app.media.filter')).width(24).height(24).margin({ right: 14 }).accessibilityText(this.filterOpen ? '收起筛选' : '展开筛选').onClick(() => this.toggleFilter()); Image($r('app.media.search')).width(24).height(24).margin({ right: 18 }).onClick(() => { animateTo({ duration: 260, curve: Curve.EaseInOut }, () => { this.searching = true; }); }); }.height(48).alignItems(VerticalAlign.Center); Image(this.avatarUrl || $r('app.media.ic_default_avatar')).width(44).height(44).borderRadius(22).objectFit(ImageFit.Cover);
      }.width('100%').height(96).alignItems(VerticalAlign.Center).padding({ left: 14, right: 24 }).backgroundColor('#F5F6F8');
      if (this.filterOpen) {
        Column() {
          Row() { Text('学院').fontSize(16).fontColor('#777777').width(52); ForEach(['同学院', '不同学院', '全部'], (item: string) => { Text(item).fontSize(16).fontColor(this.pendingCollegeFilter === item ? '#20C894' : '#777777').backgroundColor(this.pendingCollegeFilter === item ? '#E7F8F2' : '#F5F5F5').borderRadius(18).padding({ left: 10, right: 10, top: 8, bottom: 8 }).margin({ right: 8 }).onClick(() => { this.pendingCollegeFilter = item; }); }) }.width('100%');
          Row() { Text('类型').fontSize(16).fontColor('#777777').width(52); ForEach(['找队友', '找队伍', '全部'], (item: string) => { Text(item).fontSize(16).fontColor(this.pendingTeamFilter === item ? '#20C894' : '#777777').backgroundColor(this.pendingTeamFilter === item ? '#E7F8F2' : '#F5F5F5').borderRadius(18).padding({ left: 10, right: 10, top: 8, bottom: 8 }).margin({ right: 8 }).onClick(() => { this.pendingTeamFilter = item; }); }) }.width('100%').margin({ top: 8 });
          Row() { Text('取消').fontSize(17).fontColor('#999999').layoutWeight(1).onClick(() => { this.closeFilter(); }); Text('确定').fontSize(17).fontColor('#20C894').textAlign(TextAlign.End).onClick(() => { this.activeCollegeFilter = this.pendingCollegeFilter; this.activeTeamFilter = this.pendingTeamFilter; this.closeFilter(); }); }.width('100%').margin({ top: 12 });
        }.width('92%').padding(16).backgroundColor(Color.White).borderRadius(16).margin({ bottom: 12 }).transition(campusFilterTransition());
      }
      if (this.searching) {
        Row() { Text('⌕').fontSize(30).fontColor('#555555'); TextInput({ placeholder: '搜索当前板块', text: this.query }).layoutWeight(1).fontSize(20).onChange((value: string) => { this.query = value; }); Text('×').fontSize(32).fontColor('#777777').onClick(() => { this.query = ''; animateTo({ duration: 260, curve: Curve.EaseInOut }, () => { this.searching = false; }); }); }.width('92%').height(58).padding({ left: 16, right: 14 }).backgroundColor(Color.White).borderRadius(30).margin({ bottom: 12 });
      }
      Refresh({ refreshing: this.refreshing }) {
        List({ scroller: this.listScroller }) {
          if (this.loading) {
            ListItem() { Text('加载中…').fontSize(18).fontColor('#999999').width('100%').textAlign(TextAlign.Center).margin({ top: 36 }); }
          } else if (this.posts.filter((post: CampusWallPost) => this.filterMatch(post) && this.matchScore(post) > 0).length === 0) {
            ListItem() { Text('暂无组队信息').fontSize(18).fontColor('#999999').width('100%').textAlign(TextAlign.Center).margin({ top: 36 }); }
          } else {
            ForEach(this.posts.filter((post: CampusWallPost) => this.filterMatch(post) && this.matchScore(post) > 0).sort((a: CampusWallPost, b: CampusWallPost) => this.matchScore(b) - this.matchScore(a)), (post: CampusWallPost) => {
              ListItem() { Column() {
                Row() {
                  if (post.avatarUrl) { Image(post.avatarUrl).width(42).height(42).borderRadius(21).objectFit(ImageFit.Cover).margin({ right: 12 }); } else { Image($r('app.media.ic_default_avatar')).width(42).height(42).borderRadius(21).objectFit(ImageFit.Cover).margin({ right: 12 }); }
                  Column() {
                    Text(post.displayName || post.realName || '同学').fontSize(17).fontWeight(FontWeight.Bold).fontColor('#655C86').maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis });
                    Text(post.college || post.major || '').fontSize(12).fontColor('#888888').margin({ top: 2 }).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis });
                  }.alignItems(HorizontalAlign.Start).layoutWeight(1);
                  Column() { Text(this.teamLabel(post)).fontSize(16).fontWeight(FontWeight.Bold).fontColor('#2D6E9F').backgroundColor('#E7F4FF').borderRadius(22).padding({ left: 16, right: 16, top: 8, bottom: 8 }); Text((post.replyCount || 0) > 0 ? `${post.replyCount} 条回复` : '等待回应').fontSize(13).fontColor('#777777').backgroundColor('#F1F2F4').borderRadius(20).padding({ left: 13, right: 13, top: 6, bottom: 6 }).margin({ top: 6 }); }.alignItems(HorizontalAlign.End);
                }.width('100%');
                if (post.title) { CampusRichText({ content: post.title, fontSize: 18, textColor: '#222222', baseBold: true, lineHeight: 26 }); }
                CampusRichText({ content: formatMentionText(post.content || '', post.mentionUsers), fontSize: 15, textColor: '#333333', lineHeight: 24 });
                if (post.images && post.images.length > 0) { CommunityPostImagePreview({ images: post.images }).margin({ top: 12 }); }
                Text(campusWallRelativeTime(post.createdAt)).fontSize(16).fontColor('#AAAAAA').margin({ top: 18 });
              }.width('100%').padding({ left: 20, right: 20, top: 14, bottom: 16 }).backgroundColor(Color.White).border({ width: { bottom: 1 }, color: '#EEEEEE' }).onClick(() => this.openDetail(post.id || 0)); }
            }, (post: CampusWallPost) => `${post.id || post.createdAt || post.content}`);
          }
          if (!this.loading && this.posts.length > 0) { ListItem() { Row() { if (this.loadingMore) { LoadingProgress().width(22).height(22).color('#20C894'); Text('正在加载更多…').fontSize(15).fontColor('#888888').margin({ left: 8 }); } else if (!this.hasMore) { Text('已经到底了').fontSize(15).fontColor('#AAAAAA'); } }.width('100%').height(54).justifyContent(FlexAlign.Center); } }
        }.width('100%').layoutWeight(1).backgroundColor('#F5F6F7').onReachEnd(() => this.loadMore());
      }.width('100%').layoutWeight(1).onRefreshing((): void => { this.refreshList(); });
      Row() { Image(this.avatarUrl || $r('app.media.ic_default_avatar')).width(42).height(42).borderRadius(21).margin({ right: 12 }); Text('发布组队信息...').fontSize(19).fontWeight(FontWeight.Bold).fontColor('#999999').layoutWeight(1); Text('+').fontSize(32).onClick(() => this.openPublish()).fontColor(Color.White).width(58).height(58).textAlign(TextAlign.Center).backgroundColor('#20C894').borderRadius(29); }.width('88%').height(76).padding({ left: 18, right: 14 }).backgroundColor(Color.White).borderRadius(38).shadow({ radius: 12, color: '#33000000', offsetY: 3 }).margin({ bottom: 18 });
    }.width('100%').height('100%').backgroundColor('#F5F6F7');
  }
}





