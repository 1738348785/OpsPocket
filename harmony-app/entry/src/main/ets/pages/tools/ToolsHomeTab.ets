import { router } from '@kit.ArkUI';
import { isWideScreen } from '../../common/BreakpointSystem';
import { AppColors, CalcRouteParams, Routes } from '../../common/Constants';
import { ThemePalette, getCardShadow, getPalette } from '../../common/ThemeManager';
import { copyToClipboard, formatShortTime, showToast } from '../../common/Utils';
import { ToolHistoryDao } from '../../database/ToolHistoryDao';
import { ToolHistoryItem } from '../../model/ToolHistoryModel';
import { EmptyStateView } from '../../components/CommonStateViews';

interface ToolGridEntry {
  key: string;
  badge: string;
  title: string;
  subtitle: string;
  route: string;
  calcTab: number;
}

@Component
export struct ToolsHomeTab {
  @StorageProp('currentBreakpoint') currentBreakpoint: string = 'sm';
  @StorageProp('darkMode') isDark: boolean = false;
  @Prop @Watch('onTickChanged') refreshTick: number = 0;

  @State nowSec: number = Math.floor(Date.now() / 1000);
  @State historyList: ToolHistoryItem[] = [];
  private timerId: number = -1;

  private readonly gridItems: ToolGridEntry[] = [
    { key: 'probe', badge: 'TCP', title: 'TCP / HTTP 探针', subtitle: '单端口与批量端口扫描', route: Routes.NET_PROBE, calcTab: 0 },
    { key: 'chmod', badge: '755', title: 'chmod 权限勾选', subtitle: '九宫格秒算 rwx 权限', route: Routes.OPS_CALC, calcTab: 0 },
    { key: 'cron', badge: 'CRON', title: 'Cron 表达式生成', subtitle: '点选预设 + 中文释义', route: Routes.OPS_CALC, calcTab: 1 },
    { key: 'cidr', badge: '/24', title: 'IPv4 / CIDR 子网', subtitle: '掩码、广播与可用主机', route: Routes.OPS_CALC, calcTab: 2 },
    { key: 'base', badge: '0xFF', title: '进制与原反补码', subtitle: '四进制输入与 MB/MiB', route: Routes.OPS_CALC, calcTab: 3 },
    { key: 'hash', badge: 'SHA', title: '编解码 · 哈希 · UUID', subtitle: 'Base64·URL·MD5·SHA256', route: Routes.OPS_CALC, calcTab: 4 }
  ];

  private palette(): ThemePalette {
    return getPalette(this.isDark);
  }

  aboutToAppear(): void {
    this.loadHistory();
    this.timerId = setInterval(() => {
      this.nowSec = Math.floor(Date.now() / 1000);
    }, 1000);
  }

  aboutToDisappear(): void {
    if (this.timerId !== -1) {
      clearInterval(this.timerId);
      this.timerId = -1;
    }
  }

  onTickChanged(): void {
    this.loadHistory();
  }

  async loadHistory(): Promise<void> {
    this.historyList = await ToolHistoryDao.queryRecent(30);
  }

