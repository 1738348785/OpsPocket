import { AppColors } from '../../../common/Constants';
import { computeBaseSummaryText, formatBaseValue, parseBaseInput } from '../../../common/CalcUtils';
import { ThemePalette, getCardShadow, getPalette } from '../../../common/ThemeManager';
import { copyToClipboard, showToast } from '../../../common/Utils';
import { ToolHistoryDao } from '../../../database/ToolHistoryDao';

@Component
export struct BaseCalcPanel {
  @StorageProp('darkMode') isDark: boolean = false;
  @State inputBaseMode: string = 'DEC';
  @State baseValueInput: string = '-13';
  @State storageMbInput: string = '1024';
  @State cachedBaseSummary: string = '';
  @State cachedStorageSummary: string = '';

  private readonly baseModes: string[] = ['DEC', 'HEX', 'BIN', 'OCT'];

  private palette(): ThemePalette {
    return getPalette(this.isDark);
  }

  aboutToAppear(): void {
    this.recomputeBase();
    this.recomputeStorage();
  }

  private recomputeBase(): void {
    this.cachedBaseSummary = computeBaseSummaryText(this.baseValueInput, this.inputBaseMode);
  }

  private recomputeStorage(): void {
    const val: number = parseFloat(this.storageMbInput.trim());
    if (isNaN(val) || val < 0) {
      this.cachedStorageSummary = '请输入非负数值（单位 MB）';
      return;
    }
    const bytes: number = val * 1000 * 1000;
    const mib: number = bytes / (1024 * 1024);
    const gib: number = bytes / (1024 * 1024 * 1024);
    this.cachedStorageSummary = `${val} MB (10^6 B) = ${mib.toFixed(2)} MiB = ${gib.toFixed(4)} GiB`;
  }

  build() {
    Column({ space: 12 }) {
      Column({ space: 10 }) {
        Text('四进制输入联动与 8/16 位原反补码计算')
          .fontSize(14)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.palette().textPrimary)

        Row({ space: 6 }) {
          ForEach(this.baseModes, (bm: string) => {
            Button(bm)
              .layoutWeight(1)
              .height(32)
              .fontSize(12)
              .backgroundColor(this.inputBaseMode === bm ? this.palette().primary : this.palette().bgInput)
              .fontColor(this.inputBaseMode === bm ? Color.White : this.palette().textSecondary)
              .onClick(() => {
                const prevMode: string = this.inputBaseMode;
                if (prevMode === bm) {
                  return;
                }
                const currentNum: number = parseBaseInput(this.baseValueInput, prevMode);
                this.inputBaseMode = bm;
                if (!isNaN(currentNum)) {
                  this.baseValueInput = formatBaseValue(currentNum, bm);
                } else if (bm === 'HEX') {
                  this.baseValueInput = 'FF';
                } else if (bm === 'BIN') {
                  this.baseValueInput = '1101';
                } else if (bm === 'OCT') {
                  this.baseValueInput = '755';
                } else {
                  this.baseValueInput = '-13';
                }
                this.recomputeBase();
              })
          }, (bm: string) => bm)
        }

        TextInput({ placeholder: `输入 ${this.inputBaseMode} 整数（支持负数）`, text: this.baseValueInput })
          .height(40)
          .fontColor(this.palette().textPrimary)
          .placeholderColor(this.palette().textMuted)
          .backgroundColor(this.palette().bgInput)
          .onChange((v: string) => {
            this.baseValueInput = v;
            this.recomputeBase();
          })

        Text(this.cachedBaseSummary)
          .width('100%')
          .padding(12)
          .fontSize(12)
          .lineHeight(20)
          .fontFamily('monospace')
          .fontColor(AppColors.TEXT_TERMINAL_CYAN)
          .backgroundColor(AppColors.BG_TERMINAL)
          .borderRadius(10)

        Row({ space: 8 }) {
          Button('复制结果')
            .layoutWeight(1)
            .height(36)
            .backgroundColor(this.palette().bgInput)
            .fontColor(this.palette().textPrimary)
            .onClick(() => {
              copyToClipboard(this.cachedBaseSummary, '已复制进制补码结果');
            })
          Button('保存记录')
            .layoutWeight(1)
            .height(36)
            .backgroundColor(this.palette().primary)
            .fontColor(Color.White)
            .onClick(async () => {
              await ToolHistoryDao.insert({
                id: 0,
                toolType: 'base',
                inputSummary: `${this.inputBaseMode} ${this.baseValueInput}`,
                outputSummary: this.cachedBaseSummary.replace(/\n/g, ' | '),
                createdAt: Date.now()
              });
              showToast('已保存至工具历史');
            })
        }
      }
      .width('100%')
      .padding(14)
      .backgroundColor(this.palette().bgCard)
      .borderRadius(12)
      .shadow(getCardShadow(this.isDark))
      .alignItems(HorizontalAlign.Start)

      Column({ space: 8 }) {
        Text('存储单位换算 (MB ↔ MiB / GiB)')
          .fontSize(14)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.palette().textPrimary)
        TextInput({ placeholder: '输入十进制 MB 数值', text: this.storageMbInput })
          .height(38)
          .type(InputType.Number)
          .fontColor(this.palette().textPrimary)
          .placeholderColor(this.palette().textMuted)
          .backgroundColor(this.palette().bgInput)
          .onChange((v: string) => {
            this.storageMbInput = v;
            this.recomputeStorage();
          })
        Text(this.cachedStorageSummary)
          .fontSize(12)
          .fontFamily('monospace')
          .fontColor(AppColors.CYAN)
      }
      .width('100%')
      .padding(14)
      .backgroundColor(this.palette().bgCard)
      .borderRadius(12)
      .shadow(getCardShadow(this.isDark))
      .alignItems(HorizontalAlign.Start)
    }
  }
}
