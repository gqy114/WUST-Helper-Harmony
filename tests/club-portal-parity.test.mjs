import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { test } from 'node:test';

const source = (path) => readFile(new URL('../entry/src/main/ets/' + path, import.meta.url), 'utf8');

test('社团门户补齐我的社团和负责人申请入口，并沿用安卓端接口路径', async () => {
  const api = await source('net/ClubSpaceApi.ts');
  assert.match(api, /static mine\(\): Promise<Club\[\]>.*\/mine/);
  assert.match(api, /static applications\(kind: string = 'claims'\)[\s\S]*\/applications/);
  assert.match(api, /static followDelta\(id: number, delta: 1 \| -1\)[\s\S]*\/follow-delta/);
  assert.match(api, /static create\(payload: ClubCreatePayload\)[\s\S]*\/creations/);
  assert.match(api, /static redeemInvite\(token: string\)[\s\S]*\/invites\/redeem/);
  const page = await source('pages/campus/ClubPortalPage.ets');
  assert.match(page, /社团广场/);
  assert.match(page, /我的社团/);
  assert.match(page, /申请记录/);
  assert.match(page, /ClubSpaceApi\.mine\(\)/);
  assert.match(page, /ClubSpaceApi\.applications\('claims'\)/);
  assert.match(page, /申请新社团/);
  assert.match(page, /扫码加入/);
  assert.match(page, /scanBarcode\.startScanForResult/);
});
