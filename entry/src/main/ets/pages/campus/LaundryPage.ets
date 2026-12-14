import { promptAction, router } from '@kit.ArkUI';
import { CampusHomeApi, LaundryBuilding, LaundryMachine, LaundryShop, Washer } from '../../net/CampusHomeApi';
import { LaundryFavorite, LaundryFavorites, laundryBuildingKey, migrateLaundryFavorites } from '../../model/LaundryFavorites';
import { AppStorage } from '../../store/AppStorage';

const BUILDINGS_KEY: string = 'watchedLaundryBuildings';
const LEGACY_KEY: string = 'watchedLaundryMachines';
const ACCENT: string = '#087854';
const TOOLBAR: string = '#1BBF86';
const MINT: string = '#E6F5EE';
const MUTED: Resource = $r('sys.color.ohos_id_color_text_secondary');

interface ShopSnapshot {
  shopId: string;
  buildings: LaundryBuilding[];
}

@Entry
@Component
struct LaundryPage {
  @State private favorites: LaundryFavorites = { buildings: [], legacy: [] };
  @State private shops: LaundryShop[] = [];
  @State private shop?: LaundryShop = undefined;
  @State private choices: LaundryBuilding[] = [];
  @State private snapshots: ShopSnapshot[] = [];
  @State private failures: string[] = [];
  @State private busy: boolean = true;
  @State private refreshingShop: string = '';
  @State private picking: boolean = false;
  @State private message: string = '';
  private sid: string = '';
  private epoch: number = -1;
  private alive: boolean = true;

  aboutToAppear(): void { this.load(); }
  aboutToDisappear(): void { this.alive = false; }

  private current(): boolean {
    return this.alive && !!this.sid && AppStorage.getInstance().isSessionCurrent(this.epoch);
  }

  private async load(): Promise<void> {
    const storage = AppStorage.getInstance();
    this.epoch = storage.getSessionEpoch();
    try {
      this.sid = await storage.getStudentId();
      if (!this.current()) {
        this.message = '请先登录武科大助手';
        return;
      }
      const key = BUILDINGS_KEY + ':' + this.sid;
      const raw = await storage.getSettingString(key, '');
      if (this.current() && raw) {
        const saved = JSON.parse(raw) as LaundryFavorites;
        if (Array.isArray(saved.buildings) && Array.isArray(saved.legacy)) this.favorites = saved;
      } else if (this.current()) {
        const previous = JSON.parse(await storage.getSettingString(LEGACY_KEY + ':' + this.sid, '[]')) as Washer[];
        if (this.current() && Array.isArray(previous)) this.favorites = { buildings: [], legacy: previous };
      }
    } catch {
      this.message = '楼栋记录读取失败';
    } finally {
      this.busy = false;
    }
    if (!this.current()) return;
    const ids = new Set(this.favorites.buildings.map((item: LaundryFavorite) => item.shopId)
      .concat(this.favorites.legacy.map((item: Washer) => item.shopId)));
    for (const id of ids) {
      if (this.picking || this.busy || !this.current()) break;
      await this.refresh(id);
    }
  }

  private async persist(next: LaundryFavorites): Promise<void> {
    if (!this.current()) throw new Error('账号已切换，请重新打开页面');
    await AppStorage.getInstance().setSettingString(BUILDINGS_KEY + ':' + this.sid, JSON.stringify(next));
    if (this.current()) this.favorites = next;
  }

  private async refresh(shopId: string): Promise<void> {
    if (this.busy || !this.current()) return;
    this.busy = true;
    this.refreshingShop = shopId;
    this.message = '';
    try {
      const needsMigration = this.favorites.legacy.some((item: Washer) => item.shopId === shopId);
      const saved = this.favorites.buildings.filter((item: LaundryFavorite) => item.shopId === shopId);
      const result = await CampusHomeApi.buildings(shopId,
        needsMigration ? [] : saved.map((item: LaundryFavorite) => item.building));
      if (!this.current()) return;
      this.updateSnapshot(shopId, result);
      if (needsMigration) {
        const next = migrateLaundryFavorites(this.favorites, shopId, result);
        if (next.legacy.length !== this.favorites.legacy.length) await this.persist(next);
      }
    } catch (error) {
      if (this.current()) {
        this.failures = this.failures.filter((id: string) => id !== shopId).concat([shopId]);
        this.message = (error as Error).message || '楼栋状态刷新失败';
      }
    } finally {
      this.busy = false;
      this.refreshingShop = '';
    }
  }

