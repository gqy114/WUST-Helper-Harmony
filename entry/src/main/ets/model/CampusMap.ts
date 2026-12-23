export interface MapAsset {
  file: string;
  sha256: string;
}

export interface MapManifest {
  data: MapAsset;
  images: Record<string, MapAsset>;
}

export interface FloorShape {
  rect: number[];
  levels?: string;
  rooms?: string;
  down?: boolean;
  label?: string;
  title?: string;
}

export interface FloorPlan {
  floors: number;
  source?: string;
  guide?: string;
  shapes: FloorShape[];
}

export interface CampusPlace {
  id: string;
  name: string;
  mapName?: string;
  category: string;
  aliases?: string[];
  keywords?: string[];
  point: number[];
  number?: string;
  floorPlan?: FloorPlan;
  lat: number;
  lon: number;
}

export interface CampusMap {
  id: string;
  name: string;
  image: string;
  date?: string;
  credit?: string;
  bounds: number[];
  buildings: CampusPlace[];
  landmarks: CampusPlace[];
}

export interface CampusRoom {
  code: string;
  level: number;
}

export interface CampusClassroomMatch {
  campus: CampusMap;
  place: CampusPlace;
  room?: CampusRoom;
}

export function projectCampusLocation(bounds: number[], latitude: number, longitude: number): number[] {
  const north = bounds[0];
  const west = bounds[1];
  const south = bounds[2];
  const east = bounds[3];
  if (!(north > south && east > west && latitude <= north && latitude >= south &&
    longitude >= west && longitude <= east && north < 90 && south > -90)) return [];
  return [(longitude - west) / (east - west),
    (mercatorY(north) - mercatorY(latitude)) / (mercatorY(north) - mercatorY(south))];
}

function mercatorY(latitude: number): number {
  return Math.log(Math.tan(Math.PI / 4 + latitude * Math.PI / 360));
}

export function assetPath(hash: string, kind: string): string {
  if (typeof hash !== 'string' || !/^[0-9a-f]{64}$/.test(hash)) throw new Error('地图资源校验失败');
  return kind === 'data' ? `data/${hash}.json` : `images/${hash}.webp`;
}

export function parseCampusMap(raw: string): CampusMap[] {
  const campuses = JSON.parse(raw) as CampusMap[];
  if (!Array.isArray(campuses) || campuses.length === 0) throw new Error('暂无已发布的校园地图');
  const campusIds = new Set<string>();
  for (const campus of campuses) {
    if (!campus || !/^[a-z0-9_-]{1,64}$/.test(campus.id) || !campus.name || campusIds.has(campus.id) ||
      !Array.isArray(campus.buildings) || !Array.isArray(campus.landmarks) ||
      !Array.isArray(campus.bounds) || campus.bounds.length !== 4 || !campus.bounds.every(Number.isFinite)) {
      throw new Error('校区数据无效');
    }
    campusIds.add(campus.id);
    assetPath(campus.image, 'image');
    const identifiers = new Set<string>();
    for (const place of campus.buildings.concat(campus.landmarks)) {
      if (!place || !place.id || !place.name || identifiers.has(place.id) || !Array.isArray(place.point) ||
        place.point.length !== 2 || !place.point.every((value: number) => Number.isFinite(value) && value >= 0 && value <= 1)) {
        throw new Error('地图地点数据无效');
      }
      identifiers.add(place.id);
      const plan = place.floorPlan;
      if (plan && (!Number.isInteger(plan.floors) || plan.floors < 1 || plan.floors > 30 ||
        !Array.isArray(plan.shapes) || plan.shapes.length > 2000 || plan.shapes.some((shape: FloorShape) =>
          !shape || !Array.isArray(shape.rect) || shape.rect.length !== 4 || !shape.rect.every(Number.isFinite) ||
          shape.rect[2] <= 0 || shape.rect[3] <= 0))) {
        throw new Error('楼层平面图数据无效');
      }
    }
  }
  return campuses;
}

