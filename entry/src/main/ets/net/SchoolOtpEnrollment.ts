import { image } from '@kit.ImageKit';
import { detectBarcode, scanCore } from '@kit.ScanKit';
import { base64Decode } from './DeviceLoginCrypto';

/** 学校发放的绑定令牌为 Base64 二维码，在内存内读取。 */
export async function readSchoolOtpEnrollment(value: string): Promise<string> {
  if (value.startsWith('otpauth://totp/')) return value;
  const separator = value.indexOf(',');
  const encoded = separator < 0 ? value : value.slice(separator + 1);
  if (!encoded || encoded.length > 2 * 1024 * 1024) throw new Error('无效的学校令牌二维码');
  const bytes = base64Decode(encoded);
  const source = image.createImageSource(bytes.buffer.slice(bytes.byteOffset, bytes.byteOffset + bytes.byteLength));
  try {
    const info = await source.getImageInfo();
    const width = info.size.width;
    const height = info.size.height;
    if (width < 2 || height < 2 || width > 2048 || height > 2048) throw new Error('无效的学校令牌二维码尺寸');
    const pixels = await source.createPixelMap({ desiredPixelFormat: image.PixelMapFormat.RGBA_8888 });
    try {
      const rgba = new Uint8Array(width * height * 4);
      await pixels.readPixelsToBuffer(rgba.buffer);
      const scanWidth = width + width % 2;
      const scanHeight = height + height % 2;
      const lumaSize = scanWidth * scanHeight;
      const nv21 = new Uint8Array(lumaSize * 3 / 2);
      nv21.fill(235, 0, lumaSize);
      nv21.fill(128, lumaSize);
      for (let y = 0; y < height; y++) {
        for (let x = 0; x < width; x++) {
          const i = (y * width + x) * 4;
          const gray = (77 * rgba[i] + 150 * rgba[i + 1] + 29 * rgba[i + 2]) / 256;
          const onWhite = 255 - (255 - gray) * rgba[i + 3] / 255;
          nv21[y * scanWidth + x] = Math.round(16 + 219 * onWhite / 255);
        }
      }
      const result = await detectBarcode.decodeImage({
        byteBuffer: nv21.buffer, width: scanWidth, height: scanHeight, format: detectBarcode.ImageFormat.NV21
      }, { scanTypes: [scanCore.ScanType.QR_CODE], enableMultiMode: false, enableAlbum: false });
      const token = result.scanResults[0]?.originalValue;
      if (!token?.startsWith('otpauth://totp/')) throw new Error('无效的学校令牌二维码');
      return token;
    } finally {
      await pixels.release();
    }
  } finally {
    await source.release();
  }
}
