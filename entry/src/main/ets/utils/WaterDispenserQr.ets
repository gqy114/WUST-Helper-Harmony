/**
 * 饮水机二维码解析和设备响应校验。
 *
 * 安卓端支持三种常见内容：直接设备参数、id/q 查询参数，以及
 * https://i.hnkzy.com/q/1/<id> 这种路径格式。这里只提取设备参数，
 * 不把普通网页二维码误当作饮水机二维码。
 */
export function parseWaterDispenserQr(raw: string): string {
  const value: string = (raw || '').trim();
  if (!value) return '';

  const direct: string = readKeyValue(value);
  if (direct) return direct;

  try {
    const schemeSeparator: number = value.indexOf('://');
    if (schemeSeparator < 0) return validId(value);
    const queryStart: number = value.indexOf('?');
    const queryId: string = readQuery(queryStart >= 0 ? value.substring(queryStart + 1) : '');
    if (queryId) return validId(queryId);

    const pathStart: number = value.indexOf('/', schemeSeparator + 3);
    const path: string = pathStart >= 0
      ? value.substring(pathStart, queryStart >= 0 ? queryStart : value.length)
      : '';
    const segments: string[] = path.split('/').filter((segment: string) => segment.length > 0);
    for (let index = 0; index + 2 < segments.length; index++) {
      if (segments[index].toLowerCase() === 'q') {
        return validId(decodePart(segments[index + 2]));
      }
    }
    return '';
  } catch (_) {
    // 扫码结果也可能是不带 scheme 的纯设备参数。
    return validId(value);
  }
}

export function parseWaterDispenserDeviceId(raw: string): string {
  if (!raw || !raw.trim()) return '';
  try {
    const payload: Record<string, Object> = JSON.parse(raw) as Record<string, Object>;
    const data: Record<string, Object> | undefined = asRecord(payload['data']);
    const device: Record<string, Object> | undefined = firstRecord(data, ['dev', 'device']);
    const id: Object | undefined = device ? device['id'] : undefined;
    return typeof id === 'string' ? validId(id) : '';
  } catch (_) {
    return '';
  }
}

export function isWaterDispenserResponseSuccess(raw: string): boolean {
  if (!raw || !raw.trim()) return false;
  try {
    const payload: Record<string, Object> = JSON.parse(raw) as Record<string, Object>;
    if (payload['code'] === undefined || payload['code'] === null) return true;
    const code: number = Number(payload['code']);
    return code === 0 || code === 200;
  } catch (_) {
    return false;
  }
}

export function parseWaterDispenserDeviceType(raw: string): number | undefined {
  if (!raw || !raw.trim()) return undefined;
  try {
    const payload: Record<string, Object> = JSON.parse(raw) as Record<string, Object>;
    const data: Record<string, Object> | undefined = asRecord(payload['data']);
    const device: Record<string, Object> | undefined = firstRecord(data, ['dev', 'device']);
    const model: Record<string, Object> | undefined = device ? asRecord(device['bm']) : undefined;
    const modelType: Object | undefined = model ? model['dtype'] : undefined;
    // bm 存在但没有 dtype 时要回退到设备的 dtype。
    const value: Object | undefined = modelType !== undefined && modelType !== null
      ? modelType : (device ? device['dtype'] : undefined);
    // Number(null) / Number('') 都会变成 0，不能当成合法的设备类型（0 不是饮水机）。
    if (value === undefined || value === null || typeof value === 'boolean') return undefined;
    if (typeof value === 'string' && value.trim().length === 0) return undefined;
    if (typeof value !== 'number' && typeof value !== 'string') return undefined;
    const number: number = Number(value);
    return Number.isFinite(number) ? number : undefined;
  } catch (_) {
    return undefined;
  }
}

export function isWaterDispenserType(type: number | undefined): boolean {
  return type === 5 || type === 8;
}

function readKeyValue(value: string): string {
  const separator: number = value.indexOf('=');
  if (separator <= 0) return '';
  const key: string = value.substring(0, separator).toLowerCase();
  if (key !== 'id' && key !== 'q') return '';
  return validId(decodePart(value.substring(separator + 1)));
}

function readQuery(search: string): string {
  const query: string = search.startsWith('?') ? search.substring(1) : search;
  for (const pair of query.split('&')) {
    const separator: number = pair.indexOf('=');
    if (separator <= 0) continue;
    const key: string = decodePart(pair.substring(0, separator)).toLowerCase();
    if (key === 'id' || key === 'q') return decodePart(pair.substring(separator + 1));
  }
  return '';
}

function decodePart(value: string): string {
  try {
    return decodeURIComponent(value).trim();
  } catch (_) {
    return value.trim();
  }
}

function validId(value: string): string {
  return /^[A-Za-z0-9_-]{1,256}$/.test(value) ? value : '';
}

function asRecord(value: Object | undefined): Record<string, Object> | undefined {
  return value !== undefined && typeof value === 'object' && value !== null ? value as Record<string, Object> : undefined;
}

function firstRecord(parent: Record<string, Object> | undefined, names: string[]): Record<string, Object> | undefined {
  if (!parent) return undefined;
  for (const name of names) {
    const value: Record<string, Object> | undefined = asRecord(parent[name]);
    if (value) return value;
  }
  return undefined;
}
