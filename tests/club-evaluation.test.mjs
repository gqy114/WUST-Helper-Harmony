import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { stripTypeScriptTypes } from 'node:module';
import { test } from 'node:test';
import { runInNewContext } from 'node:vm';

async function pageMethods(path, names, stubs) {
  const page = await readFile(new URL('../entry/src/main/ets/' + path, import.meta.url), 'utf8');
  const methods = names.map(name => {
    const match = page.match(new RegExp(`^  private (?:async )?${name}\\([^\\n]*[\\s\\S]*?^  \\}`, 'm'));
    assert.ok(match, name);
    return match[0];
  });
  return runInNewContext(stripTypeScriptTypes(`(class { ${methods.join('\n')} })`), stubs);
}

test('批量评教失败后停在失败项，已完成的选项移除并要求刷新', async () => {
  const attempted = [];
  const Page = await pageMethods('pages/campus/TeachingEvaluationPage.ets', ['submitSelected', 'submittedCourse'], {
    AppStorage: { getInstance: () => ({ getSessionEpoch: () => 1, isSessionCurrent: () => true }) },
    promptAction: { showDialog: async () => ({ index: 1 }) },
    isEvaluationBatchOpen: () => true,
    ACCENT: '#000',
    CampusHomeApi: { evaluation: async (action, payload) => {
      assert.equal(action, 'submit');
      assert.equal(payload.highest, true);
      assert.equal(payload.comment, '评价建议');
      attempted.push(payload.courseQuery);
      if (payload.courseQuery === 'B') throw new Error('网络异常');
      return { query: payload.courseQuery, submitted: true };
    } },
  });
  const page = Object.assign(new Page(), {
    batch: { query: 'batch' }, courses: ['A', 'B', 'C'].map(query => ({ query, name: query })),
    selectedCourses: ['A', 'B', 'C'], batchComment: ' 评价建议 ', selectable: course => !course.submitted,
  });
  await page.submitSelected(true);
  assert.deepEqual(attempted, ['A', 'B']);
  assert.deepEqual(page.selectedCourses, ['B', 'C']);
  assert.equal(page.courses[0].submitted, true);
  assert.equal(page.submitUncertain, true);
  assert.match(page.message, /已确认提交 1 门.*刷新/);
  await page.submitSelected(true);
  assert.deepEqual(attempted, ['A', 'B']);
});

test('单门评教要求会话未变化且后端明确确认提交', async () => {
  let current = true;
  let calls = 0;
  const Page = await pageMethods('pages/campus/TeachingEvaluationPage.ets', ['confirm', 'validateOptions', 'submittedCourse'], {
    AppStorage: { getInstance: () => ({ getSessionEpoch: () => 1, isSessionCurrent: () => current }) },
    promptAction: { showDialog: async () => ({ index: 1 }) },
    isEvaluationBatchOpen: () => true,
    ACCENT: '#000',
    CampusHomeApi: { evaluation: async () => { calls++; return { query: 'course', submitted: false }; } },
    TeachingEvaluationReminder: { check: async () => {} },
  });
  const page = Object.assign(new Page(), {
    busy: false, submitUncertain: false, message: '', answers: { q: 'a' }, comment: '',
    batch: { query: 'batch' }, course: { query: 'course', name: '课程' },
    form: { questions: [{ id: 'q', options: [{ id: 'a', label: '好' }] }], commentRequired: false },
    courses: [{ query: 'course', name: '课程' }], selectedCourses: [],
    getUIContext: () => ({ getHostContext: () => ({}) }),
    validateOptions: () => true,
    completed: () => false,
  });
  await page.confirm();
  assert.equal(calls, 1);
  assert.equal(page.submitUncertain, true, '未明确确认时应停在不确定状态');
  assert.match(page.message, /未确认.*刷新/);
  assert.ok(page.course, '未确认时不能清除当前课程');

  current = false;
  page.busy = false;
  page.submitUncertain = false;
  page.message = '';
  await page.confirm();
  assert.equal(calls, 1, '会话变化后不应再次提交');
  assert.match(page.message, /账号状态已变化/);
});

test('社团动态使用最旧帖 ID 加载下一页，结束后关闭更多入口', async () => {
  const cursors = [];
  const Page = await pageMethods('components/ClubSpacePanel.ets', ['load'], {
    PAGE_SIZE: 20,
    ClubSpaceApi: {
      space: async () => ({ id: 5 }),
      posts: async (id, cursor) => {
        assert.equal(id, 5);
        cursors.push(cursor);
        return cursor === 0 ? Array.from({ length: 20 }, (_, index) => ({ id: 30 - index })) : [{ id: 10 }];
      },
    },
  });
  const page = Object.assign(new Page(), { tab: 0, active: true, clubId: 5, posts: [] });
  await page.load();
  assert.equal(page.more, true);
  await page.load(true);
  assert.deepEqual(cursors, [0, 11]);
  assert.equal(page.posts.at(-1).id, 10);
  assert.equal(page.more, false);
});