  build() {
    Column() {
      // Header
      Row() {
        Column({ space: 2 }) {
          Text('运维实用工具箱')
            .fontSize(20)
            .fontWeight(FontWeight.Bold)
            .fontColor(this.palette().textPrimary)
          Text('触控优先 · 原生网络探针与加密计算')
            .fontSize(12)
            .fontColor(this.palette().textSecondary)
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 14, bottom: 10 })
      .backgroundColor(this.palette().bgCard)

      Scroll() {
        Column({ space: 14 }) {
          // Live Unix Timestamp Card
          Row({ space: 10 }) {
            Column({ space: 2 }) {
              Text('实时 Unix 时间戳（点击复制）')
                .fontSize(11)
                .fontColor(AppColors.TEXT_MUTED)
              Text(`${this.nowSec} s`)
                .fontSize(20)
                .fontWeight(FontWeight.Bold)
                .fontFamily('monospace')
                .fontColor(AppColors.TEXT_TERMINAL_CYAN)
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)

            Button('复制秒')
              .height(32)
              .fontSize(12)
              .backgroundColor(AppColors.BG_TERMINAL_BAR)
              .fontColor(Color.White)
              .onClick(() => {
                copyToClipboard(`${this.nowSec}`, '已复制秒级时间戳');
              })

            Button('复制毫秒')
              .height(32)
              .fontSize(12)
              .backgroundColor(this.palette().primary)
              .fontColor(Color.White)
              .onClick(() => {
                copyToClipboard(`${Date.now()}`, '已复制毫秒级时间戳');
              })
          }
          .width('100%')
          .padding(14)
          .backgroundColor(AppColors.BG_TERMINAL)
          .borderRadius(12)
          .shadow(getCardShadow(this.isDark))

          // Symmetrical 6-card Grid (2x3 on Phone, 3x2 on Tablet)
          Grid() {
            ForEach(this.gridItems, (entry: ToolGridEntry) => {
              GridItem() {
                Column({ space: 6 }) {
                  Text(entry.badge)
                    .fontSize(11)
                    .fontWeight(FontWeight.Bold)
                    .padding({ left: 8, right: 8, top: 3, bottom: 3 })
                    .borderRadius(6)
                    .backgroundColor(this.palette().primaryLight)
                    .fontColor(this.palette().primary)
                  Text(entry.title)
                    .fontSize(14)
                    .fontWeight(FontWeight.Bold)
                    .fontColor(this.palette().textPrimary)
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                  Text(entry.subtitle)
                    .fontSize(11)
                    .fontColor(this.palette().textSecondary)
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                }
                .width('100%')
                .padding(12)
                .backgroundColor(this.palette().bgCard)
                .borderRadius(12)
                .shadow(getCardShadow(this.isDark))
                .alignItems(HorizontalAlign.Start)
                .onClick(() => {
                  const routeParams: CalcRouteParams = { tab: entry.calcTab };
                  router.pushUrl({
                    url: entry.route,
                    params: routeParams
                  });
                })
              }
            }, (entry: ToolGridEntry) => entry.key)
          }
          .columnsTemplate(isWideScreen(this.currentBreakpoint) ? '1fr 1fr 1fr' : '1fr 1fr')
          .columnsGap(10)
          .rowsGap(10)
          .width('100%')
          .height(isWideScreen(this.currentBreakpoint) ? 186 : 276)

          // HTTP Status & Common Port Quick Dictionary Banner
          Row({ space: 10 }) {
            Text('DICT')
              .fontSize(11)
              .fontWeight(FontWeight.Bold)
              .padding({ left: 8, right: 8, top: 4, bottom: 4 })
              .borderRadius(6)
              .backgroundColor(this.palette().warningBg)
              .fontColor(AppColors.WARNING)
            Column({ space: 2 }) {
              Text('HTTP 状态码 & 常见服务端口速查字典')
                .fontSize(14)
                .fontWeight(FontWeight.Bold)
                .fontColor(this.palette().textPrimary)
              Text('秒查 502/504/403 排查方向与 22/3306/6379 等端口')
                .fontSize(11)
                .fontColor(this.palette().textSecondary)
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)
            Text('进入 ›')
              .fontSize(12)
              .fontColor(this.palette().primary)
          }
          .width('100%')
          .padding(12)
          .backgroundColor(this.palette().bgCard)
          .borderRadius(12)
          .shadow(getCardShadow(this.isDark))
          .onClick(() => {
            const routeParams: CalcRouteParams = { tab: 5 };
            router.pushUrl({
              url: Routes.OPS_CALC,
              params: routeParams
            });
          })

          // History Section Header
          Row() {
            Text('最近探测与计算历史（RdbStore）')
              .fontSize(15)
              .fontWeight(FontWeight.Bold)
              .fontColor(this.palette().textPrimary)
              .layoutWeight(1)
            if (this.historyList.length > 0) {
              Text('清空历史')
                .fontSize(12)
                .fontColor(AppColors.DANGER)
                .onClick(async () => {
                  await ToolHistoryDao.clearAll();
                  await this.loadHistory();
                  showToast('已清空工具历史');
                })
            }
          }
          .width('100%')

          if (this.historyList.length === 0) {
            EmptyStateView({
              title: '暂无工具执行记录',
              subtitle: '在探针或计算器保存结果后将自动沉淀在这里'
            })
          } else {
            Column({ space: 8 }) {
              ForEach(this.historyList, (hist: ToolHistoryItem) => {
                Row({ space: 10 }) {
                  Text(hist.toolType.toUpperCase())
                    .fontSize(10)
                    .fontWeight(FontWeight.Bold)
                    .padding({ left: 6, right: 6, top: 3, bottom: 3 })
                    .borderRadius(6)
                    .backgroundColor(this.palette().primaryLight)
                    .fontColor(this.palette().primary)

                  Column({ space: 2 }) {
                    Text(hist.inputSummary)
                      .fontSize(13)
                      .fontWeight(FontWeight.Medium)
                      .fontColor(this.palette().textPrimary)
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                    Text(hist.outputSummary)
                      .fontSize(11)
                      .fontColor(this.palette().textSecondary)
                      .maxLines(2)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                    Text(formatShortTime(hist.createdAt))
                      .fontSize(10)
                      .fontColor(this.palette().textMuted)
                  }
                  .alignItems(HorizontalAlign.Start)
                  .layoutWeight(1)

                  Button('删')
                    .height(28)
                    .fontSize(11)
                    .backgroundColor(this.palette().bgInput)
                    .fontColor(AppColors.DANGER)
                    .onClick(async () => {
                      await ToolHistoryDao.deleteById(hist.id);
                      await this.loadHistory();
                      showToast('已删除记录');
                    })
                }
                .width('100%')
                .padding(12)
                .backgroundColor(this.palette().bgCard)
                .borderRadius(10)
                .shadow(getCardShadow(this.isDark))
                .onClick(() => {
                  copyToClipboard(`${hist.inputSummary} -> ${hist.outputSummary}`, '已复制结果');
                })
              }, (hist: ToolHistoryItem) => `${hist.id}_${hist.createdAt}`)
            }
          }
        }
        .width('100%')
        .constraintSize({ maxWidth: 960 })
        .padding(14)
      }
      .layoutWeight(1)
      .align(Alignment.Top)
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.palette().bgPage)
  }
}
