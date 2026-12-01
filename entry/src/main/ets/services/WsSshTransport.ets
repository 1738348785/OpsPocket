import { http, webSocket } from '@kit.NetworkKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { formatErrorMessage } from '../common/Utils';
import { HostItem } from '../model/HostModel';
import { RemoteFileItem, SftpActionResult, SftpReadResult } from '../model/SftpModel';
import { PrefsHelper } from '../database/PrefsHelper';
import { ITerminalTransport, TransportCallbacks } from './ITerminalTransport';

interface WsFrame {
  type: string;
  data?: string;
  error?: string;
}

interface WsConnectPayload {
  type: string;
  host: string;
  port: number;
  username: string;
  authType: string;
  password: string;
  privateKey: string;
}

interface WsInputPayload {
  type: string;
  data: string;
}

interface WsResizePayload {
  type: string;
  cols: number;
  rows: number;
}

interface SftpRequestPayload {
  host: string;
  port: number;
  username: string;
  authType: string;
  password: string;
  privateKey: string;
  path: string;
  content?: string;
  newPath?: string;
  mode?: string;
}

interface SftpListResponse {
  ok: boolean;
  data?: RemoteFileItem[];
  error?: string;
}

interface SftpReadData {
  path: string;
  content: string;
}

interface SftpReadResponse {
  ok: boolean;
  data?: SftpReadData;
  error?: string;
}

interface SftpSimpleResponse {
  ok: boolean;
  error?: string;
}

interface BridgeHealthResponse {
  ok?: boolean;
  service?: string;
  error?: string;
}

export class WsSshTransport implements ITerminalTransport {
  private ws: webSocket.WebSocket | null = null;
  private connected: boolean = false;
  private hasPendingPtyLine: boolean = false;
  private callbacks: TransportCallbacks | null = null;

  static isPlaintextRemoteBridge(url: string): boolean {
    const lower: string = url.trim().toLowerCase();
    if (!lower.startsWith('ws://') && !lower.startsWith('http://')) {
      return false;
    }
    return !lower.includes('://localhost') &&
      !lower.includes('://127.0.0.1') &&
      !lower.includes('://10.0.2.2') &&
      !lower.includes('://192.168.') &&
      !lower.includes('://10.');
  }

