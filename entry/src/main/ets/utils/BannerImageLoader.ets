import { http } from '@kit.NetworkKit';
import { image } from '@kit.ImageKit';

/**
 * 临时失败（断网/超时）只短时间屏蔽，避免恢复网络后整个进程都不再重试。
 */
const RETRY_AFTER_MS: number = 30_000;
const MAX_FAILED_ENTRIES: number = 256;
/** 轮播图解码缓存上限，超出后按 LRU 淘汰不在展示中的图片。 */
const MAX_CACHE_BYTES: number = 24 * 1024 * 1024;
const MAX_DECODE_WIDTH: number = 1440;
const MAX_DECODE_HEIGHT: number = 720;

interface BannerCacheEntry {
  pixelMap: image.PixelMap;
  bytes: number;
}

/**
 * Banner 图片加载器。
 *
 * - 按实际显示尺寸解码，避免原图直接进内存；
 * - 同一 URL + 尺寸的并发请求合并；
 * - 全局 LRU 缓存，超过上限时释放不再展示的 PixelMap。
 */
export class BannerImageLoader {
  private static readonly cache: Map<string, BannerCacheEntry> = new Map();
  private static readonly inflight: Map<string, Promise<image.PixelMap | undefined>> = new Map();
  // 当前轮播展示的 URL 和解码尺寸；淘汰时跳过，避免释放使用中的图片。
  private static activeKeys: string[] = [];
  private static totalBytes: number = 0;
  private static cacheGeneration: number = 0;
  private static readonly failedAt: Map<string, number> = new Map();

  static setActive(keys: string[]): void {
    BannerImageLoader.activeKeys = keys.slice();
    BannerImageLoader.evictIfNeeded();
  }

  static owns(pixelMap: image.PixelMap): boolean {
    return BannerImageLoader.keyOf(pixelMap).length > 0;
  }

  static keyOf(pixelMap: image.PixelMap): string {
    for (const pair of BannerImageLoader.cache) {
      if (pair[1].pixelMap === pixelMap) return pair[0];
    }
    return '';
  }

  static generation(): number { return BannerImageLoader.cacheGeneration; }

  static cacheBytes(): number { return BannerImageLoader.totalBytes; }

  static clearCache(): void {
    BannerImageLoader.cacheGeneration++;
    for (const pair of BannerImageLoader.cache) {
      if (!BannerImageLoader.isActive(pair[0])) pair[1].pixelMap.release();
    }
    // 正在展示的图交给页面释放引用，避免清理时使组件持有的 PixelMap 失效。
    BannerImageLoader.cache.clear();
    BannerImageLoader.inflight.clear();
    BannerImageLoader.totalBytes = 0;
    BannerImageLoader.clearFailures();
  }

  static clearFailures(): void {
    BannerImageLoader.failedAt.clear();
  }

  private static recentlyFailed(key: string): boolean {
    BannerImageLoader.pruneFailures();
    const at = BannerImageLoader.failedAt.get(key);
    if (at === undefined) return false;
    if (Date.now() - at >= RETRY_AFTER_MS) {
      BannerImageLoader.failedAt.delete(key);
      return false;
    }
    return true;
  }

  private static markFailed(key: string): void {
    BannerImageLoader.pruneFailures();
    BannerImageLoader.failedAt.set(key, Date.now());
    while (BannerImageLoader.failedAt.size > MAX_FAILED_ENTRIES) {
      let oldestKey = '';
      let oldestAt = Number.MAX_SAFE_INTEGER;
      for (const pair of BannerImageLoader.failedAt) {
        if (pair[1] < oldestAt) {
          oldestKey = pair[0];
          oldestAt = pair[1];
        }
      }
      if (!oldestKey) break;
      BannerImageLoader.failedAt.delete(oldestKey);
    }
  }

  private static pruneFailures(now: number = Date.now()): void {
    for (const pair of BannerImageLoader.failedAt) {
      if (now - pair[1] >= RETRY_AFTER_MS) BannerImageLoader.failedAt.delete(pair[0]);
    }
  }

  private static isActive(key: string): boolean {
    return BannerImageLoader.activeKeys.indexOf(key) >= 0;
  }

  private static touch(key: string, entry: BannerCacheEntry): void {
    BannerImageLoader.cache.delete(key);
    BannerImageLoader.cache.set(key, entry);
  }

  private static evictIfNeeded(incomingBytes: number = 0): void {
    while (BannerImageLoader.totalBytes + incomingBytes > MAX_CACHE_BYTES) {
      let victimKey = '';
      let victim: BannerCacheEntry | undefined = undefined;
      for (const pair of BannerImageLoader.cache) {
        if (!BannerImageLoader.isActive(pair[0])) {
          victimKey = pair[0];
          victim = pair[1];
          break;
        }
      }
      // 使用中的图片不能释放；窗口宽度变化时由调用方把新旧像素都标记为 active。
      if (!victim) break;
      BannerImageLoader.cache.delete(victimKey);
      BannerImageLoader.totalBytes = Math.max(0, BannerImageLoader.totalBytes - victim.bytes);
      victim.pixelMap.release();
    }
  }

