import { HttpRequest } from './HttpRequest';
import { AppStorage } from '../store/AppStorage';
interface AIChatData { answer?: string; }
export interface AIChatResponse { code?: number; message?: string; data?: AIChatData; }
export interface AIChatTurn { role: string; content: string; }
interface AIHeaders extends Record<string, string> { Authorization: string; Platform: string; Accept: string; }

/** AI 服务状态：后端 /api/v1/ai/status 的探活结果。 */
export interface AIStatusData { available?: boolean; model?: string; pendingReview?: number; }
interface AIStatusResponse { code?: number; message?: string; data?: AIStatusData; }

/** 后端把「连不上模型/排队超时」放在 message 里、code 用 503/429 返回，这里保留原文案。 */
export class AIUnavailableError extends Error {
  code: number;
  constructor(message: string, code: number) {
    super(message);
    this.code = code;
  }
}

export class AIApi {
  private static async headers(): Promise<AIHeaders> {
    const token = await AppStorage.getInstance().getAppAuthAccessToken();
    return { Authorization: `Bearer ${token}`, Platform: 'android', Accept: 'application/json' };
  }

  /** 探活。失败不抛错，返回 available=false，让页面显示「服务暂时不可用」而不是等提问才发现。 */
  static async status(): Promise<AIStatusData> {
    try {
      const result = await HttpRequest.get<AIStatusResponse>('https://lyzyy.love:8081/api/v1/ai/status',
        await AIApi.headers());
      const status = result.response.responseCode;
      const body = result.data;
      const code = body?.code;
      if (status < 200 || status >= 300 || (code !== undefined && code !== 0 && code !== 200) ||
        typeof body?.data?.available !== 'boolean') {
        return { available: false };
      }
      return body.data;
    } catch {
      return { available: false };
    }
  }

  static async chat(question: string, history: AIChatTurn[] = []): Promise<string> {
    const body = JSON.stringify({ question, history });
    const result = await HttpRequest.postRawJson<AIChatResponse>('https://lyzyy.love:8081/api/v1/ai/chat',
      body, await AIApi.headers());
    const status = result.response.responseCode;
    const data = result.data;
    const code = data?.code;
    const answer = typeof data?.data?.answer === 'string' ? data.data.answer.trim() : '';
    const message = typeof data?.message === 'string' ? data.message : '';
    if (status < 200 || status >= 300) {
      throw new AIUnavailableError(message || `AI 服务暂不可用（HTTP ${status}）`, status);
    }
    // 以前把 message 当回答塞进 AI 气泡，用户会以为「AI 正在重启」也是一种回答。
    // 这里统一抛错，由页面用错误气泡 + 重试展示。
    if (code !== undefined && code !== 0 && code !== 200) {
      throw new AIUnavailableError(message || 'AI 服务暂不可用', code);
    }
    if (!answer) throw new AIUnavailableError(message || '暂时没有得到回答', code ?? -1);
    return answer;
  }
}
