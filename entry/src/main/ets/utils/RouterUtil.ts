/**
 * 页面路由封装，对应原 Android 端 Intent + startActivity
 */
import { router } from '@kit.ArkUI';

const TAG = 'RouterUtil';

export type ReplaceType = 'replaceUrl' | 'pushUrl';

export class RouterUtil {
  /**
   * 替换当前页面（对应原 startActivity + finish）
   */
  static replace(url: string, params?: Record<string, string>): void {
    try {
      router.replaceUrl({
        url,
        params: params ?? {},
      });
      console.info(TAG, `replace to ${url}`);
    } catch {
      console.error(TAG, 'replace failed');
    }
  }

  /**
   * 压栈新页面（对应原 startActivity 不 finish）
   */
  static push(url: string, params?: Record<string, string>): void {
    try {
      router.pushUrl({
        url,
        params: params ?? {},
      });
      console.info(TAG, `push to ${url}`);
    } catch {
      console.error(TAG, 'push failed');
    }
  }

  /**
   * 当前页前面是否还有上一页。路由栈 index 从 1 开始，只有一页时返回 false。
   */
  static canGoBack(): boolean {
    try {
      const state = router.getState();
      return !!state && state.index > 1;
    } catch {
      return false;
    }
  }

  /**
   * 返回上一页。若当前页已经是路由栈根页面（系统应用恢复、快捷入口直达等），
   * router.back() 会直接退回手机桌面，这里改为回到主页，避免退出应用。
   */
  static back(fallback: string = 'pages/main/MainPage'): void {
    if (RouterUtil.canGoBack()) {
      router.back();
      return;
    }
    RouterUtil.replace(fallback);
  }

  // ── 业务专用快捷方法 ──

  static toMain(): void {
    RouterUtil.replace('pages/main/MainPage');
  }

  static toLogin(): void {
    RouterUtil.replace('pages/login/LoginPage');
  }
}



