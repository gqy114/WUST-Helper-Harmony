import { HttpRequest } from './HttpRequest';
import { AppStorage } from '../store/AppStorage';
export interface CampusMentionUser { studentId?: string; displayName?: string; realName?: string; nickname?: string; name?: string; id?: string | number; }

export interface CampusWallReply {
  id?: number; studentId?: string; displayName?: string; realName?: string; avatarUrl?: string;
  college?: string; major?: string; content?: string; createdAt?: string; images?: string[];
  redFlowers?: number; accepted?: boolean; isAccepted?: boolean; is_accepted?: boolean;
  mentionUsers?: CampusMentionUser[];
}
export interface CampusWallBookTrade {
  id?: number; listingId?: number; bookId?: number;
  price?: number | string; sellPrice?: number | string; salePrice?: number | string; bookPrice?: number | string;
  priceCents?: number | string;
  condition?: string; bookCondition?: string; title?: string; bookTitle?: string;
  author?: string; bookAuthor?: string; publisher?: string; bookPublisher?: string;
  edition?: string; bookEdition?: string; isbn?: string; bookIsbn?: string; majors?: string[] | string;
  campus?: string; campusName?: string; meetingPlace?: string; location?: string; note?: string;
  contact?: string; contactType?: string; contactValue?: string; contactInformation?: string;
  contact_type?: string; contact_value?: string; contact_information?: string;
  contactMethod?: string; contactWay?: string; contactContent?: string; contactAccount?: string;
  contact_method?: string; contact_way?: string; contact_content?: string; contact_account?: string;
  bookContact?: string; bookContactType?: string; book_contact?: string; book_contact_type?: string;
  sellerContact?: string; seller_contact?: string; phone?: string; mobile?: string; qq?: string;
  wechat?: string; weChat?: string;
}
export interface CampusWallPost {
  id?: number;
  studentId?: string;
  title?: string;
  content?: string;
  tag?: string;
  displayName?: string;
  realName?: string;
  avatarUrl?: string;
  college?: string;
  major?: string;
  createdAt?: string;
  likeCount?: number;
  replyCount?: number;
  redFlowers?: number;
  images?: string[];
  status?: string;
  resolved?: boolean;
  isResolved?: boolean;
  acceptedReplyId?: number | string;
  accepted_reply_id?: number | string;
  mentionUsers?: CampusMentionUser[];
  type?: string;
  category?: string;
  noticeType?: string;
  address?: string;
  extra?: string;
  price?: number | string;
  sellPrice?: number | string;
  salePrice?: number | string;
  bookPrice?: number | string;
  priceCents?: number | string;
  sellingPrice?: number | string;
  condition?: string;
  bookTitle?: string;
  bookAuthor?: string;
  bookPublisher?: string;
  bookEdition?: string;
  bookIsbn?: string;
  author?: string;
  publisher?: string;
  edition?: string;
  isbn?: string;
  campus?: string;
  campusName?: string;
  majors?: string[] | string;
  meetingPlace?: string;
  location?: string;
  note?: string;
  contact?: string; contactType?: string; contactValue?: string; contactInformation?: string;
  contact_type?: string; contact_value?: string; contact_information?: string;
  contactMethod?: string; contactWay?: string; contactContent?: string; contactAccount?: string;
  contact_method?: string; contact_way?: string; contact_content?: string; contact_account?: string;
  bookContact?: string; bookContactType?: string; book_contact?: string; book_contact_type?: string;
  sellerContact?: string; seller_contact?: string; phone?: string; mobile?: string; qq?: string;
  wechat?: string; weChat?: string;
  bookTrade?: CampusWallBookTrade;
  bookTradeInfo?: CampusWallBookTrade;
  listingId?: number;
  bookId?: number;
  replies?: CampusWallReply[];
  reactions?: Record<string, number>;
  myReactions?: string[];
}
export interface CampusWallExtra { type?: string; address?: string; acceptedReplyId?: number | string; }
export function campusWallExtra(post: CampusWallPost): CampusWallExtra {
  if (!post.extra) return {};
  try { return JSON.parse(post.extra) as CampusWallExtra; } catch { return {}; }
}
export function campusWallRelativeTime(value?: string): string {
  if (!value) return '';
  const stamp = Date.parse(value);
  if (isNaN(stamp)) return value;
  const elapsed = Math.max(0, Date.now() - stamp);
  const minutes = Math.floor(elapsed / 60000);
  if (minutes < 1) return '刚刚';
  if (minutes < 60) return `${minutes}分钟前`;
  const hours = Math.floor(elapsed / 3600000);
  if (hours < 24) return `${hours}小时前`;
  const days = Math.floor(elapsed / 86400000);
  if (days < 30) return `${days}天前`;
  const months = Math.floor(days / 30);
  if (months < 12) return `${months}个月前`;
  return `${Math.floor(days / 365)}年前`;
}
export interface CampusRedFlowerRank {
  rank: number;
  studentId: string;
  studentType?: string;
  realName?: string;
  displayName?: string;
  avatarUrl?: string;
  college?: string;
  major?: string;
  redFlowers: number;
  participating: boolean;
}
export interface CampusRedFlowerRanking { top: CampusRedFlowerRank[]; mine: CampusRedFlowerRank; }
export interface CampusWallNotificationActor {
  studentId?: string; realName?: string; displayName?: string; avatarUrl?: string; college?: string; major?: string;
}
export interface CampusWallNotification {
  id?: number; eventType?: string; targetType?: string; targetId?: number; postId?: number; createdAt?: string;
  readAt?: string; actor?: CampusWallNotificationActor; postTitle?: string; postTag?: string; content?: string;
  mentionUsers?: CampusMentionUser[];
}
export interface CampusUnreadCount { count: number; checkedAt: number; }
export interface CampusBadgeCounts {
  wall: number; lost: number; team: number; help: number; book: number; messages: number; checkedAt: number;
}
interface CampusBadgeCountsData { counts?: Record<string, number>; }
interface CampusBadgeCountsResponse { code?: number; timestamp?: number; data?: CampusBadgeCountsData; }
interface CampusUnreadCountData { count?: number; }
interface CampusUnreadCountResponse { code?: number; timestamp?: number; data?: CampusUnreadCountData; }

