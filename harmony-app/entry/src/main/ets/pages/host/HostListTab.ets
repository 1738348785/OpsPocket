import { router } from '@kit.ArkUI';
import { isWideScreen } from '../../common/BreakpointSystem';
import { AppColors, CARD_SHADOW, HOST_GROUPS, PAGE_SIZE, ProbeRouteParams, Routes, SftpRouteParams, TerminalRouteParams } from '../../common/Constants';
import { delayMs, showToast } from '../../common/Utils';
import { HostDao } from '../../database/HostDao';
import { PrefsHelper } from '../../database/PrefsHelper';
import { HostItem, createDefaultHost } from '../../model/HostModel';
import { EmptyStateView, ErrorRetryView, LoadingStateView } from '../../components/CommonStateViews';
import { HostEditDialog } from '../../components/EditConfirmDialog';

@Component
export struct HostListTab {
  @StorageProp('currentBreakpoint') currentBreakpoint: string = 'sm';
  @Prop @Watch('onTickChanged') refreshTick: number = 0;

  @State hosts: HostItem[] = [];
  @State selectedGroup: string = '全部';
  @State isLoading: boolean = true;
  @State isRefreshing: boolean = false;
  @State hasError: boolean = false;
  @State errorMsg: string = '';
  @State hasMore: boolean = true;
  @State offsetCount: number = 0;

  private editingTarget: HostItem = createDefaultHost();
  private editingIsEdit: boolean = false;
  private dialogController: CustomDialogController | null = null;

  aboutToAppear(): void {
    this.loadInitial();
  }

  onTickChanged(): void {
    this.loadInitial();
  }

