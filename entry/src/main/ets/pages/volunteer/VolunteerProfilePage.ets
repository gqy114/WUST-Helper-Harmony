import router from '@ohos.router';
import { promptAction } from '@kit.ArkUI';
import { AppStorage } from '../../store/AppStorage';
import { VolunteerProfileApi } from '../../net/VolunteerProfileApi';
import {
  CAMPUS_NAMES,
  VolunteerOption,
  VolunteerProfile,
  VolunteerProfileDraft,
  VolunteerProfileOptions,
  buildProfileSavePlan,
  campusName,
  draftFromProfile,
  optionIndex,
  optionName,
  valueNumber,
  valueText
} from '../../model/VolunteerProfileModel';

/**
 * 志愿系统个人信息页。
 *
 * 对齐 Android 端 VolunteerProfileActivity：覆盖基本资料、住宿信息与志愿服务资料，
 * 修改后只提交变化字段。入口在志愿工时顶部姓名/学号区域。
 */
@Component
struct VolunteerReadRow {
  label: string = '';
  @Prop value: string = '';

  build() {
    Row() {
      Text(this.label).fontSize(15).fontColor('#888888').width(96)
      Text(this.value.length > 0 ? this.value : '—').fontSize(15).fontColor('#444444').layoutWeight(1)
    }.width('100%').padding({ top: 13, bottom: 13 }).alignItems(VerticalAlign.Top)
  }
}

@Component
struct VolunteerInputRow {
  label: string = '';
  inputType: InputType = InputType.Normal;
  @Prop value: string = '';
  onValueChange: (value: string) => void = () => {};

  build() {
    Row() {
      Text(this.label).fontSize(15).fontColor('#888888').width(96)
      TextInput({ text: this.value, placeholder: '请输入' }).fontSize(15).fontColor('#333333')
        .type(this.inputType).enableAutoFill(false).layoutWeight(1).height(46)
        .backgroundColor(Color.Transparent).padding({ left: 0, right: 0 })
        .onChange((value: string) => { this.onValueChange(value); })
    }.width('100%').padding({ top: 2, bottom: 2 }).alignItems(VerticalAlign.Center)
  }
}

@Component
struct VolunteerSelectRow {
  label: string = '';
  @Prop value: string = '';
  @Prop options: SelectOption[] = [];
  @Prop selectedIndex: number = -1;
  @Prop selectEnabled: boolean = true;
  onPick: (index: number) => void = (index: number) => {};

  build() {
    Row() {
      Text(this.label).fontSize(15).fontColor('#888888').width(96)
      Select(this.options).value(this.value).selected(Math.max(0, this.selectedIndex)).font({ size: 15 })
        .fontColor('#333333').layoutWeight(1).height(44).backgroundColor('#F7F8F9').borderRadius(8)
        .enabled(this.selectEnabled)
        .onSelect((index: number) => { this.onPick(index); })
    }.width('100%').padding({ top: 4, bottom: 4 }).alignItems(VerticalAlign.Center)
  }
}

@Entry
@Component
struct VolunteerProfilePage {
  @State private loading: boolean = true;
  @State private hasProfile: boolean = false;
  @State private saving: boolean = false;
  @State private errorMsg: string = '';
  @State private loadingCities: boolean = false;
  @State private loadingBuildings: boolean = false;

  // 基本信息（只读）
  @State private studentName: string = '';
  @State private studentNum: string = '';
  @State private level: string = '';
  @State private collegeName: string = '';
  @State private className: string = '';

  // 个人资料
  @State private idCardNumber: string = '';
  @State private phone: string = '';
  @State private qqNum: string = '';
  @State private nativePlace: string = '';
  @State private nationId: number = 0;
  @State private nationName: string = '';
  @State private politicalOutlook: number = 0;
  @State private politicalOutlookName: string = '';

  // 住宿信息
  @State private campus: number = 0;
  @State private dormitoryBuilding: number = 0;
  @State private dormitoryBuildingName: string = '';
  @State private dormitoryLayer: string = '';
  @State private dormitoryHouseNum: string = '';

