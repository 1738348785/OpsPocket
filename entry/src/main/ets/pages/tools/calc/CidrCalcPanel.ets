import { AppColors } from '../../../common/Constants';
import { computeCidrSummaryText } from '../../../common/CalcUtils';
import { ThemePalette, getCardShadow, getPalette } from '../../../common/ThemeManager';
import { copyToClipboard, showToast } from '../../../common/Utils';
import { ToolHistoryDao } from '../../../database/ToolHistoryDao';

@Component
export struct CidrCalcPanel {
  @StorageProp('darkMode') isDark: boolean = false;
  @State cidrIp: string = '192.168.1.100';
  @State cidrPrefix: number = 24;
  @State cachedSummary: string = '';

  private palette(): ThemePalette {
    return getPalette(this.isDark);
  }

  aboutToAppear(): void {
    this.recompute();
  }

  private recompute(): void {
    this.cachedSummary = computeCidrSummaryText(this.cidrIp, this.cidrPrefix);
  }

  build() {
    Column({ space: 12 }) {
      Column({ space: 10 }) {
        TextInput({ placeholder: 'IPv4 地址（如 192.168.1.100）', text: this.cidrIp })
          .height(40)
          .fontColor(this.palette().textPrimary)
          .placeholderColor(this.palette().textMuted)
          .backgroundColor(this.palette().bgInput)
          .onChange((v: string) => {
            this.cidrIp = v;
            this.recompute();
          })

        Row() {
          Text(`掩码位：/${this.cidrPrefix}`)
            .fontSize(14)
            .fontWeight(FontWeight.Bold)
            .fontColor(this.palette().textPrimary)
          Blank()
          Text('拖动滑块 (1 ~ 32)').fontSize(11).fontColor(this.palette().textMuted)
        }
        .width('100%')

        Slider({
          value: this.cidrPrefix,
          min: 1,
          max: 32,
          step: 1
        })
          .onChange((val: number) => {
            this.cidrPrefix = Math.round(val);
            this.recompute();
          })
      }
      .padding(14)
      .backgroundColor(this.palette().bgCard)
      .borderRadius(12)
      .shadow(getCardShadow(this.isDark))

      Text(this.cachedSummary)
        .width('100%')
        .padding(14)
        .fontSize(13)
        .lineHeight(22)
        .fontFamily('monospace')
        .fontColor(AppColors.TEXT_TERMINAL_CYAN)
        .backgroundColor(AppColors.BG_TERMINAL)
        .borderRadius(10)

      Row({ space: 8 }) {
        Button('复制结果')
          .layoutWeight(1)
          .height(38)
          .backgroundColor(this.palette().bgCard)
          .fontColor(this.palette().textPrimary)
          .onClick(() => {
            copyToClipboard(this.cachedSummary, '已复制子网计算结果');
          })
        Button('保存记录')
          .layoutWeight(1)
          .height(38)
          .backgroundColor(this.palette().primary)
          .fontColor(Color.White)
          .onClick(async () => {
            await ToolHistoryDao.insert({
              id: 0,
              toolType: 'cidr',
              inputSummary: `${this.cidrIp}/${this.cidrPrefix}`,
              outputSummary: this.cachedSummary.replace(/\n/g, ' | '),
              createdAt: Date.now()
            });
            showToast('已保存至工具历史');
          })
      }
    }
  }
}
