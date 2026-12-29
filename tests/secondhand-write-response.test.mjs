// 二手书写接口可能收到网关 HTML 或空响应，必须先做响应体类型保护。
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';

const source = (path) => readFile(new URL(`../entry/src/main/ets/${path}`, import.meta.url), 'utf8');

test('二手书写接口对非 JSON 响应体做类型保护', async () => {
  const api = await source('net/SecondHandBookApi.ets');
  for (const marker of ['const body = response.data;', 'const recognizedBody = recognized.data;', 'const resultBody = result.data;']) {
    assert.ok(api.includes(marker), `缺少响应体保护：${marker}`);
  }
  assert.match(api, /if \(!body \|\| typeof body !== 'object'\) throw new Error/);
  assert.match(api, /if \(!recognizedBody \|\| typeof recognizedBody !== 'object'\) throw new Error/);
  assert.match(api, /if \(!resultBody \|\| typeof resultBody !== 'object'\) throw new Error/);
});