  private updateSnapshot(shopId: string, result: LaundryBuilding[]): void {
    if (!Array.isArray(result)) throw new Error('洗衣机服务暂未返回有效状态');
    const snapshot: ShopSnapshot = { shopId, buildings: result };
    this.snapshots = this.snapshots.filter((entry: ShopSnapshot) => entry.shopId !== shopId).concat([snapshot]);
    this.failures = this.failures.filter((id: string) => id !== shopId);
  }

  private status(item: LaundryFavorite): LaundryBuilding | undefined {
    const snapshot = this.snapshots.find((entry: ShopSnapshot) => entry.shopId === item.shopId);
    return snapshot?.buildings.find((row: LaundryBuilding) => row.building === item.building);
  }

  private added(item: LaundryBuilding): boolean {
    return this.favorites.buildings.some((row: LaundryFavorite) =>
      row.shopId === item.shopId && row.building === item.building);
  }

  private async openPicker(): Promise<void> {
    if (this.busy) return;
    if (!this.current()) {
      this.message = '请先登录武科大助手';
      return;
    }
    this.picking = true;
    this.shop = undefined;
    this.choices = [];
    this.message = '';
    if (this.shops.length) return;
    this.busy = true;
    try {
      const shops = await CampusHomeApi.shops();
      if (this.current()) this.shops = shops;
    } catch (error) {
      if (this.current()) this.message = (error as Error).message || '洗衣点加载失败';
    } finally { this.busy = false; }
  }

  private async selectShop(shop: LaundryShop): Promise<void> {
    if (this.busy || !this.current()) return;
    this.shop = shop;
    this.choices = [];
    this.message = '';
    this.busy = true;
    try {
      const buildings = await CampusHomeApi.buildings(shop.id);
      if (!this.current() || this.shop?.id !== shop.id) return;
      this.updateSnapshot(shop.id, buildings);
      this.choices = buildings;
    } catch (error) {
      if (this.current()) this.message = (error as Error).message || '楼栋加载失败';
    } finally { this.busy = false; }
  }

  private async addBuilding(item: LaundryBuilding): Promise<void> {
    if (this.busy || !this.current() || this.added(item)) return;
    this.message = '';
    this.busy = true;
    try {
      const next: LaundryFavorite = {
        shopId: item.shopId, shopName: item.shopName || this.shop?.name || '', building: item.building,
      };
      await this.persist({ buildings: this.favorites.buildings.concat([next]), legacy: this.favorites.legacy });
      if (this.current()) {
        this.picking = false;
        this.shop = undefined;
      }
    } catch { this.message = '楼栋保存失败，请重试'; }
    finally { this.busy = false; }
  }

  private async remove(item: LaundryFavorite): Promise<void> {
    if (this.busy || !this.current()) return;
    try {
      const response = await promptAction.showDialog({
        title: '移除楼栋', message: `确认移除“${item.shopName} ${item.building}”？`,
        buttons: [{ text: '取消', color: '#666666' }, { text: '移除', color: ACCENT }],
      });
      if (response.index !== 1 || this.busy || !this.current()) return;
    } catch { return; }
    this.busy = true;
    try {
      await this.persist({
        buildings: this.favorites.buildings.filter((row: LaundryFavorite) =>
          row.shopId !== item.shopId || row.building !== item.building),
        legacy: this.favorites.legacy,
      });
    } catch { this.message = '楼栋移除失败，请重试'; }
    finally { this.busy = false; }
  }

  private back(): void {
    if (this.picking) {
      this.message = '';
      if (this.shop) this.shop = undefined;
      else this.picking = false;
    } else {
      router.back();
    }
  }

