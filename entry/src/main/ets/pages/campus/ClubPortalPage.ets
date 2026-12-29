import { ClubSpacePanel } from '../../components/ClubSpacePanel';
import { AppStorage } from '../../store/AppStorage';
import { common, Want } from '@kit.AbilityKit';
import { promptAction } from '@kit.ArkUI';
import { scanBarcode, scanCore } from '@kit.ScanKit';
import abilityAccessCtrl from '@ohos.abilityAccessCtrl';
import { CampusHomeApi, Club, CLUB_SITE } from '../../net/CampusHomeApi';
import { ClubApplication, ClubCreatePayload, ClubReview, ClubSpaceApi } from '../../net/ClubSpaceApi';
import { CampusToolHeader } from '../../components/CampusToolHeader';
import { RouterUtil } from '../../utils/RouterUtil';

@Entry
@Component
struct ClubPortalPage {
  @State private keyword: string = '';
  @State private type: number = 0;
  @State private level: number = 0;
  @State private clubs: Club[] = [];
  @State private detail?: Club = undefined;
  @State private loading: boolean = false;
  @State private message: string = '';
  @State private followed: number[] = [];
  @State private showFollowed: boolean = false;
  @State private portalTab: number = 0;
  @State private mineClubs: Club[] = [];
  @State private applications: ClubApplication[] = [];
  @State private showCreate: boolean = false;
  @State private createName: string = '';
  @State private createLevel: number = 0;
  @State private createCollege: string = '';
  @State private createDescription: string = '';
  @State private createEvidence: string = '';
  @State private createBusy: boolean = false;
  @State private followBusy: boolean = false;
  @State private followKey: string = '';
  @State private isAdmin: boolean = false;
  @State private reviewKind: 'claims' | 'creations' | 'banners' = 'claims';
  @State private reviews: ClubReview[] = [];
  @State private reviewBusy: boolean = false;
  private followEpoch: number = -1;
  private generation: number = 0;

  aboutToAppear(): void { this.load(); this.loadFollowing(); this.loadPermissions(); }
  aboutToDisappear(): void { this.generation++; }
  onBackPress(): boolean {
    if (!this.detail) return false;
    this.back();
    return true;
  }

  private async loadFollowing(): Promise<void> {
    const storage = AppStorage.getInstance();
    const epoch = storage.getSessionEpoch();
    try {
      const sid = (await storage.getStudentId()).trim();
      if (!sid || !storage.isSessionCurrent(epoch)) return;
      const key = 'clubSpaceFollowing:' + sid;
      const ids = JSON.parse(await storage.getSettingString(key, '[]')) as number[];
      if (!storage.isSessionCurrent(epoch)) return;
      this.followed = Array.isArray(ids) ? ids.filter((id: number) => Number.isSafeInteger(id) && id > 0) : [];
      this.followKey = key;
      this.followEpoch = epoch;
    } catch { this.message = '暂时无法读取本机的社团关注'; }
  }

  private async loadPermissions(): Promise<void> {
    const generation = this.generation;
    try {
      const result = await ClubSpaceApi.permissions();
      if (generation === this.generation) this.isAdmin = result.is_admin === true;
    } catch (_) { if (generation === this.generation) this.isAdmin = false; }
  }

  private async toggleFollow(id: number): Promise<void> {
    const storage = AppStorage.getInstance();
    if (this.followBusy || !this.followKey || !storage.isSessionCurrent(this.followEpoch)) return;
    this.followBusy = true;
    const next = this.followed.includes(id) ? this.followed.filter((value: number) => value !== id) :
      this.followed.concat([id]);
    try {
      await storage.setSettingString(this.followKey, JSON.stringify(next));
      if (storage.isSessionCurrent(this.followEpoch)) this.followed = next;
      try {
        const result = await ClubSpaceApi.followDelta(id, next.includes(id) ? 1 : -1);
        // await 期间可能切号：旧账号的云端计数不能写到新账号页面。
        if (!storage.isSessionCurrent(this.followEpoch)) return;
        if (result.followers !== undefined) {
          const followers = result.followers as number;
          this.clubs = this.clubs.map((item: Club) => item.id === id ? this.withFollowers(item, followers) : item);
          this.mineClubs = this.mineClubs.map((item: Club) => item.id === id ? this.withFollowers(item, followers) : item);
          if (this.detail?.id === id) this.detail = this.withFollowers(this.detail, followers);
        }
      } catch {
        // 本地关注仍然保留。服务端同步失败时不伪造回滚，下一次进入页面会重新尝试。
        this.message = '关注已保存，但云端同步失败，请稍后刷新';
      }
    } catch { this.message = '关注未保存，请重试'; }
    finally { this.followBusy = false; }
  }

