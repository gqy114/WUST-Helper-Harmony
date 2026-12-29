/**
 * HomeworkSyncer.ets — 作业安排同步编排
 *
 * 迁移来源：AndroidWustHelper HomeworkActivity.startPlatformImportQueue
 * 负责：按平台顺序执行导入器、合并快照、处理登录失效与错误提示。
 */
import { HomeworkSnapshot, PlatformSyncState, findPlatform, findPlatformState } from '../model/HomeworkModels';
import { HomeworkAccount, HomeworkStore } from './HomeworkStore';
import { HomeworkAuthExpired, ImportResult, ProgressListener } from './homework/ImportTypes';
import { ChaoxingImporter } from './homework/ChaoxingImporter';
import { PtaImporter } from './homework/PtaImporter';
import { ZhihuishuImporter } from './homework/ZhihuishuImporter';
import { PLATFORM_CHAOXING, PLATFORM_PTA, PLATFORM_ZHIHUISHU } from '../model/HomeworkModels';

const TAG = 'HomeworkSyncer';

export class SyncOutcome {
  snapshot: HomeworkSnapshot = new HomeworkSnapshot();
  message: string = '';
  /** 需要重新登录的平台，非空时页面直接拉起登录页。 */
  reloginPlatformId: string = '';
}

export class HomeworkSyncer {
  static async importPlatform(platformId: string, cookies: Record<string, string>,
    onProgress: ProgressListener): Promise<ImportResult> {
    if (platformId === PLATFORM_CHAOXING) {
      return ChaoxingImporter.importAll(cookies, onProgress);
    }
    if (platformId === PLATFORM_PTA) {
      return PtaImporter.importAll(cookies, onProgress);
    }
    if (platformId === PLATFORM_ZHIHUISHU) {
      return ZhihuishuImporter.importAll(cookies, onProgress);
    }
    throw new Error('暂不支持该平台');
  }

  static async sync(account: HomeworkAccount, platformIds: string[],
    onProgress: ProgressListener): Promise<SyncOutcome> {
    const store = HomeworkStore.getInstance();
    const outcome = new SyncOutcome();
    outcome.snapshot = await store.loadSnapshot(account);

    const succeeded: string[] = [];
    const expired: string[] = [];
    const failures: string[] = [];
    let lastState: PlatformSyncState | null = null;

    for (let i = 0; i < platformIds.length; i++) {
      if (!store.isCurrent(account)) break;
      const platformId = platformIds[i];
      const spec = findPlatform(platformId);
      if (!spec) continue;
      try {
        const cookies = await store.loadCookies(account, platformId);
        if (!store.isCurrent(account)) break;
        if (!store.hasRequiredCookies(spec.requiredCookies, cookies)) throw new HomeworkAuthExpired('请重新登录');
        onProgress(`正在获取${spec.name}课程...`);
        const result = await HomeworkSyncer.importPlatform(platformId, cookies, (text: string) => {
          onProgress(text);
        });
        if (!store.isCurrent(account)) break;
        outcome.snapshot = await store.mergeImport(account, platformId, result.state, result.courses, result.items);
        succeeded.push(spec.name);
        lastState = findPlatformState(outcome.snapshot, platformId);
      } catch (err) {
        if (err instanceof HomeworkAuthExpired) {
          expired.push(spec.name);
          outcome.snapshot = await store.markPlatformExpired(account, platformId);
          if (!outcome.reloginPlatformId && platformIds.length === 1) {
            outcome.reloginPlatformId = platformId;
          }
        } else {
          const message = err instanceof Error ? err.message : '请检查网络后重试';
          failures.push(`${spec.name}：${message}`);
        }
        console.warn(TAG, `sync ${platformId} failed`);
      }
    }

    if (platformIds.length === 1 && expired.length === 1) {
      outcome.message = failures.length > 0 ? failures[0] : `${expired[0]}登录已过期，请重新登录`;
      return outcome;
    }

    if (succeeded.length > 0) {
      if (platformIds.length === 1 && lastState !== null) {
        outcome.message = `已更新 ${lastState.courseCount} 门课，${lastState.workCount} 份作业、${lastState.examCount} 场考试`;
      } else {
        let message = `已更新 ${succeeded.join('、')}`;
        if (expired.length > 0) message += `，${expired.join('、')}需重新登录`;
        if (failures.length > 0) message += '，部分平台刷新失败';
        outcome.message = message;
      }
    } else if (expired.length > 0) {
      outcome.message = `${expired.join('、')}登录已过期，请点击对应平台重新登录`;
    } else if (failures.length > 0) {
      outcome.message = `刷新失败：${failures[0]}`;
    } else {
      outcome.message = '没有可同步的平台';
    }
    return outcome;
  }
}
