import router from '@ohos.router';
import { promptAction, display } from '@kit.ArkUI';
import { common } from '@kit.AbilityKit';
import { fileIo, fileUri } from '@kit.CoreFileKit';
import { image } from '@kit.ImageKit';
import { photoAccessHelper } from '@kit.MediaLibraryKit';
import { VolunteerCertificate } from '../../components/VolunteerCertificate';
import { certificateName, certificateWidth, formatCertificateDate } from '../../model/VolunteerCertificateModel';

interface VolunteerCertificateParams {
  name?: string;
  studentId?: string;
  hours?: string;
}

/**
 * 志愿者证书预览与保存页。
 *
 * 与 Android 端一致：证书内容为已认证工时、志愿者姓名、学号和当天日期；
 * 预览按 853 × 1208 设计稿等比渲染，保存为 JPEG 到相册。
 */
@Entry
@Component
struct VolunteerCertificatePage {
  @State private name: string = '';
  @State private studentId: string = '';
  @State private hoursText: string = '0';
  @State private dateText: string = '';
  @State private certWidth: number = 340;
  @State private saving: boolean = false;

  aboutToAppear(): void {
    const params = router.getParams() as VolunteerCertificateParams;
    this.name = certificateName(params ? params.name : '');
    this.studentId = params && params.studentId ? params.studentId : '';
    this.hoursText = params && params.hours ? params.hours.trim() : '0';
    this.dateText = formatCertificateDate(new Date());
    this.certWidth = certificateWidth(this.screenWidthVp());
  }

  private screenWidthVp(): number {
    try {
      const screen = display.getDefaultDisplaySync();
      return screen.width / screen.densityPixels;
    } catch {
      return 360;
    }
  }

  private copyToUri(sourcePath: string, targetUri: string): void {
    const source = fileIo.openSync(sourcePath, fileIo.OpenMode.READ_ONLY);
    const target = fileIo.openSync(targetUri, fileIo.OpenMode.WRITE_ONLY);
    try {
      const chunk = new ArrayBuffer(64 * 1024);
      let read = 0;
      while ((read = fileIo.readSync(source.fd, chunk)) > 0) {
        fileIo.writeSync(target.fd, chunk, { length: read });
      }
    } finally {
      fileIo.closeSync(source);
      fileIo.closeSync(target);
    }
  }

  private async saveCertificate(): Promise<void> {
    if (this.saving) return;
    this.saving = true;
    try {
      const pixelMap: image.PixelMap = await this.getUIContext().getComponentSnapshot().get('volunteerCertificate', {
        scale: 2,
        waitUntilRenderFinished: true
      });
      let buffer: ArrayBuffer;
      const packer: image.ImagePacker = image.createImagePacker();
      try {
        buffer = await packer.packing(pixelMap, { format: 'image/jpeg', quality: 100 });
      } finally {
        await packer.release().catch(() => {});
        await pixelMap.release().catch(() => {});
      }
      const context = getContext(this) as common.UIAbilityContext;
      const path = `${context.cacheDir}/volunteer_certificate_${Date.now()}.jpg`;
      const file = fileIo.openSync(path,
        fileIo.OpenMode.CREATE | fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.TRUNC);
      try {
        fileIo.writeSync(file.fd, buffer);
      } finally {
        fileIo.closeSync(file);
      }
      try {
        const helper = photoAccessHelper.getPhotoAccessHelper(context);
        const configs: photoAccessHelper.PhotoCreationConfig[] = [{
          title: '志愿者证书',
          fileNameExtension: 'jpg',
          photoType: photoAccessHelper.PhotoType.IMAGE
        }];
        // SDK 要求传应用文件 URI，不能手拼 file:// + 路径。
        const uris = await helper.showAssetsCreationDialog([fileUri.getUriFromPath(path)], configs);
        if (!uris || uris.length === 0) {
          promptAction.showToast({ message: '已取消保存', duration: 1500 });
          return;
        }
        this.copyToUri(path, uris[0]);
        promptAction.showToast({ message: '证书已生成并保存到相册！', duration: 1800 });
      } finally {
        try {
          await fileIo.unlink(path);
        } catch {
          // 临时文件清理失败不影响已经保存到相册的证书。
        }
      }
    } catch (error) {
      console.warn('VolunteerCertificatePage', `save certificate failed: ${JSON.stringify(error)}`);
      promptAction.showToast({ message: '生成证书失败，请稍后重试', duration: 1800 });
    } finally {
      this.saving = false;
    }
  }

  build() {
    Column() {
      Row() {
        Text('‹').fontSize(36).fontColor('#222222').width(34).height(44).textAlign(TextAlign.Center)
          .onClick(() => { if (!this.saving) router.back(); })
        Text('志愿者证书').fontSize(20).fontWeight(FontWeight.Bold).fontColor('#222222')
          .layoutWeight(1).margin({ left: 6 })
      }.width('100%').height(56).padding({ left: 10, right: 16 }).backgroundColor(Color.White)
        .alignItems(VerticalAlign.Center)

      Scroll() {
        Column() {
          Column() {
            VolunteerCertificate({
              name: this.name,
              studentId: this.studentId,
              hoursText: this.hoursText,
              dateText: this.dateText,
              certWidth: this.certWidth
            })
          }.id('volunteerCertificate').width(this.certWidth).height(this.certWidth * 1208 / 853)
            .backgroundColor(Color.White).alignItems(HorizontalAlign.Center)
          Text('证书样式与安卓端一致，可保存到相册后打印或分享').fontSize(14).fontColor('#999999')
            .textAlign(TextAlign.Center).margin({ top: 14 })
        }.width('100%').alignItems(HorizontalAlign.Center).padding({ top: 20, bottom: 20 })
      }.layoutWeight(1).width('100%').scrollBar(BarState.Off)

      Row() {
        Button(this.saving ? '保存中…' : '保存到相册')
          .enabled(!this.saving).fontSize(18).fontWeight(FontWeight.Bold).fontColor(Color.White)
          .backgroundColor(this.saving ? '#9BD3BE' : '#20C894').height(52).borderRadius(26).layoutWeight(1)
          .onClick(() => { this.saveCertificate(); })
      }.width('100%').padding({ left: 20, right: 20, top: 12, bottom: 18 }).backgroundColor(Color.White)
    }.width('100%').height('100%').backgroundColor('#F5F6F8')
  }
}
