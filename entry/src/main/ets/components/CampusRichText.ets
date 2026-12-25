import { decodeHtmlEntities } from '../net/CampusWallApi';

interface RichTextRun {
  text: string;
  bold: boolean;
  italic: boolean;
  underline: boolean;
  strike: boolean;
}

function parseRichText(value: string): RichTextRun[] {
  // 先按原始源码识别标签，只对文本段解码实体。
  // 发布时 < 会转义成 &lt;，展示时必须原样显示，不能解码后再被当成标签剥离。
  const source = value || '';
  const runs: RichTextRun[] = [];
  // 只把 "<字母…>"（或 "</字母…>"）当成标签：标题/正文里的 "9<10>8"、"<3个月小猫>"
  // 是普通文本，不能被当成标签整段剥掉。未知 HTML 标签（如 <span>）仍会被移除。
  const tagPattern = /<\/?[a-zA-Z][^>]*>/g;
  let boldDepth = 0;
  let italicDepth = 0;
  let underlineDepth = 0;
  let strikeDepth = 0;
  let cursor = 0;

  const append = (text: string): void => {
    if (!text) return;
    const bold = boldDepth > 0;
    const italic = italicDepth > 0;
    const underline = underlineDepth > 0;
    const strike = strikeDepth > 0;
    const last = runs.length > 0 ? runs[runs.length - 1] : undefined;
    if (last && last.bold === bold && last.italic === italic && last.underline === underline && last.strike === strike) {
      last.text += text;
    } else {
      runs.push({ text, bold, italic, underline, strike });
    }
  };

  const appendNewline = (): void => {
    if (runs.length === 0) return;
    const last = runs[runs.length - 1];
    if (!last.text.endsWith('\n')) append('\n');
  };

  let match: RegExpExecArray | null = tagPattern.exec(source);
  while (match) {
    append(decodeHtmlEntities(source.substring(cursor, match.index)));
    const tag = match[0].toLowerCase();
    const closing = tag.startsWith('</');
    if (/^<\/?(?:b|strong)\b/.test(tag)) boldDepth = Math.max(0, boldDepth + (closing ? -1 : 1));
    else if (/^<\/?(?:i|em)\b/.test(tag)) italicDepth = Math.max(0, italicDepth + (closing ? -1 : 1));
    else if (/^<\/?u\b/.test(tag)) underlineDepth = Math.max(0, underlineDepth + (closing ? -1 : 1));
    else if (/^<\/?(?:s|strike|del)\b/.test(tag)) strikeDepth = Math.max(0, strikeDepth + (closing ? -1 : 1));
    else if (/^<br\b/.test(tag) || (/^<\/?(?:p|div)\b/.test(tag) && closing)) appendNewline();
    cursor = match.index + match[0].length;
    match = tagPattern.exec(source);
  }
  append(decodeHtmlEntities(source.substring(cursor)));
  if (runs.length === 0) {
    runs.push({ text: decodeHtmlEntities(source), bold: false, italic: false, underline: false, strike: false });
  }
  runs[0].text = runs[0].text.replace(/^\s+/, '');
  runs[runs.length - 1].text = runs[runs.length - 1].text.replace(/\s+$/, '');
  return runs.filter((run: RichTextRun) => run.text.length > 0);
}

@Component
export struct CampusRichText {
  @Prop content: string = '';
  @Prop fontSize: number = 18;
  @Prop textColor: string = '#333333';
  @Prop baseBold: boolean = false;
  @Prop lineHeight: number = 28;

  build() {
    Text() {
      ForEach(parseRichText(this.content), (run: RichTextRun) => {
        Span(run.text)
          .fontWeight(this.baseBold || run.bold ? FontWeight.Bold : FontWeight.Normal)
          .fontStyle(run.italic ? FontStyle.Italic : FontStyle.Normal)
          .decoration({ type: run.underline ? TextDecorationType.Underline :
            (run.strike ? TextDecorationType.LineThrough : TextDecorationType.None) })
      }, (run: RichTextRun, index: number) => `${index}-${run.text}-${run.bold}-${run.italic}-${run.underline}-${run.strike}`)
    }.width('100%').fontSize(this.fontSize).fontColor(this.textColor).lineHeight(this.lineHeight)
  }
}
