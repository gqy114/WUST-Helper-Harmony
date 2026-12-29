// 成绩单例是进程级的：退出登录/切号必须清空，否则图表统计与奖学金会读到上一账号的成绩。
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { stripTypeScriptTypes } from 'node:module';
import { runInNewContext } from 'node:vm';

const source = (path) => readFile(new URL(`../entry/src/main/ets/${path}`, import.meta.url), 'utf8');

test('GradeStore 提供账号归属标记与 clear()', async () => {
  const store = await source('store/GradeStore.ets');
  assert.match(store, /ownerStudentId: string = '';/, '缺少成绩归属学号');
  assert.match(store, /clear\(\): void \{/, '缺少 clear()');
  const body = store.match(/  clear\(\): void \{[\s\S]*?\n  \}/);
  assert.ok(body, 'clear() 未找到');
  const clearMethod = body[0];
  const P = runInNewContext(stripTypeScriptTypes(`class P {
    gradeList = [{ id: 1 }];
    allGradeList = [{ id: 1 }];
    currentTerm = '2025-2026-1';
    termOptions = ['全部成绩'];
    termDisplayMap = { '全部成绩': '' };
    loading = true;
    errorMsg = '旧错误';
    ownerStudentId = 'A';
    ${clearMethod}
  }; P;`, { mode: 'transform' }), {});
  const instance = new P();
  instance.clear();
  assert.deepEqual(Array.from(instance.gradeList), []);
  assert.deepEqual(Array.from(instance.allGradeList), []);
  assert.equal(instance.currentTerm, '');
  assert.deepEqual(Array.from(instance.termOptions), []);
  assert.deepEqual({ ...instance.termDisplayMap }, {});
  assert.equal(instance.loading, false);
  assert.equal(instance.errorMsg, '');
  assert.equal(instance.ownerStudentId, '');
});

test('进入成绩页时校验归属：账号不一致先清空单例', async () => {
  const page = await source('pages/campus/grade/GradePage.ets');
  assert.match(page, /private accountId: string = '';/, '缺少本次加载的学号记录');
  assert.match(page, /private loadSessionEpoch: number = 0;/, '缺少成绩加载会话代次');
  assert.match(page, /this\.loadSessionEpoch = ownerStorage\.getSessionEpoch\(\);/,
    '成绩加载没有固定会话代次');
  assert.match(page, /private async isGradeLoadCurrent\(\): Promise<boolean>/,
    '缺少成绩加载会话校验');
  assert.match(page, /this\.accountId = \(await ownerStorage\.getStudentId\(\)\)\.trim\(\);/);
  assert.match(page, /if \(this\.store\.ownerStudentId !== this\.accountId\) this\.store\.clear\(\);/,
    '账号不一致时没有清空上一账号的成绩');
  // 成功写入成绩的三条路径都要打归属标记（mock / 拉取 / 缓存恢复）
  const marks = (page.match(/this\.store\.ownerStudentId = this\.accountId;/g) || []).length;
  assert.ok(marks >= 3, `成绩归属标记应覆盖 mock/拉取/缓存三条路径，实际 ${marks} 处`);
  assert.match(page, /const resp = await GradeApi\.getGrade\(token\);\s*if \(!\(await this\.isGradeLoadCurrent\(\)\)\) return;/,
    '网络返回后没有再次校验账号，旧请求可能覆盖新账号成绩');
});

test('退出登录时清空成绩单例', async () => {
  const mine = await source('pages/mine/MinePage.ets');
  assert.match(mine, /import \{ GradeStore \} from '\.\.\/\.\.\/store\/GradeStore';/);
  const logout = mine.slice(mine.indexOf('private async clearLoginState'), mine.indexOf('@Builder', mine.indexOf('private async clearLoginState')));
  assert.match(logout, /GradeStore\.getInstance\(\)\.clear\(\);/, '退出登录没有清空成绩单例');
  assert.match(logout, /CourseStore\.getInstance\(\)\.setCourses\(\[\]\);/, '课程缓存仍应照常清空');
});
