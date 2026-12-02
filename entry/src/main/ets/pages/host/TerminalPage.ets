import { KeyboardAvoidMode, router } from '@kit.ArkUI';
import { webview } from '@kit.ArkWeb';
import { isWideScreen } from '../../common/BreakpointSystem';
import { AppColors, LOCAL_QUICK_COMMANDS, QUICK_COMMANDS, Routes, SftpRouteParams, TerminalRouteParams } from '../../common/Constants';
import { ThemePalette, getPalette } from '../../common/ThemeManager';
import {
  convertStickyCtrlInput,
  copyToClipboard,
  isDangerousCommand,
  readFromClipboard,
  showToast
} from '../../common/Utils';
import { CommandBugDao } from '../../database/CommandBugDao';
import { HostDao } from '../../database/HostDao';
import { PrefsHelper } from '../../database/PrefsHelper';
import { CommandBugItem } from '../../model/CommandBugModel';
import { HostItem, createDefaultHost, sortHostsForCommandPicker } from '../../model/HostModel';
import { AgentReply, AgentService } from '../../services/AgentService';
import {
  ManagedTerminalSession,
  TerminalSessionManager,
  TerminalSessionSummary,
  TerminalSessionUiListener
} from '../../services/TerminalSessionManager';
import { ConfirmActionDialog, DangerCommandDialog, TargetHostPickerDialog } from '../../components/dialogs/CommonDialogs';

class TerminalJsBridge {
  private inputHandler: (data: string) => void;
  private resizeHandler: (cols: number, rows: number) => void;
  private fontSizeHandler: (size: number) => void;

  constructor(
    inputHandler: (data: string) => void,
    resizeHandler: (cols: number, rows: number) => void,
    fontSizeHandler: (size: number) => void
  ) {
    this.inputHandler = inputHandler;
    this.resizeHandler = resizeHandler;
    this.fontSizeHandler = fontSizeHandler;
  }

  onTerminalInput(data: string): void {
    this.inputHandler(data);
  }

  onTerminalResize(cols: number, rows: number): void {
    this.resizeHandler(cols, rows);
  }

  onFontSizeChanged(size: number): void {
    this.fontSizeHandler(size);
  }
}

@Entry
@Component
struct TerminalPage {
  @StorageProp('currentBreakpoint') @Watch('onBreakpointChanged') currentBreakpoint: string = 'sm';
  @StorageProp('darkMode') isDark: boolean = false;
  @State host: HostItem = createDefaultHost();
  @State activeSessionKey: string = '';
  @State sessionTabs: TerminalSessionSummary[] = [];
  @State cmdInput: string = '';
  @State statusLabel: string = '正在连接...';
  @State isConnected: boolean = false;
  @State lastConnectError: string = '';
  @State fontSize: number = 11;
  @State ctrlArmed: boolean = false;
  @State showCopilot: boolean = false;
  @State showMacroDrawer: boolean = false;
  @State macroList: CommandBugItem[] = [];
  @State macroFilter: string = '';
  @State aiPrompt: string = '';
  @State aiThinking: boolean = false;
  @State aiAnswer: string = '';
  @State aiCommand: string = '';
  @State pendingDangerCmd: string = '';
  @State termCols: number = 80;
  @State termRows: number = 24;

  private activeSession: ManagedTerminalSession | null = null;
  private sessionManager: TerminalSessionManager = TerminalSessionManager.getInstance();
  private webController: webview.WebviewController = new webview.WebviewController();
  private webReady: boolean = false;
  private pendingWebChunks: string[] = [];
  private prevKeyboardMode: KeyboardAvoidMode = KeyboardAvoidMode.OFFSET;
  private dangerDialog: CustomDialogController | null = null;
  private hostPickerDialog: CustomDialogController | null = null;
  private closeSessionDialog: CustomDialogController | null = null;

  private uiListener: TerminalSessionUiListener = {
    onSessionOutput: (sessionKey: string, text: string) => {
      if (sessionKey !== this.activeSessionKey) {
        return;
      }
      this.writeTextToWeb(text);
    },
    onSessionStatus: (sessionKey: string, connected: boolean, label: string, lastError: string) => {
      if (sessionKey !== this.activeSessionKey) {
        return;
      }
      this.isConnected = connected;
      this.statusLabel = label;
      this.lastConnectError = lastError;
      if (connected && this.activeSession !== null) {
        this.activeSession.transport.resize(this.termCols, this.termRows);
      }
    },
    onSessionError: (sessionKey: string, msg: string) => {
      if (sessionKey !== this.activeSessionKey) {
        return;
      }
      this.lastConnectError = msg;
      showToast(msg);
    },
    onSessionsChanged: () => {
      this.sessionTabs = this.sessionManager.listSummaries();
    }
  };

  private jsBridge: TerminalJsBridge = new TerminalJsBridge(
    (data: string) => {
      this.handleTerminalInputFromWeb(data);
    },
    (cols: number, rows: number) => {
      this.termCols = cols;
      this.termRows = rows;
      if (this.activeSession !== null && this.activeSession.isConnected) {
        this.activeSession.transport.resize(cols, rows);
      }
    },
    (size: number) => {
      const clamped: number = Math.max(9, Math.min(18, Math.round(size)));
      if (clamped !== this.fontSize) {
        this.fontSize = clamped;
        PrefsHelper.getInstance().setTerminalFontSize(clamped).catch(() => {});
      }
    }
  );

  private palette(): ThemePalette {
    return getPalette(this.isDark);
  }

  onBreakpointChanged(): void {
    if (this.webReady) {
      this.runWebJs('window.opsTerminal && window.opsTerminal.fit()');
    } else if (this.activeSession !== null && this.activeSession.isConnected) {
      const cols: number = isWideScreen(this.currentBreakpoint) ? 96 : 48;
      this.activeSession.transport.resize(cols, 32);
    }
  }

  onPageShow(): void {
    this.sessionManager.attachUiListener(this.uiListener);
    this.sessionTabs = this.sessionManager.listSummaries();
    if (this.activeSessionKey !== '') {
      const sess: ManagedTerminalSession | null = this.sessionManager.getSession(this.activeSessionKey);
      if (sess !== null) {
        this.sessionManager.setActiveUiSession(sess.sessionKey);
        this.isConnected = sess.isConnected;
        this.statusLabel = sess.statusLabel;
        this.lastConnectError = sess.lastConnectError;
      }
    }
    if (this.webReady) {
      this.runWebJs('window.opsTerminal && window.opsTerminal.fit()');
    }
  }

