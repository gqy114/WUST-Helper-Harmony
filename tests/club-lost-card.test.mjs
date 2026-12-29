import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { test } from 'node:test';

const source = (path) => readFile(new URL('../entry/src/main/ets/' + path, import.meta.url), 'utf8');

test('社团空间提供邀请二维码、图片上传和成员管理接口', async () => {
  const api = await source('net/ClubSpaceApi.ts');
  assert.match(api, /CLUB_INVITE_QR_PREFIX = 'wusthelper:\/\/club-invite\/'/);
  assert.match(api, /static extractInviteToken\(value: string\)/);
  assert.match(api, /const normalizedToken = ClubSpaceApi\.extractInviteToken\(token\)/);
  assert.match(api, /static createInvite\(id: number\)[\s\S]*\/invites/);
  assert.match(api, /static members\(id: number, includeMeta: boolean = true\)/);
  assert.match(api, /static lookupMember\(id: number, studentId: string\): Promise<ClubMember\[\]>/);
  assert.match(api, /static addMember\(id: number, userId: number\)/);
  assert.match(api, /static removeMember\(id: number, userId: number\)/);
  assert.match(api, /static setMemberRole\(id: number, userId: number/);
  assert.match(api, /static publishWithImages\(id: number, title: string, content: string, images: string\[\]\)/);
  assert.match(api, /static createBoard\(id: number, title: string, content: string/);
  assert.match(api, /static updateBoard\(id: number, postId: number/);
  assert.match(api, /static deleteBoard\(id: number, postId: number/);
  assert.match(api, /static updateClub\(id: number, fields: Record<string, Object>\)/);
  assert.match(api, /static adminReviews\(kind: 'claims' \| 'creations' \| 'banners'\)/);
  assert.match(api, /static reviewAdmin\(kind: 'claims' \| 'creations' \| 'banners'/);
  const panel = await source('components/ClubSpacePanel.ets');
  assert.match(panel, /QRCode\(CLUB_INVITE_QR_PREFIX \+ this\.inviteToken\)/);
  assert.match(panel, /const matches = await ClubSpaceApi\.lookupMember/);
  assert.match(panel, /CommunityImageService\.uploadAll\([^,]+, this\.selectedImages, 'club'\)/);
  assert.match(panel, /负责人管理/);
  assert.match(panel, /社团管理/);
  assert.match(panel, /ClubSpaceApi\.deletePost/);
  assert.match(panel, /ClubSpaceApi\.createBoard/);
  assert.match(panel, /ClubSpaceApi\.updateBoard/);
  assert.match(panel, /ClubSpaceApi\.deleteBoard/);
  assert.match(panel, /saveClubProfile/);
  assert.match(panel, /发展历程维护/);
  assert.match(panel, /ClubSpaceApi\.adminReviews/);
  assert.match(panel, /ClubSpaceApi\.reviewAdmin/);
  const portal = await source('pages/campus/ClubPortalPage.ets');
  assert.match(portal, /ClubSpaceApi\.permissions/);
  assert.match(portal, /管理员审核/);
  assert.match(portal, /ClubSpaceApi\.adminReviews/);
  assert.match(portal, /ClubSpaceApi\.reviewAdmin/);
  const uploader = await source('utils/CommunityImageService.ets');
  assert.match(uploader, /kind === 'club'/);
  assert.match(uploader, /Platform: kind === 'club' \? 'harmony'/);
});

test('校园卡挂失是独立页面并使用登录 Cookie，不复用失物招领路由', async () => {
  const page = await source('pages/campus/CampusLostCardPage.ets');
  assert.match(page, /https:\/\/lost\.wustlinghang\.cn/);
  assert.match(page, /getToken\(\)/);
  assert.match(page, /WebCookieManager\.configCookie/);
  assert.match(page, /token=\$\{encodeURIComponent\(token\)\}/);
  assert.match(page, /CampusLostPage/); // 页面注释明确区分两个用途
  const main = await source('pages/main/MainPage.ets');
  assert.match(main, /校园卡挂失/);
  assert.match(main, /pages\/campus\/CampusLostCardPage/);
  const routes = await readFile(new URL('../entry/src/main/resources/base/profile/main_pages.json', import.meta.url), 'utf8');
  assert.match(routes, /pages\/campus\/CampusLostCardPage/);
});

test('校园卡 WebView 只在控制器挂载后加载，避免首次进入丢失 loadUrl', async () => {
  const page = await source('pages/campus/CampusLostCardPage.ets');
  const prepareStart = page.indexOf('private async prepareWebView');
  const retryStart = page.indexOf('private retry');
  assert.ok(prepareStart >= 0 && retryStart > prepareStart);
  const prepare = page.slice(prepareStart, retryStart);
  assert.doesNotMatch(prepare, /controller\.loadUrl\(LOST_CARD_URL\)/);
  assert.match(page, /\.onControllerAttached\(\(\) => \{/);
  assert.match(page, /this\.webAttached = true/);
  assert.match(page, /if \(this\.ready \|\| this\.pendingLoad\) this\.loadCardPage\(\)/);
  assert.match(page, /if \(!this\.webAttached\) \{/);
});

test('社团管理写请求可选择 PUT/DELETE，默认 GET/POST 行为保持兼容', async () => {
  const api = await source('net/CampusHomeApi.ts');
  assert.match(api, /method\?: http\.RequestMethod/);
  assert.match(api, /method: method \?\? \(body === undefined \? http\.RequestMethod\.GET : http\.RequestMethod\.POST\)/);
  const club = await source('net/ClubSpaceApi.ts');
  assert.match(club, /http\.RequestMethod\.PUT/);
  assert.match(club, /http\.RequestMethod\.DELETE/);
});

