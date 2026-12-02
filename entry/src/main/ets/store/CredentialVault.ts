import { asset } from '@kit.AssetStoreKit';
import { util } from '@kit.ArkTS';
import type { BusinessError } from '@kit.BasicServicesKit';

export class CredentialVault {
  private static alias(key: string): Uint8Array {
    return new util.TextEncoder().encodeInto('wusthelper.' + key);
  }

  static async read(key: string): Promise<string> {
    const query: asset.AssetMap = new Map();
    query.set(asset.Tag.ALIAS, CredentialVault.alias(key));
    query.set(asset.Tag.RETURN_TYPE, asset.ReturnType.ALL);
    try {
      const records = await asset.query(query);
      const secret = records[0]?.get(asset.Tag.SECRET) as Uint8Array | undefined;
      return secret ? util.TextDecoder.create('utf-8').decodeToString(secret) : '';
    } catch (error) {
      if ((error as BusinessError).code === asset.ErrorCode.NOT_FOUND) return '';
      throw error;
    }
  }

  static async write(key: string, value: string): Promise<void> {
    const attributes: asset.AssetMap = new Map();
    attributes.set(asset.Tag.ALIAS, CredentialVault.alias(key));
    if (!value) {
      try {
        await asset.remove(attributes);
      } catch (error) {
        if ((error as BusinessError).code !== asset.ErrorCode.NOT_FOUND) throw error;
      }
      return;
    }
    attributes.set(asset.Tag.SECRET, new util.TextEncoder().encodeInto(value));
    attributes.set(asset.Tag.ACCESSIBILITY, asset.Accessibility.DEVICE_FIRST_UNLOCKED);
    attributes.set(asset.Tag.SYNC_TYPE, asset.SyncType.NEVER);
    attributes.set(asset.Tag.CONFLICT_RESOLUTION, asset.ConflictResolution.OVERWRITE);
    await asset.add(attributes);
  }
}