  private shownClubs(): Club[] {
    if (this.showFollowed) return this.clubs.filter((item: Club) => this.followed.includes(item.id));
    return this.clubs.slice().sort((a: Club, b: Club) =>
      Number(this.followed.includes(b.id)) - Number(this.followed.includes(a.id)));
  }

  private portalClubs(): Club[] {
    return this.portalTab === 1 ? this.mineClubs : this.shownClubs();
  }

  private portalLabels(): string[] {
    return this.isAdmin ? ['社团广场', '我的社团', '申请记录', '管理员审核'] : ['社团广场', '我的社团', '申请记录'];
  }

  private withFollowers(club: Club, followers: number): Club {
    return {
      id: club.id,
      name: club.name,
      description: club.description,
      cover_image: club.cover_image,
      college_name: club.college_name,
      category_name: club.category_name,
      tag: club.tag,
      members: club.members,
      followers,
      contact: club.contact,
      join_info: club.join_info
    };
  }

  private isPortalEmpty(): boolean {
    if (this.portalTab === 2) return this.applications.length === 0;
    if (this.portalTab === 3) return this.reviews.length === 0;
    return this.portalClubs().length === 0;
  }

  private async load(club?: Club): Promise<void> {
    const generation = ++this.generation;
    this.detail = club;
    this.loading = true;
    this.message = '';
    if (!club) this.clubs = [];
    try {
      if (club) {
        const data = await CampusHomeApi.club(club.id);
        if (generation === this.generation && data.club) this.detail = data.club;
      } else {
        const types = ['all', 'club', 'department', 'interest_group'];
        const levels = ['all', 'school', 'college'];
        const data = await CampusHomeApi.clubs(this.keyword.trim(), types[this.type], levels[this.level]);
        // 畸形信封不能让渲染期 .filter 抛错，也不能伪装成没有找到社团。
        if (generation === this.generation) {
          if (!data || !Array.isArray(data.clubs)) throw new Error('社团数据格式异常，请刷新重试');
          this.clubs = data.clubs;
        }
      }
    } catch (e) {
      if (generation === this.generation) this.message = (e as Error).message || '社团数据加载失败';
    } finally {
      if (generation === this.generation) this.loading = false;
    }
  }

  private withApplicationKind(item: ClubApplication, kind: string): ClubApplication {
    return { id: item.id, club_id: item.club_id, club_name: item.club_name, kind: item.kind || kind,
      status: item.status, created_at: item.created_at, reason: item.reason };
  }

  private async loadPortalTab(): Promise<void> {
    // 从详情返回时无论当前 Tab 是广场、我的社团还是申请记录，都先退出详情态。
    this.detail = undefined;
    if (this.portalTab === 0) return this.load();
    const generation = ++this.generation;
    this.loading = true;
    this.message = '';
    try {
      if (this.portalTab === 1) {
        const clubs = await ClubSpaceApi.mine();
        if (generation !== this.generation) return;
        if (!Array.isArray(clubs)) throw new Error('社团数据格式异常，请刷新重试');
        this.mineClubs = clubs;
      } else if (this.portalTab === 2) {
        // 申请记录包含「负责人申请」和「新社团创建申请」两类，必须都拉取并按 kind 展示。
        const claims = await ClubSpaceApi.applications('claims');
        if (generation !== this.generation) return;
        const creations = await ClubSpaceApi.applications('creations');
        if (generation !== this.generation) return;
        if (!Array.isArray(claims) || !Array.isArray(creations)) {
          throw new Error('申请记录格式异常，请刷新重试');
        }
        const merged: ClubApplication[] = [];
        for (const item of claims) merged.push(this.withApplicationKind(item, 'claims'));
        for (const item of creations) merged.push(this.withApplicationKind(item, 'creations'));
        this.applications = merged;
      } else if (this.portalTab === 3 && this.isAdmin) {
        this.reviews = await ClubSpaceApi.adminReviews(this.reviewKind);
      }
    } catch (e) {
      if (generation === this.generation) this.message = (e as Error).message || '社团记录加载失败';
    } finally {
      if (generation === this.generation) this.loading = false;
    }
  }

