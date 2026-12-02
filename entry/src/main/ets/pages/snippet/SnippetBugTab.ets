import { router } from '@kit.ArkUI';
import { isWideScreen } from '../../common/BreakpointSystem';
import { AppColors, PAGE_SIZE, Routes, SNIPPET_CATEGORIES, SnippetRouteParams, TerminalRouteParams } from '../../common/Constants';
import { ThemePalette, getCardShadow, getPalette } from '../../common/ThemeManager';
import { copyToClipboard, formatErrorMessage, isDangerousCommand, showToast } from '../../common/Utils';
import { CommandBugDao } from '../../database/CommandBugDao';
import { HostDao } from '../../database/HostDao';
import { PrefsHelper } from '../../database/PrefsHelper';
import { BugStatus, CommandBugItem, EntryKind } from '../../model/CommandBugModel';
import { HostItem, sortHostsForCommandPicker } from '../../model/HostModel';
import { EmptyStateView, ErrorRetryView, LoadingStateView } from '../../components/CommonStateViews';
import { DangerCommandDialog, TargetHostPickerDialog } from '../../components/dialogs/CommonDialogs';

@Component
export struct SnippetBugTab {
  @StorageProp('currentBreakpoint') currentBreakpoint: string = 'sm';
  @StorageProp('darkMode') isDark: boolean = false;
  @Prop @Watch('onTickChanged') refreshTick: number = 0;

  @State currentKind: EntryKind = 'macro';
  @State selectedCategory: string = '全部';
  @State items: CommandBugItem[] = [];
  @State isLoading: boolean = true;
  @State isRefreshing: boolean = false;
  @State hasError: boolean = false;
  @State errorMsg: string = '';
  @State hasMore: boolean = true;
  @State offsetCount: number = 0;

  private dangerDialog: CustomDialogController | null = null;
  private hostPickerDialog: CustomDialogController | null = null;

  private palette(): ThemePalette {
    return getPalette(this.isDark);
  }

  private async openHostPickerForCommand(cmd: string): Promise<void> {
    try {
      const allHosts: HostItem[] = await HostDao.queryPage('全部', 0, 50);
      const lastHostId: number = await PrefsHelper.getInstance().getLastTerminalHostId();
      const sorted: HostItem[] = sortHostsForCommandPicker(allHosts, lastHostId);
      if (sorted.length === 0) {
        const routeParams: TerminalRouteParams = { initialCommand: cmd };
        router.pushUrl({ url: Routes.TERMINAL, params: routeParams });
        return;
      }
      this.hostPickerDialog = new CustomDialogController({
        builder: TargetHostPickerDialog({
          hosts: sorted,
          commandPreview: cmd,
          lastHostId: lastHostId,
          onSelectHost: (target: HostItem) => {
            if (target.id > 0 && target.mode !== 'local') {
              PrefsHelper.getInstance().setLastTerminalHostId(target.id).catch(() => {});
            }
            const routeParams: TerminalRouteParams = {
              hostId: target.id,
              hostMode: target.mode,
              initialCommand: cmd
            };
            router.pushUrl({
              url: Routes.TERMINAL,
              params: routeParams
            });
          }
        }),
        autoCancel: true
      });
      this.hostPickerDialog.open();
    } catch (_err) {
      const routeParams: TerminalRouteParams = { initialCommand: cmd };
      router.pushUrl({ url: Routes.TERMINAL, params: routeParams });
    }
  }

  private launchCommandToTerminal(cmd: string): void {
    const danger: string = isDangerousCommand(cmd);
    if (danger !== '') {
      this.dangerDialog = new CustomDialogController({
        builder: DangerCommandDialog({
          commandText: cmd,
          reason: danger,
          onConfirmExecute: () => {
            this.openHostPickerForCommand(cmd);
          }
        }),
        autoCancel: true
      });
      this.dangerDialog.open();
      return;
    }
    this.openHostPickerForCommand(cmd);
  }

  aboutToAppear(): void {
    this.loadInitial(false);
  }

  onTickChanged(): void {
    this.loadInitial(true);
  }

  async loadInitial(silent: boolean = false): Promise<void> {
    if (!silent) {
      this.isLoading = true;
    }
    this.hasError = false;
    try {
      const simError: boolean = await PrefsHelper.getInstance().getSimulateLoadError();
      if (simError) {
        this.hasError = true;
        this.errorMsg = '模拟加载失败已触发，可点击重试或前往「我的 -> 关于 -> 开发者选项」关闭。';
        return;
      }
      const fetchLimit: number = silent && this.items.length > PAGE_SIZE ? this.items.length : PAGE_SIZE;
      const rows: CommandBugItem[] = await CommandBugDao.queryPage(
        this.currentKind,
        this.selectedCategory,
        0,
        fetchLimit
      );
      this.items = rows;
      this.offsetCount = rows.length;
      this.hasMore = rows.length === fetchLimit;
    } catch (err) {
      this.hasError = true;
      this.errorMsg = `查询知识库异常: ${formatErrorMessage(err, '数据库查询失败')}`;
    } finally {
      this.isLoading = false;
      this.isRefreshing = false;
    }
  }

