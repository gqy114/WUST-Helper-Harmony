// 富文本先按原始源码识别标签，文本段里的 &lt; 不能再被当成 HTML 标签吞掉。
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { stripTypeScriptTypes } from 'node:module';
import { SourceTextModule } from 'node:vm';

const source = (path) => readFile(new URL(`../entry/src/main/ets/${path}`, import.meta.url), 'utf8');

async function loadParser() {
  const rich = await source('components/CampusRichText.ets');
  const start = rich.indexOf('interface RichTextRun');
  const end = rich.indexOf('@Component');
  assert.ok(start >= 0 && end > start);
  const api = await source('net/CampusWallApi.ets');
  const decodeStart = api.indexOf('export function decodeHtmlEntities');
  const decodeEnd = api.indexOf('interface WallData', decodeStart);
  assert.ok(decodeStart >= 0 && decodeEnd > decodeStart);
  const code = stripTypeScriptTypes(
    `${api.slice(decodeStart, decodeEnd)}\n${rich.slice(start, end)}\nexport { parseRichText };`,
    { mode: 'transform' });
  const mod = new SourceTextModule(code);
  await mod.link(() => { throw new Error('no imports expected'); });
  await mod.evaluate();
  return mod.namespace.parseRichText;
}

test('用户输入的 < > 在实体解码后仍按普通文本显示，不被当作标签剥离', async () => {
  const parse = await loadParser();
  const runs = parse('1 &lt; 2 且 3 &gt; 2');
  assert.equal(runs.map(run => run.text).join(''), '1 < 2 且 3 > 2');
  assert.equal(runs.some(run => run.bold), false);
});

test('转义后的标记文字原样显示，只有后端原始标签才生效', async () => {
  const parse = await loadParser();
  const escaped = parse('&lt;b&gt;不是粗体&lt;/b&gt; 和 &lt;br&gt;');
  assert.equal(escaped.map(run => run.text).join(''), '<b>不是粗体</b> 和 <br>');
  assert.equal(escaped.some(run => run.bold), false);

  const raw = parse('<b>真的粗体</b>普通 &amp; 文本');
  assert.deepEqual(raw.map(run => [run.text, run.bold]), [['真的粗体', true], ['普通 & 文本', false]]);
});

test('真实 <br> 仍换行，未知 HTML 标签仍被剥离', async () => {
  const parse = await loadParser();
  assert.equal(parse('第一行<br>第二行').map(run => run.text).join(''), '第一行\n第二行');
  assert.equal(parse('a<span class="x">b</span>c').map(run => run.text).join(''), 'abc');
});
