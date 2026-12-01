import { router } from '@kit.ArkUI';
import { isWideScreen } from '../../common/BreakpointSystem';
import { AppColors, Routes, TerminalRouteParams } from '../../common/Constants';
import { ThemePalette, getCardShadow, getPalette } from '../../common/ThemeManager';
import { formatBytes, formatErrorMessage, showToast } from '../../common/Utils';
import { HostDao } from '../../database/HostDao';
import { PrefsHelper } from '../../database/PrefsHelper';
import { HostItem, createDefaultHost } from '../../model/HostModel';
import { RemoteFileItem, SftpActionResult, SftpReadResult } from '../../model/SftpModel';
import { ITerminalTransport } from '../../services/ITerminalTransport';
import { MockShellTransport } from '../../services/MockShellTransport';
import { SshTransportFactory } from '../../services/SshTransportFactory';
import { EmptyStateView, ErrorRetryView, LoadingStateView } from '../../components/CommonStateViews';
import { ConfirmActionDialog } from '../../components/dialogs/CommonDialogs';
import {
  ChmodPathDialog,
  MkdirDialog,
  NewFileDialog,
  RenamePathDialog,
  TextFileEditDialog
} from '../../components/dialogs/SftpDialogs';

interface SftpParams {
  hostId?: number;
}

interface BreadcrumbSegment {
  label: string;
  targetPath: string;
}

@Entry
@Component
struct SftpPage {
  @StorageProp('currentBreakpoint') currentBreakpoint: string = 'sm';
  @StorageProp('darkMode') isDark: boolean = false;
  @State host: HostItem = createDefaultHost();
  @State currentPath: string = '/var/log';
  @State files: RemoteFileItem[] = [];
  @State filteredFiles: RemoteFileItem[] = [];
  @State breadcrumbs: BreadcrumbSegment[] = [{ label: '/', targetPath: '/' }];
  @State filterText: string = '';
  @State sortMode: string = 'name';
  @State isLoading: boolean = true;
  @State isRefreshing: boolean = false;
  @State hasError: boolean = false;
  @State errorMsg: string = '';

  private transport: ITerminalTransport = new MockShellTransport();
  private fileEditDialog: CustomDialogController | null = null;
  private mkdirDialog: CustomDialogController | null = null;
  private newFileDialog: CustomDialogController | null = null;
  private renameDialog: CustomDialogController | null = null;
  private chmodDialog: CustomDialogController | null = null;
  private deleteDialog: CustomDialogController | null = null;

