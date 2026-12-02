import sshNative, {
  NativeHostConfig,
  NativeProbeResult,
  NativeSftpEntry,
  NativeSftpListResult
} from 'libopspocket_ssh.so';
import { formatErrorMessage } from '../common/Utils';
import { PrefsHelper } from '../database/PrefsHelper';
import { HostItem } from '../model/HostModel';
import { RemoteFileItem, SftpActionResult, SftpReadResult } from '../model/SftpModel';
import { ITerminalTransport, TransportCallbacks } from './ITerminalTransport';

export interface SftpTransferResult {
  ok: boolean;
  bytes: number;
  error: string;
}

export interface SftpListWithPathResult {
  resolvedPath: string;
  entries: RemoteFileItem[];
}

export class NativeSshTransport implements ITerminalTransport {
  private sessionId: number = -1;
  private connected: boolean = false;
  private cols: number = 80;
  private rows: number = 24;
  private callbacks: TransportCallbacks | null = null;

  static buildConfig(host: HostItem): NativeHostConfig {
    return {
      host: host.host.trim(),
      port: host.port > 0 ? host.port : 22,
      username: host.username.trim() === '' ? 'root' : host.username.trim(),
      authType: host.authType,
      password: host.password,
      privateKey: host.privateKey,
      knownHostsPath: PrefsHelper.getInstance().getKnownHostsPath(),
      strictHostKey: false
    };
  }

  static async probeHost(host: HostItem): Promise<NativeProbeResult> {
    try {
      return await sshNative.probeSsh(NativeSshTransport.buildConfig(host));
    } catch (err) {
      return {
        ok: false,
        latencyMs: 0,
        fingerprint: '',
        message: formatErrorMessage(err, 'SSH 连接测试失败')
      };
    }
  }

  static removeKnownHost(host: string, port: number): boolean {
    const path: string = PrefsHelper.getInstance().getKnownHostsPath();
    if (path === '') {
      return false;
    }
    return sshNative.removeKnownHost(path, host.trim(), port > 0 ? port : 22);
  }

  static clearKnownHosts(): boolean {
    const path: string = PrefsHelper.getInstance().getKnownHostsPath();
    if (path === '') {
      return false;
    }
    return sshNative.clearKnownHosts(path);
  }

  async connect(host: HostItem, callbacks: TransportCallbacks): Promise<void> {
    await this.disconnect();
    this.callbacks = callbacks;
    this.connected = false;

    const cfg: NativeHostConfig = NativeSshTransport.buildConfig(host);
    if (cfg.host === '' || cfg.username === '') {
      callbacks.onStatusChange(false, '参数无效');
      callbacks.onError('请填写有效的主机地址和用户名');
      return;
    }

    const sid: number = sshNative.openShell(cfg, this.cols, this.rows, {
      onOutput: (text: string) => {
        if (this.sessionId !== sid || this.callbacks === null) {
          return;
        }
        this.callbacks.onOutput(text);
      },
      onStatus: (connected: boolean, label: string) => {
        if (this.sessionId !== sid || this.callbacks === null) {
          return;
        }
        this.connected = connected;
        this.callbacks.onStatusChange(connected, label);
      },
      onError: (msg: string) => {
        if (this.sessionId !== sid || this.callbacks === null) {
          return;
        }
        this.callbacks.onError(msg);
      }
    });

    if (sid <= 0) {
      callbacks.onStatusChange(false, '启动失败');
      callbacks.onError('无法创建 SSH 会话');
      return;
    }
    this.sessionId = sid;
  }

  async disconnect(): Promise<void> {
    const prevId: number = this.sessionId;
    this.sessionId = -1;
    this.connected = false;
    if (prevId > 0) {
      sshNative.closeShell(prevId);
    }
  }

  async sendCommand(cmd: string): Promise<void> {
    if (this.sessionId <= 0 || !this.connected) {
      this.callbacks?.onError('SSH 未连接，无法发送指令');
      return;
    }
    sshNative.writeShell(this.sessionId, `${cmd}\n`);
  }

  async sendRaw(data: string): Promise<void> {
    if (this.sessionId <= 0 || !this.connected) {
      return;
    }
    sshNative.writeShell(this.sessionId, data);
  }

  async resize(cols: number, rows: number): Promise<void> {
    this.cols = cols > 0 ? cols : 80;
    this.rows = rows > 0 ? rows : 24;
    if (this.sessionId > 0 && this.connected) {
      sshNative.resizeShell(this.sessionId, this.cols, this.rows);
    }
  }

  async autocomplete(prefix: string): Promise<string> {
    return prefix;
  }

