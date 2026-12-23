export interface CourseGradeQuery {
  courseName: string;
  teacherName: string;
  term: string;
}

export interface CourseGradeStat {
  courseName: string;
  teacherName: string;
  available: boolean;
  sampleSize: number;
  mean: number;
  median: number;
  maxScore: number;
  passRate: number;
  fullGpaRate: number;
}

export interface CourseGradeGroup {
  courseName: string;
  teachers: CourseGradeStat[];
}

export const GRADE_SORT_MEAN = 0;
export const GRADE_SORT_PASS_RATE = 1;
export const GRADE_SORT_MEDIAN = 2;

export function courseGradeQueryString(query: CourseGradeQuery): string {
  const courseName = query.courseName.trim();
  const teacherName = query.teacherName.trim();
  const term = query.term.trim();
  if (!courseName && !teacherName) throw new Error('请至少填写课程名称或教师姓名');
  if (Array.from(courseName).length > 255 || Array.from(teacherName).length > 255 || term.length > 32) {
    throw new Error('筛选条件过长，请缩短后重试');
  }
  const params: string[] = [];
  if (courseName) params.push('courseName=' + encodeURIComponent(courseName));
  if (teacherName) params.push('teacherName=' + encodeURIComponent(teacherName));
  if (term) params.push('term=' + encodeURIComponent(term));
  return params.join('&');
}

export function courseGradeTerms(date: Date): string[] {
  const terms: string[] = ['全部学期'];
  let year = date.getMonth() >= 8 ? date.getFullYear() : date.getFullYear() - 1;
  let term = date.getMonth() >= 1 && date.getMonth() < 8 ? 2 : 1;
  for (let i = 0; i < 12; i++) {
    terms.push(`${year}-${year + 1}-${term}`);
    if (term === 1) {
      year--;
      term = 2;
    } else {
      term = 1;
    }
  }
  return terms;
}

export function groupCourseGradeStats(items: CourseGradeStat[], sort: number): CourseGradeGroup[] {
  const groups = new Map<string, CourseGradeGroup>();
  for (const item of items) {
    const group = groups.get(item.courseName);
    if (group) group.teachers.push(item);
    else groups.set(item.courseName, { courseName: item.courseName, teachers: [item] });
  }
  const result = Array.from(groups.values());
  for (const group of result) {
    group.teachers.sort((a: CourseGradeStat, b: CourseGradeStat) => {
      if (a.available !== b.available) return a.available ? -1 : 1;
      if (!a.available) return a.teacherName.localeCompare(b.teacherName);
      let primary = b.mean - a.mean;
      if (sort === GRADE_SORT_PASS_RATE) primary = b.passRate - a.passRate;
      if (sort === GRADE_SORT_MEDIAN) primary = b.median - a.median;
      return primary || b.mean - a.mean || b.passRate - a.passRate || a.teacherName.localeCompare(b.teacherName);
    });
  }
  return result;
}
