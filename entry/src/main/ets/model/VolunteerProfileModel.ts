/**
 * 志愿系统“个人信息”的数据模型与保存校验。
 * 字段与请求路径对齐 Android 端 VolunteerProfileActivity。
 */

export interface VolunteerOption {
  id?: number | string;
  nationName?: string;
  politicalOutlookName?: string;
  provinceName?: string;
  cityName?: string;
  buildingName?: string;
  serverName?: string;
}

export interface VolunteerProfile {
  studentName?: string | number;
  studentNum?: string | number;
  level?: string | number;
  collegeName?: string;
  className?: string;
  idCardNumber?: string;
  phone?: string | number;
  qqNum?: string | number;
  nativePlace?: string;
  nationId?: number | string;
  nationName?: string;
  politicalOutlook?: number | string;
  politicalOutlookName?: string;
  campus?: number | string;
  dormitoryBuilding?: number | string;
  buildingName?: string;
  dormitoryLayer?: number | string;
  dormitoryHouseNum?: number | string;
  provinceId?: number | string;
  provinceName?: string;
  cityId?: number | string;
  cityName?: string;
  registeredVolunteerNum?: string;
  professionalExpertise?: string;
  hobbiesAndSkills?: string;
  serverIntention?: Array<number | string>;
}

export interface VolunteerProfileOptions {
  politicalOutlook: VolunteerOption[];
  nations: VolunteerOption[];
  provinces: VolunteerOption[];
  serverIntention: VolunteerOption[];
  cities: VolunteerOption[];
  buildings: VolunteerOption[];
}

export interface VolunteerProfileDraft {
  idCardNumber: string;
  phone: string;
  qqNum: string;
  nativePlace: string;
  nationId: number;
  politicalOutlook: number;
  campus: number;
  dormitoryBuilding: number;
  dormitoryLayer: string;
  dormitoryHouseNum: string;
  provinceId: number;
  cityId: number;
  registeredVolunteerNum: string;
  professionalExpertise: string;
  hobbiesAndSkills: string;
  serverIntention: number[];
}

/** 只把改动过的字段发给后端，与安卓端保持一致。 */
export interface VolunteerProfileChanges {
  idCardNumber?: string;
  phone?: string;
  qqNum?: string;
  nativePlace?: string;
  nationId?: number;
  politicalOutlook?: number;
  campus?: number;
  dormitoryBuilding?: number;
  dormitoryLayer?: number;
  dormitoryHouseNum?: number;
  provinceId?: number;
  cityId?: number;
  registeredVolunteerNum?: string;
  professionalExpertise?: string;
  hobbiesAndSkills?: string;
  serverIntention?: number[];
}

export interface VolunteerProfileSavePlan {
  changes: VolunteerProfileChanges;
  error: string;
}

export const CAMPUS_NAMES: string[] = ['', '黄家湖', '青山', '洪山'];

export function valueText(value: string | number | undefined | null): string {
  if (value === undefined || value === null) return '';
  return `${value}`;
}

export function valueNumber(value: string | number | undefined | null): number {
  if (value === undefined || value === null || value === '') return 0;
  const parsed = Number(value);
  return Number.isFinite(parsed) ? parsed : 0;
}

export function campusName(id: number): string {
  return id > 0 && id < CAMPUS_NAMES.length ? CAMPUS_NAMES[id] : '请选择';
}

export function optionName(option: VolunteerOption): string {
  return option.nationName || option.politicalOutlookName || option.provinceName || option.cityName ||
    option.buildingName || option.serverName || `选项 ${valueText(option.id)}`;
}

export function optionIndex(options: VolunteerOption[], id: number): number {
  for (let i = 0; i < options.length; i++) {
    if (valueNumber(options[i].id) === id) return i;
  }
  return -1;
}

export function draftFromProfile(profile: VolunteerProfile): VolunteerProfileDraft {
  const intention: number[] = [];
  const raw = profile.serverIntention || [];
  for (let i = 0; i < raw.length; i++) {
    const id = valueNumber(raw[i]);
    if (id > 0 && intention.indexOf(id) < 0) intention.push(id);
  }
  return {
    idCardNumber: valueText(profile.idCardNumber),
    phone: valueText(profile.phone),
    qqNum: valueText(profile.qqNum),
    nativePlace: valueText(profile.nativePlace),
    nationId: valueNumber(profile.nationId),
    politicalOutlook: valueNumber(profile.politicalOutlook),
    campus: valueNumber(profile.campus),
    dormitoryBuilding: valueNumber(profile.dormitoryBuilding),
    dormitoryLayer: valueText(profile.dormitoryLayer),
    dormitoryHouseNum: valueText(profile.dormitoryHouseNum),
    provinceId: valueNumber(profile.provinceId),
    cityId: valueNumber(profile.cityId),
    registeredVolunteerNum: valueText(profile.registeredVolunteerNum),
    professionalExpertise: valueText(profile.professionalExpertise),
    hobbiesAndSkills: valueText(profile.hobbiesAndSkills),
    serverIntention: intention
  };
}