  private async reviewAdminItem(item: ClubReview, approve: boolean): Promise<void> {
    if (this.reviewBusy || !this.isAdmin || !item.id) return;
    const kind = this.reviewKind;
    const generation = this.generation;
    this.reviewBusy = true;
    try {
      await ClubSpaceApi.reviewAdmin(kind, item.id, approve, approve ? '通过' : '鸿蒙端管理员审核拒绝');
      if (generation === this.generation) {
        this.reviews = this.reviews.filter((row: ClubReview) => row.id !== item.id);
        promptAction.showToast({ message: approve ? '已通过审核' : '已拒绝审核', duration: 1600 });
      }
    } catch (e) {
      promptAction.showToast({ message: (e as Error).message || '审核操作失败', duration: 2000 });
    } finally { this.reviewBusy = false; }
  }

  @Builder
  private reviewPanel() {
    Column({ space: 10 }) {
      Text('管理员审核').fontSize(18).fontWeight(FontWeight.Bold).fontColor('#704696')
      Select([{ value: '负责人申请' }, { value: '社团创建' }, { value: '轮播预约' }])
        .selected(this.reviewKind === 'claims' ? 0 : (this.reviewKind === 'creations' ? 1 : 2))
        .onSelect((index: number) => {
          this.reviewKind = index === 0 ? 'claims' : (index === 1 ? 'creations' : 'banners');
          this.loadPortalTab();
        })
      if (this.reviewBusy) LoadingProgress().width(28).height(28)
      if (!this.reviewBusy && this.reviews.length === 0) Text('暂无待审核申请').fontSize(14).fontColor('#666')
      ForEach(this.reviews, (item: ClubReview) => {
        Column({ space: 6 }) {
          Text(item.club_name || item.name || item.title || `申请 #${item.id}`)
            .fontSize(16).fontWeight(FontWeight.Bold).width('100%')
          Text([item.title, item.description, item.content, item.evidence, item.reason, item.student_id]
            .filter((value?: string) => !!value).join(' · '))
            .fontSize(13).fontColor('#666').maxLines(4).textOverflow({ overflow: TextOverflow.Ellipsis })
          Row({ space: 8 }) {
            Button('通过').layoutWeight(1).backgroundColor('#27865D').fontColor(Color.White)
              .enabled(!this.reviewBusy).onClick(() => this.reviewAdminItem(item, true))
            Button('拒绝').layoutWeight(1).fontColor('#b42318').enabled(!this.reviewBusy)
              .onClick(() => this.reviewAdminItem(item, false))
          }.width('100%')
        }.width('100%').padding(12).backgroundColor(Color.White).borderRadius(14)
      }, (item: ClubReview) => `${this.reviewKind}-${item.id}`)
    }.width('100%')
  }

  private async createClub(): Promise<void> {
    const name = this.createName.trim();
    const description = this.createDescription.trim();
    const evidence = this.createEvidence.trim();
    if (!name) { promptAction.showToast({ message: '请输入社团或组织名称', duration: 1600 }); return; }
    if (!description && !evidence) {
      promptAction.showToast({ message: '请填写简介或申请说明', duration: 1800 }); return;
    }
    if (this.createLevel === 1 && !this.createCollege.trim()) {
      promptAction.showToast({ message: '院级申请需要填写所属学院', duration: 1800 }); return;
    }
    this.createBusy = true;
    const level: 'college' | 'school' | 'personal' = this.createLevel === 1 ? 'college' :
      this.createLevel === 2 ? 'personal' : 'school';
    try {
      await ClubSpaceApi.create({
        name, level,
        // 切回校级/个人后不能把上次残留的学院名一起提交。
        college_name: level === 'college' ? this.createCollege.trim() : '',
        emoji: '', badge: '', description, evidence, image_url: ''
      });
      this.showCreate = false;
      this.createName = '';
      this.createCollege = '';
      this.createDescription = '';
      this.createEvidence = '';
      promptAction.showToast({ message: '申请已提交，可在申请记录中查看进度', duration: 2200 });
      this.portalTab = 2;
      await this.loadPortalTab();
    } catch (e) {
      promptAction.showToast({ message: (e as Error).message || '申请提交失败，请稍后重试', duration: 2200 });
    } finally { this.createBusy = false; }
  }

