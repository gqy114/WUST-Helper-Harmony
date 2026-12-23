// 空教室占用：把 weekRanges 展开成连续起止周，跳过一次性实验课。
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { stripTypeScriptTypes } from 'node:module';
import { runInNewContext } from 'node:vm';
import { courseWeekSpans } from '../entry/src/main/ets/model/CourseModel.ts';

const source = () => readFile(new URL('../entry/src/main/ets/pages/campus/ClassroomResultPage.ets', import.meta.url), 'utf8');

const flatten = (spans) => spans.flatMap(span => {
  const weeks = [];
  for (let w = span.startWeek; w <= span.endWeek; w++) weeks.push(w);
  return weeks;
});

test('周次范围拆分成连续区间，单双周和列表格式都不会被当成 1-25 周', () => {
  assert.deepEqual(courseWeekSpans('1-16'), [{ startWeek: 1, endWeek: 16 }]);
  assert.deepEqual(courseWeekSpans('1-4,6-8'), [{ startWeek: 1, endWeek: 4 }, { startWeek: 6, endWeek: 8 }]);
  assert.deepEqual(courseWeekSpans('1,3,5,7-16'), [
    { startWeek: 1, endWeek: 1 }, { startWeek: 3, endWeek: 3 }, { startWeek: 5, endWeek: 5 }, { startWeek: 7, endWeek: 16 },
  ]);
  assert.deepEqual(courseWeekSpans('1-16单'), [1, 3, 5, 7, 9, 11, 13, 15].map(w => ({ startWeek: w, endWeek: w })));
  assert.deepEqual(courseWeekSpans('1-16双'), [2, 4, 6, 8, 10, 12, 14, 16].map(w => ({ startWeek: w, endWeek: w })));
  assert.deepEqual(courseWeekSpans('1-3,3-5'), [{ startWeek: 1, endWeek: 5 }]);
  assert.deepEqual(courseWeekSpans('1-16周'), [{ startWeek: 1, endWeek: 16 }]);
  assert.deepEqual(courseWeekSpans('8'), [{ startWeek: 8, endWeek: 8 }]);
  assert.deepEqual(courseWeekSpans(''), []);
  assert.deepEqual(courseWeekSpans('abc'), []);
  assert.deepEqual(flatten(courseWeekSpans('1-30')), Array.from({ length: 25 }, (_, i) => i + 1));
});

test('空教室结果页按 courseWeekSpans 上报，且没有写死的 1-25 周', async () => {
  const page = await source();
  assert.match(page, /courseWeekSpans\(item\.weekRanges \|\| ''\)/, '页面未使用周次解析');
  assert.doesNotMatch(page, /startWeek:\s*1,\s*endWeek:\s*25/, '仍在上报 1-25 周');
  assert.match(page, /const spans = courseWeekSpans/, '没有生成 spans');
  assert.match(page, /startWeek: spans\[j\]\.startWeek/, '未用实际区间起始周上报');
  assert.match(page, /endWeek: spans\[j\]\.endWeek/, '未用实际区间结束周上报');
  assert.match(page, /this\.isOneOffCourse\(item\.isPhysicalExperiment, item\.courseName\)/, '未跳过物理实验等一次性课程');
});

test('一次性课程判定覆盖标记、物理实验名称和实验序号', async () => {
  const page = await source();
  const start = page.indexOf('  private isOneOffCourse(');
  const end = page.indexOf('\n  }', start);
  assert.ok(start >= 0 && end > start);
  const code = stripTypeScriptTypes(`class P { ${page.slice(start, end + 4)} }\nP;`, { mode: 'transform' });
  const P = runInNewContext(code, {});
  const instance = new P();
  assert.equal(instance.isOneOffCourse(true, '任意课程'), true);
  assert.equal(instance.isOneOffCourse(false, '物理实验A'), true);
  assert.equal(instance.isOneOffCourse(false, '实验12-3'), true);
  assert.equal(instance.isOneOffCourse(false, '高等数学'), false);
  assert.equal(instance.isOneOffCourse(undefined, undefined), false);
});
