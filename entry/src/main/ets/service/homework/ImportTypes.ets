/**
 * ImportTypes.ets — 平台导入器公共类型
 *
 * 迁移来源：AndroidWustHelper request/HomeworkAssignmentSupport.java
 */
import {
  CourseItem, TaskItem, PlatformSyncState, isExamTask, buildPlatformState
} from '../../model/HomeworkModels';

/** 登录态失效：需要用户重新登录对应平台。 */
export class HomeworkAuthExpired extends Error {
  constructor(message: string) {
    super(message);
    this.name = 'HomeworkAuthExpired';
  }
}

export class ImportResult {
  state: PlatformSyncState = new PlatformSyncState();
  courses: CourseItem[] = [];
  items: TaskItem[] = [];
}

export type ProgressListener = (text: string) => void;

export const MOBILE_USER_AGENT: string =
  'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Mobile Safari/537.36';

export function buildResult(platformId: string, courses: CourseItem[], items: TaskItem[]): ImportResult {
  const result = new ImportResult();
  result.courses = courses;
  result.items = items;
  result.state = buildPlatformState(platformId, courses, items);
  return result;
}

export function countExams(items: TaskItem[]): number {
  let count = 0;
  for (let i = 0; i < items.length; i++) {
    if (isExamTask(items[i])) count++;
  }
  return count;
}
