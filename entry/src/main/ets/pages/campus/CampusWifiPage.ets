import { connection } from '@kit.NetworkKit';
import { common, Want } from '@kit.AbilityKit';
import { CampusToolHeader } from '../../components/CampusToolHeader';
import { campusJson } from '../../net/CampusHomeApi';
import { RouterUtil } from '../../utils/RouterUtil';

interface PortalTitle { title?: string; }
interface PortalConfig { config?: PortalTitle; }
interface PortalReply { data?: PortalConfig; }
interface OnlineInfo { Username?: string; UserIpv4?: string; AddTime?: string; }
interface PortalStatus { code?: number; online?: OnlineInfo; }

/** 与安卓端一致的三态：查询中 / 未连接 / 已连接（校园网已登录）。 */
const PHASE_CHECKING = 'checking';
const PHASE_DISCONNECTED = 'disconnected';
const PHASE_ONLINE = 'online';

const ACCENT = '#22B573';
const ACCENT_DARK = '#1B8F5A';

@Entry
@Component
struct CampusWifiPage {
  /** 圆环里的大字：查询中 / 未连接 / 已连接。 */
  @State private phaseText: string = '查询中';
  /** 圆环下方说明：正在查询在线状态 / 非武科大校园 WiFi / 校园网已登录。 */
  @State private subtitle: string = '正在查询在线状态';
  @State private phase: string = PHASE_CHECKING;
  @State private portal: string = '';
  @State private online?: OnlineInfo = undefined;
  @State private busy: boolean = false;

  onPageShow(): void { this.refresh(); }

  /** 系统返回：本页是路由栈根页面（应用恢复/直达打开）时回主页，不再直接退出到桌面。 */
  onBackPress(): boolean {
    if (RouterUtil.canGoBack()) return false;
    RouterUtil.back();
    return true;
  }

  private async refresh(): Promise<void> {
    if (this.busy) return;
    this.busy = true;
    this.applyPhase(PHASE_CHECKING, '正在查询在线状态');
    this.portal = '';
    this.online = undefined;
    try {
      const net = await connection.getDefaultNet();
      const caps = await connection.getNetCapabilities(net);
      if (!caps.bearerTypes.includes(connection.NetBearType.BEARER_WIFI)) {
        this.applyPhase(PHASE_DISCONNECTED, '非武科大校园 WiFi');
        return;
      }
      const info = await connection.getConnectionProperties(net);
      const route = info.routes.find((item: connection.RouteInfo) =>
        item.isDefaultRoute && /^(10\.|192\.168\.|172\.(1[6-9]|2\d|3[01])\.)\d+(?:\.\d+){0,2}$/.test(item.gateway.address) &&
        item.gateway.address.split('.').length === 4);
      if (!route) {
        // 连的是 WLAN，但网关不像校园网：与安卓一致显示「非武科大校园 WiFi」。
        this.applyPhase(PHASE_DISCONNECTED, '非武科大校园 WiFi');
        return;
      }
      const origin = 'http://' + route.gateway.address;
      const config = await campusJson<PortalReply>(origin + '/api/config', {}, undefined, 4000);
      if (config.data?.config?.title !== '武汉科技大学') {
        this.applyPhase(PHASE_DISCONNECTED, '非武科大校园 WiFi');
        return;
      }
      if ((await connection.getDefaultNet()).netId !== net.netId) {
        this.applyPhase(PHASE_DISCONNECTED, '网络已切换，请重新查询');
        return;
      }
      this.portal = origin;
      const result = await campusJson<PortalStatus>(origin + '/api/account/status', {}, undefined, 4000);
      if ((await connection.getDefaultNet()).netId !== net.netId) {
        this.portal = '';
        this.applyPhase(PHASE_DISCONNECTED, '网络已切换，请重新查询');
        return;
      }
      this.online = result.code === 0 ? result.online : undefined;
      if (this.online) {
        this.applyPhase(PHASE_ONLINE, '校园网已登录');
      } else {
        this.applyPhase(PHASE_DISCONNECTED, '武科大校园 WiFi · 尚未登录');
      }
    } catch {
      // 网关可达但状态读取失败时仍算已连上校园 WiFi，只是拿不到在线信息。
      if (this.portal) {
        this.applyPhase(PHASE_DISCONNECTED, '武科大校园 WiFi · 暂时无法读取登录状态');
      } else {
        this.applyPhase(PHASE_DISCONNECTED, '非武科大校园 WiFi');
      }
    } finally {
      this.busy = false;
    }
  }

