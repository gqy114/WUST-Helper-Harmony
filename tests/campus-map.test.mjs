import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { stripTypeScriptTypes } from 'node:module';
import { test } from 'node:test';

const source = await readFile(new URL('../entry/src/main/ets/model/CampusMap.ts', import.meta.url), 'utf8');
const model = await import('data:text/javascript;base64,' + Buffer.from(stripTypeScriptTypes(source)).toString('base64'));
const hash = 'a'.repeat(64);

function fixture() {
  return [{
    id: 'huangjiahu', name: '黄家湖', image: hash, bounds: [30.5, 114.2, 30.4, 114.3],
    landmarks: [],
    buildings: [{
      id: 'teaching-1', name: '教一楼', category: 'teaching', number: '1', point: [0.2, 0.5],
      aliases: ['恒大楼'], keywords: ['公共教学'],
      floorPlan: { floors: 4, shapes: [
        { rect: [0, 0, 10, 20], rooms: '1#08 1#09', levels: '234' },
      ] },
    }],
  }];
}

test('地图资源路径固定，拒绝目录穿越和无效地图坐标', () => {
  assert.equal(model.assetPath(hash, 'data'), `data/${hash}.json`);
  assert.equal(model.assetPath(hash, 'image'), `images/${hash}.webp`);
  assert.throws(() => model.assetPath('../manifest.json', 'image'), /校验失败/);
  assert.deepEqual(model.parseCampusMap(JSON.stringify(fixture())), fixture());
  const bad = fixture();
  bad[0].buildings[0].point = [1.5, 0.5];
  assert.throws(() => model.parseCampusMap(JSON.stringify(bad)), /地点数据无效/);
});

test('搜索楼名、别名和教室，只有楼层图中存在的门牌进入对应楼层', () => {
  const place = fixture()[0].buildings[0];
  for (const query of ['教一楼', '恒大楼', '公共教学', ' 1309 ']) {
    assert.equal(model.matchesCampusPlace(place, query), true);
  }
  assert.deepEqual(model.findCampusRoom(place, '1309'), { code: '1309', level: 3 });
  assert.equal(model.findCampusRoom(place, '1109'), undefined);
  assert.equal(model.matchesCampusPlace(place, '9999'), false);
});

test('定位按墨卡托投影贴合底图边界，校区以外不画定位点', () => {
  const bounds = fixture()[0].bounds;
  assert.deepEqual(model.projectCampusLocation(bounds, 30.5, 114.2), [0, 0]);
  assert.deepEqual(model.projectCampusLocation(bounds, 30.4, 114.3), [1, 1]);
  assert.deepEqual(model.projectCampusLocation(bounds, 30.35, 114.25), []);
});

test('校验后端最新发布索引样本', { skip: !process.env.WUST_CAMPUS_MAP_FIXTURE }, async () => {
  const real = model.parseCampusMap(await readFile(process.env.WUST_CAMPUS_MAP_FIXTURE, 'utf8'));
  assert.deepEqual(real.map(campus => campus.id).sort(), ['hongshan', 'huangjiahu', 'qingshan']);
  assert.ok(real.flatMap(campus => campus.buildings).some(place => !!place.floorPlan));
});
