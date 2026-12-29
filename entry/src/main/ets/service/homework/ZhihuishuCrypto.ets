import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { util, buffer } from '@kit.ArkTS';

function toBytes(value: string): Uint8Array {
  return new Uint8Array(buffer.from(value, 'utf-8').buffer);
}

function fromBytes(value: Uint8Array): string {
  return buffer.from(value.buffer, value.byteOffset, value.byteLength).toString('utf-8');
}

export function decodeBase64(value: string): Uint8Array {
  return new util.Base64Helper().decodeSync(value);
}

export function encodeBase64(value: Uint8Array): string {
  return new util.Base64Helper().encodeToStringSync(value);
}

/** 智慧树通信层使用 1024 位 RSA PKCS#1 v1.5。 */
export async function rsaPkcs1Encrypt(publicKeyDer: Uint8Array, plainText: string): Promise<string> {
  const generator = cryptoFramework.createAsyKeyGenerator('RSA1024');
  const pair = await generator.convertKey({ data: publicKeyDer }, null);
  const cipher = cryptoFramework.createCipher('RSA1024|PKCS1');
  await cipher.init(cryptoFramework.CryptoMode.ENCRYPT_MODE, pair.pubKey, null);
  const output = await cipher.doFinal({ data: toBytes(plainText) });
  return encodeBase64(output.data);
}

/** 服务端用同一 RSA 公钥做模幂解密，返回 PKCS#1 明文。 */
export async function rsaPkcs1PublicDecrypt(publicKeyDer: Uint8Array, cipherText: Uint8Array): Promise<string> {
  const generator = cryptoFramework.createAsyKeyGenerator('RSA1024');
  const pair = await generator.convertKey({ data: publicKeyDer }, null);
  const cipher = cryptoFramework.createCipher('RSA1024|PKCS1');
  await cipher.init(cryptoFramework.CryptoMode.DECRYPT_MODE, pair.pubKey, null);
  const output = await cipher.doFinal({ data: cipherText });
  return fromBytes(output.data);
}

async function aesKey(key: Uint8Array): Promise<cryptoFramework.SymKey> {
  const algorithm = key.length === 16 ? 'AES128' : 'AES256';
  return cryptoFramework.createSymKeyGenerator(algorithm).convertKey({ data: key });
}

export async function aesCbcEncrypt(plainText: string, keyText: string, ivText: string): Promise<string> {
  const cipher = cryptoFramework.createCipher(`${keyText.length === 16 ? 'AES128' : 'AES256'}|CBC|PKCS7`);
  const params: cryptoFramework.IvParamsSpec = {
    iv: { data: toBytes(ivText) },
    algName: 'IvParamsSpec'
  };
  await cipher.init(cryptoFramework.CryptoMode.ENCRYPT_MODE, await aesKey(toBytes(keyText)), params);
  const output = await cipher.doFinal({ data: toBytes(plainText) });
  return encodeBase64(output.data);
}

export async function aesEcbEncrypt(plainText: string, keyText: string): Promise<string> {
  const cipher = cryptoFramework.createCipher(`${keyText.length === 16 ? 'AES128' : 'AES256'}|ECB|PKCS7`);
  await cipher.init(cryptoFramework.CryptoMode.ENCRYPT_MODE, await aesKey(toBytes(keyText)), null);
  const output = await cipher.doFinal({ data: toBytes(plainText) });
  return encodeBase64(output.data);
}
