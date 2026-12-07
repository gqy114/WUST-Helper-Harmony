import { url } from '@kit.ArkTS';
import { http } from '@kit.NetworkKit';
import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { AppStorage } from '../store/AppStorage';
import { base64Decode, stringToBytes } from './DeviceLoginCrypto';

const CONFIG_URL = 'https://port.happylandmc.cc:52145/wusthelperadminapi/v1/wusthelper/config';
const PINNED_SPKI =
  'MFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAENSsWbu5dGxNLkfs62rKU5kEXcTiOFyDldeAHlSra42JFjOeFFCQ0JkroB9yMCBj/VRIFHFkvwkDK1Cq4uWjbkA==';
const CACHE_KEY = 'signedTeachingRelayPolicy';
const CAMPUS_HOST = /^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?(?:\.[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?)*\.wust\.edu\.cn$/;

interface WirePolicy {
  version: number;
  issued_at: number;
  expires_at: number;
  allowed_hosts: string[];
  webview_hosts?: string[];
  campus_hosts?: string[];
}
interface SignedPolicy { relayPolicy: string; relayPolicySig: string; }
interface ConfigResponse { code: number | string; data?: SignedPolicy; }

export class RelayPolicy {
  constructor(readonly hosts: string[], readonly campusHosts: string[], readonly issuedAt: number = 0,
    readonly expiresAt: number = 0) {}

  supportsRaw(): boolean { return this.expiresAt > Date.now() / 1000; }

  allowed(raw: string): url.URL | undefined {
    try {
      const target = new url.URL(raw);
      const allowed = this.supportsRaw() ? this.hosts : DEFAULT_RELAY_POLICY.hosts;
      if (target.protocol === 'https:' && (!target.port || target.port === '443') &&
        !target.username && !target.password && allowed.includes(target.hostname)) return target;
    } catch {}
    return undefined;
  }

  campus(host: string): boolean {
    return (this.supportsRaw() ? this.campusHosts : DEFAULT_RELAY_POLICY.campusHosts).includes(host);
  }
}

export const DEFAULT_RELAY_POLICY = new RelayPolicy(
  ['auth.wust.edu.cn', 'portal.wust.edu.cn', 'bkjx.wust.edu.cn', 'atrust.wust.edu.cn'], ['bkjx.wust.edu.cn']);

function validHosts(values: string[] | undefined): string[] | undefined {
  if (values === undefined) return [];
  if (!Array.isArray(values) || values.length > 64) return undefined;
  if (values.some((value: string) => typeof value !== 'string' || value.length > 253 || !CAMPUS_HOST.test(value))) {
    return undefined;
  }
  return values;
}

export async function verifyRelayPolicy(data: SignedPolicy, now: number = Date.now() / 1000): Promise<RelayPolicy | undefined> {
  try {
    if (!data.relayPolicy || data.relayPolicy.length > 16384 || !data.relayPolicySig ||
      data.relayPolicySig.length > 256) return undefined;
    const key = await cryptoFramework.createAsyKeyGenerator('ECC256').convertKey({ data: base64Decode(PINNED_SPKI) }, null);
    const verifier = cryptoFramework.createVerify('ECC256|SHA256');
    await verifier.init(key.pubKey);
    const valid = await verifier.verify({ data: stringToBytes(data.relayPolicy) }, { data: base64Decode(data.relayPolicySig) });
    if (!valid) return undefined;
    const policy = JSON.parse(data.relayPolicy) as WirePolicy;
    if (policy.version !== 1 || !Number.isSafeInteger(policy.issued_at) || !Number.isSafeInteger(policy.expires_at) ||
      policy.issued_at <= 0 || policy.issued_at > now + 300 || policy.expires_at <= now ||
      policy.expires_at <= policy.issued_at) return undefined;
    const allowed = validHosts(policy.allowed_hosts);
    const browser = validHosts(policy.webview_hosts);
    const campus = validHosts(policy.campus_hosts);
    if (!allowed?.length || !browser || !campus) return undefined;
    const hosts = Array.from(new Set([...allowed, ...browser]));
    if (campus.some((host: string) => !hosts.includes(host))) return undefined;
    return new RelayPolicy(hosts, campus, policy.issued_at, policy.expires_at);
  } catch {
    return undefined;
  }
}

export class RelayPolicyService {
  private static policy: RelayPolicy = DEFAULT_RELAY_POLICY;
  private static inFlight?: Promise<RelayPolicy>;
  private static attemptedAt: number = 0;

  static forLogin(): Promise<RelayPolicy> {
    if (RelayPolicyService.inFlight) return RelayPolicyService.inFlight;
    if (RelayPolicyService.attemptedAt > 0 &&
      Date.now() - RelayPolicyService.attemptedAt < (RelayPolicyService.policy.supportsRaw() ? 300000 : 30000)) {
      console.info('DeviceLogin', 'policy source=memory raw=' + RelayPolicyService.policy.supportsRaw());
      return Promise.resolve(RelayPolicyService.policy);
    }
    RelayPolicyService.attemptedAt = Date.now();
    const task = RelayPolicyService.resolve().finally(() => { RelayPolicyService.inFlight = undefined; });
    RelayPolicyService.inFlight = task;
    return task;
  }

  private static async resolve(): Promise<RelayPolicy> {
    const storage = AppStorage.getInstance();
    if (!RelayPolicyService.policy.supportsRaw()) {
      try {
        const cached = await storage.getSettingString(CACHE_KEY, '');
        if (cached) {
          RelayPolicyService.policy = await verifyRelayPolicy(JSON.parse(cached) as SignedPolicy) ?? DEFAULT_RELAY_POLICY;
          console.info('DeviceLogin', 'policy source=disk raw=' + RelayPolicyService.policy.supportsRaw());
        }
      } catch {}
    }
    const client = http.createHttp();
    try {
      const response = await client.request(CONFIG_URL, {
        method: http.RequestMethod.GET, header: { Platform: 'harmony' }, expectDataType: http.HttpDataType.STRING,
        connectTimeout: 4000, readTimeout: 4000, maxRedirects: 0, usingProxy: false, maxLimit: 128 * 1024
      });
      if (response.responseCode !== 200 || typeof response.result !== 'string') {
        console.warn('DeviceLogin', 'policy source=server rejected status=' + response.responseCode);
        return RelayPolicyService.policy;
      }
      const config = JSON.parse(response.result) as ConfigResponse;
      if ((config.code !== 0 && config.code !== '0' && config.code !== 200) || !config.data) {
        console.warn('DeviceLogin', 'policy source=server rejected reason=invalid-envelope');
        return RelayPolicyService.policy;
      }
      const policy = await verifyRelayPolicy(config.data);
      console.info('DeviceLogin', 'policy source=server verified=' + !!policy);
      if (policy && policy.issuedAt >= RelayPolicyService.policy.issuedAt) {
        RelayPolicyService.policy = policy;
        const stored: SignedPolicy = { relayPolicy: config.data.relayPolicy, relayPolicySig: config.data.relayPolicySig };
        await storage.setSettingString(CACHE_KEY, JSON.stringify(stored));
      }
    } catch {
      console.warn('DeviceLogin', 'policy source=server request-or-cache-write-failed');
      // 配置服务不可用时继续使用未过期的已验签策略或内置域名。
    } finally {
      client.destroy();
    }
    return RelayPolicyService.policy;
  }
}
