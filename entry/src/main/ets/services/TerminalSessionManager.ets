import { StreamChunkResult, TerminalLine, appendAnsiStreamChunk } from '../common/AnsiParser';
import { trimReplayBuffer } from '../common/Utils';
import { PrefsHelper } from '../database/PrefsHelper';
import { HostItem, HostMode, cloneHostItem } from '../model/HostModel';
import { ITerminalTransport } from './ITerminalTransport';
import { MockShellTransport } from './MockShellTransport';
import { SshTransportFactory } from './SshTransportFactory';

export const TERMINAL_SESSIONS_TICK_KEY: string = 'terminalSessionsTick';

export interface TerminalSessionSummary {
  sessionKey: string;
  hostId: number;
  hostName: string;
  hostMode: HostMode;
  isConnected: boolean;
  statusLabel: string;
  unreadCount: number;
}

export interface TerminalSessionUiListener {
  onSessionOutput: (sessionKey: string, text: string) => void;
  onSessionStatus: (sessionKey: string, connected: boolean, label: string, lastError: string) => void;
  onSessionError: (sessionKey: string, msg: string) => void;
  onSessionsChanged: () => void;
}

export class ManagedTerminalSession {
  sessionKey: string;
  host: HostItem;
  transport: ITerminalTransport;
  isConnected: boolean = false;
  statusLabel: string = '正在连接...';
  lastConnectError: string = '';
  forceSandbox: boolean = false;
  rawReplayBuffer: string = '';
  recentContextLines: TerminalLine[] = [];
  pendingLine: TerminalLine | null = null;
  nextLineId: number = 1;
  sandboxLineBuf: string = '';
  echoBusy: boolean = false;
  promptShown: boolean = false;
  unreadCount: number = 0;
  cmdHistory: string[] = [];
  historyCursor: number = -1;
  historyLoaded: boolean = false;
  connectEpoch: number = 0;

  constructor(sessionKey: string, host: HostItem) {
    this.sessionKey = sessionKey;
    this.host = cloneHostItem(host);
    this.transport = new MockShellTransport();
  }

  getHistoryStorageKey(): string {
    return this.host.mode === 'local' ? 'local' : `${this.host.id}`;
  }

  formatEchoPrompt(): string {
    const hostTag: string = this.host.mode === 'local' ? 'device' : this.host.name;
    return `\x1b[32m${this.host.username}@${hostTag}\x1b[0m:\x1b[36m${this.transport.getCwd()}\x1b[0m$ `;
  }

  appendOutput(text: string, isActiveInUi: boolean): void {
    if (text === '') {
      return;
    }
    this.rawReplayBuffer = trimReplayBuffer(this.rawReplayBuffer + text);
    const res: StreamChunkResult = appendAnsiStreamChunk(text, this.pendingLine, this.nextLineId);
    this.nextLineId = res.nextId;
    this.pendingLine = res.pendingLine;
    if (res.completedLines.length > 0) {
      const combined: TerminalLine[] = this.recentContextLines.concat(res.completedLines);
      this.recentContextLines = combined.length > 60 ? combined.slice(combined.length - 60) : combined;
    }
    if (!isActiveInUi) {
      this.unreadCount += 1;
    }
  }

  clearScreenBuffer(): void {
    this.rawReplayBuffer = '';
    this.recentContextLines = [];
    this.pendingLine = null;
    this.promptShown = false;
  }

  getRecentPlainOutput(limit: number): string {
    const recentLines: string[] = [];
    const tail: TerminalLine[] = this.recentContextLines.slice(-limit);
    for (let i = 0; i < tail.length; i++) {
      recentLines.push(tail[i].text);
    }
    if (this.pendingLine !== null && this.pendingLine.text !== '') {
      recentLines.push(this.pendingLine.text);
    }
    return recentLines.join('\n');
  }
}

export class TerminalSessionManager {
  private static instance: TerminalSessionManager | null = null;
  private sessions: Map<string, ManagedTerminalSession> = new Map<string, ManagedTerminalSession>();
  private sessionOrder: string[] = [];
  private activeUiSessionKey: string = '';
  private uiListener: TerminalSessionUiListener | null = null;

  private constructor() {}

  static getInstance(): TerminalSessionManager {
    if (TerminalSessionManager.instance === null) {
      TerminalSessionManager.instance = new TerminalSessionManager();
    }
    return TerminalSessionManager.instance;
  }