  async aboutToAppear(): Promise<void> {
    try {
      this.prevKeyboardMode = this.getUIContext().getKeyboardAvoidMode();
      this.getUIContext().setKeyboardAvoidMode(KeyboardAvoidMode.RESIZE);
    } catch (_err) {
      // Ignore if UIContext is unavailable
    }
    this.fontSize = await PrefsHelper.getInstance().getTerminalFontSize();
    this.sessionManager.attachUiListener(this.uiListener);

    const rawParams: Object | undefined = router.getParams();
    let hostId: number = 0;
    let hostModeParam: string = '';
    let initialCmd: string = '';
    let autoExecute: boolean = false;
    let diagnosePath: string = '';
    let diagnoseContent: string = '';

    if (rawParams !== undefined) {
      const p: TerminalRouteParams = rawParams as TerminalRouteParams;
      if (p.hostId !== undefined) {
        hostId = p.hostId;
      }
      if (p.hostMode !== undefined) {
        hostModeParam = p.hostMode;
      }
      if (p.initialCommand !== undefined) {
        initialCmd = p.initialCommand;
      }
      if (p.autoExecute === true) {
        autoExecute = true;
      }
      if (p.diagnoseFilePath !== undefined) {
        diagnosePath = p.diagnoseFilePath;
      }
      if (p.diagnoseContent !== undefined) {
        diagnoseContent = p.diagnoseContent;
      }
    }

    const resolvedHost: HostItem = await this.resolveTargetHost(hostId, hostModeParam);
    const willAutoExec: boolean = initialCmd !== '' && autoExecute;
    await this.openOrAttachHostSession(resolvedHost, false, willAutoExec);

    if (initialCmd !== '') {
      if (autoExecute) {
        this.executeCommand(initialCmd, true);
      } else {
        this.cmdInput = initialCmd;
      }
    }
    if (diagnosePath !== '' && diagnoseContent !== '') {
      if (this.activeSession !== null) {
        this.sessionManager.appendSessionOutput(this.activeSession, `[SFTP 传入诊断上下文] ${diagnosePath}\n`);
      }
      await this.runAiCopilot(`请诊断以下文件 (${diagnosePath}) 的异常原因并给出修复命令`, diagnoseContent);
    }
  }

  aboutToDisappear(): void {
    try {
      this.getUIContext().setKeyboardAvoidMode(this.prevKeyboardMode);
    } catch (_err) {
      // Ignore if UIContext is unavailable
    }
    this.webReady = false;
    this.pendingWebChunks = [];
    this.sessionManager.detachUiListener(this.uiListener);
    try {
      this.webController.deleteJavaScriptRegister('opsBridge');
    } catch (_err) {
      // Ignore if controller wasn't attached
    }
    // Note: intentionally keep active sessions alive in TerminalSessionManager
  }

