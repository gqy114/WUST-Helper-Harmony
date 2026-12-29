import { RouterUtil } from '../../utils/RouterUtil';
import { abilityAccessCtrl, common } from '@kit.AbilityKit';
import { geoLocationManager } from '@kit.LocationKit';
import {
  CampusClassroomMatch, CampusMap, CampusPlace, CampusRoom, FloorShape, courseClassroomQuery,
  findCampusRoom, findCourseClassrooms, matchesCampusPlace, projectCampusLocation, roomCodes
} from '../../model/CampusMap';
import { CampusMapStore } from '../../service/CampusMapStore';
import { AppStorage } from '../../store/AppStorage';

interface Category {
  id: string;
  label: string;
}

interface CampusMapParams {
  classroom?: string;
}

interface RecentPlace {
  campusId: string;
  campusName: string;
  placeId: string;
  name: string;
}

interface MapSection {
  id: string;
  title: string;
  items: CampusPlace[];
}

interface MapMarker {
  key: string;
  place: CampusPlace;
  kind: string;
  text: string;
  x: number;
  y: number;
  width: number;
  height: number;
  dotX: number;
  dotColor: string;
  highlight: boolean;
}

const CATEGORIES: Category[] = [
  { id: '', label: '全部' }, { id: 'teaching', label: '教学楼' }, { id: 'dorm', label: '宿舍' },
  { id: 'dining', label: '食堂餐饮' }, { id: 'sports', label: '场馆景观' }, { id: 'library', label: '图书馆' },
  { id: 'gate', label: '校门' }, { id: 'service', label: '校园服务' },
];
const RECENT_KEY: string = 'campusMapRecent';
const RECENT_LIMIT: number = 8;
const ACCENT: string = '#12A46B';
const CHIP_ACTIVE: string = '#22B573';
const SEARCH_PLACEHOLDER: string = '搜楼栋、宿舍、食堂、教室号';

@Component
struct MapChip {
  @Prop label: string = '';
  @Prop selected: boolean = false;
  onTap: () => void = () => {};

  build() {
    Text(this.label)
      .fontSize(14).fontWeight(this.selected ? FontWeight.Bold : FontWeight.Medium)
      .fontColor(this.selected ? Color.White : '#222222')
      .height(32).padding({ left: 14, right: 14 }).borderRadius(16)
      .backgroundColor(this.selected ? CHIP_ACTIVE : Color.White)
      .border({ width: 1, color: this.selected ? CHIP_ACTIVE : '#E3E8E5' })
      .textAlign(TextAlign.Center)
      .onClick(() => this.onTap())
  }
}

@Entry
@Component
struct CampusMapPage {
  @State private campuses: CampusMap[] = [];
  @State private campusId: string = '';
  @State private imageUri: string = '';
  @State private imageRatio: number = 1;
  @State private refreshing: boolean = false;
  @State private imageBusy: boolean = false;
  @State private notice: string = '';
  @State private imageError: boolean = false;
  @State private query: string = '';
  @State private category: string = '';
  @State private labels: boolean = true;
  @State private selected: CampusPlace | undefined = undefined;
  @State private level: number = 0;
  @State private room: string = '';
  @State private viewportWidth: number = 1;
  @State private viewportHeight: number = 1;
  @State private zoom: number = 1;
  @State private panX: number = 0;
  @State private panY: number = 0;
  @State private locating: boolean = false;
  @State private locationPoint: number[] = [];
  @State private sheetOpen: boolean = false;
  @State private campusMenuVisible: boolean = false;
  @State private recent: RecentPlace[] = [];
  @State private classroomSearch: boolean = false;
  @State private classroomMatches: CampusClassroomMatch[] = [];
  private pendingClassroom: string = '';
  private pendingCenter: boolean = false;
  private recentKey: string = '';
  private recentEpoch: number = -1;
  private startZoom: number = 1;
  private startX: number = 0;
  private startY: number = 0;
  /** 当前拖动过程中的手指数，用于在双指缩放和单指拖动之间切换时重新锚定。 */
  private panFingers: number = 0;
  private imageSequence: number = 0;
  private store: CampusMapStore | undefined = undefined;

  aboutToAppear(): void {
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
    this.store = new CampusMapStore(context.filesDir);
    const params = this.getUIContext().getRouter().getParams() as CampusMapParams | undefined;
    this.pendingClassroom = courseClassroomQuery(params?.classroom ?? '');
    if (this.pendingClassroom) {
      // 自动选中地点前先加载当前账号的最近记录。
      this.loadRecent().then(() => this.loadMap());
    } else {
      this.loadMap();
      this.loadRecent();
    }
  }

  onPageShow(): void {
    // 页面可能在后台期间完成切号，重新显示时必须换成新账号的最近记录。
    this.loadRecent();
  }

  private loadMap(): void {
    if (!this.store) return;
    this.install(this.store.cached());
    this.refresh();
  }

  /** 最近查看按账号隔离，避免切换账号后看到上一位用户的记录。 */
  onBackPress(): boolean {
    if (this.campusMenuVisible) this.campusMenuVisible = false;
    else if (this.sheetOpen) this.closeSheet();
    else if (this.level > 0) this.level = 0;
    else return false;
    return true;
  }

  private async recentStorageKey(): Promise<string> {
    try {
      const sid = await AppStorage.getInstance().getStudentId();
      return RECENT_KEY + ':' + (sid || 'guest');
    } catch {
      return RECENT_KEY + ':guest';
    }
  }