  // 志愿服务资料
  @State private provinceId: number = 0;
  @State private provinceName: string = '';
  @State private cityId: number = 0;
  @State private cityName: string = '';
  @State private registeredVolunteerNum: string = '';
  @State private professionalExpertise: string = '';
  @State private hobbiesAndSkills: string = '';
  @State private serverIntention: number[] = [];

  // 下拉选项
  @State private nations: VolunteerOption[] = [];
  @State private politicalOutlooks: VolunteerOption[] = [];
  @State private provinces: VolunteerOption[] = [];
  @State private serverIntentions: VolunteerOption[] = [];
  @State private cities: VolunteerOption[] = [];
  @State private buildings: VolunteerOption[] = [];

  private profile: VolunteerProfile = {};
  private sessionEpoch: number = 0;
  private studentId: string = '';
  private cityRequest: number = 0;
  private buildingRequest: number = 0;

  aboutToAppear(): void {
    this.load();
  }

  private async stillCurrent(epoch: number, sid: string): Promise<boolean> {
    const storage = AppStorage.getInstance();
    if (storage.getSessionEpoch() !== epoch) return false;
    return (await storage.getStudentId()).trim() === sid;
  }

  private applyProfile(profile: VolunteerProfile): void {
    this.studentName = valueText(profile.studentName);
    this.studentNum = valueText(profile.studentNum);
    this.level = valueText(profile.level);
    this.collegeName = valueText(profile.collegeName);
    this.className = valueText(profile.className);
    this.idCardNumber = valueText(profile.idCardNumber);
    this.phone = valueText(profile.phone);
    this.qqNum = valueText(profile.qqNum);
    this.nativePlace = valueText(profile.nativePlace);
    this.nationId = valueNumber(profile.nationId);
    this.nationName = valueText(profile.nationName);
    this.politicalOutlook = valueNumber(profile.politicalOutlook);
    this.politicalOutlookName = valueText(profile.politicalOutlookName);
    this.campus = valueNumber(profile.campus);
    this.dormitoryBuilding = valueNumber(profile.dormitoryBuilding);
    this.dormitoryBuildingName = valueText(profile.buildingName);
    this.dormitoryLayer = valueText(profile.dormitoryLayer);
    this.dormitoryHouseNum = valueText(profile.dormitoryHouseNum);
    this.provinceId = valueNumber(profile.provinceId);
    this.provinceName = valueText(profile.provinceName);
    this.cityId = valueNumber(profile.cityId);
    this.cityName = valueText(profile.cityName);
    this.registeredVolunteerNum = valueText(profile.registeredVolunteerNum);
    this.professionalExpertise = valueText(profile.professionalExpertise);
    this.hobbiesAndSkills = valueText(profile.hobbiesAndSkills);
    this.serverIntention = draftFromProfile(profile).serverIntention;
  }

  private applyOptions(options: VolunteerProfileOptions): void {
    this.nations = options.nations;
    this.politicalOutlooks = options.politicalOutlook;
    this.provinces = options.provinces;
    this.serverIntentions = options.serverIntention;
    this.cities = options.cities;
    this.buildings = options.buildings;
    this.nationName = this.nationName || this.nameForId(this.nations, this.nationId);
    this.politicalOutlookName = this.politicalOutlookName || this.nameForId(this.politicalOutlooks, this.politicalOutlook);
    this.dormitoryBuildingName = this.dormitoryBuildingName || this.nameForId(this.buildings, this.dormitoryBuilding);
    this.provinceName = this.provinceName || this.nameForId(this.provinces, this.provinceId);
    this.cityName = this.cityName || this.nameForId(this.cities, this.cityId);
    this.loadingCities = false;
    this.loadingBuildings = false;
  }

  private nameForId(options: VolunteerOption[], id: number): string {
    const option = options[optionIndex(options, id)];
    return option ? optionName(option) : '';
  }

