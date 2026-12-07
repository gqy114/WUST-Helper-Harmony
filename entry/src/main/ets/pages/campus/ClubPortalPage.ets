import { router } from '@kit.ArkUI';
import { common, Want } from '@kit.AbilityKit';
import { CampusHomeApi, Club, CLUB_SITE } from '../../net/CampusHomeApi';
import { CampusToolHeader } from '../../components/CampusToolHeader';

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
  private generation: number = 0;

  aboutToAppear(): void { this.load(); }
  aboutToDisappear(): void { this.generation++; }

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
        if (generation === this.generation) this.clubs = data.clubs ?? [];
      }
    } catch (e) {
      if (generation === this.generation) this.message = (e as Error).message || '社团数据加载失败';
    } finally {
      if (generation === this.generation) this.loading = false;
    }
  }

  private back(): void {
    if (this.detail) this.load();
    else router.back();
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
      CampusToolHeader({ title: this.detail ? '社团详情' : '社团门户', accent: '#704696',
        back: () => this.back(), refresh: () => { this.load(this.detail); } })
      if (!this.detail) {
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
      }
      Scroll() {
        Column({ space: 12 }) {
          if (this.loading) LoadingProgress().width(36).height(36)
          if (this.message) Text(this.message).fontSize(14)
          if (this.detail) {
            this.summary(this.detail, true)
            Button('在浏览器打开社团门户').backgroundColor('#704696').onClick(() => this.openPortal())
          } else {
            if (!this.loading && !this.message && this.clubs.length === 0) Text('没有找到符合条件的社团')
            ForEach(this.clubs, (item: Club) => {
              Column() { this.summary(item, false) }.width('100%').onClick(() => { this.load(item); })
            }, (item: Club) => String(item.id))
            Button('在浏览器打开社团门户').backgroundColor('#704696').onClick(() => this.openPortal())
          }
        }.width('100%').padding(16)
      }.layoutWeight(1).width('100%')
    }.width('100%').height('100%').backgroundColor($r('sys.color.ohos_id_color_sub_background'))
  }
}