  private async loadRecent(): Promise<void> {
    try {
      const storage = AppStorage.getInstance();
      const epoch = storage.getSessionEpoch();
      // Clear the previous account immediately. This prevents a visible
      // window where the old account's recent places remain while the new
      // account key is being read.
      this.recent = [];
      this.recentKey = '';
      this.recentEpoch = epoch;
      const key = await this.recentStorageKey();
      if (!storage.isSessionCurrent(epoch)) return;
      const raw = await storage.getSettingString(key, '[]');
      if (!storage.isSessionCurrent(epoch)) return;
      this.recentKey = key;
      this.recentEpoch = epoch;
      const items = JSON.parse(raw) as RecentPlace[];
      if (Array.isArray(items)) {
        this.recent = items.filter((item: RecentPlace) =>
          !!item && !!item.campusId && !!item.placeId && !!item.name).slice(0, RECENT_LIMIT);
      }
    } catch {
      this.recent = [];
    }
  }

  private saveRecent(next: RecentPlace[]): void {
    const storage = AppStorage.getInstance();
    const key = this.recentKey;
    if (!key || !storage.isSessionCurrent(this.recentEpoch)) return;
    this.recent = next;
    storage.setSettingString(key, JSON.stringify(next)).catch(() => {});
  }

  private currentCampus(): CampusMap | undefined {
    return this.campuses.find((campus: CampusMap) => campus.id === this.campusId);
  }

  private allPlaces(): CampusPlace[] {
    const campus = this.currentCampus();
    return campus ? campus.buildings.concat(campus.landmarks) : [];
  }

  private install(campuses: CampusMap[]): void {
    if (!campuses.length) return;
    const old = this.currentCampus();
    this.campuses = campuses;
    const current = this.currentCampus() || campuses[0];
    if (this.pendingClassroom) {
      const query = this.pendingClassroom;
      this.pendingClassroom = '';
      const matches = findCourseClassrooms(campuses, query);
      if (matches.length === 1) {
        this.openClassroom(matches[0]);
        return;
      }
      this.openCampus(current.id);
      this.query = query;
      this.classroomSearch = true;
      this.classroomMatches = matches;
      this.sheetOpen = true;
      return;
    }
    if (this.campusId !== current.id) {
      this.openCampus(current.id);
      return;
    }
    if (this.classroomSearch) this.updateDirectoryQuery(this.query);
    if (this.selected) {
      const selectedId = this.selected.id;
      this.selected = current.buildings.concat(current.landmarks).find((item: CampusPlace) => item.id === selectedId);
      if (!this.selected?.floorPlan || this.level > this.selected.floorPlan.floors) this.level = 0;
    }
    if (old?.image !== current.image || this.imageError) this.loadCampusImage();
  }

  private async refresh(): Promise<void> {
    if (this.refreshing || !this.store) return;
    this.refreshing = true;
    this.notice = '';
    try {
      this.install(await this.store.refresh());
    } catch {
      this.notice = this.campuses.length ? '暂时无法更新，已显示缓存地图' : '地图暂时无法加载，请重试';
    } finally {
      this.refreshing = false;
    }
  }

  private async openCampus(id: string): Promise<void> {
    // 传入的历史校区 id 可能已失效：回退到第一个可用校区，避免地图空白。
    const resolved = this.campuses.find((campus: CampusMap) => campus.id === id) || this.campuses[0];
    const targetId = resolved ? resolved.id : '';
    if (this.campusId !== targetId) this.locationPoint = [];
    this.campusId = targetId;
    this.selected = undefined;
    this.level = 0;
    this.room = '';
    this.query = '';
    this.sheetOpen = false;
    this.classroomSearch = false;
    this.classroomMatches = [];
    this.pendingCenter = false;
    this.resetMap();
    return this.loadCampusImage();
  }

  private async loadCampusImage(): Promise<void> {
    this.imageUri = '';
    this.imageError = false;
    const campus = this.currentCampus();
    if (!campus || !this.store) return;
    const sequence = ++this.imageSequence;
    this.imageBusy = true;
    try {
      const result = await this.store.loadImage(campus);
      if (sequence !== this.imageSequence) return;
      this.imageRatio = result.ratio;
      this.imageUri = result.uri;
      this.centerClassroom();
    } catch {
      if (sequence === this.imageSequence) this.imageError = true;
    } finally {
      if (sequence === this.imageSequence) this.imageBusy = false;
    }
  }

  private results(): CampusPlace[] {
    return this.allPlaces().filter((place: CampusPlace) =>
      (!this.category || place.category === this.category) && matchesCampusPlace(place, this.query));
  }

  private categoryName(id: string): string {
    return CATEGORIES.find((value: Category) => value.id === id)?.label || '校园地点';
  }

  private displayName(place: CampusPlace): string {
    return place.mapName || place.name;
  }

  private categoryIcon(category: string): string {
    if (category === 'teaching') return 'ic_map_school';
    if (category === 'library') return 'ic_map_library';
    if (category === 'dining') return 'ic_map_dining';
    if (category === 'dorm') return 'ic_map_dorm';
    if (category === 'sports') return 'ic_map_sports';
    if (category === 'gate') return 'ic_map_gate';
    if (category === 'service') return 'ic_map_service';
    return 'location_on';
  }

  private placeSubtitle(place: CampusPlace): string {
    if (place.aliases && place.aliases.length > 0) return place.aliases.join('、');
    if (place.keywords && place.keywords.length > 0) return place.keywords.join('、');
    return this.categoryName(place.category);
  }

  private selectedName(): string {
    const place = this.selected;
    return place ? this.displayName(place) : '';
  }

  private detailSubtitle(): string {
    const place = this.selected;
    if (!place) return '';
    const parts: string[] = [this.categoryName(place.category)];
    if (place.aliases && place.aliases.length > 0) parts.push(place.aliases.join('、'));
    return parts.join(' · ');
  }

  private attribution(): string {
    const campus = this.currentCampus();
    if (!campus) return '';
    const date = campus.date || '';
    const credit = campus.credit || '';
    if (credit.includes('Esri')) return date.length > 0 ? `Esri ${date} / OSM` : 'Esri / OSM';
    return [date, credit].filter((part: string) => !!part).join(' · ');
  }

