import { router, promptAction } from '@kit.ArkUI';
import { HotFeatureTopBar } from '../../components/HotFeatureTopBar';
import { LibraryApi, LibraryBook, LibraryBookDetail, LibraryHolding, libraryBibId, libraryCoverUrl } from '../../net/LibraryApi';
import { LibraryFavorites, LibraryFavorite } from '../../store/LibraryFavorites';

interface DetailParams { book?: LibraryBook; }

@Entry
@Component
struct LibraryBookDetailPage {
  @State private info: LibraryBookDetail = {};
  @State private cover: string = '';
  @State private loading: boolean = true;
  @State private error: string = '';
  @State private saved: boolean = false;
  @State private saving: boolean = false;
  private book: LibraryBook = {};
  private favorites: LibraryFavorites = LibraryFavorites.getInstance();
  private active: boolean = false;

  aboutToAppear(): void {
    this.active = true;
    this.book = (router.getParams() as DetailParams)?.book ?? {};
    this.load();
  }

  aboutToDisappear(): void { this.active = false; }

  private favoriteId(): string {
    const isbn = (this.book.isbn || this.info.isbn || '').match(/[0-9Xx-]{10,}/)?.[0].replace(/-/g, '') || '';
    const bib = this.info.bibId || libraryBibId(this.book) || String(this.book.bibNo ?? '');
    return isbn ? 'isbn:' + isbn.toUpperCase() : bib ? 'bib:' + bib : '';
  }

  private async load(): Promise<void> {
    this.loading = true;
    this.error = '';
    try {
      const info = await LibraryApi.detail(this.book);
      if (!this.active) return;
      this.info = info;
      this.cover = info.imgUrl || libraryCoverUrl(this.book.imgUrl || this.book.thumb || '');
      if (!this.cover && this.book.isbn) {
        LibraryApi.cover(this.book.isbn).then(value => {
          if (this.active) this.cover = value;
        }).catch(() => {});
      }
      await this.favorites.list();
      if (this.active) this.saved = this.favorites.has('book', this.favoriteId());
    } catch {
      if (this.active) this.error = '图书详情加载失败';
    } finally {
      if (this.active) this.loading = false;
    }
  }

  private async toggleFavorite(): Promise<void> {
    const id = this.favoriteId();
    if (!id || this.saving) return;
    this.saving = true;
    try {
      const favorite: LibraryFavorite = {
        kind: 'book', id, title: this.info.title || this.book.title || '图书', link: '', tag: '图书',
        bibId: this.info.bibId || libraryBibId(this.book), bibNo: String(this.book.bibNo ?? ''),
        isbn: this.book.isbn || this.info.isbn,
      };
      const saved = await this.favorites.toggle(favorite);
      if (this.active) this.saved = saved;
    } catch {
      promptAction.showToast({ message: '收藏失败，请重试' });
    } finally {
      this.saving = false;
    }
  }

  @Builder
  private field(label: string, value: string) {
    if (value) {
      Column({ space: 5 }) {
        Text(label).fontSize(13).fontColor('#666666')
        Text(value).fontSize(15).fontColor('#333333')
      }.width('100%').alignItems(HorizontalAlign.Start)
    }
  }

  build() {
    Column() {
      HotFeatureTopBar({ title: '图书详情', actionVisible: false })
      Scroll() {
        Column({ space: 12 }) {
          Column({ space: 10 }) {
            Image(this.cover || $r('app.media.library_catalog')).width(88).height(120).objectFit(ImageFit.Contain)
              .alt($r('app.media.library_catalog'))
            Text(this.info.title || this.book.title || '图书详情').fontSize(21).fontWeight(FontWeight.Bold)
              .textAlign(TextAlign.Center)
            if (!this.loading && this.favoriteId()) {
              Button(this.saved ? '已收藏' : '收藏图书').backgroundColor('#187453')
                .enabled(!this.saving).onClick(() => this.toggleFavorite())
            }
          }.width('100%').padding(18).backgroundColor(Color.White).borderRadius(12)
          if (this.loading) {
            LoadingProgress().width(32).height(32)
          } else if (this.error) {
            Button(this.error + '，重试').onClick(() => this.load())
          }
          Column({ space: 12 }) {
            this.field('题名与责任者', this.info.bookNameAndAuth || this.book.author || '')
            this.field('出版发行', this.info.publisher || this.book.publisher || '')
            this.field('ISBN', this.info.isbn || this.book.isbn || '')
            this.field('简介', this.info.introduction || '')
          }.width('100%').padding(16).backgroundColor(Color.White).borderRadius(12)
          if (!this.loading && !this.error) {
            Column({ space: 12 }) {
              Text('馆藏信息').fontSize(17).fontWeight(FontWeight.Medium)
              if (!this.info.list?.length) {
                Text('暂无馆藏明细').fontSize(14).fontColor('#666666')
              }
              ForEach(this.info.list || [], (row: LibraryHolding) => {
                Column({ space: 5 }) {
                  Text([row.locationName || row.location, row.shelfMark].filter(value => !!value).join(' / ') || '馆藏地未知')
                    .fontSize(15).fontWeight(FontWeight.Medium)
                  Text([row.callNo, row.barCode, row.status].filter(value => !!value).join(' · '))
                    .fontSize(13).fontColor('#666666')
                  Divider().color('#EEEEEE')
                }.width('100%').alignItems(HorizontalAlign.Start)
              }, (row: LibraryHolding, index: number) => (row.barCode || '') + ':' + index)
            }.width('100%').padding(16).alignItems(HorizontalAlign.Start).backgroundColor(Color.White).borderRadius(12)
          }
        }.width('100%').padding(16)
      }.width('100%').layoutWeight(1)
    }.width('100%').height('100%').backgroundColor('#F6F6F6')
  }
}
