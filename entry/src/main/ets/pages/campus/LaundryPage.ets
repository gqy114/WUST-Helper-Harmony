import { router } from '@kit.ArkUI';
import { CampusHomeApi, LaundryShop, Washer } from '../../net/CampusHomeApi';
import { CampusToolHeader } from '../../components/CampusToolHeader';
import { AppStorage } from '../../store/AppStorage';

const KEY: string = 'watchedLaundryMachines';
interface ShopOption { value: string; }

@Entry
@Component
struct LaundryPage {
  @State private shops: LaundryShop[] = [];
  @State private selected: number = -1;
  @State private available: string[] = [];
  @State private saved: Washer[] = [];
  @State private snapshots: Record<string, string[]> = {};
  @State private busy: boolean = false;
  @State private message: string = '';
  private sid: string = '';
  private epoch: number = -1;

  async aboutToAppear(): Promise<void> {
    const storage = AppStorage.getInstance();
    this.epoch = storage.getSessionEpoch();
    this.sid = await storage.getStudentId();
    if (this.sid && storage.isSessionCurrent(this.epoch)) {
      try {
        const items = JSON.parse(await storage.getSettingString(KEY + ':' + this.sid, '[]')) as Washer[];
        this.saved = Array.isArray(items) ? items : [];
      } catch {}
    }
    await this.refresh();
  }

  private async refresh(): Promise<void> {
    if (this.busy) return;
    this.busy = true;
    this.message = '';
    try {
      if (!this.shops.length) this.shops = await CampusHomeApi.shops();
      const shop = this.shops[this.selected];
      const ids = Array.from(new Set(this.saved.map((item: Washer) => item.shopId)));
      if (shop && !ids.includes(shop.id)) ids.push(shop.id);
      const result: Record<string, string[]> = {};
      let hasError = false;
      await Promise.all(ids.map(async (id: string): Promise<void> => {
        try { result[id] = await CampusHomeApi.machines(id); } catch { hasError = true; }
      }));
      this.snapshots = result;
      this.available = shop ? (result[shop.id] ?? []) : [];
      if (hasError) this.message = '部分楼栋查询失败，请刷新重试';
    } catch (e) {
      this.message = (e as Error).message || '洗衣机查询失败';
    } finally {
      this.busy = false;
    }
  }

  private async save(items: Washer[]): Promise<void> {
    const storage = AppStorage.getInstance();
    if (this.busy || !this.sid || !storage.isSessionCurrent(this.epoch)) return;
    this.busy = true;
    try {
      await storage.setSettingString(KEY + ':' + this.sid, JSON.stringify(items));
      if (storage.isSessionCurrent(this.epoch)) this.saved = items;
    } catch { this.message = '保存关注失败，请重试'; }
    finally { this.busy = false; }
  }

  private follow(name: string): void {
    const shop = this.shops[this.selected];
    if (!shop || this.saved.length >= 100 ||
      this.saved.some((item: Washer) => item.shopId === shop.id && item.machineName === name)) return;
    const next: Washer = { shopId: shop.id, shopName: shop.name, machineName: name };
    this.save([...this.saved, next]);
  }

  private state(item: Washer): string {
    const snapshot = this.snapshots[item.shopId];
    return snapshot ? (snapshot.includes(item.machineName) ? '空闲' : '当前未空闲') : '状态未知';
  }

  private shopOptions(): ShopOption[] {
    return this.shops.map((shop: LaundryShop): ShopOption => ({ value: shop.name }));
  }

  build() {
    Column() {
      CampusToolHeader({ title: '洗衣机', accent: '#428C9B', back: () => router.back(), refresh: () => { this.refresh(); } })
      Scroll() {
        Column({ space: 12 }) {
          if (this.shops.length) {
            Select(this.shopOptions())
              .value(this.shops[this.selected]?.name ?? '选择楼栋').selected(this.selected).enabled(!this.busy)
              .onSelect((index: number) => { this.selected = index; this.available = []; this.refresh(); })
          }
          if (this.busy) LoadingProgress().width(32).height(32)
          if (this.message) Text(this.message).fontSize(14)
          if (this.selected >= 0) {
            Text('当前空闲').fontWeight(FontWeight.Bold).width('100%')
            if (!this.busy && !this.message && !this.available.length) Text('此楼栋暂无空闲洗衣机')
            ForEach(this.available, (name: string) => {
              Row() {
                Text(name).layoutWeight(1)
                Button('关注').backgroundColor('#428C9B').enabled(!this.busy).onClick(() => this.follow(name))
              }.width('100%').padding(12)
            }, (name: string) => name)
          }
          Text('关注的洗衣机').fontWeight(FontWeight.Bold).width('100%')
          if (!this.saved.length) Text('可从空闲列表添加关注，之后刷新查看状态。').fontSize(14)
          ForEach(this.saved, (item: Washer) => {
            Row() {
              Column({ space: 4 }) {
                Text(item.machineName).fontWeight(FontWeight.Bold)
                Text(item.shopName + ' · ' + this.state(item)).fontSize(13)
              }.layoutWeight(1).alignItems(HorizontalAlign.Start)
              Button('取消关注').enabled(!this.busy).onClick(() => this.save(this.saved.filter(
                (other: Washer) => other.shopId !== item.shopId || other.machineName !== item.machineName)))
            }.width('100%').padding(12).borderRadius(12)
              .backgroundColor($r('sys.color.ohos_id_color_background'))
          }, (item: Washer) => item.shopId + ':' + item.machineName + ':' + this.state(item))
        }.width('100%').padding(16)
      }.layoutWeight(1).width('100%')
    }.width('100%').height('100%').backgroundColor($r('sys.color.ohos_id_color_sub_background'))
  }
}
