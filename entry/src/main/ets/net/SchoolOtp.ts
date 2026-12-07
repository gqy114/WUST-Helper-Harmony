import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { url } from '@kit.ArkTS';

function decodeBase32(raw: string): Uint8Array {
  const alphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567';
  const value = raw.toUpperCase().replace(/=+$/, '');
  if (value.length > 6554 || !/^[A-Z2-7]+$/.test(value)) throw new Error('无效的令牌');
  const bytes = new Uint8Array(Math.floor(value.length * 5 / 8));
  let bits = 0;
  let pending = 0;
  let index = 0;
  for (let i = 0; i < value.length; i++) {
    pending = (pending << 5) | alphabet.indexOf(value.charAt(i));
    bits += 5;
    if (bits >= 8) {
      bits -= 8;
      bytes[index++] = (pending >> bits) & 0xff;
      pending &= (1 << bits) - 1;
    }
  }
  if (bytes.length === 0 || pending !== 0 || bits >= 5) throw new Error('无效的令牌');
  return bytes;
}

export async function generateSchoolOtp(token: string, serverTime?: string | number): Promise<string> {
  const parsed = new url.URL(token);
  if (parsed.protocol !== 'otpauth:' || parsed.hostname !== 'totp' || parsed.username || parsed.password) {
    throw new Error('无效的令牌');
  }
  const algorithm = parsed.searchParams.get('algorithm') || 'SHA1';
  const digits = parsed.searchParams.get('digits') || '6';
  const periodText = parsed.searchParams.get('period') || '30';
  const period = Number(periodText);
  if (digits !== '6' || (algorithm !== 'SHA1' && algorithm !== 'SHA256' && algorithm !== 'SHA512') ||
    !/^\d+$/.test(periodText) || period < 1 || period > 300) {
    throw new Error('不支持的令牌参数');
  }
  const keyData = decodeBase32(parsed.searchParams.get('secret') ?? '');
  const text = String(serverTime ?? '');
  let millis = Number(text);
  if (/^\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}$/.test(text)) {
    millis = Date.parse(text.replace(' ', 'T') + '+08:00');
  } else if (millis >= 1000000000 && millis < 100000000000) {
    millis *= 1000;
  }
  if (!Number.isFinite(millis) || millis < 100000000000) throw new Error('学校令牌时间无效');
  const windowMs = period * 1000;
  const remaining = windowMs - millis % windowMs;
  if (remaining < 3000) {
    const delay = remaining + 200;
    await new Promise<void>((resolve) => { setTimeout(resolve, delay); });
    millis += delay;
  }
  const counter = Math.floor(millis / windowMs);
  const counterBytes = new Uint8Array(8);
  const view = new DataView(counterBytes.buffer);
  view.setUint32(0, Math.floor(counter / 0x100000000));
  view.setUint32(4, counter >>> 0);
  const key = await cryptoFramework.createSymKeyGenerator('HMAC').convertKey({ data: keyData });
  const spec: cryptoFramework.HmacSpec = { algName: 'HMAC', mdName: algorithm };
  const mac = cryptoFramework.createMac(spec);
  await mac.init(key);
  await mac.update({ data: counterBytes });
  const digest = (await mac.doFinal()).data;
  const offset = digest[digest.length - 1] & 0x0f;
  const value = new DataView(digest.buffer, digest.byteOffset, digest.byteLength).getUint32(offset) & 0x7fffffff;
  return String(value % 1000000).padStart(6, '0');
}