  onBackPress(): boolean {
    if (!this.picking) return false;
    this.back();
    return true;
  }

  @Builder
  private laundryHeader() {
    Row() {
      Row() {
        Image($r('app.media.ic_arrow_left')).width(24).height(24).fillColor(Color.White)
      }.width(44).height(48).justifyContent(FlexAlign.Center).accessibilityText('返回')
        .onClick(() => this.back())
      Text(this.picking ? (this.shop ? '选择楼栋' : '选择洗衣点') : '洗衣机')
        .fontSize(20).fontWeight(FontWeight.Bold).fontColor(Color.White).layoutWeight(1)
      if (!this.picking) {
        Text('+').fontSize(31).fontColor(Color.White).textAlign(TextAlign.Center).width(48).height(48)
          .accessibilityText('添加楼栋').enabled(!this.busy).onClick(() => this.openPicker())
      }
    }.height(56).width('100%').padding({ left: 8, right: 8 }).backgroundColor(TOOLBAR)
  }

  @Builder
  private machineTile(machine: LaundryMachine) {
    Row({ space: 6 }) {
      Circle().width(6).height(6).fill(machine.status === 10 ? '#1BBF86' : (machine.status === 20 ? '#B67528' : '#777777'))
      Text(machine.name).fontSize(13).fontWeight(FontWeight.Medium).fontColor('#233631')
        .layoutWeight(1).maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
      Text(machine.statusText || '状态未知').fontSize(12).fontColor(machine.status === 10 ? ACCENT : '#625846')
    }.width('48.5%').constraintSize({ minHeight: 46 }).padding({ left: 10, right: 10, top: 8, bottom: 8 })
      .margin({ bottom: 8 }).borderRadius(9)
      .backgroundColor(machine.status === 10 ? MINT : (machine.status === 20 ? '#FFF1DC' : '#EDF0EF'))
  }