  private applyPhase(phase: string, subtitle: string): void {
    this.phase = phase;
    this.phaseText = phase === PHASE_CHECKING ? '查询中' : phase === PHASE_ONLINE ? '已连接' : '未连接';
    this.subtitle = subtitle;
  }

  private async open(target: string): Promise<void> {
    const context = getContext(this) as common.UIAbilityContext;
    const want: Want = target
      ? { action: 'ohos.want.action.viewData', uri: target }
      : { bundleName: 'com.huawei.hmos.settings', abilityName: 'com.huawei.hmos.settings.MainAbility', uri: 'wifi_entry' };
    try { await context.startAbility(want); }
    catch {
      this.applyPhase(PHASE_DISCONNECTED,
        target ? '打开认证页失败，请从系统 WLAN 通知进入' : '请在系统设置中打开 WLAN');
    }
  }

  /** 与安卓一致的环形状态卡：白色圆底 + 绿色图标 + 状态大字。 */
  @Builder
  private statusCircle() {
    Column({ space: 10 }) {
      Image($r('app.media.home_campus_network'))
        .width(56).height(56).objectFit(ImageFit.Contain)
      Text(this.phaseText)
        .fontSize(26).fontWeight(FontWeight.Bold).fontColor(ACCENT_DARK)
    }
    .width(230).height(230).borderRadius(115)
    .backgroundColor(Color.White)
    .justifyContent(FlexAlign.Center)
    .shadow({ radius: 24, color: '#3322B573', offsetY: 4 })
  }

  @Builder
  private detailRow(label: string, value: string) {
    Row() {
      Text(label).fontSize(15).fontColor('#888888').width(96)
      Text(value).fontSize(15).fontColor('#333333').layoutWeight(1)
        .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
    }.width('100%').padding({ top: 8, bottom: 8 })
  }

  build() {
    Column() {
      CampusToolHeader({ title: '校园 WiFi', accent: ACCENT, filled: true, back: () => RouterUtil.back(), refresh: () => { this.refresh(); } })

      Column() {
        Blank()
        this.statusCircle()
        Text(this.subtitle)
          .fontSize(16).fontColor('#666666').margin({ top: 24 })
          .textAlign(TextAlign.Center).width('86%').maxLines(2)
        Blank()

        if (this.online && (this.online.Username || this.online.UserIpv4 || this.online.AddTime)) {
          Column() {
            if (this.online.Username) this.detailRow('账号', this.online.Username)
            if (this.online.UserIpv4) this.detailRow('IP 地址', this.online.UserIpv4)
            if (this.online.AddTime) this.detailRow('上线时间', this.online.AddTime)
          }
          .width('88%').padding({ left: 18, right: 18, top: 8, bottom: 8 })
          .backgroundColor(Color.White).borderRadius(16).margin({ bottom: 16 })
        }

        if (this.portal && !this.online) {
          Button('打开校园网认证页')
            .width('88%').height(46).fontSize(16).fontColor(Color.White)
            .backgroundColor(ACCENT).borderRadius(23).margin({ bottom: 12 })
            .enabled(!this.busy)
            .onClick(() => { this.open(this.portal); })
        }
        Button('打开系统 WLAN 设置')
          .width('88%').height(46).fontSize(16).fontColor(ACCENT_DARK)
          .backgroundColor(Color.White).borderRadius(23)
          .border({ width: 1, color: '#BEE9D4' })
          .margin({ bottom: 28 })
          .enabled(!this.busy)
          .onClick(() => { this.open(''); })
      }
      .width('100%').layoutWeight(1).alignItems(HorizontalAlign.Center)
    }
    .width('100%').height('100%')
    .backgroundColor('#F5F6F8')
  }
}
