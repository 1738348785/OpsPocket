import { router } from '@kit.ArkUI';
import { fileIo, fileUri, picker } from '@kit.CoreFileKit';
import { isWideScreen } from '../../common/BreakpointSystem';
import { AppColors, Routes, SftpRouteParams, TerminalRouteParams } from '../../common/Constants';
import { ThemePalette, getCardShadow, getPalette } from '../../common/ThemeManager';
import { formatBytes, formatErrorMessage, showToast } from '../../common/Utils';
import { HostDao } from '../../database/HostDao';
import { PrefsHelper } from '../../database/PrefsHelper';
import { HostItem, createDefaultHost } from '../../model/HostModel';
import { RemoteFileItem, SftpActionResult, SftpReadResult } from '../../model/SftpModel';
import { ITerminalTransport } from '../../services/ITerminalTransport';
import { LocalShellTransport } from '../../services/LocalShellTransport';
import { MockShellTransport } from '../../services/MockShellTransport';
import { NativeSshTransport, SftpListWithPathResult, SftpTransferResult } from '../../services/NativeSshTransport';
import { EmptyStateView, ErrorRetryView, LoadingStateView } from '../../components/CommonStateViews';
import { ConfirmActionDialog } from '../../components/dialogs/CommonDialogs';
import {
  ChmodPathDialog,
  MkdirDialog,
  NewFileDialog,
  RenamePathDialog,
  TextFileEditDialog
} from '../../components/dialogs/SftpDialogs';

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
  @State isNativeMode: boolean = false;
  @State transportDesc: string = '沙箱虚拟文件系统（与终端联动）';
  @State transferStatus: string = '';
  @State transferPercent: number = 0;
  @State transferDetail: string = '';
  @State canCancelTransfer: boolean = false;

  private transport: ITerminalTransport = new MockShellTransport();
  private nativeTransport: NativeSshTransport | null = null;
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
    let hostModeParam: string = '';
    if (rawParams !== undefined) {
      const p: SftpRouteParams = rawParams as SftpRouteParams;
      if (p.hostId !== undefined) {
        hostId = p.hostId;
      }
      if (p.hostMode !== undefined) {
        hostModeParam = p.hostMode;
      }
    }
    let found: HostItem | null = hostId > 0 ? await HostDao.getById(hostId) : null;
    if (found === null && hostModeParam === 'local') {
      const localList: HostItem[] = await HostDao.queryPage('本机终端', 0, 5);
      for (let i = 0; i < localList.length; i++) {
        if (localList[i].mode === 'local') {
          found = localList[i];
          break;
        }
      }
      if (found === null) {
        found = {
          id: 0,
          name: 'Local（本机网络与工具终端）',
          mode: 'local',
          host: 'localhost',
          port: 0,
          username: 'local',
          authType: 'password',
          password: '',
          privateKey: '',
          groupName: '本机终端',
          remark: '',
          isPinned: true,
          updatedAt: Date.now()
        };
      }
    }
    if (found === null) {
      const list: HostItem[] = await HostDao.queryPage('全部', 0, 1);
      if (list.length > 0) {
        found = list[0];
      }
    }
    if (found !== null) {
      this.host = found;
    }
    const prefs: PrefsHelper = PrefsHelper.getInstance();
    const sshLive: boolean = await prefs.getSshLiveMode();
    if (this.host.mode === 'local') {
      this.transport = new LocalShellTransport();
      this.currentPath = '/';
      this.isNativeMode = false;
      this.transportDesc = 'Local 应用沙箱真实目录 (~/local_home)';
    } else if (this.host.mode === 'ssh' && sshLive) {
      const nt: NativeSshTransport = new NativeSshTransport();
      nt.openSftpSession(this.host);
      this.nativeTransport = nt;
      this.transport = nt;
      this.currentPath = '~';
      this.isNativeMode = true;
      this.transportDesc = 'SFTP 远程目录（长连接复用）';
    } else {
      this.transport = new MockShellTransport();
      this.nativeTransport = null;
      this.currentPath = '/var/log';
      this.isNativeMode = false;
      this.transportDesc = '沙箱虚拟文件系统（与终端联动）';
    }
    this.recomputeBreadcrumbs();
    await this.loadDirectory();
  }

  aboutToDisappear(): void {
    if (this.nativeTransport !== null) {
      this.nativeTransport.closeSftpSession();
      this.nativeTransport = null;
    }
  }

  private canBinaryTransfer(): boolean {
    return this.isNativeMode || this.host.mode === 'local';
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
      if (this.isNativeMode && this.nativeTransport !== null) {
        const res: SftpListWithPathResult = await this.nativeTransport.listDirWithPathSession(this.host, this.currentPath);
        this.currentPath = res.resolvedPath;
        this.files = res.entries;
        this.recomputeBreadcrumbs();
      } else if (this.isNativeMode) {
        const res: SftpListWithPathResult = await NativeSshTransport.listDirWithPath(this.host, this.currentPath);
        this.currentPath = res.resolvedPath;
        this.files = res.entries;
        this.recomputeBreadcrumbs();
      } else {
        const list: RemoteFileItem[] = await this.transport.listDir(this.host, this.currentPath);
        this.files = list;
      }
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
    if (this.currentPath === '~') {
      this.breadcrumbs = [{ label: '~', targetPath: '~' }];
      return;
    }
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
    if (this.currentPath === '/' || this.currentPath === '~') {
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
            hostMode: this.host.mode,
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
    if (item.size > 512 * 1024) {
      showToast('文件超过 512KB 在线文本编辑上限，请使用下载或在终端查看');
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
    if (this.currentPath === '~') {
      showToast('目录尚未加载完成，请先刷新重试');
      return;
    }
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
    if (this.currentPath === '~') {
      showToast('目录尚未加载完成，请先刷新重试');
      return;
    }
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

  private createDocPicker(): picker.DocumentViewPicker {
    const hostCtx: Context | undefined = this.getUIContext().getHostContext();
    if (hostCtx !== undefined) {
      return new picker.DocumentViewPicker(hostCtx);
    }
    return new picker.DocumentViewPicker();
  }

  private extractFileName(uri: string): string {
    try {
      const parsed: fileUri.FileUri = new fileUri.FileUri(uri);
      if (parsed.name !== '') {
        return parsed.name.replace(/[/\\]/g, '_');
      }
    } catch (_err) {
      // Ignore FileUri parse error and fall back to URL splitting
    }
    const clean: string = uri.split('?')[0];
    const parts: string[] = clean.split('/');
    const raw: string = parts.length > 0 ? parts[parts.length - 1] : '';
    let decoded: string = raw;
    try {
      decoded = decodeURIComponent(raw);
    } catch (_decodeErr) {
      // Keep raw segment if percent decoding fails
    }
    const safe: string = decoded.replace(/[/\\]/g, '_').trim();
    return safe === '' || safe === '.' || safe === '..' ? 'uploaded_file' : safe;
  }

  private async uploadSelectedFile(): Promise<void> {
    if (!this.canBinaryTransfer()) {
      showToast('文件导入仅支持 SSH 远程主机与 Local 本机沙箱');
      return;
    }
    if (this.currentPath === '~') {
      showToast('目录尚未加载完成，请先刷新重试');
      return;
    }
    if (this.transferStatus !== '') {
      return;
    }
    let opened: fileIo.File | null = null;
    try {
      const docPicker: picker.DocumentViewPicker = this.createDocPicker();
      const uris: string[] = await docPicker.select({ maxSelectNumber: 1 });
      if (uris.length === 0) {
        return;
      }
      const uri: string = uris[0];
      const fileName: string = this.extractFileName(uri);
      const remoteTarget: string = this.currentPath === '/' ? `/${fileName}` : `${this.currentPath}/${fileName}`;
      this.transferStatus = `正在${this.host.mode === 'local' ? '导入' : '上传'} ${fileName}...`;
      this.transferPercent = 0;
      this.transferDetail = '';
      this.canCancelTransfer = this.isNativeMode && this.nativeTransport !== null;
      opened = fileIo.openSync(uri, fileIo.OpenMode.READ_ONLY);
      let localSize: number = 0;
      try {
        localSize = fileIo.statSync(opened.fd).size;
      } catch (_stErr) {
        localSize = 0;
      }
      if (this.host.mode === 'local') {
        const localTransport: LocalShellTransport = this.transport as LocalShellTransport;
        const bytes: number = localTransport.importFromFd(opened.fd, remoteTarget);
        showToast(`导入成功：${fileName} (${formatBytes(bytes)})`);
        await this.loadDirectory();
      } else {
        const startMs: number = Date.now();
        const res: SftpTransferResult = this.nativeTransport !== null
          ? await this.nativeTransport.uploadFromFdSession(
              this.host,
              opened.fd,
              remoteTarget,
              localSize,
              (transferred: number, total: number) => {
                this.updateTransferProgress(transferred, total, startMs);
              }
            )
          : await NativeSshTransport.uploadFromFd(this.host, opened.fd, remoteTarget);
        if (res.ok) {
          showToast(`上传成功：${fileName} (${formatBytes(res.bytes)})`);
          await this.loadDirectory();
        } else {
          showToast(res.error);
        }
      }
    } catch (err) {
      showToast(`上传失败：${formatErrorMessage(err, '无法打开所选文件')}`);
    } finally {
      if (opened !== null) {
        try {
          fileIo.closeSync(opened);
        } catch (_closeErr) {
          // Ignore close error
        }
      }
      this.transferStatus = '';
      this.transferPercent = 0;
      this.transferDetail = '';
      this.canCancelTransfer = false;
    }
  }

  private updateTransferProgress(transferred: number, total: number, startMs: number): void {
    const elapsedSec: number = Math.max(0.05, (Date.now() - startMs) / 1000);
    const speedBps: number = Math.round(transferred / elapsedSec);
    if (total > 0) {
      const pct: number = Math.max(0, Math.min(100, Math.round((transferred * 100) / total)));
      this.transferPercent = pct;
      this.transferDetail = `${pct}% · ${formatBytes(transferred)} / ${formatBytes(total)} · ${formatBytes(speedBps)}/s`;
    } else {
      this.transferPercent = 0;
      this.transferDetail = `${formatBytes(transferred)} · ${formatBytes(speedBps)}/s`;
    }
  }

  private async downloadRemoteFile(item: RemoteFileItem): Promise<void> {
    if (!this.canBinaryTransfer()) {
      showToast('文件导出仅支持 SSH 远程主机与 Local 本机沙箱');
      return;
    }
    if (this.transferStatus !== '') {
      return;
    }
    let opened: fileIo.File | null = null;
    try {
      const docPicker: picker.DocumentViewPicker = this.createDocPicker();
      const uris: string[] = await docPicker.save({ newFileNames: [item.name] });
      if (uris.length === 0) {
        return;
      }
      const saveUri: string = uris[0];
      this.transferStatus = `正在${this.host.mode === 'local' ? '导出' : '下载'} ${item.name} (${formatBytes(item.size)})...`;
      this.transferPercent = 0;
      this.transferDetail = '';
      this.canCancelTransfer = this.isNativeMode && this.nativeTransport !== null;
      opened = fileIo.openSync(saveUri, fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.TRUNC);
      if (this.host.mode === 'local') {
        const localTransport: LocalShellTransport = this.transport as LocalShellTransport;
        const bytes: number = localTransport.exportToFd(item.path, opened.fd);
        showToast(`导出完成：${item.name} (${formatBytes(bytes)})`);
      } else {
        const startMs: number = Date.now();
        const res: SftpTransferResult = this.nativeTransport !== null
          ? await this.nativeTransport.downloadToFdSession(
              this.host,
              item.path,
              opened.fd,
              (transferred: number, total: number) => {
                this.updateTransferProgress(transferred, total > 0 ? total : item.size, startMs);
              }
            )
          : await NativeSshTransport.downloadToFd(this.host, item.path, opened.fd);
        if (res.ok) {
          showToast(`下载完成：${item.name} (${formatBytes(res.bytes)})`);
        } else {
          showToast(res.error);
        }
      }
    } catch (err) {
      showToast(`下载失败：${formatErrorMessage(err, '无法保存文件')}`);
    } finally {
      if (opened !== null) {
        try {
          fileIo.closeSync(opened);
        } catch (_closeErr) {
          // Ignore close error
        }
      }
      this.transferStatus = '';
      this.transferPercent = 0;
      this.transferDetail = '';
      this.canCancelTransfer = false;
    }
  }

  private openDeleteConfirmDialog(item: RemoteFileItem): void {
    const kindLabel: string = item.isDir ? '目录' : '文件';
    this.deleteDialog = new CustomDialogController({
      builder: ConfirmActionDialog({
        title: `确认删除${kindLabel}`,
        message: `确定要删除「${item.path}」吗？${item.isDir ? '将级联移除其下所有内容，' : ''}该操作不可撤销。`,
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
          .padding({ left: 10, right: 10 })
          .backgroundColor(this.palette().bgInput)
          .fontColor(this.palette().textPrimary)
          .onClick(() => {
            router.back();
          })

        Column({ space: 1 }) {
          Text(this.host.mode === 'local' ? `本地目录 · ${this.host.name}` : `SFTP · ${this.host.name}`)
            .fontSize(15)
            .fontWeight(FontWeight.Bold)
            .fontColor(this.palette().textPrimary)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          Text(this.transportDesc)
            .fontSize(11)
            .fontColor(this.palette().textSecondary)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)

        Button('+ 文件')
          .height(32)
          .fontSize(11)
          .padding({ left: 10, right: 10 })
          .backgroundColor(this.palette().primaryLight)
          .fontColor(this.palette().primary)
          .onClick(() => {
            this.openNewFileDialog();
          })

        Button('+ 目录')
          .height(32)
          .fontSize(11)
          .padding({ left: 10, right: 10 })
          .backgroundColor(this.palette().primary)
          .fontColor(Color.White)
          .onClick(() => {
            this.openMkdirDialog();
          })
      }
      .width('100%')
      .padding({ left: 12, right: 12, top: 12, bottom: 10 })
      .backgroundColor(this.palette().bgCard)

      if (this.transferStatus !== '') {
        Column({ space: 6 }) {
          Row({ space: 8 }) {
            LoadingProgress().width(16).height(16).color(this.palette().primary)
            Text(this.transferStatus)
              .fontSize(12)
              .fontColor(this.palette().primary)
              .layoutWeight(1)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
            if (this.canCancelTransfer) {
              Button('取消')
                .height(24)
                .fontSize(11)
                .padding({ left: 8, right: 8 })
                .backgroundColor(this.palette().dangerBg)
                .fontColor(AppColors.DANGER)
                .onClick(() => {
                  this.nativeTransport?.cancelSftpTransfer();
                  this.transferStatus = '正在取消传输...';
                })
            }
          }
          .width('100%')

          if (this.transferDetail !== '') {
            Progress({ value: this.transferPercent, total: 100, type: ProgressType.Linear })
              .width('100%')
              .height(4)
              .color(this.palette().primary)
            Text(this.transferDetail)
              .fontSize(11)
              .fontFamily('monospace')
              .fontColor(this.palette().textSecondary)
              .width('100%')
          }
        }
        .width('100%')
        .padding({ left: 14, right: 14, top: 8, bottom: 8 })
        .backgroundColor(this.palette().primaryLight)
      }

      // Clickable Breadcrumb & Filter
      Column({ space: 8 }) {
        Row({ space: 6 }) {
          Button('上级')
            .height(32)
            .fontSize(11)
            .padding({ left: 10, right: 10 })
            .enabled(this.currentPath !== '/' && this.currentPath !== '~')
            .backgroundColor(this.palette().bgCard)
            .fontColor(this.palette().textPrimary)
            .onClick(() => {
              this.goParentDir();
            })

          if (this.isNativeMode) {
            Button('~')
              .height(32)
              .fontSize(12)
              .fontFamily('monospace')
              .padding({ left: 9, right: 9 })
              .backgroundColor(this.palette().bgCard)
              .fontColor(this.palette().primary)
              .onClick(() => {
                this.currentPath = '~';
                this.loadDirectory();
              })
          }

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

          if (this.canBinaryTransfer()) {
            Button(this.host.mode === 'local' ? '导入' : '上传')
              .height(32)
              .fontSize(11)
              .padding({ left: 10, right: 10 })
              .enabled(this.transferStatus === '')
              .backgroundColor(this.palette().primaryLight)
              .fontColor(this.palette().primary)
              .onClick(() => {
                this.uploadSelectedFile();
              })
          }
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

                    Row({ space: 6 }) {
                      Button(item.isDir ? '打开' : '编辑')
                        .layoutWeight(1)
                        .height(30)
                        .fontSize(11)
                        .padding({ left: 8, right: 8 })
                        .backgroundColor(this.palette().primaryLight)
                        .fontColor(this.palette().primary)
                        .onClick(() => {
                          this.openFile(item);
                        })

                      if (!item.isDir && this.canBinaryTransfer()) {
                        Button(this.host.mode === 'local' ? '导出' : '下载')
                          .height(30)
                          .fontSize(11)
                          .padding({ left: 9, right: 9 })
                          .enabled(this.transferStatus === '')
                          .backgroundColor(this.palette().bgInput)
                          .fontColor(this.palette().textPrimary)
                          .onClick(() => {
                            this.downloadRemoteFile(item);
                          })
                      }

                      Button('改名')
                        .height(30)
                        .fontSize(11)
                        .padding({ left: 9, right: 9 })
                        .backgroundColor(this.palette().bgInput)
                        .fontColor(this.palette().textPrimary)
                        .onClick(() => {
                          this.openRenameDialog(item);
                        })

                      if (this.host.mode !== 'local') {
                        Button('权限')
                          .height(30)
                          .fontSize(11)
                          .padding({ left: 9, right: 9 })
                          .backgroundColor(this.palette().bgInput)
                          .fontColor(this.palette().textPrimary)
                          .onClick(() => {
                            this.openChmodDialog(item);
                          })
                      }

                      Button('删除')
                        .height(30)
                        .fontSize(11)
                        .padding({ left: 9, right: 9 })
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