  private sections(): MapSection[] {
    const campus = this.currentCampus();
    if (!campus) return [];
    const all: CampusPlace[] = campus.buildings.concat(campus.landmarks);
    const keyword = this.query.trim();
    if (keyword.length > 0) {
      const items = all.filter((place: CampusPlace) =>
        (!this.category || place.category === this.category) && matchesCampusPlace(place, keyword));
      return items.length > 0 ? [{ id: 'search', title: '搜索结果', items: items }] : [];
    }
    const defs: Category[] = this.category
      ? CATEGORIES.filter((item: Category) => item.id === this.category)
      : CATEGORIES.filter((item: Category) => item.id !== '');
    const result: MapSection[] = [];
    for (let i = 0; i < defs.length; i++) {
      const def = defs[i];
      const items = all.filter((place: CampusPlace) => place.category === def.id);
      if (items.length > 0) {
        result.push({ id: def.id, title: def.id === 'teaching' ? '重点教学楼' : def.label, items: items });
      }
    }
    return result;
  }

  private pickCategory(id: string): void {
    this.category = id;
    this.selected = undefined;
    this.level = 0;
    this.room = '';
  }

  private openSheet(focusSearch: boolean): void {
    this.sheetOpen = true;
    this.campusMenuVisible = false;
    if (focusSearch) {
      setTimeout(() => {
        try {
          this.getUIContext().getFocusController().requestFocus('campusMapSearch');
        } catch {
          // 输入框尚未挂载时忽略，用户可手动点击输入框。
        }
      }, 120);
    }
  }

  private closeSheet(): void {
    this.sheetOpen = false;
    this.query = '';
    this.classroomSearch = false;
    this.classroomMatches = [];
    try {
      this.getUIContext().getFocusController().clearFocus();
    } catch {
      // 没有焦点时忽略。
    }
  }

  private chooseCampus(id: string): void {
    this.campusMenuVisible = false;
    if (id !== this.campusId) this.openCampus(id);
  }

  private selectFromList(place: CampusPlace): void {
    this.sheetOpen = false;
    this.selectPlace(place);
  }

  private updateDirectoryQuery(query: string): void {
    this.query = query;
    if (!query.trim()) {
      this.classroomSearch = false;
      this.classroomMatches = [];
    }
    if (this.classroomSearch) this.classroomMatches = findCourseClassrooms(this.campuses, query);
  }

  private openClassroom(match: CampusClassroomMatch): void {
    if (this.campusId !== match.campus.id) this.openCampus(match.campus.id);
    this.category = '';
    this.query = '';
    this.selectPlace(match.place, match.room);
    this.pendingCenter = true;
    this.centerClassroom();
  }

  private centerClassroom(): void {
    if (!this.pendingCenter || !this.selected || !this.imageUri ||
      this.viewportWidth <= 1 || this.viewportHeight <= 1) return;
    this.pendingCenter = false;
    this.moveMap((0.5 - this.selected.point[0]) * this.mapWidth(), (0.5 - this.selected.point[1]) * this.mapHeight());
  }

  private selectPlace(place: CampusPlace, classroom?: CampusRoom): void {
    this.pendingCenter = false;
    this.selected = place;
    const room = classroom || findCampusRoom(place, this.query);
    this.room = room?.code || '';
    this.level = room?.level || 0;
    this.query = '';
    this.sheetOpen = false;
    this.classroomSearch = false;
    this.classroomMatches = [];
    this.campusMenuVisible = false;
    this.zoom = Math.max(2, this.zoom);
    this.moveMap((0.5 - place.point[0]) * this.mapWidth(), (0.5 - place.point[1]) * this.mapHeight());
    this.rememberRecent(place);
  }

  private rememberRecent(place: CampusPlace): void {
    const campus = this.currentCampus();
    if (!campus) return;
    const item: RecentPlace = {
      campusId: campus.id, campusName: campus.name, placeId: place.id, name: this.displayName(place)
    };
    const next: RecentPlace[] = [item];
    for (let i = 0; i < this.recent.length && next.length < RECENT_LIMIT; i++) {
      const current = this.recent[i];
      if (current.campusId !== item.campusId || current.placeId !== item.placeId) next.push(current);
    }
    this.saveRecent(next);
  }

  private clearRecent(): void {
    this.saveRecent([]);
  }

  private async openRecent(item: RecentPlace): Promise<void> {
    if (!this.campuses.some((campus: CampusMap) => campus.id === item.campusId)) {
      // 历史记录里的校区已经不在当前地图数据中：删掉这条记录，避免切到空校区导致地图空白。
      this.saveRecent(this.recent.filter((entry: RecentPlace) =>
        entry.campusId !== item.campusId || entry.placeId !== item.placeId));
      this.notice = '该校区已不在当前地图中';
      this.closeSheet();
      return;
    }
    if (this.campusId !== item.campusId) {
      await this.openCampus(item.campusId);
      if (this.campusId !== item.campusId) return;
    }
    const place = this.allPlaces().find((candidate: CampusPlace) => candidate.id === item.placeId);
    if (place) {
      this.selectPlace(place);
    } else {
      this.sheetOpen = false;
      this.notice = '该地点已不在当前校区地图中';
    }
  }

  private async locate(): Promise<void> {
    if (this.locating) return;
    this.locating = true;
    const id = this.campusId;
    try {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const access = await abilityAccessCtrl.createAtManager().requestPermissionsFromUser(context,
        ['ohos.permission.APPROXIMATELY_LOCATION', 'ohos.permission.LOCATION']);
      if (access.authResults.every((result: number) => result !== 0)) {
        this.notice = '请允许定位权限后重试';
        return;
      }
      const location = await geoLocationManager.getCurrentLocation({
        priority: geoLocationManager.LocationRequestPriority.FIRST_FIX,
        timeoutMs: 10000,
      });
      if (id !== this.campusId) return;
      const campus = this.currentCampus();
      if (!campus) return;
      this.locationPoint = projectCampusLocation(campus.bounds, location.latitude, location.longitude);
      this.notice = this.locationPoint.length ? '' : '当前位置不在当前校区地图范围内';
      if (this.locationPoint.length) {
        this.sheetOpen = false;
        this.zoom = Math.max(2, this.zoom);
        this.moveMap((0.5 - this.locationPoint[0]) * this.mapWidth(), (0.5 - this.locationPoint[1]) * this.mapHeight());
      }
    } catch {
      this.notice = '暂时无法定位，请检查系统定位服务后重试';
    } finally {
      this.locating = false;
    }
  }

