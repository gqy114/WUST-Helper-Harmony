import { http } from '@kit.NetworkKit';
import { fileIo, fileUri } from '@kit.CoreFileKit';
import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { image } from '@kit.ImageKit';
import { util } from '@kit.ArkTS';
import { assetPath, CampusMap, MapManifest, parseCampusMap } from '../model/CampusMap';

const BASE = 'https://pub-7064d512e20347ffb55a56fda3c82a3b.r2.dev/campus-map/';
const INDEX_LIMIT = 2 * 1024 * 1024;
const IMAGE_LIMIT = 12 * 1024 * 1024;
const CACHE_LIMIT = 64 * 1024 * 1024;

interface CacheFile {
  name: string;
  size: number;
}

export interface CampusMapImage {
  uri: string;
  ratio: number;
}

export class CampusMapStore {
  private readonly root: string;

  constructor(filesDir: string) {
    this.root = filesDir + '/campus-map';
  }

  cached(): CampusMap[] {
    try {
      return parseCampusMap(this.decode(this.read(this.root + '/current.json', INDEX_LIMIT)));
    } catch {
      return [];
    }
  }

  async refresh(): Promise<CampusMap[]> {
    const manifest = JSON.parse(this.decode(await this.fetch('manifest.json', 64 * 1024))) as MapManifest;
    const relative = assetPath(manifest.data?.sha256, 'data');
    if (manifest.data.file !== relative || !manifest.images) throw new Error('地图清单无效');
    const data = await this.fetch(relative, INDEX_LIMIT);
    await this.verify(data, manifest.data.sha256);
    const campuses = parseCampusMap(this.decode(data));
    for (const campus of campuses) {
      const entry = manifest.images[campus.id];
      if (!entry || entry.sha256 !== campus.image || entry.file !== assetPath(campus.image, 'image')) {
        throw new Error('地图索引与底图不匹配');
      }
    }
    // 首屏底图可用时才替换离线索引，避免网络中断后失去上一份地图。
    await this.loadImage(campuses[0]);
    this.commit(this.root + '/current.json', data);
    this.cleanupCache(campuses);
    return campuses;
  }

  /** 清单更新成功后只保留当前清单底图，并清理临时文件和旧版本资源。 */
  private cleanupCache(campuses: CampusMap[]): void {
    try {
      const keep: Set<string> = new Set<string>();
      keep.add('current.json');
      for (const campus of campuses) keep.add(`${campus.image}.webp`);
      const entries: string[] = fileIo.listFileSync(this.root);
      const removable: CacheFile[] = [];
      let total = 0;
      for (const rawName of entries) {
        const name = rawName || '';
        if (!name || name === '.' || name === '..') continue;
        if (name.endsWith('.part')) {
          try { fileIo.unlinkSync(this.root + '/' + name); } catch {}
          continue;
        }
        let size = 0;
        try { size = Number(fileIo.statSync(this.root + '/' + name).size) || 0; } catch { continue; }
        if (keep.has(name)) {
          total += size;
        } else {
          removable.push({ name, size });
        }
      }
      // 先删掉不再被当前清单引用的旧图。即使当前资源已经接近上限，
      // 也不删除当前清单图片，保证离线地图仍可用。
      for (const entry of removable) {
        if (total <= CACHE_LIMIT || !keep.has(entry.name)) {
          try { fileIo.unlinkSync(this.root + '/' + entry.name); } catch {}
        }
      }
    } catch {
      // 清理失败不影响刚刚提交的可用地图。
    }
  }

  async loadImage(campus: CampusMap): Promise<CampusMapImage> {
    const relative = assetPath(campus.image, 'image');
    const path = this.root + '/' + campus.image + '.webp';
    let bytes: ArrayBuffer;
    let cached = false;
    try {
      bytes = this.read(path, IMAGE_LIMIT);
      await this.verify(bytes, campus.image);
      cached = true;
    } catch {
      bytes = await this.fetch(relative, IMAGE_LIMIT);
      await this.verify(bytes, campus.image);
    }
    const source = image.createImageSource(bytes);
    try {
      const info = await source.getImageInfo();
      const width = info.size.width;
      const height = info.size.height;
      if (width <= 0 || height <= 0 || width * height > 16000000) throw new Error('地图底图尺寸无效');
      if (!cached) this.commit(path, bytes);
      return { uri: fileUri.getUriFromPath(path), ratio: width / height };
    } finally {
      await source.release();
    }
  }

  private decode(data: ArrayBuffer): string {
    return util.TextDecoder.create('utf-8').decodeToString(new Uint8Array(data));
  }

  private read(path: string, limit: number): ArrayBuffer {
    const size = fileIo.statSync(path).size;
    if (size <= 0 || size > limit) throw new Error('地图缓存大小无效');
    const file = fileIo.openSync(path, fileIo.OpenMode.READ_ONLY);
    try {
      const data = new ArrayBuffer(size);
      if (fileIo.readSync(file.fd, data) !== size) throw new Error('地图缓存读取不完整');
      return data;
    } finally {
      fileIo.closeSync(file);
    }
  }

  private commit(path: string, data: ArrayBuffer): void {
    if (!fileIo.accessSync(this.root)) fileIo.mkdirSync(this.root, true);
    const temp = path + '.part';
    const file = fileIo.openSync(temp, fileIo.OpenMode.CREATE | fileIo.OpenMode.WRITE_ONLY | fileIo.OpenMode.TRUNC);
    try {
      if (fileIo.writeSync(file.fd, data) !== data.byteLength) throw new Error('地图缓存写入不完整');
    } finally {
      fileIo.closeSync(file);
    }
    fileIo.renameSync(temp, path);
  }

  private async verify(bytes: ArrayBuffer, expected: string): Promise<void> {
    const md = cryptoFramework.createMd('SHA256');
    await md.update({ data: new Uint8Array(bytes) });
    const digest = await md.digest();
    const actual = Array.from(digest.data).map((value: number) => value.toString(16).padStart(2, '0')).join('');
    if (actual !== expected) throw new Error('地图下载校验失败');
  }

  private async fetch(relative: string, limit: number): Promise<ArrayBuffer> {
    const request = http.createHttp();
    try {
      const response = await request.request(BASE + relative, {
        method: http.RequestMethod.GET,
        expectDataType: http.HttpDataType.ARRAY_BUFFER,
        connectTimeout: 12000,
        readTimeout: 35000,
        maxLimit: limit,
        usingCache: false,
      });
      if (response.responseCode !== 200 || !(response.result instanceof ArrayBuffer) ||
        response.result.byteLength === 0 || response.result.byteLength > limit) {
        throw new Error('地图下载失败');
      }
      return response.result;
    } finally {
      request.destroy();
    }
  }
}
