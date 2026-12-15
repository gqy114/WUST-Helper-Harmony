// 课表刷新：刷新成功后才播放课表块陆续入场，失败不播动画。
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';

const source = (path) => readFile(new URL(`../entry/src/main/ets/${path}`, import.meta.url), 'utf8');

test('刷新入口不再在请求前就播放入场动画', async () => {
  const page = await source('pages/course/CoursePage.ets');
  const body = page.slice(page.indexOf('private async onRefresh()'), page.indexOf('private onCourseTap'));
  assert.ok(body.length > 0);
  const firstAwait = body.indexOf('await');
  const firstEntrance = body.indexOf('this.entranceKey += 1');
  assert.ok(firstAwait >= 0 && firstEntrance > firstAwait,
    '入场动画必须在刷新请求之后触发，不能点刷新就先播');
  assert.doesNotMatch(body, /animatedVisibleCourses/, '旧的“请求前先播一次”逻辑应已移除');
});

test('只有刷新成功才重建课表块并播放入场动画', async () => {
  const page = await source('pages/course/CoursePage.ets');
  const body = page.slice(page.indexOf('private async onRefresh()'), page.indexOf('private onCourseTap'));
  // 失败分支只提示，不 bump 任何 key。
  const fail = body.slice(body.indexOf('if (!refreshed)'));
  const failBranch = fail.slice(0, fail.indexOf('} else {'));
  assert.doesNotMatch(failBranch, /refreshKey/, '刷新失败不应重建课表块');
  assert.doesNotMatch(failBranch, /entranceKey/, '刷新失败不应播放入场动画');
  // 成功分支同时重建与播动画，保证同一次提交里生效。
  const okBranch = body.slice(body.indexOf('} else {'), body.indexOf('} catch'));
  assert.match(okBranch, /this\.refreshKey = this\.refreshKey \+ 1;/, '成功后应重建课表块');
  assert.match(okBranch, /this\.entranceKey \+= 1;/, '成功后应播放入场动画');
  assert.ok(okBranch.indexOf('refreshKey') < okBranch.indexOf('entranceKey'), '先重建再播动画');
});
