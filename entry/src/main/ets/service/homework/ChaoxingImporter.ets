/**
 * ChaoxingImporter.ets — 超星学习通作业与考试导入
 *
 * 迁移来源：AndroidWustHelper request/ChaoxingAssignmentImporter.java
 *
 * 流程：登录 Cookie → 在学/已结束课程（含文件夹递归）→ 课程页换取 workEnc/examEnc
 *       → 分页拉取作业与考试列表（含已完成）。
 */
import { url } from '@kit.ArkTS';
import { CourseItem, TaskItem, taskUniqueKey, KIND_WORK, KIND_EXAM, PLATFORM_CHAOXING, computeDeadlineMs } from '../../model/HomeworkModels';
import { HomeworkHttp, HomeworkResponse } from '../../net/HomeworkHttp';
import { ImportResult, HomeworkAuthExpired, ProgressListener, buildResult } from './ImportTypes';
import { HtmlNode, parseHtml } from '../../utils/HtmlDom';

const ACTIVE_COURSE_LIST_URL: string = 'https://mooc2-ans.chaoxing.com/mooc2-ans/visit/courselistdata';
const ARCHIVED_COURSE_LIST_URL: string = 'https://mooc2-ans.chaoxing.com/mooc2-ans/visit/archivecourse/student';
const REFERER_INTERACTION: string = 'https://mooc2-ans.chaoxing.com/visit/interaction';
const REFERER_MOOC: string = 'https://mooc2-ans.chaoxing.com/';

const MAX_PAGES_PER_LIST: number = 50;

class CourseCandidate {
  course: CourseItem = new CourseItem();
  middleUrl: string = '';
}

class PagingInfo {
  totalPages: number = 1;
  paramName: string = 'pageNum';
}

export class ChaoxingImporter {
  static async importAll(cookies: Record<string, string>, onProgress: ProgressListener): Promise<ImportResult> {
    const uid = cookies ? cookies['_uid'] : '';
    const d = cookies ? cookies['_d'] : '';
    const vc3 = cookies ? cookies['vc3'] : '';
    if (!uid || !d || !vc3) {
      throw new HomeworkAuthExpired('学习通登录已失效，请重新登录');
    }

    const session = new HomeworkHttp(cookies, 'chaoxing.com');
    const anchorNowMs = Date.now();

    const candidates = await ChaoxingImporter.fetchAllCourses(session);
    const total = candidates.length;
    onProgress(total === 0 ? '未发现学习通课程' : `正在整理 ${total} 门课程...`);

    const courses: CourseItem[] = [];
    for (let i = 0; i < candidates.length; i++) courses.push(candidates[i].course);

    const items: TaskItem[] = [];
    const seen: string[] = [];
    for (let i = 0; i < candidates.length; i++) {
      const candidate = candidates[i];
      onProgress(`正在同步学习通 (${i + 1}/${total}) ${candidate.course.name}`);
      const tasks = await ChaoxingImporter.fetchCourseTasks(session, candidate, anchorNowMs);
      for (let j = 0; j < tasks.length; j++) {
        const key = `${tasks[j].platformId}:${tasks[j].courseId}:${tasks[j].clazzId}:${tasks[j].kind}:${tasks[j].itemId}:${tasks[j].title}`;
        if (seen.indexOf(key) >= 0) continue;
        seen.push(key);
        items.push(tasks[j]);
      }
    }

    return buildResult(PLATFORM_CHAOXING, courses, items);
  }

