import { common } from '@kit.AbilityKit';
import { updateManager } from '@kit.AppGalleryKit';

export enum AppUpdateResult {
  CURRENT,
  DIALOG_SHOWN,
  UNAVAILABLE,
  DEFERRED,
}

/** 启动检查和个人页手动检查共用一条应用市场链路。 */
export class AppUpdateService {
  private static readonly instance: AppUpdateService = new AppUpdateService();
  private context?: common.UIAbilityContext;
  private foreground: boolean = false;
  private automaticStarted: boolean = false;
  private pending?: Promise<AppUpdateResult>;

  static getInstance(): AppUpdateService {
    return AppUpdateService.instance;
  }

  setForeground(foreground: boolean): void {
    this.foreground = foreground;
    this.startAutomatic();
  }

  onStartupPageReady(context: common.UIAbilityContext): void {
    if (this.automaticStarted) return;
    this.context = context;
    this.startAutomatic();
  }

  checkManually(context: common.UIAbilityContext): Promise<AppUpdateResult> {
    this.automaticStarted = true;
    if (!this.pending) this.context = undefined;
    return this.check(context).then((result: AppUpdateResult) => {
      // 手动检查时如果刚好退出后台，保留 context 以便重新进入前台再试；
      // 否则 automaticStarted 永远为 true，启动自动检查再也不会恢复。
      if (result === AppUpdateResult.DEFERRED) {
        this.context = context;
        this.automaticStarted = false;
        this.startAutomatic();
      }
      return result;
    });
  }

  private startAutomatic(): void {
    const context = this.context;
    if (!this.foreground || !context || this.automaticStarted) return;
    this.automaticStarted = true;
    this.check(context).then((result: AppUpdateResult) => {
      // 如果检测期间退到后台，等下次回前台再显示更新。
      if (result === AppUpdateResult.DEFERRED) {
        this.automaticStarted = false;
        this.startAutomatic();
      } else {
        this.context = undefined;
      }
    });
  }

  private check(context: common.UIAbilityContext): Promise<AppUpdateResult> {
    if (this.pending) return this.pending;
    this.pending = this.checkAndShow(context).finally(() => {
      this.pending = undefined;
    });
    return this.pending;
  }

  private async checkAndShow(context: common.UIAbilityContext): Promise<AppUpdateResult> {
    try {
      const result = await updateManager.checkAppUpdate(context);
      if (result.updateAvailable === updateManager.UpdateAvailableCode.LATER_VERSION_NOT_EXIST) {
        return AppUpdateResult.CURRENT;
      }
      if (result.updateAvailable !== updateManager.UpdateAvailableCode.LATER_VERSION_EXIST) {
        return AppUpdateResult.UNAVAILABLE;
      }
      if (!this.foreground) return AppUpdateResult.DEFERRED;
      const shown = await updateManager.showUpdateDialog(context);
      return shown === updateManager.ShowUpdateResultCode.SHOW_DIALOG_SUCCESS
        ? AppUpdateResult.DIALOG_SHOWN : AppUpdateResult.UNAVAILABLE;
    } catch {
      return this.foreground ? AppUpdateResult.UNAVAILABLE : AppUpdateResult.DEFERRED;
    }
  }
}