  async loadMore(): Promise<void> {
    if (!this.hasMore || this.isLoading) {
      return;
    }
    try {
      const more: CommandBugItem[] = await CommandBugDao.queryPage(
        this.currentKind,
        this.selectedCategory,
        this.offsetCount,
        PAGE_SIZE
      );
      if (more.length === 0) {
        this.hasMore = false;
        return;
      }
      const merged: CommandBugItem[] = [];
      for (let i = 0; i < this.items.length; i++) {
        merged.push(this.items[i]);
      }
      for (let i = 0; i < more.length; i++) {
        merged.push(more[i]);
      }
      this.items = merged;
      this.offsetCount = merged.length;
      this.hasMore = more.length === PAGE_SIZE;
    } catch (_err) {
      showToast('加载更多失败');
    }
  }

  @Builder
  SwipeDeleteAction(item: CommandBugItem) {
    Button('删除')
      .backgroundColor(AppColors.DANGER)
      .fontColor(Color.White)
      .height('100%')
      .width(70)
      .onClick(async () => {
        await CommandBugDao.deleteById(item.id);
        showToast('已删除记录');
        await this.loadInitial();
      })
  }

  build() {
    Column() {
      // Header
      Row({ space: 8 }) {
        Text('指令与排错库')
          .fontSize(19)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.palette().textPrimary)
          .maxLines(1)
          .layoutWeight(1)

        Button('搜索')
          .height(32)
          .fontSize(12)
          .padding({ left: 10, right: 10 })
          .backgroundColor(this.palette().bgInput)
          .fontColor(this.palette().textPrimary)
          .onClick(() => {
            router.pushUrl({ url: Routes.GLOBAL_SEARCH });
          })

        Button('+ 新建')
          .height(32)
          .fontSize(12)
          .padding({ left: 11, right: 11 })
          .backgroundColor(this.palette().primary)
          .fontColor(Color.White)
          .onClick(() => {
            const routeParams: SnippetRouteParams = { kind: this.currentKind };
            router.pushUrl({
              url: Routes.SNIPPET_DETAIL,
              params: routeParams
            });
          })
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 14, bottom: 10 })
      .backgroundColor(this.palette().bgCard)

      // Kind Segmented Switch
      Row({ space: 8 }) {
        Button('运维指令宏')
          .layoutWeight(1)
          .height(36)
          .fontSize(13)
          .backgroundColor(this.currentKind === 'macro' ? this.palette().primary : this.palette().bgCard)
          .fontColor(this.currentKind === 'macro' ? Color.White : this.palette().textSecondary)
          .onClick(() => {
            this.currentKind = 'macro';
            this.loadInitial();
          })

        Button('排错踩坑日志')
          .layoutWeight(1)
          .height(36)
          .fontSize(13)
          .backgroundColor(this.currentKind === 'bug' ? this.palette().primary : this.palette().bgCard)
          .fontColor(this.currentKind === 'bug' ? Color.White : this.palette().textSecondary)
          .onClick(() => {
            this.currentKind = 'bug';
            this.loadInitial();
          })
      }
      .padding({ left: 14, right: 14, top: 10, bottom: 4 })

      // Category filter pills
      Scroll() {
        Row({ space: 8 }) {
          ForEach(SNIPPET_CATEGORIES, (cat: string) => {
            Text(cat)
              .fontSize(12)
              .padding({ left: 12, right: 12, top: 6, bottom: 6 })
              .borderRadius(14)
              .backgroundColor(this.selectedCategory === cat ? this.palette().primaryLight : this.palette().bgCard)
              .fontColor(this.selectedCategory === cat ? this.palette().primary : this.palette().textSecondary)
              .onClick(() => {
                this.selectedCategory = cat;
                this.loadInitial();
              })
          }, (cat: string) => cat)
        }
        .padding({ left: 14, right: 14, top: 6, bottom: 6 })
      }
      .scrollable(ScrollDirection.Horizontal)
      .scrollBar(BarState.Off)
      .align(Alignment.Start)
      .width('100%')

