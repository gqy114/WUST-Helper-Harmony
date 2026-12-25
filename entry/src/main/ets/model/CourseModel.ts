/**
 * 课程数据模型
 *
 * 对应原 Android CourseBean.java
 * dayOfWeek: 1=周一 ... 7=周日
 * startPeriod/endPeriod: 第几节 (1-12)
 * weekRanges: 周次范围字符串, 如 "1-16" 或 "1,3,5,7-16"
 */
export interface CourseData {
  courseName: string;
  teacher: string;
  location: string;
  dayOfWeek: number;
  startPeriod: number;
  endPeriod: number;
  weekRanges: string;
  color?: string;
  /** 仅由独立物理实验页面写入，普通课表刷新时用于保留这些一次性课程。 */
  isPhysicalExperiment?: boolean;
  physicalDate?: string;
  /** 教学班号（对应 Android CourseBean.classNo）。 */
  classNo?: string;
  /** 用户手动添加或编辑的课程；教务处刷新时会保留（对应 Android isDefault=IS_MYSELF）。 */
  isCustom?: boolean;
  /** 来源课程键：编辑教务课程时记录原课身份，刷新时用自定义版本替换原课，避免原课与副本并存。 */
  originKey?: string;
}

/**
 * 课表网络接口返回格式
 * 对应 Android CourseData
 */
export interface CourseListResponse {
  /** 课程列表 */
  list: CourseData[];
  /** 当前学期 */
  semester: string;
  /** 当前周 */
  currentWeek: number;
  /** 总周数 */
  totalWeeks: number;
}

/**
 * 判断某周是否在当前课程的周次范围内
 * 解析 "1-16" / "1,3,5,7-16" 格式
 */
export function isCourseInWeek(course: CourseData, week: number): boolean {
  if (!course.weekRanges || course.weekRanges.length === 0) {
    return true;
  }

  let rangesStr = course.weekRanges;
  rangesStr = rangesStr.split(' ').join('');
  rangesStr = rangesStr.split('周').join('');
  rangesStr = rangesStr.split('第').join('');

  const ranges = rangesStr.split(',');
  for (let i = 0; i < ranges.length; i++) {
    const range = ranges[i];
    if (range.length === 0) {
      continue;
    }

    const dashIndex = range.indexOf('-');
    if (dashIndex > 0) {
      const startStr = range.substring(0, dashIndex);
      const endStr = range.substring(dashIndex + 1);
      const start = parseInt(startStr);
      const end = parseInt(endStr);
      if (!isNaN(start) && !isNaN(end)) {
        if (week >= start && week <= end) {
          if (range.indexOf('单') >= 0 && week % 2 === 0) {
            continue;
          }
          if (range.indexOf('双') >= 0 && week % 2 === 1) {
            continue;
          }
          return true;
        }
      }
    } else {
      const w = parseInt(range);
      if (!isNaN(w) && w === week) {
        return true;
      }
    }
  }
  return false;
}

export interface CourseWeekSpan {
  startWeek: number;
  endWeek: number;
}

/**
 * 把 "1-16" / "1,3,5,7-16" / "1-16单" 这类周次字符串展开成连续区间，
 * 供空教室占用上报等只需要起止周的接口使用。
 * 空串或非法内容返回空数组，不臆造 1-25 周。
 */
export function courseWeekSpans(weekRanges: string): CourseWeekSpan[] {
  let text = (weekRanges || '').split(' ').join('');
  text = text.split('周').join('').split('第').join('');
  if (text.length === 0) return [];
  const weeks: number[] = [];
  const parts: string[] = text.split(',');
  for (let i = 0; i < parts.length; i++) {
    const part = parts[i];
    if (part.length === 0) continue;
    const dash = part.indexOf('-');
    if (dash > 0) {
      const start = parseInt(part.substring(0, dash));
      const end = parseInt(part.substring(dash + 1));
      if (isNaN(start) || isNaN(end) || start > end) continue;
      for (let week = Math.max(1, start); week <= Math.min(TOTAL_WEEKS, end); week++) {
        if (part.indexOf('单') >= 0 && week % 2 === 0) continue;
        if (part.indexOf('双') >= 0 && week % 2 === 1) continue;
        if (weeks.indexOf(week) < 0) weeks.push(week);
      }
    } else {
      const week = parseInt(part);
      if (!isNaN(week) && week >= 1 && week <= TOTAL_WEEKS && weeks.indexOf(week) < 0) weeks.push(week);
    }
  }
  weeks.sort((left: number, right: number) => left - right);
  const spans: CourseWeekSpan[] = [];
  for (let i = 0; i < weeks.length; i++) {
    if (i > 0 && weeks[i] === weeks[i - 1] + 1) {
      spans[spans.length - 1].endWeek = weeks[i];
    } else {
      spans.push({ startWeek: weeks[i], endWeek: weeks[i] });
    }
  }
  return spans;
}