  private mapWidth(): number {
    // 底图按 cover 方式铺满视口，避免上下或左右出现留白。
    return Math.max(this.viewportWidth, this.viewportHeight * this.imageRatio) * this.zoom;
  }

  private mapHeight(): number {
    return this.mapWidth() / this.imageRatio;
  }

  private resetMap(): void {
    this.zoom = 1;
    this.panX = 0;
    this.panY = 0;
  }

  private moveMap(x: number, y: number): void {
    const maxX = Math.max(0, (this.mapWidth() - this.viewportWidth) / 2);
    const maxY = Math.max(0, (this.mapHeight() - this.viewportHeight) / 2);
    this.panX = Math.max(-maxX, Math.min(maxX, x));
    this.panY = Math.max(-maxY, Math.min(maxY, y));
  }

  /** 以视口内 (focusX, focusY) 为锚点缩放，不传时以视口中心缩放。 */
  private zoomMap(value: number, focusX?: number, focusY?: number): void {
    const next = Math.max(1, Math.min(7, value));
    const ratio = next / this.zoom;
    const dx = (focusX ?? this.viewportWidth / 2) - this.viewportWidth / 2;
    const dy = (focusY ?? this.viewportHeight / 2) - this.viewportHeight / 2;
    this.zoom = next;
    this.moveMap(dx - (dx - this.panX) * ratio, dy - (dy - this.panY) * ratio);
  }

  private fingerCount(event: GestureEvent): number {
    const count = event.fingerList ? event.fingerList.length : 0;
    return count > 0 ? count : 1;
  }

  private dotColor(category: string): string {
    if (category === 'teaching' || category === 'dorm') return '#2BB673';
    if (category === 'gate') return '#FFFFFF';
    if (category === 'dining') return '#F2994A';
    if (category === 'service') return '#A0A8A4';
    return '#2F80ED';
  }

  private markerPriority(place: CampusPlace): number {
    if (this.selected?.id === place.id) return -1;
    const order: string[] = ['teaching', 'library', 'gate', 'sports', 'dining', 'service', 'dorm'];
    const index = order.indexOf(place.category);
    const base = index < 0 ? order.length : index;
    const number = place.number ? Number(place.number) : 99;
    return base * 100 + (Number.isFinite(number) ? number : 99);
  }

  private fits(x: number, y: number, width: number, height: number, placed: number[][],
    left: number, top: number, right: number, bottom: number): boolean {
    if (x < left + 4 || y < top + 4 || x + width > right - 4 || y + height > bottom - 4) return false;
    for (let i = 0; i < placed.length; i++) {
      const rect = placed[i];
      if (x < rect[0] + rect[2] + 4 && x + width + 4 > rect[0] &&
        y < rect[1] + rect[3] + 4 && y + height + 4 > rect[1]) return false;
    }
    return true;
  }

  /** 生成当前可见的地图标记：优先文字标签，放不下时教学楼退化为数字圆点。 */
  private markers(): MapMarker[] {
    if (!this.labels || !this.imageUri) return [];
    const mapW = this.mapWidth();
    const mapH = this.mapHeight();
    const visLeft = (mapW - this.viewportWidth) / 2 - this.panX;
    const visTop = (mapH - this.viewportHeight) / 2 - this.panY;
    const visRight = visLeft + this.viewportWidth;
    const visBottom = visTop + this.viewportHeight;
    const zoomed = this.zoom >= 2 || this.query.trim().length > 0 || this.category.length > 0;
    // 先按当前分类/关键词过滤，但已选中的地点必须保留，否则切换分类后看不到自己选中的标记。
    const filtered = this.results();
    const selectedPlace = this.selected;
    const pool = selectedPlace && !filtered.some((place: CampusPlace) => place.id === selectedPlace.id)
      ? filtered.concat([selectedPlace]) : filtered;
    const candidates: CampusPlace[] = pool.filter((place: CampusPlace) => {
      if (!zoomed && (place.category === 'dorm' || place.category === 'dining' || place.category === 'service')) {
        return false;
      }
      const cx = place.point[0] * mapW;
      const cy = place.point[1] * mapH;
      return cx >= visLeft - 40 && cx <= visRight + 40 && cy >= visTop - 40 && cy <= visBottom + 40;
    }).sort((a: CampusPlace, b: CampusPlace) => this.markerPriority(a) - this.markerPriority(b));
    const placed: number[][] = [];
    // 预留指南针、右侧工具条和底部搜索栏区域，避免标记被浮层遮挡。
    placed.push([visLeft + 12, visTop + 12, 44, 44]);
    placed.push([visLeft + this.viewportWidth - 56, visTop + 76, 44, 179]);
    placed.push([visLeft, visTop + this.viewportHeight - 76, this.viewportWidth, 76]);
    const out: MapMarker[] = [];
    const labelH = 24;
    const gap = 10;
    const dotSize = 9;
    for (let i = 0; i < candidates.length; i++) {
      const place = candidates[i];
      const cx = place.point[0] * mapW;
      const cy = place.point[1] * mapH;
      const highlight = this.selected?.id === place.id;
      const text = this.displayName(place);
      const labelW = text.length * 12 + 20;
      // 靠近视口边缘时把标签水平推回可视区域，避免贴边被丢弃。
      const boxX = Math.max(visLeft + 4, Math.min(visRight - 4 - labelW, cx - labelW / 2));
      const boxY = cy - labelH - gap - dotSize / 2;
      const boxH = labelH + gap + dotSize;
      if (this.fits(boxX, boxY, labelW, boxH, placed, visLeft, visTop, visRight, visBottom)) {
        placed.push([boxX, boxY, labelW, boxH]);
        out.push({
          key: 'label-' + place.id + '-' + (highlight ? '1' : '0'), place: place, kind: 'label', text: text,
          x: boxX, y: boxY, width: labelW, height: boxH, dotX: cx - boxX,
          dotColor: this.dotColor(place.category), highlight: highlight
        });
        continue;
      }
      if (place.category === 'teaching' && !!place.number) {
        const numW = 28;
        const numH = 28;
        const nx = cx - numW / 2;
        const ny = cy - numH / 2;
        if (this.fits(nx, ny, numW, numH, placed, visLeft, visTop, visRight, visBottom)) {
          placed.push([nx, ny, numW, numH]);
          out.push({
            key: 'number-' + place.id + '-' + (highlight ? '1' : '0'), place: place, kind: 'number',
            text: place.number || '', x: nx, y: ny, width: numW, height: numH, dotX: numW / 2,
            dotColor: this.dotColor(place.category), highlight: highlight
          });
        }
      }
    }
    return out;
  }

