/** 志愿者证书记录展示与尺寸相关的纯函数。 */

/** 与 Android 端 SimpleDateFormat("yyyy年MM月dd日", Locale.CHINA) 一致。 */
export function formatCertificateDate(date: Date): string {
  const month: number = date.getMonth() + 1;
  const day: number = date.getDate();
  const mm: string = month < 10 ? `0${month}` : `${month}`;
  const dd: string = day < 10 ? `0${day}` : `${day}`;
  return `${date.getFullYear()}年${mm}月${dd}日`;
}

export function certificateName(name: string | undefined): string {
  const value: string = (name || '').trim();
  return value.length > 0 ? value : '同学';
}

/**
 * 证书预览宽度（vp）：屏幕宽度减去左右边距，并限制在 280–400 之间，
 * 保证小屏不溢出、大屏不会把证书拉得过大。
 */
export function certificateWidth(screenWidthVp: number): number {
  if (!Number.isFinite(screenWidthVp) || screenWidthVp <= 0) return 340;
  return Math.max(280, Math.min(400, Math.floor(screenWidthVp - 32)));
}