  private palette(): ThemePalette {
    return getPalette(this.isDark);
  }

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
    const sshLive: boolean = await PrefsHelper.getInstance().getSshLiveMode();
    if (this.host.mode === 'ssh' && sshLive) {
      this.transport = await SshTransportFactory.createLiveSshTransport();
      this.currentPath = '/';
    } else {
      this.transport = new MockShellTransport();
      this.currentPath = '/var/log';
    }
    this.recomputeBreadcrumbs();
    await this.loadDirectory();
  }

  async loadDirectory(): Promise<void> {
    this.isLoading = true;
    this.hasError = false;
    this.recomputeBreadcrumbs();
    try {
      const simError: boolean = await PrefsHelper.getInstance().getSimulateLoadError();
      if (simError) {
        this.hasError = true;
        this.errorMsg = '模拟 SFTP 目录读取失败，请点击重试或关闭模拟开关。';
        return;
      }
      const list: RemoteFileItem[] = await this.transport.listDir(this.host, this.currentPath);
      this.files = list;
      this.recomputeFilteredFiles();
    } catch (err) {
      this.hasError = true;
      this.errorMsg = `SFTP 列目录失败: ${formatErrorMessage(err, '连接或读取异常')}`;
    } finally {
      this.isLoading = false;
      this.isRefreshing = false;
    }
  }

  private recomputeBreadcrumbs(): void {
    const segs: BreadcrumbSegment[] = [{ label: '/', targetPath: '/' }];
    if (this.currentPath === '/') {
      this.breadcrumbs = segs;
      return;
    }
    const parts: string[] = this.currentPath.split('/');
    let acc: string = '';
    for (let i = 0; i < parts.length; i++) {
      if (parts[i] === '') {
        continue;
      }
      acc += `/${parts[i]}`;
      segs.push({ label: parts[i], targetPath: acc });
    }
    this.breadcrumbs = segs;
  }

  private recomputeFilteredFiles(): void {
    const kw: string = this.filterText.trim().toLowerCase();
    const res: RemoteFileItem[] = [];
    for (let i = 0; i < this.files.length; i++) {
      if (kw === '' || this.files[i].name.toLowerCase().includes(kw)) {
        res.push(this.files[i]);
      }
    }
    res.sort((a: RemoteFileItem, b: RemoteFileItem) => {
      if (a.isDir !== b.isDir) {
        return a.isDir ? -1 : 1;
      }
      if (this.sortMode === 'size') {
        if (b.size !== a.size) {
          return b.size - a.size;
        }
      } else if (this.sortMode === 'time') {
        if (b.modifiedAt !== a.modifiedAt) {
          return b.modifiedAt - a.modifiedAt;
        }
      }
      return a.name.localeCompare(b.name);
    });
    this.filteredFiles = res;
  }

  private goParentDir(): void {
    if (this.currentPath === '/') {
      return;
    }
    const idx: number = this.currentPath.lastIndexOf('/');
    this.currentPath = idx <= 0 ? '/' : this.currentPath.substring(0, idx);
    this.loadDirectory();
  }

  private openTextEditor(path: string, name: string, content: string): void {
    this.fileEditDialog = new CustomDialogController({
      builder: TextFileEditDialog({
        filePath: path,
        initialContent: content,
        onSave: async (newContent: string) => {
          const saveRes: SftpActionResult = await this.transport.writeFile(this.host, path, newContent);
          if (saveRes.ok) {
            showToast('文件已保存写回远程路径');
            await this.loadDirectory();
          } else {
            showToast(`保存失败: ${saveRes.error}`);
          }
        },
        onDiagnose: (diagContent: string) => {
          const routeParams: TerminalRouteParams = {
            hostId: this.host.id,
            diagnoseFilePath: path,
            diagnoseContent: diagContent
          };
          router.pushUrl({
            url: Routes.TERMINAL,
            params: routeParams
          });
          showToast(`已将 ${name} 发往 AI 诊断`);
        }
      }),
      autoCancel: true
    });
    this.fileEditDialog.open();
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
    this.openTextEditor(item.path, item.name, readRes.content);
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

  private openNewFileDialog(): void {
    this.newFileDialog = new CustomDialogController({
      builder: NewFileDialog({
        onConfirm: async (fileName: string) => {
          for (let i = 0; i < this.files.length; i++) {
            if (this.files[i].name === fileName) {
              showToast('同名文件或目录已存在，请直接点击编辑或更换名称');
              return;
            }
          }
          const target: string = this.currentPath === '/' ? `/${fileName}` : `${this.currentPath}/${fileName}`;
          const res: SftpActionResult = await this.transport.writeFile(this.host, target, '');
          if (res.ok) {
            await this.loadDirectory();
            this.openTextEditor(target, fileName, '');
          } else {
            showToast(res.error);
          }
        }
      }),
      autoCancel: true
    });
    this.newFileDialog.open();
  }

  private openDeleteConfirmDialog(item: RemoteFileItem): void {
    const kindLabel: string = item.isDir ? '目录' : '文件';
    this.deleteDialog = new CustomDialogController({
      builder: ConfirmActionDialog({
        title: `确认删除${kindLabel}`,
        message: `确定要删除「${item.path}」吗？${item.isDir ? '沙箱模式下将级联移除其下所有内容，' : ''}该操作不可撤销。`,
        confirmLabel: '确认删除',
        isDanger: true,
        onConfirm: async () => {
          const delRes: SftpActionResult = await this.transport.deletePath(this.host, item.path);
          if (delRes.ok) {
            showToast(`已删除 ${item.name}`);
            await this.loadDirectory();
          } else {
            showToast(delRes.error !== '' ? delRes.error : '删除失败');
          }
        }
      }),
      autoCancel: true
    });
    this.deleteDialog.open();
  }

  private openRenameDialog(item: RemoteFileItem): void {
    this.renameDialog = new CustomDialogController({
      builder: RenamePathDialog({
        initialName: item.name,
        onConfirm: async (newName: string) => {
          const newPath: string = this.currentPath === '/' ? `/${newName}` : `${this.currentPath}/${newName}`;
          const res: SftpActionResult = await this.transport.renamePath(this.host, item.path, newPath);
          if (res.ok) {
            showToast(`已重命名为 ${newName}`);
            await this.loadDirectory();
          } else {
            showToast(res.error);
          }
        }
      }),
      autoCancel: true
    });
    this.renameDialog.open();
  }

  private openChmodDialog(item: RemoteFileItem): void {
    this.chmodDialog = new CustomDialogController({
      builder: ChmodPathDialog({
        targetName: item.name,
        onConfirm: async (octalMode: string) => {
          const res: SftpActionResult = await this.transport.chmodPath(this.host, item.path, octalMode);
          if (res.ok) {
            showToast(`已将 ${item.name} 权限设为 ${octalMode}`);
            await this.loadDirectory();
          } else {
            showToast(res.error);
          }
        }
      }),
      autoCancel: true
    });
    this.chmodDialog.open();
  }

  build() {
    Column() {
      // Top Navigation Bar
      Row({ space: 6 }) {
        Button('返回')
          .height(34)
          .fontSize(12)
          .backgroundColor(this.palette().bgInput)
          .fontColor(this.palette().textPrimary)
          .onClick(() => {
            router.back();
          })

        Column({ space: 1 }) {
          Text(`SFTP · ${this.host.name}`)
            .fontSize(15)
            .fontWeight(FontWeight.Bold)
            .fontColor(this.palette().textPrimary)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          Text(this.host.mode === 'sandbox' ? '沙箱虚拟文件系统（与终端联动）' : 'SSH 网关远程目录')
            .fontSize(11)
            .fontColor(this.palette().textSecondary)
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)

        Button('+ 文件')
          .height(32)
          .fontSize(11)
          .backgroundColor(this.palette().primaryLight)
          .fontColor(this.palette().primary)
          .onClick(() => {
            this.openNewFileDialog();
          })

        Button('+ 目录')
          .height(32)
          .fontSize(11)
          .backgroundColor(this.palette().primary)
          .fontColor(Color.White)
          .onClick(() => {
            this.openMkdirDialog();
          })
      }
      .width('100%')
      .padding({ left: 12, right: 12, top: 12, bottom: 10 })
      .backgroundColor(this.palette().bgCard)

      // Clickable Breadcrumb & Filter
      Column({ space: 8 }) {
        Row({ space: 6 }) {
          Button('上级')
            .height(32)
            .fontSize(11)
            .enabled(this.currentPath !== '/')
            .backgroundColor(this.palette().bgCard)
            .fontColor(this.palette().textPrimary)
            .onClick(() => {
              this.goParentDir();
            })

          Scroll() {
            Row({ space: 4 }) {
              ForEach(this.breadcrumbs, (seg: BreadcrumbSegment, idx: number) => {
                Row({ space: 4 }) {
                  if (idx > 0) {
                    Text('›').fontSize(12).fontColor(this.palette().textMuted)
                  }
                  Text(seg.label)
                    .fontSize(12)
                    .fontFamily('monospace')
                    .padding({ left: 8, right: 8, top: 5, bottom: 5 })
                    .borderRadius(6)
                    .backgroundColor(seg.targetPath === this.currentPath ? this.palette().primaryLight : this.palette().bgCard)
                    .fontColor(seg.targetPath === this.currentPath ? this.palette().primary : this.palette().textSecondary)
                    .onClick(() => {
                      this.currentPath = seg.targetPath;
                      this.loadDirectory();
                    })
                }
              }, (seg: BreadcrumbSegment) => seg.targetPath)
            }
          }
          .scrollable(ScrollDirection.Horizontal)
          .scrollBar(BarState.Off)
          .align(Alignment.Start)
          .layoutWeight(1)
        }

        TextInput({ placeholder: '过滤当前目录文件名...', text: this.filterText })
          .height(38)
          .fontColor(this.palette().textPrimary)
          .placeholderColor(this.palette().textMuted)
          .backgroundColor(this.palette().bgCard)
          .onChange((val: string) => {
            this.filterText = val;
            this.recomputeFilteredFiles();
          })

        Row({ space: 6 }) {
          Text('排序：')
            .fontSize(11)
            .fontColor(this.palette().textMuted)
          ForEach(['name', 'size', 'time'], (modeKey: string) => {
            Text(modeKey === 'name' ? '按名称' : (modeKey === 'size' ? '按大小' : '按时间'))
              .fontSize(11)
              .padding({ left: 10, right: 10, top: 4, bottom: 4 })
              .borderRadius(12)
              .backgroundColor(this.sortMode === modeKey ? this.palette().primary : this.palette().bgCard)
              .fontColor(this.sortMode === modeKey ? Color.White : this.palette().textSecondary)
              .onClick(() => {
                this.sortMode = modeKey;
                this.recomputeFilteredFiles();
              })
          }, (modeKey: string) => modeKey)
          Blank()
          Text(`${this.filteredFiles.length} 项`)
            .fontSize(11)
            .fontColor(this.palette().textMuted)
        }
        .width('100%')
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
          if (this.filteredFiles.length === 0) {
            List() {
              ListItem() {
                EmptyStateView({
                  title: this.filterText.trim() !== '' ? '未找到匹配文件' : '当前目录为空',
                  subtitle: this.filterText.trim() !== '' ? '尝试清空过滤关键词' : '可以新建文件、新建目录或在终端写入文件',
                  actionLabel: this.filterText.trim() !== '' ? '清空过滤' : '',
                  onAction: () => {
                    this.filterText = '';
                    this.recomputeFilteredFiles();
                  }
                })
              }
            }
            .width('100%')
            .height('100%')
          } else {
            List({ space: 8 }) {
              ForEach(this.filteredFiles, (item: RemoteFileItem) => {
                ListItem() {
                  Column({ space: 8 }) {
                    Row({ space: 10 }) {
                      Text(item.isDir ? 'DIR' : 'FILE')
                        .fontSize(10)
                        .fontWeight(FontWeight.Bold)
                        .width(38)
                        .height(26)
                        .textAlign(TextAlign.Center)
                        .borderRadius(6)
                        .backgroundColor(item.isDir ? this.palette().warningBg : this.palette().primaryLight)
                        .fontColor(item.isDir ? AppColors.WARNING : this.palette().primary)

                      Column({ space: 2 }) {
                        Text(item.name)
                          .fontSize(14)
                          .fontWeight(FontWeight.Medium)
                          .fontColor(this.palette().textPrimary)
                        Text(`${item.permissions}  ·  ${item.isDir ? '目录' : formatBytes(item.size)}`)
                          .fontSize(11)
                          .fontFamily('monospace')
                          .fontColor(this.palette().textMuted)
                      }
                      .alignItems(HorizontalAlign.Start)
                      .layoutWeight(1)
                    }
                    .width('100%')
                    .onClick(() => {
                      this.openFile(item);
                    })

                    Row({ space: 8 }) {
                      Button(item.isDir ? '进入目录' : '查看/编辑')
                        .layoutWeight(1)
                        .height(30)
                        .fontSize(11)
                        .backgroundColor(this.palette().primaryLight)
                        .fontColor(this.palette().primary)
                        .onClick(() => {
                          this.openFile(item);
                        })

                      Button('改名')
                        .height(30)
                        .fontSize(11)
                        .backgroundColor(this.palette().bgInput)
                        .fontColor(this.palette().textPrimary)
                        .onClick(() => {
                          this.openRenameDialog(item);
                        })

                      Button('权限')
                        .height(30)
                        .fontSize(11)
                        .backgroundColor(this.palette().bgInput)
                        .fontColor(this.palette().textPrimary)
                        .onClick(() => {
                          this.openChmodDialog(item);
                        })

                      Button('删除')
                        .height(30)
                        .fontSize(11)
                        .backgroundColor(this.palette().dangerBg)
                        .fontColor(AppColors.DANGER)
                        .onClick(() => {
                          this.openDeleteConfirmDialog(item);
                        })
                    }
                    .width('100%')
                  }
                  .width('100%')
                  .padding(12)
                  .backgroundColor(this.palette().bgCard)
                  .borderRadius(12)
                  .shadow(getCardShadow(this.isDark))
                }
              }, (item: RemoteFileItem) => `${item.path}_${item.size}_${item.permissions}_${item.modifiedAt}`)
            }
            .width('100%')
            .layoutWeight(1)
            .lanes(isWideScreen(this.currentBreakpoint) ? 2 : 1, 10)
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
    .backgroundColor(this.palette().bgPage)
  }
}