  async connect(host: HostItem, callbacks: TransportCallbacks): Promise<void> {
    this.callbacks = callbacks;
    this.hasPendingPtyLine = false;
    const prefs: PrefsHelper = PrefsHelper.getInstance();
    const bridgeBase: string = await prefs.getBridgeUrl();
    const token: string = (await prefs.getBridgeToken()).trim();
    if (token === '') {
      callbacks.onStatusChange(false, '未配置 Token');
      callbacks.onError('请先在「WebSocket-SSH 网关」填写与服务端一致的 Bridge Token');
      return;
    }
    const cleanBase: string = bridgeBase.endsWith('/') ? bridgeBase.substring(0, bridgeBase.length - 1) : bridgeBase;
    if (WsSshTransport.isPlaintextRemoteBridge(cleanBase)) {
      callbacks.onOutput('[安全提示] 当前网关使用明文 ws:// 非本地地址，建议在 ssh-bridge 配置 TLS 后改用 wss://\n');
    }
    const wsUrl: string = `${cleanBase}/ws/ssh`;
    const wsHeaders: Record<string, string> = {
      'X-Bridge-Token': token
    };

    const socketInst: webSocket.WebSocket = webSocket.createWebSocket();
    this.ws = socketInst;
    socketInst.on('open', (_err: BusinessError, _val: Object) => {
      if (this.ws !== socketInst) {
        return;
      }
      const payload: WsConnectPayload = {
        type: 'connect',
        host: host.host,
        port: host.port,
        username: host.username,
        authType: host.authType,
        password: host.password,
        privateKey: host.privateKey
      };
      socketInst.send(JSON.stringify(payload));
    });

    socketInst.on('message', (_err: BusinessError, value: string | ArrayBuffer) => {
      if (this.ws !== socketInst || typeof value !== 'string') {
        return;
      }
      try {
        const frame: WsFrame = JSON.parse(value) as WsFrame;
        if (frame.type === 'connected') {
          this.connected = true;
          this.callbacks?.onStatusChange(true, 'SSH 网关已连接');
          this.callbacks?.onOutput(`[SSH Connected] ${host.username}@${host.host}:${host.port}\n`);
        } else if (frame.type === 'output' && frame.data !== undefined) {
          this.callbacks?.onOutput(frame.data);
        } else if (frame.type === 'error') {
          const msg: string = frame.error !== undefined ? frame.error : 'SSH 会话错误';
          this.callbacks?.onError(msg);
        }
      } catch (_parseErr) {
        this.callbacks?.onOutput(value);
      }
    });

    socketInst.on('close', (_err: BusinessError, _closeResult: webSocket.CloseResult) => {
      if (this.ws !== socketInst) {
        return;
      }
      this.connected = false;
      this.hasPendingPtyLine = false;
      this.callbacks?.onStatusChange(false, 'SSH 连接已关闭');
    });

    socketInst.on('error', (err: BusinessError) => {
      if (this.ws !== socketInst) {
        return;
      }
      this.connected = false;
      this.hasPendingPtyLine = false;
      const errMsg: string = err.message !== undefined && err.message !== ''
        ? err.message
        : `无法连接 ssh-bridge (${cleanBase})，请确认网关已启动或切换为沙箱模式`;
      this.callbacks?.onStatusChange(false, '连接失败');
      this.callbacks?.onError(errMsg);
    });

    try {
      await socketInst.connect(wsUrl, { header: wsHeaders });
    } catch (err) {
      if (this.ws === socketInst) {
        this.connected = false;
        callbacks.onStatusChange(false, '连接失败');
        callbacks.onError(`WebSocket 连接异常: ${formatErrorMessage(err, '连接失败')}`);
      }
    }
  }

  async disconnect(): Promise<void> {
    const activeWs: webSocket.WebSocket | null = this.ws;
    const wasConnected: boolean = this.connected;
    this.ws = null;
    this.connected = false;
    this.hasPendingPtyLine = false;
    if (activeWs !== null) {
      try {
        activeWs.off('open');
        activeWs.off('message');
        activeWs.off('close');
        activeWs.off('error');
        await activeWs.close();
      } catch (_err) {
        // Ignore close error
      }
    }
    if (wasConnected) {
      this.callbacks?.onStatusChange(false, '已断开');
    }
  }

  async sendCommand(cmd: string): Promise<void> {
    if (this.ws === null || !this.connected) {
      this.callbacks?.onError('SSH 未连接，请重试连接或检查 ssh-bridge 服务');
      return;
    }
    // If Tab autocomplete pushed a partial prefix into the remote PTY line, clear it with Ctrl+U (\x15) first
    const prefixClear: string = this.hasPendingPtyLine ? '\x15' : '';
    this.hasPendingPtyLine = false;
    const line: string = cmd.endsWith('\n') ? cmd : `${cmd}\n`;
    const payload: WsInputPayload = {
      type: 'input',
      data: `${prefixClear}${line}`
    };
    await this.ws.send(JSON.stringify(payload));
  }

  async sendRaw(data: string): Promise<void> {
    if (this.ws === null || !this.connected) {
      return;
    }
    if (data === '\x03' || data === '\n' || data === '\r') {
      this.hasPendingPtyLine = false;
    }
    const payload: WsInputPayload = {
      type: 'input',
      data: data
    };
    await this.ws.send(JSON.stringify(payload));
  }

  async resize(cols: number, rows: number): Promise<void> {
    if (this.ws === null || !this.connected) {
      return;
    }
    const payload: WsResizePayload = {
      type: 'resize',
      cols: cols,
      rows: rows
    };
    try {
      await this.ws.send(JSON.stringify(payload));
    } catch (_err) {
      // Ignore resize errors during teardown
    }
  }

