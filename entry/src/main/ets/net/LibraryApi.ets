import { HttpRequest, RequestResult } from './HttpRequest';
import { LibraryLoanItem } from '../model/LibraryLoanModel';
import { AppStorage } from '../store/AppStorage';

const BASE = 'https://port.happylandmc.cc:52145/Library/Support';
const ACCOUNT_CHANGED = '账号已切换，请重新打开图书馆';
const READ_TIMEOUT_MS = 90_000;

interface Envelope<T> {
  code?: number | string;
  msg?: string;
  message?: string;
  data?: T;
}

export interface LibraryResult<T> {
  code: number;
  msg: string;
  data: T;
}

interface LibraryAccount { epoch: number; sid: string; }
interface LibrarySession { account: LibraryAccount; token: string; }
interface PendingLogin { account: LibraryAccount; promise: Promise<string>; }
interface LoanPage { items?: LoanApiRaw[]; }
interface LibraryRows<T> { rows?: T[]; }
interface CatalogPage { dataList?: LibraryBook[]; actualTotal?: number; limit?: number; }
interface SearchTerm { _1?: string; keyword?: string; word?: string; text?: string; title?: string; searchWord?: string; }
interface Cover { imageUrl?: string; imgUrl?: string; url?: string; }
interface BookFields {
  title?: string;
  author?: string;
  isbn?: string;
  publisher?: string;
}
interface BookFieldMap extends BookFields { map?: BookFields; }
interface BookDetailMap { map?: Record<string, string>; }
interface BookInfos { map?: BookInfos; baseInfo?: BookFieldMap; detailInfo?: BookDetailMap; }
interface BookHoldings { holdings?: string | LibraryHolding[]; }
interface DetailRoot {
  infos?: Envelope<BookInfos>;
  douban?: Envelope<Cover>;
  holdings?: Envelope<BookHoldings>;
}
interface DetailPayload extends DetailRoot { detail?: DetailRoot; searchMatch?: LibraryBook; }

export interface LibraryBook {
  bibId?: string | number;
  bibNo?: string | number;
  detailUrl?: string;
  title?: string;
  author?: string;
  publisher?: string;
  isbn?: string;
  callno?: string;
  imgUrl?: string;
  thumb?: string;
  abstract?: string;
  holdings?: string | LibraryHolding[];
  allNum?: number;
  itemCount?: number;
  remainNum?: number;
  circCount?: number;
}

export interface LibraryBookDetail {
  bookNameAndAuth?: string;
  bibId?: string;
  title?: string;
  publisher?: string;
  isbn?: string;
  introduction?: string;
  imgUrl?: string;
  list?: LibraryHolding[];
}
export interface LibraryHolding {
  callNo?: string;
  barCode?: string;
  location?: string;
  locationName?: string;
  shelfMark?: string;
  status?: string;
}
export interface LibrarySearchPage { books: LibraryBook[]; hasMore: boolean; }

export interface LibraryReaderInfo {
  name?: string;
  patronName?: string;
  cardNo?: string;
  readerCode?: string;
  type?: string;
  readerType?: string;
  status?: string;
  loanCount?: number;
  currentLoanCount?: number;
  loanLimit?: number;
  maxLoanCount?: number;
  expiryDate?: string;
  expireDate?: string;
}

interface PatronRaw extends LibraryReaderInfo {
  displayName?: string;
  idCode?: string;
  userGroupDesc?: string;
  userStatusDesc?: string;
  idStatusDesc?: string;
  maxLoanCount?: number;
  soonToExpireLoanCount?: number;
  idExpireDate?: string;
}

/** API 原始返回条目字段名一致 */
interface LoanApiRaw {
  title?: string;
  author?: string;
  loanDate?: string;
  dueDate?: string;
  locaCodeDesc?: string;
  callNo?: string;
  barCode?: string;
  bibNo?: string | number;
  isbn?: string;
  publisher?: string;
}

