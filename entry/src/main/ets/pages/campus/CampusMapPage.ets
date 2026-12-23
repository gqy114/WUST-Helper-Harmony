import { abilityAccessCtrl, common } from '@kit.AbilityKit';
import { geoLocationManager } from '@kit.LocationKit';
import { CampusToolHeader } from '../../components/CampusToolHeader';
import { RouterUtil } from '../../utils/RouterUtil';
import {
  CampusMap, CampusPlace, FloorShape, findCampusRoom, matchesCampusPlace, projectCampusLocation, roomCodes
} from '../../model/CampusMap';
import { CampusMapStore } from '../../service/CampusMapStore';

interface Category {
  id: string;
  label: string;
}

const CATEGORIES: Category[] = [
  { id: '', label: '全部' }, { id: 'teaching', label: '教学楼' }, { id: 'library', label: '图书馆' },
  { id: 'dorm', label: '宿舍' }, { id: 'dining', label: '食堂' }, { id: 'sports', label: '运动' },
  { id: 'gate', label: '校门' }, { id: 'service', label: '校园服务' },
];
const ACCENT = '#168662';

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
    this.install(this.store.cached());
    this.refresh();
  }

  private currentCampus(): CampusMap | undefined {
    return this.campuses.find((campus: CampusMap) => campus.id === this.campusId);
  }

  private install(campuses: CampusMap[]): void {
    if (!campuses.length) return;
    const old = this.currentCampus();
    this.campuses = campuses;
    const current = this.currentCampus() || campuses[0];
    if (old?.image !== current.image || !this.imageUri) {
      this.openCampus(current.id);
    } else if (this.selected) {
      const selectedId = this.selected.id;
      this.selected = current.buildings.concat(current.landmarks).find((item: CampusPlace) => item.id === selectedId);
      if (!this.selected?.floorPlan || this.level > this.selected.floorPlan.floors) this.level = 0;
    }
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
    if (this.campusId !== id) this.locationPoint = [];
    this.campusId = id;
    this.selected = undefined;
    this.level = 0;
    this.room = '';
    this.resetMap();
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
    } catch {
      if (sequence === this.imageSequence) this.imageError = true;
    } finally {
      if (sequence === this.imageSequence) this.imageBusy = false;
    }
  }

  private results(): CampusPlace[] {
    const campus = this.currentCampus();
    if (!campus) return [];
    return campus.buildings.concat(campus.landmarks).filter((place: CampusPlace) =>
      (!this.category || place.category === this.category) && matchesCampusPlace(place, this.query));
  }

  private categoryName(id: string): string {
    return CATEGORIES.find((value: Category) => value.id === id)?.label || '校园地点';
  }

  private selectPlace(place: CampusPlace): void {
    this.selected = place;
    const room = findCampusRoom(place, this.query);
    this.room = room?.code || '';
    this.level = room?.level || 0;
    this.zoom = Math.max(2, this.zoom);
    this.moveMap((0.5 - place.point[0]) * this.mapWidth(), (0.5 - place.point[1]) * this.mapHeight());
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
    return Math.min(this.viewportWidth, this.viewportHeight * this.imageRatio) * this.zoom;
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
  private controls() {
    Row({ space: 6 }) {
      Button('缩小').fontSize(12).height(30).onClick(() => this.zoomMap(this.zoom / 1.35))
      Button('放大').fontSize(12).height(30).onClick(() => this.zoomMap(this.zoom * 1.35))
      Button('复位').fontSize(12).height(30).onClick(() => this.resetMap())
      Button(this.labels ? '隐藏标记' : '显示标记').fontSize(12).height(30).onClick(() => { this.labels = !this.labels; })
      Button(this.locating ? '定位中' : '定位').fontSize(12).height(30)
        .enabled(!this.locating).onClick(() => this.locate())
    }.justifyContent(FlexAlign.Center).width('100%').padding(6)
  }

  @Builder
  private map() {
    Stack({ alignContent: Alignment.Center }) {
      if (this.imageUri) {
        Stack({ alignContent: Alignment.TopStart }) {
          Image(this.imageUri).width('100%').height('100%').objectFit(ImageFit.Fill)
            .draggable(false)
          if (this.labels) {
            ForEach(this.results(), (place: CampusPlace) => {
              if (this.zoom >= 2 || this.query.trim().length || this.category ||
                place.category === 'teaching' || place.category === 'library') {
                Text(this.selected?.id === place.id ? (place.mapName || place.name) : '●')
                  .fontSize(12).fontColor(Color.White).fontWeight(FontWeight.Bold)
                  .backgroundColor(this.selected?.id === place.id ? '#DC6A2E' : ACCENT)
                  .padding({ left: 5, right: 5, top: 2, bottom: 2 }).borderRadius(10)
                  .position({
                    x: Math.max(0, place.point[0] * this.mapWidth() - 9),
                    y: Math.max(0, place.point[1] * this.mapHeight() - 9),
                  }).accessibilityText(place.name).onClick(() => this.selectPlace(place))
              }
            }, (place: CampusPlace) => `${place.id}-${this.selected?.id === place.id}-${this.mapWidth()}`)
          }
          if (this.locationPoint.length === 2) {
            Circle().width(14).height(14).fill('#168CFF').stroke(Color.White).strokeWidth(2)
              .position({
                x: this.locationPoint[0] * this.mapWidth() - 7,
                y: this.locationPoint[1] * this.mapHeight() - 7,
              }).accessibilityText('我的位置')
          }
        }.width(this.mapWidth()).height(this.mapHeight()).translate({ x: this.panX, y: this.panY })
      } else if (this.imageBusy || this.refreshing) {
        LoadingProgress().color(ACCENT).width(36).height(36)
      } else if (this.imageError) {
        Button('底图加载失败，重试').onClick(() => this.openCampus(this.campusId))
      }
    }.width('100%').layoutWeight(1).clip(true).backgroundColor('#E4EEE9')
      .onAreaChange((_, area) => {
        this.viewportWidth = Math.max(1, Number(area.width) || 1);
        this.viewportHeight = Math.max(1, Number(area.height) || 1);
        this.moveMap(this.panX, this.panY);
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
    Column() {
      CampusToolHeader({ title: '校园地图', accent: ACCENT, back: () => RouterUtil.back(), refresh: () => { this.refresh(); } })
      if (this.campuses.length === 0) {
        Column({ space: 12 }) {
          if (this.refreshing) LoadingProgress().width(36).height(36).color(ACCENT)
          Text(this.refreshing ? '正在获取校园地图…' : this.notice).fontSize(15)
          if (!this.refreshing) Button('重新加载').onClick(() => this.refresh())
        }.justifyContent(FlexAlign.Center).width('100%').layoutWeight(1)
      } else {
        Row({ space: 8 }) {
          Select(this.campuses.map((campus: CampusMap): SelectOption => ({ value: campus.name + '校区' })))
            .value((this.currentCampus()?.name || '') + '校区')
            .onSelect((index: number) => { this.openCampus(this.campuses[index].id); })
          TextInput({ text: this.query, placeholder: '搜索地点或教室号' }).fontSize(14).layoutWeight(1)
            .onChange((value: string) => {
              this.query = value;
              this.level = 0;
              this.selected = undefined;
            })
        }.height(54).width('100%').padding({ left: 12, right: 12 })
        Scroll() {
          Row({ space: 6 }) {
            ForEach(CATEGORIES, (category: Category) => {
              Button(category.label).height(30).fontSize(13)
                .fontColor(this.category === category.id ? Color.White : '#29453A')
                .backgroundColor(this.category === category.id ? ACCENT : '#E8F1ED')
                .onClick(() => { this.category = category.id; this.selected = undefined; this.level = 0; })
            }, (category: Category) => category.id)
          }.padding({ left: 12, right: 12 })
        }.scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off).height(37).width('100%')
        if (this.notice) Text(this.notice).width('100%').padding(6).textAlign(TextAlign.Center).fontSize(12)
        if (this.level > 0 && this.selected?.floorPlan) {
          Row() {
            Text(this.selected.name + ' · 楼层平面图').fontWeight(FontWeight.Bold).layoutWeight(1)
            Button('返回地图').fontSize(13).height(34).onClick(() => { this.level = 0; })
          }.width('100%').padding(12)
          Scroll() {
            Row({ space: 6 }) {
              ForEach(Array.from<number>({ length: this.selected.floorPlan.floors }).map((_value: number, i: number) => i + 1),
                (floor: number) => {
                  Button(`${floor} 楼`).height(30).fontSize(13)
                    .backgroundColor(this.level === floor ? ACCENT : '#52645D')
                    .onClick(() => { this.level = floor; this.room = ''; })
                }, (floor: number) => String(floor))
            }.padding({ left: 12, right: 12 })
          }.height(36).width('100%').scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off)
          this.diagram()
        } else {
          this.map()
          this.controls()
          if (this.selected) {
            Row({ space: 8 }) {
              Column({ space: 4 }) {
                Text(this.selected.name).fontSize(16).fontWeight(FontWeight.Bold)
                Text(this.categoryName(this.selected.category)).fontSize(12).fontColor('#52645D')
              }.layoutWeight(1).alignItems(HorizontalAlign.Start)
              if (this.selected.floorPlan) {
                Button('楼层平面图').height(34).fontSize(13).backgroundColor(ACCENT)
                  .onClick(() => { this.level = 1; })
              }
              Button('关闭').height(34).fontSize(13).onClick(() => { this.selected = undefined; this.room = ''; })
            }.width('100%').padding(12)
          } else {
            List() {
              if (this.results().length === 0) {
                ListItem() { Text('当前校区没有匹配的地点').padding(12) }
              }
              ForEach(this.results(), (place: CampusPlace) => {
                ListItem() {
                  Row() {
                    Text(place.name).layoutWeight(1).fontSize(15)
                    Text(this.categoryName(place.category)).fontSize(12).fontColor('#52645D')
                  }.width('100%').padding(12).onClick(() => this.selectPlace(place))
                }
              }, (place: CampusPlace) => place.id)
            }.height(this.query.trim().length ? 155 : 104).width('100%').divider({ strokeWidth: 1, color: '#E0EAE5' })
          }
        }
        Text([this.currentCampus()?.date || '', this.currentCampus()?.credit || ''].filter((part: string) => !!part).join(' · '))
          .fontSize(10).fontColor('#52645D').maxLines(2).padding(6).width('100%').textAlign(TextAlign.Center)
      }
    }.width('100%').height('100%').backgroundColor('#F6F8F7')
  }
}
