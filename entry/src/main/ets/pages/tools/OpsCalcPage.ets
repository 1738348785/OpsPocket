import { router } from '@kit.ArkUI';
import { ThemePalette, getPalette } from '../../common/ThemeManager';
import { ChmodCalcPanel } from './calc/ChmodCalcPanel';
import { CronCalcPanel } from './calc/CronCalcPanel';
import { CidrCalcPanel } from './calc/CidrCalcPanel';
import { BaseCalcPanel } from './calc/BaseCalcPanel';
import { HashCalcPanel } from './calc/HashCalcPanel';
import { DictCalcPanel } from './calc/DictCalcPanel';

interface CalcParams {
  tab?: number;
}

@Entry
@Component
struct OpsCalcPage {
  @StorageProp('darkMode') isDark: boolean = false;
  @State activeTab: number = 0;

  private readonly tabLabels: string[] = ['chmod', 'Cron', 'CIDR', '进制补码', '编解码/哈希', '状态码/端口'];

  private palette(): ThemePalette {
    return getPalette(this.isDark);
  }

  aboutToAppear(): void {
    const rawParams: Object | undefined = router.getParams();
    if (rawParams !== undefined) {
      const p: CalcParams = rawParams as CalcParams;
      if (p.tab !== undefined) {
        this.activeTab = p.tab;
      }
    }
  }

  build() {
    Column() {
      Row({ space: 8 }) {
        Button('返回')
          .height(34)
          .fontSize(12)
          .backgroundColor(this.palette().bgInput)
          .fontColor(this.palette().textPrimary)
          .onClick(() => {
            router.back();
          })
        Text('运维触控计算器与字典')
          .fontSize(17)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.palette().textPrimary)
          .layoutWeight(1)
      }
      .width('100%')
      .padding({ left: 14, right: 14, top: 12, bottom: 10 })
      .backgroundColor(this.palette().bgCard)

      // Horizontal 6-Tab Bar
      Scroll() {
        Row({ space: 8 }) {
          ForEach(this.tabLabels, (label: string, idx: number) => {
            Text(label)
              .fontSize(12)
              .fontWeight(this.activeTab === idx ? FontWeight.Bold : FontWeight.Normal)
              .padding({ left: 12, right: 12, top: 7, bottom: 7 })
              .borderRadius(16)
              .backgroundColor(this.activeTab === idx ? this.palette().primary : this.palette().bgCard)
              .fontColor(this.activeTab === idx ? Color.White : this.palette().textSecondary)
              .onClick(() => {
                this.activeTab = idx;
              })
          }, (label: string) => label)
        }
        .padding({ left: 14, right: 14, top: 10, bottom: 4 })
      }
      .scrollable(ScrollDirection.Horizontal)
      .scrollBar(BarState.Off)
      .align(Alignment.Start)
      .width('100%')

      Scroll() {
        Column({ space: 14 }) {
          if (this.activeTab === 0) {
            ChmodCalcPanel()
          } else if (this.activeTab === 1) {
            CronCalcPanel()
          } else if (this.activeTab === 2) {
            CidrCalcPanel()
          } else if (this.activeTab === 3) {
            BaseCalcPanel()
          } else if (this.activeTab === 4) {
            HashCalcPanel()
          } else {
            DictCalcPanel()
          }
        }
        .padding(14)
        .width('100%')
        .constraintSize({ maxWidth: 840 })
      }
      .layoutWeight(1)
      .align(Alignment.Top)
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.palette().bgPage)
  }
}
