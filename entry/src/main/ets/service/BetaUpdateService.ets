import { common } from '@kit.AbilityKit';
import type { Want } from '@kit.AbilityKit';
import { AppStorage } from '../store/AppStorage';
import { base64Decode, bytesToString } from '../net/DeviceLoginCrypto';

/** 鸿蒙端测试版通道。密钥格式与安卓端一致，内容是 Base64 编码的下载地址。 */
export class BetaUpdateService {
  static decodeUrl(input: string): string | undefined {
    const cleaned = (input || '').replace(/\s+/g, '');
    if (!cleaned) return undefined;
    try {
      const decoded = bytesToString(base64Decode(cleaned)).trim();
      if (/^https?:\/\/[^\s]+$/i.test(decoded)) return decoded;
    } catch {}
    return undefined;
  }

  static async isEnabled(): Promise<boolean> {
    const storage = AppStorage.getInstance();
    return await storage.getSettingBool('betaUpdateEnabled', false) && !!await BetaUpdateService.url();
  }

  static async url(): Promise<string> {
    return (await AppStorage.getInstance().getSettingString('betaUpdateUrl', '')).trim();
  }

  static async saveKey(input: string): Promise<string> {
    const decoded = BetaUpdateService.decodeUrl(input);
    if (!decoded) throw new Error('测试版密钥无效，请填写安卓端提供的密钥');
    const storage = AppStorage.getInstance();
    await storage.setSettingString('betaUpdateUrl', decoded);
    await storage.setSettingBool('betaUpdateEnabled', true);
    return decoded;
  }

  static async disable(): Promise<void> {
    const storage = AppStorage.getInstance();
    await storage.setSettingBool('betaUpdateEnabled', false);
    await storage.setSettingString('betaUpdateUrl', '');
  }

  /** 鸿蒙普通应用不能静默安装外部 HAP，交给系统浏览器/下载器完成用户确认。 */
  static async openDownload(context: common.UIAbilityContext): Promise<void> {
    const url = await BetaUpdateService.url();
    if (!url || !await BetaUpdateService.isEnabled()) throw new Error('请先配置测试版密钥');
    const want: Want = { action: 'ohos.want.action.viewData', uri: url };
    await context.startAbility(want);
  }
}
