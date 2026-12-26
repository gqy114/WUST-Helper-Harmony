import { promptAction } from '@kit.ArkUI';
import { CampusHomeApi, LaundryBuilding, LaundryShop, Washer } from '../../net/CampusHomeApi';
import { LaundryFavorite, LaundryFavorites, isLaundryEndpointUnsupported, laundryBuildingKey, migrateLaundryFavorites,
  removeLegacyFavorite, syncLaundryFallback } from '../../model/LaundryFavorites';
import { RouterUtil } from '../../utils/RouterUtil';
import { AppStorage } from '../../store/AppStorage';

const BUILDINGS_KEY: string = 'watchedLaundryBuildings';
const LEGACY_KEY: string = 'watchedLaundryMachines';
const ACCENT: string = '#12A46B';
const TOOLBAR: string = '#1BBF86';
const MINT: string = '#E6F5EE';
const MUTED: Resource = $r('sys.color.ohos_id_color_text_secondary');
const PAGE_BG: string = '#F5F5F5';
const CARD_BG: string = '#FFFFFF';
const TITLE_TEXT: string = '#222222';
const MUTED_TEXT: string = '#8C8C8C';
const BUSY_BG: string = '#F0F0F0';
const BUSY_TEXT: string = '#666666';
const CANCEL_BG: string = '#F26B5B';
const NEXT_BG: string = '#58C232';

interface ShopSnapshot {
  shopId: string;
  buildings: LaundryBuilding[];
}

interface ShopOption {
  value: string;
}

interface ShopGroup {
  shopId: string;
  shopName: string;
  items: LaundryFavorite[];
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
  @State private pickedShopId: string = '';
  @State private pickedBuilding: string = '';
  @State private message: string = '';
  /** 楼栋接口不可用时回退到旧版「按洗衣机关注」。 */
  @State private legacyMode: boolean = false;
  @State private legacySelected: number = -1;
  @State private legacyAvailable: string[] = [];
  @State private legacySaved: Washer[] = [];
  @State private legacySnapshots: Record<string, string[]> = {};
  private sid: string = '';
  private epoch: number = -1;
  private alive: boolean = true;
  private pendingShops: string[] = [];
  private legacyLoading: boolean = false;

