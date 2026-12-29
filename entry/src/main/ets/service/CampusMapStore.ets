import { http } from '@kit.NetworkKit';
import { fileIo, fileUri } from '@kit.CoreFileKit';
import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { image } from '@kit.ImageKit';
import { util } from '@kit.ArkTS';
import { assetPath, CampusMap, MapManifest, parseCampusMap } from '../model/CampusMap';

const BASE = 'https://pub-7064d512e20347ffb55a56fda3c82a3b.r2.dev/campus-map/';
const INDEX_LIMIT = 2 * 1024 * 1024;
const IMAGE_LIMIT = 12 * 1024 * 1024;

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
    let manifest: MapManifest;
    try {
      manifest = JSON.parse(this.decode(await this.fetch('manifest.json', 64 * 1024))) as MapManifest;
    } catch {
      throw new Error('地图清单解析失败');
    }
    if (!manifest || typeof manifest !== 'object' || !manifest.data || typeof manifest.data !== 'object' ||
      typeof manifest.data.sha256 !== 'string' || typeof manifest.data.file !== 'string' ||
      !manifest.images || typeof manifest.images !== 'object' || Array.isArray(manifest.images)) {
      throw new Error('地图清单无效');
    }
    let relative: string;
    try {
      relative = assetPath(manifest.data.sha256, 'data');
    } catch {
      throw new Error('地图清单无效');
    }
    if (manifest.data.file !== relative) throw new Error('地图清单无效');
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
    return campuses;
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
