// 志愿“个人信息”页：入口可点击、路由注册、字段覆盖与保存流程。
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { stripTypeScriptTypes } from 'node:module';
import { runInNewContext } from 'node:vm';
import {
  buildProfileSavePlan,
  draftFromProfile
} from '../entry/src/main/ets/model/VolunteerProfileModel.ts';

const root = '../entry/src/main/ets/';
const source = (path) => readFile(new URL(root + path, import.meta.url), 'utf8');

function extractMethod(page, startMarker, endMarker) {
  const start = page.indexOf(startMarker);
  const end = page.indexOf(endMarker, start);
  assert.ok(start >= 0 && end > start, `缺少 ${startMarker}`);
  return page.slice(start, end).trim();
}

function baseProfile() {
  return {
    studentName: '张三', studentNum: '20240001', level: '2024',
    collegeName: '计算机科学与技术学院', className: '网络工程2401',
    idCardNumber: '420000200001010000', phone: '13800000000', qqNum: 123456, nativePlace: '湖北武汉',
    nationId: 1, nationName: '汉族', politicalOutlook: 2, politicalOutlookName: '共青团员',
    campus: 1, dormitoryBuilding: 3, buildingName: '1号楼', dormitoryLayer: 4, dormitoryHouseNum: 305,
    provinceId: 42, provinceName: '湖北省', cityId: 421, cityName: '武汉市',
    registeredVolunteerNum: 'V001', professionalExpertise: '摄影', hobbiesAndSkills: '篮球',
    serverIntention: [1, 2],
  };
}

test('志愿工时顶部姓名/学号区域可点击进入个人信息页，路由已注册', async () => {
  const page = await source('pages/volunteer/VolunteerPage.ets');
  assert.match(page, /import \{ promptAction, router \} from '@kit\.ArkUI';/);
  assert.match(page, /Text\('个人信息 ›'\)/);
  const header = page.slice(page.indexOf('姓名：${this.name'), page.indexOf("Button('生成证书')"));
  assert.match(header, /\.onClick\(\(\) => \{ this\.openProfile\(\); \}\)/, '顶部姓名区域没有绑定点击');
  assert.match(page, /router\.pushUrl\(\{ url: 'pages\/volunteer\/VolunteerProfilePage' \}\)/);
  const routes = JSON.parse(await readFile(
    new URL('../entry/src/main/resources/base/profile/main_pages.json', import.meta.url), 'utf8'));
  assert.ok(routes.src.includes('pages/volunteer/VolunteerProfilePage'), '个人信息页未注册到 main_pages');
});

test('个人信息页覆盖 Android 端四个分区的全部字段', async () => {
  const page = await source('pages/volunteer/VolunteerProfilePage.ets');
  for (const label of [
    '基本信息', '姓名', '学号', '届别', '学院', '班级',
    '个人资料', '身份证号', '联系电话', 'QQ号', '籍贯', '民族', '政治面貌',
    '住宿信息', '校区', '宿舍楼', '宿舍楼层', '宿舍门牌号',
    '志愿服务资料', '省份', '城市', '志愿者编号', '专业特长', '爱好及技能', '服务意向',
  ]) {
    assert.ok(page.includes(`'${label}'`), `缺少字段 ${label}`);
  }
  assert.match(page, /VolunteerProfileApi\.load\(\)/);
  assert.match(page, /VolunteerProfileApi\.update\(plan\.changes\)/);
  assert.match(page, /buildProfileSavePlan\(this\.profile, this\.draft\(\)\)/);
  assert.match(page, /重新加载/);
  assert.match(page, /保存成功/);
  assert.match(page, /router\.back\(\)/);
  assert.match(page, /enableAutoFill\(false\)/, '身份证号等敏感输入未关闭自动填充');
});