  private planWidth(): number {
    const shapes = this.selected?.floorPlan?.shapes || [];
    return Math.max(1, ...shapes.map((shape: FloorShape) => shape.rect[0] + shape.rect[2]));
  }

  private planHeight(): number {
    const shapes = this.selected?.floorPlan?.shapes || [];
    return Math.max(1, ...shapes.map((shape: FloorShape) => shape.rect[1] + shape.rect[3]));
  }

  private diagramWidth(): number {
    return Math.max(1, this.viewportWidth - 32);
  }

  private diagramScale(): number {
    return this.diagramWidth() / this.planWidth();
  }

  @Builder
  private topBar() {
    Row() {
      Row() {
        Image($r('app.media.ic_arrow_left')).width(24).height(24).fillColor('#222222')
      }.width(48).height(48).justifyContent(FlexAlign.Center).accessibilityText('返回')
        .onClick(() => { if (!this.onBackPress()) RouterUtil.back(); })
      Row() {
        Row({ space: 4 }) {
          Text((this.currentCampus()?.name || '') + '校区').fontSize(16).fontWeight(FontWeight.Bold)
            .fontColor(ACCENT)
          Image($r('app.media.keyboard_arrow_down')).width(18).height(18).fillColor(ACCENT)
        }.height(36).padding({ left: 16, right: 12 }).borderRadius(18).backgroundColor('#E3F5EC')
          .accessibilityText('切换校区')
          .onClick(() => { this.campusMenuVisible = true; })
      }.layoutWeight(1).justifyContent(FlexAlign.Center)
      Row() {
        Image(this.labels ? $r('app.media.ic_map_eye') : $r('app.media.ic_map_eye_off'))
          .width(24).height(24).fillColor('#333333')
      }.width(48).height(48).justifyContent(FlexAlign.Center)
        .accessibilityText(this.labels ? '隐藏标记' : '显示标记')
        .onClick(() => { this.labels = !this.labels; })
    }.width('100%').height(56).padding({ left: 4, right: 4 }).backgroundColor(Color.White)
  }

