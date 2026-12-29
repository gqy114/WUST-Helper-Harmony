import router from '@ohos.router';
import { promptAction } from '@kit.ArkUI';
import { scanBarcode, scanCore } from '@kit.ScanKit';
import abilityAccessCtrl from '@ohos.abilityAccessCtrl';
import common from '@ohos.app.ability.common';
import { WaterDispenserApi } from '../../net/WaterDispenserApi';
import { AppStorage } from '../../store/AppStorage';
import { isWaterDispenserResponseSuccess, isWaterDispenserType, parseWaterDispenserDeviceId, parseWaterDispenserDeviceType, parseWaterDispenserQr } from '../../utils/WaterDispenserQr';

@Entry @Component
struct WaterDispenserPage {
  /** 手动输入框的原始文本：只有换码成功后才写入 deviceId，避免输入即激活启动按钮。 */
  @State private qrInput: string = '';
  @State private deviceId: string = '';
  @State private account: string = '';
  @State private balance: string = '¥0.00';
  @State private running: boolean = false;
  @State private loading: boolean = false;
  @State private loggedIn: boolean = false;
  @State private phone: string = '';
  @State private captcha: string = '';
  @State private smsCode: string = '';
  @State private captchaSeed: string = '0.5';
  @State private captchaUrl: string = '';
  private async loadWallet(): Promise<void> {
    try {
      const wallet = await WaterDispenserApi.walletSummary();
      this.balance = `¥${wallet.total.toFixed(2)}`;
      if (wallet.name) this.account = wallet.name;
    } catch {
      this.balance = '--';
    }
  }
  private async selectDevice(): Promise<void> {
    const raw: string = this.qrInput.trim();
    const qrId: string = parseWaterDispenserQr(raw);
    if (!qrId) { promptAction.showToast({ message: '请输入有效的饮水机二维码ID', duration: 1500 }); return; }
    await this.connectDevice(qrId);
  }
  private async scanDeviceQr(): Promise<void> {
    if (!this.loggedIn) { promptAction.showToast({ message: '请先登录饮水账户', duration: 1500 }); return; }
    try {
      const context = getContext(this) as common.UIAbilityContext;
      const permission = await abilityAccessCtrl.createAtManager().requestPermissionsFromUser(context, ['ohos.permission.CAMERA']);
      if (!permission.authResults || permission.authResults[0] !== 0) {
        promptAction.showToast({ message: '需要相机权限才能扫描饮水机二维码', duration: 1800 });
        return;
      }
      const result = await scanBarcode.startScanForResult(context, {
        scanTypes: [scanCore.ScanType.QR_CODE], enableMultiMode: false, enableAlbum: true
      });
      const qrId: string = parseWaterDispenserQr((result.originalValue || '').trim());
      if (!qrId) {
        promptAction.showToast({ message: '这不是饮水机二维码，请重试', duration: 1800 });
        return;
      }
      await this.connectDevice(qrId);
    } catch (_) {
      promptAction.showToast({ message: '扫码已取消或无法读取二维码', duration: 1600 });
    }
  }
  private async connectDevice(qrId: string): Promise<void> {
    // 扫码/手动输入都走这里：连接中重复触发会重复调用 useQr，直接忽略。
    if (this.loading) return;
    this.loading = true;
    try {
      const qrResponse: string = await WaterDispenserApi.useQr(qrId);
      if (!isWaterDispenserResponseSuccess(qrResponse)) throw new Error('二维码无效或设备不可用');
      const scannedDeviceId: string = parseWaterDispenserDeviceId(qrResponse);
      if (!scannedDeviceId) throw new Error('二维码无效或设备不可用');
      const detail: string = await WaterDispenserApi.home(scannedDeviceId);
      if (!isWaterDispenserResponseSuccess(detail)) throw new Error('设备信息加载失败');
      const deviceType: number | undefined = parseWaterDispenserDeviceType(detail);
      if (!isWaterDispenserType(deviceType)) throw new Error(deviceType === undefined ? '无法确认设备类型，请重新扫码' : '该二维码不是饮水机设备');
      this.deviceId = scannedDeviceId;
      await this.loadWallet();
      promptAction.showToast({ message: '饮水机选择成功', duration: 1200 });
    } catch (error) {
      const message: string = error instanceof Error && error.message ? error.message : '设备信息获取失败';
      promptAction.showToast({ message, duration: 1800 });
    } finally {
      this.loading = false;
    }
  }
  private async start(): Promise<void> { if (!this.deviceId) return; try { await WaterDispenserApi.start(this.deviceId); this.running = true; promptAction.showToast({ message: '已开始出水', duration: 1200 }); } catch { promptAction.showToast({ message: '启动失败', duration: 1500 }); } }
  private async stop(): Promise<void> { if (!this.deviceId) return; try { await WaterDispenserApi.end(this.deviceId); this.running = false; promptAction.showToast({ message: '已结束使用并结算', duration: 1200 }); } catch { promptAction.showToast({ message: '结束失败', duration: 1500 }); } }
  aboutToAppear(): void { this.restoreLogin(); this.loadCaptcha(); }
  /** 独立会话：重新进入页面时根据饮水机自己的令牌恢复登录态。 */
  private async restoreLogin(): Promise<void> {
    try {
      const token = (await AppStorage.getInstance().getWaterDispenserToken()).trim();
      if (!token) return;
      this.loggedIn = true;
      await this.loadWallet();
    } catch {}
  }
  private loadCaptcha(): void {
    const seed: number = Math.random();
    this.captchaSeed = seed.toFixed(6);
    this.captchaUrl = `https://i.ilife798.com/api/v1/captcha/?s=${this.captchaSeed}&r=${Date.now()}`;
  }
  private async sendCode(): Promise<void> { try { await WaterDispenserApi.sendCode(this.phone, this.captcha, this.captchaSeed); promptAction.showToast({ message: '验证码已发送', duration: 1200 }); } catch { promptAction.showToast({ message: '验证码发送失败', duration: 1500 }); } }
  private async login(): Promise<void> {
    try {
      const token = await WaterDispenserApi.login(this.phone, this.smsCode);
      await AppStorage.getInstance().setWaterDispenserToken(token);
      this.loggedIn = true;
      this.loadWallet();
      promptAction.showToast({ message: '登录成功', duration: 1200 });
    } catch {
      promptAction.showToast({ message: '登录失败，请检查验证码', duration: 1500 });
    }
  }
  build() {
    Column() {
      Row() { Text('‹').fontSize(44).fontColor(Color.White).onClick(() => router.back()); Text('饮水机').fontSize(28).fontWeight(FontWeight.Bold).fontColor(Color.White).margin({ left: 18 }); }.width('100%').height(96).padding({ left: 24 }).backgroundColor('#20C894');
      if (!this.loggedIn) { Scroll() { Column() { Text('登录饮水账户').fontSize(28).fontWeight(FontWeight.Bold).width('100%'); Text('饮水账户由慧生活798提供，与武科大助手账号相互独立。').fontSize(17).fontColor('#888888').width('100%').margin({ top: 14, bottom: 26 }); TextInput({ placeholder: '手机号', text: this.phone }).width('100%').height(58).onChange((v: string) => { this.phone = v; }); Row() { TextInput({ placeholder: '图形验证码', text: this.captcha }).layoutWeight(1).height(58).onChange((v: string) => { this.captcha = v; }); Image(this.captchaUrl).width(150).height(58).objectFit(ImageFit.Contain).backgroundColor('#F5F5F5').margin({ left: 12 }).onClick(() => this.loadCaptcha()); }.width('100%').margin({ top: 14 }); Row() { TextInput({ placeholder: '短信验证码', text: this.smsCode }).layoutWeight(1).height(58).onChange((v: string) => { this.smsCode = v; }); Button('获取验证码').height(52).fontColor('#20C894').backgroundColor(Color.White).border({ width: 1, color: '#20C894' }).margin({ left: 12 }).onClick(() => this.sendCode()); }.width('100%').margin({ top: 14 }); Button('登录').width('100%').height(60).fontSize(22).fontColor(Color.White).backgroundColor('#20C894').margin({ top: 22 }).onClick(() => this.login()); }.width('92%').padding(28).backgroundColor(Color.White).borderRadius(20).margin({ top: 30 }); }.layoutWeight(1); } else {      Scroll() { Column() {
        Column() { Row() { Image($r('app.media.ic_default_avatar')).width(72).height(72).borderRadius(36); Column() { Text(this.account || '慧生活账户').fontSize(24).fontWeight(FontWeight.Bold); Text('账号信息').fontSize(16).fontColor('#888888').margin({ top: 8 }); }.margin({ left: 18 }); }.width('100%'); Divider().margin({ top: 22, bottom: 18 }); Text('账户余额').fontSize(20).fontWeight(FontWeight.Bold).width('100%'); Text(this.balance).fontSize(40).fontWeight(FontWeight.Bold).fontColor('#20C894').width('100%').margin({ top: 12 }); }.width('92%').padding(24).backgroundColor(Color.White).borderRadius(20).margin({ top: 24 });
        Column() { Row() { Image($r('app.media.water_dispenser')).width(58).height(58); Column() { Text(this.deviceId ? '已选择饮水机' : '尚未选择饮水机').fontSize(24).fontWeight(FontWeight.Bold); Text(this.deviceId ? `设备 ${this.deviceId}` : '请扫描机身上的二维码').fontSize(17).fontColor('#888888').margin({ top: 8 }); }.margin({ left: 18 }); }.width('100%'); TextInput({ placeholder: '也可输入二维码ID', text: this.qrInput }).width('100%').margin({ top: 18 }).onChange((v: string) => { this.qrInput = v; }); Button('扫码选择饮水机').width('100%').height(58).fontSize(20).fontColor(Color.White).backgroundColor('#20C894').margin({ top: 16 }).enabled(!this.loading).onClick(() => this.scanDeviceQr()); Button(this.loading ? '校验中…' : '使用输入的二维码ID').width('100%').height(48).fontSize(17).fontColor('#20C894').backgroundColor(Color.White).border({ width: 1, color: '#20C894' }).margin({ top: 12 }).enabled(!this.loading).onClick(() => this.selectDevice()); }.width('92%').padding(24).backgroundColor(Color.White).borderRadius(20).margin({ top: 18 });
        Column() { Text('设备控制').fontSize(24).fontWeight(FontWeight.Bold).width('100%'); Text('将使用慧生活账户内余额进行扣费').fontSize(17).fontColor('#888888').width('100%').margin({ top: 10, bottom: 20 }); Button('使用账户余额启动').width('100%').height(58).fontSize(20).fontColor(Color.White).backgroundColor(this.deviceId && !this.running ? '#20C894' : '#D5D5D5').enabled(!!this.deviceId && !this.running).onClick(() => this.start()); Button('结束使用并结算').width('100%').height(58).fontSize(20).fontColor('#20C894').backgroundColor(Color.White).border({ width: 1, color: '#20C894' }).margin({ top: 14 }).enabled(!!this.deviceId && this.running).onClick(() => this.stop()); }.width('92%').padding(24).backgroundColor(Color.White).borderRadius(20).margin({ top: 18, bottom: 30 });
      }.width('100%'); }.layoutWeight(1); }
    }.width('100%').height('100%').backgroundColor('#F5F6F8');
  }
}

