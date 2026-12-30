import { notificationManager } from '@kit.NotificationKit';
import { wantAgent } from '@kit.AbilityKit';
import { AppStorage } from '../store/AppStorage';
import { CampusWallApi, CampusWallNotification } from '../net/CampusWallApi';

interface CommunityNoticeRoute {
  route: string;
  params: CommunityNoticeParams;
}

interface CommunityNoticeParams {
  id?: string;
  postId?: string;
  source?: string;
}

export class CommunityNoticeService {
  private static busy: boolean = false;
  private static foreground: boolean = true;

  static setForeground(value: boolean): void { CommunityNoticeService.foreground = value; }

  /**
   * 通知 ID 不能只取数据库 id 的低位。回复、@提醒和其他事件可能共用一组
   * 自增序列，低位截断会让新通知覆盖系统通知栏里的旧通知。
   */
  private static notificationId(item: CampusWallNotification): number {
    const seed = `${item.eventType || 'community'}|${item.targetType || ''}|${item.postId || item.targetId || ''}|${item.id || ''}`;
    let hash = 2166136261;
    for (let i = 0; i < seed.length; i++) {
      hash = (hash * 31 + seed.charCodeAt(i)) >>> 0;
    }
    return 900000 + ((hash >>> 0) % 100000000);
  }

  private static noticeRoute(item: CampusWallNotification): CommunityNoticeRoute {
    if (item.targetType === 'cat_reply') {
      return { route: 'pages/campus/CampusCatPage', params: {} };
    }
    if ((item.postId || 0) > 0) {
      const tag = (item.postTag || '').toLowerCase().replace(/-/g, '_');
      if (tag === 'book_trade' || tag === 'book' || tag === 'secondhand' || tag === 'second_hand_book') {
        return { route: 'pages/campus/SecondHandBookDetailPage', params: { postId: String(item.postId), source: 'community' } };
      }
      return { route: 'pages/campus/CampusPostDetailPage', params: { id: String(item.postId) } };
    }
    return { route: 'pages/campus/CommunityNotificationsPage', params: {} };
  }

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
            const target = CommunityNoticeService.noticeRoute(item);
            const agent = await wantAgent.getWantAgent({
              wants: [{ bundleName: 'wust.linghang.wusthelper', abilityName: 'EntryAbility',
                parameters: { notificationRoute: target.route, notificationParams: target.params } }],
              operationType: wantAgent.OperationType.START_ABILITY,
              requestCode: CommunityNoticeService.notificationId(item),
              wantAgentFlags: [wantAgent.WantAgentFlags.UPDATE_PRESENT_FLAG]
            });
            if (!storage.isSessionCurrent(epoch) || !CommunityNoticeService.foreground) return;
            await notificationManager.publish({
              id: CommunityNoticeService.notificationId(item),
              wantAgent: agent,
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