  aboutToAppear(): void {
    this.alive = true;
    this.load();
  }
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
        if (Array.isArray(saved.buildings) && Array.isArray(saved.legacy)) {
          this.favorites = saved;
          if (!Array.isArray(saved.fallback)) {
            const legacyRaw = await storage.getSettingString(LEGACY_KEY + ':' + this.sid, '');
            if (legacyRaw === '[]' && this.current()) {
              await this.persist(syncLaundryFallback(saved, saved.legacy, []));
            }
          }
        }
      } else if (this.current()) {
        const previous = JSON.parse(await storage.getSettingString(LEGACY_KEY + ':' + this.sid, '[]')) as Washer[];
        if (this.current() && Array.isArray(previous)) this.favorites = { buildings: [], legacy: previous };
      }
    } catch {
      this.message = '楼栋记录读取失败';
    } finally {
      this.busy = false;
    }
    if (!this.current() || this.legacyMode) return;
    const ids = new Set(this.favorites.buildings.map((item: LaundryFavorite) => item.shopId)
      .concat(this.favorites.legacy.map((item: Washer) => item.shopId)));
    const list: string[] = [];
    ids.forEach((id: string) => list.push(id));
    for (let index = 0; index < list.length; index++) {
      if (this.picking || this.busy || this.legacyMode || !this.current()) {
        // 用户中途打开了选择器：记下剩余洗衣点，等回到看板再补刷。
        this.pendingShops = list.slice(index);
        break;
      }
      await this.refresh(list[index]);
    }
  }

  /** 依次补刷被用户操作打断的洗衣点。 */
  private async drainPending(): Promise<void> {
    while (this.pendingShops.length > 0 && !this.picking && !this.busy && !this.legacyMode && this.current()) {
      const next: string = this.pendingShops[0];
      this.pendingShops = this.pendingShops.slice(1);
      await this.refresh(next);
    }
  }

  private fallbackToLegacy(error: Error | string | undefined): boolean {
    if (!isLaundryEndpointUnsupported(error)) return false;
    this.legacyMode = true;
    this.picking = false;
    this.shop = undefined;
    this.message = '';
    return true;
  }

  /** 旧版按机器关注：从原偏好读取并刷新空闲名单。 */
  private async loadLegacy(): Promise<void> {
    if (this.legacyLoading || !this.current()) return;
    this.legacyLoading = true;
    try {
      let items = this.favorites.fallback;
      if (!Array.isArray(items)) {
        const raw = await AppStorage.getInstance().getSettingString(LEGACY_KEY + ':' + this.sid, '');
        if (raw) {
          const stored = JSON.parse(raw) as Washer[];
          if (!Array.isArray(stored)) throw new Error('关注记录无效');
          items = stored;
        } else {
          items = this.favorites.legacy;
        }
      }
      if (!this.current()) return;
      this.legacySaved = items.filter((item: Washer) =>
        !(this.favorites.removedLegacy ?? []).includes(laundryBuildingKey(item.shopId, item.machineName)));
      await this.refreshLegacy();
    } catch {
      if (this.current()) this.message = '关注记录读取失败，请重试';
    } finally {
      this.legacyLoading = false;
    }
  }

  private async refreshLegacy(): Promise<void> {
    if (this.busy || !this.current()) return;
    this.busy = true;
    this.message = '';
    try {
      if (!this.shops.length) this.shops = await CampusHomeApi.shops();
      if (!this.current()) return;
      const shop = this.legacySelected >= 0 ? this.shops[this.legacySelected] : undefined;
      const ids = Array.from(new Set(this.legacySaved.map((item: Washer) => item.shopId)));
      if (shop && !ids.includes(shop.id)) ids.push(shop.id);
      const result: Record<string, string[]> = {};
      let hasError = false;
      await Promise.all(ids.map(async (id: string): Promise<void> => {
        try {
        const machines = await CampusHomeApi.machines(id);
        // 后端异常时可能返回对象/空值；非法结构按空列表处理，避免 legacyState 的 includes 抛错。
        result[id] = Array.isArray(machines)
          ? machines.filter((name: string): boolean => typeof name === 'string') : [];
      } catch { hasError = true; }
      }));
      if (!this.current()) return;
      this.legacySnapshots = result;
      this.legacyAvailable = shop ? (result[shop.id] ?? []) : [];
      if (hasError) this.message = '部分楼栋查询失败，请刷新重试';
    } catch (error) {
      if (this.current()) this.message = (error as Error).message || '洗衣机查询失败';
    } finally {
      this.busy = false;
    }
  }

  private async saveLegacy(items: Washer[]): Promise<void> {
    if (this.busy || !this.current() || items.length > 100) return;
    this.busy = true;
    try {
      await this.persist(syncLaundryFallback(this.favorites, this.legacySaved, items));
      if (this.current()) this.legacySaved = items;
    } catch {
      if (this.current()) this.message = '保存关注失败，请重试';
    } finally {
      this.busy = false;
    }
  }

  private followLegacy(machineName: string): void {
    const shop = this.legacySelected >= 0 ? this.shops[this.legacySelected] : undefined;
    if (!shop || !this.current()) return;
    if (this.legacySaved.some((item: Washer) => item.shopId === shop.id && item.machineName === machineName)) return;
    this.saveLegacy(this.legacySaved.concat([{ shopId: shop.id, shopName: shop.name, machineName }]));
  }

  private legacyState(item: Washer): string {
    const snapshot = this.legacySnapshots[item.shopId];
    return snapshot ? (snapshot.includes(item.machineName) ? '空闲' : '当前未空闲') : '状态未知';
  }

  private async removeLegacy(item: Washer): Promise<void> {
    if (this.busy || !this.current()) return;
    this.busy = true;
    try {
      const result = await promptAction.showDialog({
        title: '取消关注',
        message: `确认取消关注“${item.shopName} · ${item.machineName}”？`,
        buttons: [{ text: '保留', color: '#666666' }, { text: '取消关注', color: ACCENT }],
      }).catch(() => undefined);
      if (result?.index !== 1 || !this.current()) return;
      const next = removeLegacyFavorite(this.favorites, item);
      if (next !== this.favorites) await this.persist(next);
    } catch {
      if (this.current()) this.message = '旧关注移除失败，请重试';
    } finally {
      this.busy = false;
    }
  }

  private async persist(next: LaundryFavorites): Promise<void> {
    if (!this.current()) throw new Error('账号已切换，请重新打开页面');
    await AppStorage.getInstance().setSettingString(BUILDINGS_KEY + ':' + this.sid, JSON.stringify(next));
    if (this.current()) this.favorites = next;
  }

  private async refresh(shopId: string): Promise<void> {
    if (this.busy || !this.current() || this.legacyMode) return;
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
      if (this.current() && !this.fallbackToLegacy(error as Error)) {
        this.failures = this.failures.filter((id: string) => id !== shopId).concat([shopId]);
        this.message = (error as Error).message || '楼栋状态刷新失败';
      }
    } finally {
      this.busy = false;
      this.refreshingShop = '';
      if (this.legacyMode && this.current()) this.loadLegacy();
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
    this.pickedShopId = '';
    this.pickedBuilding = '';
    this.message = '';
    if (this.shops.length) {
      this.pickedShopId = this.shops[0].id;
      return;
    }
    this.busy = true;
    try {
      const shops = await CampusHomeApi.shops();
      if (this.current()) {
        this.shops = shops;
        if (!this.pickedShopId && shops.length) this.pickedShopId = shops[0].id;
      }
    } catch (error) {
      if (this.current() && !this.fallbackToLegacy(error as Error)) {
        this.message = (error as Error).message || '洗衣点加载失败';
      }
    } finally {
      this.busy = false;
      if (this.legacyMode && this.current()) this.loadLegacy();
    }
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
      const first = buildings.find((row: LaundryBuilding) => !this.added(row));
      this.pickedBuilding = first ? first.building : '';
    } catch (error) {
      if (this.current() && !this.fallbackToLegacy(error as Error)) {
        this.message = (error as Error).message || '楼栋加载失败';
      }
    } finally {
      this.busy = false;
      if (this.legacyMode && this.current()) this.loadLegacy();
    }
  }

  private async addBuilding(item: LaundryBuilding): Promise<void> {
    if (this.busy || !this.current() || this.added(item)) return;
    this.message = '';
    this.busy = true;
    try {
      const next: LaundryFavorite = {
        shopId: item.shopId, shopName: item.shopName || this.shop?.name || '', building: item.building,
      };
      await this.persist({ buildings: this.favorites.buildings.concat([next]), legacy: this.favorites.legacy,
        removedLegacy: this.favorites.removedLegacy, fallback: this.favorites.fallback });
      if (this.current()) {
        this.picking = false;
        this.shop = undefined;
        this.pickedShopId = '';
        this.pickedBuilding = '';
      }
    } catch { this.message = '楼栋保存失败，请重试'; }
    finally { this.busy = false; }
    this.drainPending();
  }

  private nextStep(): void {
    if (this.busy || !this.current()) return;
    if (!this.shop) {
      const shop = this.shops.find((item: LaundryShop) => item.id === this.pickedShopId);
      if (shop) this.selectShop(shop);
      return;
    }
    const item = this.choices.find((row: LaundryBuilding) =>
      row.building === this.pickedBuilding && !this.added(row));
    if (item) this.addBuilding(item);
  }

  private nextEnabled(): boolean {
    if (this.busy || !this.current()) return false;
    if (!this.shop) return this.shops.some((item: LaundryShop) => item.id === this.pickedShopId);
    return this.choices.some((row: LaundryBuilding) => row.building === this.pickedBuilding && !this.added(row));
  }

  private cancelPicker(): void {
    if (this.busy) return;
    this.back();
  }

  private groups(): ShopGroup[] {
    const list: ShopGroup[] = [];
    this.favorites.buildings.forEach((item: LaundryFavorite) => {
      const group = list.find((entry: ShopGroup) => entry.shopId === item.shopId);
      if (group) group.items.push(item);
      else list.push({ shopId: item.shopId, shopName: item.shopName, items: [item] });
    });
    return list;
  }

  private groupAvailable(group: ShopGroup): number {
    return group.items.reduce((sum: number, item: LaundryFavorite) =>
      sum + (this.status(item)?.availableCount ?? 0), 0);
  }

  private groupTotal(group: ShopGroup): number {
    return group.items.reduce((sum: number, item: LaundryFavorite) =>
      sum + (this.status(item)?.totalCount ?? 0), 0);
  }

  private groupLoaded(group: ShopGroup): boolean {
    return group.items.some((item: LaundryFavorite) => !!this.status(item));
  }

  /** 还没有拿到状态的楼栋数量：用于区分“数据缺失”和“确实没设备”。 */
  private groupMissing(group: ShopGroup): number {
    return group.items.filter((item: LaundryFavorite) => !this.status(item)).length;
  }

  /**
   * 楼栋状态：未取到状态 → 状态未知；设备台数为 0 → 暂无设备；
   * 有空闲 → 空闲；否则使用中。不能把“暂无设备”也算成使用中。
   */
  private buildingState(item: LaundryFavorite): string {
    const status = this.status(item);
    if (!status) return '状态未知';
    if (status.totalCount <= 0) return '暂无设备';
    return status.availableCount > 0 ? '空闲' : '使用中';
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
        removedLegacy: this.favorites.removedLegacy,
        fallback: this.favorites.fallback,
      });
    } catch { this.message = '楼栋移除失败，请重试'; }
    finally { this.busy = false; }
  }

  private back(): void {
    if (this.picking) {
      this.message = '';
      if (this.shop) {
        this.shop = undefined;
        this.choices = [];
        this.pickedBuilding = '';
      } else {
        this.picking = false;
        this.pickedShopId = '';
        this.drainPending();
      }
    } else {
      RouterUtil.back();
    }
  }

  onBackPress(): boolean {
    if (this.picking) {
      this.back();
      return true;
    }
    if (RouterUtil.canGoBack()) return false;
    RouterUtil.back();
    return true;
  }

  @Builder
  private laundryHeader() {
    Row() {
      Row() {
        Image($r('app.media.ic_arrow_left')).width(24).height(24).fillColor(Color.White)
      }.width(44).height(48).justifyContent(FlexAlign.Center).accessibilityText('返回')
        .onClick(() => this.back())
      Text('洗衣机').fontSize(20).fontWeight(FontWeight.Bold).fontColor(Color.White).layoutWeight(1)
      if (this.legacyMode) {
        Row() {
          Image($r('app.media.refresh')).width(24).height(24).fillColor(Color.White)
        }.width(48).height(48).justifyContent(FlexAlign.Center).accessibilityText('刷新')
          .enabled(!this.busy).onClick(() => { this.refreshLegacy(); })
      } else {
        Text('+').fontSize(30).fontWeight(FontWeight.Regular).fontColor(Color.White)
          .textAlign(TextAlign.Center).width(48).height(48)
          .accessibilityText('添加楼栋').enabled(!this.busy).onClick(() => this.openPicker())
      }
    }.height(56).width('100%').padding({ left: 8, right: 8 }).backgroundColor(TOOLBAR)
  }

  @Builder
  private buildingChip(item: LaundryFavorite) {
    Row({ space: 6 }) {
      Circle().width(6).height(6).fill(this.buildingState(item) === '空闲' ? TOOLBAR :
        (this.buildingState(item) === '暂无设备' ? '#C0C0C0' : '#9A9A9A'))
      Text(item.building).fontSize(14).fontWeight(FontWeight.Medium)
        .fontColor(this.buildingState(item) === '空闲' ? ACCENT :
          (this.buildingState(item) === '状态未知' ? '#A8A8A8' : BUSY_TEXT))
        .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
      Text(this.buildingState(item)).fontSize(12).fontWeight(FontWeight.Medium)
        .fontColor(this.buildingState(item) === '空闲' ? ACCENT :
          (this.buildingState(item) === '状态未知' ? '#B0B0B0' : '#8A8A8A'))
    }.width('48.5%').height(42).padding({ left: 12, right: 10 }).borderRadius(8)
      .margin({ bottom: 8 })
      .backgroundColor(this.buildingState(item) === '空闲' ? MINT :
        (this.buildingState(item) === '状态未知' ? '#F7F7F7' : BUSY_BG))
      .accessibilityText(item.shopName + ' ' + item.building + '，点击移除')
      .onClick(() => this.remove(item))
  }

  @Builder
  private shopCard(group: ShopGroup) {
    Column({ space: 10 }) {
      Row({ space: 10 }) {
        Text(group.shopName).fontSize(17).fontWeight(FontWeight.Bold).fontColor(TITLE_TEXT)
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
        Button(this.refreshingShop === group.shopId ? '刷新中' : '刷新')
          .height(34).fontSize(14).fontWeight(FontWeight.Medium).fontColor(ACCENT)
          .backgroundColor(MINT).borderRadius(17).padding({ left: 16, right: 16 })
          .enabled(!this.busy).onClick(() => this.refresh(group.shopId))
      }.width('100%').alignItems(VerticalAlign.Center)
      if (this.groupLoaded(group)) {
        Row({ space: 8 }) {
          Text(`${this.groupAvailable(group)} 台空闲`).fontSize(12).fontWeight(FontWeight.Medium)
            .fontColor(ACCENT).padding({ left: 8, right: 8, top: 3, bottom: 3 })
            .borderRadius(10).backgroundColor(MINT)
          Text(this.groupMissing(group) > 0
            ? `共 ${this.groupTotal(group)} 台（${this.groupMissing(group)} 个楼栋未获取）`
            : `共 ${this.groupTotal(group)} 台`).fontSize(12).fontColor(MUTED_TEXT)
        }.width('100%')
      }
      if (this.failures.includes(group.shopId)) {
        Text('刷新失败，请重试').fontSize(12).fontColor(MUTED_TEXT).width('100%')
      }
      Divider().color('#EEEEEE')
      Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.SpaceBetween }) {
        ForEach(group.items, (item: LaundryFavorite) => {
          this.buildingChip(item)
        }, (item: LaundryFavorite) => laundryBuildingKey(item.shopId, item.building) + ':' + this.buildingState(item))
      }.width('100%')
      if (!this.groupLoaded(group) && !this.failures.includes(group.shopId)) {
        Text(this.refreshingShop === group.shopId ? '正在查询洗衣机状态…' : '暂无洗衣机状态')
          .fontSize(13).fontColor(MUTED_TEXT).width('100%')
      }
    }.width('100%').padding(16).borderRadius(12).alignItems(HorizontalAlign.Start).backgroundColor(CARD_BG)
  }

  @Builder
  private pickerDialog() {
    Stack() {
      Column().width('100%').height('100%').backgroundColor('rgba(0, 0, 0, 0.35)')
        .hitTestBehavior(HitTestMode.Block).onClick(() => {})
      Column() {
        Text(this.shop ? '选择楼栋' : '选择洗衣点')
          .fontSize(20).fontWeight(FontWeight.Bold).fontColor('#333333').textAlign(TextAlign.Center)
          .margin({ top: 26, bottom: 6 })
        if (this.busy) {
          LoadingProgress().width(30).height(30).color(TOOLBAR).margin({ top: 30, bottom: 30 })
        } else if (this.message) {
          Text(this.message).fontSize(14).fontColor(MUTED_TEXT).textAlign(TextAlign.Center)
            .padding({ left: 24, right: 24 }).margin({ top: 14 })
          Button('重试').height(38).fontSize(14).fontColor(Color.White).backgroundColor(TOOLBAR)
            .borderRadius(8).margin({ top: 14 }).onClick(() => {
              if (this.shop) this.selectShop(this.shop);
              else this.openPicker();
            })
        } else if (this.shop ? !this.choices.length : !this.shops.length) {
          Text(this.shop ? '暂无可添加楼栋' : '暂无可用洗衣点').fontSize(15).fontColor(MUTED_TEXT)
            .textAlign(TextAlign.Center).margin({ top: 30, bottom: 22 })
        } else if (this.shop) {
          Scroll() {
            Column() {
              ForEach(this.choices, (item: LaundryBuilding) => {
                Text(this.added(item) ? item.building + '（已添加）' : item.building)
                  .fontSize(17)
                  .fontWeight(this.pickedBuilding === item.building ? FontWeight.Bold : FontWeight.Medium)
                  .fontColor(this.pickedBuilding === item.building ? ACCENT : (this.added(item) ? '#C0C0C0' : '#8A8A8A'))
                  .textAlign(TextAlign.Center).width('100%')
                  .padding({ left: 20, right: 20, top: 11, bottom: 11 })
                  .enabled(!this.added(item))
                  .onClick(() => { if (!this.added(item)) this.pickedBuilding = item.building; })
              }, (item: LaundryBuilding) => laundryBuildingKey(item.shopId, item.building) + ':' +
                this.added(item) + ':' + (this.pickedBuilding === item.building))
            }.width('100%')
          }.width('100%').constraintSize({ maxHeight: 280 }).scrollBar(BarState.Off)
        } else {
          Scroll() {
            Column() {
              ForEach(this.shops, (item: LaundryShop) => {
                Text(item.name).fontSize(17)
                  .fontWeight(this.pickedShopId === item.id ? FontWeight.Bold : FontWeight.Medium)
                  .fontColor(this.pickedShopId === item.id ? ACCENT : '#8A8A8A')
                  .textAlign(TextAlign.Center).width('100%')
                  .padding({ left: 20, right: 20, top: 11, bottom: 11 })
                  .onClick(() => { this.pickedShopId = item.id; })
              }, (item: LaundryShop) => item.id + ':' + (this.pickedShopId === item.id))
            }.width('100%')
          }.width('100%').constraintSize({ maxHeight: 300 }).scrollBar(BarState.Off)
        }
        Row({ space: 20 }) {
          Button('取消').height(46).fontSize(17).fontWeight(FontWeight.Bold).fontColor(Color.White)
            .backgroundColor(CANCEL_BG).borderRadius(8).layoutWeight(1)
            .enabled(!this.busy)
            .onClick(() => this.cancelPicker())
          Button(this.shop ? '添加' : '下一步').height(46).fontSize(17).fontWeight(FontWeight.Bold)
            .fontColor(Color.White).backgroundColor(NEXT_BG).borderRadius(8).layoutWeight(1)
            .opacity(this.nextEnabled() ? 1 : 0.5).enabled(this.nextEnabled())
            .onClick(() => this.nextStep())
        }.width('100%').padding({ left: 24, right: 24, top: 22, bottom: 26 })
      }.width('86%').constraintSize({ maxWidth: 360 }).backgroundColor(CARD_BG).borderRadius(16)
    }.width('100%').height('100%').alignContent(Alignment.Center)
  }

  @Builder
  private legacyBoard() {
    Scroll() {
      Column({ space: 12 }) {
        Text('楼栋状态接口暂不可用，已切换为按洗衣机关注').fontSize(13).fontColor(MUTED_TEXT).width('100%')
        if (this.message) Text(this.message).fontSize(13).fontColor(MUTED_TEXT).width('100%')
        if (this.shops.length) {
          Select(this.shops.map((item: LaundryShop): ShopOption => ({ value: item.name })))
            .value(this.shops[this.legacySelected]?.name ?? '选择楼栋')
            .selected(this.legacySelected).enabled(!this.busy)
            .onSelect((index: number) => {
              this.legacySelected = index;
              this.legacyAvailable = [];
              this.refreshLegacy();
            })
        }
        if (this.busy) LoadingProgress().width(32).height(32).color(ACCENT)
        if (this.legacySaved.length) {
          Text('关注的洗衣机').fontWeight(FontWeight.Bold).width('100%')
          ForEach(this.legacySaved, (item: Washer) => {
            Row() {
              Column({ space: 4 }) {
                Text(item.machineName).fontWeight(FontWeight.Bold)
                Text(item.shopName + ' · ' + this.legacyState(item)).fontSize(13).fontColor(MUTED_TEXT)
              }.layoutWeight(1).alignItems(HorizontalAlign.Start)
              Button('取消关注').enabled(!this.busy).onClick(() => this.saveLegacy(this.legacySaved.filter(
                (other: Washer) => other.shopId !== item.shopId || other.machineName !== item.machineName)))
            }.width('100%').padding(12).borderRadius(12).backgroundColor(CARD_BG)
          }, (item: Washer) => item.shopId + ':' + item.machineName + ':' + this.legacyState(item))
        } else {
          Text('选择楼栋后可关注空闲洗衣机').fontSize(14).fontColor(MUTED_TEXT).width('100%')
        }
        if (this.legacySelected >= 0) {
          Text('当前空闲').fontWeight(FontWeight.Bold).width('100%')
          if (!this.busy && !this.message && !this.legacyAvailable.length) {
            Text('此楼栋暂无空闲洗衣机').fontSize(14).fontColor(MUTED_TEXT)
          }
          ForEach(this.legacyAvailable, (name: string) => {
            Row() {
              Text(name).fontSize(15).layoutWeight(1)
              Button('关注').fontSize(14).fontColor(Color.White).backgroundColor(TOOLBAR)
                .enabled(!this.busy).onClick(() => this.followLegacy(name))
            }.width('100%').padding(12).borderRadius(12).backgroundColor(CARD_BG)
          }, (name: string) => name)
        }
      }.width('100%').padding(16).alignItems(HorizontalAlign.Start)
    }.width('100%').layoutWeight(1).align(Alignment.TopStart)
  }

  @Builder
  private board() {
    if (!this.favorites.buildings.length && !this.favorites.legacy.length) {
      Column({ space: 18 }) {
        if (this.busy) LoadingProgress().width(28).height(28).color(TOOLBAR)
        else {
          if (this.message) Text(this.message).fontSize(14).fontColor(MUTED_TEXT).textAlign(TextAlign.Center)
          Text('还没有添加楼栋').fontSize(16).fontColor('#757575')
          Button('添加楼栋').fontSize(17).fontWeight(FontWeight.Bold).fontColor(Color.White)
            .height(48).width(132).backgroundColor(TOOLBAR).borderRadius(10)
            .onClick(() => this.openPicker())
        }
      }.width('100%').layoutWeight(1).justifyContent(FlexAlign.Center).padding(16)
    } else {
      Scroll() {
        Column({ space: 12 }) {
          if (this.message) Text(this.message).fontSize(13).fontColor(MUTED_TEXT).width('100%')
          ForEach(this.groups(), (group: ShopGroup) => {
            this.shopCard(group)
          }, (group: ShopGroup) => group.shopId + ':' +
            group.items.map((item: LaundryFavorite) => item.building + '=' + this.buildingState(item)).join(','))
          if (this.favorites.legacy.length) {
            Column({ space: 8 }) {
              Text('待匹配的旧关注').fontSize(15).fontWeight(FontWeight.Bold).width('100%')
              ForEach(this.favorites.legacy, (item: Washer) => {
                Row({ space: 8 }) {
                  Text(item.shopName + ' · ' + item.machineName).fontSize(13).layoutWeight(1)
                  Button('重试').fontColor(ACCENT).backgroundColor(MINT).height(30).enabled(!this.busy)
                    .onClick(() => this.refresh(item.shopId))
                  Button('取消关注').fontColor(MUTED_TEXT).backgroundColor(BUSY_BG).height(30).enabled(!this.busy)
                    .onClick(() => this.removeLegacy(item))
                }.width('100%')
              }, (item: Washer) => laundryBuildingKey(item.shopId, item.machineName))
            }.width('100%').padding(14).borderRadius(12).backgroundColor(CARD_BG)
          }
          if (this.favorites.buildings.length) {
            Text('点击楼栋名称可移除该楼栋').fontSize(12).fontColor(MUTED_TEXT).width('100%').textAlign(TextAlign.Center)
          }
        }.width('100%').padding(14).alignItems(HorizontalAlign.Start)
      }.width('100%').layoutWeight(1).align(Alignment.TopStart)
    }
  }

  build() {
    Stack() {
      Column() {
        this.laundryHeader()
        if (this.legacyMode) this.legacyBoard()
        else this.board()
      }.width('100%').height('100%').backgroundColor(PAGE_BG)
      if (this.picking && !this.legacyMode) this.pickerDialog()
    }.width('100%').height('100%')
  }
}
