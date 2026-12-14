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
