import { router } from '@kit.ArkUI';
import { AppColors, Routes, TerminalRouteParams } from '../../common/Constants';
import { delayMs, formatBytes, showToast } from '../../common/Utils';
import { HostDao } from '../../database/HostDao';
import { PrefsHelper } from '../../database/PrefsHelper';
import { HostItem, createDefaultHost } from '../../model/HostModel';
import { RemoteFileItem, SftpActionResult, SftpReadResult } from '../../model/SftpModel';
import { ITerminalTransport } from '../../services/ITerminalTransport';
import { MockShellTransport } from '../../services/MockShellTransport';
import { WsSshTransport } from '../../services/WsSshTransport';
import { EmptyStateView, ErrorRetryView, LoadingStateView } from '../../components/CommonStateViews';
import { MkdirDialog, TextFileEditDialog } from '../../components/EditConfirmDialog';

interface SftpParams {
  hostId?: number;
}

@Entry
@Component
struct SftpPage {
  @State host: HostItem = createDefaultHost();
  @State currentPath: string = '/var/log';
  @State files: RemoteFileItem[] = [];
  @State filterText: string = '';
  @State isLoading: boolean = true;
  @State isRefreshing: boolean = false;
  @State hasError: boolean = false;
  @State errorMsg: string = '';

  private transport: ITerminalTransport = new MockShellTransport();
  private fileEditDialog: CustomDialogController | null = null;
  private mkdirDialog: CustomDialogController | null = null;

  async aboutToAppear(): Promise<void> {
    const rawParams: Object | undefined = router.getParams();
    let hostId: number = 0;
    if (rawParams !== undefined) {
      const p: SftpParams = rawParams as SftpParams;
      if (p.hostId !== undefined) {
        hostId = p.hostId;
      }
    }
    let found: HostItem | null = hostId > 0 ? await HostDao.getById(hostId) : null;
    if (found === null) {
      const list: HostItem[] = await HostDao.queryPage('全部', 0, 1);
      if (list.length > 0) {
        found = list[0];
      }
    }
    if (found !== null) {
      this.host = found;
    }
    const runMode: string = await PrefsHelper.getInstance().getRunMode();
    if (this.host.mode === 'ssh' && runMode === 'live') {
      this.transport = new WsSshTransport();
      this.currentPath = '/';
    } else {
      this.transport = new MockShellTransport();
      this.currentPath = '/var/log';
    }
    await this.loadDirectory();
  }

  async loadDirectory(): Promise<void> {
    this.isLoading = true;
    this.hasError = false;
    try {
      const simError: boolean = await PrefsHelper.getInstance().getSimulateLoadError();
      await delayMs(180);
      if (simError) {
        this.hasError = true;
        this.errorMsg = '模拟 SFTP 目录读取失败，请点击重试或关闭模拟开关。';
        return;
      }
      const list: RemoteFileItem[] = await this.transport.listDir(this.host, this.currentPath);
      this.files = list;
    } catch (err) {
      this.hasError = true;
      this.errorMsg = `SFTP 列目录失败: ${JSON.stringify(err)}`;
    } finally {
      this.isLoading = false;
      this.isRefreshing = false;
    }
  }

  private getFilteredFiles(): RemoteFileItem[] {
    const kw: string = this.filterText.trim().toLowerCase();
    if (kw === '') {
      return this.files;
    }
    const res: RemoteFileItem[] = [];
    for (let i = 0; i < this.files.length; i++) {
      if (this.files[i].name.toLowerCase().includes(kw)) {
        res.push(this.files[i]);
      }
    }
    return res;
  }

  private goParentDir(): void {
    if (this.currentPath === '/') {
      return;
    }
    const idx: number = this.currentPath.lastIndexOf('/');
    this.currentPath = idx <= 0 ? '/' : this.currentPath.substring(0, idx);
    this.loadDirectory();
  }

  private async openFile(item: RemoteFileItem): Promise<void> {
    if (item.isDir) {
      this.currentPath = item.path;
      await this.loadDirectory();
      return;
    }
    if (item.size > 200 * 1024) {
      showToast('文件超过 200KB 文本预览限制，请在终端查看');
      return;
    }
    const readRes: SftpReadResult = await this.transport.readFile(this.host, item.path);
    if (!readRes.ok) {
      showToast(readRes.error);
      return;
    }
    this.fileEditDialog = new CustomDialogController({
      builder: TextFileEditDialog({
        filePath: item.path,
        initialContent: readRes.content,
        onSave: async (newContent: string) => {
          const saveRes: SftpActionResult = await this.transport.writeFile(this.host, item.path, newContent);
          if (saveRes.ok) {
            showToast('文件已保存写回远程路径');
            await this.loadDirectory();
          } else {
            showToast(`保存失败: ${saveRes.error}`);
          }
        },
        onDiagnose: (content: string) => {
          const routeParams: TerminalRouteParams = {
            hostId: this.host.id,
            initialCommand: `cat ${item.path}`
          };
          router.pushUrl({
            url: Routes.TERMINAL,
            params: routeParams
          });
          showToast(`已载入 ${item.name}（${content.length} 字符）供排查`);
        }
      }),
      autoCancel: true
    });
    this.fileEditDialog.open();
  }

  private openMkdirDialog(): void {
    this.mkdirDialog = new CustomDialogController({
      builder: MkdirDialog({
        onConfirm: async (dirName: string) => {
          const target: string = this.currentPath === '/' ? `/${dirName}` : `${this.currentPath}/${dirName}`;
          const res: SftpActionResult = await this.transport.makeDir(this.host, target);
          if (res.ok) {
            showToast(`已创建目录 ${dirName}`);
            await this.loadDirectory();
          } else {
            showToast(res.error);
          }
        }
      }),
      autoCancel: true
    });
    this.mkdirDialog.open();
  }

