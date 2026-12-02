import { router } from '@kit.ArkUI';
import { isWideScreen } from '../../common/BreakpointSystem';
import { AppColors, HOST_GROUPS, PAGE_SIZE, ProbeRouteParams, Routes, SftpRouteParams, TerminalRouteParams } from '../../common/Constants';
import { ThemePalette, getCardShadow, getPalette } from '../../common/ThemeManager';
import { copyToClipboard, formatErrorMessage, showToast } from '../../common/Utils';
import { HostDao } from '../../database/HostDao';
import { PrefsHelper } from '../../database/PrefsHelper';
import { HostItem, createDefaultHost } from '../../model/HostModel';
import { MockShellTransport } from '../../services/MockShellTransport';
import { TERMINAL_SESSIONS_TICK_KEY, TerminalSessionManager, TerminalSessionSummary } from '../../services/TerminalSessionManager';
import { EmptyStateView, ErrorRetryView, LoadingStateView } from '../../components/CommonStateViews';
import { HostEditDialog } from '../../components/dialogs/HostEditDialog';

@Component
export struct HostListTab {
  @StorageProp('currentBreakpoint') currentBreakpoint: string = 'sm';
  @StorageProp('darkMode') isDark: boolean = false;
  @StorageProp(TERMINAL_SESSIONS_TICK_KEY) @Watch('onSessionsTickChanged') sessionsTick: number = 0;
  @Prop @Watch('onTickChanged') refreshTick: number = 0;

  @State hosts: HostItem[] = [];
  @State activeSessions: TerminalSessionSummary[] = [];
  @State selectedGroup: string = '全部';
  @State isLoading: boolean = true;
  @State isRefreshing: boolean = false;
  @State hasError: boolean = false;
  @State errorMsg: string = '';
  @State hasMore: boolean = true;
  @State offsetCount: number = 0;
  @State totalHostCount: number = 0;
  @State sshEngineHint: string = '';

  private editingTarget: HostItem = createDefaultHost();
  private editingIsEdit: boolean = false;
  private dialogController: CustomDialogController | null = null;

  aboutToAppear(): void {
    this.syncActiveSessions();
    this.loadInitial(false);
  }

  onTickChanged(): void {
    this.syncActiveSessions();
    this.loadInitial(true);
  }

  onSessionsTickChanged(): void {
    this.syncActiveSessions();
  }

  private syncActiveSessions(): void {
    this.activeSessions = TerminalSessionManager.getInstance().listSummaries();
  }

  private isHostSessionActive(item: HostItem): boolean {
    const key: string = TerminalSessionManager.buildSessionKey(item);
    for (let i = 0; i < this.activeSessions.length; i++) {
      if (this.activeSessions[i].sessionKey === key && this.activeSessions[i].isConnected) {
        return true;
      }
    }
    return false;
  }

  private palette(): ThemePalette {
    return getPalette(this.isDark);
  }

  private getHostSummaryText(): string {
    let localCnt: number = 0;
    let sandboxCnt: number = 0;
    let sshCnt: number = 0;
    for (let i = 0; i < this.hosts.length; i++) {
      if (this.hosts[i].mode === 'local') {
        localCnt += 1;
      } else if (this.hosts[i].mode === 'sandbox') {
        sandboxCnt += 1;
      } else {
        sshCnt += 1;
      }
    }
    const totalSuffix: string = this.totalHostCount > this.hosts.length ? `共 ${this.totalHostCount} 台 · ` : '';
    const modeSuffix: string = this.sshEngineHint !== '' ? ` · ${this.sshEngineHint}` : '';
    return `${totalSuffix}已显示 ${this.hosts.length} 台 · 本机 ${localCnt} · 沙箱 ${sandboxCnt} · SSH ${sshCnt}${modeSuffix}`;
  }