  private async resolveTargetHost(hostId: number, hostModeParam: string): Promise<HostItem> {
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
      const lastHostId: number = await PrefsHelper.getInstance().getLastTerminalHostId();
      if (lastHostId > 0) {
        const lastHost: HostItem | null = await HostDao.getById(lastHostId);
        if (lastHost !== null && lastHost.mode !== 'local') {
          found = lastHost;
        }
      }
    }
    if (found === null) {
      const list: HostItem[] = await HostDao.queryPage('全部', 0, 20);
      for (let i = 0; i < list.length; i++) {
        if (list[i].mode !== 'local') {
          found = list[i];
          break;
        }
      }
      if (found === null && list.length > 0) {
        found = list[0];
      }
    }
    if (found !== null) {
      return found;
    }
    return {
      id: 1,
      name: 'sandbox-web-01',
      mode: 'sandbox',
      host: '127.0.0.1',
      port: 22,
      username: 'ops',
      authType: 'password',
      password: '',
      privateKey: '',
      groupName: '仿真沙箱',
      remark: '',
      isPinned: true,
      updatedAt: Date.now()
    };
  }

  private async openOrAttachHostSession(
    targetHost: HostItem,
    forceReconnect: boolean = false,
    skipInitialPrompt: boolean = false
  ): Promise<void> {
    if (targetHost.id > 0 && targetHost.mode !== 'local') {
      PrefsHelper.getInstance().setLastTerminalHostId(targetHost.id).catch(() => {});
    }
    const existingKey: string = TerminalSessionManager.buildSessionKey(targetHost);
    const alreadyExists: boolean = this.sessionManager.getSession(existingKey) !== null;
    const sess: ManagedTerminalSession = this.sessionManager.getOrCreateSession(targetHost);
    await this.sessionManager.ensureHistoryLoaded(sess);

    this.bindSessionToView(sess);

    const needsConnect: boolean = forceReconnect || !alreadyExists || (!sess.isConnected && sess.rawReplayBuffer === '');
    if (needsConnect) {
      await this.sessionManager.connectSession(sess, this.termCols, this.termRows, false, skipInitialPrompt);
      this.syncSessionFlags(sess);
      if (this.webReady) {
        const convertEol: boolean = sess.transport.shouldEchoCommand();
        this.runWebJs(`window.opsTerminal && window.opsTerminal.setConvertEol(${convertEol ? 'true' : 'false'})`);
      }
    } else if (sess.isConnected) {
      sess.transport.resize(this.termCols, this.termRows);
    }
    this.sessionTabs = this.sessionManager.listSummaries();
  }

  private bindSessionToView(sess: ManagedTerminalSession): void {
    this.activeSession = sess;
    this.activeSessionKey = sess.sessionKey;
    this.host = sess.host;
    this.ctrlArmed = false;
    this.syncSessionFlags(sess);
    this.sessionManager.setActiveUiSession(sess.sessionKey);
    this.replaySessionToWeb(sess);
    this.sessionTabs = this.sessionManager.listSummaries();
  }

  private syncSessionFlags(sess: ManagedTerminalSession): void {
    this.isConnected = sess.isConnected;
    this.statusLabel = sess.statusLabel;
    this.lastConnectError = sess.lastConnectError;
  }

  private replaySessionToWeb(sess: ManagedTerminalSession): void {
    const convertEol: boolean = sess.transport.shouldEchoCommand();
    this.pendingWebChunks = [];
    if (this.webReady) {
      this.runWebJs(
        `window.opsTerminal && window.opsTerminal.reset();` +
        `window.opsTerminal && window.opsTerminal.setFontSize(${this.fontSize});` +
        `window.opsTerminal && window.opsTerminal.setConvertEol(${convertEol ? 'true' : 'false'});` +
        `window.opsTerminal && window.opsTerminal.fit();`
      );
      if (sess.rawReplayBuffer !== '') {
        this.runWebJs(`window.opsTerminal && window.opsTerminal.write(${JSON.stringify(sess.rawReplayBuffer)})`);
      }
    } else if (sess.rawReplayBuffer !== '') {
      this.pendingWebChunks.push(sess.rawReplayBuffer);
    }
  }

  private writeTextToWeb(text: string): void {
    if (text === '') {
      return;
    }
    if (this.webReady) {
      this.runWebJs(`window.opsTerminal && window.opsTerminal.write(${JSON.stringify(text)})`);
    } else {
      this.pendingWebChunks.push(text);
    }
  }

  private runWebJs(script: string): void {
    if (!this.webReady) {
      return;
    }
    try {
      this.webController.runJavaScript(script).catch(() => {});
    } catch (_err) {
      // Ignore WebView JS evaluation errors during teardown
    }
  }

  private flushWebTerminalInit(): void {
    const sess: ManagedTerminalSession | null = this.activeSession;
    const convertEol: boolean = sess !== null ? sess.transport.shouldEchoCommand() : true;
    this.runWebJs(
      `window.opsTerminal && window.opsTerminal.setFontSize(${this.fontSize});` +
      `window.opsTerminal && window.opsTerminal.setConvertEol(${convertEol ? 'true' : 'false'});` +
      `window.opsTerminal && window.opsTerminal.fit();`
    );
    if (this.pendingWebChunks.length > 0) {
      const merged: string = this.pendingWebChunks.join('');
      this.pendingWebChunks = [];
      this.runWebJs(`window.opsTerminal && window.opsTerminal.write(${JSON.stringify(merged)})`);
    } else if (sess !== null && sess.rawReplayBuffer !== '') {
      this.runWebJs(`window.opsTerminal && window.opsTerminal.write(${JSON.stringify(sess.rawReplayBuffer)})`);
    }
  }

  private adjustFontSize(delta: number): void {
    const nextSize: number = Math.max(9, Math.min(18, this.fontSize + delta));
    if (nextSize === this.fontSize) {
      showToast(delta < 0 ? '已是最小字号 (9)' : '已是最大字号 (18)');
      return;
    }
    this.fontSize = nextSize;
    PrefsHelper.getInstance().setTerminalFontSize(nextSize).catch(() => {});
    this.runWebJs(`window.opsTerminal && window.opsTerminal.setFontSize(${nextSize}, true);`);
  }

  private getTerminalDisplayWidth(text: string): number {
    let width: number = 0;
    for (let i = 0; i < text.length; i++) {
      width += text.charCodeAt(i) > 127 ? 2 : 1;
    }
    return width;
  }

  private replaceSandboxLineBuf(sess: ManagedTerminalSession, nextText: string): void {
    const prevWidth: number = this.getTerminalDisplayWidth(sess.sandboxLineBuf);
    let seq: string = '';
    for (let i = 0; i < prevWidth; i++) {
      seq += '\b \b';
    }
    seq += nextText;
    sess.sandboxLineBuf = nextText;
    if (seq !== '') {
      this.sessionManager.appendSessionOutput(sess, seq);
    }
  }

  private handleSandboxTabComplete(sess: ManagedTerminalSession): void {
    const targetPrefix: string = sess.sandboxLineBuf;
    sess.transport.autocomplete(targetPrefix).then((completed: string) => {
      if (completed !== '' && completed !== targetPrefix && sess.sandboxLineBuf === targetPrefix) {
        this.replaceSandboxLineBuf(sess, completed);
      }
    }).catch(() => {});
  }

  private handleTerminalInputFromWeb(data: string): void {
    const sess: ManagedTerminalSession | null = this.activeSession;
    if (sess === null) {
      return;
    }
    if (this.ctrlArmed) {
      const converted: string | null = convertStickyCtrlInput(data);
      this.ctrlArmed = false;
      if (converted !== null) {
        this.sendBytesToTerminal(converted);
        return;
      }
    }

    if (!sess.transport.shouldEchoCommand()) {
      sess.transport.sendRaw(data);
      return;
    }
    if (data === '\x1b[A' || data === '\x1b[B') {
      const direction: number = data === '\x1b[A' ? -1 : 1;
      if (sess.cmdHistory.length > 0) {
        this.stepHistory(direction);
        this.replaceSandboxLineBuf(sess, this.cmdInput);
      }
      return;
    }
    for (let i = 0; i < data.length; i++) {
      const ch: string = data.charAt(i);
      if (ch === '\x1b') {
        break;
      } else if (ch === '\t') {
        this.handleSandboxTabComplete(sess);
      } else if (ch === '\r' || ch === '\n') {
        const line: string = sess.sandboxLineBuf.trim();
        sess.sandboxLineBuf = '';
        sess.promptShown = false;
        this.sessionManager.appendSessionOutput(sess, '\r\n');
        if (line !== '') {
          this.executeCommand(line, false);
        } else {
          this.sessionManager.printLocalPromptIfReady(sess);
        }
      } else if (ch === '\x7f' || ch === '\b') {
        if (sess.sandboxLineBuf.length > 0) {
          const removed: string = sess.sandboxLineBuf.charAt(sess.sandboxLineBuf.length - 1);
          const eraseCols: number = removed.charCodeAt(0) > 127 ? 2 : 1;
          sess.sandboxLineBuf = sess.sandboxLineBuf.substring(0, sess.sandboxLineBuf.length - 1);
          this.sessionManager.appendSessionOutput(sess, eraseCols === 2 ? '\b\b  \b\b' : '\b \b');
        }
      } else if (ch === '\x03') {
        sess.sandboxLineBuf = '';
        sess.promptShown = false;
        if (sess.echoBusy) {
          sess.transport.sendRaw('\x03');
        } else {
          sess.transport.sendRaw('\x03').then(() => {
            this.sessionManager.printLocalPromptIfReady(sess);
          }).catch(() => {});
        }
      } else if (ch >= ' ') {
        sess.sandboxLineBuf += ch;
        this.sessionManager.appendSessionOutput(sess, ch);
      }
    }
  }

  private clearTerminalScreen(): void {
    if (this.activeSession !== null) {
      this.activeSession.clearScreenBuffer();
    }
    this.pendingWebChunks = [];
    if (this.webReady) {
      this.runWebJs('window.opsTerminal && window.opsTerminal.reset()');
    }
  }

  private sendBytesToTerminal(bytes: string): void {
    const sess: ManagedTerminalSession | null = this.activeSession;
    if (sess === null) {
      return;
    }
    if (!sess.transport.shouldEchoCommand()) {
      sess.transport.sendRaw(bytes);
    } else if (bytes === '\x03') {
      sess.sandboxLineBuf = '';
      sess.promptShown = false;
      if (sess.echoBusy) {
        sess.transport.sendRaw('\x03');
      } else {
        sess.transport.sendRaw('\x03').then(() => {
          this.sessionManager.printLocalPromptIfReady(sess);
        }).catch(() => {});
      }
    } else if (bytes === '\x0c') {
      this.clearTerminalScreen();
      if (!sess.echoBusy) {
        this.sessionManager.printLocalPromptIfReady(sess);
      }
    } else {
      showToast('按键透传仅在 SSH 终端模式生效');
    }
  }

  private async pasteClipboardToTerminal(): Promise<void> {
    const sess: ManagedTerminalSession | null = this.activeSession;
    if (sess === null) {
      return;
    }
    const rawClip: string = await readFromClipboard();
    if (rawClip === '') {
      showToast('剪贴板为空');
      return;
    }
    const dangerReason: string = isDangerousCommand(rawClip);
    if (dangerReason !== '') {
      this.dangerDialog = new CustomDialogController({
        builder: DangerCommandDialog({
          commandText: rawClip.trim(),
          reason: `剪贴板粘贴内容命中高危拦截：${dangerReason}`,
          onConfirmExecute: () => {
            this.applyPastedText(sess, rawClip);
          }
        }),
        autoCancel: true
      });
      this.dangerDialog.open();
      return;
    }
    this.applyPastedText(sess, rawClip);
  }

  private applyPastedText(sess: ManagedTerminalSession, text: string): void {
    if (!sess.transport.shouldEchoCommand()) {
      if (!sess.isConnected) {
        showToast('SSH 未连接，无法粘贴');
        return;
      }
      sess.transport.sendRaw(text);
      showToast(`已粘贴 ${text.length} 字符到终端`);
      return;
    }
    const cleanLine: string = text.replace(/\r?\n/g, ' ').trim();
    this.cmdInput = `${this.cmdInput}${cleanLine}`;
    showToast('已粘贴至下方命令输入框');
  }

  private insertOrSendOperator(opText: string): void {
    const sess: ManagedTerminalSession | null = this.activeSession;
    if (sess !== null && !sess.transport.shouldEchoCommand() && this.cmdInput === '' && sess.isConnected) {
      sess.transport.sendRaw(opText);
      return;
    }
    this.cmdInput = `${this.cmdInput}${opText}`;
  }

  private async reconnectCurrentHost(forceSandbox: boolean = false): Promise<void> {
    const sess: ManagedTerminalSession | null = this.activeSession;
    if (sess === null) {
      return;
    }
    await this.sessionManager.connectSession(sess, this.termCols, this.termRows, forceSandbox, false);
    this.syncSessionFlags(sess);
    if (this.webReady) {
      const convertEol: boolean = sess.transport.shouldEchoCommand();
      this.runWebJs(`window.opsTerminal && window.opsTerminal.setConvertEol(${convertEol ? 'true' : 'false'})`);
    }
  }

  private requestCloseSession(summary: TerminalSessionSummary): void {
    if (summary.isConnected && summary.hostMode === 'ssh') {
      this.closeSessionDialog = new CustomDialogController({
        builder: ConfirmActionDialog({
          title: '确认断开 SSH 会话',
          message: `确定要断开并关闭「${summary.hostName}」的活动 SSH 终端吗？正在运行的前台进程可能随之终止。`,
          confirmLabel: '断开会话',
          isDanger: true,
          onConfirm: () => {
            this.performCloseSession(summary.sessionKey);
          }
        }),
        autoCancel: true
      });
      this.closeSessionDialog.open();
      return;
    }
    this.performCloseSession(summary.sessionKey);
  }

  private async performCloseSession(sessionKey: string): Promise<void> {
    const nextKey: string = await this.sessionManager.closeSession(sessionKey);
    this.sessionTabs = this.sessionManager.listSummaries();
    if (nextKey === '') {
      showToast('已断开终端会话');
      router.back();
      return;
    }
    if (this.activeSessionKey === sessionKey) {
      const nextSess: ManagedTerminalSession | null = this.sessionManager.getSession(nextKey);
      if (nextSess !== null) {
        this.bindSessionToView(nextSess);
      }
    }
  }

  private async openNewSessionHostPicker(): Promise<void> {
    try {
      const allHosts: HostItem[] = await HostDao.queryPage('全部', 0, 50);
      const lastHostId: number = await PrefsHelper.getInstance().getLastTerminalHostId();
      const sorted: HostItem[] = sortHostsForCommandPicker(allHosts, lastHostId);
      if (sorted.length === 0) {
        showToast('暂无可连接的主机');
        return;
      }
      this.hostPickerDialog = new CustomDialogController({
        builder: TargetHostPickerDialog({
          hosts: sorted,
          commandPreview: '',
          lastHostId: lastHostId,
          onSelectHost: (target: HostItem) => {
            this.openOrAttachHostSession(target, false, false);
          }
        }),
        autoCancel: true
      });
      this.hostPickerDialog.open();
    } catch (_err) {
      showToast('加载主机列表失败');
    }
  }

  private async toggleMacroDrawer(): Promise<void> {
    const nextOpen: boolean = !this.showMacroDrawer;
    this.showMacroDrawer = nextOpen;
    if (nextOpen) {
      if (!isWideScreen(this.currentBreakpoint)) {
        this.showCopilot = false;
      }
      try {
        this.macroList = await CommandBugDao.queryPage('macro', '全部', 0, 60);
      } catch (_err) {
        this.macroList = [];
      }
    }
  }

  private filteredMacros(): CommandBugItem[] {
    const kw: string = this.macroFilter.trim().toLowerCase();
    if (kw === '') {
      return this.macroList;
    }
    const out: CommandBugItem[] = [];
    for (let i = 0; i < this.macroList.length; i++) {
      const m: CommandBugItem = this.macroList[i];
      if (m.title.toLowerCase().includes(kw) ||
        m.commandText.toLowerCase().includes(kw) ||
        m.category.toLowerCase().includes(kw)) {
        out.push(m);
      }
    }
    return out;
  }

  private executeCommand(rawCmd: string, echoPrompt: boolean = true): void {
    const sess: ManagedTerminalSession | null = this.activeSession;
    if (sess === null) {
      return;
    }
    const cmd: string = rawCmd.trim();
    if (cmd === '') {
      return;
    }
    if (cmd === 'clear' && sess.transport.shouldEchoCommand()) {
      this.clearTerminalScreen();
      this.cmdInput = '';
      sess.sandboxLineBuf = '';
      if (!sess.echoBusy) {
        this.sessionManager.printLocalPromptIfReady(sess);
      }
      return;
    }
    if (sess.cmdHistory.length === 0 || sess.cmdHistory[sess.cmdHistory.length - 1] !== cmd) {
      sess.cmdHistory.push(cmd);
      if (sess.cmdHistory.length > 40) {
        sess.cmdHistory = sess.cmdHistory.slice(-40);
      }
      PrefsHelper.getInstance().setTerminalHistory(sess.getHistoryStorageKey(), sess.cmdHistory).catch(() => {});
    }
    sess.historyCursor = -1;

    const dangerReason: string = isDangerousCommand(cmd);
    if (dangerReason !== '') {
      this.pendingDangerCmd = cmd;
      this.dangerDialog = new CustomDialogController({
        builder: DangerCommandDialog({
          commandText: cmd,
          reason: dangerReason,
          onConfirmExecute: () => {
            this.forceRunCommand(this.pendingDangerCmd, echoPrompt);
          }
        }),
        autoCancel: true
      });
      this.dangerDialog.open();
      return;
    }
    this.forceRunCommand(cmd, echoPrompt);
  }

  private async forceRunCommand(cmd: string, echoPrompt: boolean = true): Promise<void> {
    const sess: ManagedTerminalSession | null = this.activeSession;
    if (sess === null) {
      return;
    }
    if (sess.transport.shouldEchoCommand()) {
      if (echoPrompt) {
        if (sess.promptShown && sess.sandboxLineBuf === '') {
          this.sessionManager.appendSessionOutput(sess, `${cmd}\n`);
        } else {
          const sep: string = sess.sandboxLineBuf !== '' ? '\r\n' : '';
          this.sessionManager.appendSessionOutput(sess, `${sep}${sess.formatEchoPrompt()}${cmd}\n`);
        }
        sess.sandboxLineBuf = '';
      }
      sess.promptShown = false;
    }
    this.cmdInput = '';
    sess.echoBusy = true;
    try {
      await sess.transport.sendCommand(cmd);
    } finally {
      sess.echoBusy = false;
    }
    this.sessionManager.printLocalPromptIfReady(sess);
  }

  private stepHistory(direction: number): void {
    const sess: ManagedTerminalSession | null = this.activeSession;
    if (sess === null || sess.cmdHistory.length === 0) {
      showToast('暂无历史命令');
      return;
    }
    if (direction < 0) {
      if (sess.historyCursor === -1) {
        sess.historyCursor = sess.cmdHistory.length - 1;
      } else if (sess.historyCursor > 0) {
        sess.historyCursor -= 1;
      }
      this.cmdInput = sess.cmdHistory[sess.historyCursor];
    } else {
      if (sess.historyCursor === -1) {
        return;
      }
      if (sess.historyCursor < sess.cmdHistory.length - 1) {
        sess.historyCursor += 1;
        this.cmdInput = sess.cmdHistory[sess.historyCursor];
      } else {
        sess.historyCursor = -1;
        this.cmdInput = '';
      }
    }
  }

  private getRecentPlainOutput(limit: number): string {
    return this.activeSession !== null ? this.activeSession.getRecentPlainOutput(limit) : '';
  }

  private async runAiCopilot(customPrompt: string, extraContext: string = ''): Promise<void> {
    if (this.aiThinking) {
      return;
    }
    this.aiThinking = true;
    this.showCopilot = true;
    if (!isWideScreen(this.currentBreakpoint)) {
      this.showMacroDrawer = false;
    }
    const rawCtx: string = extraContext !== '' ? extraContext : this.getRecentPlainOutput(25);
    const maxCtxChars: number = 8000;
    const ctxText: string = rawCtx.length > maxCtxChars
      ? `[日志过长，已自动截取末尾 ${maxCtxChars} 字符]\n${rawCtx.slice(-maxCtxChars)}`
      : rawCtx;
    const reply: AgentReply = await AgentService.askAgent(customPrompt, ctxText, [], {
      onContentDelta: (_delta: string, full: string) => {
        this.aiAnswer = full;
      }
    });
    this.aiThinking = false;
    if (!reply.ok) {
      this.aiAnswer = `诊断失败：${reply.errorMessage}`;
      this.aiCommand = '';
      return;
    }
    this.aiAnswer = reply.content;
    this.aiCommand = reply.suggestedCommand;
  }

  build() {
    Column() {
      // Dark Terminal Header
      Row({ space: 6 }) {
        Button('返回')
          .height(32)
          .fontSize(12)
          .padding({ left: 10, right: 10 })
          .backgroundColor(AppColors.BG_TERMINAL_BAR)
          .fontColor(AppColors.TEXT_TERMINAL)
          .onClick(() => {
            router.back();
          })

        Column({ space: 1 }) {
          Text(this.host.name)
            .fontSize(14)
            .fontWeight(FontWeight.Bold)
            .fontColor(Color.White)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          Text(`${this.isConnected ? '● ' : '○ '}${this.statusLabel}`)
            .fontSize(11)
            .fontColor(this.isConnected ? AppColors.TEXT_TERMINAL_GREEN : AppColors.WARNING)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)

        if (!this.isConnected) {
          Button('重连')
            .height(32)
            .fontSize(12)
            .padding({ left: 10, right: 10 })
            .backgroundColor(AppColors.WARNING)
            .fontColor(Color.White)
            .onClick(() => {
              this.reconnectCurrentHost(false);
            })
        }

        Button(this.host.mode === 'local' ? '本地目录' : 'SFTP')
          .height(32)
          .fontSize(12)
          .padding({ left: 10, right: 10 })
          .backgroundColor(AppColors.BG_TERMINAL_BAR)
          .fontColor(AppColors.TEXT_TERMINAL_CYAN)
          .onClick(() => {
            const routeParams: SftpRouteParams = { hostId: this.host.id, hostMode: this.host.mode };
            router.pushUrl({
              url: Routes.SFTP,
              params: routeParams
            });
          })

        Button('AI诊断')
          .height(32)
          .fontSize(12)
          .padding({ left: 10, right: 10 })
          .backgroundColor(this.palette().primary)
          .fontColor(Color.White)
          .onClick(() => {
            this.runAiCopilot('请根据当前终端最近输出诊断报错原因并给出修复命令');
          })
      }
      .width('100%')
      .padding({ left: 10, right: 10, top: 10, bottom: 8 })
      .backgroundColor(AppColors.BG_TERMINAL_BAR)

      // Multi-Session Keep-Alive Tab Bar
      Row({ space: 6 }) {
        Scroll() {
          Row({ space: 6 }) {
            ForEach(this.sessionTabs, (tab: TerminalSessionSummary) => {
              Row({ space: 5 }) {
                Text(tab.isConnected ? '●' : '○')
                  .fontSize(9)
                  .fontColor(tab.isConnected ? AppColors.TEXT_TERMINAL_GREEN : AppColors.WARNING)

                Text(tab.hostName)
                  .fontSize(11)
                  .fontWeight(tab.sessionKey === this.activeSessionKey ? FontWeight.Bold : FontWeight.Normal)
                  .fontColor(tab.sessionKey === this.activeSessionKey ? Color.White : AppColors.TEXT_MUTED)
                  .maxLines(1)
                  .constraintSize({ maxWidth: 120 })
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .onClick(() => {
                    if (tab.sessionKey !== this.activeSessionKey) {
                      const target: ManagedTerminalSession | null = this.sessionManager.getSession(tab.sessionKey);
                      if (target !== null) {
                        this.bindSessionToView(target);
                      }
                    }
                  })

                if (tab.unreadCount > 0 && tab.sessionKey !== this.activeSessionKey) {
                  Text('·')
                    .fontSize(14)
                    .fontWeight(FontWeight.Bold)
                    .fontColor(AppColors.TEXT_TERMINAL_CYAN)
                }

                Text('×')
                  .fontSize(13)
                  .fontColor(tab.sessionKey === this.activeSessionKey ? '#FCA5A5' : AppColors.TEXT_MUTED)
                  .padding({ left: 3, right: 2 })
                  .onClick(() => {
                    this.requestCloseSession(tab);
                  })
              }
              .padding({ left: 9, right: 7, top: 4, bottom: 4 })
              .borderRadius(8)
              .backgroundColor(tab.sessionKey === this.activeSessionKey ? '#1E3A5F' : '#162033')
              .border({
                width: tab.sessionKey === this.activeSessionKey ? 1 : 0.5,
                color: tab.sessionKey === this.activeSessionKey ? AppColors.TEXT_TERMINAL_CYAN : '#334155'
              })
            }, (tab: TerminalSessionSummary) => `${tab.sessionKey}_${tab.isConnected ? 1 : 0}_${tab.unreadCount}_${this.activeSessionKey === tab.sessionKey ? 1 : 0}`)

            Text('+ 新会话')
              .fontSize(11)
              .fontColor(AppColors.TEXT_TERMINAL_CYAN)
              .padding({ left: 9, right: 9, top: 4, bottom: 4 })
              .borderRadius(8)
              .backgroundColor('#162033')
              .border({ width: 0.5, color: '#334155' })
              .onClick(() => {
                this.openNewSessionHostPicker();
              })
          }
          .padding({ left: 10, right: 10, top: 4, bottom: 5 })
        }
        .scrollable(ScrollDirection.Horizontal)
        .scrollBar(BarState.Off)
        .align(Alignment.Start)
        .layoutWeight(1)
      }
      .width('100%')
      .backgroundColor('#0B1220')

      if (!this.isConnected && this.lastConnectError !== '') {
        Row({ space: 6 }) {
          Text(this.lastConnectError)
            .layoutWeight(1)
            .fontSize(11)
            .fontColor(AppColors.DANGER)
            .maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          Button('重连')
            .height(28)
            .fontSize(11)
            .backgroundColor(AppColors.DANGER)
            .fontColor(Color.White)
            .onClick(() => {
              this.reconnectCurrentHost(false);
            })
          if (this.host.mode === 'ssh') {
            Button('切沙箱演练')
              .height(28)
              .fontSize(11)
              .backgroundColor(this.palette().primaryLight)
              .fontColor(this.palette().primary)
              .onClick(() => {
                this.reconnectCurrentHost(true);
              })
          }
        }
        .width('100%')
        .padding({ left: 10, right: 10, top: 6, bottom: 6 })
        .backgroundColor(this.palette().dangerBg)
      }

      if (isWideScreen(this.currentBreakpoint)) {
        // Tablet Split View: Terminal Left + Macro Drawer / AI Copilot Right
        Row() {
          Column() {
            this.TerminalCorePane()
          }
          .layoutWeight(3)
          .height('100%')

          if (this.showMacroDrawer) {
            Column() {
              this.MacroDrawerPane()
            }
            .layoutWeight(2)
            .height('100%')
            .border({ width: { left: 1 }, color: this.palette().border })
            .backgroundColor(this.palette().bgCard)
          } else if (this.showCopilot) {
            Column() {
              this.CopilotPane()
            }
            .layoutWeight(2)
            .height('100%')
            .border({ width: { left: 1 }, color: this.palette().border })
            .backgroundColor(this.palette().bgCard)
          }
        }
        .layoutWeight(1)
        .width('100%')
      } else {
        // Phone Vertical View
        Column() {
          this.TerminalCorePane()
          if (this.showMacroDrawer) {
            this.MacroDrawerPane()
          } else if (this.showCopilot) {
            this.CopilotPane()
          }
        }
        .layoutWeight(1)
        .width('100%')
      }
    }
    .width('100%')
    .height('100%')
  }

  @Builder
  TerminalCorePane() {
    Column() {
      Web({ src: $rawfile('terminal/index.html'), controller: this.webController })
        .layoutWeight(1)
        .width('100%')
        .backgroundColor(AppColors.BG_TERMINAL)
        .javaScriptAccess(true)
        .domStorageAccess(true)
        .fileAccess(true)
        .zoomAccess(false)
        .textZoomRatio(100)
        .javaScriptProxy({
          object: this.jsBridge,
          name: 'opsBridge',
          methodList: ['onTerminalInput', 'onTerminalResize', 'onFontSizeChanged'],
          controller: this.webController
        })
        .onPageEnd(() => {
          this.webReady = true;
          this.flushWebTerminalInit();
        })

      Scroll() {
        Row({ space: 6 }) {
          ForEach(this.host.mode === 'local' ? LOCAL_QUICK_COMMANDS : QUICK_COMMANDS, (qCmd: string) => {
            Text(qCmd)
              .fontSize(11)
              .fontFamily('monospace')
              .padding({ left: 10, right: 10, top: 5, bottom: 5 })
              .borderRadius(8)
              .backgroundColor(AppColors.BG_TERMINAL_BAR)
              .fontColor(AppColors.TEXT_TERMINAL_CYAN)
              .onClick(() => {
                this.executeCommand(qCmd);
              })
              .gesture(
                LongPressGesture()
                  .onAction(() => {
                    this.cmdInput = qCmd;
                    showToast('已填入输入框，可修改参数后发送');
                  })
              )
          }, (qCmd: string) => qCmd)
        }
        .padding({ left: 10, right: 10, top: 6, bottom: 4 })
      }
      .scrollable(ScrollDirection.Horizontal)
      .scrollBar(BarState.Off)
      .align(Alignment.Start)
      .width('100%')
      .backgroundColor('#162033')

      Scroll() {
        Row({ space: 6 }) {
          if (this.host.mode === 'ssh') {
            TerminalKeyChip({
              label: this.ctrlArmed ? 'Ctrl●' : 'Ctrl',
              active: this.ctrlArmed,
              onTap: () => {
                this.ctrlArmed = !this.ctrlArmed;
                if (this.ctrlArmed) {
                  this.runWebJs('window.opsTerminal && window.opsTerminal.focus()');
                  showToast('Ctrl 组合键已就绪，请按字母键（如 a/e/r/z）');
                }
              }
            })
            TerminalKeyChip({ label: 'Esc', onTap: () => { this.sendBytesToTerminal('\x1b'); } })
          }
          TerminalKeyChip({
            label: 'Tab',
            onTap: async () => {
              const sess: ManagedTerminalSession | null = this.activeSession;
              if (sess === null) {
                return;
              }
              if (!sess.transport.shouldEchoCommand()) {
                this.sendBytesToTerminal('\t');
              } else {
                const completed: string = await sess.transport.autocomplete(this.cmdInput);
                if (completed !== '' && completed !== this.cmdInput) {
                  this.cmdInput = completed;
                }
              }
            }
          })
          TerminalKeyChip({ label: '^C', onTap: () => { this.sendBytesToTerminal('\x03'); } })
          if (this.host.mode === 'ssh') {
            TerminalKeyChip({ label: '^D', onTap: () => { this.sendBytesToTerminal('\x04'); } })
          }
          TerminalKeyChip({
            label: '^L',
            onTap: () => {
              this.sendBytesToTerminal('\x0c');
            }
          })
          TerminalKeyChip({
            label: '↑',
            onTap: () => {
              const sess: ManagedTerminalSession | null = this.activeSession;
              if (sess !== null && !sess.transport.shouldEchoCommand()) {
                this.sendBytesToTerminal('\x1b[A');
              } else {
                this.stepHistory(-1);
              }
            }
          })
          TerminalKeyChip({
            label: '↓',
            onTap: () => {
              const sess: ManagedTerminalSession | null = this.activeSession;
              if (sess !== null && !sess.transport.shouldEchoCommand()) {
                this.sendBytesToTerminal('\x1b[B');
              } else {
                this.stepHistory(1);
              }
            }
          })
          if (this.host.mode === 'ssh') {
            TerminalKeyChip({ label: '←', onTap: () => { this.sendBytesToTerminal('\x1b[D'); } })
            TerminalKeyChip({ label: '→', onTap: () => { this.sendBytesToTerminal('\x1b[C'); } })
          }
          TerminalKeyChip({
            label: '粘贴',
            onTap: () => {
              this.pasteClipboardToTerminal();
            }
          })
          TerminalKeyChip({
            label: '|',
            onTap: () => {
              this.insertOrSendOperator(' | ');
            }
          })
          TerminalKeyChip({
            label: '&&',
            onTap: () => {
              this.insertOrSendOperator(' && ');
            }
          })
          if (this.host.mode === 'local') {
            TerminalKeyChip({ label: 'netcheck', onTap: () => { this.executeCommand('netcheck'); } })
          } else {
            TerminalKeyChip({
              label: 'sudo ',
              onTap: () => {
                this.insertOrSendOperator('sudo ');
              }
            })
          }
          TerminalKeyChip({
            label: '复制输出',
            onTap: () => {
              copyToClipboard(this.getRecentPlainOutput(20), '已复制最近 20 行终端输出');
            }
          })
          TerminalKeyChip({
            label: 'A-',
            onTap: () => {
              this.adjustFontSize(-1);
            }
          })
          TerminalKeyChip({
            label: 'A+',
            onTap: () => {
              this.adjustFontSize(1);
            }
          })
          TerminalKeyChip({
            label: '清屏',
            onTap: () => {
              this.clearTerminalScreen();
              if (this.activeSession !== null && this.activeSession.transport.shouldEchoCommand() && !this.activeSession.echoBusy) {
                this.sessionManager.printLocalPromptIfReady(this.activeSession);
              }
            }
          })
        }
        .padding({ left: 10, right: 10, top: 4, bottom: 6 })
      }
      .scrollable(ScrollDirection.Horizontal)
      .scrollBar(BarState.Off)
      .align(Alignment.Start)
      .width('100%')
      .backgroundColor('#162033')

      Row({ space: 6 }) {
        Button(this.showCopilot ? 'AI▲' : 'AI▼')
          .height(38)
          .fontSize(12)
          .padding({ left: 9, right: 9 })
          .backgroundColor(this.showCopilot ? this.palette().primary : this.palette().primaryLight)
          .fontColor(this.showCopilot ? Color.White : this.palette().primary)
          .onClick(() => {
            this.showCopilot = !this.showCopilot;
            if (this.showCopilot && !isWideScreen(this.currentBreakpoint)) {
              this.showMacroDrawer = false;
            }
          })

        Button('宏')
          .height(38)
          .fontSize(12)
          .padding({ left: 9, right: 9 })
          .backgroundColor(this.showMacroDrawer ? this.palette().primary : AppColors.BG_TERMINAL_BAR)
          .fontColor(this.showMacroDrawer ? Color.White : AppColors.TEXT_TERMINAL_CYAN)
          .onClick(() => {
            this.toggleMacroDrawer();
          })

        TextInput({ placeholder: '输入命令（支持直接敲击或安全校验发送）', text: this.cmdInput })
          .layoutWeight(1)
          .height(38)
          .fontSize(13)
          .fontFamily('monospace')
          .backgroundColor(AppColors.BG_TERMINAL)
          .fontColor(Color.White)
          .placeholderColor(AppColors.TEXT_MUTED)
          .onChange((val: string) => {
            this.cmdInput = val;
          })
          .onSubmit(() => {
            this.executeCommand(this.cmdInput);
          })

        Button('发送')
          .height(38)
          .fontSize(12)
          .padding({ left: 12, right: 12 })
          .backgroundColor(this.palette().primary)
          .fontColor(Color.White)
          .enabled(this.cmdInput.trim() !== '')
          .onClick(() => {
            this.executeCommand(this.cmdInput);
          })
      }
      .width('100%')
      .padding({ left: 10, right: 10, top: 8, bottom: 10 })
      .backgroundColor('#0B1220')
    }
    .width('100%')
    .layoutWeight(1)
  }

  @Builder
  MacroListContent() {
    Column({ space: 8 }) {
      if (this.filteredMacros().length === 0) {
        Text('暂无匹配的指令宏，可在「指令」页添加常用命令。')
          .fontSize(12)
          .fontColor(this.palette().textMuted)
          .padding({ top: 10, bottom: 10 })
      } else {
        ForEach(this.filteredMacros(), (m: CommandBugItem) => {
          Column({ space: 4 }) {
            Row({ space: 6 }) {
              Text(m.category)
                .fontSize(10)
                .padding({ left: 6, right: 6, top: 2, bottom: 2 })
                .borderRadius(4)
                .backgroundColor(this.palette().primaryLight)
                .fontColor(this.palette().primary)
              Text(m.title)
                .fontSize(12)
                .fontWeight(FontWeight.Medium)
                .fontColor(this.palette().textPrimary)
                .layoutWeight(1)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
              if (m.isFavorite) {
                Text('★')
                  .fontSize(11)
                  .fontColor(AppColors.WARNING)
              }
            }
            .width('100%')

            Row({ space: 6 }) {
              Text(m.commandText)
                .layoutWeight(1)
                .fontSize(11)
                .fontFamily('monospace')
                .fontColor(AppColors.TEXT_TERMINAL_CYAN)
                .padding(6)
                .backgroundColor(AppColors.BG_TERMINAL)
                .borderRadius(6)
                .maxLines(2)
                .textOverflow({ overflow: TextOverflow.Ellipsis })

              Button('填入')
                .height(28)
                .fontSize(11)
                .padding({ left: 8, right: 8 })
                .backgroundColor(this.palette().bgInput)
                .fontColor(this.palette().textPrimary)
                .onClick(() => {
                  this.cmdInput = m.commandText;
                  if (!isWideScreen(this.currentBreakpoint)) {
                    this.showMacroDrawer = false;
                  }
                })

              Button('执行')
                .height(28)
                .fontSize(11)
                .padding({ left: 8, right: 8 })
                .backgroundColor(AppColors.SUCCESS)
                .fontColor(Color.White)
                .onClick(() => {
                  this.executeCommand(m.commandText);
                  if (!isWideScreen(this.currentBreakpoint)) {
                    this.showMacroDrawer = false;
                  }
                })
            }
            .width('100%')
          }
          .width('100%')
          .padding(8)
          .backgroundColor(this.palette().bgPage)
          .borderRadius(8)
        }, (m: CommandBugItem) => `${m.id}_${m.updatedAt}`)
      }
    }
    .width('100%')
  }

  @Builder
  MacroDrawerPane() {
    Column({ space: 8 }) {
      Row() {
        Text('快捷指令宏')
          .fontSize(13)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.palette().textPrimary)
          .layoutWeight(1)
        Text('收起')
          .fontSize(12)
          .fontColor(this.palette().primary)
          .onClick(() => {
            this.showMacroDrawer = false;
          })
      }

      TextInput({ placeholder: '筛选指令标题、分类或命令...', text: this.macroFilter })
        .height(34)
        .fontSize(12)
        .fontColor(this.palette().textPrimary)
        .placeholderColor(this.palette().textMuted)
        .backgroundColor(this.palette().bgInput)
        .onChange((val: string) => {
          this.macroFilter = val;
        })

      if (isWideScreen(this.currentBreakpoint)) {
        Scroll() {
          this.MacroListContent()
        }
        .layoutWeight(1)
        .width('100%')
      } else {
        Scroll() {
          this.MacroListContent()
        }
        .constraintSize({ maxHeight: 200 })
        .width('100%')
      }
    }
    .width('100%')
    .padding(12)
    .backgroundColor(this.palette().bgCard)
    .border(isWideScreen(this.currentBreakpoint) ? { width: 0 } : { width: { top: 1 }, color: this.palette().border })
  }

  @Builder
  CopilotPane() {
    Column({ space: 8 }) {
      Row() {
        Text('AI 终端副驾驶')
          .fontSize(13)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.palette().textPrimary)
          .layoutWeight(1)
        Text('收起')
          .fontSize(12)
          .fontColor(this.palette().primary)
          .onClick(() => {
            this.showCopilot = false;
          })
      }

      Row({ space: 6 }) {
        TextInput({ placeholder: '用中文描述你想执行的操作（如：查8080端口）', text: this.aiPrompt })
          .layoutWeight(1)
          .height(36)
          .fontSize(12)
          .fontColor(this.palette().textPrimary)
          .placeholderColor(this.palette().textMuted)
          .backgroundColor(this.palette().bgInput)
          .onChange((val: string) => {
            this.aiPrompt = val;
          })
        Button(this.aiThinking ? '分析中' : '生成')
          .height(36)
          .fontSize(12)
          .enabled(!this.aiThinking && this.aiPrompt.trim() !== '')
          .backgroundColor(this.palette().primary)
          .fontColor(Color.White)
          .onClick(() => {
            this.runAiCopilot(this.aiPrompt.trim());
          })
      }

      if (this.aiThinking) {
        Row({ space: 8 }) {
          LoadingProgress().width(20).height(20).color(this.palette().primary)
          Text('AI 正在分析终端上下文...').fontSize(12).fontColor(this.palette().textSecondary)
        }
      } else if (this.aiAnswer !== '') {
        if (isWideScreen(this.currentBreakpoint)) {
          Scroll() {
            Text(this.aiAnswer)
              .fontSize(12)
              .lineHeight(18)
              .fontColor(this.palette().textPrimary)
              .width('100%')
          }
          .layoutWeight(1)
        } else {
          Scroll() {
            Text(this.aiAnswer)
              .fontSize(12)
              .lineHeight(18)
              .fontColor(this.palette().textPrimary)
              .width('100%')
          }
          .constraintSize({ maxHeight: 115 })
        }

        if (this.aiCommand !== '') {
          Row({ space: 6 }) {
            Text(this.aiCommand)
              .layoutWeight(1)
              .fontSize(12)
              .fontFamily('monospace')
              .fontColor(AppColors.TEXT_TERMINAL_CYAN)
              .padding(8)
              .backgroundColor(AppColors.BG_TERMINAL)
              .borderRadius(6)
              .maxLines(2)

            Button('执行')
              .height(32)
              .fontSize(12)
              .backgroundColor(AppColors.SUCCESS)
              .fontColor(Color.White)
              .onClick(() => {
                this.executeCommand(this.aiCommand);
              })

            Button('归档')
              .height(32)
              .fontSize(12)
              .backgroundColor(this.palette().primaryLight)
              .fontColor(this.palette().primary)
              .onClick(async () => {
                await CommandBugDao.insert({
                  id: 0,
                  kind: 'bug',
                  title: `终端排错记录 (${this.host.name})`,
                  category: 'Linux',
                  commandText: this.aiCommand,
                  note: this.aiAnswer,
                  status: 'resolved',
                  isFavorite: true,
                  updatedAt: Date.now()
                });
                showToast('已归档到「指令 -> 排错日志」');
              })
          }
        }
      } else if (isWideScreen(this.currentBreakpoint)) {
        Text('点击上方「AI诊断」分析最近终端输出，或在输入框描述想要执行的运维目标。')
          .fontSize(12)
          .fontColor(this.palette().textMuted)
          .padding({ top: 12 })
      }
    }
    .width('100%')
    .padding(12)
    .backgroundColor(this.palette().bgCard)
    .border(isWideScreen(this.currentBreakpoint) ? { width: 0 } : { width: { top: 1 }, color: this.palette().border })
  }
}

@Component
struct TerminalKeyChip {
  @Prop label: string = '';
  @Prop active: boolean = false;
  onTap: () => void = () => {};

  build() {
    Text(this.label)
      .textAlign(TextAlign.Center)
      .fontSize(11)
      .fontFamily('monospace')
      .fontColor(this.active ? Color.White : AppColors.TEXT_TERMINAL)
      .padding({ left: 10, right: 10, top: 5, bottom: 5 })
      .backgroundColor(this.active ? AppColors.PRIMARY : '#1E293B')
      .borderRadius(6)
      .onClick(() => {
        this.onTap();
      })
  }
}