  shouldEchoCommand(): boolean {
    return false;
  }

  isConnected(): boolean {
    return this.connected;
  }

  getCwd(): string {
    return '~';
  }

  async listDir(host: HostItem, path: string): Promise<RemoteFileItem[]> {
    const target: string = path.trim() === '' ? '/' : path.trim();
    const rawList: NativeSftpEntry[] = await sshNative.sftpListDir(NativeSshTransport.buildConfig(host), target);
    return NativeSshTransport.mapSftpEntries(rawList);
  }

  static async listDirWithPath(host: HostItem, path: string): Promise<SftpListWithPathResult> {
    const target: string = path.trim() === '' ? '~' : path.trim();
    const rawRes: NativeSftpListResult = await sshNative.sftpListDirResolved(NativeSshTransport.buildConfig(host), target);
    return {
      resolvedPath: rawRes.resolvedPath !== '' ? rawRes.resolvedPath : '/',
      entries: NativeSshTransport.mapSftpEntries(rawRes.entries)
    };
  }

  private static mapSftpEntries(rawList: NativeSftpEntry[]): RemoteFileItem[] {
    const items: RemoteFileItem[] = [];
    for (let i = 0; i < rawList.length; i++) {
      const e: NativeSftpEntry = rawList[i];
      items.push({
        name: e.name,
        path: e.path,
        isDir: e.isDir,
        size: e.size,
        permissions: e.permissions,
        modifiedAt: e.modifiedAt,
        content: ''
      });
    }
    return items;
  }

  async readFile(host: HostItem, path: string): Promise<SftpReadResult> {
    try {
      const content: string = await sshNative.sftpReadFile(NativeSshTransport.buildConfig(host), path);
      return { ok: true, content: content, error: '' };
    } catch (err) {
      return { ok: false, content: '', error: formatErrorMessage(err, 'SFTP 读取失败') };
    }
  }

  async writeFile(host: HostItem, path: string, content: string): Promise<SftpActionResult> {
    try {
      await sshNative.sftpWriteFile(NativeSshTransport.buildConfig(host), path, content);
      return { ok: true, error: '' };
    } catch (err) {
      return { ok: false, error: formatErrorMessage(err, 'SFTP 写入失败') };
    }
  }

  async makeDir(host: HostItem, path: string): Promise<SftpActionResult> {
    try {
      await sshNative.sftpMkdir(NativeSshTransport.buildConfig(host), path);
      return { ok: true, error: '' };
    } catch (err) {
      return { ok: false, error: formatErrorMessage(err, 'SFTP 新建目录失败') };
    }
  }

  async renamePath(host: HostItem, oldPath: string, newPath: string): Promise<SftpActionResult> {
    try {
      await sshNative.sftpRename(NativeSshTransport.buildConfig(host), oldPath, newPath);
      return { ok: true, error: '' };
    } catch (err) {
      return { ok: false, error: formatErrorMessage(err, 'SFTP 重命名失败') };
    }
  }

  async chmodPath(host: HostItem, path: string, octalMode: string): Promise<SftpActionResult> {
    try {
      await sshNative.sftpChmod(NativeSshTransport.buildConfig(host), path, octalMode);
      return { ok: true, error: '' };
    } catch (err) {
      return { ok: false, error: formatErrorMessage(err, 'SFTP 修改权限失败') };
    }
  }

  async deletePath(host: HostItem, path: string): Promise<SftpActionResult> {
    try {
      await sshNative.sftpDelete(NativeSshTransport.buildConfig(host), path);
      return { ok: true, error: '' };
    } catch (err) {
      return { ok: false, error: formatErrorMessage(err, 'SFTP 删除失败') };
    }
  }

  static async downloadToFd(host: HostItem, remotePath: string, localFd: number): Promise<SftpTransferResult> {
    try {
      const bytes: number = await sshNative.sftpDownloadToFd(
        NativeSshTransport.buildConfig(host),
        remotePath,
        localFd
      );
      return { ok: true, bytes: bytes, error: '' };
    } catch (err) {
      return { ok: false, bytes: 0, error: formatErrorMessage(err, 'SFTP 下载失败') };
    }
  }

  static async uploadFromFd(host: HostItem, localFd: number, remotePath: string): Promise<SftpTransferResult> {
    try {
      const bytes: number = await sshNative.sftpUploadFromFd(
        NativeSshTransport.buildConfig(host),
        localFd,
        remotePath
      );
      return { ok: true, bytes: bytes, error: '' };
    } catch (err) {
      return { ok: false, bytes: 0, error: formatErrorMessage(err, 'SFTP 上传失败') };
    }
  }
}
