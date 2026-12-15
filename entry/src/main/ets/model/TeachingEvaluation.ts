import type { EvaluationBatch, EvaluationCourse } from '../net/CampusHomeApi';

export function isEvaluationBatchOpen(batch: EvaluationBatch, now: number = Date.now()): boolean {
  const today = new Date(now + 8 * 3600000).toISOString().slice(0, 10);
  const start = batch.start?.slice(0, 10) || '';
  const end = batch.end?.slice(0, 10) || '';
  const date = /^\d{4}-\d{2}-\d{2}$/;
  return (!date.test(start) || start <= today) && (!date.test(end) || today <= end);
}

/** 提醒场景要求批次有明确截止日期；缺少合法 end 的批次不参与提醒，避免历史批次被误判为开放中。 */
export function hasEvaluationDeadline(batch: EvaluationBatch): boolean {
  const end = (batch.end || '').slice(0, 10);
  return /^\d{4}-\d{2}-\d{2}$/.test(end);
}

export function pendingEvaluationCount(courses: EvaluationCourse[]): number {
  return courses.filter((course: EvaluationCourse) => course.submitted !== true).length;
}
