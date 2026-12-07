import { notificationManager } from '@kit.NotificationKit';
import { AppStorage } from '../store/AppStorage';
import { CampusWallApi } from '../net/CampusWallApi';

export class CommunityNoticeService {
  private static busy: boolean = false;
  private static foreground: boolean = true;

  static setForeground(value: boolean): void { CommunityNoticeService.foreground = value; }

  static async check(): Promise<void> {
    if (CommunityNoticeService.busy || !CommunityNoticeService.foreground) return;
    CommunityNoticeService.busy = true;
    const storage = AppStorage.getInstance();
    const epoch = storage.getSessionEpoch();
    try {
      const sid = await storage.getStudentId();
      if (!sid || !await storage.getIsLogin() || !await notificationManager.isNotificationEnabled()) return;
      if (!await storage.getSettingBool('atNotify', true) && !await storage.getSettingBool('replyNotify', true)) return;
      const key = 'communityNoticeCursor:' + sid;
      const cursor = await storage.getSettingNumber(key, 0);
      const page = await CampusWallApi.notifications();
      if (!storage.isSessionCurrent(epoch)) return;
      const newest = page.latestId ?? 0;
      if (!cursor) {
        await storage.setSettingNumber(key, newest > 0 ? newest : -1);
        return;
      }
      const items = page.items.slice().reverse();
      let seen = cursor;
      for (const item of items) {
        const id = item.id ?? 0;
        if (id <= cursor || !Number.isSafeInteger(id)) continue;
        if (!storage.isSessionCurrent(epoch) || !CommunityNoticeService.foreground) return;
        const type = item.eventType === 'mention' ? 'atNotify' : (item.eventType === 'reply' ? 'replyNotify' : '');
        if (type && !item.readAt && await storage.getSettingBool(type, true)) {
          const since = await storage.getSettingNumber(type + ':since', 0);
          const time = Date.parse(item.createdAt ?? '');
          if (storage.isSessionCurrent(epoch) && await storage.getSettingBool(type, true) &&
            (!since || (Number.isFinite(time) && time >= since))) {
            const action = type === 'atNotify' ? '提到了你' : '回复了你的帖子';
            await notificationManager.publish({
              id: 900000 + id % 100000,
              content: { notificationContentType: notificationManager.ContentType.NOTIFICATION_CONTENT_BASIC_TEXT,
                normal: { title: '校园社区 · ' + action, text: '打开武科大助手查看' } }
            });
          }
        }
        seen = Math.max(seen, id);
        if (storage.isSessionCurrent(epoch)) await storage.setSettingNumber(key, seen);
      }
    } catch {
      console.warn('CommunityNotice', 'notification refresh failed');
    } finally {
      CommunityNoticeService.busy = false;
    }
  }
}
