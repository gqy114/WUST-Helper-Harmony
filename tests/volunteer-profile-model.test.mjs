// 志愿个人信息：草稿转换与保存校验对齐 Android 端 VolunteerProfileActivity。
import { test } from 'node:test';
import assert from 'node:assert/strict';
import {
  buildProfileSavePlan,
  campusName,
  draftFromProfile,
  optionIndex,
  optionName,
  sameNumberList,
  valueNumber,
  valueText
} from '../entry/src/main/ets/model/VolunteerProfileModel.ts';

function baseProfile() {
  return {
    studentName: '张三',
    studentNum: '20240001',
    level: '2024',
    collegeName: '计算机科学与技术学院',
    className: '网络工程2401',
    idCardNumber: '420000200001010000',
    phone: '13800000000',
    qqNum: 123456,
    nativePlace: '湖北武汉',
    nationId: 1,
    nationName: '汉族',
    politicalOutlook: 2,
    politicalOutlookName: '共青团员',
    campus: 1,
    dormitoryBuilding: 3,
    buildingName: '1号楼',
    dormitoryLayer: 4,
    dormitoryHouseNum: 305,
    provinceId: 42,
    provinceName: '湖北省',
    cityId: 421,
    cityName: '武汉市',
    registeredVolunteerNum: 'V001',
    professionalExpertise: '摄影',
    hobbiesAndSkills: '篮球',
    serverIntention: [1, 2],
  };
}

function draft(profile = baseProfile()) {
  return draftFromProfile(profile);
}

test('资料草稿把数字字段转为文本，多选意向转数字数组并去重', () => {
  const profile = { ...baseProfile(), qqNum: 123456, dormitoryHouseNum: '305', serverIntention: ['1', 2, 2, 0] };
  const result = draftFromProfile(profile);
  assert.equal(result.qqNum, '123456');
  assert.equal(result.dormitoryHouseNum, '305');
  assert.equal(result.dormitoryLayer, '4');
  assert.equal(result.phone, '13800000000');
  assert.deepEqual(result.serverIntention, [1, 2]);
  assert.equal(result.nationId, 1);
});

test('未修改时不提交任何字段（门牌号不再恒定提交）', () => {
  const profile = baseProfile();
  const plan = buildProfileSavePlan(profile, draft(profile));
  assert.equal(plan.error, '');
  assert.deepEqual(plan.changes, {});
});

test('存量门牌号为空/非纯数字时，只改手机号也能保存', () => {
  for (const stored of ['', '东101', '30A', '12']) {
    const profile = { ...baseProfile(), dormitoryHouseNum: stored };
    const current = draft(profile);
    current.phone = '13900000000';
    const plan = buildProfileSavePlan(profile, current);
    assert.equal(plan.error, '', `存量门牌号 ${stored} 不应阻塞其他字段保存`);
    assert.deepEqual(plan.changes, { phone: '13900000000' });
    assert.equal(plan.changes.dormitoryHouseNum, undefined, '未修改的门牌号不应被归一化重写');
  }
});

test('修改门牌号时仍要求 >= 100 的纯数字；修改楼层仍需整数', () => {
  const profile = { ...baseProfile(), dormitoryHouseNum: '' };
  const invalidRoom = draft(profile);
  invalidRoom.dormitoryHouseNum = '12';
  assert.equal(buildProfileSavePlan(profile, invalidRoom).error, '请填写完整的宿舍门牌号');
  const validRoom = draft(profile);
  validRoom.dormitoryHouseNum = '1203';
  assert.equal(buildProfileSavePlan(profile, validRoom).changes.dormitoryHouseNum, 1203);
});

test('只提交变化字段并 trim，未变化的选择不提交', () => {
  const profile = baseProfile();
  const current = draft(profile);
  current.phone = ' 13900000000 ';
  current.nativePlace = '湖北黄冈';
  current.nationId = 2;
  current.serverIntention = [2];
  const plan = buildProfileSavePlan(profile, current);
  assert.equal(plan.error, '');
  assert.deepEqual(plan.changes, {
    phone: '13900000000',
    nativePlace: '湖北黄冈',
    nationId: 2,
    serverIntention: [2],
  });
});

