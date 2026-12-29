import { promptAction, router } from '@kit.ArkUI';
import { pasteboard, BusinessError } from '@kit.BasicServicesKit';
import { McpKeyApi } from '../../net/McpKeyApi';

@Entry
@Component
struct McpKeyPage {
  @State private exists: boolean = false;
  @State private createdAt: number = 0;
  @State private generatedKey: string = '';
  @State private endpoint: string = '';
  @State private loading: boolean = false;
  /** 撤销确认弹窗打开期间防止再次弹出/重复撤销。 */
  private revoking: boolean = false;

  aboutToAppear(): void { this.loadStatus(); }

  private async loadStatus(): Promise<void> {
    this.loading = true;
    try {
      const status = await McpKeyApi.status();
      this.exists = status.exists;
      this.createdAt = status.createdAt || 0;
    } catch (error) {
      promptAction.showToast({ message: (error as Error).message || '无法读取 MCP 密钥状态', duration: 2200 });
    } finally { this.loading = false; }
  }

  private async generate(): Promise<void> {
    if (this.loading) return;
    if (this.exists) {
      const answer = await promptAction.showDialog({ title: '重新生成 MCP 密钥？',
        message: '旧密钥会立即失效。新密钥只显示一次，请确认已经复制保存。',
        buttons: [{ text: '取消', color: '#666666' }, { text: '继续', color: '#1EC98D' }] });
      if (answer.index !== 1) return;
    }
    this.loading = true;
    try {
      const result = await McpKeyApi.generate();
      this.exists = true;
      this.createdAt = result.createdAt || Date.now();
      this.generatedKey = result.key;
      this.endpoint = result.endpoint;
      promptAction.showToast({ message: '密钥已生成，请立即复制保存', duration: 2200 });
    } catch (error) {
      promptAction.showToast({ message: (error as Error).message || '生成 MCP 密钥失败', duration: 2200 });
    } finally { this.loading = false; }
  }

  private async revoke(): Promise<void> {
    if (this.loading || this.revoking) return;
    this.revoking = true;
    try {
      const answer = await promptAction.showDialog({ title: '撤销 MCP 密钥？',
        message: '撤销后，使用该密钥的 MCP 客户端将无法继续访问。',
        buttons: [{ text: '取消', color: '#666666' }, { text: '撤销', color: '#D64545' }] });
      if (answer.index !== 1) return;
      this.loading = true;
      try {
        await McpKeyApi.revoke();
        this.exists = false;
        this.createdAt = 0;
        this.generatedKey = '';
        this.endpoint = '';
        promptAction.showToast({ message: 'MCP 密钥已撤销', duration: 1800 });
      } catch (error) {
        promptAction.showToast({ message: (error as Error).message || '撤销 MCP 密钥失败', duration: 2200 });
      } finally {
        this.loading = false;
      }
    } finally {
      this.revoking = false;
    }
  }

  private async copyText(value: string): Promise<void> {
    try {
      const data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, value);
      await pasteboard.getSystemPasteboard().setData(data);
      promptAction.showToast({ message: '已复制到剪贴板', duration: 1500 });
    } catch (error) {
      const businessError = error as BusinessError;
      console.warn('McpKeyPage', `copy failed: ${JSON.stringify(businessError)}`);
      promptAction.showToast({ message: '复制失败，请手动复制', duration: 1800 });
    }
  }

  build() {
    Column() {
      Row() {
        Text('←').fontSize(24).fontColor('#333333').onClick(() => router.back())
        Text('MCP 密钥管理').fontSize(22).fontWeight(FontWeight.Bold).fontColor('#333333').margin({ left: 16 })
      }.width('100%').height(56).padding({ left: 16, right: 16 }).backgroundColor(Color.White)

      Scroll() {
        Column({ space: 14 }) {
          Text('MCP 允许外部 AI 客户端读取你在助手中授权的数据。密钥只在生成时显示一次，应用不会保存明文密钥。')
            .fontSize(14).fontColor('#666666').lineHeight(22).width('100%')
          Column({ space: 10 }) {
            Row() {
              Text('当前状态').fontSize(18).fontWeight(FontWeight.Bold).fontColor('#333333').layoutWeight(1)
              Text(this.exists ? '已生成' : '未生成').fontSize(16).fontColor(this.exists ? '#1EC98D' : '#999999')
            }.width('100%')
            if (this.exists && this.createdAt > 0) {
              Text(`创建时间：${new Date(this.createdAt).toLocaleString()}`).fontSize(13).fontColor('#888888').width('100%')
            }
            Text('生成新密钥会让旧密钥立即失效。请只把密钥交给你信任的 MCP 客户端。')
              .fontSize(13).fontColor('#A06000').lineHeight(20).width('100%')
          }.width('100%').padding(16).backgroundColor(Color.White).borderRadius(14)

          Button(this.loading ? '处理中…' : (this.exists ? '重新生成密钥' : '生成 MCP 密钥'))
            .enabled(!this.loading).width('100%').height(48).fontSize(16).fontColor(Color.White)
            .backgroundColor('#1EC98D').borderRadius(10).onClick(() => this.generate())
          if (this.exists) {
            Button('撤销当前密钥').enabled(!this.loading).width('100%').height(44).fontSize(15)
              .fontColor('#D64545').backgroundColor('#FFF1F1').borderRadius(10).onClick(() => this.revoke())
          }

          if (this.generatedKey) {
            Column({ space: 10 }) {
              Text('请立即复制以下密钥').fontSize(16).fontWeight(FontWeight.Bold).fontColor('#333333').width('100%')
              Text(this.generatedKey).fontSize(14).fontColor('#222222').lineHeight(21).width('100%')
                .padding(12).backgroundColor('#F4F5F7').borderRadius(8)
              Button('复制密钥').width('100%').height(42).fontColor('#1EC98D')
                .backgroundColor(Color.White).border({ width: 1, color: '#1EC98D' }).onClick(() => this.copyText(this.generatedKey))
              Text(`MCP 地址：${this.endpoint}`).fontSize(13).fontColor('#666666').lineHeight(20).width('100%')
                .padding(10).backgroundColor('#F7F8F9').borderRadius(8)
              Button('复制 MCP 地址').width('100%').height(42).fontColor('#1EC98D')
                .backgroundColor(Color.White).border({ width: 1, color: '#1EC98D' }).onClick(() => this.copyText(this.endpoint))
            }.width('100%').padding(16).backgroundColor(Color.White).borderRadius(14)
          }
        }.width('100%').padding(16)
      }.layoutWeight(1).backgroundColor('#F5F6F8')
    }.width('100%').height('100%').backgroundColor('#F5F6F8')
  }
}