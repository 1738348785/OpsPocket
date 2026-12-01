import { AppColors } from '../../../common/Constants';
import { ThemePalette, getCardShadow, getPalette } from '../../../common/ThemeManager';
import { copyToClipboard, showToast } from '../../../common/Utils';
import { ToolHistoryDao } from '../../../database/ToolHistoryDao';

@Component
struct PermCheckCell {
  @Link checked: boolean;

  build() {
    Row() {
      Checkbox()
        .select(this.checked)
        .width(22)
        .height(22)
        .onChange((v: boolean) => {
          this.checked = v;
        })
    }
    .width(60)
    .justifyContent(FlexAlign.Center)
  }
}

@Component
export struct ChmodCalcPanel {
  @StorageProp('darkMode') isDark: boolean = false;
  @State ownerR: boolean = true;
  @State ownerW: boolean = true;
  @State ownerX: boolean = true;
  @State groupR: boolean = true;
  @State groupW: boolean = false;
  @State groupX: boolean = true;
  @State otherR: boolean = true;
  @State otherW: boolean = false;
  @State otherX: boolean = true;

  private palette(): ThemePalette {
    return getPalette(this.isDark);
  }

  private calcTripleDigit(r: boolean, w: boolean, x: boolean): number {
    return (r ? 4 : 0) + (w ? 2 : 0) + (x ? 1 : 0);
  }

  private calcTripleStr(r: boolean, w: boolean, x: boolean): string {
    return `${r ? 'r' : '-'}${w ? 'w' : '-'}${x ? 'x' : '-'}`;
  }

  private getChmodOctal(): string {
    const o: number = this.calcTripleDigit(this.ownerR, this.ownerW, this.ownerX);
    const g: number = this.calcTripleDigit(this.groupR, this.groupW, this.groupX);
    const t: number = this.calcTripleDigit(this.otherR, this.otherW, this.otherX);
    return `${o}${g}${t}`;
  }

  private getChmodSymbolic(): string {
    return this.calcTripleStr(this.ownerR, this.ownerW, this.ownerX) +
      this.calcTripleStr(this.groupR, this.groupW, this.groupX) +
      this.calcTripleStr(this.otherR, this.otherW, this.otherX);
  }

  build() {
    Column({ space: 12 }) {
      Text(`chmod ${this.getChmodOctal()}   (${this.getChmodSymbolic()})`)
        .width('100%')
        .padding(14)
        .fontSize(18)
        .fontWeight(FontWeight.Bold)
        .fontFamily('monospace')
        .fontColor(AppColors.TEXT_TERMINAL_CYAN)
        .backgroundColor(AppColors.BG_TERMINAL)
        .borderRadius(10)
        .textAlign(TextAlign.Center)

      Row({ space: 8 }) {
        Button('755 (可执行)')
          .layoutWeight(1)
          .height(32)
          .fontSize(11)
          .backgroundColor(this.palette().primaryLight)
          .fontColor(this.palette().primary)
          .onClick(() => {
            this.ownerR = true; this.ownerW = true; this.ownerX = true;
            this.groupR = true; this.groupW = false; this.groupX = true;
            this.otherR = true; this.otherW = false; this.otherX = true;
          })
        Button('644 (配置)')
          .layoutWeight(1)
          .height(32)
          .fontSize(11)
          .backgroundColor(this.palette().primaryLight)
          .fontColor(this.palette().primary)
          .onClick(() => {
            this.ownerR = true; this.ownerW = true; this.ownerX = false;
            this.groupR = true; this.groupW = false; this.groupX = false;
            this.otherR = true; this.otherW = false; this.otherX = false;
          })
        Button('600 (私钥)')
          .layoutWeight(1)
          .height(32)
          .fontSize(11)
          .backgroundColor(this.palette().primaryLight)
          .fontColor(this.palette().primary)
          .onClick(() => {
            this.ownerR = true; this.ownerW = true; this.ownerX = false;
            this.groupR = false; this.groupW = false; this.groupX = false;
            this.otherR = false; this.otherW = false; this.otherX = false;
          })
      }

      Column({ space: 10 }) {
        Row() {
          Text('角色').layoutWeight(1).fontSize(13).fontWeight(FontWeight.Bold).fontColor(this.palette().textPrimary)
          Text('读(4)').width(60).textAlign(TextAlign.Center).fontSize(12).fontColor(this.palette().textSecondary)
          Text('写(2)').width(60).textAlign(TextAlign.Center).fontSize(12).fontColor(this.palette().textSecondary)
          Text('执行(1)').width(60).textAlign(TextAlign.Center).fontSize(12).fontColor(this.palette().textSecondary)
        }
        Row() {
          Text('Owner 拥有者').layoutWeight(1).fontSize(13).fontColor(this.palette().textPrimary)
          PermCheckCell({ checked: this.ownerR })
          PermCheckCell({ checked: this.ownerW })
          PermCheckCell({ checked: this.ownerX })
        }
        Row() {
          Text('Group 同组').layoutWeight(1).fontSize(13).fontColor(this.palette().textPrimary)
          PermCheckCell({ checked: this.groupR })
          PermCheckCell({ checked: this.groupW })
          PermCheckCell({ checked: this.groupX })
        }
        Row() {
          Text('Other 其他').layoutWeight(1).fontSize(13).fontColor(this.palette().textPrimary)
          PermCheckCell({ checked: this.otherR })
          PermCheckCell({ checked: this.otherW })
          PermCheckCell({ checked: this.otherX })
        }
      }
      .width('100%')
      .padding(14)
      .backgroundColor(this.palette().bgCard)
      .borderRadius(12)
      .shadow(getCardShadow(this.isDark))

      Row({ space: 8 }) {
        Button('复制命令')
          .layoutWeight(1)
          .height(38)
          .backgroundColor(this.palette().bgCard)
          .fontColor(this.palette().textPrimary)
          .onClick(() => {
            copyToClipboard(`chmod ${this.getChmodOctal()} `, '已复制 chmod 命令');
          })
        Button('保存记录')
          .layoutWeight(1)
          .height(38)
          .backgroundColor(this.palette().primary)
          .fontColor(Color.White)
          .onClick(async () => {
            await ToolHistoryDao.insert({
              id: 0,
              toolType: 'chmod',
              inputSummary: this.getChmodSymbolic(),
              outputSummary: `chmod ${this.getChmodOctal()}`,
              createdAt: Date.now()
            });
            showToast('已保存至工具历史');
          })
      }
    }
  }
}