      if (this.isLoading && !this.isRefreshing) {
        LoadingStateView({ message: '正在加载知识库...' })
      } else if (this.hasError) {
        ErrorRetryView({
          message: this.errorMsg,
          onRetry: () => {
            this.loadInitial();
          }
        })
      } else {
        Refresh({ refreshing: $$this.isRefreshing }) {
          if (this.items.length === 0) {
            List() {
              ListItem() {
                EmptyStateView({
                  title: '该分类下暂无记录',
                  subtitle: '可切换分类或点击右上角「+ 新建」录入常用命令与排错经验',
                  actionLabel: '新建条目',
                  onAction: () => {
                    const routeParams: SnippetRouteParams = { kind: this.currentKind };
                    router.pushUrl({
                      url: Routes.SNIPPET_DETAIL,
                      params: routeParams
                    });
                  }
                })
              }
            }
            .width('100%')
            .height('100%')
          } else {
            Column() {
              List({ space: 10 }) {
                ForEach(this.items, (item: CommandBugItem) => {
                  ListItem() {
                    Column({ space: 8 }) {
                      Row({ space: 8 }) {
                        Text(item.category)
                          .fontSize(11)
                          .padding({ left: 8, right: 8, top: 3, bottom: 3 })
                          .borderRadius(6)
                          .backgroundColor(this.palette().primaryLight)
                          .fontColor(this.palette().primary)

                        Text(item.title)
                          .fontSize(15)
                          .fontWeight(FontWeight.Bold)
                          .fontColor(this.palette().textPrimary)
                          .layoutWeight(1)
                          .maxLines(1)
                          .textOverflow({ overflow: TextOverflow.Ellipsis })

                        if (item.kind === 'bug') {
                          Text(item.status === 'resolved' ? '已解决' : '排查中')
                            .fontSize(11)
                            .padding({ left: 8, right: 8, top: 3, bottom: 3 })
                            .borderRadius(10)
                            .backgroundColor(item.status === 'resolved' ? this.palette().successBg : this.palette().warningBg)
                            .fontColor(item.status === 'resolved' ? AppColors.SUCCESS : AppColors.WARNING)
                            .onClick(async () => {
                              const nextStatus: BugStatus = item.status === 'resolved' ? 'open' : 'resolved';
                              await CommandBugDao.toggleStatus(item.id, nextStatus);
                              showToast(nextStatus === 'resolved' ? '已标记为已解决' : '已切换为排查中');
                              await this.loadInitial();
                            })
                        }
                      }

                      Text(item.commandText)
                        .width('100%')
                        .padding(8)
                        .fontSize(12)
                        .fontFamily('monospace')
                        .fontColor(AppColors.TEXT_TERMINAL_CYAN)
                        .backgroundColor(AppColors.BG_TERMINAL)
                        .borderRadius(8)
                        .maxLines(2)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })

                      if (item.note !== '') {
                        Text(item.note)
                          .fontSize(12)
                          .fontColor(this.palette().textSecondary)
                          .maxLines(2)
                          .textOverflow({ overflow: TextOverflow.Ellipsis })
                      }

                      Row({ space: 8 }) {
                        Button('复制')
                          .height(30)
                          .fontSize(11)
                          .backgroundColor(this.palette().bgInput)
                          .fontColor(this.palette().textPrimary)
                          .onClick(() => {
                            copyToClipboard(item.commandText, '命令已复制');
                          })

                        Button('发往终端')
                          .height(30)
                          .fontSize(11)
                          .backgroundColor(this.palette().primaryLight)
                          .fontColor(this.palette().primary)
                          .onClick(() => {
                            this.launchCommandToTerminal(item.commandText);
                          })

                        Blank()

                        Text(item.isFavorite ? '★ 已收藏' : '☆ 收藏')
                          .fontSize(12)
                          .fontColor(item.isFavorite ? AppColors.WARNING : this.palette().textMuted)
                          .onClick(async () => {
                            await CommandBugDao.toggleFavorite(item.id, !item.isFavorite);
                            showToast(item.isFavorite ? '已取消收藏' : '已加入收藏');
                            await this.loadInitial();
                          })
                      }
                      .width('100%')
                    }
                    .width('100%')
                    .padding(14)
                    .backgroundColor(this.palette().bgCard)
                    .borderRadius(12)
                    .shadow(getCardShadow(this.isDark))
                    .alignItems(HorizontalAlign.Start)
                    .onClick(() => {
                      const routeParams: SnippetRouteParams = { id: item.id, kind: item.kind };
                      router.pushUrl({
                        url: Routes.SNIPPET_DETAIL,
                        params: routeParams
                      });
                    })
                  }
                  .swipeAction({ end: this.SwipeDeleteAction(item) })
                }, (item: CommandBugItem) => `${item.id}_${item.updatedAt}_${item.status}_${item.isFavorite}`)
              }
              .width('100%')
              .layoutWeight(1)
              .lanes(isWideScreen(this.currentBreakpoint) ? 2 : 1, 12)
              .padding({ left: 14, right: 14 })
              .onReachEnd(() => {
                this.loadMore();
              })

              Text(this.hasMore ? '上拉触底加载更多条目...' : `— 已加载全部 ${this.items.length} 条记录 —`)
                .width('100%')
                .textAlign(TextAlign.Center)
                .fontSize(11)
                .fontColor(this.palette().textMuted)
                .padding({ top: 6, bottom: 8 })
            }
            .width('100%')
            .height('100%')
          }
        }
        .layoutWeight(1)
        .onRefreshing(() => {
          this.isRefreshing = true;
          this.loadInitial();
        })
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.palette().bgPage)
  }
}
