import router from '@ohos.router';
import { promptAction } from '@kit.ArkUI';
import { http } from '@kit.NetworkKit';
import { image } from '@kit.ImageKit';
import { HttpRequest } from '../../net/HttpRequest';

interface CalendarResponse { code?: number; data?: string; message?: string; }
interface CalendarImage { pixelMap: image.PixelMap; ratio: number; }

const MAX_CALENDAR_WIDTH: number = 2048;

@Entry @Component
struct SchoolCalendarPage {
  @State private calendarUrl: string = '';
  @State private calendarPixelMap: image.PixelMap | undefined = undefined;
  @State private imageAspectRatio: number = 0;
  @State private loading: boolean = true;
  @State private failed: boolean = false;
  private loadGeneration: number = 0;
  private imageGeneration: number = -1;
  private isPageActive: boolean = true;

  aboutToAppear(): void {
    this.isPageActive = true;
    this.loadCalendar();
  }

  aboutToDisappear(): void {
    this.isPageActive = false;
    this.loadGeneration++;
    this.releasePixelMap();
  }

  private releasePixelMap(): void {
    this.imageGeneration = -1;
    const pm = this.calendarPixelMap;
    this.calendarPixelMap = undefined;
    if (pm) {
      try { pm.release(); } catch {}
    }
  }

  private async fetchCalendarPixelMap(url: string): Promise<CalendarImage | undefined> {
    let request: http.HttpRequest | undefined = undefined;
    try {
      request = http.createHttp();
      const response = await request.request(url, {
        method: http.RequestMethod.GET,
        expectDataType: http.HttpDataType.ARRAY_BUFFER,
        connectTimeout: 15000,
        readTimeout: 30000,
        usingCache: true
      });
      if (response.responseCode < 200 || response.responseCode >= 300) return undefined;
      const body = response.result as ArrayBuffer;
      if (!body || body.byteLength === 0) return undefined;
      const source = image.createImageSource(body);
      try {
        const size = (await source.getImageInfo()).size;
        if (size.width <= 0 || size.height <= 0) return undefined;
        const scale = Math.min(1, MAX_CALENDAR_WIDTH / size.width);
        const pixelMap = await source.createPixelMap({
          desiredSize: {
            width: Math.max(1, Math.round(size.width * scale)),
            height: Math.max(1, Math.round(size.height * scale))
          }
        });
        return { pixelMap, ratio: size.width / size.height };
      } finally {
        source.release();
      }
    } catch {
      return undefined;
    } finally {
      if (request) request.destroy();
    }
  }

  private async loadCalendar(): Promise<void> {
    const gen = ++this.loadGeneration;
    this.loading = true;
    this.failed = false;
    this.releasePixelMap();
    try {
      const result = await HttpRequest.get<CalendarResponse>('https://www.lyzyy.love/admin/common/getCalendar');
      if (!this.isPageActive || gen !== this.loadGeneration) return;
      if ((result.data?.code === 200 || result.data?.code === 0) && result.data?.data) {
        const url = result.data.data;
        const decoded = await this.fetchCalendarPixelMap(url);
        if (!this.isPageActive || gen !== this.loadGeneration) {
          decoded?.pixelMap.release();
          return;
        }
        if (!decoded) {
          this.failed = true;
        } else {
          this.calendarUrl = url;
          this.imageAspectRatio = decoded.ratio;
          this.imageGeneration = gen;
          this.calendarPixelMap = decoded.pixelMap;
        }
      } else {
        this.failed = true;
      }
    } catch {
      if (this.isPageActive && gen === this.loadGeneration) {
        this.failed = true;
      }
    } finally {
      if (this.isPageActive && gen === this.loadGeneration) {
        this.loading = false;
      }
    }
  }

  private calendarImageComplete(generation: number): () => void {
    return () => {
      if (this.isPageActive && generation === this.loadGeneration && generation === this.imageGeneration) {
        promptAction.showToast({ message: '校历加载完成', duration: 800 });
      }
    };
  }

  private calendarImageError(generation: number): () => void {
    return () => {
      if (!this.isPageActive || generation !== this.loadGeneration || generation !== this.imageGeneration) return;
      this.releasePixelMap();
      this.failed = true;
    };
  }

  build() {
    Column() {
      Row() { Text('‹').fontSize(42).width(48).textAlign(TextAlign.Center).onClick(() => router.back()); Text('学校校历').fontSize(26).fontWeight(FontWeight.Bold).margin({ left: 12 }); Blank().layoutWeight(1); Text('刷新').fontSize(17).fontColor('#20B984').onClick(() => this.loadCalendar()); }.width('100%').height(76).padding({ left: 14, right: 20 }).backgroundColor(Color.White);
      if (this.loading) {
        Column() {
          LoadingProgress().width(40).height(40).color('#20B984');
          Text('正在加载校历…').fontSize(14).fontColor('#999999').margin({ top: 12 });
        }.layoutWeight(1).width('100%').justifyContent(FlexAlign.Center).alignItems(HorizontalAlign.Center);
      } else if (this.failed || !this.calendarPixelMap) {
        Column() {
          Text('校历加载失败').fontSize(18).fontColor('#666666');
          Text('请检查网络后重试').fontSize(14).fontColor('#AAAAAA').margin({ top: 8 });
          Button('重新加载').backgroundColor('#1EC98D').fontColor(Color.White).margin({ top: 18 }).onClick(() => this.loadCalendar());
        }.layoutWeight(1).width('100%').justifyContent(FlexAlign.Center).alignItems(HorizontalAlign.Center);
      } else {
        Scroll() {
          Column() {
            Image(this.calendarPixelMap)
              .width('100%')
              .aspectRatio(this.imageAspectRatio > 0 ? this.imageAspectRatio : 0.7)
              .objectFit(ImageFit.Contain)
              .onComplete(this.calendarImageComplete(this.imageGeneration))
              .onError(this.calendarImageError(this.imageGeneration));
          }.width('100%').padding(12);
        }.width('100%').layoutWeight(1).scrollBar(BarState.Auto).align(Alignment.TopStart);
      }
    }.width('100%').height('100%').backgroundColor('#F5F6F8');
  }
}