/** 把周次范围展开为周次列表（用于手动编辑课程的周次多选）。 */
export function courseWeekNumbers(weekRanges: string): number[] {
  const spans: CourseWeekSpan[] = courseWeekSpans(weekRanges);
  const weeks: number[] = [];
  for (let i = 0; i < spans.length; i++) {
    for (let week = spans[i].startWeek; week <= spans[i].endWeek; week++) {
      if (weeks.indexOf(week) < 0) weeks.push(week);
    }
  }
  weeks.sort((left: number, right: number) => left - right);
  return weeks;
}

/** 把周次列表压缩为 "1-4,6-8" 形式；非法/重复周次会被忽略。 */
export function weekRangesFromNumbers(weeks: number[]): string {
  const sortedWeeks: number[] = [];
  for (let i = 0; i < weeks.length; i++) {
    const week: number = Math.floor(weeks[i]);
    if (week >= 1 && week <= TOTAL_WEEKS && sortedWeeks.indexOf(week) < 0) sortedWeeks.push(week);
  }
  sortedWeeks.sort((left: number, right: number) => left - right);
  const ranges: string[] = [];
  let rangeStart: number = 0;
  let rangeEnd: number = 0;
  let open: boolean = false;
  for (let k = 0; k < sortedWeeks.length; k++) {
    const currentWeek: number = sortedWeeks[k];
    if (open && currentWeek === rangeEnd + 1) {
      rangeEnd = currentWeek;
      continue;
    }
    if (open) {
      ranges.push(rangeStart === rangeEnd ? `${rangeStart}` : `${rangeStart}-${rangeEnd}`);
    }
    rangeStart = currentWeek;
    rangeEnd = currentWeek;
    open = true;
  }
  if (open) {
    ranges.push(rangeStart === rangeEnd ? `${rangeStart}` : `${rangeStart}-${rangeEnd}`);
  }
  return ranges.join(',');
}

export interface CourseArchive {
  id: string;
  name: string;
  semester: string;
  // 该档案所属学期的开学日期；切换档案时用它更新表头周次日期。
  termStartDate?: string;
  courses: CourseData[];
  isMine: boolean;
  relation?: string;
  ownerStudentId?: string;
}

export function getDefaultArchive(): CourseArchive {
  return {
    id: 'mine',
    name: '我的课表',
    semester: '2026-2027-1',
    courses: [
      { courseName: '高等数学', teacher: '张老师', location: '教1-203', dayOfWeek: 1, startPeriod: 1, endPeriod: 2, weekRanges: '1-16', color: '#FD999A' },
      { courseName: '大学物理', teacher: '李老师', location: '教2-405', dayOfWeek: 2, startPeriod: 3, endPeriod: 4, weekRanges: '1-16', color: '#66CC99' },
      { courseName: '程序设计', teacher: '王老师', location: '计科-301', dayOfWeek: 3, startPeriod: 5, endPeriod: 6, weekRanges: '1-16', color: '#66BDB0' },
      { courseName: '数据结构', teacher: '赵老师', location: '计科-205', dayOfWeek: 1, startPeriod: 3, endPeriod: 4, weekRanges: '1,3,5,7,9,11,13,15', color: '#2196F3' },
      { courseName: '线性代数', teacher: '孙老师', location: '教3-102', dayOfWeek: 2, startPeriod: 5, endPeriod: 6, weekRanges: '2,4,6,8,10,12,14,16', color: '#BF83DA' },
      { courseName: '大学英语', teacher: '周老师', location: '外语楼-201', dayOfWeek: 4, startPeriod: 1, endPeriod: 2, weekRanges: '1-16', color: '#68C4CF' },
      { courseName: '体育', teacher: '吴老师', location: '体育馆', dayOfWeek: 5, startPeriod: 3, endPeriod: 4, weekRanges: '1-16', color: '#FF5722' },
      { courseName: '形势与政策', teacher: '郑老师', location: '教4-101', dayOfWeek: 3, startPeriod: 9, endPeriod: 11, weekRanges: '5,6,7,8', color: '#00D4BB' }
    ],
    isMine: true
  };
}

