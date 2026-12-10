/**
 * HtmlDom.ets — 轻量 HTML 解析与选择器
 *
 * 安卓端用 jsoup 解析学习通的课程页与作业页。鸿蒙没有等价库，
 * 这里实现一个够用的子集：标签树 + 后代选择器 + 常用属性选择器。
 * 支持：tag、.class、#id、[attr]、[attr=v]、[attr*=v]、[attr^=v]、
 *       逗号分组、空格后代组合。
 */

const VOID_TAGS: string[] = [
  'br', 'img', 'input', 'meta', 'link', 'hr', 'area', 'base',
  'col', 'embed', 'source', 'track', 'wbr', 'param'
];

class AttrCondition {
  name: string = '';
  /** '' 存在即可；'=' 等于；'*=' 包含；'^=' 前缀 */
  op: string = '';
  value: string = '';
}

class Compound {
  tag: string = '';
  id: string = '';
  classes: string[] = [];
  attrs: AttrCondition[] = [];
}

export class HtmlNode {
  tag: string = '';
  attrs: Record<string, string> = {};
  children: HtmlNode[] = [];
  parent: HtmlNode | null = null;
  private textParts: string[] = [];

  constructor(tag: string) {
    this.tag = tag;
  }

  appendText(text: string): void {
    if (text) this.textParts.push(text);
  }

  attr(name: string): string {
    const value = this.attrs[name];
    return value === undefined || value === null ? '' : value;
  }

  hasAttr(name: string): boolean {
    return this.attrs[name] !== undefined;
  }

  /** 递归取文本并折叠空白，语义接近 jsoup 的 text()。 */
  text(): string {
    const parts: string[] = [];
    this.collectText(parts);
    return parts.join(' ').replace(/\s+/g, ' ').trim();
  }

  private collectText(parts: string[]): void {
    for (let i = 0; i < this.textParts.length; i++) parts.push(this.textParts[i]);
    for (let i = 0; i < this.children.length; i++) this.children[i].collectText(parts);
  }

  /** 深度优先收集后代元素。 */
  descendants(out: HtmlNode[]): void {
    for (let i = 0; i < this.children.length; i++) {
      out.push(this.children[i]);
      this.children[i].descendants(out);
    }
  }

  select(selector: string): HtmlNode[] {
    const groups = selector.split(',');
    const all: HtmlNode[] = [];
    this.descendants(all);
    const result: HtmlNode[] = [];
    for (let g = 0; g < groups.length; g++) {
      const group = groups[g].trim();
      if (!group) continue;
      const parts = HtmlDomUtil.parseGroup(group);
      if (parts.length === 0) continue;
      for (let i = 0; i < all.length; i++) {
        const node = all[i];
        if (result.indexOf(node) >= 0) continue;
        if (HtmlDomUtil.matchesChain(node, parts, parts.length - 1)) result.push(node);
      }
    }
    return result;
  }

  selectFirst(selector: string): HtmlNode | null {
    const list = this.select(selector);
    return list.length > 0 ? list[0] : null;
  }

  getElementById(id: string): HtmlNode | null {
    const all: HtmlNode[] = [];
    this.descendants(all);
    for (let i = 0; i < all.length; i++) {
      if (all[i].attr('id') === id) return all[i];
    }
    return null;
  }
}

export class HtmlDomUtil {
  static parseGroup(group: string): Compound[] {
    const tokens = group.split(/\s+/).filter((item: string) => item.length > 0);
    const parts: Compound[] = [];
    for (let i = 0; i < tokens.length; i++) {
      const compound = HtmlDomUtil.parseCompound(tokens[i]);
      if (compound) parts.push(compound);
    }
    return parts;
  }