  async loadInitial(): Promise<void> {
    this.isLoading = true;
    this.hasError = false;
    try {
      const simError: boolean = await PrefsHelper.getInstance().getSimulateLoadError();
      await delayMs(200);
      if (simError) {
        this.hasError = true;
        this.errorMsg = '已开启「模拟加载失败」开关，可前往个人中心关闭或点击重试。';
        this.isLoading = false;
        this.isRefreshing = false;
        return;
      }
      const rows: HostItem[] = await HostDao.queryPage(this.selectedGroup, 0, PAGE_SIZE);
      this.hosts = rows;
      this.offsetCount = rows.length;
      this.hasMore = rows.length === PAGE_SIZE;
    } catch (err) {
      this.hasError = true;
      this.errorMsg = `读取主机列表异常: ${JSON.stringify(err)}`;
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
        await HostDao.deleteById(item.id);
        showToast(`已删除 ${item.name}`);
        await this.loadInitial();
      })
  }

  build() {
    Column() {
      // Top header bar
      Row({ space: 10 }) {
        Column({ space: 2 }) {
          Text('OpsPocket 主机')
            .fontSize(20)
            .fontWeight(FontWeight.Bold)
            .fontColor(AppColors.TEXT_PRIMARY)
          Text('SSH 远程网关 · 本地仿真演练沙箱')
            .fontSize(12)
            .fontColor(AppColors.TEXT_SECONDARY)
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)

        Button('搜索')
          .height(34)
          .fontSize(12)
          .backgroundColor(AppColors.BG_PAGE)
          .fontColor(AppColors.TEXT_PRIMARY)
          .onClick(() => {
            router.pushUrl({ url: Routes.GLOBAL_SEARCH });
          })

        Button('+ 新增')
          .height(34)
          .fontSize(12)
          .backgroundColor(AppColors.PRIMARY)
          .fontColor(Color.White)
          .onClick(() => {
            this.openHostDialog(createDefaultHost(), false);
          })
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 14, bottom: 10 })
      .backgroundColor(AppColors.BG_CARD)

      // Group filter pills
      Row({ space: 8 }) {
        ForEach(HOST_GROUPS, (grp: string) => {
          Text(grp)
            .fontSize(13)
            .padding({ left: 12, right: 12, top: 6, bottom: 6 })
            .borderRadius(16)
            .backgroundColor(this.selectedGroup === grp ? AppColors.PRIMARY : AppColors.BG_CARD)
            .fontColor(this.selectedGroup === grp ? Color.White : AppColors.TEXT_SECONDARY)
            .onClick(() => {
              this.selectedGroup = grp;
              this.loadInitial();
            })
        }, (grp: string) => grp)
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 10, bottom: 8 })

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
            List({ space: 10 }) {
              ForEach(this.hosts, (item: HostItem) => {
                ListItem() {
                  Column({ space: 8 }) {
                    Row({ space: 8 }) {
                      Text(item.mode === 'sandbox' ? '沙箱' : 'SSH')
                        .fontSize(11)
                        .fontWeight(FontWeight.Bold)
                        .padding({ left: 8, right: 8, top: 3, bottom: 3 })
                        .borderRadius(6)
                        .backgroundColor(item.mode === 'sandbox' ? AppColors.SUCCESS_BG : AppColors.PRIMARY_LIGHT)
                        .fontColor(item.mode === 'sandbox' ? AppColors.SUCCESS : AppColors.PRIMARY)

                      Text(item.name)
                        .fontSize(15)
                        .fontWeight(FontWeight.Bold)
                        .fontColor(AppColors.TEXT_PRIMARY)
                        .layoutWeight(1)
                        .maxLines(1)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })

                      Text(item.isPinned ? '已置顶' : '置顶')
                        .fontSize(11)
                        .padding({ left: 8, right: 8, top: 3, bottom: 3 })
                        .borderRadius(10)
                        .backgroundColor(item.isPinned ? AppColors.WARNING_BG : AppColors.BG_PAGE)
                        .fontColor(item.isPinned ? AppColors.WARNING : AppColors.TEXT_MUTED)
                        .onClick(async () => {
                          await HostDao.togglePin(item.id, !item.isPinned);
                          showToast(item.isPinned ? '已取消置顶' : '已置顶主机');
                          await this.loadInitial();
                        })
                    }
                    .width('100%')

                    Text(`${item.username}@${item.host}:${item.port}  ·  ${item.groupName}`)
                      .fontSize(12)
                      .fontFamily('monospace')
                      .fontColor(AppColors.TEXT_SECONDARY)

                    if (item.remark !== '') {
                      Text(item.remark)
                        .fontSize(12)
                        .fontColor(AppColors.TEXT_MUTED)
                        .maxLines(2)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                    }

                    Row({ space: 8 }) {
                      Button('打开终端')
                        .layoutWeight(1)
                        .height(34)
                        .fontSize(12)
                        .backgroundColor(AppColors.BG_TERMINAL)
                        .fontColor(AppColors.TEXT_TERMINAL_CYAN)
                        .onClick(() => {
                          const routeParams: TerminalRouteParams = { hostId: item.id };
                          router.pushUrl({
                            url: Routes.TERMINAL,
                            params: routeParams
                          });
                        })

                      Button('SFTP 文件')
                        .layoutWeight(1)
                        .height(34)
                        .fontSize(12)
                        .backgroundColor(AppColors.PRIMARY_LIGHT)
                        .fontColor(AppColors.PRIMARY)
                        .onClick(() => {
                          const routeParams: SftpRouteParams = { hostId: item.id };
                          router.pushUrl({
                            url: Routes.SFTP,
                            params: routeParams
                          });
                        })

                      Button('测连通')
                        .height(34)
                        .fontSize(12)
                        .backgroundColor(AppColors.BG_PAGE)
                        .fontColor(AppColors.TEXT_PRIMARY)
                        .onClick(() => {
                          const routeParams: ProbeRouteParams = { host: item.host, port: item.port };
                          router.pushUrl({
                            url: Routes.NET_PROBE,
                            params: routeParams
                          });
                        })

                      Button('编辑')
                        .height(34)
                        .fontSize(12)
                        .backgroundColor(AppColors.BG_PAGE)
                        .fontColor(AppColors.TEXT_SECONDARY)
                        .onClick(() => {
                          this.openHostDialog(item, true);
                        })
                    }
                    .width('100%')
                  }
                  .width('100%')
                  .padding(14)
                  .backgroundColor(AppColors.BG_CARD)
                  .borderRadius(12)
                  .shadow(CARD_SHADOW)
                  .alignItems(HorizontalAlign.Start)
                }
                .swipeAction({ end: this.SwipeDeleteButton(item) })
              }, (item: HostItem) => `${item.id}_${item.updatedAt}_${item.isPinned}`)

              ListItem() {
                Text(this.hasMore ? '上拉触底加载更多...' : '— 已加载全部主机 —')
                  .width('100%')
                  .textAlign(TextAlign.Center)
                  .fontSize(12)
                  .fontColor(AppColors.TEXT_MUTED)
                  .padding({ top: 10, bottom: 18 })
              }
            }
            .width('100%')
            .layoutWeight(1)
            .lanes(isWideScreen(this.currentBreakpoint) ? 2 : 1, 12)
            .padding({ left: 14, right: 14, top: 4 })
            .onReachEnd(() => {
              this.loadMore();
            })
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
    .backgroundColor(AppColors.BG_PAGE)
  }
}