  async loadInitial(silent: boolean = false): Promise<void> {
    if (!silent) {
      this.isLoading = true;
    }
    this.hasError = false;
    try {
      const prefs: PrefsHelper = PrefsHelper.getInstance();
      const sshLive: boolean = await prefs.getSshLiveMode();
      this.sshEngineHint = sshLive ? '' : '全局演练模式';
      const simError: boolean = await prefs.getSimulateLoadError();
      if (simError) {
        this.hasError = true;
        this.errorMsg = '已开启「模拟加载异常」，可前往「我的 -> 关于 -> 开发者选项」关闭或点击重试。';
        this.isLoading = false;
        this.isRefreshing = false;
        return;
      }
      const fetchLimit: number = silent && this.hosts.length > PAGE_SIZE ? this.hosts.length : PAGE_SIZE;
      const rows: HostItem[] = await HostDao.queryPage(this.selectedGroup, 0, fetchLimit);
      this.totalHostCount = await HostDao.count();
      this.hosts = rows;
      this.offsetCount = rows.length;
      this.hasMore = rows.length === fetchLimit;
    } catch (err) {
      this.hasError = true;
      this.errorMsg = `读取主机列表异常: ${formatErrorMessage(err, '数据库读取失败')}`;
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
      const more: HostItem[] = await HostDao.queryPage(this.selectedGroup, this.offsetCount, PAGE_SIZE);
      if (more.length === 0) {
        this.hasMore = false;
        return;
      }
      const merged: HostItem[] = [];
      for (let i = 0; i < this.hosts.length; i++) {
        merged.push(this.hosts[i]);
      }
      for (let i = 0; i < more.length; i++) {
        merged.push(more[i]);
      }
      this.hosts = merged;
      this.offsetCount = merged.length;
      this.hasMore = more.length === PAGE_SIZE;
    } catch (_err) {
      showToast('加载更多主机失败');
    }
  }

  private openHostDialog(item: HostItem, isEdit: boolean): void {
    this.editingTarget = item;
    this.editingIsEdit = isEdit;
    this.dialogController = new CustomDialogController({
      builder: HostEditDialog({
        initialHost: this.editingTarget,
        isEdit: this.editingIsEdit,
        onConfirm: async (saved: HostItem) => {
          if (isEdit) {
            await HostDao.update(saved);
            showToast('主机信息已更新');
          } else {
            await HostDao.insert(saved);
            showToast('主机节点已添加');
          }
          await this.loadInitial();
        }
      }),
      autoCancel: true
    });
    this.dialogController.open();
  }

  @Builder
  SwipeDeleteButton(item: HostItem) {
    Button('删除')
      .backgroundColor(AppColors.DANGER)
      .fontColor(Color.White)
      .height('100%')
      .width(72)
      .onClick(async () => {
        await TerminalSessionManager.getInstance().closeSession(TerminalSessionManager.buildSessionKey(item));
        await HostDao.deleteById(item.id);
        showToast(`已删除 ${item.name}`);
        await this.loadInitial();
      })
  }

  build() {
    Column() {
      // Top header bar (2 clean full-width rows prevent title/subtitle squeeze on narrow phones)
      Column({ space: 4 }) {
        Row({ space: 6 }) {
          Text('OpsPocket 主机')
            .fontSize(19)
            .fontWeight(FontWeight.Bold)
            .fontColor(this.palette().textPrimary)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .layoutWeight(1)

          Button('安全')
            .height(32)
            .fontSize(12)
            .padding({ left: 10, right: 10 })
            .backgroundColor(this.palette().bgInput)
            .fontColor(this.palette().textPrimary)
            .onClick(() => {
              router.pushUrl({ url: Routes.SSH_SECURITY });
            })

          Button('搜索')
            .height(32)
            .fontSize(12)
            .padding({ left: 10, right: 10 })
            .backgroundColor(this.palette().bgInput)
            .fontColor(this.palette().textPrimary)
            .onClick(() => {
              router.pushUrl({ url: Routes.GLOBAL_SEARCH });
            })

          Button('+ 新增')
            .height(32)
            .fontSize(12)
            .padding({ left: 11, right: 11 })
            .backgroundColor(this.palette().primary)
            .fontColor(Color.White)
            .onClick(() => {
              this.openHostDialog(createDefaultHost(), false);
            })
        }
        .width('100%')

        Text(this.hosts.length > 0 ? this.getHostSummaryText() : 'SSH 远程 · 本机网络终端 · 仿真沙箱')
          .width('100%')
          .fontSize(12)
          .fontColor(this.palette().textSecondary)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 12, bottom: 10 })
      .backgroundColor(this.palette().bgCard)
      .border({ width: { bottom: 0.5 }, color: this.palette().border })

      // Group filter pills
      Scroll() {
        Row({ space: 8 }) {
          ForEach(HOST_GROUPS, (grp: string) => {
            Text(grp)
              .fontSize(13)
              .padding({ left: 12, right: 12, top: 6, bottom: 6 })
              .borderRadius(16)
              .backgroundColor(this.selectedGroup === grp ? this.palette().primary : this.palette().bgCard)
              .fontColor(this.selectedGroup === grp ? Color.White : this.palette().textSecondary)
              .onClick(() => {
                this.selectedGroup = grp;
                this.loadInitial();
              })
          }, (grp: string) => grp)
        }
        .padding({ left: 14, right: 14, top: 10, bottom: 8 })
      }
      .scrollable(ScrollDirection.Horizontal)
      .scrollBar(BarState.Off)
      .align(Alignment.Start)
      .width('100%')

      if (this.activeSessions.length > 0) {
        Row({ space: 8 }) {
          Text('●')
            .fontSize(10)
            .fontColor(AppColors.SUCCESS)
          Text(`后台保活 ${this.activeSessions.length} 个终端会话`)
            .fontSize(12)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.palette().textPrimary)
            .layoutWeight(1)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          Button('回到终端')
            .height(26)
            .fontSize(11)
            .padding({ left: 10, right: 10 })
            .backgroundColor(AppColors.BG_TERMINAL)
            .fontColor(AppColors.TEXT_TERMINAL_CYAN)
            .onClick(() => {
              const first: TerminalSessionSummary = this.activeSessions[0];
              const routeParams: TerminalRouteParams = {
                hostId: first.hostId,
                hostMode: first.hostMode
              };
              router.pushUrl({
                url: Routes.TERMINAL,
                params: routeParams
              });
            })
        }
        .width('100%')
        .padding({ left: 14, right: 14, top: 6, bottom: 6 })
        .backgroundColor(this.palette().successBg)
      }

