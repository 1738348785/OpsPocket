import sshNative, {
  NativeExecResult,
  NativeHostConfig,
  NativeKeypairResult,
  NativeKnownHostEntry,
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
  private sftpSessionId: number = -1;
  private connected: boolean = false;
  private cols: number = 80;
  private rows: number = 24;
  private callbacks: TransportCallbacks | null = null;

  static buildConfig(host: HostItem): NativeHostConfig {
    const prefs: PrefsHelper = PrefsHelper.getInstance();
    return {
      host: host.host.trim(),
      port: host.port > 0 ? host.port : 22,
      username: host.username.trim() === '' ? 'root' : host.username.trim(),
      authType: host.authType,
      password: host.password,
      privateKey: host.privateKey,
      knownHostsPath: prefs.getKnownHostsPath(),
      strictHostKey: prefs.getStrictHostKeySync()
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

  static async execCommand(host: HostItem, command: string, timeoutMs: number = 10000): Promise<NativeExecResult> {
    const cleanCmd: string = command.trim();
    if (cleanCmd === '') {
      return {
        ok: false,
        exitCode: -1,
        stdout: '',
        stderr: '',
        durationMs: 0,
        error: '待执行命令不能为空'
      };
    }
    try {
      return await sshNative.sshExec(NativeSshTransport.buildConfig(host), cleanCmd, timeoutMs);
    } catch (err) {
      return {
        ok: false,
        exitCode: -1,
        stdout: '',
        stderr: '',
        durationMs: 0,
        error: formatErrorMessage(err, 'SSH 远端命令执行失败')
      };
    }
  }

  static listKnownHosts(): NativeKnownHostEntry[] {
    const path: string = PrefsHelper.getInstance().getKnownHostsPath();
    if (path === '') {
      return [];
    }
    return sshNative.listKnownHosts(path);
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

  static generateEd25519Keypair(comment: string = 'opspocket', passphrase: string = ''): NativeKeypairResult {
    try {
      return sshNative.generateEd25519Keypair(comment, passphrase);
    } catch (err) {
      return {
        ok: false,
        privateKeyPem: '',
        publicKeyOpenSsh: '',
        fingerprint: '',
        error: formatErrorMessage(err, '生成 Ed25519 密钥对失败')
      };
    }
  }

  openSftpSession(host: HostItem): boolean {
    this.closeSftpSession();
    const sid: number = sshNative.openSftpSession(NativeSshTransport.buildConfig(host));
    if (sid > 0) {
      this.sftpSessionId = sid;
      return true;
    }
    return false;
  }

  closeSftpSession(): void {
    const prevSftpId: number = this.sftpSessionId;
    this.sftpSessionId = -1;
    if (prevSftpId > 0) {
      sshNative.closeSftpSession(prevSftpId);
    }
  }

  cancelSftpTransfer(): boolean {
    if (this.sftpSessionId <= 0) {
      return false;
    }
    return sshNative.cancelSftpTransfer(this.sftpSessionId);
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
    this.closeSftpSession();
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
    if (this.sftpSessionId > 0) {
      const res: NativeSftpListResult = await sshNative.sftpSessionListDir(this.sftpSessionId, target);
      return NativeSshTransport.mapSftpEntries(res.entries);
    }
    const rawList: NativeSftpEntry[] = await sshNative.sftpListDir(NativeSshTransport.buildConfig(host), target);
    return NativeSshTransport.mapSftpEntries(rawList);
  }

  async listDirWithPathSession(host: HostItem, path: string): Promise<SftpListWithPathResult> {
    const target: string = path.trim() === '' ? '~' : path.trim();
    if (this.sftpSessionId <= 0) {
      this.openSftpSession(host);
    }
    const rawRes: NativeSftpListResult = this.sftpSessionId > 0
      ? await sshNative.sftpSessionListDir(this.sftpSessionId, target)
      : await sshNative.sftpListDirResolved(NativeSshTransport.buildConfig(host), target);
    return {
      resolvedPath: rawRes.resolvedPath !== '' ? rawRes.resolvedPath : '/',
      entries: NativeSshTransport.mapSftpEntries(rawRes.entries)
    };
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
      const content: string = this.sftpSessionId > 0
        ? await sshNative.sftpSessionReadFile(this.sftpSessionId, path)
        : await sshNative.sftpReadFile(NativeSshTransport.buildConfig(host), path);
      return { ok: true, content: content, error: '' };
    } catch (err) {
      return { ok: false, content: '', error: formatErrorMessage(err, 'SFTP 读取失败') };
    }
  }

  async writeFile(host: HostItem, path: string, content: string): Promise<SftpActionResult> {
    try {
      if (this.sftpSessionId > 0) {
        await sshNative.sftpSessionWriteFile(this.sftpSessionId, path, content);
      } else {
        await sshNative.sftpWriteFile(NativeSshTransport.buildConfig(host), path, content);
      }
      return { ok: true, error: '' };
    } catch (err) {
      return { ok: false, error: formatErrorMessage(err, 'SFTP 写入失败') };
    }
  }

  async makeDir(host: HostItem, path: string): Promise<SftpActionResult> {
    try {
      if (this.sftpSessionId > 0) {
        await sshNative.sftpSessionMkdir(this.sftpSessionId, path);
      } else {
        await sshNative.sftpMkdir(NativeSshTransport.buildConfig(host), path);
      }
      return { ok: true, error: '' };
    } catch (err) {
      return { ok: false, error: formatErrorMessage(err, 'SFTP 新建目录失败') };
    }
  }

  async renamePath(host: HostItem, oldPath: string, newPath: string): Promise<SftpActionResult> {
    try {
      if (this.sftpSessionId > 0) {
        await sshNative.sftpSessionRename(this.sftpSessionId, oldPath, newPath);
      } else {
        await sshNative.sftpRename(NativeSshTransport.buildConfig(host), oldPath, newPath);
      }
      return { ok: true, error: '' };
    } catch (err) {
      return { ok: false, error: formatErrorMessage(err, 'SFTP 重命名失败') };
    }
  }

  async chmodPath(host: HostItem, path: string, octalMode: string): Promise<SftpActionResult> {
    try {
      if (this.sftpSessionId > 0) {
        await sshNative.sftpSessionChmod(this.sftpSessionId, path, octalMode);
      } else {
        await sshNative.sftpChmod(NativeSshTransport.buildConfig(host), path, octalMode);
      }
      return { ok: true, error: '' };
    } catch (err) {
      return { ok: false, error: formatErrorMessage(err, 'SFTP 修改权限失败') };
    }
  }

  async deletePath(host: HostItem, path: string): Promise<SftpActionResult> {
    try {
      if (this.sftpSessionId > 0) {
        await sshNative.sftpSessionDelete(this.sftpSessionId, path);
      } else {
        await sshNative.sftpDelete(NativeSshTransport.buildConfig(host), path);
      }
      return { ok: true, error: '' };
    } catch (err) {
      return { ok: false, error: formatErrorMessage(err, 'SFTP 删除失败') };
    }
  }

  async downloadToFdSession(
    host: HostItem,
    remotePath: string,
    localFd: number,
    onProgress?: (transferred: number, total: number) => void
  ): Promise<SftpTransferResult> {
    try {
      if (this.sftpSessionId <= 0) {
        this.openSftpSession(host);
      }
      const bytes: number = this.sftpSessionId > 0
        ? await sshNative.sftpSessionDownload(this.sftpSessionId, remotePath, localFd, onProgress)
        : await sshNative.sftpDownloadToFd(NativeSshTransport.buildConfig(host), remotePath, localFd);
      return { ok: true, bytes: bytes, error: '' };
    } catch (err) {
      return { ok: false, bytes: 0, error: formatErrorMessage(err, 'SFTP 下载失败') };
    }
  }

  async uploadFromFdSession(
    host: HostItem,
    localFd: number,
    remotePath: string,
    totalBytes: number,
    onProgress?: (transferred: number, total: number) => void
  ): Promise<SftpTransferResult> {
    try {
      if (this.sftpSessionId <= 0) {
        this.openSftpSession(host);
      }
      const bytes: number = this.sftpSessionId > 0
        ? await sshNative.sftpSessionUpload(this.sftpSessionId, localFd, remotePath, totalBytes, onProgress)
        : await sshNative.sftpUploadFromFd(NativeSshTransport.buildConfig(host), localFd, remotePath);
      return { ok: true, bytes: bytes, error: '' };
    } catch (err) {
      return { ok: false, bytes: 0, error: formatErrorMessage(err, 'SFTP 上传失败') };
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
