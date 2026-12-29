import { promptAction, router } from '@kit.ArkUI';
import { scanBarcode, scanCore } from '@kit.ScanKit';
import abilityAccessCtrl from '@ohos.abilityAccessCtrl';
import common from '@ohos.app.ability.common';
import { AppStorage } from '../../store/AppStorage';
import {
  VolunteerActivity,
  VolunteerApi,
  VolunteerHourCodeInfo,
  VolunteerLog,
  VolunteerPageData
} from '../../net/VolunteerApi';

/** 顶部统计项采用独立组件 + @Prop，避免 @Builder 按值传递字符串导致 @State 更新后仍停留 0。 */
@Component
struct VolunteerStatItem {
  icon: Resource = $r('app.media.participated_activities');
  label: string = '';
  @Prop value: string = '0';
  color: string = '#333333';

  build() {
    Column() {
      Image(this.icon).width(42).height(42).objectFit(ImageFit.Contain)
      Text(this.label).fontSize(15).fontWeight(FontWeight.Medium).fontColor('#666666').margin({ top: 8 })
      Text(this.value).fontSize(19).fontWeight(FontWeight.Bold).fontColor(this.color).margin({ top: 6 })
    }.layoutWeight(1).alignItems(HorizontalAlign.Center)
  }
}

@Component
export struct VolunteerPage {
  @State private name: string = '';
  @State private studentId: string = '';
  @State private hourCode: string = '';
  @State private activeTab: string = '工时明细';
  @State private participatedCount: number = 0;
  @State private certifiedHours: number = 0;
  @State private uncertifiedHours: number = 0;
  @State private loadingCode: boolean = false;
  @State private submitting: boolean = false;
  @State private showHourSelector: boolean = false;
  @State private activityName: string = '';
  @State private activityDate: string = '';
  @State private activityOwner: string = '';
  @State private availableHours: number[] = [];
  @State private selectedHours: number = 0;
  @State private volunteerLogs: VolunteerLog[] = [];
  @State private volunteerActivities: VolunteerActivity[] = [];
  @State private loadingData: boolean = false;
  @State private dataError: string = '';
  /** 明细/招募列表失败提示：两个 Tab 分别保存，避免一个 Tab 的错误串到另一个 Tab。 */
  @State private logsError: string = '';
  @State private activitiesError: string = '';
  @State private registeringId: string = '';
  private loadPending: boolean = false;
  private hasVolunteerData: boolean = false;

  aboutToAppear(): void { this.load(); }

  /** Android 端点击顶部姓名/学号区域进入“个人信息”；鸿蒙端此前没有这个入口。 */
  private openProfile(): void {
    router.pushUrl({ url: 'pages/volunteer/VolunteerProfilePage' }).catch(() => {
      promptAction.showToast({ message: '无法打开个人信息', duration: 1500 });
    });
  }

  /** Android 端用当前姓名、学号、已认证工时和当天日期生成证书。 */
  private openCertificate(): void {
    if (this.loadingData || !this.hasVolunteerData) {
      promptAction.showToast({ message: '数据加载中，请稍后', duration: 1500 });
      return;
    }
    router.pushUrl({
      url: 'pages/volunteer/VolunteerCertificatePage',
      params: {
        name: this.name || '同学',
        studentId: this.studentId || '',
        hours: this.formatHours(this.displayedCertifiedHours())
      }
    }).catch(() => {
      promptAction.showToast({ message: '无法打开证书页面', duration: 1500 });
    });
  }