export interface LibraryNotice {
  id?: number;
  title?: string;
  publisher?: string;
  content?: string;
  createdAt?: string;
}

export interface LibraryHomeArticle {
  id?: number;
  pictureLink?: string;
  articleLink?: string;
  show?: number;
  totalView?: number;
}

export interface LibraryArticle {
  id?: number;
  title?: string;
  link?: string;
  tag?: string;
  type?: number;
  sortNum?: number;
  show?: number;
  totalView?: number;
}

export interface LibraryResource {
  id?: number;
  title?: string;
  type?: number;
  content?: string;
  inLink?: string;
  outLink?: string;
  serviceStatus?: number;
}


export function librarySuccess(code: number): boolean {
  return code === 200 || code === 0 || code === 10000 || code === 11000;
}

export function libraryBibId(book: LibraryBook): string {
  const id = String(book.bibId ?? book.detailUrl ?? '').trim();
  if (/^https?:\/\//i.test(id)) return id.match(/\/bibs\/([^/?#]+)/)?.[1] || '';
  return id;
}

export function libraryCoverUrl(raw: string): string {
  const value = raw.trim().replace(/^\/\//, 'https://');
  const match = value.match(/^https?:\/\/([a-z0-9.-]+)(?::\d+)?(?:[/?#]|$)/i);
  if (!match) return '';
  const host = match[1].toLowerCase();
  if (['libsys.wust.edu.cn', 'smarttool.wust.edu.cn', 'www.lib.wust.edu.cn', 'lib.wust.edu.cn',
    'library.wust.edu.cn', 'opac.lib.wust.edu.cn'].includes(host) || /^img\d+\.doubanio\.com$/.test(host)) {
    const query = new Map<string, string>([['url', value]]);
    return urlFor('/resource', query);
  }
  return /^https:\/\/[^/?#]+[/?]/i.test(value) ? value : '';
}

export function libraryHoldings(value?: string | LibraryHolding[]): LibraryHolding[] {
  try {
    const rows = typeof value === 'string' ? JSON.parse(value) as LibraryHolding[] : value;
    return Array.isArray(rows) ? rows.filter(row => !!row) : [];
  } catch {
    return [];
  }
}

export function libraryPlainText(value: string): string {
  return value.replace(/<[^>]*>/g, '').replace(/&nbsp;/g, ' ').replace(/&amp;/g, '&').trim();
}

function normalizeDetail(payload: DetailPayload, query: LibraryBook): LibraryBookDetail {
  const root = payload.detail ?? payload;
  const match = payload.searchMatch ?? query;
  const info = root.infos?.data?.map ?? root.infos?.data;
  const base = info?.baseInfo?.map ?? info?.baseInfo;
  const fields = info?.detailInfo?.map ?? info?.detailInfo as Record<string, string> | undefined;
  const title = libraryPlainText(base?.title || match.title || query.title || '');
  const author = libraryPlainText(base?.author || match.author || query.author || '');
  return {
    bibId: libraryBibId(match) || libraryBibId(query),
    title,
    bookNameAndAuth: libraryPlainText(fields?.['题名/责任者'] || [title, author].filter(value => !!value).join(' / ')),
    publisher: libraryPlainText(fields?.['出版发行项'] || base?.publisher || match.publisher || query.publisher || ''),
    isbn: libraryPlainText(fields?.['ISBN及定价'] || fields?.['ISBN'] || base?.isbn || match.isbn || query.isbn || ''),
    introduction: libraryPlainText(fields?.['提要文摘附注'] || match.abstract || query.abstract || ''),
    imgUrl: libraryCoverUrl(root.douban?.data?.imageUrl || match.imgUrl || match.thumb || ''),
    list: libraryHoldings(root.holdings?.data?.holdings ?? match.holdings ?? query.holdings),
  };
}

function urlFor(path: string, query: Map<string, string> = new Map()): string {
  const params = Array.from(query.entries()).filter(pair => pair[1].length > 0)
    .map(pair => encodeURIComponent(pair[0]) + '=' + encodeURIComponent(pair[1]));
  return BASE + path + (params.length ? '?' + params.join('&') : '');
}

function resultCode<T>(response: RequestResult<Envelope<T>>): number {
  const status = response.response.responseCode;
  if (status < 200 || status >= 300) return status;
  const code = response.data?.code;
  return code === undefined || code === '' ? -1 : Number(code);
}

function resultMessage<T>(response: RequestResult<Envelope<T>>, fallback: string): string {
  return response.data?.msg || response.data?.message || fallback;
}

function normalizeLoan(raw: LoanApiRaw): LibraryLoanItem {
  return {
    title: raw.title ?? '', author: raw.author ?? '', loanDate: raw.loanDate ?? '', dueDate: raw.dueDate ?? '',
    returnPlace: raw.locaCodeDesc ?? '', callNumber: raw.callNo ?? '', barCode: raw.barCode ?? '',
    bibNo: String(raw.bibNo ?? ''), isbn: raw.isbn ?? '', publisher: raw.publisher ?? '',
  };
}

export class LibraryApi {
  private static session: LibrarySession | undefined;
  private static pendingLogin: PendingLogin | undefined;

  private static sameAccount(a: LibraryAccount, b: LibraryAccount): boolean {
    return a.epoch === b.epoch && a.sid === b.sid;
  }

  private static requireCurrent(account: LibraryAccount): void {
    if (!AppStorage.getInstance().isSessionCurrent(account.epoch)) throw new Error(ACCOUNT_CHANGED);
  }

  private static async login(account: LibraryAccount): Promise<string> {
    const storage = AppStorage.getInstance();
    const password = await storage.getPassword();
    LibraryApi.requireCurrent(account);
    if (!password) throw new Error('未保存主账号密码，请先使用账号密码登录武科大助手');
    const response = await HttpRequest.postJson<Envelope<string>>(BASE + '/login',
      { username: account.sid, password }, {}, READ_TIMEOUT_MS, true);
    LibraryApi.requireCurrent(account);
    const token = response.data?.data;
    if (!librarySuccess(resultCode(response)) || typeof token !== 'string' || !token.trim()) {
      throw new Error(resultMessage(response, '图书馆登录失败，请稍后重试'));
    }
    LibraryApi.session = { account, token };
    return token;
  }

  private static async tokenFor(account: LibraryAccount): Promise<string> {
    const session = LibraryApi.session;
    if (session && LibraryApi.sameAccount(account, session.account)) return session.token;
    LibraryApi.session = undefined;
    const pending = LibraryApi.pendingLogin;
    if (pending && LibraryApi.sameAccount(account, pending.account)) return pending.promise;
    const promise = LibraryApi.login(account);
    LibraryApi.pendingLogin = { account, promise };
    try {
      return await promise;
    } finally {
      if (LibraryApi.pendingLogin?.promise === promise) LibraryApi.pendingLogin = undefined;
    }
  }

  private static async send<T>(path: string, query: Map<string, string>, token: string = ''):
    Promise<RequestResult<Envelope<T>>> {
    const headers: Record<string, string> = token ? { 'X-Library-Token': token } : {};
    return HttpRequest.request<Envelope<T>>(urlFor(path, query), 'GET',
      { headers, readTimeoutMs: READ_TIMEOUT_MS, secure: true });
  }

  private static async privateData<T>(path: string, query: Map<string, string>, empty: T):
    Promise<LibraryResult<T>> {
    try {
      const storage = AppStorage.getInstance();
      const epoch = storage.getSessionEpoch();
      const sid = (await storage.getStudentId()).trim();
      const loggedIn = await storage.getIsLogin();
      const account: LibraryAccount = { epoch, sid };
      LibraryApi.requireCurrent(account);
      if (!sid || !loggedIn) return { code: 401, msg: '请先登录武科大助手', data: empty };
      let token = await LibraryApi.tokenFor(account);
      LibraryApi.requireCurrent(account);
      let response = await LibraryApi.send<T>(path, query, token);
      LibraryApi.requireCurrent(account);
      if (resultCode(response) === 401) {
        const session = LibraryApi.session;
        if (session && LibraryApi.sameAccount(account, session.account) && session.token === token) {
          LibraryApi.session = undefined;
        }
        token = await LibraryApi.tokenFor(account);
        LibraryApi.requireCurrent(account);
        response = await LibraryApi.send<T>(path, query, token);
        LibraryApi.requireCurrent(account);
      }
      const code = resultCode(response);
      return { code, msg: resultMessage(response, librarySuccess(code) ? '' : '图书馆请求失败'),
        data: librarySuccess(code) ? response.data?.data ?? empty : empty };
    } catch (error) {
      return { code: -1, msg: (error as Error).message || '图书馆连接失败，请稍后重试', data: empty };
    }
  }

  private static async publicData<T>(path: string, query: Map<string, string>, empty: T): Promise<T> {
    const response = await LibraryApi.send<T>(path, query);
    if (!librarySuccess(resultCode(response))) throw new Error(resultMessage(response, '图书馆请求失败'));
    return response.data?.data ?? empty;
  }

  private static async loans(path: string, query: Map<string, string> = new Map()): Promise<LibraryResult<LibraryLoanItem[]>> {
    const result = await LibraryApi.privateData<LoanApiRaw[] | LoanPage>(path, query, []);
    const rows = Array.isArray(result.data) ? result.data : result.data.items ?? [];
    return { code: result.code, msg: result.msg, data: rows.map(normalizeLoan) };
  }

  static getLoanList(): Promise<LibraryResult<LibraryLoanItem[]>> {
    return LibraryApi.loans('/loans');
  }

  static getExpiringLoans(): Promise<LibraryResult<LibraryLoanItem[]>> {
    const query = new Map<string, string>([['beforeDays', '7']]);
    return LibraryApi.loans('/overdue', query);
  }

  static getHistory(page: number, pageSize: number): Promise<LibraryResult<LibraryLoanItem[]>> {
    const query = new Map<string, string>([['currentPage', String(page)], ['pageSize', String(pageSize)]]);
    return LibraryApi.loans('/history', query);
  }

  static renew(barCode: string): Promise<LibraryResult<string>> {
    const query = new Map<string, string>([['barCode', barCode]]);
    return LibraryApi.privateData<string>('/renew', query, '');
  }

  static async getReaderInfo(): Promise<LibraryResult<LibraryReaderInfo>> {
    const result = await LibraryApi.privateData<PatronRaw>('/patron', new Map<string, string>(), {});
    const raw = result.data;
    const info: LibraryReaderInfo = {
      name: raw.displayName || raw.name || raw.patronName, cardNo: raw.idCode || raw.cardNo || raw.readerCode,
      type: raw.userGroupDesc || raw.type || raw.readerType, status: raw.userStatusDesc || raw.status || raw.idStatusDesc,
      currentLoanCount: raw.currentLoanCount ?? raw.loanCount, maxLoanCount: raw.maxLoanCount ?? raw.loanLimit,
      expireDate: raw.expireDate || raw.expiryDate || raw.idExpireDate,
    };
    return { code: result.code, msg: result.msg, data: info };
  }

  static async latestNotice(): Promise<LibraryNotice | null> {
    const item = await LibraryApi.publicData<LibraryNotice>('/notices', new Map<string, string>(), {});
    return (item.id || 0) > 0 ? item : null;
  }

  static async homeArticles(): Promise<LibraryHomeArticle[]> {
    return visibleHomeArticles(await LibraryApi.publicData<LibraryHomeArticle[]>('/home-articles', new Map<string, string>(), []));
  }

  static async articles(): Promise<LibraryArticle[]> {
    return visibleArticles((await LibraryApi.publicData<LibraryRows<LibraryArticle>>('/activity-articles', new Map<string, string>(), {})).rows ?? []);
  }

  static async resources(resourceType: number): Promise<LibraryResource[]> {
    const query = new Map<string, string>([['resourceType', String(resourceType)]]);
    return (await LibraryApi.publicData<LibraryRows<LibraryResource>>('/resources', query, {})).rows ?? [];
  }

  static async search(keyword: string, page: number): Promise<LibrarySearchPage> {
    const query = new Map<string, string>([['keyword', keyword], ['page', String(page)], ['field', 'all']]);
    const response = await LibraryApi.publicData<CatalogPage | LibraryBook[]>('/search', query, []);
    const books = Array.isArray(response) ? response : response.dataList ?? [];
    return { books, hasMore: !Array.isArray(response) && books.length > 0 &&
      (response.limit ?? 15) * page < (response.actualTotal ?? books.length) };
  }

  static async hotBooks(): Promise<LibraryBook[]> {
    const query = new Map<string, string>([['count', '10']]);
    const response = await LibraryApi.publicData<CatalogPage | LibraryBook[]>('/hot-books', query, []);
    return Array.isArray(response) ? response : response.dataList ?? [];
  }

  static async topSearch(): Promise<string[]> {
    const query = new Map<string, string>([['count', '10']]);
    const terms = await LibraryApi.publicData<SearchTerm[]>('/top-search', query, []);
    return terms.map(term => term.keyword || term._1 || term.word || term.text || term.title || term.searchWord || '')
      .filter(term => term.length > 0);
  }

  static async cover(isbn: string): Promise<string> {
    const query = new Map<string, string>([['isbn', isbn]]);
    const data = await LibraryApi.publicData<Cover>('/cover', query, {});
    return libraryCoverUrl(data.imageUrl || data.imgUrl || data.url || '');
  }

  static async detail(book: LibraryBook): Promise<LibraryBookDetail> {
    const bibId = libraryBibId(book);
    const isbn = book.isbn || '';
    const query = new Map<string, string>([['isbn', isbn]]);
    let path = '/book/detail';
    if (bibId) {
      query.set('bibId', bibId);
    } else {
      path = '/book/borrowed-detail';
      query.set('bibNo', String(book.bibNo ?? ''));
      query.set('title', book.title || '');
      query.set('author', book.author || '');
      query.set('callNo', book.callno || '');
      query.set('publisher', book.publisher || '');
    }
    const payload = await LibraryApi.publicData<DetailPayload>(path, query, {});
    return normalizeDetail(payload, book);
  }
}

/** 首页推荐只展示 show=1 的条目（后端还有 show=0 的隐藏项）。 */
export function visibleHomeArticles(items: LibraryHomeArticle[]): LibraryHomeArticle[] {
  return items.filter((item: LibraryHomeArticle) => item.show === 1 && !!(item.pictureLink || item.articleLink));
}

/** 活动资讯只展示 show=1 的条目，顺序沿用后端 sortNum/返回顺序。 */
export function visibleArticles(rows: LibraryArticle[]): LibraryArticle[] {
  return rows.filter((row: LibraryArticle) => row.show === 1 && !!(row.title || row.link));
}

export function articleTagLabel(tag?: string): string {
  const value = (tag || '').trim();
  if (value === '活动' || value === '通知' || value === '讲座') return value;
  return value || '通知';
}

/** 资源导航按 type 分组时的标题。 */
export function resourceTypeLabel(type: number): string {
  if (type === 1) return '中文资源';
  if (type === 2) return '外文资源';
  if (type === 3) return '开放资源';
  if (type === 4) return '智能服务';
  return '其他资源';
}