  static buildSessionKey(host: HostItem): string {
    if (host.mode === 'local') {
      return 'local';
    }
    if (host.id > 0) {
      return `host_${host.id}`;
    }
    return `adhoc_${host.mode}_${host.username}_${host.host}_${host.port}`;
  }

  private bumpSessionsTick(): void {
    const cur: number = AppStorage.get<number>(TERMINAL_SESSIONS_TICK_KEY) ?? 0;
    AppStorage.setOrCreate<number>(TERMINAL_SESSIONS_TICK_KEY, cur + 1);
    this.uiListener?.onSessionsChanged();
  }

  attachUiListener(listener: TerminalSessionUiListener): void {
    this.uiListener = listener;
  }

  detachUiListener(listener: TerminalSessionUiListener): void {
    if (this.uiListener === listener) {
      this.uiListener = null;
      this.activeUiSessionKey = '';
    }
  }

  setActiveUiSession(sessionKey: string): void {
    this.activeUiSessionKey = sessionKey;
    const sess: ManagedTerminalSession | undefined = this.sessions.get(sessionKey);
    if (sess !== undefined && sess.unreadCount > 0) {
      sess.unreadCount = 0;
      this.bumpSessionsTick();
    }
  }

  getSession(sessionKey: string): ManagedTerminalSession | null {
    return this.sessions.get(sessionKey) ?? null;
  }

  getFirstSession(): ManagedTerminalSession | null {
    for (let i = 0; i < this.sessionOrder.length; i++) {
      const s: ManagedTerminalSession | undefined = this.sessions.get(this.sessionOrder[i]);
      if (s !== undefined) {
        return s;
      }
    }
    return null;
  }

  getActiveSessionCount(): number {
    return this.sessionOrder.length;
  }

  getConnectedSessionCount(): number {
    let count: number = 0;
    for (let i = 0; i < this.sessionOrder.length; i++) {
      const s: ManagedTerminalSession | undefined = this.sessions.get(this.sessionOrder[i]);
      if (s !== undefined && s.isConnected) {
        count += 1;
      }
    }
    return count;
  }

  hasLiveSessionForHost(host: HostItem): boolean {
    const key: string = TerminalSessionManager.buildSessionKey(host);
    const s: ManagedTerminalSession | undefined = this.sessions.get(key);
    return s !== undefined && s.isConnected;
  }

  listSummaries(): TerminalSessionSummary[] {
    const out: TerminalSessionSummary[] = [];
    for (let i = 0; i < this.sessionOrder.length; i++) {
      const s: ManagedTerminalSession | undefined = this.sessions.get(this.sessionOrder[i]);
      if (s !== undefined) {
        out.push({
          sessionKey: s.sessionKey,
          hostId: s.host.id,
          hostName: s.host.name,
          hostMode: s.host.mode,
          isConnected: s.isConnected,
          statusLabel: s.statusLabel,
          unreadCount: s.unreadCount
        });
      }
    }
    return out;
  }

  getOrCreateSession(host: HostItem): ManagedTerminalSession {
    const key: string = TerminalSessionManager.buildSessionKey(host);
    const existing: ManagedTerminalSession | undefined = this.sessions.get(key);
    if (existing !== undefined) {
      existing.host = cloneHostItem(host);
      return existing;
    }
    const created: ManagedTerminalSession = new ManagedTerminalSession(key, host);
    this.sessions.set(key, created);
    this.sessionOrder.push(key);
    this.bumpSessionsTick();
    return created;
  }

  async ensureHistoryLoaded(session: ManagedTerminalSession): Promise<void> {
    if (session.historyLoaded) {
      return;
    }
    try {
      session.cmdHistory = await PrefsHelper.getInstance().getTerminalHistory(session.getHistoryStorageKey());
    } catch (_err) {
      session.cmdHistory = [];
    }
    session.historyLoaded = true;
  }

  appendSessionOutput(session: ManagedTerminalSession, text: string): void {
    const isActive: boolean = this.uiListener !== null && this.activeUiSessionKey === session.sessionKey;
    session.appendOutput(text, isActive);
    if (isActive) {
      this.uiListener?.onSessionOutput(session.sessionKey, text);
    }
  }

