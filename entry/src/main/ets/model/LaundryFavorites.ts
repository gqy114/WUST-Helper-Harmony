import type { LaundryBuilding, Washer } from '../net/CampusHomeApi';

export interface LaundryFavorite {
  shopId: string;
  shopName: string;
  building: string;
}

export interface LaundryFavorites {
  buildings: LaundryFavorite[];
  legacy: Washer[];
  removedLegacy?: string[];
  fallback?: Washer[];
}

export function laundryBuildingKey(shopId: string, building: string): string {
  return JSON.stringify([shopId, building]);
}

export function migrateLaundryFavorites(current: LaundryFavorites, shopId: string,
  catalog: LaundryBuilding[]): LaundryFavorites {
  const buildings = current.buildings.slice();
  const known = new Set(buildings.map((item: LaundryFavorite) => laundryBuildingKey(item.shopId, item.building)));
  const legacy = current.legacy.filter((item: Washer) => {
    if (item.shopId !== shopId) return true;
    const name = item.machineName.trim();
    const wing = /^([南北])楼?(\d+)/.exec(name);
    const renhe = /^人和([一二三四五六七八九十\d]+)栋(?:\*.+)?$/.exec(name);
    const numbered = /^(?:洪山)?(\d+)(?:栋|号楼)/.exec(name);
    const expected = wing ? wing[1] + '楼' + wing[2] : renhe ? renhe[1] + '栋' :
      numbered ? numbered[1] + '栋' : '';
    const matches = expected ? catalog.filter((building: LaundryBuilding) => building.building === expected) :
      catalog.filter((building: LaundryBuilding) =>
        building.machines.some(machine => machine.name.trim() === name));
    if (matches.length !== 1) return true;
    const match = matches[0];
    const key = laundryBuildingKey(shopId, match.building);
    if (!known.has(key)) {
      known.add(key);
      buildings.push({ shopId, shopName: match.shopName || item.shopName, building: match.building });
    }
    return false;
  });
  return { buildings, legacy, removedLegacy: current.removedLegacy, fallback: current.fallback };
}

/** 楼栋接口不存在/未开放时（HTTP 404/405/501 或明确提示不支持），页面需要回退到旧版按机器关注。 */
export function isLaundryEndpointUnsupported(error: Error | string | undefined): boolean {
  const message = error instanceof Error ? error.message : (error || '');
  return /HTTP\s*(404|405|501)|not\s*found|not\s*supported|暂不支持/i.test(message);
}

/** 移除一条待匹配的旧关注；匹配不到时原样返回，避免误改其他记录。 */
export function removeLegacyFavorite(current: LaundryFavorites, item: Washer): LaundryFavorites {
  const index = current.legacy.findIndex((row: Washer) =>
    row.shopId === item.shopId && row.machineName === item.machineName);
  if (index < 0) return current;
  const legacy = current.legacy.slice();
  legacy.splice(index, 1);
  return { buildings: current.buildings.slice(), legacy,
    removedLegacy: (current.removedLegacy ?? []).concat([laundryBuildingKey(item.shopId, item.machineName)]),
    fallback: current.fallback?.filter((row: Washer) =>
      row.shopId !== item.shopId || row.machineName !== item.machineName) };
}

export function syncLaundryFallback(current: LaundryFavorites, previous: Washer[], items: Washer[]): LaundryFavorites {
  const key = (item: Washer): string => laundryBuildingKey(item.shopId, item.machineName);
  const before = new Set(previous.map(key));
  const after = new Set(items.map(key));
  const pending = new Set(current.legacy.map(key));
  return {
    buildings: current.buildings,
    legacy: current.legacy.filter((row: Washer) => !before.has(key(row)) || after.has(key(row)))
      .concat(items.filter((row: Washer) => !before.has(key(row)) && !pending.has(key(row)))),
    removedLegacy: (current.removedLegacy ?? []).filter((value: string) => !after.has(value)),
    fallback: items,
  };
}