  build() {
    Column() {
      // Top Navigation Bar
      Row({ space: 8 }) {
        Button('返回')
          .height(34)
          .fontSize(12)
          .backgroundColor(AppColors.BG_PAGE)
          .fontColor(AppColors.TEXT_PRIMARY)
          .onClick(() => {
            router.back();
          })

        Column({ space: 1 }) {
          Text(`SFTP · ${this.host.name}`)
            .fontSize(15)
            .fontWeight(FontWeight.Bold)
            .fontColor(AppColors.TEXT_PRIMARY)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          Text(this.host.mode === 'sandbox' ? '沙箱虚拟文件系统（与终端联动）' : 'SSH 网关远程目录')
            .fontSize(11)
            .fontColor(AppColors.TEXT_SECONDARY)
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)

        Button('新建目录')
          .height(34)
          .fontSize(12)
          .backgroundColor(AppColors.PRIMARY)
          .fontColor(Color.White)
          .onClick(() => {
            this.openMkdirDialog();
          })
      }
      .width('100%')
      .padding({ left: 14, right: 14, top: 12, bottom: 10 })
      .backgroundColor(AppColors.BG_CARD)

      // Path Breadcrumb & Filter
      Column({ space: 8 }) {
        Row({ space: 8 }) {
          Button('上级')
            .height(32)
            .fontSize(12)
            .enabled(this.currentPath !== '/')
            .backgroundColor(AppColors.BG_CARD)
            .fontColor(AppColors.TEXT_PRIMARY)
            .onClick(() => {
              this.goParentDir();
            })

          Text(this.currentPath)
            .layoutWeight(1)
            .fontSize(13)
            .fontFamily('monospace')
            .fontColor(AppColors.CYAN)
            .padding({ left: 10, right: 10, top: 6, bottom: 6 })
            .backgroundColor(AppColors.BG_CARD)
            .borderRadius(8)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })

          Button('/')
            .height(32)
            .fontSize(12)
            .backgroundColor(AppColors.BG_CARD)
            .fontColor(AppColors.TEXT_SECONDARY)
            .onClick(() => {
              this.currentPath = '/';
              this.loadDirectory();
            })
        }

        TextInput({ placeholder: '过滤当前目录文件名...', text: this.filterText })
          .height(38)
          .backgroundColor(AppColors.BG_CARD)
          .onChange((val: string) => {
            this.filterText = val;
          })
      }
      .padding({ left: 14, right: 14, top: 10, bottom: 8 })

      if (this.isLoading && !this.isRefreshing) {
        LoadingStateView({ message: '正在读取远程目录...' })
      } else if (this.hasError) {
        ErrorRetryView({
          message: this.errorMsg,
          onRetry: () => {
            this.loadDirectory();
          }
        })
      } else {
        Refresh({ refreshing: $$this.isRefreshing }) {
          if (this.getFilteredFiles().length === 0) {
            List() {
              ListItem() {
                EmptyStateView({
                  title: this.filterText.trim() !== '' ? '未找到匹配文件' : '当前目录为空',
                  subtitle: this.filterText.trim() !== '' ? '尝试清空过滤关键词' : '可以新建目录或在终端写入文件',
                  actionLabel: this.filterText.trim() !== '' ? '清空过滤' : '',
                  onAction: () => {
                    this.filterText = '';
                  }
                })
              }
            }
            .width('100%')
            .height('100%')
          } else {
            List({ space: 8 }) {
              ForEach(this.getFilteredFiles(), (item: RemoteFileItem) => {
                ListItem() {
                  Row({ space: 10 }) {
                    Text(item.isDir ? 'DIR' : 'FILE')
                      .fontSize(10)
                      .fontWeight(FontWeight.Bold)
                      .width(38)
                      .height(26)
                      .textAlign(TextAlign.Center)
                      .borderRadius(6)
                      .backgroundColor(item.isDir ? AppColors.WARNING_BG : AppColors.PRIMARY_LIGHT)
                      .fontColor(item.isDir ? AppColors.WARNING : AppColors.PRIMARY)

                    Column({ space: 2 }) {
                      Text(item.name)
                        .fontSize(14)
                        .fontWeight(FontWeight.Medium)
                        .fontColor(AppColors.TEXT_PRIMARY)
                      Text(`${item.permissions}  ·  ${item.isDir ? '目录' : formatBytes(item.size)}`)
                        .fontSize(11)
                        .fontFamily('monospace')
                        .fontColor(AppColors.TEXT_MUTED)
                    }
                    .alignItems(HorizontalAlign.Start)
                    .layoutWeight(1)

                    Button('删除')
                      .height(30)
                      .fontSize(11)
                      .backgroundColor(AppColors.DANGER_BG)
                      .fontColor(AppColors.DANGER)
                      .onClick(async () => {
                        const delRes: SftpActionResult = await this.transport.deletePath(this.host, item.path);
                        if (delRes.ok) {
                          showToast(`已删除 ${item.name}`);
                          await this.loadDirectory();
                        } else {
                          showToast(delRes.error);
                        }
                      })
                  }
                  .width('100%')
                  .padding(12)
                  .backgroundColor(AppColors.BG_CARD)
                  .borderRadius(10)
                  .onClick(() => {
                    this.openFile(item);
                  })
                }
              }, (item: RemoteFileItem) => `${item.path}_${item.size}_${item.modifiedAt}`)
            }
            .width('100%')
            .layoutWeight(1)
            .padding({ left: 14, right: 14 })
          }
        }
        .layoutWeight(1)
        .onRefreshing(() => {
          this.isRefreshing = true;
          this.loadDirectory();
        })
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(AppColors.BG_PAGE)
  }
}
