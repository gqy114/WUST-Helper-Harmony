import { HotFeatureTopBar } from '../../components/HotFeatureTopBar';
import { LibraryLoanItem } from '../../components/library/LibraryLoanItem';
import { LibraryLoanItem as Loan } from '../../model/LibraryLoanModel';
import { LibraryApi, librarySuccess } from '../../net/LibraryApi';
import { LibraryLoanActions } from './LibraryLoanActions';

const PAGE_SIZE: number = 20;

@Entry
@Component
struct LibraryHistoryPage {
  @State private loans: Loan[] = [];
  @State private loading: boolean = false;
  @State private more: boolean = false;
  @State private error: string = '';
  private page: number = 0;
  private generation: number = 0;
  private failedPage: number = 1;

  aboutToAppear(): void { this.load(1); }
  aboutToDisappear(): void { this.generation++; }

  private async load(page: number): Promise<void> {
    if (this.loading) return;
    this.loading = true;
    this.error = '';
    const generation = ++this.generation;
    const result = await LibraryApi.getHistory(page, PAGE_SIZE);
    if (this.generation !== generation) return;
    this.loading = false;
    if (!librarySuccess(result.code)) {
      this.failedPage = page;
      this.error = result.msg || '借阅历史加载失败';
      if (result.msg.includes('账号已切换')) {
        this.page = 0;
        this.failedPage = 1;
        this.loans = [];
        this.more = false;
      }
      return;
    }
    this.loans = page === 1 ? result.data : this.loans.concat(result.data);
    this.page = page;
    this.more = result.data.length === PAGE_SIZE;
  }

  build() {
    Column() {
      HotFeatureTopBar({ title: '借阅历史', onAction: () => this.load(1) })
      List({ space: 10 }) {
        ForEach(this.loans, (loan: Loan) => {
          ListItem() { LibraryLoanItem({ loan: loan }).onClick(() => LibraryLoanActions.openDetail(loan)) }
        }, (loan: Loan, index: number) => loan.barCode + ':' + index)
        if (this.loading) {
          ListItem() { Text('加载中…').width('100%').textAlign(TextAlign.Center).padding(12) }
        } else if (this.error) {
          ListItem() { Button(this.error + '，重试').width('100%').onClick(() => this.load(this.failedPage)) }
        } else if (this.loans.length === 0) {
          ListItem() { Text('暂无借阅历史').width('100%').textAlign(TextAlign.Center).padding(24) }
        } else if (this.more) {
          ListItem() { Button('加载更多').width('100%').onClick(() => this.load(this.page + 1)) }
        }
      }.width('100%').layoutWeight(1).padding(16)
    }.width('100%').height('100%').backgroundColor('#F6F6F6')
  }
}
