import { asset } from '@kit.AssetStoreKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { bytesToString, stringToBytes } from './DeviceLoginCrypto';

function accountAsset(studentId: string): asset.AssetMap {
  const attributes: asset.AssetMap = new Map();
  attributes.set(asset.Tag.ALIAS, stringToBytes('wust-school-otp-v1:' + studentId));
  return attributes;
}

export async function loadSchoolOtp(studentId: string): Promise<string> {
  const query = accountAsset(studentId);
  query.set(asset.Tag.RETURN_TYPE, asset.ReturnType.ALL);
  try {
    const results = await asset.query(query);
    const secret = results[0]?.get(asset.Tag.SECRET) as Uint8Array | undefined;
    return secret ? bytesToString(secret) : '';
  } catch (error) {
    if ((error as BusinessError).code === asset.ErrorCode.NOT_FOUND) return '';
    throw new Error('无法读取本机安全令牌');
  }
}

export async function saveSchoolOtp(studentId: string, token: string): Promise<void> {
  const attributes = accountAsset(studentId);
  attributes.set(asset.Tag.SECRET, stringToBytes(token));
  attributes.set(asset.Tag.ACCESSIBILITY, asset.Accessibility.DEVICE_FIRST_UNLOCKED);
  attributes.set(asset.Tag.SYNC_TYPE, asset.SyncType.NEVER);
  attributes.set(asset.Tag.CONFLICT_RESOLUTION, asset.ConflictResolution.OVERWRITE);
  await asset.add(attributes);
}

export async function clearSchoolOtp(studentId: string): Promise<void> {
  try {
    await asset.remove(accountAsset(studentId));
  } catch (error) {
    if ((error as BusinessError).code !== asset.ErrorCode.NOT_FOUND) {
      throw new Error('无法清除本机安全令牌');
    }
  }
}