export interface CampusWallNotificationPage { items: CampusWallNotification[]; latestId: number; unreadCount: number; }
export function decodeHtmlEntities(value: string): string {
  // 码点必须落在 (0, 0x10FFFF] 内，否则 String.fromCodePoint 会抛 RangeError；
  // 非法实体（如 &#1114112;）保留原文，不能让一条帖子把整页渲染打挂。
  const fromDecimal = (match: string, code: string): string => {
    const parsed = Number(code);
    if (!Number.isInteger(parsed) || parsed <= 0 || parsed > 0x10FFFF) return match;
    return String.fromCodePoint(parsed);
  };
  const fromHex = (match: string, code: string): string => {
    const parsed = parseInt(code, 16);
    if (!Number.isInteger(parsed) || parsed <= 0 || parsed > 0x10FFFF) return match;
    return String.fromCodePoint(parsed);
  };
  let result = value.replace(/<br\s*\/?>/gi, '\n');
  for (let index = 0; index < 3; index++) {
    const decoded = result.replace(/&#(\d+);/g, fromDecimal).replace(/&#x([0-9a-fA-F]+);/g, fromHex)
      .replace(/&amp;/g, '&').replace(/&lt;/g, '<').replace(/&gt;/g, '>').replace(/&quot;/g, '"').replace(/&#39;/g, "'");
    if (decoded === result) break;
    result = decoded;
  }
  return result;
}
interface WallData { posts?: CampusWallPost[]; list?: CampusWallPost[]; }
interface WallResponse { code?: number; message?: string; msg?: string; data?: WallData | CampusWallPost[]; }
interface WallDetailResponse { code?: number; message?: string; msg?: string; data?: CampusWallPost; }
interface FlowerRankingResponse { code?: number; message?: string; data?: CampusRedFlowerRanking; }
interface ReactionData { added?: boolean; }
interface ReactionResponse { data?: ReactionData; }
interface PublishResponse { code?: number; message?: string; }
interface ReplyResponse { code?: number; message?: string; }
interface ReportResponse { code?: number; message?: string; }
interface DeleteResponse { code?: number; message?: string; }
interface AcceptReplyResponse { code?: number; message?: string; data?: Record<string, number | string>; }
interface NotificationResponse { code?: number; message?: string; data?: CampusWallNotificationPage; }
interface WallHeaders extends Record<string, string> { Authorization: string; Platform: string; Accept: string; }
interface WriteEnvelope { code?: number; message?: string; msg?: string; }
const BADGE_CAPABILITY_RETRY_MS = 6 * 60 * 60 * 1000;

export class CampusWallApi {
  private static badgesUnavailableUntil: number = 0;

  private static fullAssetUrl(url: string): string {
    if (!url || url.startsWith('http') || url.startsWith('file:') || url.startsWith('data:')) return url;
    return `https://lyzyy.love${url.startsWith('/') ? '' : '/'}${url}`;
  }
  private static normalizeReply(reply: CampusWallReply): CampusWallReply {
    // Preserve fields added by the backend (for example accepted flags) instead
    // of rebuilding a smaller reply object and silently discarding them.
    reply.avatarUrl = CampusWallApi.fullAssetUrl(reply.avatarUrl || '');
    reply.images = CampusWallApi.normalizeImages(reply.images);
    reply.redFlowers = reply.redFlowers || 0;
    return reply;
  }
  private static normalizeImages(rawImages: string[] | string | undefined): string[] {
    let images: string[] = [];
    if (Array.isArray(rawImages)) images = rawImages;
    else if (typeof rawImages === 'string') {
      try {
        const parsed = JSON.parse(rawImages) as string[];
        images = Array.isArray(parsed) ? parsed : [rawImages];
      } catch { images = rawImages.trim() ? [rawImages] : []; }
    }
    return images.filter((url: string) => typeof url === 'string' && !!url.trim())
      .map((url: string) => CampusWallApi.fullAssetUrl(url.trim()));
  }
  private static normalizePost(post: CampusWallPost): CampusWallPost {
    // Keep the original response object instead of rebuilding a generic wall post.
    // Book-trade fields are extended independently by the backend; rebuilding the
    // object here used to silently discard price, publisher, edition and ISBN.
    post.images = CampusWallApi.normalizeImages(post.images);
    post.avatarUrl = CampusWallApi.fullAssetUrl(post.avatarUrl || '');
    post.redFlowers = post.redFlowers || 0;
    post.replies = (post.replies || []).map((reply: CampusWallReply) => CampusWallApi.normalizeReply(reply));
    post.reactions = post.reactions || {};
    post.myReactions = post.myReactions || [];
    return post;
  }
  private static async headers(): Promise<WallHeaders> {
    const token = await AppStorage.getInstance().getAppAuthAccessToken();
    return { Authorization: `Bearer ${token}`, Platform: 'android', Accept: 'application/json' };
  }

  /**
   * 写接口统一校验：先判 HTTP 状态，再判业务码。
   *
   * 网关返回 502/504 时 body 是 HTML，HttpRequest 会原样返回字符串，此时没有 code；
   * 只判 code 会把失败当成功（发布提示成功但内容没创建，已上传图片变孤儿）。
   */
  private static ensureWrite(status: number, body: Object, fallback: string): void {
    const envelope: WriteEnvelope | undefined = body && typeof body === 'object' ? body as WriteEnvelope : undefined;
    const message = envelope ? (envelope.message || envelope.msg || '').trim() : '';
    if (status < 200 || status >= 300) {
      throw new Error(message || `${fallback}（HTTP ${status}）`);
    }
    if (!envelope) throw new Error(fallback);
    const code = envelope.code;
    if (code !== undefined && code !== 0 && code !== 200 && code !== 10000 && code !== 11000) {
      throw new Error(message || fallback);
    }
  }
  /**
   * 后端只接受 lost_found / wall / team / help / book_trade。
   * lost、found 是历史写法，仅作为旧节点的兼容兜底，必须排在后面：
   * 新节点对未知 tag 返回业务码 400 "invalid tag"，先发 lost 会直接失败。
   */
  private static tagAliases(tag: string): string[] {
    if (tag === 'lost' || tag === 'lost_found' || tag === 'lostFound') return ['lost_found', 'lost', 'found'];
    if (tag === 'team') return ['team', 'match', 'competition'];
    if (tag === 'help') return ['help', 'ask'];
    return [tag];
  }

  /** 旧节点用 404 表示不认识的 tag，新节点用业务码 400 + invalid tag；两种都继续试下一个别名。 */
  private static tagAliasRejected(status: number, code: number, message: string): boolean {
    if (status === 404 || code === 404) return true;
    return (status === 400 || code === 400) && message.toLowerCase().includes('invalid tag');
  }

  static async list(page: number = 1, tag: string = 'wall'): Promise<CampusWallPost[]> {
    const headers = await CampusWallApi.headers();
    const aliases: string[] = CampusWallApi.tagAliases(tag);
    const canRetry = aliases.length > 1;
    let rejected: Error = new Error('校园社区不支持此板块');
    for (const currentTag of aliases) {
      const response = await HttpRequest.get<WallResponse>(`https://lyzyy.love:8081/api/v1/campus-wall/posts?page=${page}&tag=${encodeURIComponent(currentTag)}`, headers);
      const responseCode = response.response.responseCode;
      if (responseCode < 200 || responseCode >= 300) {
        const message = response.data?.message || response.data?.msg || '';
        const error = new Error(`校园社区请求失败（HTTP ${responseCode}）${message ? '：' + message : ''}`);
        if (!canRetry || !CampusWallApi.tagAliasRejected(responseCode, -1, message)) throw error;
        rejected = error;
        continue;
      }
      const body = response.data;
      const code = body?.code;
      if (code !== undefined && code !== 0 && code !== 200 && code !== 10000 && code !== 11000) {
        const message: string = body.message || body.msg || '';
        const error = new Error(message || `校园社区请求失败（${code}）`);
        if (!canRetry || !CampusWallApi.tagAliasRejected(0, code, message)) throw error;
        rejected = error;
        continue;
      }
      const data = body?.data;
      if (data === undefined || data === null) {
        throw new Error('校园社区返回了空响应');
      }
      const items = Array.isArray(data) ? data : (data.posts ?? data.list);
      if (!Array.isArray(items)) throw new Error('校园社区返回了无效列表');
      return items.map((post: CampusWallPost) => CampusWallApi.normalizePost(post));
    }
    throw rejected;
  }

  static async listPages(tag: string, maxPages: number = 5): Promise<CampusWallPost[]> {
    const posts: CampusWallPost[] = [];
    const seen: Set<number> = new Set<number>();
    for (let page = 1; page <= maxPages; page++) {
      const items = await CampusWallApi.list(page, tag);
      for (const post of items) {
        const id = post.id || 0;
        if (id === 0 || !seen.has(id)) {
          posts.push(post);
          if (id > 0) seen.add(id);
        }
      }
      if (items.length < 20) break;
    }
    return posts;
  }

  static async detail(id: number): Promise<CampusWallPost> {
    const response = await HttpRequest.get<WallDetailResponse>(`https://lyzyy.love:8081/api/v1/campus-wall/posts/${id}`, await CampusWallApi.headers());
    const status = response.response.responseCode;
    const body = response.data;
    const code = body?.code;
    const message = body?.message || body?.msg || '';
    if (status < 200 || status >= 300) {
      throw new Error(message || `校园社区请求失败（HTTP ${status}）`);
    }
    // 登录过期、帖子已删除、5xx 等都会带业务错误码或空 data，不能当成空帖子渲染。
    if (code !== undefined && code !== 0 && code !== 200 && code !== 10000 && code !== 11000) {
      throw new Error(message || '帖子加载失败或已删除');
    }
    const post = body?.data;
    if (!post || (post.id || 0) <= 0) throw new Error(message || '帖子不存在或已删除');
    return CampusWallApi.normalizePost(post);
  }

  static async postUnreadCount(tag: string, since: number): Promise<CampusUnreadCount> {
    // 未读数接口与列表接口共用同一套 tag 校验，这里一并把历史写法归一到 lost_found。
    if (tag === 'lost') tag = 'lost_found';
    const cursor = encodeURIComponent(new Date(since).toISOString());
    return CampusWallApi.readUnreadCount('/unread-count?tag=' + encodeURIComponent(tag) + '&since=' + cursor);
  }

  /** 一次请求返回五个板块 + 通知未读数；后端未部署时调用方回退旧接口。 */
  static async badges(sinceWall: number, sinceLost: number, sinceTeam: number, sinceHelp: number,
    sinceBook: number): Promise<CampusBadgeCounts | null> {
    if (Date.now() < CampusWallApi.badgesUnavailableUntil) return null;
    const params: string[] = [];
    if (sinceWall > 0) params.push('wall=' + sinceWall);
    if (sinceLost > 0) params.push('lost=' + sinceLost);
    if (sinceTeam > 0) params.push('team=' + sinceTeam);
    if (sinceHelp > 0) params.push('help=' + sinceHelp);
    if (sinceBook > 0) params.push('book=' + sinceBook);
    const query = params.length > 0 ? '?' + params.join('&') : '';
    const response = await HttpRequest.get<CampusBadgeCountsResponse>(
      'https://lyzyy.love:8081/api/v1/campus-wall/badges' + query, await CampusWallApi.headers());
    const status = response.response.responseCode;
    if (status === 404 || status === 405 || status === 501) {
      CampusWallApi.badgesUnavailableUntil = Date.now() + BADGE_CAPABILITY_RETRY_MS;
      console.info('CampusWallApi', 'Aggregate badge endpoint unavailable; using per-section counts');
      return null;
    }
    const body = response.data;
    const counts = body?.data?.counts;
    const timestamp = body?.timestamp;
    const keys: string[] = ['wall', 'lost', 'team', 'help', 'book', 'messages'];
    if (response.response.responseCode !== 200 || (body?.code !== 200 && body?.code !== 0) ||
      !counts || typeof timestamp !== 'number' || !Number.isSafeInteger(timestamp) || timestamp <= 0) {
      throw new Error('校园社区未读数加载失败');
    }
    for (let i = 0; i < keys.length; i++) {
      const value = counts[keys[i]];
      if (typeof value !== 'number' || !Number.isSafeInteger(value) || value < 0) {
        throw new Error('校园社区未读数格式异常');
      }
    }
    return {
      wall: counts['wall'], lost: counts['lost'], team: counts['team'], help: counts['help'],
      book: counts['book'], messages: counts['messages'], checkedAt: timestamp
    };
  }

  static async notificationUnreadCount(): Promise<CampusUnreadCount> {
    return CampusWallApi.readUnreadCount('/notifications/unread-count?includeCat=1');
  }

  private static async readUnreadCount(path: string): Promise<CampusUnreadCount> {
    const response = await HttpRequest.get<CampusUnreadCountResponse>(
      'https://lyzyy.love:8081/api/v1/campus-wall' + path, await CampusWallApi.headers());
    const body = response.data;
    const code = body?.code;
    const count = body?.data?.count;
    const timestamp = body?.timestamp;
    if (response.response.responseCode !== 200 || (code !== 200 && code !== 0) ||
      typeof count !== 'number' || !Number.isSafeInteger(count) || count < 0 ||
      typeof timestamp !== 'number' || !Number.isSafeInteger(timestamp) || timestamp <= 0) {
      throw new Error('校园社区未读数加载失败');
    }
    return { count, checkedAt: timestamp };
  }

  static async notifications(beforeId: number = 0, limit: number = 30): Promise<CampusWallNotificationPage> {
    const cursor = beforeId > 0 ? `&beforeId=${beforeId}` : '';
    const response = await HttpRequest.get<NotificationResponse>(
      `https://lyzyy.love:8081/api/v1/campus-wall/notifications?limit=${limit}&includeCat=1${cursor}`,
      await CampusWallApi.headers());
    const code = response.data.code;
    if (code !== undefined && code !== 0 && code !== 200) throw new Error(response.data.message || 'notifications failed');
    const page = response.data.data || { items: [], latestId: 0, unreadCount: 0 };
    page.items = (page.items || []).map((item: CampusWallNotification) => {
      if (item.actor) item.actor.avatarUrl = CampusWallApi.fullAssetUrl(item.actor.avatarUrl || '');
      return item;
    });
    return page;
  }

  static async markNotificationsRead(throughId: number): Promise<void> {
    if (throughId <= 0) return;
    const response = await HttpRequest.postJson<Record<string, Object>>(
      'https://lyzyy.love:8081/api/v1/campus-wall/notifications/read?includeCat=1',
      { throughId: String(throughId) }, await CampusWallApi.headers());
    CampusWallApi.ensureWrite(response.response.responseCode, response.data, '标记通知已读失败');
  }

  static async flowerRanking(): Promise<CampusRedFlowerRanking> {
    const response = await HttpRequest.get<FlowerRankingResponse>(
      'https://lyzyy.love:8081/api/v1/campus-wall/red-flowers/ranking', await CampusWallApi.headers());
    const code = response.data.code;
    if (code !== undefined && code !== 0 && code !== 200) throw new Error(response.data.message || 'ranking failed');
    const ranking: CampusRedFlowerRanking = response.data.data || { top: [], mine: {
      rank: 0, studentId: '', redFlowers: 0, participating: false
    } };
    ranking.top = (ranking.top || []).map((item: CampusRedFlowerRank) => {
      item.avatarUrl = CampusWallApi.fullAssetUrl(item.avatarUrl || '');
      return item;
    });
    ranking.mine.avatarUrl = CampusWallApi.fullAssetUrl(ranking.mine.avatarUrl || '');
    return ranking;
  }

  static async toggleReaction(id: number, type: string = 'like'): Promise<boolean> {
    const response = await HttpRequest.postJson<ReactionResponse>(
      `https://lyzyy.love:8081/api/v1/campus-wall/posts/${id}/reactions`,
      { type }, await CampusWallApi.headers());
    CampusWallApi.ensureWrite(response.response.responseCode, response.data, '操作失败，请稍后重试');
    return response.data.data?.added ?? false;
  }

  /**
   * 发表留言。images 为已上传的图片地址（最多 9 张）。
   * 后端只允许 wall / lost_found 两条板块的留言带图，
   * 组队、求助、二手书的留言带图会被拒（400）。
   */
  static async reply(id: number, content: string, images: string[] = []): Promise<void> {
    // images 以 JSON 字符串提交：后端 parseCampusWallImages 同时接受数组与字符串两种形式，
    // 这里与发布帖子保持一致的写法（空数组传 "[]"，后端解析为空列表）。
    const response = await HttpRequest.postJson<ReplyResponse>(
      `https://lyzyy.love:8081/api/v1/campus-wall/posts/${id}/replies`,
      { content, images: JSON.stringify(images) },
      await CampusWallApi.headers());
    const status = response.response.responseCode;
    const data = response.data;
    if (status < 200 || status >= 300 || !data || typeof data !== 'object' ||
      (data.code !== 0 && data.code !== 200)) {
      throw new Error((data && typeof data === 'object' ? data.message : '') || '留言发送失败，请稍后重试');
    }
  }

  static async report(targetType: string, targetId: number, reason: string): Promise<void> {
    const response = await HttpRequest.postJson<ReportResponse>(
      'https://lyzyy.love:8081/api/v1/campus-wall/reports',
      { targetType, targetId: String(targetId), reason }, await CampusWallApi.headers());
    CampusWallApi.ensureWrite(response.response.responseCode, response.data, '举报失败，请稍后重试');
  }

  static async deletePost(id: number): Promise<void> {
    const response = await HttpRequest.postJson<DeleteResponse>(
      `https://lyzyy.love:8081/api/v1/campus-wall/posts/${id}/delete`, {}, await CampusWallApi.headers());
    CampusWallApi.ensureWrite(response.response.responseCode, response.data, '删除帖子失败，请稍后重试');
  }

  static async deleteReply(postId: number, replyId: number): Promise<void> {
    const response = await HttpRequest.postJson<DeleteResponse>(
      `https://lyzyy.love:8081/api/v1/campus-wall/posts/${postId}/replies/${replyId}/delete`, {},
      await CampusWallApi.headers());
    CampusWallApi.ensureWrite(response.response.responseCode, response.data, '删除留言失败，请稍后重试');
  }

  static async acceptReply(postId: number, replyId: number): Promise<void> {
    const response = await HttpRequest.postJson<AcceptReplyResponse>(
      `https://lyzyy.love:8081/api/v1/campus-wall/posts/${postId}/accepted-reply`,
      { replyId: String(replyId) }, await CampusWallApi.headers());
    CampusWallApi.ensureWrite(response.response.responseCode, response.data, '采纳留言失败，请稍后重试');
  }

  static async publish(title: string, content: string, tag: string = 'wall', extra: string = '{}', images: string[] = []): Promise<void> {
    const response = await HttpRequest.postJson<PublishResponse>(
      'https://lyzyy.love:8081/api/v1/campus-wall/posts',
      { title, content, tag, extra, images: JSON.stringify(images) }, await CampusWallApi.headers());
    CampusWallApi.ensureWrite(response.response.responseCode, response.data, '发布失败，请稍后重试');
  }
}