test('门牌号必须完整（>=100 且为整数），否则不提交', () => {
  const profile = baseProfile();
  for (const value of ['', '12', '99', '3a5', '-305']) {
    const current = draft(profile);
    current.dormitoryHouseNum = value;
    const plan = buildProfileSavePlan(profile, current);
    assert.equal(plan.error, '请填写完整的宿舍门牌号', `门牌号 ${value} 应被拒绝`);
    assert.deepEqual(plan.changes, {});
  }
});

test('改校区后未选宿舍楼，或改省份后未选城市时拒绝保存', () => {
  const profile = baseProfile();
  const changedCampus = draft(profile);
  changedCampus.campus = 2;
  changedCampus.dormitoryBuilding = 0;
  let plan = buildProfileSavePlan(profile, changedCampus);
  assert.equal(plan.error, '请选择对应的宿舍楼或城市');

  // 页面切换校区时会把宿舍楼清空；即使楼层/门牌号看起来没变也不能提交。
  const sameCampusCleared = draft(profile);
  sameCampusCleared.dormitoryBuilding = 0;
  plan = buildProfileSavePlan(profile, sameCampusCleared);
  assert.equal(plan.error, '请选择对应的宿舍楼或城市');

  const changedProvince = draft(profile);
  changedProvince.provinceId = 43;
  changedProvince.cityId = 0;
  plan = buildProfileSavePlan(profile, changedProvince);
  assert.equal(plan.error, '请选择对应的宿舍楼或城市');

  const clearedCity = draft(profile);
  clearedCity.cityId = 0;
  plan = buildProfileSavePlan(profile, clearedCity);
  assert.equal(plan.error, '请选择对应的宿舍楼或城市');

  const fixed = draft(profile);
  fixed.campus = 2;
  fixed.dormitoryBuilding = 5;
  fixed.provinceId = 43;
  fixed.cityId = 431;
  plan = buildProfileSavePlan(profile, fixed);
  assert.equal(plan.error, '');
  assert.equal(plan.changes.campus, 2);
  assert.equal(plan.changes.dormitoryBuilding, 5);
  assert.equal(plan.changes.provinceId, 43);
  assert.equal(plan.changes.cityId, 431);
});

test('修改楼层时必须是有效整数，空值和非法值不提交', () => {
  const profile = baseProfile();
  const empty = draft(profile);
  empty.dormitoryLayer = '  ';
  assert.equal(buildProfileSavePlan(profile, empty).error, '请填写宿舍楼层');
  const invalid = draft(profile);
  invalid.dormitoryLayer = '四层';
  assert.equal(buildProfileSavePlan(profile, invalid).error, '请输入有效的楼层');

  const valid = draft(profile);
  valid.dormitoryLayer = ' 6 ';
  const plan = buildProfileSavePlan(profile, valid);
  assert.equal(plan.error, '');
  assert.equal(plan.changes.dormitoryLayer, 6);
});

test('服务意向按集合比较，顺序不同不算修改；勾选变化时提交完整数组', () => {
  assert.equal(sameNumberList([1, 2, 3], [3, 1, 2]), true);
  assert.equal(sameNumberList([1, 2], [1, 2, 3]), false);
  assert.equal(sameNumberList([1, 2], [2, 3]), false);

  const profile = baseProfile();
  const reordered = draft(profile);
  reordered.serverIntention = [2, 1];
  assert.deepEqual(buildProfileSavePlan(profile, reordered).changes, {});

  const changed = draft(profile);
  changed.serverIntention = [1, 3, 4];
  assert.deepEqual(buildProfileSavePlan(profile, changed).changes.serverIntention, [1, 3, 4]);
});

test('下拉选项工具：取值优先级、选中位置与校区名称', () => {
  assert.equal(optionName({ id: 7, nationName: '汉族' }), '汉族');
  assert.equal(optionName({ id: 7, cityName: '武汉市' }), '武汉市');
  assert.equal(optionName({ id: 7 }), '选项 7');
  assert.equal(optionIndex([{ id: 1 }, { id: '2' }], 2), 1);
  assert.equal(optionIndex([], 2), -1);
  assert.equal(campusName(1), '黄家湖');
  assert.equal(campusName(2), '青山');
  assert.equal(campusName(0), '请选择');
  assert.equal(valueNumber(' 12 '), 12);
  assert.equal(valueNumber(undefined), 0);
  assert.equal(valueText(0), '0');
  assert.equal(valueText(undefined), '');
});
