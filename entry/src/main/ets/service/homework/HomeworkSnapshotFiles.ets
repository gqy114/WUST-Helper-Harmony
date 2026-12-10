import { fileIo } from '@kit.CoreFileKit';
import { stringToBytes } from '../../net/DeviceLoginCrypto';

export class HomeworkSnapshotFiles {
  private static directory: string = '';

  static init(directory: string): void {
    HomeworkSnapshotFiles.directory = directory;
  }

  private static path(accountKey: string): string {
    if (!HomeworkSnapshotFiles.directory) throw new Error('作业存储尚未初始化');
    return `${HomeworkSnapshotFiles.directory}/homework-${encodeURIComponent(accountKey)}.json`;
  }

  static async read(accountKey: string): Promise<string | null> {
    const path = HomeworkSnapshotFiles.path(accountKey);
    if (!await fileIo.access(path)) return null;
    return fileIo.readText(path);
  }

  static async write(accountKey: string, value: string): Promise<void> {
    const path = HomeworkSnapshotFiles.path(accountKey);
    const temporary = path + '.tmp';
    try {
      const file = await fileIo.open(temporary,
        fileIo.OpenMode.CREATE | fileIo.OpenMode.WRITE_ONLY | fileIo.OpenMode.TRUNC);
      try {
        const bytes = stringToBytes(value);
        const data = bytes.buffer.slice(bytes.byteOffset, bytes.byteOffset + bytes.byteLength) as ArrayBuffer;
        if (await fileIo.write(file.fd, data) !== bytes.byteLength) throw new Error('作业记录未完整写入');
        await fileIo.fsync(file.fd);
      } finally {
        await fileIo.close(file);
      }
      await fileIo.rename(temporary, path);
    } catch (error) {
      try {
        await fileIo.unlink(temporary);
      } catch {}
      throw error as Error;
    }
  }
}
