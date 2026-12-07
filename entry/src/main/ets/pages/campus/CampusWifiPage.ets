import { connection } from '@kit.NetworkKit';
import { router } from '@kit.ArkUI';
import { common, Want } from '@kit.AbilityKit';
import { CampusToolHeader } from '../../components/CampusToolHeader';
import { campusJson } from '../../net/CampusHomeApi';

interface PortalTitle { title?: string; }
interface PortalConfig { config?: PortalTitle; }
interface PortalReply { data?: PortalConfig; }
interface OnlineInfo { Username?: string; UserIpv4?: string; AddTime?: string; }
interface PortalStatus { code?: number; online?: OnlineInfo; }

@Entry
@Component
struct CampusWifiPage {
  @State private status: string = '正在查询连接状态…';
  @State private portal: string = '';
  @State private online?: OnlineInfo = undefined;
  @State private busy: boolean = false;

  onPageShow(): void { this.refresh(); }

  private async refresh(): Promise<void> {
    if (this.busy) return;
    this.busy = true;
    this.status = '正在查询连接状态…';
    this.portal = '';
    this.online = undefined;
    try {
      const net = await connection.getDefaultNet();
      const caps = await connection.getNetCapabilities(net);
      if (!caps.bearerTypes.includes(connection.NetBearType.BEARER_WIFI)) {
        this.status = '当前默认网络不是 WLAN，请先连接学校的校园 WiFi';
        return;
      }
      const info = await connection.getConnectionProperties(net);
      const route = info.routes.find((item: connection.RouteInfo) =>
        item.isDefaultRoute && /^(10\.|192\.168\.|172\.(1[6-9]|2\d|3[01])\.)\d+(?:\.\d+){0,2}$/.test(item.gateway.address) &&
        item.gateway.address.split('.').length === 4);
      if (!route) {
        this.status = '已连接 WLAN，未找到校园网认证网关';
        return;
      }
      const origin = 'http://' + route.gateway.address;
      const config = await campusJson<PortalReply>(origin + '/api/config', {}, undefined, 4000);
      if (config.data?.config?.title !== '武汉科技大学') {
        this.status = '已连接 WLAN，当前网关未识别为武科大校园网';
        return;
      }
      if ((await connection.getDefaultNet()).netId !== net.netId) {
        this.status = '网络已切换，请重新查询';
        return;
      }
      this.portal = origin;
      const result = await campusJson<PortalStatus>(origin + '/api/account/status', {}, undefined, 4000);
      if ((await connection.getDefaultNet()).netId !== net.netId) {
        this.portal = '';
        this.status = '网络已切换，请重新查询';
        return;
      }
      this.online = result.code === 0 ? result.online : undefined;
      this.status = this.online ? '校园网已登录' : '校园网尚未登录';
    } catch {
      this.status = this.portal ? '已识别校园网，暂时无法读取登录状态' : '暂未识别校园网，可在系统 WLAN 中检查连接';
    } finally {
      this.busy = false;
    }
  }

  private async open(target: string): Promise<void> {
    const context = getContext(this) as common.UIAbilityContext;
    const want: Want = target
      ? { action: 'ohos.want.action.viewData', uri: target }
      : { bundleName: 'com.huawei.hmos.settings', abilityName: 'com.huawei.hmos.settings.MainAbility', uri: 'wifi_entry' };
    try { await context.startAbility(want); }
    catch { this.status = target ? '打开认证页失败，请从系统 WLAN 通知进入' : '请在系统设置中打开 WLAN'; }
  }

  build() {
    Column() {
      CampusToolHeader({ title: '校园 WiFi', accent: '#27865D', back: () => router.back(), refresh: () => { this.refresh(); } })
      Column({ space: 16 }) {
        Image($r('app.media.home_campus_network')).width(64).height(64)
        Text(this.status).fontSize(18).fontWeight(FontWeight.Bold).textAlign(TextAlign.Center)
        if (this.online) {
          if (this.online.Username) Text('账号  ' + this.online.Username).fontSize(14)
          if (this.online.UserIpv4) Text('IP 地址  ' + this.online.UserIpv4).fontSize(14)
          if (this.online.AddTime) Text('上线时间  ' + this.online.AddTime).fontSize(14)
        }
        if (this.portal) {
          Button('打开校园网认证页').backgroundColor('#27865D').enabled(!this.busy)
            .onClick(() => { this.open(this.portal); })
        }
        Button('打开系统 WLAN 设置').enabled(!this.busy).onClick(() => { this.open(''); })
      }.padding(24).margin(16).width('90%').backgroundColor($r('sys.color.ohos_id_color_background')).borderRadius(16)
    }.width('100%').height('100%').backgroundColor($r('sys.color.ohos_id_color_sub_background'))
  }
}
