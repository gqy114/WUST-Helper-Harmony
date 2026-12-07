import { bundleManager } from '@kit.AbilityKit';

/**
 * 应用版本信息。
 *
 * 优先读取安装包版本。发布测试会检查兜底值与 AppScope/app.json5 一致。
 */
export class AppVersion {
  private static readonly fallback: string = '1.0.7';
  private static cached: string = '';

  static versionName(): string {
    if (AppVersion.cached) return AppVersion.cached;
    try {
      const info = bundleManager.getBundleInfoForSelfSync(bundleManager.BundleFlag.GET_BUNDLE_INFO_DEFAULT);
      const versionName = (info.versionName || '').trim();
      if (versionName) AppVersion.cached = versionName;
      return AppVersion.cached;
    } catch (error) {
      console.warn('AppVersion', `read version failed: ${JSON.stringify(error)}`);
      return AppVersion.cached;
    }
  }

  /** 页面显示带 v 前缀的版本。 */
  static label(): string {
    const name = AppVersion.versionName();
    return `v${name || AppVersion.fallback}`;
  }
}
