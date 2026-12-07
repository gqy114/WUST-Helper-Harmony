import { router } from '@kit.ArkUI';
import { HotFeatureTopBar } from '../../components/HotFeatureTopBar';
import { LibraryApi, LibraryBook, libraryBibId, libraryCoverUrl, libraryHoldings, libraryPlainText } from '../../net/LibraryApi';

@Component
struct CatalogBookRow {
  book: LibraryBook = {};
  @State private cover: string = '';

  aboutToAppear(): void {
    this.cover = libraryCoverUrl(this.book.imgUrl || this.book.thumb || '');
    if (!this.cover && this.book.isbn) {
      LibraryApi.cover(this.book.isbn).then(value => { this.cover = value; }).catch(() => {});
    }
  }

  private location(): string {
    const places = libraryHoldings(this.book.holdings)
      .map(row => [row.locationName || row.location, row.shelfMark].filter(value => !!value).join(' / '))
      .filter(value => !!value);
    return Array.from(new Set(places)).join(' · ');
  }

  build() {
    Row({ space: 14 }) {
      Image(this.cover || $r('app.media.library_catalog'))
        .width(54).height(74).objectFit(ImageFit.Contain).borderRadius(6)
        .alt($r('app.media.library_catalog'))
      Column({ space: 4 }) {
        Text(libraryPlainText(this.book.title || '未命名图书')).fontSize(16).fontWeight(FontWeight.Medium)
          .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
        Text([this.book.author, this.book.publisher].filter(value => !!value).join(' · '))
          .fontSize(13).fontColor('#666666').maxLines(2)
        Text('馆藏 ' + (this.book.allNum ?? this.book.itemCount ?? 0) +
          ' 册 · 可借 ' + (this.book.remainNum ?? this.book.circCount ?? 0) + ' 册')
          .fontSize(12).fontColor('#187453')
        if (this.location()) {
          Text(this.location()).fontSize(12).fontColor('#666666').maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
      }.alignItems(HorizontalAlign.Start).layoutWeight(1)
    }
    .width('100%').padding(14).backgroundColor(Color.White).borderRadius(12)
  }
}

@Entry
@Component
struct LibraryCatalogPage {
  @State private input: string = '';
  @State private query: string = '';
  @State private books: LibraryBook[] = [];
  @State private terms: string[] = [];
  @State private page: number = 0;
  @State private loading: boolean = false;
  @State private more: boolean = false;
  @State private error: string = '';
  private generation: number = 0;

  aboutToAppear(): void {
    LibraryApi.topSearch().then(terms => { this.terms = terms; }).catch(() => {});
    this.loadRecommendations();
  }

  aboutToDisappear(): void { this.generation++; }

  private async loadRecommendations(): Promise<void> {
    const generation = ++this.generation;
    this.loading = true;
    try {
      const books = await LibraryApi.hotBooks();
      if (this.generation === generation) this.books = books;
    } catch {
      // 推荐暂不可用时仍可正常搜索。
    } finally {
      if (this.generation === generation) this.loading = false;
    }
  }

  private submit(keyword: string): void {
    const value = keyword.trim();
    if (!value) return;
    this.getUIContext().getFocusController().clearFocus();
    this.input = value;
    this.query = value;
    this.page = 0;
    this.books = [];
    this.more = false;
    this.load(value, 1);
  }

  private async load(keyword: string, page: number): Promise<void> {
    const generation = ++this.generation;
    this.loading = true;
    this.error = '';
    try {
      const result = await LibraryApi.search(keyword, page);
      if (generation !== this.generation) return;
      this.books = page === 1 ? result.books : this.books.concat(result.books);
      this.page = page;
      this.more = result.hasMore;
    } catch {
      if (generation === this.generation) this.error = '馆藏查询失败，点击重试';
    } finally {
      if (generation === this.generation) this.loading = false;
    }
  }

  build() {
    Column() {
      HotFeatureTopBar({ title: '馆藏查询', actionVisible: false })
      Row({ space: 10 }) {
        TextInput({ placeholder: '输入书名、作者或 ISBN', text: this.input })
          .layoutWeight(1).enterKeyType(EnterKeyType.Search)
          .onChange(value => { this.input = value; }).onSubmit(() => this.submit(this.input))
        Button({ type: ButtonType.Circle }) {
          Image($r('app.media.search')).width(22).height(22).fillColor('#187453')
        }
        .width(44).height(44).backgroundColor('#E4F5ED')
        .accessibilityText('搜索').onClick(() => this.submit(this.input))
      }.padding({ left: 16, right: 20, top: 12, bottom: 8 }).width('100%')

      List({ space: 10 }) {
        if (!this.query && this.terms.length > 0) {
          ListItem() {
            Flex({ wrap: FlexWrap.Wrap }) {
              ForEach(this.terms, (term: string) => {
                Button(term, { type: ButtonType.Capsule }).fontSize(13)
                  .backgroundColor('#E4F5ED').fontColor('#187453')
                  .margin({ right: 8, bottom: 6 }).onClick(() => this.submit(term))
              }, (term: string) => term)
            }.width('100%')
          }
        }
        if (!this.query && this.books.length > 0) {
          ListItem() { Text('热门图书').fontSize(16).fontWeight(FontWeight.Medium) }
        }
        ForEach(this.books, (book: LibraryBook) => {
          ListItem() {
            CatalogBookRow({ book }).onClick(() => {
              router.pushUrl({ url: 'pages/library/LibraryBookDetailPage', params: { book } });
            })
          }
        }, (book: LibraryBook, index: number) => libraryBibId(book) + ':' + index)
        if (this.loading) {
          ListItem() { Text('加载中…').width('100%').textAlign(TextAlign.Center).padding(12) }
        } else if (this.error) {
          ListItem() { Button(this.error).width('100%').onClick(() => this.load(this.query, this.page + 1)) }
        } else if (this.query && this.books.length === 0) {
          ListItem() { Text('没有找到相关图书').width('100%').textAlign(TextAlign.Center).padding(24) }
        } else if (this.more) {
          ListItem() { Button('加载更多').width('100%').onClick(() => this.load(this.query, this.page + 1)) }
        }
      }.width('100%').layoutWeight(1).padding({ left: 16, right: 16, top: 6, bottom: 16 })
    }.width('100%').height('100%').backgroundColor('#F6F6F6')
  }
}