  private async load(): Promise<void> {
    if (this.saving) return;
    const storage = AppStorage.getInstance();
    this.sessionEpoch = storage.getSessionEpoch();
    this.loading = true;
    this.errorMsg = '';
    let sid: string = '';
    try {
      sid = (await storage.getStudentId()).trim();
      if (!(await this.stillCurrent(this.sessionEpoch, sid))) return;
      this.studentId = sid;
      const data = await VolunteerProfileApi.load();
      if (!(await this.stillCurrent(this.sessionEpoch, sid))) return;
      this.profile = data.profile;
      this.applyProfile(data.profile);
      this.applyOptions(data.options);
      this.hasProfile = true;
    } catch (error) {
      // 会话已切换时不改写页面状态；无论哪种情况都要结束 loading，避免页面卡死。
      if (storage.getSessionEpoch() === this.sessionEpoch) {
        this.errorMsg = error instanceof Error ? error.message : '志愿资料加载失败';
      }
    } finally {
      this.loading = false;
    }
  }

  private draft(): VolunteerProfileDraft {
    return {
      idCardNumber: this.idCardNumber,
      phone: this.phone,
      qqNum: this.qqNum,
      nativePlace: this.nativePlace,
      nationId: this.nationId,
      politicalOutlook: this.politicalOutlook,
      campus: this.campus,
      dormitoryBuilding: this.dormitoryBuilding,
      dormitoryLayer: this.dormitoryLayer,
      dormitoryHouseNum: this.dormitoryHouseNum,
      provinceId: this.provinceId,
      cityId: this.cityId,
      registeredVolunteerNum: this.registeredVolunteerNum,
      professionalExpertise: this.professionalExpertise,
      hobbiesAndSkills: this.hobbiesAndSkills,
      serverIntention: this.serverIntention.slice()
    };
  }

  private async save(): Promise<void> {
    if (this.saving || this.loading || !this.hasProfile) return;
    const plan = buildProfileSavePlan(this.profile, this.draft());
    if (plan.error.length > 0) {
      promptAction.showToast({ message: plan.error, duration: 1800 });
      return;
    }
    const epoch: number = this.sessionEpoch;
    const sid: string = this.studentId;
    this.saving = true;
    try {
      await VolunteerProfileApi.update(plan.changes);
      if (!(await this.stillCurrent(epoch, sid))) return;
      promptAction.showToast({ message: '保存成功', duration: 1200 });
      router.back();
    } catch (error) {
      if (!(await this.stillCurrent(epoch, sid))) return;
      promptAction.showToast({
        message: error instanceof Error ? error.message : '志愿资料保存失败',
        duration: 2000
      });
    } finally {
      this.saving = false;
    }
  }

  private async changeCampus(campus: number): Promise<void> {
    if (this.campus === campus) return;
    this.campus = campus;
    this.dormitoryBuilding = 0;
    this.dormitoryBuildingName = '';
    // 旧楼层/门牌号属于原校区的宿舍楼，保留会被提交到新校区。
    this.dormitoryLayer = '';
    this.dormitoryHouseNum = '';
    this.buildings = [];
    const request: number = ++this.buildingRequest;
    if (campus <= 0) {
      this.loadingBuildings = false;
      return;
    }
    this.loadingBuildings = true;
    try {
      const list: VolunteerOption[] = await VolunteerProfileApi.buildings(campus);
      if (request !== this.buildingRequest || this.campus !== campus) return;
      if (!(await this.stillCurrent(this.sessionEpoch, this.studentId))) return;
      this.buildings = list;
    } catch (error) {
      if (request !== this.buildingRequest || this.campus !== campus) return;
      promptAction.showToast({
        message: error instanceof Error ? error.message : '宿舍楼选项加载失败',
        duration: 1800
      });
    } finally {
      if (request === this.buildingRequest) this.loadingBuildings = false;
    }
  }

