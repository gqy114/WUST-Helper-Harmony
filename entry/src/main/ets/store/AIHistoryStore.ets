import { AppStorage } from './AppStorage';
import { AIHistorySession, limitHistorySessions, sanitizeHistorySession } from '../utils/AIHistoryModel';

/** AI 历史按学号隔离，退出或切换账号后不会混用另一账号的对话。 */
export class AIHistoryStore {
  private static instance: AIHistoryStore;
  private constructor() {}

  static getInstance(): AIHistoryStore {
    if (!AIHistoryStore.instance) AIHistoryStore.instance = new AIHistoryStore();
    return AIHistoryStore.instance;
  }

  private async key(): Promise<string> {
    const sid = (await AppStorage.getInstance().getStudentId()).trim();
    return `aiHistory_${sid || 'guest'}`;
  }

  async list(): Promise<AIHistorySession[]> {
    const raw = await AppStorage.getInstance().getSettingString(await this.key(), '[]');
    try {
      const parsed = JSON.parse(raw);
      return Array.isArray(parsed) ? limitHistorySessions(parsed as AIHistorySession[]) : [];
    } catch {
      return [];
    }
  }

  async upsert(session: AIHistorySession): Promise<void> {
    const normalized = sanitizeHistorySession(session);
    if (!normalized) return;
    const existing = await this.list();
    const next = existing.filter((item: AIHistorySession) => item.id !== normalized.id);
    next.push(normalized);
    await AppStorage.getInstance().setSettingString(await this.key(), JSON.stringify(limitHistorySessions(next)));
  }

  async removeAll(): Promise<void> {
    await AppStorage.getInstance().setSettingString(await this.key(), '[]');
  }
}