/** 课程色块颜色池 —— 对应 Android colorClass1~colorClass8 */
export const COURSE_COLORS: string[] = [
  '#fd999a', '#66cc99', '#66bdb0', '#2196f3',
  '#bf83da', '#68c4cf', '#ff5722', '#00d4bb',
  '#968cdc', '#4cb050',
];

export function getCourseColor(index: number): string {
  return COURSE_COLORS[index % COURSE_COLORS.length];
}

/** 教学周常量 */
export const TOTAL_WEEKS = 25;
export const PERIOD_HEIGHT = 60; // 每节课高度 vp
export const LABEL_WIDTH = 36;   // 节次标签列宽度 vp
export const DAY_LABELS: string[] = ['一', '二', '三', '四', '五', '六', '日'];
export const PERIOD_COUNT = 12;

export const DEFAULT_BG_OPACITY: number = 0;
export const DEFAULT_FONT_SIZE: number = 11;
export const DEFAULT_BG_FULLSCREEN: boolean = false;
export const DEFAULT_ITALIC: boolean = false;

export interface ScheduleSettings {
  bgImage: string;
  bgOpacity: number;
  bgFullscreen: boolean;
  fontSize: number;
  italic: boolean;
}

export const DEFAULT_SETTINGS: ScheduleSettings = {
  bgImage: '',
  bgOpacity: 0,
  bgFullscreen: false,
  fontSize: 11,
  italic: false,
};

export interface CourseTimeSlot {
  start: string;
  end: string;
  startPeriod: number;
  endPeriod: number;
}

/** 黄家湖校区作息时间。 */
export const TIME_SLOTS_HUANGJIAHU: CourseTimeSlot[] = [
  { start: '08:20', end: '10:00', startPeriod: 1, endPeriod: 2 },
  { start: '10:20', end: '12:00', startPeriod: 3, endPeriod: 4 },
  { start: '14:00', end: '15:40', startPeriod: 5, endPeriod: 6 },
  { start: '16:00', end: '17:40', startPeriod: 7, endPeriod: 8 },
  { start: '18:40', end: '20:20', startPeriod: 9, endPeriod: 10 },
  { start: '20:30', end: '22:10', startPeriod: 11, endPeriod: 12 },
];

/** 青山校区作息时间：上午早20分钟，下午和晚上不变。 */
export const TIME_SLOTS_QINGSHAN: CourseTimeSlot[] = [
  { start: '08:00', end: '09:40', startPeriod: 1, endPeriod: 2 },
  { start: '10:10', end: '11:50', startPeriod: 3, endPeriod: 4 },
  { start: '14:00', end: '15:40', startPeriod: 5, endPeriod: 6 },
  { start: '16:00', end: '17:40', startPeriod: 7, endPeriod: 8 },
  { start: '18:40', end: '20:20', startPeriod: 9, endPeriod: 10 },
  { start: '20:30', end: '22:10', startPeriod: 11, endPeriod: 12 },
];

export function getTimeSlotsByCampus(campus: string): CourseTimeSlot[] {
  if (campus === '青山校区') {
    return TIME_SLOTS_QINGSHAN;
  }
  return TIME_SLOTS_HUANGJIAHU;
}

/** 保留默认值，避免旧代码引用报错。 */
export const TIME_SLOTS: CourseTimeSlot[] = TIME_SLOTS_HUANGJIAHU;