  @Builder
  private buildingCard(item: LaundryFavorite) {
    Column({ space: 12 }) {
      Row({ space: 8 }) {
        Column({ space: 6 }) {
          Text(item.shopName + ' ' + item.building).fontSize(16).fontWeight(FontWeight.Bold)
            .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
            .accessibilityText(item.shopName + ' ' + item.building + '，点击移除').onClick(() => this.remove(item))
          if (this.status(item)) {
            Row({ space: 8 }) {
              Text(`${this.status(item)?.availableCount} 台空闲`).fontSize(12).fontColor(ACCENT)
                .padding({ left: 7, right: 7, top: 3, bottom: 3 }).borderRadius(10).backgroundColor(MINT)
              Text(`共 ${this.status(item)?.totalCount} 台`).fontSize(12).fontColor(MUTED)
            }
          }
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
        Button(this.refreshingShop === item.shopId ? '刷新中' : '刷新')
          .height(34).fontSize(13).fontColor(ACCENT).backgroundColor(MINT).enabled(!this.busy)
          .onClick(() => this.refresh(item.shopId))
      }.width('100%')
      if (this.failures.includes(item.shopId)) {
        Text('刷新失败，请重试').fontSize(12).fontColor(MUTED).width('100%')
      }
      if (this.status(item)?.machines?.length) {
        Divider().color('#E8EEEB')
        Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.SpaceBetween }) {
          ForEach(this.status(item)?.machines || [], (machine: LaundryMachine) => {
            this.machineTile(machine)
          }, (machine: LaundryMachine, index: number) => `${index}:${machine.id}:${machine.name}:${machine.status}:${machine.statusText}`)
        }.width('100%')
      } else if (!this.failures.includes(item.shopId)) {
        Text(this.refreshingShop === item.shopId ? '正在查询洗衣机状态…' : '暂无洗衣机状态')
          .fontSize(13).fontColor(MUTED).width('100%')
      }
    }.width('100%').padding(16).borderRadius(12).alignItems(HorizontalAlign.Start)
      .backgroundColor($r('sys.color.ohos_id_color_background'))
  }

  @Builder
  private picker() {
    Scroll() {
      Column({ space: 10 }) {
        if (this.shop) Text(this.shop.name).fontSize(15).fontWeight(FontWeight.Medium).width('100%')
        if (this.busy) LoadingProgress().width(26).height(26).color(ACCENT)
        if (this.message) {
          Text(this.message).fontSize(13).fontColor(MUTED).width('100%')
          Button('重试').backgroundColor(TOOLBAR).onClick(() => {
            if (this.shop) this.selectShop(this.shop);
            else this.openPicker();
          })
        } else if (!this.busy && (this.shop ? !this.choices.length : !this.shops.length)) {
          Text(this.shop ? '暂无可添加楼栋' : '暂无可用洗衣点').fontSize(14).fontColor(MUTED)
        }
        if (this.shop) {
          ForEach(this.choices, (item: LaundryBuilding) => {
            Button(this.added(item) ? item.building + ' · 已添加' : item.building)
              .width('100%').fontColor(ACCENT).backgroundColor(MINT).enabled(!this.busy && !this.added(item))
              .onClick(() => this.addBuilding(item))
          }, (item: LaundryBuilding) => laundryBuildingKey(item.shopId, item.building))
        } else {
          ForEach(this.shops, (item: LaundryShop) => {
            Button(item.name).width('100%').fontColor(ACCENT).backgroundColor(MINT)
              .enabled(!this.busy).onClick(() => this.selectShop(item))
          }, (item: LaundryShop) => item.id)
        }
      }.width('100%').padding(14).alignItems(HorizontalAlign.Start)
    }.width('100%').layoutWeight(1).align(Alignment.TopStart)
  }

  @Builder
  private board() {
    if (!this.favorites.buildings.length && !this.favorites.legacy.length) {
      Column({ space: 16 }) {
        if (this.busy) LoadingProgress().width(28).height(28).color(ACCENT)
        else {
          if (this.message) Text(this.message).fontSize(14).fontColor(MUTED).textAlign(TextAlign.Center)
          Text('还没有添加楼栋').fontSize(15).fontWeight(FontWeight.Medium).fontColor(MUTED)
          Button('添加楼栋').fontSize(16).fontWeight(FontWeight.Bold).height(48).width(124)
            .backgroundColor(TOOLBAR).borderRadius(10).onClick(() => this.openPicker())
        }
      }.width('100%').layoutWeight(1).justifyContent(FlexAlign.Center).padding(16)
    } else {
      Scroll() {
        Column({ space: 12 }) {
          if (this.message) Text(this.message).fontSize(13).fontColor(MUTED).width('100%')
          ForEach(this.favorites.buildings, (item: LaundryFavorite) => {
            this.buildingCard(item)
          }, (item: LaundryFavorite) => laundryBuildingKey(item.shopId, item.building))
          if (this.favorites.legacy.length) {
            Column({ space: 8 }) {
              Text('待匹配的旧关注').fontSize(15).fontWeight(FontWeight.Bold).width('100%')
              ForEach(this.favorites.legacy, (item: Washer) => {
                Row() {
                  Text(item.shopName + ' · ' + item.machineName).fontSize(13).layoutWeight(1)
                  Button('重试').fontColor(ACCENT).backgroundColor(MINT).height(30).enabled(!this.busy)
                    .onClick(() => this.refresh(item.shopId))
                }.width('100%')
              }, (item: Washer) => laundryBuildingKey(item.shopId, item.machineName))
            }.width('100%').padding(14).borderRadius(12).backgroundColor($r('sys.color.ohos_id_color_background'))
          }
          if (this.favorites.buildings.length) {
            Text('点击楼栋名称可移除该楼栋').fontSize(12).fontColor(MUTED).width('100%').textAlign(TextAlign.Center)
          }
        }.width('100%').padding(14).alignItems(HorizontalAlign.Start)
      }.width('100%').layoutWeight(1).align(Alignment.TopStart)
    }
  }

  build() {
    Column() {
      this.laundryHeader()
      if (this.picking) this.picker()
      else this.board()
    }.width('100%').height('100%').backgroundColor($r('sys.color.ohos_id_color_sub_background'))
  }
}
