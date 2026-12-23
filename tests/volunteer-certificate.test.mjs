// 志愿者证书：参考 Android layout_volunteer_certificate.xml 与 generateCertificate()。
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFile, stat } from 'node:fs/promises';
import { stripTypeScriptTypes } from 'node:module';
import { runInNewContext } from 'node:vm';
import {
  certificateName,
  certificateWidth,
  formatCertificateDate
} from '../entry/src/main/ets/model/VolunteerCertificateModel.ts';

const root = '../entry/src/main/ets/';
const source = (path) => readFile(new URL(root + path, import.meta.url), 'utf8');

test('证书日期与 Android SimpleDateFormat 一致，月和日补零', () => {
  assert.equal(formatCertificateDate(new Date(2026, 5, 5)), '2026年06月05日');
  assert.equal(formatCertificateDate(new Date(2026, 11, 31)), '2026年12月31日');
  assert.equal(formatCertificateDate(new Date(2027, 0, 1)), '2027年01月01日');
  assert.equal(certificateName(' 张三 '), '张三');
  assert.equal(certificateName(''), '同学');
  assert.equal(certificateName(undefined), '同学');
  assert.equal(certificateWidth(360), 328);
  assert.equal(certificateWidth(300), 280);
  assert.equal(certificateWidth(800), 400);
  assert.equal(certificateWidth(0), 340);
});

test('证书背景使用 Android 同款图片，文字坐标按 853×1208 设计稿等比缩放', async () => {
  const bg = await stat(new URL('../entry/src/main/resources/base/media/volunteer_certificate_bg.png', import.meta.url));
  assert.ok(bg.size > 100000, '证书背景图缺失或为空');
  const component = await source('components/VolunteerCertificate.ets');
  assert.match(component, /\$r\('app\.media\.volunteer_certificate_bg'\)/);
  assert.match(component, /const DESIGN_WIDTH: number = 853;/);
  assert.match(component, /const DESIGN_HEIGHT: number = 1208;/);
  // Android layout_volunteer_certificate.xml 的 5 个文字位置。
  assert.match(component, /this\.sx\(68\), y: this\.sx\(445\)/);
  assert.match(component, /this\.sx\(480\), y: this\.sx\(445\)/);
  assert.match(component, /this\.sx\(330\), y: this\.sx\(558\)/);
  assert.match(component, /this\.sx\(420\), y: this\.sx\(678\)/);
  assert.match(component, /this\.sx\(486\), y: this\.sx\(1066\)/);
  assert.match(component, /@Prop name: string/);
  assert.match(component, /@Prop studentId: string/);
  assert.match(component, /@Prop hoursText: string/);
  assert.match(component, /@Prop dateText: string/);
  assert.equal((component.match(/Text\(this\.hoursText\)/g) || []).length, 2, '正文与英文段两处都应有工时');
});

test('证书页使用姓名/学号/已认证工时/当天日期，并通过快照导出 JPEG', async () => {
  const page = await source('pages/volunteer/VolunteerCertificatePage.ets');
  assert.match(page, /const params = router\.getParams\(\) as VolunteerCertificateParams/);
  assert.match(page, /this\.name = certificateName\(params \? params\.name : ''\)/);
  assert.match(page, /this\.studentId = params && params\.studentId \? params\.studentId : ''/);
  assert.match(page, /this\.hoursText = params && params\.hours \? params\.hours\.trim\(\) : '0'/);
  assert.match(page, /this\.dateText = formatCertificateDate\(new Date\(\)\)/);
  assert.match(page, /\.id\('volunteerCertificate'\)/);
  assert.match(page, /getComponentSnapshot\(\)\.get\('volunteerCertificate', \{\s*scale: 2/);
  assert.match(page, /format: 'image\/jpeg', quality: 100/);
  assert.match(page, /photoAccessHelper\.getPhotoAccessHelper\(context\)/);
  assert.match(page, /helper\.showAssetsCreationDialog\(\[fileUri\.getUriFromPath\(path\)\], configs\)/);
  assert.match(page, /fileNameExtension: 'jpg'/);
  assert.match(page, /volunteer_certificate_\$\{Date\.now\(\)\}\.jpg/);
  assert.match(page, /证书已生成并保存到相册！/);
  assert.match(page, /生成证书失败，请稍后重试/);
  assert.match(page, /已取消保存/);
  assert.match(page, /VolunteerCertificate\(\{/);
});

test('证书页面已注册，志愿工时按钮打开证书页并传已认证工时', async () => {
  const page = await source('pages/volunteer/VolunteerPage.ets');
  assert.doesNotMatch(page, /暂无可生成的志愿证书/, '按钮仍停留在占位提示');
  const button = page.slice(page.indexOf("Button('生成证书')"), page.indexOf("Button('生成证书')") + 500);
  assert.match(button, /\.onClick\(\(\) => \{ this\.openCertificate\(\); \}\)/);
  const routes = JSON.parse(await readFile(
    new URL('../entry/src/main/resources/base/profile/main_pages.json', import.meta.url), 'utf8'));
  assert.ok(routes.src.includes('pages/volunteer/VolunteerCertificatePage'));
  assert.match(page, /this\.hasVolunteerData = true;/, '成功加载志愿数据后才允许生成证书');
  assert.match(page, /hours: this\.formatHours\(this\.displayedCertifiedHours\(\)\)/);
});

test('数据未加载完成时点击生成证书只提示，不打开空白证书页', async () => {
  const page = await source('pages/volunteer/VolunteerPage.ets');
  const start = page.indexOf('  private openCertificate(): void {');
  const end = page.indexOf('\n  private async load()', start);
  assert.ok(start >= 0 && end > start);
  const method = page.slice(start, end).trim();
  const toasts = [];
  const pushes = [];
  const router = { pushUrl: (options) => { pushes.push(options); return Promise.resolve(); } };
  const context = { promptAction: { showToast: (options) => toasts.push(options.message) }, router };
  const Class = runInNewContext(stripTypeScriptTypes(`class Q { ${method} }; Q;`, { mode: 'transform' }), context);
  const p = new Class();
  p.loadingData = true;
  p.hasVolunteerData = true;
  p.openCertificate();
  assert.deepEqual(toasts, ['数据加载中，请稍后']);
  assert.equal(pushes.length, 0);

  toasts.length = 0;
  p.loadingData = false;
  p.hasVolunteerData = false;
  p.openCertificate();
  assert.deepEqual(toasts, ['数据加载中，请稍后']);
  assert.equal(pushes.length, 0);

  toasts.length = 0;
  p.loadingData = false;
  p.hasVolunteerData = true;
  p.name = '张三';
  p.studentId = '20240001';
  p.displayedCertifiedHours = () => 8.5;
  p.formatHours = (hours) => `${hours}`;
  p.openCertificate();
  assert.deepEqual(toasts, []);
  assert.equal(pushes.length, 1);
  assert.equal(pushes[0].url, 'pages/volunteer/VolunteerCertificatePage');
  assert.deepEqual({ ...pushes[0].params }, { name: '张三', studentId: '20240001', hours: '8.5' });

  p.name = '';
  p.openCertificate();
  assert.equal(pushes[1].params.name, '同学', '姓名为空时用“同学”占位');
});
