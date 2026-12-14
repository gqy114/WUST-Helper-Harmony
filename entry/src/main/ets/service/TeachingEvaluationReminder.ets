import { common, wantAgent } from '@kit.AbilityKit';
import { notificationManager } from '@kit.NotificationKit';
import { CampusHomeApi } from '../net/CampusHomeApi';
import type { EvaluationBatch, EvaluationCourse } from '../net/CampusHomeApi';
import { isEvaluationBatchOpen, pendingEvaluationCount } from '../model/TeachingEvaluation';
import { AppStorage } from '../store/AppStorage';

const NOTIFICATION_ID: number = 1413830145;
const CHECK_INTERVAL_MS: number = 60000;
const PERMISSION_REQUESTED: string = 'teachingEvaluationNotificationPermissionRequested';

export class TeachingEvaluationReminder {
  private static foreground: boolean = false;
  private static running: boolean = false;
  private static queued?: common.UIAbilityContext;
  private static lastCheck: number = 0;
  private static lastEpoch: number = -1;

  static setForeground(value: boolean): void { TeachingEvaluationReminder.foreground = value; }

  static async cancel(): Promise<void> {
    await notificationManager.cancel(NOTIFICATION_ID).catch(() => {});
  }

  static async check(context: common.UIAbilityContext, force: boolean = false): Promise<void> {
    if (!TeachingEvaluationReminder.foreground) return;
    if (TeachingEvaluationReminder.running) {
      if (force) TeachingEvaluationReminder.queued = context;
      return;
    }
    const storage = AppStorage.getInstance();
    const epoch = storage.getSessionEpoch();
    if (!force && TeachingEvaluationReminder.lastEpoch === epoch &&
      Date.now() - TeachingEvaluationReminder.lastCheck < CHECK_INTERVAL_MS) return;
    TeachingEvaluationReminder.running = true;
    try {
      const sid = await storage.getStudentId();
      if (!sid || !await storage.getIsLogin() || await storage.getIsGraduate() || !await storage.getToken() ||
        !TeachingEvaluationReminder.isCurrent(epoch)) return;
      TeachingEvaluationReminder.lastEpoch = epoch;
      TeachingEvaluationReminder.lastCheck = Date.now();

      const key = 'teachingEvaluationNotified:' + sid;
      const seen = TeachingEvaluationReminder.parseSeen(await storage.getSettingString(key, '[]'));
      const batches = await CampusHomeApi.evaluation<EvaluationBatch[]>('batches', undefined, true);
      if (!Array.isArray(batches)) return;
      let remaining = 0;
      let checkedAll = true;
      const unseen: string[] = [];
      for (const batch of batches) {
        if (!TeachingEvaluationReminder.isCurrent(epoch)) return;
        if (!isEvaluationBatchOpen(batch)) continue;
        try {
          const courses = await CampusHomeApi.evaluation<EvaluationCourse[]>('courses', { batchQuery: batch.query }, true);
          if (!Array.isArray(courses)) {
            checkedAll = false;
            continue;
          }
          const count = pendingEvaluationCount(courses);
          remaining += count;
          if (count && !seen.includes(batch.query) && !unseen.includes(batch.query)) unseen.push(batch.query);
        } catch {
          checkedAll = false;
        }
      }
      if (!TeachingEvaluationReminder.isCurrent(epoch)) return;
      if (!remaining && checkedAll) await TeachingEvaluationReminder.cancel();
      if (!unseen.length || !await TeachingEvaluationReminder.ensurePermission(context, epoch)) return;

      const agent = await wantAgent.getWantAgent({
        wants: [{ bundleName: context.abilityInfo.bundleName, abilityName: context.abilityInfo.name,
          parameters: { widgetRoute: 'pages/campus/TeachingEvaluationPage' } }],
        operationType: wantAgent.OperationType.START_ABILITY,
        requestCode: NOTIFICATION_ID,
        wantAgentFlags: [wantAgent.WantAgentFlags.UPDATE_PRESENT_FLAG],
      });
      if (!TeachingEvaluationReminder.isCurrent(epoch)) return;
      await notificationManager.publish({
        id: NOTIFICATION_ID, wantAgent: agent, tapDismissed: true,
        notificationSlotType: notificationManager.SlotType.SERVICE_INFORMATION,
        content: {
          notificationContentType: notificationManager.ContentType.NOTIFICATION_CONTENT_BASIC_TEXT,
          normal: { title: '你有未完成的教学评价', text: `有 ${remaining} 门课程待提交，点击查看学生评价。` },
        },
      });
      if (!storage.isSessionCurrent(epoch)) {
        await TeachingEvaluationReminder.cancel();
        return;
      }
      await storage.setSettingString(key, JSON.stringify(seen.concat(unseen).slice(-128)));
    } catch {
      // 评教提醒使用已有会话，失败时保留已提醒记录并等待下次前台检查。
    } finally {
      TeachingEvaluationReminder.running = false;
      const queued = TeachingEvaluationReminder.queued;
      TeachingEvaluationReminder.queued = undefined;
      if (queued) TeachingEvaluationReminder.check(queued, true);
    }
  }

  private static isCurrent(epoch: number): boolean {
    return TeachingEvaluationReminder.foreground && AppStorage.getInstance().isSessionCurrent(epoch);
  }

  private static parseSeen(raw: string): string[] {
    try {
      const result = JSON.parse(raw) as string[];
      if (Array.isArray(result)) return result.filter((item: string) => typeof item === 'string');
    } catch {}
    return [];
  }

  private static async ensurePermission(context: common.UIAbilityContext, epoch: number): Promise<boolean> {
    if (await notificationManager.isNotificationEnabled()) return true;
    const storage = AppStorage.getInstance();
    if (await storage.getSettingBool(PERMISSION_REQUESTED, false) ||
      !TeachingEvaluationReminder.isCurrent(epoch)) return false;
    await storage.setSettingBool(PERMISSION_REQUESTED, true);
    if (TeachingEvaluationReminder.isCurrent(epoch)) await notificationManager.requestEnableNotification(context);
    return notificationManager.isNotificationEnabled();
  }
}
