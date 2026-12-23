import { RouterUtil } from '../../utils/RouterUtil';
import { abilityAccessCtrl, common } from '@kit.AbilityKit';
import { geoLocationManager } from '@kit.LocationKit';
        } else {
          this.chipsBar()
          if (this.notice) {
            Text(this.notice).width('100%').padding(6).textAlign(TextAlign.Center).fontSize(12)
              .fontColor('#B26A00').backgroundColor('#FFF7E6')
          }
          this.mapArea()
        }
      }.width('100%').height('100%').backgroundColor('#F5F6F8')
      if (this.campusMenuVisible) {
        this.campusMenu()
      }
    }.width('100%').height('100%')
  }
}