  @Builder
  private chipsBar() {
    Scroll() {
      Row({ space: 8 }) {
        ForEach(CATEGORIES, (item: Category) => {
          MapChip({
            label: item.label,
            selected: this.category === item.id,
            onTap: () => { this.pickCategory(item.id); }
          })
        }, (item: Category) => item.id)
      }.padding({ left: 12, right: 12, top: 8, bottom: 8 })
    }.scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off).width('100%').backgroundColor(Color.White)
  }

  @Builder
  private markerView(m: MapMarker) {
    if (m.kind === 'number') {
      Text(m.text)
        .fontSize(13).fontWeight(FontWeight.Bold).fontColor(Color.White)
        .width(m.width).height(m.height).textAlign(TextAlign.Center)
        .backgroundColor(m.highlight ? '#DC6A2E' : '#1EA88F')
        .borderRadius(m.width / 2).border({ width: 1.5, color: Color.White })
        .position({ x: m.x, y: m.y })
        .onClick(() => this.selectPlace(m.place))
    } else {
      Stack({ alignContent: Alignment.TopStart }) {
        Text(m.text)
          .fontSize(12).fontWeight(FontWeight.Bold).fontColor(Color.White)
          .width(m.width).height(24).textAlign(TextAlign.Center)
          .backgroundColor(m.highlight ? '#DC6A2E' : '#CC1F1F1F')
          .borderRadius(6)
        Circle().width(9).height(9).fill(m.dotColor)
          .stroke(Color.White).strokeWidth(1.5)
          .position({ x: m.dotX - 4.5, y: m.height - 9 })
      }.width(m.width).height(m.height)
        .position({ x: m.x, y: m.y })
        .onClick(() => this.selectPlace(m.place))
    }
  }

  @Builder
  private toolButton(icon: Resource, label: string, action: () => void) {
    Stack() {
      Image(icon).width(22).height(22).fillColor('#222222')
    }.width(44).height(44).accessibilityText(label).onClick(() => action())
  }

  @Builder
  private mapArea() {
    Stack() {
      if (this.imageUri) {
        Stack({ alignContent: Alignment.TopStart }) {
          Image(this.imageUri).width('100%').height('100%').objectFit(ImageFit.Fill).draggable(false)
          if (this.labels) {
            ForEach(this.markers(), (m: MapMarker) => {
              this.markerView(m)
            }, (m: MapMarker) => `${m.key}-${m.x.toFixed(1)}-${m.y.toFixed(1)}-${m.width.toFixed(0)}-${m.text}`)
          }
          if (this.locationPoint.length === 2) {
            Stack() {
              Circle().width(22).height(22).fill('#2F80ED').opacity(0.25)
              Circle().width(12).height(12).fill('#2F80ED').stroke(Color.White).strokeWidth(2)
            }.width(22).height(22)
              .position({
                x: this.locationPoint[0] * this.mapWidth() - 11,
                y: this.locationPoint[1] * this.mapHeight() - 11
              })
              .accessibilityText('我的位置')
          }
        }.width(this.mapWidth()).height(this.mapHeight()).translate({ x: this.panX, y: this.panY })
      } else if (this.imageBusy || this.refreshing) {
        LoadingProgress().color(ACCENT).width(36).height(36)
      } else if (this.imageError) {
        Button('底图加载失败，重试').onClick(() => this.loadCampusImage())
      }

      // 左上指南针 + 右侧悬浮工具条
      Row() {
        Stack() {
          Image($r('app.media.ic_map_compass')).width(44).height(44)
        }.width(44).height(44).borderRadius(22).backgroundColor(Color.White)
          .shadow({ radius: 10, color: '#33000000', offsetY: 2 })
        Blank()
        Column() {
          this.toolButton($r('app.media.ic_map_locate'), '定位到我的位置', () => { this.locate(); })
          Divider().color('#EEEEEE').width(24)
          this.toolButton($r('app.media.ic_map_fit'), '复位地图', () => { this.resetMap(); })
          Divider().color('#EEEEEE').width(24)
          this.toolButton($r('app.media.add'), '放大地图', () => { this.zoomMap(this.zoom * 1.35); })
          Divider().color('#EEEEEE').width(24)
          this.toolButton($r('app.media.ic_map_minus'), '缩小地图', () => { this.zoomMap(this.zoom / 1.35); })
        }.width(44).borderRadius(12).backgroundColor(Color.White).margin({ top: 64 })
          .shadow({ radius: 10, color: '#33000000', offsetY: 2 })
      }.width('100%').height('100%').alignItems(VerticalAlign.Top).padding({ left: 12, right: 12, top: 12 })
        .hitTestBehavior(HitTestMode.Transparent)

      // 底部：地点详情卡 / 版权信息 / 搜索栏
      Column() {
        if (this.selected) {
          Row() {
            Column({ space: 6 }) {
              Row() {
                Column({ space: 4 }) {
                  Text(this.selectedName()).fontSize(17).fontWeight(FontWeight.Bold).fontColor('#222222')
                    .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
                  Text(this.detailSubtitle()).fontSize(13).fontColor('#888888')
                    .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
                }.layoutWeight(1).alignItems(HorizontalAlign.Start)
                if (this.selected?.floorPlan) {
                  Text('楼层平面图').fontSize(13).fontWeight(FontWeight.Bold).fontColor(Color.White)
                    .height(34).padding({ left: 12, right: 12 }).borderRadius(17).backgroundColor(ACCENT)
                    .textAlign(TextAlign.Center)
                    .onClick(() => { this.level = 1; })
                }
                Image($r('app.media.ic_map_close')).width(20).height(20).fillColor('#888888')
                  .margin({ left: 12 }).accessibilityText('关闭地点详情')
                  .onClick(() => { this.selected = undefined; this.room = ''; })
              }.width('100%').alignItems(VerticalAlign.Center)
            }.width('100%').padding({ left: 14, right: 14, top: 12, bottom: 12 })
              .backgroundColor(Color.White).borderRadius(14)
              .shadow({ radius: 12, color: '#26000000', offsetY: 2 })
          }.width('100%').padding({ left: 12, right: 12, bottom: 10 })
        }
        if (this.attribution().length > 0) {
          Text(this.attribution()).fontSize(11).fontColor(Color.White)
            .textShadow({ radius: 3, color: '#99000000', offsetX: 0, offsetY: 1 })
            .padding({ left: 14, bottom: 6 })
        }
        Row({ space: 10 }) {
          Row({ space: 8 }) {
            Image($r('app.media.search')).width(18).height(18).fillColor('#999999')
            Text(SEARCH_PLACEHOLDER).fontSize(14).fontColor('#999999').layoutWeight(1).maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
          }.layoutWeight(1).height(44).padding({ left: 14, right: 14 }).backgroundColor(Color.White).borderRadius(22)
            .shadow({ radius: 10, color: '#22000000', offsetY: 2 })
            .accessibilityText('搜索校园地点')
            .onClick(() => { this.openSheet(true); })
          Row({ space: 4 }) {
            Image($r('app.media.ic_map_list')).width(18).height(18).fillColor(ACCENT)
            Text('目录').fontSize(15).fontWeight(FontWeight.Bold).fontColor(ACCENT)
          }.height(44).padding({ left: 14, right: 16 }).backgroundColor('#DDF3E8').borderRadius(22)
            .accessibilityText('打开地点目录')
            .onClick(() => { this.openSheet(false); })
        }.width('100%').padding({ left: 12, right: 12, bottom: 12 })
      }.width('100%').height('100%').justifyContent(FlexAlign.End).alignItems(HorizontalAlign.Start)
        .hitTestBehavior(HitTestMode.Transparent)
    }
    .width('100%').layoutWeight(1).clip(true).backgroundColor('#DCE7E1')
    .onAreaChange((_, area) => {
      this.viewportWidth = Math.max(1, Number(area.width) || 1);
      this.viewportHeight = Math.max(1, Number(area.height) || 1);
      this.moveMap(this.panX, this.panY);
      this.centerClassroom();
    })
    .gesture(GestureGroup(GestureMode.Parallel,
      PinchGesture({ fingers: 2 })
        .onActionStart(() => { this.startZoom = this.zoom; })
        .onActionUpdate((event: GestureEvent) => {
          this.zoomMap(this.startZoom * event.scale, event.pinchCenterX, event.pinchCenterY);
        }),
      PanGesture({ fingers: 1, distance: 3 })
        .onActionStart((event: GestureEvent) => {
          this.panFingers = this.fingerCount(event);
          this.startX = this.panX;
          this.startY = this.panY;
        })
        .onActionUpdate((event: GestureEvent) => {
          const fingers = this.fingerCount(event);
          if (fingers !== 1) {
            // 双指缩放期间不响应拖动，避免和缩放互相抢手势。
            this.panFingers = fingers;
            return;
          }
          if (this.panFingers !== 1) {
            // 双指抬起一指后按当前偏移重新锚定，避免画面跳动。
            this.panFingers = 1;
            this.startX = this.panX - event.offsetX;
            this.startY = this.panY - event.offsetY;
          }
          this.moveMap(this.startX + event.offsetX, this.startY + event.offsetY);
        })
    ))
  }

  @Builder
  private placeRow(place: CampusPlace) {
    Row({ space: 12 }) {
      Stack() {
        Image($r('app.media.' + this.categoryIcon(place.category))).width(22).height(22).fillColor(ACCENT)
      }.width(42).height(42).borderRadius(12).backgroundColor('#E8F5EE')
      Column({ space: 4 }) {
        Text(this.displayName(place)).fontSize(16).fontWeight(FontWeight.Bold).fontColor('#222222')
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(this.placeSubtitle(place)).fontSize(13).fontColor('#888888')
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
      }.layoutWeight(1).alignItems(HorizontalAlign.Start)
      Image($r('app.media.ic_arrow_right')).width(18).height(18).fillColor('#BBBBBB')
    }.width('100%').padding({ top: 10, bottom: 10 }).alignItems(VerticalAlign.Center)
      .onClick(() => { this.selectFromList(place); })
  }

  @Builder
  private directorySheet() {
    Column() {
      Row({ space: 10 }) {
        Row({ space: 8 }) {
          Image($r('app.media.search')).width(18).height(18).fillColor('#999999')
          TextInput({ text: this.query, placeholder: SEARCH_PLACEHOLDER })
            .id('campusMapSearch')
            .fontSize(15).fontColor('#222222').placeholderColor('#999999').placeholderFont({ size: 15 })
            .backgroundColor(Color.Transparent).padding(0).height(42).layoutWeight(1)
            .onChange((value: string) => { this.updateDirectoryQuery(value); })
        }.layoutWeight(1).height(42).padding({ left: 14, right: 14 }).backgroundColor('#F2F4F3').borderRadius(21)
        Row({ space: 2 }) {
          Text('收起').fontSize(14).fontWeight(FontWeight.Bold).fontColor(ACCENT)
          Image($r('app.media.keyboard_arrow_up')).width(18).height(18).fillColor(ACCENT)
        }.height(42).padding({ left: 12, right: 8 }).backgroundColor('#DDF3E8').borderRadius(21)
          .accessibilityText('收起目录')
          .onClick(() => { this.closeSheet(); })
      }.width('100%').padding({ left: 12, right: 12, top: 14, bottom: 6 })
      if (!this.classroomSearch) this.chipsBar()
      Scroll() {
        Column() {
          if (this.classroomSearch) {
            ForEach(this.classroomMatches, (match: CampusClassroomMatch) => {
              Row() {
                Column({ space: 4 }) {
                  Text(match.room ? `${this.displayName(match.place)} · ${match.room.code}` : this.displayName(match.place))
                    .fontSize(16).fontWeight(FontWeight.Bold).fontColor('#222222')
                  Text(match.campus.name + '校区').fontSize(13).fontColor('#888888')
                }.layoutWeight(1).alignItems(HorizontalAlign.Start)
                Image($r('app.media.ic_arrow_right')).width(18).height(18).fillColor('#BBBBBB')
              }.width('100%').padding({ top: 10, bottom: 10 }).onClick(() => this.openClassroom(match))
            }, (match: CampusClassroomMatch) => `${match.campus.id}:${match.place.id}:${match.room?.code ?? ''}`)
            if (this.classroomMatches.length === 0) {
              Text('找不到教室，可试试搜索教学楼名称或教室号。')
                .fontSize(14).fontColor('#666666').width('100%').margin({ top: 24 })
            }
          } else {
            if (this.query.trim().length === 0 && this.recent.length > 0) {
              Row() {
                Text('最近查看').fontSize(16).fontWeight(FontWeight.Bold).fontColor('#222222').layoutWeight(1)
                Text('清空').fontSize(14).fontColor('#888888').onClick(() => { this.clearRecent(); })
              }.width('100%').margin({ top: 14, bottom: 10 })
              Scroll() {
                Row({ space: 8 }) {
                  ForEach(this.recent, (item: RecentPlace) => {
                    Row({ space: 4 }) {
                      Text(item.campusName).fontSize(12).fontColor('#999999')
                      Text(item.name).fontSize(14).fontWeight(FontWeight.Bold).fontColor('#222222')
                    }.height(36).padding({ left: 12, right: 12 }).backgroundColor('#F2F4F3').borderRadius(18)
                      .onClick(() => { this.openRecent(item); })
                  }, (item: RecentPlace) => item.campusId + ':' + item.placeId)
                }
              }.scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off).width('100%')
            }
            ForEach(this.sections(), (section: MapSection) => {
              Column() {
                Row() {
                  Text(section.title).fontSize(16).fontWeight(FontWeight.Bold).fontColor('#222222').layoutWeight(1)
                  Text(`${section.items.length} 处`).fontSize(13).fontColor('#888888')
                }.width('100%').margin({ top: 18, bottom: 6 })
                ForEach(section.items, (place: CampusPlace) => {
                  this.placeRow(place)
                }, (place: CampusPlace) => section.id + ':' + place.id)
              }.width('100%').alignItems(HorizontalAlign.Start)
            }, (section: MapSection) =>
              `${section.id}:${section.items.length}:${this.query}:${this.category}`)
            if (this.sections().length === 0) {
              Text(this.query.trim().length > 0 ? '没有找到相关地点' : '当前校区暂无地点')
                .fontSize(14).fontColor('#999999').width('100%').textAlign(TextAlign.Center).margin({ top: 40 })
            }
          }
        }.width('100%').padding({ left: 16, right: 16, bottom: 24 }).alignItems(HorizontalAlign.Start)
      }.layoutWeight(1).width('100%').scrollBar(BarState.Off).align(Alignment.TopStart)
    }.width('100%').layoutWeight(1).backgroundColor(Color.White)
      .borderRadius({ topLeft: 20, topRight: 20 })
  }

  @Builder
  private campusMenu() {
    Stack({ alignContent: Alignment.Top }) {
      Column().width('100%').height('100%').backgroundColor('rgba(0, 0, 0, 0.32)')
        .onClick(() => { this.campusMenuVisible = false; })
      Column() {
        ForEach(this.campuses, (campus: CampusMap) => {
          Row() {
            Text(campus.name + '校区').fontSize(16)
              .fontWeight(this.campusId === campus.id ? FontWeight.Bold : FontWeight.Medium)
              .fontColor(this.campusId === campus.id ? ACCENT : '#333333').layoutWeight(1)
            if (this.campusId === campus.id) {
              Image($r('app.media.ic_map_check')).width(18).height(18).fillColor(ACCENT)
            }
          }.width('100%').height(48).padding({ left: 18, right: 18 })
            .onClick(() => { this.chooseCampus(campus.id); })
        }, (campus: CampusMap) => campus.id + ':' + (this.campusId === campus.id))
      }.width('66%').margin({ top: 56 }).padding({ top: 6, bottom: 6 }).backgroundColor(Color.White).borderRadius(14)
        .shadow({ radius: 16, color: '#33000000', offsetY: 4 })
    }.width('100%').height('100%')
  }

  @Builder
  private floorPlanView() {
    Column() {
      Row() {
        Text((this.selected?.name || '') + ' · 楼层平面图').fontWeight(FontWeight.Bold).fontSize(16)
          .fontColor('#222222').layoutWeight(1)
        Text('返回地图').fontSize(13).fontColor(ACCENT).height(32).padding({ left: 12, right: 12 })
          .borderRadius(16).backgroundColor('#E3F5EC').textAlign(TextAlign.Center)
          .onClick(() => { this.level = 0; })
      }.width('100%').padding({ left: 16, right: 16, top: 12, bottom: 8 })
      Scroll() {
        Row({ space: 6 }) {
          ForEach(Array.from<number>({ length: this.selected?.floorPlan?.floors || 0 }).map((_value: number, i: number) => i + 1),
            (floor: number) => {
              Text(`${floor} 楼`).height(30).fontSize(13).fontColor(Color.White).padding({ left: 14, right: 14 })
                .borderRadius(15).textAlign(TextAlign.Center)
                .backgroundColor(this.level === floor ? ACCENT : '#52645D')
                .onClick(() => { this.level = floor; this.room = ''; })
            }, (floor: number) => String(floor))
        }.padding({ left: 12, right: 12 })
      }.height(36).width('100%').scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off)
      this.diagram()
    }.width('100%').layoutWeight(1)
      .onAreaChange((_, area) => { this.viewportWidth = Math.max(1, Number(area.width) || 1); })
  }

  @Builder
  private diagram() {
    Scroll() {
      Column({ space: 10 }) {
        if (this.selected?.floorPlan?.guide) Text(this.selected.floorPlan.guide).fontSize(13)
        Stack({ alignContent: Alignment.TopStart }) {
          ForEach(this.selected?.floorPlan?.shapes || [], (shape: FloorShape) => {
            if (!shape.levels || shape.levels.includes(String(this.level))) {
              Text(roomCodes(shape, this.level).join(shape.down ? '\n' : ' ') || shape.label || shape.title || '')
                .fontSize(Math.max(6, this.diagramScale() * 2)).textAlign(TextAlign.Center)
                .width(shape.rect[2] * this.diagramScale()).height(shape.rect[3] * this.diagramScale())
                .backgroundColor(this.room && roomCodes(shape, this.level).includes(this.room) ? '#FFCA76' :
                  (shape.rooms || shape.label || shape.title ? '#CEECDF' : '#EDF2EF'))
                .border({ width: 0.5, color: '#A3B7AE' })
                .position({ x: shape.rect[0] * this.diagramScale(), y: shape.rect[1] * this.diagramScale() })
            }
          }, (_shape: FloorShape, index: number) => `${this.selected?.id}-${this.level}-${index}`)
        }.width(this.diagramWidth()).height(this.planHeight() * this.diagramScale()).backgroundColor(Color.White)
        if (this.selected?.floorPlan?.source) Text(this.selected.floorPlan.source).fontSize(12).fontColor('#52645D')
      }.width('100%').padding(16)
    }.layoutWeight(1).width('100%')
  }

  build() {
    Stack() {
      Column() {
        this.topBar()
        if (this.campuses.length === 0) {
          Column({ space: 12 }) {
            if (this.refreshing) LoadingProgress().width(36).height(36).color(ACCENT)
            Text(this.refreshing ? '正在获取校园地图…' : this.notice).fontSize(15)
            if (!this.refreshing) Button('重新加载').onClick(() => this.refresh())
          }.justifyContent(FlexAlign.Center).width('100%').layoutWeight(1)
        } else if (this.level > 0 && this.selected?.floorPlan) {
          this.floorPlanView()
        } else if (this.sheetOpen) {
          this.directorySheet()
        } else {
          this.chipsBar()
          if (this.notice) {
            Text(this.notice).width('100%').padding(6).textAlign(TextAlign.Center).fontSize(12)
              .fontColor('#B26A00').backgroundColor('#FFF7E6')
          }
          this.mapArea()
        }
      }.width('100%').height('100%').backgroundColor('#F5F6F8')
      if (this.campusMenuVisible) {
        this.campusMenu()
      }
    }.width('100%').height('100%')
  }
}