  private async scanInvite(): Promise<void> {
    try {
      const context = getContext(this) as common.UIAbilityContext;
      const permission = await abilityAccessCtrl.createAtManager().requestPermissionsFromUser(context, ['ohos.permission.CAMERA']);
      if (!permission.authResults || permission.authResults[0] !== 0) {
        promptAction.showToast({ message: '需要相机权限才能扫码加入社团', duration: 1800 });
        return;
      }
      const result = await scanBarcode.startScanForResult(context, {
        scanTypes: [scanCore.ScanType.QR_CODE], enableMultiMode: false, enableAlbum: true
      });
      const value = (result.originalValue || '').trim();
      if (!value) { promptAction.showToast({ message: '没有读取到二维码', duration: 1600 }); return; }
      this.loading = true;
      const joined = await ClubSpaceApi.redeemInvite(value);
      const name = joined.club_name || '该社团';
      promptAction.showToast({ message: joined.already_member ? `你已是「${name}」成员` : `已加入「${name}」`, duration: 2200 });
      if (joined.club_id && joined.club_id > 0) {
        const found = this.clubs.find((item: Club) => item.id === joined.club_id);
        await this.load(found || { id: joined.club_id, name });
      } else {
        this.portalTab = 1;
        await this.loadPortalTab();
      }
    } catch (e) {
      promptAction.showToast({ message: (e as Error).message || '扫码已取消或邀请二维码无效', duration: 2200 });
    } finally { this.loading = false; }
  }

  private back(): void {
    // 从详情返回的是当前 Tab 的列表，不能固定刷「社团广场」。
    if (this.detail) this.loadPortalTab();
    else RouterUtil.back();
  }

  private openPortal(): void {
    const context = getContext(this) as common.UIAbilityContext;
    const want: Want = { action: 'ohos.want.action.viewData', uri: CLUB_SITE };
    context.startAbility(want).catch(() => { this.message = '暂时无法打开社团门户网页'; });
  }

  @Builder
  private summary(club: Club, full: boolean) {
    Column({ space: 8 }) {
      if (CampusHomeApi.cover(club)) {
        Image(CampusHomeApi.cover(club)).width('100%').height(full ? 170 : 105).objectFit(ImageFit.Cover)
      }
      Text(club.name).fontSize(18).fontWeight(FontWeight.Bold)
      Text([club.college_name, club.category_name || club.tag].filter((s: string | undefined) => !!s).join(' · '))
        .fontSize(13).fontColor('#704696')
      Text(club.description || '暂无简介').fontSize(14).maxLines(full ? 100 : 2)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
      if (full && club.members !== undefined) Text(`成员 ${club.members} 人`).fontSize(14)
      if (full && club.contact) Text('联系方式  ' + club.contact).fontSize(14).copyOption(CopyOptions.LocalDevice)
      if (full && club.join_info) Text('加入方式  ' + club.join_info).fontSize(14).copyOption(CopyOptions.LocalDevice)
    }.alignItems(HorizontalAlign.Start).width('100%').padding(14).backgroundColor($r('sys.color.ohos_id_color_background')).borderRadius(14)
  }