  private async load(): Promise<void> {
    const storage = AppStorage.getInstance();
    this.studentId = await storage.getStudentId();
    const realName: string = (await storage.getRealName()).trim();
    const userName: string = (await storage.getUserName()).trim();
    const usableUserName: boolean = userName.length > 0 && userName !== '木有设置' && userName !== '未设置昵称';
    this.name = realName || (usableUserName ? userName : '');
    if (this.loadingData) {
      this.loadPending = true;
      return;
    }
    this.loadingData = true;
    this.dataError = '';
    this.logsError = '';
    this.activitiesError = '';
    try {
      const data: VolunteerPageData = await VolunteerApi.getPageData();
      this.volunteerLogs = data.logs;
      this.volunteerActivities = data.activities;
      this.logsError = data.logsError || '';
      this.activitiesError = data.activitiesError || '';

      // sumTime 在部分账号或设备上会返回 0，但明细接口仍有完整数据。
      // 页面渲染前再根据明细做最终校正，避免顶部统计与下方明细不一致。
      let certifiedFromLogs: number = 0;
      let uncertifiedFromLogs: number = 0;
      data.logs.forEach((log: VolunteerLog): void => {
        if (log.certified) {
          certifiedFromLogs += log.hours;
        } else {
          uncertifiedFromLogs += log.hours;
        }
      });
      this.participatedCount = Math.max(data.summary.participatedCount, data.logs.length);
      this.certifiedHours = Math.max(data.summary.certifiedHours, certifiedFromLogs);
      this.uncertifiedHours = Math.max(data.summary.uncertifiedHours, uncertifiedFromLogs);
      this.hasVolunteerData = true;
    } catch (error) {
      this.dataError = this.errorMessage(error as Object, '志愿工时获取失败');
      promptAction.showToast({ message: this.dataError, duration: 2200 });
    } finally {
      this.loadingData = false;
      if (this.loadPending) {
        this.loadPending = false;
        this.load();
      }
    }
  }

  // 顶部统计直接以当前已经渲染出来的明细为兜底，避免部分设备上
  // sumTime 返回全 0 或状态更新顺序不同，出现“明细有数据、顶部仍为 0”。
  private displayedParticipatedCount(): number {
    return Math.max(this.participatedCount, this.volunteerLogs.length);
  }

  private displayedCertifiedHours(): number {
    let hours: number = 0;
    this.volunteerLogs.forEach((log: VolunteerLog): void => {
      if (log.certified) hours += log.hours;
    });
    return Math.max(this.certifiedHours, hours);
  }

  private displayedUncertifiedHours(): number {
    let hours: number = 0;
    this.volunteerLogs.forEach((log: VolunteerLog): void => {
      if (!log.certified) hours += log.hours;
    });
    return Math.max(this.uncertifiedHours, hours);
  }

  private codeCharacter(index: number): string {
    return index < this.hourCode.length ? this.hourCode.charAt(index) : '';
  }

