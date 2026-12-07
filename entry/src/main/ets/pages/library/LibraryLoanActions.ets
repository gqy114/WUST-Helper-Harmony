import { promptAction, router } from '@kit.ArkUI';
import { LibraryLoanItem } from '../../model/LibraryLoanModel';
import { LibraryApi, LibraryBook, librarySuccess } from '../../net/LibraryApi';
import { AppStorage } from '../../store/AppStorage';

export class LibraryLoanActions {
  static openDetail(loan: LibraryLoanItem): void {
    const book: LibraryBook = { bibNo: loan.bibNo, isbn: loan.isbn, title: loan.title, author: loan.author,
      publisher: loan.publisher, callno: loan.callNumber };
    router.pushUrl({ url: 'pages/library/LibraryBookDetailPage', params: { book } });
  }

  static async open(loan: LibraryLoanItem, refresh: () => void): Promise<void> {
    if (!loan.barCode) {
      LibraryLoanActions.openDetail(loan);
      return;
    }
    const storage = AppStorage.getInstance();
    const epoch = storage.getSessionEpoch();
    try {
      const choice = await promptAction.showActionMenu({
        title: loan.title, buttons: [{ text: '查看详情', color: '#333333' }, { text: '续借', color: '#187453' }],
      });
      if (!storage.isSessionCurrent(epoch)) return;
      if (choice.index === 0) {
        LibraryLoanActions.openDetail(loan);
        return;
      }
      const confirm = await promptAction.showDialog({ title: '确认续借', message: loan.title,
        buttons: [{ text: '取消', color: '#666666' }, { text: '续借', color: '#187453' }] });
      if (confirm.index !== 1 || !storage.isSessionCurrent(epoch)) return;
    } catch {
      return;
    }
    const result = await LibraryApi.renew(loan.barCode);
    if (!storage.isSessionCurrent(epoch)) return;
    const success = librarySuccess(result.code);
    const uncertain = result.code === -1 || result.code >= 500;
    const message = success ? '续借成功' : uncertain ? '结果待确认，请查看最新应还日期'
      : result.msg || '续借失败，请检查借阅状态';
    promptAction.showToast({ message });
    if (success || uncertain) refresh();
  }
}
