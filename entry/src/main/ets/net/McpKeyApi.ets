import { HttpRequest } from './HttpRequest';
import { AppStorage } from '../store/AppStorage';

const MCP_KEY_URL: string = 'https://lyzyy.love:8081/api/v1/mcp/key';
const MCP_ENDPOINT: string = 'https://lyzyy.love:8081/mcp';

interface McpEnvelope<T> {
  code?: number;
  message?: string;
  data?: T;
}

interface McpHeaders extends Record<string, string> {
  Authorization: string;
  Platform: string;
  Accept: string;
}

interface McpGenerateData {
  key?: string;
  createdAt?: number;
}

interface McpRevokeData {
  revoked?: boolean;
}

export interface McpKeyStatus {
  exists: boolean;
  createdAt?: number;
}

export interface McpKeyResult {
  key: string;
  createdAt?: number;
  endpoint: string;
}

export class McpKeyApi {
  private static async headers(): Promise<McpHeaders> {
    const token = await AppStorage.getInstance().getAppAuthAccessToken();
    return { Authorization: `Bearer ${token}`, Platform: 'android', Accept: 'application/json' };
  }

  private static ensureSuccess<T>(statusCode: number, body: McpEnvelope<T>): T {
    if (statusCode < 200 || statusCode >= 300) {
      const message = body && typeof body === 'object' ? (body as McpEnvelope<T>).message : undefined;
      throw new Error(message || `MCP 密钥请求失败（HTTP ${statusCode}）`);
    }
    // 网关 HTML / 空响应没有 code，不能继续按字段读取。
    if (!body || typeof body !== 'object') throw new Error('MCP 密钥响应格式异常');
    if (body.code !== undefined && body.code !== 0 && body.code !== 200) {
      throw new Error(body.message || 'MCP 密钥请求失败');
    }
    if (body.data === undefined || body.data === null) throw new Error(body.message || 'MCP 密钥响应为空');
    return body.data;
  }

  static async status(): Promise<McpKeyStatus> {
    const result = await HttpRequest.get<McpEnvelope<McpKeyStatus>>(MCP_KEY_URL, await McpKeyApi.headers(), true);
    const data = McpKeyApi.ensureSuccess(result.response.responseCode, result.data);
    return { exists: data.exists === true, createdAt: data.createdAt };
  }

  /** 生成会替换旧密钥，返回值只交给当前页面展示，不写入本地存储。 */
  static async generate(): Promise<McpKeyResult> {
    const result = await HttpRequest.postRawJson<McpEnvelope<McpGenerateData>>(
      MCP_KEY_URL, '{}', await McpKeyApi.headers(), true);
    const data = McpKeyApi.ensureSuccess(result.response.responseCode, result.data);
    const key = typeof data.key === 'string' ? data.key.trim() : '';
    if (!key) throw new Error('服务器没有返回 MCP 密钥');
    return { key, createdAt: data.createdAt, endpoint: MCP_ENDPOINT };
  }

  static async revoke(): Promise<void> {
    const result = await HttpRequest.delete<McpEnvelope<McpRevokeData>>(MCP_KEY_URL, await McpKeyApi.headers(), true);
    McpKeyApi.ensureSuccess(result.response.responseCode, result.data);
  }
}