  build() {
    Column() {
      CampusToolHeader({ title: this.detail ? '社团空间' : '社团门户', accent: '#704696',
        back: () => this.back(),
        refresh: () => { if (this.detail) this.load(this.detail); else this.loadPortalTab(); } })
      if (!this.detail) {
        Row({ space: 8 }) {
          ForEach(this.portalLabels(), (label: string, index: number) => {
            Button(label).layoutWeight(1).backgroundColor(this.portalTab === index ? '#704696' : '#eee7f4')
              .fontColor(this.portalTab === index ? Color.White : '#704696')
              .onClick(() => { this.portalTab = index; this.loadPortalTab(); })
          })
        }.padding({ left: 16, right: 16, top: 8 })
        if (this.portalTab === 0) {
        Row({ space: 8 }) {
          TextInput({ placeholder: '搜索社团、部门或小组', text: this.keyword }).layoutWeight(1)
            .onChange((text: string) => { this.keyword = text; }).onSubmit(() => { this.load(); })
          Button('搜索').backgroundColor('#704696').onClick(() => { this.load(); })
        }.padding({ left: 16, right: 16 })
        Row({ space: 10 }) {
          Select([{ value: '全部类型' }, { value: '社团' }, { value: '学生部门' }, { value: '兴趣小组' }])
            .selected(this.type).onSelect((index: number) => { this.type = index; this.load(); })
          Select([{ value: '全部范围' }, { value: '校级' }, { value: '院级' }])
            .selected(this.level).onSelect((index: number) => { this.level = index; this.load(); })
        }.padding(12)
        if (this.followKey) {
          Button(this.showFollowed ? '查看全部社团' : '查看已关注').backgroundColor('#704696')
            .onClick(() => {
              this.showFollowed = !this.showFollowed;
              if (this.showFollowed) { this.keyword = ''; this.type = 0; this.level = 0; this.load(); }
            })
        }
        }
        Row({ space: 8 }) {
          Button('申请新社团').layoutWeight(1).backgroundColor('#704696').onClick(() => { this.showCreate = !this.showCreate; })
          Button('扫码加入').layoutWeight(1).backgroundColor('#704696').onClick(() => this.scanInvite())
        }.padding({ left: 16, right: 16, top: 8 })
        if (this.showCreate) {
          Column({ space: 8 }) {
            Text('申请新的社团').fontSize(18).fontWeight(FontWeight.Bold).fontColor('#704696')
            TextInput({ placeholder: '社团或组织名称', text: this.createName }).onChange((value: string) => { this.createName = value; })
            Select([{ value: '校级' }, { value: '院级' }, { value: '个人' }]).selected(this.createLevel)
              .onSelect((index: number) => { this.createLevel = index; })
            if (this.createLevel === 1) TextInput({ placeholder: '所属学院（院级必填）', text: this.createCollege })
              .onChange((value: string) => { this.createCollege = value; })
            TextInput({ placeholder: '简介', text: this.createDescription }).onChange((value: string) => { this.createDescription = value; })
            TextInput({ placeholder: '申请说明或证明', text: this.createEvidence }).onChange((value: string) => { this.createEvidence = value; })
            Button(this.createBusy ? '提交中…' : '提交申请').width('100%').backgroundColor('#704696')
              .enabled(!this.createBusy).onClick(() => this.createClub())
          }.width('100%').padding(14).backgroundColor(Color.White).borderRadius(14).margin({ left: 16, right: 16, top: 8 })
        }
      }
      Scroll() {
        Column({ space: 12 }) {
          if (this.loading) LoadingProgress().width(36).height(36)
          if (this.message) Text(this.message).fontSize(14)
          if (this.detail) {
            this.summary(this.detail, true)
            if (this.followKey) {
              Button(this.followed.includes(this.detail.id) ? '取消关注' : '关注社团').backgroundColor('#704696')
                .enabled(!this.followBusy).onClick(() => { if (this.detail) this.toggleFollow(this.detail.id); })
            }
            ClubSpacePanel({ clubId: this.detail.id })
            Button('在浏览器打开社团门户').backgroundColor('#704696').onClick(() => this.openPortal())
          } else {
            if (!this.loading && !this.message && this.isPortalEmpty()) {
              Text(this.portalTab === 2 ? '暂无申请记录' : this.portalTab === 3 ? '暂无待审核申请' : this.showFollowed ? '没有符合条件的已关注社团' : '没有找到符合条件的社团')
            }
            ForEach(this.portalTab >= 2 ? [] : this.portalClubs(), (item: Club) => {
              Column() { this.summary(item, false) }.width('100%').onClick(() => { this.load(item); })
            }, (item: Club) => String(item.id))
            if (this.portalTab === 2) {
              ForEach(this.applications, (item: ClubApplication) => {
                Column({ space: 4 }) {
                  Text(item.club_name || `社团申请 #${item.club_id || item.id || ''}`).fontSize(17).fontWeight(FontWeight.Bold)
                  Text(`类型：${item.kind === 'creations' ? '社团创建申请' : '负责人申请'}  状态：${item.status || '未知'}`)
                    .fontSize(14).fontColor('#666')
                  if (item.created_at) Text(item.created_at).fontSize(12).fontColor('#999')
                  if (item.reason) Text(item.reason).fontSize(13).maxLines(3).textOverflow({ overflow: TextOverflow.Ellipsis })
                }.alignItems(HorizontalAlign.Start).width('100%').padding(14).backgroundColor(Color.White).borderRadius(14)
              }, (item: ClubApplication) => `${item.kind || 'claims'}-${item.id || item.club_id || item.created_at || ''}`)
            }
            if (this.portalTab === 3 && this.isAdmin) this.reviewPanel()
            Button('在浏览器打开社团门户').backgroundColor('#704696').onClick(() => this.openPortal())
          }
        }.width('100%').padding(16)
      }.layoutWeight(1).width('100%')
    }.width('100%').height('100%').backgroundColor($r('sys.color.ohos_id_color_sub_background'))
  }
}