      if (this.isLoading && !this.isRefreshing) {
        LoadingStateView({ message: '正在加载主机资产...' })
      } else if (this.hasError) {
        ErrorRetryView({
          message: this.errorMsg,
          onRetry: () => {
            this.loadInitial();
          }
        })
      } else {
        Refresh({ refreshing: $$this.isRefreshing }) {
          if (this.hosts.length === 0) {
            List() {
              ListItem() {
                EmptyStateView({
                  title: '当前分组暂无主机',
                  subtitle: '点击右上角「+ 新增」添加 SSH 服务器或沙箱节点',
                  actionLabel: '新建主机',
                  onAction: () => {
                    this.openHostDialog(createDefaultHost(), false);
                  }
                })
              }
            }
            .width('100%')
            .height('100%')
          } else {
            Column() {
              List({ space: 10 }) {
                ForEach(this.hosts, (item: HostItem) => {
                  ListItem() {
                    Column({ space: 8 }) {
                      Row({ space: 8 }) {
                        Text(item.mode === 'local' ? 'LOCAL' : (item.mode === 'sandbox' ? '沙箱' : (item.authType === 'key' ? 'SSH·密钥' : 'SSH·密码')))
                          .fontSize(11)
                          .fontWeight(FontWeight.Bold)
                          .padding({ left: 8, right: 8, top: 3, bottom: 3 })
                          .borderRadius(6)
                          .backgroundColor(item.mode === 'sandbox' ? this.palette().successBg : this.palette().primaryLight)
                          .fontColor(item.mode === 'local' ? AppColors.CYAN : (item.mode === 'sandbox' ? AppColors.SUCCESS : this.palette().primary))

                        Text(item.name)
                          .fontSize(15)
                          .fontWeight(FontWeight.Bold)
                          .fontColor(this.palette().textPrimary)
                          .layoutWeight(1)
                          .maxLines(1)
                          .textOverflow({ overflow: TextOverflow.Ellipsis })

                        if (this.isHostSessionActive(item)) {
                          Text('● 在线')
                            .fontSize(10)
                            .fontWeight(FontWeight.Bold)
                            .padding({ left: 7, right: 7, top: 3, bottom: 3 })
                            .borderRadius(10)
                            .backgroundColor(this.palette().successBg)
                            .fontColor(AppColors.SUCCESS)
                        }

                        Text(item.isPinned ? '已置顶' : '置顶')
                          .fontSize(11)
                          .padding({ left: 8, right: 8, top: 3, bottom: 3 })
                          .borderRadius(10)
                          .backgroundColor(item.isPinned ? this.palette().warningBg : this.palette().bgInput)
                          .fontColor(item.isPinned ? AppColors.WARNING : this.palette().textMuted)
                          .onClick(async () => {
                            await HostDao.togglePin(item.id, !item.isPinned);
                            showToast(item.isPinned ? '已取消置顶' : '已置顶主机');
                            await this.loadInitial();
                          })
                      }
                      .width('100%')

                      Row({ space: 6 }) {
                        Text(item.mode === 'local'
                          ? `local@device  ·  ${item.groupName}  ·  ~/local_home`
                          : `${item.username}@${item.host}:${item.port}  ·  ${item.groupName}`)
                          .fontSize(12)
                          .fontFamily('monospace')
                          .fontColor(this.palette().textSecondary)
                          .layoutWeight(1)
                          .maxLines(1)
                          .textOverflow({ overflow: TextOverflow.Ellipsis })

                        if (item.mode !== 'local') {
                          Text('复制SSH')
                            .fontSize(10)
                            .padding({ left: 6, right: 6, top: 2, bottom: 2 })
                            .borderRadius(6)
                            .backgroundColor(this.palette().bgInput)
                            .fontColor(this.palette().textSecondary)
                            .onClick(() => {
                              const sshCmd: string = item.port === 22
                                ? `ssh ${item.username}@${item.host}`
                                : `ssh -p ${item.port} ${item.username}@${item.host}`;
                              copyToClipboard(sshCmd, `已复制: ${sshCmd}`);
                            })
                        }
                      }
                      .width('100%')

                      if (item.remark !== '') {
                        Text(item.remark)
                          .fontSize(12)
                          .fontColor(this.palette().textMuted)
                          .maxLines(2)
                          .textOverflow({ overflow: TextOverflow.Ellipsis })
                      }

                      Row({ space: 6 }) {
                        Button('终端')
                          .layoutWeight(1)
                          .height(32)
                          .fontSize(12)
                          .padding({ left: 8, right: 8 })
                          .backgroundColor(AppColors.BG_TERMINAL)
                          .fontColor(AppColors.TEXT_TERMINAL_CYAN)
                          .onClick(() => {
                            const routeParams: TerminalRouteParams = { hostId: item.id, hostMode: item.mode };
                            router.pushUrl({
                              url: Routes.TERMINAL,
                              params: routeParams
                            });
                          })

                        Button(item.mode === 'local' ? '本地目录' : 'SFTP')
                          .layoutWeight(1)
                          .height(32)
                          .fontSize(12)
                          .padding({ left: 8, right: 8 })
                          .backgroundColor(this.palette().primaryLight)
                          .fontColor(this.palette().primary)
                          .onClick(() => {
                            const routeParams: SftpRouteParams = { hostId: item.id, hostMode: item.mode };
                            router.pushUrl({
                              url: Routes.SFTP,
                              params: routeParams
                            });
                          })

                        if (item.mode === 'ssh') {
                          Button('测连通')
                            .height(32)
                            .fontSize(12)
                            .padding({ left: 11, right: 11 })
                            .backgroundColor(this.palette().bgInput)
                            .fontColor(this.palette().textPrimary)
                            .onClick(() => {
                              const routeParams: ProbeRouteParams = { host: item.host, port: item.port };
                              router.pushUrl({
                                url: Routes.NET_PROBE,
                                params: routeParams
                              });
                            })
                        } else if (item.mode === 'local') {
                          Button('体检')
                            .height(32)
                            .fontSize(12)
                            .padding({ left: 11, right: 11 })
                            .backgroundColor(this.palette().bgInput)
                            .fontColor(AppColors.CYAN)
                            .onClick(() => {
                              const routeParams: TerminalRouteParams = {
                                hostId: item.id,
                                hostMode: 'local',
                                initialCommand: 'netcheck',
                                autoExecute: true
                              };
                              router.pushUrl({
                                url: Routes.TERMINAL,
                                params: routeParams
                              });
                            })
                        } else {
                          Button('重置')
                            .height(32)
                            .fontSize(12)
                            .padding({ left: 11, right: 11 })
                            .backgroundColor(this.palette().bgInput)
                            .fontColor(this.palette().textSecondary)
                            .onClick(() => {
                              MockShellTransport.resetSandboxHost(item.id);
                              showToast(`已重置沙箱 ${item.name}`);
                            })
                        }

                        Button('编辑')
                          .height(32)
                          .fontSize(12)
                          .padding({ left: 11, right: 11 })
                          .backgroundColor(this.palette().bgInput)
                          .fontColor(this.palette().textSecondary)
                          .onClick(() => {
                            this.openHostDialog(item, true);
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
                  }
                  .swipeAction({ end: this.SwipeDeleteButton(item) })
                }, (item: HostItem) => `${item.id}_${item.updatedAt}_${item.isPinned}_${item.authType}_${this.isHostSessionActive(item) ? 1 : 0}`)
              }
              .width('100%')
              .layoutWeight(1)
              .lanes(isWideScreen(this.currentBreakpoint) ? 2 : 1, 12)
              .padding({ left: 14, right: 14, top: 4 })
              .onReachEnd(() => {
                this.loadMore();
              })

              // Full-width footer outside 2-column lanes
              Text(this.hasMore ? '上拉触底加载更多主机...' : `— 已加载全部 ${this.hosts.length} 台主机 —`)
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