  async autocomplete(prefix: string): Promise<string> {
    if (!this.connected) {
      return '';
    }
    if (!this.hasPendingPtyLine) {
      await this.sendRaw(`${prefix}\t`);
      this.hasPendingPtyLine = true;
    } else {
      await this.sendRaw('\t');
    }
    return '';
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

  private static toHttpBridgeBase(wsBase: string): string {
    let httpBase: string = wsBase.trim();
    if (httpBase.startsWith('wss://')) {
      httpBase = `https://${httpBase.substring(6)}`;
    } else if (httpBase.startsWith('ws://')) {
      httpBase = `http://${httpBase.substring(5)}`;
    }
    return httpBase.endsWith('/') ? httpBase.substring(0, httpBase.length - 1) : httpBase;
  }

  static async testBridgeHealth(customUrl?: string, customToken?: string): Promise<string> {
    const prefs: PrefsHelper = PrefsHelper.getInstance();
    const rawUrl: string = customUrl !== undefined ? customUrl.trim() : (await prefs.getBridgeUrl()).trim();
    const token: string = customToken !== undefined ? customToken.trim() : (await prefs.getBridgeToken()).trim();
    if (rawUrl === '') {
      return '请先填写 ssh-bridge 网关地址（如 ws://10.0.2.2:8765）';
    }
    const httpBase: string = WsSshTransport.toHttpBridgeBase(rawUrl);
    const startMs: number = Date.now();
    const headers: Record<string, string> = {
      'X-Bridge-Token': token
    };
    const req: http.HttpRequest = http.createHttp();
    try {
      const resp: http.HttpResponse = await req.request(`${httpBase}/health`, {
        method: http.RequestMethod.GET,
        header: headers,
        connectTimeout: 5000,
        readTimeout: 8000
      });
      const rtt: number = Date.now() - startMs;
      if (resp.responseCode === 401) {
        return '鉴权失败 (401)：请核对 X-Bridge-Token';
      }
      if (resp.responseCode < 200 || resp.responseCode >= 300) {
        return `网关返回异常状态 HTTP ${resp.responseCode} (${rtt} ms)`;
      }
      const raw: string = typeof resp.result === 'string' ? resp.result : JSON.stringify(resp.result);
      try {
        const parsed: BridgeHealthResponse = JSON.parse(raw) as BridgeHealthResponse;
        if (parsed.ok) {
          const svc: string = parsed.service !== undefined ? parsed.service : 'ssh-bridge';
          return `网关连通正常 (${svc} · ${rtt} ms)`;
        }
        const errDetail: string = parsed.error !== undefined ? parsed.error : '未知异常';
        return `网关返回错误: ${errDetail}`;
      } catch (_parseErr) {
        return `网关响应异常格式 (HTTP ${resp.responseCode} · ${rtt} ms)`;
      }
    } catch (err) {
      const e: BusinessError = err as BusinessError;
      return `网关连接失败: ${e.message}`;
    } finally {
      req.destroy();
    }
  }

  private async getHttpBridgeBase(): Promise<string> {
    const wsBase: string = await PrefsHelper.getInstance().getBridgeUrl();
    return WsSshTransport.toHttpBridgeBase(wsBase);
  }

  private buildSftpPayload(
    host: HostItem,
    path: string,
    content?: string,
    newPath?: string,
    mode?: string
  ): SftpRequestPayload {
    return {
      host: host.host,
      port: host.port,
      username: host.username,
      authType: host.authType,
      password: host.password,
      privateKey: host.privateKey,
      path: path,
      content: content,
      newPath: newPath,
      mode: mode
    };
  }

  private async postSftp(action: string, payload: SftpRequestPayload): Promise<string> {
    const base: string = await this.getHttpBridgeBase();
    const token: string = await PrefsHelper.getInstance().getBridgeToken();
    const headers: Record<string, string> = {
      'Content-Type': 'application/json',
      'X-Bridge-Token': token
    };
    const req: http.HttpRequest = http.createHttp();
    try {
      const resp: http.HttpResponse = await req.request(`${base}/api/sftp/${action}`, {
        method: http.RequestMethod.POST,
        header: headers,
        extraData: JSON.stringify(payload),
        connectTimeout: 8000,
        readTimeout: 15000
      });
      const raw: string = typeof resp.result === 'string' ? resp.result : JSON.stringify(resp.result);
      if (resp.responseCode === 401) {
        throw new Error('网关鉴权失败 (401)：请核对 X-Bridge-Token');
      }
      if (resp.responseCode < 200 || resp.responseCode >= 300) {
        try {
          const parsedErr: SftpSimpleResponse = JSON.parse(raw) as SftpSimpleResponse;
          if (parsedErr.error !== undefined && parsedErr.error !== '') {
            throw new Error(parsedErr.error);
          }
        } catch (innerErr) {
          if (innerErr instanceof Error && innerErr.message !== '' && !(innerErr instanceof SyntaxError)) {
            throw innerErr;
          }
        }
        throw new Error(`网关 HTTP ${resp.responseCode}`);
      }
      return raw;
    } finally {
      req.destroy();
    }
  }

  async listDir(host: HostItem, path: string): Promise<RemoteFileItem[]> {
    const raw: string = await this.postSftp('list', this.buildSftpPayload(host, path));
    let parsed: SftpListResponse;
    try {
      parsed = JSON.parse(raw) as SftpListResponse;
    } catch (_err) {
      throw new Error('SFTP 接口返回了无效响应格式');
    }
    if (!parsed.ok || parsed.data === undefined) {
      throw new Error(parsed.error !== undefined ? parsed.error : 'SFTP 列目录失败');
    }
    return parsed.data;
  }

  async readFile(host: HostItem, path: string): Promise<SftpReadResult> {
    try {
      const raw: string = await this.postSftp('read', this.buildSftpPayload(host, path));
      const parsed: SftpReadResponse = JSON.parse(raw) as SftpReadResponse;
      if (!parsed.ok || parsed.data === undefined) {
        return { ok: false, content: '', error: parsed.error !== undefined ? parsed.error : '读取失败' };
      }
      return { ok: true, content: parsed.data.content, error: '' };
    } catch (err) {
      return { ok: false, content: '', error: formatErrorMessage(err, 'SFTP 读取失败') };
    }
  }

  async writeFile(host: HostItem, path: string, content: string): Promise<SftpActionResult> {
    return await this.runSimpleSftp('write', this.buildSftpPayload(host, path, content));
  }

  async makeDir(host: HostItem, path: string): Promise<SftpActionResult> {
    return await this.runSimpleSftp('mkdir', this.buildSftpPayload(host, path));
  }

  async renamePath(host: HostItem, oldPath: string, newPath: string): Promise<SftpActionResult> {
    return await this.runSimpleSftp('rename', this.buildSftpPayload(host, oldPath, undefined, newPath));
  }

  async chmodPath(host: HostItem, path: string, octalMode: string): Promise<SftpActionResult> {
    return await this.runSimpleSftp('chmod', this.buildSftpPayload(host, path, undefined, undefined, octalMode));
  }

  async deletePath(host: HostItem, path: string): Promise<SftpActionResult> {
    return await this.runSimpleSftp('delete', this.buildSftpPayload(host, path));
  }

  private async runSimpleSftp(action: string, payload: SftpRequestPayload): Promise<SftpActionResult> {
    try {
      const raw: string = await this.postSftp(action, payload);
      const parsed: SftpSimpleResponse = JSON.parse(raw) as SftpSimpleResponse;
      return { ok: parsed.ok, error: parsed.error !== undefined ? parsed.error : '' };
    } catch (err) {
      return { ok: false, error: formatErrorMessage(err, 'SFTP 操作失败') };
    }
  }
}
