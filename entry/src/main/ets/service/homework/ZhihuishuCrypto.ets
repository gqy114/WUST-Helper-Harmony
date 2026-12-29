import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { util, buffer } from '@kit.ArkTS';

class DerLength {
  length: number;
  next: number;
  constructor(length: number, next: number) {
    this.length = length;
    this.next = next;
  }
}

class DerValue {
  value: Uint8Array;
  next: number;
  constructor(value: Uint8Array, next: number) {
    this.value = value;
    this.next = next;
  }
}

class RsaPublicNumbers {
  modulus: bigint;
  exponent: bigint;
  size: number;
  constructor(modulus: bigint, exponent: bigint, size: number) {
    this.modulus = modulus;
    this.exponent = exponent;
    this.size = size;
  }
}

function toBytes(value: string): Uint8Array {
  return new Uint8Array(buffer.from(value, 'utf-8').buffer);
}

function fromBytes(value: Uint8Array): string {
  return buffer.from(value.buffer, value.byteOffset, value.byteLength).toString('utf-8');
}

function readDerLength(data: Uint8Array, offset: number): DerLength {
  if (offset >= data.length) throw new Error('RSA 公钥 DER 长度缺失');
  const first = data[offset];
  if (first < 0x80) return new DerLength(first, offset + 1);
  const count = first & 0x7f;
  if (count === 0 || count > 4 || offset + count >= data.length) throw new Error('RSA 公钥 DER 长度异常');
  let length = 0;
  for (let i = 0; i < count; i++) length = length * 256 + data[offset + 1 + i];
  return new DerLength(length, offset + 1 + count);
}

function readDerValue(data: Uint8Array, offset: number, tag: number): DerValue {
  if (data[offset] !== tag) throw new Error('RSA 公钥 DER 标签异常');
  const size = readDerLength(data, offset + 1);
  const end = size.next + size.length;
  if (end > data.length) throw new Error('RSA 公钥 DER 数据截断');
  return new DerValue(data.slice(size.next, end), end);
}

function bytesToBigInt(data: Uint8Array): bigint {
  let hex = '';
  for (let i = 0; i < data.length; i++) hex += data[i].toString(16).padStart(2, '0');
  return BigInt(`0x${hex || '0'}`);
}

function bigIntToBytes(value: bigint, size: number): Uint8Array {
  let hex = value.toString(16);
  if (hex.length % 2 !== 0) hex = `0${hex}`;
  if (hex.length > size * 2) throw new Error('RSA 解密结果长度异常');
  hex = hex.padStart(size * 2, '0');
  const output = new Uint8Array(size);
  for (let i = 0; i < size; i++) output[i] = Number.parseInt(hex.substring(i * 2, i * 2 + 2), 16);
  return output;
}

function modPow(base: bigint, exponent: bigint, modulus: bigint): bigint {
  let factor = base % modulus;
  let power = exponent;
  let result = 1n;
  while (power > 0n) {
    if ((power & 1n) === 1n) result = (result * factor) % modulus;
    factor = (factor * factor) % modulus;
    power >>= 1n;
  }
  return result;
}

function decodeRsaPublicNumbers(publicKeyDer: Uint8Array): RsaPublicNumbers {
  const outer = readDerValue(publicKeyDer, 0, 0x30);
  let cursor = 0;
  // SubjectPublicKeyInfo: AlgorithmIdentifier followed by a BIT STRING.
  const algorithm = readDerValue(outer.value, cursor, 0x30);
  cursor = algorithm.next;
  const bitString = readDerValue(outer.value, cursor, 0x03);
  if (bitString.value.length < 2 || bitString.value[0] !== 0) throw new Error('RSA 公钥 BIT STRING 异常');
  const rsaSequence = readDerValue(bitString.value, 1, 0x30);
  const modulusTlv = readDerValue(rsaSequence.value, 0, 0x02);
  const exponentTlv = readDerValue(rsaSequence.value, modulusTlv.next, 0x02);
  let modulusBytes = modulusTlv.value;
  if (modulusBytes.length > 0 && modulusBytes[0] === 0) modulusBytes = modulusBytes.slice(1);
  return new RsaPublicNumbers(bytesToBigInt(modulusBytes), bytesToBigInt(exponentTlv.value), modulusBytes.length);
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

/**
 * 服务端用同一 RSA 公钥做模幂解密，返回 PKCS#1 明文。
 * HarmonyOS CryptoArchitectureKit 的 RSA DECRYPT_MODE 只接受私钥，
 * 因此这里按 Android 端实现执行公钥 modPow，兼容智慧树的私钥加密响应。
 */
export async function rsaPkcs1PublicDecrypt(publicKeyDer: Uint8Array, cipherText: Uint8Array): Promise<string> {
  const key = decodeRsaPublicNumbers(publicKeyDer);
  if (cipherText.length !== key.size) throw new Error('智慧树 RSA 响应长度异常');
  const encodedMessage = bigIntToBytes(modPow(bytesToBigInt(cipherText), key.exponent, key.modulus), key.size);
  if (encodedMessage[0] !== 0 || (encodedMessage[1] !== 1 && encodedMessage[1] !== 2)) {
    throw new Error('智慧树 RSA 响应格式异常');
  }
  let separator = 2;
  while (separator < encodedMessage.length && encodedMessage[separator] !== 0) separator++;
  if (separator >= encodedMessage.length - 1) throw new Error('智慧树 RSA 响应格式异常');
  return fromBytes(encodedMessage.slice(separator + 1));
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
