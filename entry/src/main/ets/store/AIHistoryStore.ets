import { AppStorage } from './AppStorage';
import { AIHistorySession, limitHistorySessions, sanitizeHistorySession } from '../utils/AIHistoryModel';

/** AI 历史按学号隔离，退出或切换账号后不会混用另一账号的对话。 */
export class AIHistoryStore {
  private static instance: AIHistoryStore;
  private writeChains: Map<string, Promise<void>> = new Map<string, Promise<void>>();
  private constructor() {}

  static getInstance(): AIHistoryStore {
    if (!AIHistoryStore.instance) AIHistoryStore.instance = new AIHistoryStore();
    return AIHistoryStore.instance;
  }

  async ownerId(): Promise<string> {
    return (await AppStorage.getInstance().getStudentId()).trim();
  }

  private keyFor(owner: string): string {
    return `aiHistory_${owner || 'guest'}`;
  }

  private async key(): Promise<string> {
    return this.keyFor(await this.ownerId());
  }

  async list(): Promise<AIHistorySession[]> {
    const raw = await AppStorage.getInstance().getSettingString(await this.key(), '[]');
    try {
      const parsed: Object = JSON.parse(raw) as Object;
      return Array.isArray(parsed) ? limitHistorySessions(parsed as AIHistorySession[]) : [];
    } catch {
      return [];
    }
  }

  async upsert(session: AIHistorySession): Promise<void> {
    await this.upsertForOwner(await this.ownerId(), session);
  }

  /** 只有请求开始时的账号仍是当前账号，才允许写入迟到的 AI 结果。 */
  async upsertForOwner(owner: string, session: AIHistorySession): Promise<boolean> {
    const account = owner.trim();
    if (!account) return false;
    const normalized = sanitizeHistorySession(session);
    if (!normalized) return false;
    const storage = AppStorage.getInstance();
    const epoch = storage.getSessionEpoch();
    const previous = this.writeChains.get(account) || Promise.resolve();
    const run: Promise<boolean> = previous.catch(() => {}).then(async (): Promise<boolean> => {
      if (!storage.isSessionCurrent(epoch) || (await this.ownerId()) !== account) return false;
      const existing = await this.listForOwner(account);
      if (!storage.isSessionCurrent(epoch) || (await this.ownerId()) !== account) return false;
      const next = existing.filter((item: AIHistorySession) => item.id !== normalized.id);
      next.push(normalized);
      await storage.setSettingString(this.keyFor(account), JSON.stringify(limitHistorySessions(next)));
      return storage.isSessionCurrent(epoch) && (await this.ownerId()) === account;
    });
    const chain = run.then(() => {}, () => {});
    this.writeChains.set(account, chain);
    chain.then(() => {
      if (this.writeChains.get(account) === chain) this.writeChains.delete(account);
    });
    return run;
  }

  private async listForOwner(owner: string): Promise<AIHistorySession[]> {
    const raw = await AppStorage.getInstance().getSettingString(this.keyFor(owner), '[]');
    try {
      const parsed: Object = JSON.parse(raw) as Object;
      return Array.isArray(parsed) ? limitHistorySessions(parsed as AIHistorySession[]) : [];
    } catch {
      return [];
    }
  }

  async removeAll(): Promise<void> {
    await AppStorage.getInstance().setSettingString(await this.key(), '[]');
  }

  async removeAllForOwner(owner: string, epoch: number): Promise<boolean> {
    const account = owner.trim();
    const storage = AppStorage.getInstance();
    if (!account) return false;
    const previous = this.writeChains.get(account) || Promise.resolve();
    const run: Promise<boolean> = previous.catch(() => {}).then(async (): Promise<boolean> => {
      if (!storage.isSessionCurrent(epoch) || (await this.ownerId()) !== account) return false;
      await storage.setSettingString(this.keyFor(account), '[]');
      return storage.isSessionCurrent(epoch) && (await this.ownerId()) === account;
    });
    const chain = run.then(() => {}, () => {});
    this.writeChains.set(account, chain);
    chain.then(() => {
      if (this.writeChains.get(account) === chain) this.writeChains.delete(account);
    });
    return run;
  }
}