  private async changeProvince(province: VolunteerOption | undefined): Promise<void> {
    const id: number = province ? valueNumber(province.id) : 0;
    if (this.provinceId === id) return;
    this.provinceId = id;
    this.provinceName = province ? optionName(province) : '';
    this.cityId = 0;
    this.cityName = '';
    this.cities = [];
    const request: number = ++this.cityRequest;
    if (id <= 0) {
      this.loadingCities = false;
      return;
    }
    this.loadingCities = true;
    try {
      const list: VolunteerOption[] = await VolunteerProfileApi.cities(id);
      if (request !== this.cityRequest || this.provinceId !== id) return;
      if (!(await this.stillCurrent(this.sessionEpoch, this.studentId))) return;
      this.cities = list;
    } catch (error) {
      if (request !== this.cityRequest || this.provinceId !== id) return;
      promptAction.showToast({
        message: error instanceof Error ? error.message : '城市选项加载失败',
        duration: 1800
      });
    } finally {
      if (request === this.cityRequest) this.loadingCities = false;
    }
  }

  private toggleServerIntention(id: number): void {
    if (id <= 0) return;
    const next: number[] = this.serverIntention.slice();
    const at: number = next.indexOf(id);
    if (at >= 0) next.splice(at, 1);
    else next.push(id);
    this.serverIntention = next;
  }

  private hasServerIntention(id: number): boolean {
    return this.serverIntention.indexOf(id) >= 0;
  }