export function roomCodes(shape: FloorShape, level: number): string[] {
  if (!shape.rooms || (shape.levels && !shape.levels.includes(String(level)))) return [];
  return shape.rooms.replace(/#/g, String(level)).split(/\s+/).filter((code: string) => code.length > 0);
}

export function findCampusRoom(place: CampusPlace, query: string): CampusRoom | undefined {
  const plan = place.floorPlan;
  const key = query.trim().toLowerCase();
  if (!plan || !/^[0-9a-z-]{2,12}$/.test(key)) return undefined;
  for (let level = 1; level <= plan.floors; level++) {
    for (const shape of plan.shapes) {
      const code = roomCodes(shape, level).find((value: string) => value.toLowerCase() === key);
      if (code) return { code, level };
    }
  }
  return undefined;
}

export function matchesCampusPlace(place: CampusPlace, query: string): boolean {
  const key = query.trim().toLowerCase();
  if (!key) return true;
  return [place.name, place.mapName || '', place.number || ''].concat(place.aliases || [], place.keywords || [])
    .some((value: string) => value.toLowerCase().includes(key)) || findCampusRoom(place, key) !== undefined;
}

export function courseClassroomQuery(location: string): string {
  const query = (location ?? '').trim();
  if (!/[\u4e00-\u9fff0-9０-９]/.test(query) ||
    /^(无|暂无|无教室|未安排|无地点)$|线上|网课|在线|网络授课|待定|腾讯会议|慕课/.test(query)) return '';
  return query;
}

function classroomKey(value: string): string {
  return value.normalize('NFKC').toUpperCase().replace(/[\s·.\-—_()【】\[\]，,：:/@]+/g, '')
    .replace(/十[一二三四五六七八九]?/g, (match: string) =>
      String(10 + Math.max(0, '零一二三四五六七八九'.indexOf(match[1] || '零'))))
    .replace(/[零一二三四五六七八九]/g, (digit: string) => String('零一二三四五六七八九'.indexOf(digit)));
}

export function findCourseClassrooms(campuses: CampusMap[], location: string): CampusClassroomMatch[] {
  const key = classroomKey(courseClassroomQuery(location));
  if (!key) return [];
  const named = campuses.filter((campus: CampusMap) => key.includes(classroomKey(campus.name)));
  const rooms: CampusClassroomMatch[] = [];
  const buildings: CampusClassroomMatch[] = [];
  for (const campus of named.length > 0 ? named : campuses) {
    const query = key.replace(classroomKey(campus.name), '').replace(/校区/g, '')
      .replace(/^教室(?=\d)/, '').replace(/(\d)(?:教室|实验室|报告厅|会议室|机房|室)$/, '$1');
    if (!query) continue;
    for (const place of campus.buildings.concat(campus.landmarks)) {
      const number = place.number || '';
      const names = [place.name, place.mapName || ''].concat(place.aliases || []);
      if (number && place.category === 'teaching') {
        names.push(`教${number}楼`, `第${number}教学楼`, `${number}号教学楼`, `教${number}`);
      }
      const label = names.map(classroomKey).filter((name: string) => name && query.startsWith(name))
        .sort((a: string, b: string) => b.length - a.length)[0];
      const suffix = label ? query.substring(label.length) : query;
      // 教务地点可能同时给出楼栋、分区和完整门牌，例如“教一楼三区13108”。
      const zone = suffix.match(/^([0-9A-Z])区/);
      let code = suffix.replace(/区/g, '');
      const zonePrefix = zone && number ? number + zone[1] : '';
      if (zonePrefix && suffix.substring(2).startsWith(zonePrefix) && suffix.length === zonePrefix.length + 5) {
        code = suffix.substring(2);
      }
      const exact = findCampusRoom(place, code);
      const codes: CampusRoom[] = [];
      if (exact) codes.push(exact);
      else if (/^(?:[0-9A-Z])?[1-9]\d{2}$/.test(code)) {
        const plan = place.floorPlan;
        if (plan) {
          for (let level = 1; level <= plan.floors; level++) {
            for (const shape of plan.shapes) {
              for (const door of roomCodes(shape, level)) {
                if (door.toUpperCase().endsWith(code) && !codes.some((room: CampusRoom) => room.code === door)) {
                  codes.push({ code: door, level });
                }
              }
            }
          }
        }
      }
      for (const room of codes) rooms.push({ campus, place, room });
      const keywordMatch = !label && names.concat(place.keywords || []).some((name: string) => classroomKey(name).includes(query));
      if (codes.length === 0 && (keywordMatch || (label && (!code || /^[0-9A-Z]{0,3}[1-9]\d{2}$/.test(code))) ||
        (number && code.startsWith(number) && /^[0-9A-Z]?[1-9]\d{2}$/.test(code.substring(number.length))))) {
        buildings.push({ campus, place });
      }
    }
  }
  return rooms.length > 0 ? rooms : buildings;
}
