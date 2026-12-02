import { router } from '@kit.ArkUI';
import { isWideScreen } from '../../common/BreakpointSystem';
import { AppColors, CalcRouteParams, Routes, TerminalRouteParams } from '../../common/Constants';
import { ThemePalette, getCardShadow, getPalette } from '../../common/ThemeManager';
import { copyToClipboard, formatShortTime, padTwo, showToast } from '../../common/Utils';
import { ToolHistoryDao } from '../../database/ToolHistoryDao';
import { ToolHistoryItem } from '../../model/ToolHistoryModel';
import { EmptyStateView } from '../../components/CommonStateViews';
import { ConfirmActionDialog } from '../../components/dialogs/CommonDialogs';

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
  private clearHistoryDialog: CustomDialogController | null = null;

  private readonly gridItems: ToolGridEntry[] = [
    { key: 'probe', badge: 'NET', title: '网络诊断探针', subtitle: 'TCP 扫描 / HTTP / DNS / TLS', route: Routes.NET_PROBE, calcTab: 0 },
    { key: 'chmod', badge: '755', title: 'chmod 权限计算', subtitle: '九宫格 rwx 八进制转换', route: Routes.OPS_CALC, calcTab: 0 },
    { key: 'cron', badge: 'CRON', title: 'Cron 表达式', subtitle: '定时预设与中文释义', route: Routes.OPS_CALC, calcTab: 1 },
    { key: 'cidr', badge: '/24', title: 'IPv4 / CIDR 子网', subtitle: '掩码、广播与可用主机', route: Routes.OPS_CALC, calcTab: 2 },
    { key: 'base', badge: 'HEX', title: '进制与位运算', subtitle: '四进制与存储单位换算', route: Routes.OPS_CALC, calcTab: 3 },
    { key: 'hash', badge: 'SHA', title: '编码 · 哈希 · UUID', subtitle: 'Base64 / URL / 摘要', route: Routes.OPS_CALC, calcTab: 4 }
  ];

  private palette(): ThemePalette {
    return getPalette(this.isDark);
  }

  private formatLiveClock(): string {
    const d: Date = new Date(this.nowSec * 1000);
    return `${padTwo(d.getHours())}:${padTwo(d.getMinutes())}:${padTwo(d.getSeconds())}`;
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
    try {
      this.historyList = await ToolHistoryDao.queryRecent(30);
    } catch (_err) {
      // Ignore query failure before database is ready
    }
  }

  build() {
    Column() {
      // Header
      Column({ space: 2 }) {
        Text('工具箱')
          .fontSize(20)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.palette().textPrimary)
        Text('网络探针与运维计算')
          .fontSize(12)
          .fontColor(this.palette().textSecondary)
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
      .padding({ left: 16, right: 16, top: 14, bottom: 10 })
      .backgroundColor(this.palette().bgCard)
      .border({ width: { bottom: 0.5 }, color: this.palette().border })

      Scroll() {
        Column({ space: 14 }) {
          // Clean 2-row Unix Timestamp Card (prevents number/unit wrapping)
          Column({ space: 8 }) {
            Row({ space: 6 }) {
              Text('Unix 时间戳')
                .fontSize(12)
                .fontColor(this.palette().textMuted)
              Blank()
              Button('复制秒')
                .height(28)
                .fontSize(11)
                .padding({ left: 10, right: 10 })
                .backgroundColor(this.palette().bgInput)
                .fontColor(this.palette().textPrimary)
                .onClick(() => {
                  copyToClipboard(`${this.nowSec}`, '已复制秒级时间戳');
                })

              Button('复制毫秒')
                .height(28)
                .fontSize(11)
                .padding({ left: 10, right: 10 })
                .backgroundColor(this.palette().primaryLight)
                .fontColor(this.palette().primary)
                .onClick(() => {
                  copyToClipboard(`${Date.now()}`, '已复制毫秒级时间戳');
                })
            }
            .width('100%')
            .alignItems(VerticalAlign.Center)

            Row() {
              Row({ space: 4 }) {
                Text(`${this.nowSec}`)
                  .fontSize(24)
                  .fontWeight(FontWeight.Bold)
                  .fontFamily('monospace')
                  .fontColor(this.palette().textPrimary)
                  .maxLines(1)
                Text('s')
                  .fontSize(13)
                  .fontFamily('monospace')
                  .fontColor(this.palette().textMuted)
                  .margin({ bottom: 2 })
              }
              .alignItems(VerticalAlign.Bottom)

              Blank()

              Text(this.formatLiveClock())
                .fontSize(12)
                .fontFamily('monospace')
                .fontColor(this.palette().textMuted)
            }
            .width('100%')
            .alignItems(VerticalAlign.Bottom)
          }
          .width('100%')
          .padding(14)
          .backgroundColor(this.palette().bgCard)
          .borderRadius(14)
          .shadow(getCardShadow(this.isDark))

          // Local Network & Tools Terminal Hero Card
          Column({ space: 8 }) {
            Row({ space: 8 }) {
              Text('LOCAL')
                .fontSize(10)
                .fontWeight(FontWeight.Bold)
                .fontFamily('monospace')
                .padding({ left: 7, right: 7, top: 3, bottom: 3 })
                .borderRadius(6)
                .backgroundColor(this.palette().primaryLight)
                .fontColor(AppColors.CYAN)
              Text('本机网络与工具终端')
                .fontSize(15)
                .fontWeight(FontWeight.Bold)
                .fontColor(this.palette().textPrimary)
                .layoutWeight(1)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
              Text('真机沙箱')
                .fontSize(10)
                .padding({ left: 7, right: 7, top: 3, bottom: 3 })
                .borderRadius(6)
                .backgroundColor(AppColors.BG_TERMINAL)
                .fontColor(AppColors.TEXT_TERMINAL_GREEN)
            }
            .width('100%')

            Text('无需外部服务器：支持 ping / tcping / dns / tls 证书 / scan / curl / ifconfig / netcheck 与 ~/local_home 文件管理')
              .fontSize(11)
              .lineHeight(17)
              .fontColor(this.palette().textMuted)
              .width('100%')

            Row({ space: 8 }) {
              Button('$_ 打开 Local 终端')
                .layoutWeight(1)
                .height(34)
                .fontSize(12)
                .backgroundColor(AppColors.BG_TERMINAL)
                .fontColor(AppColors.TEXT_TERMINAL_CYAN)
                .onClick(() => {
                  const routeParams: TerminalRouteParams = { hostMode: 'local' };
                  router.pushUrl({
                    url: Routes.TERMINAL,
                    params: routeParams
                  });
                })
              Button('一键网络体检')
                .height(34)
                .fontSize(12)
                .padding({ left: 12, right: 12 })
                .backgroundColor(this.palette().primaryLight)
                .fontColor(this.palette().primary)
                .onClick(() => {
                  const routeParams: TerminalRouteParams = {
                    hostMode: 'local',
                    initialCommand: 'netcheck',
                    autoExecute: true
                  };
                  router.pushUrl({
                    url: Routes.TERMINAL,
                    params: routeParams
                  });
                })
            }
            .width('100%')
          }
          .width('100%')
          .padding(14)
          .backgroundColor(this.palette().bgCard)
          .borderRadius(14)
          .shadow(getCardShadow(this.isDark))

          // Calm 6-card Tool Grid (2x3 on Phone, 3x2 on Tablet)
          Grid() {
            ForEach(this.gridItems, (entry: ToolGridEntry) => {
              GridItem() {
                Column({ space: 6 }) {
                  Text(entry.badge)
                    .fontSize(10)
                    .fontWeight(FontWeight.Medium)
                    .fontFamily('monospace')
                    .padding({ left: 7, right: 7, top: 2, bottom: 2 })
                    .borderRadius(6)
                    .backgroundColor(this.palette().bgInput)
                    .fontColor(this.palette().textSecondary)
                  Text(entry.title)
                    .fontSize(14)
                    .fontWeight(FontWeight.Bold)
                    .fontColor(this.palette().textPrimary)
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                  Text(entry.subtitle)
                    .fontSize(11)
                    .fontColor(this.palette().textMuted)
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                }
                .width('100%')
                .padding(12)
                .backgroundColor(this.palette().bgCard)
                .borderRadius(14)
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
          .height(isWideScreen(this.currentBreakpoint) ? 190 : 284)

          // HTTP Status & Common Port Quick Reference Card
          Row({ space: 10 }) {
            Text('HTTP')
              .fontSize(10)
              .fontWeight(FontWeight.Medium)
              .fontFamily('monospace')
              .padding({ left: 7, right: 7, top: 3, bottom: 3 })
              .borderRadius(6)
              .backgroundColor(this.palette().bgInput)
              .fontColor(this.palette().textSecondary)
            Column({ space: 2 }) {
              Text('HTTP 状态码与常用端口')
                .fontSize(14)
                .fontWeight(FontWeight.Bold)
                .fontColor(this.palette().textPrimary)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
              Text('502 / 504 / 403 排查与 22 / 3306 / 6379 速查')
                .fontSize(11)
                .fontColor(this.palette().textMuted)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)
            Text('›')
              .fontSize(18)
              .fontColor(this.palette().textMuted)
          }
          .width('100%')
          .padding(14)
          .backgroundColor(this.palette().bgCard)
          .borderRadius(14)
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
            Text('最近记录')
              .fontSize(14)
              .fontWeight(FontWeight.Bold)
              .fontColor(this.palette().textPrimary)
              .layoutWeight(1)
            if (this.historyList.length > 0) {
              Text('清空')
                .fontSize(12)
                .fontColor(this.palette().textMuted)
                .onClick(() => {
                  this.clearHistoryDialog = new CustomDialogController({
                    builder: ConfirmActionDialog({
                      title: '确认清空工具历史',
                      message: `确定要清空全部 ${this.historyList.length} 条工具执行记录吗？该操作不可撤销。`,
                      confirmLabel: '确认清空',
                      isDanger: true,
                      onConfirm: async () => {
                        await ToolHistoryDao.clearAll();
                        await this.loadHistory();
                        showToast('已清空记录');
                      }
                    }),
                    autoCancel: true
                  });
                  this.clearHistoryDialog.open();
                })
            }
          }
          .width('100%')
          .padding({ left: 2, right: 2, top: 4 })

          if (this.historyList.length === 0) {
            EmptyStateView({
              title: '暂无工具执行记录',
              subtitle: '在探针或计算器保存结果后将自动记录在这里'
            })
          } else {
            Column({ space: 8 }) {
              ForEach(this.historyList, (hist: ToolHistoryItem) => {
                Row({ space: 10 }) {
                  Text(hist.toolType.toUpperCase())
                    .fontSize(10)
                    .fontWeight(FontWeight.Medium)
                    .fontFamily('monospace')
                    .padding({ left: 6, right: 6, top: 3, bottom: 3 })
                    .borderRadius(6)
                    .backgroundColor(this.palette().bgInput)
                    .fontColor(this.palette().textSecondary)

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

                  Button('删除')
                    .type(ButtonType.Normal)
                    .height(28)
                    .fontSize(11)
                    .padding({ left: 8, right: 8 })
                    .borderRadius(6)
                    .backgroundColor(Color.Transparent)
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
                .borderRadius(12)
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