  private extractHourCode(content: string): string {
    const text: string = content.trim();
    if (/^\d{6}$/.test(text)) return text;
    const namedMatch: RegExpMatchArray | null = text.match(/(?:randomString|verifyCode|hourCode|code)["']?\s*(?:=|:|%3D)\s*["']?(\d{6})/i);
    if (namedMatch && namedMatch[1]) return namedMatch[1];
    const standaloneMatch: RegExpMatchArray | null = text.match(/(?:^|\D)(\d{6})(?:\D|$)/);
    return standaloneMatch && standaloneMatch[1] ? standaloneMatch[1] : '';
  }

  private async scanHourCode(): Promise<void> {
    try {
      const context = getContext(this) as common.UIAbilityContext;
      const atManager = abilityAccessCtrl.createAtManager();
      const permissionResult = await atManager.requestPermissionsFromUser(context, ['ohos.permission.CAMERA']);
      if (!permissionResult.authResults || permissionResult.authResults[0] !== 0) {
        promptAction.showToast({ message: '需要相机权限才能扫码认证', duration: 1600 });
        return;
      }
      const options: scanBarcode.ScanOptions = {
        scanTypes: [scanCore.ScanType.QR_CODE],
        enableMultiMode: false,
        enableAlbum: true
      };
      const result = await scanBarcode.startScanForResult(context, options);
      const code: string = this.extractHourCode(result.originalValue || '');
      if (code.length !== 6) {
        promptAction.showToast({ message: '未识别到有效的六位工时码', duration: 1800 });
        return;
      }
      this.hourCode = code;
      await this.certify();
    } catch (error) {
      console.info('VolunteerPage', `扫码取消或失败: ${JSON.stringify(error)}`);
      promptAction.showToast({ message: '扫码已取消', duration: 1300 });
    }
  }

  private errorMessage(error: Object, fallback: string): string {
    const message: string = `${error}`.replace(/^Error:\s*/, '');
    // 工时码本身无效/过期时，必须让用户知道是码的问题，不能笼统说服务不可用。
    if (message.indexOf('工时码') >= 0) {
      return '工时码无效或已过期，请核对后重试';
    }
    // 后端在服务异常/参数不匹配时会返回“无效的…”查询请求，改成用户能理解的志愿工时提示。
    if (message.indexOf('无效') >= 0 || message.indexOf('404') >= 0 || message.indexOf('Not Found') >= 0) {
      return '志愿工时服务暂不可用，请稍后重试';
    }
    return message.length > 0 && message !== '[object Object]' ? message : fallback;
  }

  private async certify(): Promise<void> {
    if (this.hourCode.length !== 6) {
      promptAction.showToast({ message: '请输入完整的 6 位工时码', duration: 1400 });
      return;
    }
    if (this.loadingCode) return;
    this.loadingCode = true;
    try {
      const info: VolunteerHourCodeInfo = await VolunteerApi.getHourCodeInfo(this.hourCode);
      this.activityName = info.activityName;
      this.activityDate = info.participateDate;
      this.activityOwner = info.crater;
      this.availableHours = info.volunteerTimes;
      this.selectedHours = info.volunteerTimes[0];
      this.showHourSelector = true;
    } catch (error) {
      promptAction.showToast({ message: this.errorMessage(error as Object, '工时码查询失败'), duration: 2200 });
    } finally {
      this.loadingCode = false;
    }
  }

  private async confirmCertification(): Promise<void> {
    if (this.selectedHours <= 0 || this.submitting) return;
    this.submitting = true;
    try {
      await VolunteerApi.certifyHours(this.hourCode, this.selectedHours);
      this.showHourSelector = false;
      this.hourCode = '';
      promptAction.showToast({ message: '工时认证成功', duration: 1800 });
      await this.load();
    } catch (error) {
      promptAction.showToast({ message: this.errorMessage(error as Object, '工时认证失败'), duration: 2200 });
    } finally {
      this.submitting = false;
    }
  }

  private formatHours(hours: number): string {
    const rounded: number = Math.round(hours * 100) / 100;
    return `${rounded}`;
  }

  private async registerActivity(activity: VolunteerActivity): Promise<void> {
    if (this.registeringId.length > 0) return;
    this.registeringId = activity.id;
    try {
      await VolunteerApi.registerActivity(activity.id);
      promptAction.showToast({ message: '报名成功', duration: 1600 });
      await this.load();
    } catch (error) {
      promptAction.showToast({ message: this.errorMessage(error as Object, '报名失败'), duration: 2200 });
    } finally {
      this.registeringId = '';
    }
  }

  @Builder
  private listErrorBlock(message: string) {
    Column() {
      Text(message).fontSize(15).fontColor('#999999').textAlign(TextAlign.Center)
      Button('重新加载').height(40).fontSize(15).fontColor(Color.White).backgroundColor('#20C894')
        .borderRadius(20).margin({ top: 14 }).onClick(() => { this.load(); })
    }.width('100%').alignItems(HorizontalAlign.Center).padding({ left: 24, right: 24, top: 34, bottom: 34 })
  }

  @Builder
  private volunteerLogCard(log: VolunteerLog) {
    Column() {
      Row() {
        Column() {
          Text(log.activityName).fontSize(18).fontWeight(FontWeight.Bold).fontColor('#333333').maxLines(2)
          if (log.organizationName.length > 0) {
            Text(log.organizationName).fontSize(14).fontColor('#888888').margin({ top: 6 }).maxLines(1)
          }
          Text(`日期：${log.participateDate || '暂无'}`).fontSize(14).fontColor('#999999').margin({ top: 7 })
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
        Column() {
          Text(`+${this.formatHours(log.hours)} 小时`).fontSize(18).fontWeight(FontWeight.Bold)
            .fontColor(log.certified ? '#45B34C' : '#F39A00')
          Text(log.certified ? '已认证' : '未认证').fontSize(13)
            .fontColor(log.certified ? '#2E8F5D' : '#E57A19')
            .backgroundColor(log.certified ? '#E8F8F0' : '#FFF1E4').borderRadius(14)
            .padding({ left: 11, right: 11, top: 5, bottom: 5 }).margin({ top: 10 })
        }.alignItems(HorizontalAlign.End).margin({ left: 12 })
      }.width('100%').alignItems(VerticalAlign.Center)
    }.width('100%').padding({ left: 18, right: 18, top: 18, bottom: 18 })
      .backgroundColor('#FAFBFB').borderRadius(16).margin({ top: 10 })
  }

  @Builder
  private volunteerActivityCard(activity: VolunteerActivity) {
    Column() {
      Text(activity.title).fontSize(18).fontWeight(FontWeight.Bold).fontColor('#333333').width('100%').maxLines(2)
      Text(`时间：${activity.time || '待通知'}`).fontSize(14).fontColor('#777777').width('100%').margin({ top: 9 })
      Text(`地点：${activity.location}`).fontSize(14).fontColor('#777777').width('100%').margin({ top: 6 })
      Row() {
        Text(`招募人数：${activity.recruitNum}`).fontSize(14).fontColor('#888888').layoutWeight(1)
        Button(this.registeringId === activity.id ? '报名中…' : '立即报名').height(38).fontSize(15)
          .fontWeight(FontWeight.Bold).fontColor(Color.White).backgroundColor('#20C894').borderRadius(19)
          .onClick(() => { this.registerActivity(activity); })
      }.width('100%').alignItems(VerticalAlign.Center).margin({ top: 12 })
    }.width('100%').padding({ left: 18, right: 18, top: 18, bottom: 16 })
      .backgroundColor('#FAFBFB').borderRadius(16).margin({ top: 10 })
  }

  @Builder
  private codeInput() {
    Stack({ alignContent: Alignment.Center }) {
      Row({ space: 8 }) {
        ForEach([0, 1, 2, 3, 4, 5], (index: number) => {
          Text(this.codeCharacter(index)).layoutWeight(1).height(56).fontSize(24).fontWeight(FontWeight.Bold)
            .fontColor('#444444').textAlign(TextAlign.Center).backgroundColor('#FAFBFB')
            .border({ width: 1, color: this.hourCode.length === index ? '#9EDDC8' : '#E2E7E5' })
            .borderRadius(12)
        })
      }.width('100%').constraintSize({ maxWidth: 316 }).justifyContent(FlexAlign.Center)
      TextInput({ text: this.hourCode }).width('100%').height(64).maxLength(6).type(InputType.Number)
        .fontColor(Color.Transparent).caretColor(Color.Transparent).backgroundColor(Color.Transparent)
        .onChange((value: string) => { this.hourCode = value.replace(/[^0-9]/g, '').substring(0, 6); })
    }.width('100%').height(68).margin({ top: 22 })
  }

  build() {
    Column() {
      Row() {
        Text('志愿工时').fontSize(28).fontWeight(FontWeight.Bold).fontColor('#555555')
        Text('VOLUNTEER').fontSize(18).fontWeight(FontWeight.Bold).fontColor('#777777').margin({ left: 12 })
      }.width('100%').padding({ left: 28, top: 30, bottom: 22 })

      Scroll() {
        Column() {
          Column() {
            Row() {
              Column() {
                Text(`姓名：${this.name || '未获取'}`).fontSize(22).fontWeight(FontWeight.Bold).fontColor('#333333')
                Text(`学号：${this.studentId || '未获取'}`).fontSize(17).fontColor('#777777').margin({ top: 10 })
                Text('个人信息 ›').fontSize(14).fontColor('#168D69').margin({ top: 8 })
              }.layoutWeight(1).alignItems(HorizontalAlign.Start).onClick(() => { this.openProfile(); })
              Button('生成证书').height(48).fontSize(17).fontWeight(FontWeight.Bold).fontColor(Color.White)
                .backgroundColor('#4DB85A').borderRadius(12)
                .onClick(() => { this.openCertificate(); })
            }.width('100%').alignItems(VerticalAlign.Center)

            Divider().color('#EEEEEE').margin({ top: 24, bottom: 20 })

            Row() {
              VolunteerStatItem({
                icon: $r('app.media.participated_activities'),
                label: '已参与活动',
                value: `${this.displayedParticipatedCount()}`,
                color: '#333333'
              })
              VolunteerStatItem({
                icon: $r('app.media.certified_man_hour'),
                label: '已认证工时',
                value: `${this.formatHours(this.displayedCertifiedHours())}h`,
                color: '#45B34C'
              })
              VolunteerStatItem({
                icon: $r('app.media.uncertified_man_hour'),
                label: '未认证工时',
                value: `${this.formatHours(this.displayedUncertifiedHours())}h`,
                color: '#F39A00'
              })
            }.width('100%')
          }.width('100%').padding({ left: 24, right: 24, top: 24, bottom: 24 }).backgroundColor(Color.White).borderRadius(24)

          Column() {
            Row() {
              Text('快速认证工时').fontSize(23).fontWeight(FontWeight.Bold).fontColor('#333333').layoutWeight(1)
              Text('6位码').fontSize(15).fontWeight(FontWeight.Bold).fontColor('#168D69')
                .backgroundColor('#E8F8F2').borderRadius(16).padding({ left: 12, right: 12, top: 7, bottom: 7 })
            }.width('100%')
            Text('输入 6 位工时码，选择工时后提交').fontSize(16).fontColor('#999999').width('100%').margin({ top: 10 })
            this.codeInput()
            Row() {
              Button('扫码').layoutWeight(1).height(52).fontSize(18).fontWeight(FontWeight.Bold).fontColor('#555555')
                .backgroundColor('#D2D2D2').borderRadius(12)
                .onClick(() => { this.scanHourCode(); })
              Button('认证工时').layoutWeight(1.35).height(52).fontSize(18).fontWeight(FontWeight.Bold).fontColor(Color.White)
                .backgroundColor(this.hourCode.length === 6 ? '#4DB85A' : '#9BD39D').borderRadius(12).margin({ left: 14 })
                .onClick(() => { this.certify(); })
            }.width('100%').margin({ top: 18 })
          }.width('100%').padding({ left: 24, right: 24, top: 24, bottom: 24 }).backgroundColor(Color.White).borderRadius(24).margin({ top: 16 })

          Column() {
            Row() {
              ForEach(['工时明细', '志愿招募'], (tab: string) => {
                Column() {
                  Text(tab).fontSize(18).fontWeight(FontWeight.Bold).fontColor(this.activeTab === tab ? '#20C894' : '#555555')
                    .height(48).textAlign(TextAlign.Center)
                  Divider().strokeWidth(3).color(this.activeTab === tab ? '#20C894' : Color.Transparent)
                }.layoutWeight(1).onClick(() => { this.activeTab = tab; })
              })
            }.width('100%')
            if (this.loadingData && this.volunteerLogs.length === 0 && this.volunteerActivities.length === 0) {
              Column() {
                LoadingProgress().width(34).height(34).color('#20C894')
                Text('正在同步志愿数据…').fontSize(15).fontColor('#999999').margin({ top: 12 })
              }.width('100%').alignItems(HorizontalAlign.Center).padding({ top: 38, bottom: 38 })
            } else if (this.dataError.length > 0 && this.volunteerLogs.length === 0 && this.volunteerActivities.length === 0) {
              Column() {
                Text(this.dataError).fontSize(15).fontColor('#999999').textAlign(TextAlign.Center)
                Button('重新加载').height(40).fontSize(15).fontColor(Color.White).backgroundColor('#20C894')
                  .borderRadius(20).margin({ top: 14 }).onClick(() => { this.load(); })
              }.width('100%').alignItems(HorizontalAlign.Center).padding({ left: 24, right: 24, top: 34, bottom: 34 })
            } else if (this.activeTab === '工时明细') {
              if (this.volunteerLogs.length === 0) {
                if (this.logsError.length > 0) {
                  this.listErrorBlock(this.logsError)
                } else {
                  Text('暂无工时明细').fontSize(17).fontColor('#999999').margin({ top: 44, bottom: 44 })
                }
              } else {
                Column() {
                  ForEach(this.volunteerLogs, (log: VolunteerLog, index: number) => {
                    this.volunteerLogCard(log)
                  }, (log: VolunteerLog, index: number) => `${log.activityName}-${log.participateDate}-${index}`)
                }.width('100%')
              }
            } else {
              if (this.volunteerActivities.length === 0) {
                if (this.activitiesError.length > 0) {
                  this.listErrorBlock(this.activitiesError)
                } else {
                  Text('暂无志愿招募信息').fontSize(17).fontColor('#999999').margin({ top: 44, bottom: 44 })
                }
              } else {
                Column() {
                  ForEach(this.volunteerActivities, (activity: VolunteerActivity, index: number) => {
                    this.volunteerActivityCard(activity)
                  }, (activity: VolunteerActivity, index: number) => `${activity.id}-${index}`)
                }.width('100%')
              }
            }
          }.width('100%').padding({ left: 8, right: 8, top: 8 }).backgroundColor(Color.White).borderRadius(24).margin({ top: 16, bottom: 24 })
        }.width('100%').padding({ left: 16, right: 16 })
      }.layoutWeight(1).width('100%').scrollBar(BarState.Off)

      if (this.showHourSelector) {
        Stack({ alignContent: Alignment.Center }) {
          Column() {}
            .width('100%').height('100%').backgroundColor('#66000000')
            .onClick(() => { if (!this.submitting) this.showHourSelector = false; })
          Column() {
            Text('确认志愿工时').fontSize(23).fontWeight(FontWeight.Bold).fontColor('#333333')
            Text(this.activityName).fontSize(19).fontWeight(FontWeight.Medium).fontColor('#444444')
              .width('100%').margin({ top: 20 })
            if (this.activityDate.length > 0) {
              Text(`活动日期：${this.activityDate}`).fontSize(15).fontColor('#888888').width('100%').margin({ top: 8 })
            }
            if (this.activityOwner.length > 0) {
              Text(`活动负责人：${this.activityOwner}`).fontSize(15).fontColor('#888888').width('100%').margin({ top: 6 })
            }
            Text('请选择本次真实服务时长').fontSize(16).fontColor('#555555').width('100%').margin({ top: 22, bottom: 12 })
            Flex({ wrap: FlexWrap.Wrap }) {
              ForEach(this.availableHours, (hours: number) => {
                Text(`${hours}h`).fontSize(17).fontWeight(FontWeight.Bold)
                  .fontColor(this.selectedHours === hours ? Color.White : '#20A878')
                  .backgroundColor(this.selectedHours === hours ? '#20C894' : '#E8F8F2')
                  .borderRadius(18).padding({ left: 20, right: 20, top: 10, bottom: 10 })
                  .margin({ right: 10, bottom: 10 }).onClick(() => { this.selectedHours = hours; })
              }, (hours: number) => `${hours}`)
            }.width('100%')
            Row() {
              Button('取消').layoutWeight(1).height(48).fontSize(17).fontColor('#666666')
                .backgroundColor('#F1F2F3').borderRadius(12)
                .onClick(() => { this.showHourSelector = false; })
              Button(this.submitting ? '提交中…' : '确认认证').layoutWeight(1.35).height(48).fontSize(17)
                .fontWeight(FontWeight.Bold).fontColor(Color.White).backgroundColor('#20C894')
                .borderRadius(12).margin({ left: 12 }).onClick(() => { this.confirmCertification(); })
            }.width('100%').margin({ top: 18 })
          }.width('88%').padding(24).backgroundColor(Color.White).borderRadius(24)
        }.width('100%').height('100%')
      }
    }.width('100%').height('100%').backgroundColor('#F5F6F7')
  }
}