  private static async fetchAllCourses(session: HomeworkHttp): Promise<CourseCandidate[]> {
    const byKey: Map<string, CourseCandidate> = new Map();
    const order: string[] = [];

    const folderQueue: string[] = ['0'];
    const visited: string[] = ['0'];
    while (folderQueue.length > 0) {
      const folderId = folderQueue.shift() as string;
      const body: Map<string, string> = new Map();
      body.set('courseType', '1');
      body.set('courseFolderId', folderId);
      body.set('query', '');
      body.set('pageHeader', '-1');
      body.set('single', '0');
      body.set('superstarClass', '0');
      body.set('isFirefly', '0');
      body.set('courseLevelLabelId', '0');
      body.set('fid', '');
      body.set('from', '');
      const ajaxHeaders: Record<string, string> = {};
      ajaxHeaders['X-Requested-With'] = 'XMLHttpRequest';
      const response = await session.postForm(ACTIVE_COURSE_LIST_URL, body, REFERER_INTERACTION,
        ajaxHeaders);
      ChaoxingImporter.assertAuthorized(response);

      const doc = parseHtml(response.body);
      const cards = doc.select('div.course');
      for (let i = 0; i < cards.length; i++) {
        const candidate = ChaoxingImporter.parseCourseCard(cards[i], false);
        if (!candidate) continue;
        const key = ChaoxingImporter.courseKey(candidate.course);
        if (byKey.has(key)) continue;
        byKey.set(key, candidate);
        order.push(key);
      }

      const folders = doc.select('[id^=folder_], [fileid], [onclick*=getCourseByFolder]');
      for (let i = 0; i < folders.length; i++) {
        let fid = folders[i].attr('fileid').trim();
        if (!fid) {
          const match = `${folders[i].attr('id')} ${folders[i].attr('onclick')}`
            .match(/(?:folder_|getCourseByFolder\(['"]?|courseFolderId=)(\d+)/);
          if (match) fid = match[1];
        }
        if (fid && fid !== '0' && visited.indexOf(fid) < 0) {
          visited.push(fid);
          folderQueue.push(fid);
        }
      }
    }

    const archived = await session.get(ARCHIVED_COURSE_LIST_URL, REFERER_INTERACTION);
    ChaoxingImporter.assertAuthorized(archived);
    const archivedDoc = parseHtml(archived.body);
    const archivedCards = archivedDoc.select('li.course, div.course');
    for (let i = 0; i < archivedCards.length; i++) {
      const candidate = ChaoxingImporter.parseCourseCard(archivedCards[i], true);
      if (!candidate) continue;
      const key = ChaoxingImporter.courseKey(candidate.course);
      if (byKey.has(key)) continue;
      byKey.set(key, candidate);
      order.push(key);
    }

    const result: CourseCandidate[] = [];
    for (let i = 0; i < order.length; i++) {
      const candidate = byKey.get(order[i]);
      if (candidate) result.push(candidate);
    }
    return result;
  }

  private static courseKey(course: CourseItem): string {
    return `${course.platformId}:${course.courseId}:${course.clazzId}`;
  }

  private static parseCourseCard(card: HtmlNode, archived: boolean): CourseCandidate | null {
    const courseId = ChaoxingImporter.inputValue(card.selectFirst('input.courseId, input[name=courseId]'));
    const clazzId = ChaoxingImporter.inputValue(card.selectFirst('input.clazzId, input[name=clazzId]'));
    const cpi = ChaoxingImporter.inputValue(card.selectFirst('input.curPersonId'));
    const link = card.selectFirst('a[href*=stucoursemiddle]');
    let href = link ? link.attr('href').trim() : '';
    if (!href && courseId && clazzId) {
      href = `https://mooc1.chaoxing.com/visit/stucoursemiddle?courseid=${courseId}` +
        `&clazzid=${clazzId}&cpi=${cpi}&ismooc2=1&v=2`;
    }
    if (!courseId || !clazzId || !href) return null;

    const nameNode = card.selectFirst('.course-name');
    let name = nameNode ? nameNode.attr('title').trim() : '';
    if (!name && nameNode) name = nameNode.text();
    if (!name) name = '未命名课程';

    const teacherNode = card.selectFirst('p.color3');
    let teacher = teacherNode ? teacherNode.attr('title').trim() : '';
    if (!teacher && teacherNode) teacher = teacherNode.text();

    const course = new CourseItem();
    course.platformId = PLATFORM_CHAOXING;
    course.courseId = courseId.trim();
    course.clazzId = clazzId.trim();
    course.cpi = cpi.trim();
    course.name = name.trim();
    course.teacher = teacher.trim();
    course.archived = archived;

    const candidate = new CourseCandidate();
    candidate.course = course;
    candidate.middleUrl = href.startsWith('http') ? href : `https://mooc1.chaoxing.com${href}`;
    return candidate;
  }

  private static inputValue(node: HtmlNode | null): string {
    return node ? node.attr('value').trim() : '';
  }

  private static valueById(doc: HtmlNode, id: string): string {
    const node = doc.getElementById(id);
    return node ? node.attr('value').trim() : '';
  }

  private static async fetchCourseTasks(session: HomeworkHttp, candidate: CourseCandidate,
    anchorNowMs: number): Promise<TaskItem[]> {
    const course = candidate.course;
    const stuResponse = await session.get(candidate.middleUrl, REFERER_MOOC);
    ChaoxingImporter.assertAuthorized(stuResponse);
    const stuDoc = parseHtml(stuResponse.body);

    const cpi = ChaoxingImporter.nonEmpty(ChaoxingImporter.valueById(stuDoc, 'cpi'), course.cpi);
    if (cpi) course.cpi = cpi;
    const enc = ChaoxingImporter.valueById(stuDoc, 'enc');
    const enc2 = ChaoxingImporter.valueById(stuDoc, 'enc2');
    const workEnc = ChaoxingImporter.valueById(stuDoc, 'workEnc');
    const examEnc = ChaoxingImporter.valueById(stuDoc, 'examEnc');
    const openc = ChaoxingImporter.valueById(stuDoc, 'openc');
    const userId = ChaoxingImporter.valueById(stuDoc, 'userId');
    let t = ChaoxingImporter.valueById(stuDoc, 't');
    if (!t) t = `${Date.now()}`;

    const items: TaskItem[] = [];
    if (workEnc) {
      const works = await ChaoxingImporter.fetchPagedWorks(session, course, cpi, t, enc, workEnc, anchorNowMs);
      for (let i = 0; i < works.length; i++) items.push(works[i]);
    }
    if (examEnc) {
      const exams = await ChaoxingImporter.fetchPagedExams(session, course, cpi, t, userId, enc2, enc,
        examEnc, openc, anchorNowMs);
      for (let i = 0; i < exams.length; i++) items.push(exams[i]);
    }
    return items;
  }

  private static async fetchPagedWorks(session: HomeworkHttp, course: CourseItem, cpi: string, t: string,
    stuenc: string, workEnc: string, anchorNowMs: number): Promise<TaskItem[]> {
    const baseUrl = `https://mooc1.chaoxing.com/mooc2/work/list?courseId=${course.courseId}` +
      `&classId=${course.clazzId}&cpi=${cpi}&ut=s&t=${t}&stuenc=${stuenc}&enc=${workEnc}&status=0`;
    const first = await session.get(baseUrl, REFERER_MOOC);
    ChaoxingImporter.assertAuthorized(first);
    const firstDoc = parseHtml(first.body);

    const items = ChaoxingImporter.parseWorkListDocument(firstDoc, course, baseUrl, anchorNowMs);
    const paging = ChaoxingImporter.extractPagingInfo(first.body);
    if (paging.totalPages > 1) {
      const listEnc = ChaoxingImporter.nonEmpty(ChaoxingImporter.valueById(firstDoc, 'enc'), workEnc);
      const topicId = ChaoxingImporter.valueById(firstDoc, 'topicId');
      if (paging.totalPages > MAX_PAGES_PER_LIST) throw new Error('学习通任务超过本次同步的分页上限');
      const maxPages = paging.totalPages;
      for (let page = 2; page <= maxPages; page++) {
        const pageUrl = `https://mooc1.chaoxing.com/mooc-ans/mooc2/work/list?courseId=${course.courseId}` +
          `&classId=${course.clazzId}&cpi=${cpi}&enc=${listEnc}&status=0&${paging.paramName}=${page}` +
          (topicId ? `&topicId=${topicId}` : '');
        const next = await session.get(pageUrl, baseUrl);
        ChaoxingImporter.assertAuthorized(next);
        const nextItems = ChaoxingImporter.parseWorkListDocument(parseHtml(next.body), course, pageUrl, anchorNowMs);
        ChaoxingImporter.appendPage(items, nextItems);
      }
    }
    return items;
  }

  private static parseWorkListDocument(doc: HtmlNode, course: CourseItem, listUrl: string, anchorNowMs: number): TaskItem[] {
    const lis = doc.select('.bottomList ul li');
    const result: TaskItem[] = [];
    for (let i = 0; i < lis.length; i++) {
      const li = lis[i];
      const titleNode = li.selectFirst('.right-content p.overHidden2');
      const title = titleNode ? titleNode.text().trim() : '';
      if (!title) continue;

      const statusNode = li.selectFirst('.right-content p.status');
      let statusText = statusNode ? statusNode.text().trim() : '';
      if (!statusText) {
        const aria = li.attr('aria-label');
        const semi = aria.lastIndexOf(';');
        if (semi >= 0 && semi + 1 < aria.length) statusText = aria.substring(semi + 1).trim();
      }

      const timeNode = li.selectFirst('.time');
      const timeText = timeNode ? timeNode.text().trim() : '';
      const href = li.attr('data').trim();
      let detailUrl = '';
      if (href) {
        try {
          const target = new url.URL(href, listUrl).href;
          if (HomeworkHttp.isPlatformUrl(target, 'chaoxing.com')) detailUrl = target;
        } catch {}
      }

      let workId = ChaoxingImporter.extractQueryParam(detailUrl, 'workId');
      const answerId = ChaoxingImporter.extractQueryParam(detailUrl, 'answerId');
      if (!workId) workId = `${ChaoxingImporter.hashCode(title)}`;

      const task = new TaskItem();
      task.platformId = PLATFORM_CHAOXING;
      task.courseId = course.courseId;
      task.clazzId = course.clazzId;
      task.courseName = course.name;
      task.teacher = course.teacher;
      task.courseArchived = course.archived;
      task.kind = KIND_WORK;
      task.itemId = workId;
      task.answerId = answerId;
      task.title = title;
      task.statusText = statusText || '未知';
      task.completed = ChaoxingImporter.isCompletedStatus(task.statusText);
      task.timeText = timeText;
      task.deadlineAtMs = computeDeadlineMs(timeText, anchorNowMs);
      task.detailUrl = detailUrl;
      result.push(task);
    }
    return result;
  }

  private static async fetchPagedExams(session: HomeworkHttp, course: CourseItem, cpi: string, t: string,
    userId: string, enc2: string, stuenc: string, examEnc: string, openc: string,
    anchorNowMs: number): Promise<TaskItem[]> {
    const baseUrl = `https://mooc1.chaoxing.com/exam-ans/mooc2/exam/exam-list?courseid=${course.courseId}` +
      `&clazzid=${course.clazzId}&cpi=${cpi}&ut=s&t=${t}&userId=${userId}&enc2=${enc2}` +
      `&stuenc=${stuenc}&enc=${examEnc}&openc=${openc}&status=0`;
    const first = await session.get(baseUrl, REFERER_MOOC);
    ChaoxingImporter.assertAuthorized(first);
    const firstDoc = parseHtml(first.body);

    const items = ChaoxingImporter.parseExamListDocument(firstDoc, course, cpi, baseUrl, anchorNowMs);
    const paging = ChaoxingImporter.extractPagingInfo(first.body);
    if (paging.totalPages > 1) {
      if (paging.totalPages > MAX_PAGES_PER_LIST) throw new Error('学习通任务超过本次同步的分页上限');
      const maxPages = paging.totalPages;
      for (let page = 2; page <= maxPages; page++) {
        const pageUrl = `https://mooc1.chaoxing.com/exam-ans/mooc2/exam/exam-list?courseid=${course.courseId}` +
          `&clazzid=${course.clazzId}&cpi=${cpi}&enc=${examEnc}&status=0&openc=${openc}` +
          `&${paging.paramName}=${page}`;
        const next = await session.get(pageUrl, baseUrl);
        ChaoxingImporter.assertAuthorized(next);
        const nextItems = ChaoxingImporter.parseExamListDocument(parseHtml(next.body), course, cpi,
          baseUrl, anchorNowMs);
        ChaoxingImporter.appendPage(items, nextItems);
      }
    }
    return items;
  }

  private static parseExamListDocument(doc: HtmlNode, course: CourseItem, cpi: string,
    listUrl: string, anchorNowMs: number): TaskItem[] {
    const lis = doc.select('.bottomList ul li');
    const result: TaskItem[] = [];
    for (let i = 0; i < lis.length; i++) {
      const li = lis[i];
      const titleNode = li.selectFirst('.right-content p.overHidden2');
      const title = titleNode ? titleNode.text().trim() : '';
      if (!title) continue;

      const statusNode = li.selectFirst('.right-content p.status');
      const statusText = statusNode ? statusNode.text().trim() : '';
      const timeNode = li.selectFirst('.time');
      const timeText = timeNode ? timeNode.text().trim() : '';

      let itemId = '';
      let answerId = '';
      let detailUrl = listUrl;

      const clickable = li.selectFirst('[onclick*=viewExamAnswer], [onclick*=goTest], [data]');
      if (clickable) {
        const onclick = clickable.attr('onclick');
        const viewMatch = onclick.match(/viewExamAnswer\(\s*['"](\d+)['"]\s*,\s*['"](\d+)['"]/);
        if (viewMatch) {
          itemId = viewMatch[1];
          answerId = viewMatch[2];
          detailUrl = `https://mooc1.chaoxing.com/exam-ans/exam/test/look?courseId=${course.courseId}` +
            `&classId=${course.clazzId}&examId=${itemId}&examAnswerId=${answerId}&cpi=${cpi}`;
        } else {
          const goMatch = onclick.match(/goTest\([^,]+,\s*['"]?(\d+)['"]?\s*,\s*['"]?(\d+)['"]?/);
          if (goMatch) {
            itemId = goMatch[1];
            answerId = goMatch[2];
          }
          const dataAttr = clickable.attr('data').trim();
          if (dataAttr) {
            try {
              const target = new url.URL(dataAttr, listUrl).href;
              if (HomeworkHttp.isPlatformUrl(target, 'chaoxing.com')) detailUrl = target;
            } catch {}
          }
        }
      }
      if (!itemId) itemId = `${ChaoxingImporter.hashCode(title)}`;

      const task = new TaskItem();
      task.platformId = PLATFORM_CHAOXING;
      task.courseId = course.courseId;
      task.clazzId = course.clazzId;
      task.courseName = course.name;
      task.teacher = course.teacher;
      task.courseArchived = course.archived;
      task.kind = KIND_EXAM;
      task.itemId = itemId;
      task.answerId = answerId;
      task.title = title;
      task.statusText = statusText || '未知';
      task.completed = ChaoxingImporter.isCompletedStatus(task.statusText);
      task.timeText = timeText;
      task.deadlineAtMs = computeDeadlineMs(timeText, anchorNowMs);
      task.detailUrl = detailUrl;
      result.push(task);
    }
    return result;
  }

  private static appendPage(items: TaskItem[], page: TaskItem[]): void {
    const known = new Set(items.map((item: TaskItem): string => taskUniqueKey(item)));
    const newItems = page.filter((item: TaskItem): boolean => {
      const key = taskUniqueKey(item);
      if (known.has(key)) return false;
      known.add(key);
      return true;
    });
    if (newItems.length === 0) throw new Error('学习通返回了重复或空的任务页面');
    newItems.forEach((item: TaskItem): void => { items.push(item); });
  }

  private static extractPagingInfo(html: string): PagingInfo {
    const info = new PagingInfo();
    const blockMatch = html.match(/\$\(\s*["']#page["']\s*\)\s*\.paging\s*\(\s*\{([\s\S]*?)\}\s*\)\s*;?/);
    if (!blockMatch) return info;
    const block = blockMatch[1];
    const totalMatch = block.match(/pageNum\s*:\s*(\d+)/);
    if (totalMatch) {
      const total = Number(totalMatch[1]);
      if (total > 0) info.totalPages = total;
    }
    const paramMatch = block.match(/[?&](pageNum|page|pageNo)=["']?\s*\+/);
    if (paramMatch) info.paramName = paramMatch[1];
    return info;
  }

  private static isCompletedStatus(statusText: string): boolean {
    if (!statusText) return false;
    const keywords: string[] = ['已完成', '待批阅', '已提交', '已批阅', '已互评', '已交'];
    for (let i = 0; i < keywords.length; i++) {
      if (statusText.indexOf(keywords[i]) >= 0) return true;
    }
    return false;
  }

  private static extractQueryParam(rawUrl: string, name: string): string {
    if (!rawUrl) return '';
    const index = rawUrl.indexOf('?');
    if (index < 0) return '';
    const query = rawUrl.substring(index + 1).split('#')[0];
    const pairs = query.split('&');
    for (let i = 0; i < pairs.length; i++) {
      const eq = pairs[i].indexOf('=');
      if (eq < 0) continue;
      if (pairs[i].substring(0, eq) === name) return decodeURIComponent(pairs[i].substring(eq + 1)).trim();
    }
    return '';
  }

  private static nonEmpty(first: string, second: string): string {
    return first ? first : (second ? second : '');
  }

  private static hashCode(text: string): number {
    let hash = 0;
    for (let i = 0; i < text.length; i++) {
      hash = ((hash << 5) - hash + text.charCodeAt(i)) | 0;
    }
    return Math.abs(hash);
  }

  private static assertAuthorized(response: HomeworkResponse): void {
    if (response.code === 401 || response.code === 403) {
      throw new HomeworkAuthExpired('学习通登录已失效，请重新登录');
    }
    if (response.body.indexOf('<title>用户登录</title>') >= 0) {
      throw new HomeworkAuthExpired('学习通登录已过期，请重新登录');
    }
    if (response.code < 200 || response.code >= 400) {
      throw new Error(`学习通网络请求异常 (${response.code})，请稍后重试`);
    }
  }
}