  printLocalPromptIfReady(session: ManagedTerminalSession): void {
    if (session.isConnected && session.transport.shouldEchoCommand() && !session.promptShown) {
      this.appendSessionOutput(session, session.formatEchoPrompt());
      session.promptShown = true;
    }
  }

  async connectSession(
    session: ManagedTerminalSession,
    cols: number,
    rows: number,
    forceSandbox: boolean = false,
    skipInitialPrompt: boolean = false
  ): Promise<void> {
    const epoch: number = ++session.connectEpoch;
    await session.transport.disconnect();
    session.pendingLine = null;
    session.sandboxLineBuf = '';
    session.promptShown = false;
    session.echoBusy = false;
    session.lastConnectError = '';
    session.forceSandbox = forceSandbox;
    session.isConnected = false;
    session.statusLabel = '正在连接...';
    this.bumpSessionsTick();

    const prefs: PrefsHelper = PrefsHelper.getInstance();
    const sshLive: boolean = await prefs.getSshLiveMode();
    session.transport = await SshTransportFactory.createTransport(session.host, forceSandbox);

    if (forceSandbox) {
      this.appendSessionOutput(session, '[演练切换] 已以本地仿真沙箱接管当前会话（不影响原有 SSH 凭据）。\n');
    } else if (session.host.mode === 'ssh' && !sshLive) {
      this.appendSessionOutput(session, '[提示] 当前处于全局演练模式（SSH 主机已切换为本地沙箱），可在「我的」或「主机 -> 安全」恢复正常 SSH 连接。\n');
    }

    await session.transport.resize(cols, rows);
    await session.transport.connect(session.host, {
      onOutput: (text: string) => {
        if (session.connectEpoch !== epoch || !this.sessions.has(session.sessionKey)) {
          return;
        }
        this.appendSessionOutput(session, text);
      },
      onStatusChange: (connected: boolean, label: string) => {
        if (session.connectEpoch !== epoch || !this.sessions.has(session.sessionKey)) {
          return;
        }
        session.isConnected = connected;
        session.statusLabel = forceSandbox && connected ? '本地沙箱演练中' : label;
        if (connected) {
          session.lastConnectError = '';
        }
        this.bumpSessionsTick();
        if (this.uiListener !== null && this.activeUiSessionKey === session.sessionKey) {
          this.uiListener.onSessionStatus(session.sessionKey, session.isConnected, session.statusLabel, session.lastConnectError);
        }
      },
      onError: (msg: string) => {
        if (session.connectEpoch !== epoch || !this.sessions.has(session.sessionKey)) {
          return;
        }
        session.lastConnectError = msg;
        this.appendSessionOutput(session, `[ERROR] ${msg}\n`);
        this.bumpSessionsTick();
        if (this.uiListener !== null && this.activeUiSessionKey === session.sessionKey) {
          this.uiListener.onSessionError(session.sessionKey, msg);
        }
      }
    });

    if (session.connectEpoch === epoch && !skipInitialPrompt) {
      this.printLocalPromptIfReady(session);
    }
  }

  async closeSession(sessionKey: string): Promise<string> {
    const sess: ManagedTerminalSession | undefined = this.sessions.get(sessionKey);
    if (sess !== undefined) {
      sess.connectEpoch += 1;
      this.sessions.delete(sessionKey);
      const nextOrder: string[] = [];
      for (let i = 0; i < this.sessionOrder.length; i++) {
        if (this.sessionOrder[i] !== sessionKey) {
          nextOrder.push(this.sessionOrder[i]);
        }
      }
      this.sessionOrder = nextOrder;
      try {
        await sess.transport.disconnect();
      } catch (_err) {
        // Ignore teardown error
      }
      if (this.activeUiSessionKey === sessionKey) {
        this.activeUiSessionKey = this.sessionOrder.length > 0 ? this.sessionOrder[0] : '';
      }
      this.bumpSessionsTick();
    }
    return this.sessionOrder.length > 0 ? this.sessionOrder[0] : '';
  }

  closeAllSessions(): void {
    const keys: string[] = this.sessionOrder.slice();
    this.sessions.forEach((sess: ManagedTerminalSession) => {
      sess.connectEpoch += 1;
      sess.transport.disconnect().catch(() => {});
    });
    this.sessions.clear();
    this.sessionOrder = [];
    this.activeUiSessionKey = '';
    if (keys.length > 0) {
      this.bumpSessionsTick();
    }
  }
}
