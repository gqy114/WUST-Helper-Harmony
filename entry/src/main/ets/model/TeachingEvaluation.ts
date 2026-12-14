import type { EvaluationBatch, EvaluationCourse } from '../net/CampusHomeApi';

export function isEvaluationBatchOpen(batch: EvaluationBatch, now: number = Date.now()): boolean {
  const today = new Date(now + 8 * 3600000).toISOString().slice(0, 10);
  const start = batch.start?.slice(0, 10) || '';
  const end = batch.end?.slice(0, 10) || '';
  const date = /^\d{4}-\d{2}-\d{2}$/;
  return (!date.test(start) || start <= today) && (!date.test(end) || today <= end);
}

export function pendingEvaluationCount(courses: EvaluationCourse[]): number {
  return courses.filter((course: EvaluationCourse) => course.submitted !== true).length;
}
