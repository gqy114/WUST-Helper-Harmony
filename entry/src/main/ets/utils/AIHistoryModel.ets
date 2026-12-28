/** AI 对话历史的纯数据模型。历史仅保存当前账号的对话文本，不保存认证令牌。 */
export interface AIHistoryMessage {
  role: string;
  text: string;
  failed?: boolean;
}

export interface AIHistorySession {
  id: string;
  title: string;
  createdAt: number;
  updatedAt: number;
  messages: AIHistoryMessage[];
}

export const AI_HISTORY_MAX_SESSIONS: number = 40;
export const AI_HISTORY_MAX_MESSAGES: number = 80;
export const AI_HISTORY_MAX_TEXT_LENGTH: number = 4000;
/** 偏好设置适合保存小型配置，历史总量限制在约 512 KiB，避免长期使用撑满存储。 */
export const AI_HISTORY_MAX_STORAGE_CHARS: number = 512 * 1024;

export function historyTitle(messages: AIHistoryMessage[]): string {
  for (let i = 0; i < messages.length; i++) {
    if (messages[i].role === 'user' && messages[i].text.trim()) {
      const text = messages[i].text.trim();
      return text.length > 28 ? `${text.substring(0, 28)}…` : text;
    }
  }
  return '新对话';
}

export function sanitizeHistorySession(input: AIHistorySession): AIHistorySession | undefined {
  if (!input || !input.id || !Array.isArray(input.messages)) return undefined;
  const messages: AIHistoryMessage[] = [];
  const source: AIHistoryMessage[] = input.messages.slice(-AI_HISTORY_MAX_MESSAGES);
  for (let i = 0; i < source.length; i++) {
    const item = source[i];
    const normalized: AIHistoryMessage = {
      role: item.role === 'user' ? 'user' : 'ai',
      text: String(item.text || '').substring(0, AI_HISTORY_MAX_TEXT_LENGTH),
      failed: item.failed === true
    };
    if (normalized.text.length > 0) messages.push(normalized);
  }
  if (messages.length === 0) return undefined;
  const now = Date.now();
  return {
    id: String(input.id),
    title: historyTitle(messages),
    createdAt: Number.isFinite(input.createdAt) ? input.createdAt : now,
    updatedAt: Number.isFinite(input.updatedAt) ? input.updatedAt : now,
    messages
  };
}

export function limitHistorySessions(sessions: AIHistorySession[]): AIHistorySession[] {
  const valid: AIHistorySession[] = [];
  for (let i = 0; i < sessions.length; i++) {
    const item = sanitizeHistorySession(sessions[i]);
    if (item) valid.push(item);
  }
  valid.sort((a: AIHistorySession, b: AIHistorySession) => b.updatedAt - a.updatedAt);
  const result: AIHistorySession[] = [];
  let size = 2;
  for (let i = 0; i < valid.length && result.length < AI_HISTORY_MAX_SESSIONS; i++) {
    const itemSize = JSON.stringify(valid[i]).length + (result.length > 0 ? 1 : 0);
    if (result.length > 0 && size + itemSize > AI_HISTORY_MAX_STORAGE_CHARS) break;
    result.push(valid[i]);
    size += itemSize;
  }
  return result;
}
