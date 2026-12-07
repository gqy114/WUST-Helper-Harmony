import { router } from '@kit.ArkUI';
import { LibraryApi, librarySuccess } from '../../net/LibraryApi';
import { LibraryLoanItem as Loan } from '../../model/LibraryLoanModel';
import { LibraryLoanItem } from '../../components/library/LibraryLoanItem';
import { LibraryEmpty } from '../../components/library/LibraryEmpty';
import { LibraryLoanActions } from './LibraryLoanActions';

@Entry
@Component
struct LibraryBorrowingPage {
  @State private loans: Loan[] = [];
  @State private loading: boolean = true;
  @State private error: string = '';

  private loanActionPending: boolean = false;
  private loadGeneration: number = 0;

  aboutToAppear(): void { this.load(); }
  aboutToDisappear(): void { this.loadGeneration++; }

  private async openLoan(loan: Loan): Promise<void> {
    if (this.loanActionPending) return;
    this.loanActionPending = true;
    try {
      await LibraryLoanActions.open(loan, () => this.load());
    } finally {
      this.loanActionPending = false;
    }
  }

  private async load(): Promise<void> {
    const generation = ++this.loadGeneration;
    this.loading = true;
    this.error = '';
    const result = await LibraryApi.getLoanList();
    if (generation !== this.loadGeneration) return;
    if (librarySuccess(result.code)) {
      this.loans = result.data;
    } else {
      this.error = result.msg;
    }
    this.loading = false;
  }

  build() {
    Column() {
      Row() {
        Text('‹').fontSize(48).fontColor(Color.White).width(52).onClick(() => router.back())
        Text('图书借阅').fontSize(27).fontWeight(FontWeight.Bold).fontColor(Color.White).layoutWeight(1)
        Text('历史').fontSize(16).fontColor(Color.White).margin({ right: 16 })
          .accessibilityText('借阅历史').onClick(() => router.pushUrl({ url: 'pages/library/LibraryHistoryPage' }))
        Text('↻').fontSize(35).fontColor(Color.White).onClick(() => this.load())
      }
      .width('100%').height(92).padding({ left: 22, right: 28, top: 22 }).backgroundColor('#20C894')

      if (this.loading) {
        Column() { LoadingProgress().width(42).height(42).color('#20C894'); Text('正在加载借阅信息').fontColor('#888888').margin({ top: 14 }) }
        .width('100%').layoutWeight(1).justifyContent(FlexAlign.Center)
      } else if (this.error) {
        LibraryEmpty({ isError: true, errorMsg: this.error, isSessionExpired: false, onRetry: () => this.load() })
      } else if (this.loans.length === 0) {
        LibraryEmpty({ isError: false, isSessionExpired: false })
      } else {
        List({ space: 14 }) {
          ForEach(this.loans, (loan: Loan) => { ListItem() { LibraryLoanItem({ loan: loan }).onClick(() => this.openLoan(loan)) } })
        }
        .width('100%').layoutWeight(1).padding({ left: 18, right: 18, top: 18, bottom: 24 })
      }
    }
    .width('100%').height('100%').backgroundColor('#F6F6F6')
  }
}