  static displayKey(url: string, width: number, height: number): string {
    const decodeWidth = Math.max(1, Math.min(Math.round(width > 0 ? width : 360), MAX_DECODE_WIDTH));
    const decodeHeight = Math.max(1, Math.min(Math.round(height > 0 ? height : 150), MAX_DECODE_HEIGHT));
    return `${url.trim()}@${decodeWidth}x${decodeHeight}`;
  }

  private static async fetchPixelMap(url: string, width: number, height: number): Promise<image.PixelMap | undefined> {
    let request: http.HttpRequest | undefined = undefined;
    try {
      request = http.createHttp();
      const response = await request.request(url, {
        method: http.RequestMethod.GET,
        expectDataType: http.HttpDataType.ARRAY_BUFFER,
        connectTimeout: 10000,
        readTimeout: 20000,
        usingCache: true,
      });
      // 只接受 2xx；部分图床的 404 会返回占位/错误图，不能当作轮播内容。
      if (response.responseCode < 200 || response.responseCode >= 300) return undefined;
      const body = response.result as ArrayBuffer;
      if (!body || body.byteLength === 0) return undefined;
      const source = image.createImageSource(body);
      try {
        const decodeWidth = Math.max(1, Math.min(Math.round(width), MAX_DECODE_WIDTH));
        const decodeHeight = Math.max(1, Math.min(Math.round(height), MAX_DECODE_HEIGHT));
        const size = (await source.getImageInfo()).size;
        if (size.width <= 0 || size.height <= 0) return undefined;
        const scale = Math.min(1, decodeWidth / size.width, decodeHeight / size.height);
        const pixelMap = await source.createPixelMap({
          desiredSize: {
            width: Math.max(1, Math.round(size.width * scale)),
            height: Math.max(1, Math.round(size.height * scale))
          }
        });
        return pixelMap;
      } finally {
        source.release();
      }
    } catch (error) {
      console.warn('BannerImageLoader', `load banner failed: ${JSON.stringify(error)}`);
      return undefined;
    } finally {
      if (request) request.destroy();
    }
  }

  /** 同步取缓存，用于轮播切回已解码图片时首帧直接显示，避免占位一闪。 */
  static peek(url: string, displayWidth: number = 0, displayHeight: number = 0): image.PixelMap | undefined {
    const key = (url || '').trim();
    if (!key) return undefined;
    const width = displayWidth > 0 ? displayWidth : 360;
    const height = displayHeight > 0 ? displayHeight : 150;
    const cacheKey = BannerImageLoader.displayKey(key, width, height);
    const cached = BannerImageLoader.cache.get(cacheKey);
    if (!cached) return undefined;
    BannerImageLoader.touch(cacheKey, cached);
    return cached.pixelMap;
  }

  static async load(url: string, displayWidth: number = 0, displayHeight: number = 0): Promise<image.PixelMap | undefined> {
    const key = (url || '').trim();
    if (!key) return undefined;
    const width = displayWidth > 0 ? displayWidth : 360;
    const height = displayHeight > 0 ? displayHeight : 150;
    const cacheKey = BannerImageLoader.displayKey(key, width, height);
    const cached = BannerImageLoader.cache.get(cacheKey);
    if (cached) {
      BannerImageLoader.touch(cacheKey, cached);
      return cached.pixelMap;
    }
    if (BannerImageLoader.recentlyFailed(cacheKey)) return undefined;

    const pending = BannerImageLoader.inflight.get(cacheKey);
    if (pending) return pending;

    const generation = BannerImageLoader.cacheGeneration;
    const task: Promise<image.PixelMap | undefined> = (async (): Promise<image.PixelMap | undefined> => {
      const pixelMap = await BannerImageLoader.fetchPixelMap(key, width, height);
      if (generation !== BannerImageLoader.cacheGeneration) {
        if (pixelMap) pixelMap.release();
        return undefined;
      }
      if (!pixelMap) {
        BannerImageLoader.markFailed(cacheKey);
        return undefined;
      }
      const bytes = pixelMap.getPixelBytesNumber();
      if (bytes > MAX_CACHE_BYTES) {
        pixelMap.release();
        return undefined;
      }
      BannerImageLoader.evictIfNeeded(bytes);
      if (BannerImageLoader.totalBytes + bytes > MAX_CACHE_BYTES) {
        pixelMap.release();
        return undefined;
      }
      const entry: BannerCacheEntry = { pixelMap, bytes };
      BannerImageLoader.cache.set(cacheKey, entry);
      BannerImageLoader.totalBytes += bytes;
      BannerImageLoader.failedAt.delete(cacheKey);
      return pixelMap;
    })();
    BannerImageLoader.inflight.set(cacheKey, task);
    try {
      return await task;
    } finally {
      if (BannerImageLoader.inflight.get(cacheKey) === task) BannerImageLoader.inflight.delete(cacheKey);
    }
  }
}