  static parseCompound(token: string): Compound | null {
    const compound = new Compound();
    const regex = /([.#]?[\w-]+|\[[^\]]*\]|\*)/g;
    let match = regex.exec(token);
    let index = 0;
    let matchedAny = false;
    while (match !== null) {
      if (match.index !== index) return null;
      index += match[0].length;
      matchedAny = true;
      const piece = match[0];
      if (piece === '*') {
        compound.tag = '*';
      } else if (piece.startsWith('.')) {
        compound.classes.push(piece.substring(1));
      } else if (piece.startsWith('#')) {
        compound.id = piece.substring(1);
      } else if (piece.startsWith('[')) {
        const inner = piece.substring(1, piece.length - 1);
        const condition = new AttrCondition();
        const eqIndex = inner.indexOf('=');
        if (eqIndex < 0) {
          condition.name = inner.trim();
          condition.op = '';
          condition.value = '';
        } else {
          let name = inner.substring(0, eqIndex).trim();
          let op = '=';
          if (name.endsWith('*') || name.endsWith('^') || name.endsWith('$')) {
            op = `${name.substring(name.length - 1)}=`;
            name = name.substring(0, name.length - 1);
          }
          condition.name = name;
          condition.op = op;
          condition.value = inner.substring(eqIndex + 1).trim().replace(/^["']|["']$/g, '');
        }
        compound.attrs.push(condition);
      } else {
        compound.tag = piece.toLowerCase();
      }
      match = regex.exec(token);
    }
    if (!matchedAny || index !== token.length) return null;
    return compound;
  }

  static matchesCompound(node: HtmlNode, compound: Compound): boolean {
    if (compound.tag && compound.tag !== '*' && node.tag !== compound.tag) return false;
    if (compound.id && node.attr('id') !== compound.id) return false;
    for (let i = 0; i < compound.classes.length; i++) {
      const classes = node.attr('class').split(/\s+/);
      if (classes.indexOf(compound.classes[i]) < 0) return false;
    }
    for (let i = 0; i < compound.attrs.length; i++) {
      const condition = compound.attrs[i];
      if (!node.hasAttr(condition.name)) return false;
      const actual = node.attr(condition.name);
      if (condition.op === '=' && actual !== condition.value) return false;
      if (condition.op === '*=' && actual.indexOf(condition.value) < 0) return false;
      if (condition.op === '^=' && !actual.startsWith(condition.value)) return false;
      if (condition.op === '$=' && !actual.endsWith(condition.value)) return false;
    }
    return true;
  }

  static matchesChain(node: HtmlNode, parts: Compound[], index: number): boolean {
    if (index < 0) return true;
    if (!HtmlDomUtil.matchesCompound(node, parts[index])) return false;
    if (index === 0) return true;
    let current = node.parent;
    while (current !== null && current.tag !== '#document') {
      if (HtmlDomUtil.matchesChain(current, parts, index - 1)) return true;
      current = current.parent;
    }
    return false;
  }
}

function findTagEnd(html: string, start: number): number {
  let quote = '';
  for (let i = start + 1; i < html.length; i++) {
    const ch = html.charAt(i);
    if (quote) {
      if (ch === quote) quote = '';
    } else if (ch === '"' || ch === '\'') {
      quote = ch;
    } else if (ch === '>') {
      return i;
    }
  }
  return -1;
}

function parseAttrs(text: string): Record<string, string> {
  const attrs: Record<string, string> = {};
  const regex = /([^\s=\/>]+)(?:\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s>]*)))?/g;
  let match = regex.exec(text);
  while (match !== null) {
    const name = match[1].toLowerCase();
    const value = match[2] !== undefined ? match[2] :
      (match[3] !== undefined ? match[3] : (match[4] !== undefined ? match[4] : ''));
    if (name) attrs[name] = value;
    match = regex.exec(text);
  }
  return attrs;
}

export function parseHtml(html: string): HtmlNode {
  const root = new HtmlNode('#document');
  const stack: HtmlNode[] = [root];
  const source = html ?? '';
  const lower = source.toLowerCase();
  let i = 0;
  while (i < source.length) {
    const lt = source.indexOf('<', i);
    if (lt < 0) {
      stack[stack.length - 1].appendText(source.substring(i));
      break;
    }
    if (lt > i) stack[stack.length - 1].appendText(source.substring(i, lt));

    if (source.startsWith('<!--', lt)) {
      const end = source.indexOf('-->', lt + 4);
      i = end < 0 ? source.length : end + 3;
      continue;
    }
    if (source.startsWith('<!', lt) || source.startsWith('<?', lt)) {
      const end = source.indexOf('>', lt);
      i = end < 0 ? source.length : end + 1;
      continue;
    }

    const gt = findTagEnd(source, lt);
    if (gt < 0) {
      stack[stack.length - 1].appendText(source.substring(lt));
      break;
    }
    const raw = source.substring(lt + 1, gt).trim();
    if (raw.startsWith('/')) {
      const name = raw.substring(1).trim().toLowerCase();
      for (let s = stack.length - 1; s > 0; s--) {
        if (stack[s].tag === name) {
          stack.length = s;
          break;
        }
      }
      i = gt + 1;
      continue;
    }

    const selfClose = raw.endsWith('/');
    const body = selfClose ? raw.substring(0, raw.length - 1) : raw;
    const spaceIndex = body.search(/\s/);
    const tag = (spaceIndex < 0 ? body : body.substring(0, spaceIndex)).toLowerCase();
    const attrText = spaceIndex < 0 ? '' : body.substring(spaceIndex);
    const node = new HtmlNode(tag);
    node.attrs = parseAttrs(attrText);
    node.parent = stack[stack.length - 1];
    stack[stack.length - 1].children.push(node);
    i = gt + 1;

    if (selfClose || VOID_TAGS.indexOf(tag) >= 0) continue;
    if (tag === 'script' || tag === 'style') {
      const close = lower.indexOf(`</${tag}`, i);
      if (close < 0) {
        // 没有闭合标签：把剩余内容当作脚本/样式吞掉，不能让 i 回到 0。
        i = source.length;
        continue;
      }
      const closeEnd = source.indexOf('>', close);
      // 有 </script 但没有 > 时也必须推进到末尾，否则 indexOf 返回 -1 造成死循环。
      i = closeEnd < 0 ? source.length : closeEnd + 1;
      continue;
    }
    stack.push(node);
  }
  return root;
}