test('保存前按模型校验并只提交 plan.changes；成功提示并返回', async () => {
  const page = await source('pages/volunteer/VolunteerProfilePage.ets');
  const still = extractMethod(page, '  private async stillCurrent(', '\n  private applyProfile(');
  const saveAndDraft = extractMethod(page, '  private draft(): VolunteerProfileDraft {', '\n  private async changeCampus(');

  async function runSave({ profile = baseProfile(), change = {}, update } = {}) {
    const toasts = [];
    let backs = 0;
    const calls = [];
    let epoch = 7;
    const storage = { getSessionEpoch: () => epoch, getStudentId: async () => '20240001' };
    const code = stripTypeScriptTypes(`class P { ${still}\n${saveAndDraft} }; P;`, { mode: 'transform' });
    const P = runInNewContext(code, {
      console, Error,
      AppStorage: { getInstance: () => storage },
      promptAction: { showToast: (options) => toasts.push(options.message) },
      router: { back: () => { backs++; } },
      VolunteerProfileApi: {
        update: async (changes) => {
          calls.push(changes);
          if (update) return update(changes);
        },
      },
      buildProfileSavePlan,
    });
    const p = new P();
    Object.assign(p, draftFromProfile(profile), {
      profile, hasProfile: true, loading: false, saving: false,
      sessionEpoch: 7, studentId: '20240001',
    });
    Object.assign(p, change);
    await p.save();
    return { p, toasts, backs, calls, setEpoch: (value) => { epoch = value; } };
  }

  const success = await runSave({ change: { phone: '13900000000' } });
  assert.deepEqual(success.calls, [{ phone: '13900000000', dormitoryHouseNum: 305 }]);
  assert.deepEqual(success.toasts, ['保存成功']);
  assert.equal(success.backs, 1);
  assert.equal(success.p.saving, false);

  const invalid = await runSave({ change: { dormitoryHouseNum: '12' } });
  assert.equal(invalid.calls.length, 0, '校验失败不能发请求');
  assert.deepEqual(invalid.toasts, ['请填写完整的宿舍门牌号']);
  assert.equal(invalid.backs, 0);

  const failed = await runSave({ change: { phone: '139' }, update: async () => { throw new Error('网络异常'); } });
  assert.equal(failed.calls.length, 1);
  assert.deepEqual(failed.toasts, ['网络异常']);
  assert.equal(failed.backs, 0);
  assert.equal(failed.p.saving, false, '失败后应恢复保存按钮');

  const switched = await runSave({
    change: { phone: '139' },
    update: async () => {},
  });
  // 保存中切号的场景单独验证：在 update 回调里改变会话。
  assert.equal(switched.toasts[0], '保存成功');
});

test('保存过程中切换账号不会向旧账号提示成功或回退页面', async () => {
  const page = await source('pages/volunteer/VolunteerProfilePage.ets');
  const still = extractMethod(page, '  private async stillCurrent(', '\n  private applyProfile(');
  const saveAndDraft = extractMethod(page, '  private draft(): VolunteerProfileDraft {', '\n  private async changeCampus(');
  const toasts = [];
  let backs = 0;
  let epoch = 7;
  const P = runInNewContext(stripTypeScriptTypes(`class P { ${still}\n${saveAndDraft} }; P;`, { mode: 'transform' }), {
    console, Error,
    AppStorage: { getInstance: () => ({ getSessionEpoch: () => epoch, getStudentId: async () => '20240001' }) },
    promptAction: { showToast: (options) => toasts.push(options.message) },
    router: { back: () => { backs++; } },
    VolunteerProfileApi: { update: async () => { epoch = 8; } },
    buildProfileSavePlan,
  });
  const p = new P();
  Object.assign(p, draftFromProfile(baseProfile()), {
    profile: baseProfile(), hasProfile: true, loading: false, saving: false,
    sessionEpoch: 7, studentId: '20240001', phone: '13900000000',
  });
  await p.save();
  assert.deepEqual(toasts, []);
  assert.equal(backs, 0);
  assert.equal(p.saving, false);
});
