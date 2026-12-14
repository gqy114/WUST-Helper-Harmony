import type { LaundryBuilding, Washer } from '../net/CampusHomeApi';

export interface LaundryFavorite {
  shopId: string;
  shopName: string;
  building: string;
}

export interface LaundryFavorites {
  buildings: LaundryFavorite[];
  legacy: Washer[];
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
  return { buildings, legacy };
}