  build() {
    Column() {
      Row() {
        Text('‹').fontSize(36).fontColor(Color.White).width(34).height(44).textAlign(TextAlign.Center)
          .onClick(() => { if (!this.saving) router.back(); })
        Text('个人信息').fontSize(20).fontWeight(FontWeight.Bold).fontColor(Color.White)
          .layoutWeight(1).margin({ left: 6 })
        if (this.loading) {
          LoadingProgress().width(22).height(22).color(Color.White)
        } else {
          Text(this.saving ? '保存中…' : '保存').fontSize(17).fontWeight(FontWeight.Bold)
            .fontColor(this.hasProfile ? Color.White : '#99FFFFFF').padding({ left: 10, right: 4, top: 8, bottom: 8 })
            .onClick(() => { this.save(); })
        }
      }.width('100%').height(56).padding({ left: 10, right: 12 }).alignItems(VerticalAlign.Center)
        .backgroundColor('#20C894')

      if (this.loading && !this.hasProfile) {
        Column() {
          LoadingProgress().width(36).height(36).color('#20C894')
          Text('正在加载个人信息…').fontSize(15).fontColor('#888888').margin({ top: 12 })
        }.width('100%').layoutWeight(1).justifyContent(FlexAlign.Center)
      } else if (!this.hasProfile && this.errorMsg.length > 0) {
        Column() {
          Text(this.errorMsg).fontSize(15).fontColor('#C0563D').textAlign(TextAlign.Center)
            .width('86%').margin({ bottom: 14 })
          Button('重新加载').height(40).fontSize(15).fontColor(Color.White).backgroundColor('#20C894')
            .borderRadius(20).onClick(() => { this.load(); })
        }.width('100%').layoutWeight(1).justifyContent(FlexAlign.Center)
      } else {
        Scroll() {
          Column() {
            Column() {
              Text('基本信息').fontSize(17).fontWeight(FontWeight.Bold).fontColor('#333333')
                .width('100%').margin({ top: 4, bottom: 8 })
              VolunteerReadRow({ label: '姓名', value: this.studentName })
              Divider().color('#F0F0F0').strokeWidth(1)
              VolunteerReadRow({ label: '学号', value: this.studentNum })
              Divider().color('#F0F0F0').strokeWidth(1)
              VolunteerReadRow({ label: '届别', value: this.level })
              Divider().color('#F0F0F0').strokeWidth(1)
              VolunteerReadRow({ label: '学院', value: this.collegeName })
              Divider().color('#F0F0F0').strokeWidth(1)
              VolunteerReadRow({ label: '班级', value: this.className })
            }.width('100%').padding({ left: 18, right: 18, top: 16, bottom: 12 })
              .backgroundColor(Color.White).borderRadius(14)

            Column() {
              Text('个人资料').fontSize(17).fontWeight(FontWeight.Bold).fontColor('#333333')
                .width('100%').margin({ top: 4, bottom: 8 })
              VolunteerInputRow({
                label: '身份证号', value: this.idCardNumber, inputType: InputType.Normal,
                onValueChange: (value: string) => { this.idCardNumber = value; }
              })
              Divider().color('#F0F0F0').strokeWidth(1)
              VolunteerInputRow({
                label: '联系电话', value: this.phone, inputType: InputType.PhoneNumber,
                onValueChange: (value: string) => { this.phone = value; }
              })
              Divider().color('#F0F0F0').strokeWidth(1)
              VolunteerInputRow({
                label: 'QQ号', value: this.qqNum, inputType: InputType.Number,
                onValueChange: (value: string) => { this.qqNum = value; }
              })
              Divider().color('#F0F0F0').strokeWidth(1)
              VolunteerInputRow({
                label: '籍贯', value: this.nativePlace, inputType: InputType.Normal,
                onValueChange: (value: string) => { this.nativePlace = value; }
              })
              Divider().color('#F0F0F0').strokeWidth(1)
              VolunteerSelectRow({
                label: '民族', value: this.nationName || '请选择',
                options: this.nations.map((option: VolunteerOption): SelectOption => ({ value: optionName(option) })),
                selectedIndex: optionIndex(this.nations, this.nationId), selectEnabled: true,
                onPick: (index: number) => {
                  const option: VolunteerOption | undefined = this.nations[index];
                  this.nationId = option ? valueNumber(option.id) : 0;
                  this.nationName = option ? optionName(option) : '';
                }
              })
              Divider().color('#F0F0F0').strokeWidth(1)
              VolunteerSelectRow({
                label: '政治面貌', value: this.politicalOutlookName || '请选择',
                options: this.politicalOutlooks.map((option: VolunteerOption): SelectOption => ({ value: optionName(option) })),
                selectedIndex: optionIndex(this.politicalOutlooks, this.politicalOutlook), selectEnabled: true,
                onPick: (index: number) => {
                  const option: VolunteerOption | undefined = this.politicalOutlooks[index];
                  this.politicalOutlook = option ? valueNumber(option.id) : 0;
                  this.politicalOutlookName = option ? optionName(option) : '';
                }
              })
            }.width('100%').padding({ left: 18, right: 18, top: 16, bottom: 12 })
              .backgroundColor(Color.White).borderRadius(14).margin({ top: 12 })

            Column() {
              Text('住宿信息').fontSize(17).fontWeight(FontWeight.Bold).fontColor('#333333')
                .width('100%').margin({ top: 4, bottom: 8 })
              VolunteerSelectRow({
                label: '校区', value: campusName(this.campus),
                options: CAMPUS_NAMES.map((name: string): SelectOption => ({ value: name.length > 0 ? name : '请选择' })),
                selectedIndex: this.campus, selectEnabled: true,
                onPick: (index: number) => { this.changeCampus(index); }
              })
              Divider().color('#F0F0F0').strokeWidth(1)
              VolunteerSelectRow({
                label: '宿舍楼', value: this.loadingBuildings ? '加载中…' : (this.dormitoryBuildingName || '请选择'),
                options: this.buildings.map((option: VolunteerOption): SelectOption => ({ value: optionName(option) })),
                selectedIndex: optionIndex(this.buildings, this.dormitoryBuilding),
                selectEnabled: !this.loadingBuildings,
                onPick: (index: number) => {
                  const option: VolunteerOption | undefined = this.buildings[index];
                  this.dormitoryBuilding = option ? valueNumber(option.id) : 0;
                  this.dormitoryBuildingName = option ? optionName(option) : '';
                }
              })
              Divider().color('#F0F0F0').strokeWidth(1)
              VolunteerInputRow({
                label: '宿舍楼层', value: this.dormitoryLayer, inputType: InputType.Number,
                onValueChange: (value: string) => { this.dormitoryLayer = value; }
              })
              Divider().color('#F0F0F0').strokeWidth(1)
              VolunteerInputRow({
                label: '宿舍门牌号', value: this.dormitoryHouseNum, inputType: InputType.Number,
                onValueChange: (value: string) => { this.dormitoryHouseNum = value; }
              })
            }.width('100%').padding({ left: 18, right: 18, top: 16, bottom: 12 })
              .backgroundColor(Color.White).borderRadius(14).margin({ top: 12 })

            Column() {
              Text('志愿服务资料').fontSize(17).fontWeight(FontWeight.Bold).fontColor('#333333')
                .width('100%').margin({ top: 4, bottom: 8 })
              VolunteerSelectRow({
                label: '省份', value: this.provinceName || '请选择',
                options: this.provinces.map((option: VolunteerOption): SelectOption => ({ value: optionName(option) })),
                selectedIndex: optionIndex(this.provinces, this.provinceId), selectEnabled: true,
                onPick: (index: number) => { this.changeProvince(this.provinces[index]); }
              })
              Divider().color('#F0F0F0').strokeWidth(1)
              VolunteerSelectRow({
                label: '城市', value: this.loadingCities ? '加载中…' : (this.cityName || '请选择'),
                options: this.cities.map((option: VolunteerOption): SelectOption => ({ value: optionName(option) })),
                selectedIndex: optionIndex(this.cities, this.cityId),
                selectEnabled: !this.loadingCities,
                onPick: (index: number) => {
                  const option: VolunteerOption | undefined = this.cities[index];
                  this.cityId = option ? valueNumber(option.id) : 0;
                  this.cityName = option ? optionName(option) : '';
                }
              })
              Divider().color('#F0F0F0').strokeWidth(1)
              VolunteerInputRow({
                label: '志愿者编号', value: this.registeredVolunteerNum, inputType: InputType.Normal,
                onValueChange: (value: string) => { this.registeredVolunteerNum = value; }
              })
              Divider().color('#F0F0F0').strokeWidth(1)
              VolunteerInputRow({
                label: '专业特长', value: this.professionalExpertise, inputType: InputType.Normal,
                onValueChange: (value: string) => { this.professionalExpertise = value; }
              })
              Divider().color('#F0F0F0').strokeWidth(1)
              VolunteerInputRow({
                label: '爱好及技能', value: this.hobbiesAndSkills, inputType: InputType.Normal,
                onValueChange: (value: string) => { this.hobbiesAndSkills = value; }
              })
              Divider().color('#F0F0F0').strokeWidth(1)
              Text('服务意向').fontSize(15).fontColor('#888888').width('100%').margin({ top: 12, bottom: 8 })
              if (this.serverIntentions.length === 0) {
                Text('暂无可选服务意向').fontSize(14).fontColor('#AAAAAA').width('100%').margin({ bottom: 8 })
              } else {
                Flex({ wrap: FlexWrap.Wrap }) {
                  ForEach(this.serverIntentions, (option: VolunteerOption, index: number) => {
                    Text(optionName(option)).fontSize(14)
                      .fontColor(this.hasServerIntention(valueNumber(option.id)) ? Color.White : '#20A878')
                      .backgroundColor(this.hasServerIntention(valueNumber(option.id)) ? '#20C894' : '#E8F8F2')
                      .borderRadius(16).padding({ left: 12, right: 12, top: 7, bottom: 7 })
                      .margin({ right: 8, bottom: 8 })
                      .onClick(() => { this.toggleServerIntention(valueNumber(option.id)); })
                  }, (option: VolunteerOption, index: number) => `${valueText(option.id)}-${index}`)
                }.width('100%')
              }
            }.width('100%').padding({ left: 18, right: 18, top: 16, bottom: 12 })
              .backgroundColor(Color.White).borderRadius(14).margin({ top: 12, bottom: 24 })
          }.width('100%').padding({ left: 14, right: 14, top: 12 })
        }.layoutWeight(1).width('100%').scrollBar(BarState.Off)
      }
    }.width('100%').height('100%').backgroundColor('#F5F6F8')
  }
}