export function sameNumberList(left: number[], right: number[]): boolean {
  if (left.length !== right.length) return false;
  for (let i = 0; i < left.length; i++) {
    if (left.indexOf(right[i]) < 0 || right.indexOf(left[i]) < 0) return false;
  }
  return true;
}

/**
 * 生成保存请求：
 * - 只校验用户真正改动的字段：门牌号改过才要求 >= 100 的纯数字，楼层改过才要求整数；
 * - 校区/省份变更后必须选择对应宿舍楼/城市；
 * - 只发送变化字段（未修改的空/非数字门牌号不会阻塞保存，也不会被归一化重写）；
 * - 多选服务意向按集合比较。
 */
export function buildProfileSavePlan(profile: VolunteerProfile, draft: VolunteerProfileDraft): VolunteerProfileSavePlan {
  const changes: VolunteerProfileChanges = {};
  const initialRoom: string = valueText(profile.dormitoryHouseNum).trim();
  const roomText: string = draft.dormitoryHouseNum.trim();
  const roomChanged: boolean = roomText !== initialRoom;
  const roomNumber: number = Number(roomText);
  if (roomChanged && (!/^\d+$/.test(roomText) || roomNumber < 100)) {
    return { changes, error: '请填写完整的宿舍门牌号' };
  }
  const initialCampus: number = valueNumber(profile.campus);
  const initialBuilding: number = valueNumber(profile.dormitoryBuilding);
  const campusChanged: boolean = draft.campus !== initialCampus;
  const buildingChanged: boolean = draft.dormitoryBuilding !== initialBuilding;
  if ((campusChanged || buildingChanged) && draft.dormitoryBuilding === 0) {
    return { changes, error: '请选择对应的宿舍楼或城市' };
  }
  const initialProvince: number = valueNumber(profile.provinceId);
  const initialCity: number = valueNumber(profile.cityId);
  const provinceChanged: boolean = draft.provinceId !== initialProvince;
  const cityChanged: boolean = draft.cityId !== initialCity;
  if ((provinceChanged || cityChanged) && draft.cityId === 0) {
    return { changes, error: '请选择对应的宿舍楼或城市' };
  }

  if (draft.idCardNumber.trim() !== valueText(profile.idCardNumber)) changes.idCardNumber = draft.idCardNumber.trim();
  if (draft.phone.trim() !== valueText(profile.phone)) changes.phone = draft.phone.trim();
  if (draft.qqNum.trim() !== valueText(profile.qqNum)) changes.qqNum = draft.qqNum.trim();
  if (draft.nativePlace.trim() !== valueText(profile.nativePlace)) changes.nativePlace = draft.nativePlace.trim();
  if (draft.registeredVolunteerNum.trim() !== valueText(profile.registeredVolunteerNum)) {
    changes.registeredVolunteerNum = draft.registeredVolunteerNum.trim();
  }
  if (draft.professionalExpertise.trim() !== valueText(profile.professionalExpertise)) {
    changes.professionalExpertise = draft.professionalExpertise.trim();
  }
  if (draft.hobbiesAndSkills.trim() !== valueText(profile.hobbiesAndSkills)) {
    changes.hobbiesAndSkills = draft.hobbiesAndSkills.trim();
  }

  if (draft.nationId !== valueNumber(profile.nationId)) changes.nationId = draft.nationId;
  if (draft.politicalOutlook !== valueNumber(profile.politicalOutlook)) changes.politicalOutlook = draft.politicalOutlook;
  if (draft.campus !== initialCampus) changes.campus = draft.campus;
  if (buildingChanged) changes.dormitoryBuilding = draft.dormitoryBuilding;
  if (draft.provinceId !== initialProvince) changes.provinceId = draft.provinceId;
  if (cityChanged) changes.cityId = draft.cityId;

  const initialLayer: string = valueText(profile.dormitoryLayer);
  const layerText: string = draft.dormitoryLayer.trim();
  if (layerText !== initialLayer) {
    if (layerText.length === 0) return { changes, error: '请填写宿舍楼层' };
    if (!/^\d+$/.test(layerText)) return { changes, error: '请输入有效的楼层' };
    changes.dormitoryLayer = Number(layerText);
  }

  const initialIntention: number[] = draftFromProfile(profile).serverIntention;
  if (!sameNumberList(initialIntention, draft.serverIntention)) {
    changes.serverIntention = draft.serverIntention.slice();
  }

  // 门牌号只在修改后提交：后端存量是空值/非纯数字的账号也能只改手机号等字段。
  if (roomChanged) changes.dormitoryHouseNum = roomNumber;
  return { changes, error: '' };
}
