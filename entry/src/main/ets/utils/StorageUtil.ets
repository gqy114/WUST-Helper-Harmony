/**
 * 清理旧版在独立 Preferences 中保存的登录信息。
 */
import { preferences } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';

const STORE_NAME = 'wust_helper_user_info';
const KEY_TOKEN = 'token';
const KEY_USERNAME = 'username';
const KEY_USER_ID = 'user_id';

export class StorageUtil {
  private static preferences: preferences.Preferences | null = null;

  static async init(context: common.Context): Promise<void> {
    if (StorageUtil.preferences === null) {
      StorageUtil.preferences = await preferences.getPreferences(context, STORE_NAME);
    }
  }

  static async clearLoginInfo(): Promise<void> {
    if (StorageUtil.preferences === null) {
      return;
    }
    await StorageUtil.preferences.delete(KEY_TOKEN);
    await StorageUtil.preferences.delete(KEY_USERNAME);
    await StorageUtil.preferences.delete(KEY_USER_ID);
    await StorageUtil.preferences.flush();
    console.info('StorageUtil', 'clearLoginInfo success');
  }

}
