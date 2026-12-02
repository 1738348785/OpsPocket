import { KeyboardAvoidMode, router } from '@kit.ArkUI';
import { webview } from '@kit.ArkWeb';
import { isWideScreen } from '../../common/BreakpointSystem';
import { AppColors, LOCAL_QUICK_COMMANDS, QUICK_COMMANDS, Routes, SftpRouteParams, TerminalRouteParams } from '../../common/Constants';
import { StreamChunkResult, TerminalLine, appendAnsiStreamChunk } from '../../common/AnsiParser';
import { ThemePalette, getPalette } from '../../common/ThemeManager';
import { copyToClipboard, isDangerousCommand, showToast } from '../../common/Utils';
import { HostDao } from '../../database/HostDao';
import { PrefsHelper } from '../../database/PrefsHelper';
import { CommandBugDao } from '../../database/CommandBugDao';
import { HostItem, createDefaultHost } from '../../model/HostModel';
import { AgentReply, AgentService } from '../../services/AgentService';
import { ITerminalTransport } from '../../services/ITerminalTransport';
import { MockShellTransport } from '../../services/MockShellTransport';
import { SshTransportFactory } from '../../services/SshTransportFactory';
import { DangerCommandDialog } from '../../components/dialogs/CommonDialogs';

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
  @State cmdInput: string = '';
  @State statusLabel: string = '正在连接...';
  @State isConnected: boolean = false;
  @State lastConnectError: string = '';
  @State fontSize: number = 11;
  @State showCopilot: boolean = false;
  @State aiPrompt: string = '';
  @State aiThinking: boolean = false;
  @State aiAnswer: string = '';
  @State aiCommand: string = '';
  @State pendingDangerCmd: string = '';
  @State termCols: number = 80;
  @State termRows: number = 24;

  private cmdHistory: string[] = [];
  private historyCursor: number = -1;
  private nextLineId: number = 1;
  private recentContextLines: TerminalLine[] = [];
  private pendingLine: TerminalLine | null = null;
  private sandboxLineBuf: string = '';
  private echoBusy: boolean = false;
  private promptShown: boolean = false;
  private transport: ITerminalTransport = new MockShellTransport();
  private webController: webview.WebviewController = new webview.WebviewController();
  private webReady: boolean = false;
  private pendingWebChunks: string[] = [];
  private prevKeyboardMode: KeyboardAvoidMode = KeyboardAvoidMode.OFFSET;
  private jsBridge: TerminalJsBridge = new TerminalJsBridge(
    (data: string) => {
      this.handleTerminalInputFromWeb(data);
    },
    (cols: number, rows: number) => {
      this.termCols = cols;
      this.termRows = rows;
      if (this.isConnected) {
        this.transport.resize(cols, rows);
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
  private dangerDialog: CustomDialogController | null = null;

  private palette(): ThemePalette {
    return getPalette(this.isDark);
  }

  onBreakpointChanged(): void {
    if (this.webReady) {
      this.runWebJs('window.opsTerminal && window.opsTerminal.fit()');
    } else if (this.isConnected) {
      const cols: number = isWideScreen(this.currentBreakpoint) ? 96 : 48;
      this.transport.resize(cols, 32);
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
      this.host = found;
      if (found.id > 0 && found.mode !== 'local') {
        PrefsHelper.getInstance().setLastTerminalHostId(found.id).catch(() => {});
      }
    } else {
      this.host = {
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

    this.cmdHistory = await PrefsHelper.getInstance().getTerminalHistory(this.getHistoryStorageKey());
    const willAutoExec: boolean = initialCmd !== '' && autoExecute;
    await this.connectHost(false, willAutoExec);
    if (initialCmd !== '') {
      if (autoExecute) {
        this.executeCommand(initialCmd, true);
      } else {
        this.cmdInput = initialCmd;
      }
    }
    if (diagnosePath !== '' && diagnoseContent !== '') {
      this.appendOutput(`[SFTP 传入诊断上下文] ${diagnosePath}\n`);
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
    try {
      this.webController.deleteJavaScriptRegister('opsBridge');
    } catch (_err) {
      // Ignore if controller wasn't attached
    }
    this.transport.disconnect();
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
    const convertEol: boolean = this.transport.shouldEchoCommand();
    this.runWebJs(`window.opsTerminal && window.opsTerminal.setFontSize(${this.fontSize}); window.opsTerminal && window.opsTerminal.setConvertEol(${convertEol ? 'true' : 'false'}); window.opsTerminal && window.opsTerminal.fit();`);
    if (this.pendingWebChunks.length > 0) {
      const merged: string = this.pendingWebChunks.join('');
      this.pendingWebChunks = [];
      this.runWebJs(`window.opsTerminal && window.opsTerminal.write(${JSON.stringify(merged)})`);
    }
  }

  private appendOutput(text: string): void {
    if (text === '') {
      return;
    }
    const res: StreamChunkResult = appendAnsiStreamChunk(text, this.pendingLine, this.nextLineId);
    this.nextLineId = res.nextId;
    this.pendingLine = res.pendingLine;
    if (res.completedLines.length > 0) {
      const combined: TerminalLine[] = this.recentContextLines.concat(res.completedLines);
      this.recentContextLines = combined.length > 60 ? combined.slice(combined.length - 60) : combined;
    }

    if (this.webReady) {
      this.runWebJs(`window.opsTerminal && window.opsTerminal.write(${JSON.stringify(text)})`);
    } else {
      this.pendingWebChunks.push(text);
    }
  }

  private getHistoryStorageKey(): string {
    return this.host.mode === 'local' ? 'local' : `${this.host.id}`;
  }

  private formatEchoPrompt(): string {
    const hostTag: string = this.host.mode === 'local' ? 'device' : this.host.name;
    return `\x1b[32m${this.host.username}@${hostTag}\x1b[0m:\x1b[36m${this.transport.getCwd()}\x1b[0m$ `;
  }

  private printLocalPromptIfReady(): void {
    if (this.isConnected && this.transport.shouldEchoCommand() && !this.promptShown) {
      this.appendOutput(this.formatEchoPrompt());
      this.promptShown = true;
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

  private replaceSandboxLineBuf(nextText: string): void {
    const prevWidth: number = this.getTerminalDisplayWidth(this.sandboxLineBuf);
    let seq: string = '';
    for (let i = 0; i < prevWidth; i++) {
      seq += '\b \b';
    }
    seq += nextText;
    this.sandboxLineBuf = nextText;
    if (seq !== '') {
      this.appendOutput(seq);
    }
  }

  private handleSandboxTabComplete(): void {
    const targetPrefix: string = this.sandboxLineBuf;
    this.transport.autocomplete(targetPrefix).then((completed: string) => {
      if (completed !== '' && completed !== targetPrefix && this.sandboxLineBuf === targetPrefix) {
        this.replaceSandboxLineBuf(completed);
      }
    }).catch(() => {});
  }

  private handleTerminalInputFromWeb(data: string): void {
    if (!this.transport.shouldEchoCommand()) {
      this.transport.sendRaw(data);
      return;
    }
    if (data === '\x1b[A' || data === '\x1b[B') {
      const direction: number = data === '\x1b[A' ? -1 : 1;
      if (this.cmdHistory.length > 0) {
        this.stepHistory(direction);
        this.replaceSandboxLineBuf(this.cmdInput);
      }
      return;
    }
    // Line-buffered editing when interacting directly inside xterm during Sandbox / Local mode
    for (let i = 0; i < data.length; i++) {
      const ch: string = data.charAt(i);
      if (ch === '\x1b') {
        break;
      } else if (ch === '\t') {
        this.handleSandboxTabComplete();
      } else if (ch === '\r' || ch === '\n') {
        const line: string = this.sandboxLineBuf.trim();
        this.sandboxLineBuf = '';
        this.promptShown = false;
        this.appendOutput('\r\n');
        if (line !== '') {
          this.executeCommand(line, false);
        } else {
          this.printLocalPromptIfReady();
        }
      } else if (ch === '\x7f' || ch === '\b') {
        if (this.sandboxLineBuf.length > 0) {
          const removed: string = this.sandboxLineBuf.charAt(this.sandboxLineBuf.length - 1);
          const eraseCols: number = removed.charCodeAt(0) > 127 ? 2 : 1;
          this.sandboxLineBuf = this.sandboxLineBuf.substring(0, this.sandboxLineBuf.length - 1);
          this.appendOutput(eraseCols === 2 ? '\b\b  \b\b' : '\b \b');
        }
      } else if (ch === '\x03') {
        this.sandboxLineBuf = '';
        this.promptShown = false;
        if (this.echoBusy) {
          this.transport.sendRaw('\x03');
        } else {
          this.transport.sendRaw('\x03').then(() => {
            this.printLocalPromptIfReady();
          }).catch(() => {});
        }
      } else if (ch >= ' ') {
        this.sandboxLineBuf += ch;
        this.appendOutput(ch);
      }
    }
  }

  private clearTerminalScreen(): void {
    this.recentContextLines = [];
    this.pendingLine = null;
    this.pendingWebChunks = [];
    this.promptShown = false;
    if (this.webReady) {
      this.runWebJs('window.opsTerminal && window.opsTerminal.clear()');
    }
  }

  private sendBytesToTerminal(bytes: string): void {
    if (!this.transport.shouldEchoCommand()) {
      this.transport.sendRaw(bytes);
    } else if (bytes === '\x03') {
      this.sandboxLineBuf = '';
      this.promptShown = false;
      if (this.echoBusy) {
        this.transport.sendRaw('\x03');
      } else {
        this.transport.sendRaw('\x03').then(() => {
          this.printLocalPromptIfReady();
        }).catch(() => {});
      }
    } else {
      showToast('按键透传仅在 SSH 终端模式生效');
    }
  }

  private async connectHost(forceSandbox: boolean = false, skipInitialPrompt: boolean = false): Promise<void> {
    await this.transport.disconnect();
    this.pendingLine = null;
    this.sandboxLineBuf = '';
    this.promptShown = false;
    this.echoBusy = false;
    this.lastConnectError = '';

    const prefs: PrefsHelper = PrefsHelper.getInstance();
    const sshLive: boolean = await prefs.getSshLiveMode();
    this.transport = await SshTransportFactory.createTransport(this.host, forceSandbox);

    if (this.webReady) {
      const convertEol: boolean = this.transport.shouldEchoCommand();
      this.runWebJs(`window.opsTerminal && window.opsTerminal.setConvertEol(${convertEol ? 'true' : 'false'})`);
    }

    if (forceSandbox) {
      this.appendOutput('[演练切换] 已以本地仿真沙箱接管当前会话（不影响原有 SSH 凭据）。\n');
    } else if (this.host.mode === 'ssh' && !sshLive) {
      this.appendOutput('[提示] 当前处于全局演练模式（SSH 主机已切换为本地沙箱），可在「我的」或「主机 -> 安全」恢复正常 SSH 连接。\n');
    }

    await this.transport.resize(this.termCols, this.termRows);
    await this.transport.connect(this.host, {
      onOutput: (text: string) => {
        this.appendOutput(text);
      },
      onStatusChange: (connected: boolean, label: string) => {
        this.isConnected = connected;
        this.statusLabel = forceSandbox && connected ? '本地沙箱演练中' : label;
        if (connected) {
          this.lastConnectError = '';
          this.transport.resize(this.termCols, this.termRows);
        }
      },
      onError: (msg: string) => {
        this.lastConnectError = msg;
        this.appendOutput(`[ERROR] ${msg}\n`);
        showToast(msg);
      }
    });
    if (!skipInitialPrompt) {
      this.printLocalPromptIfReady();
    }
  }

  private executeCommand(rawCmd: string, echoPrompt: boolean = true): void {
    const cmd: string = rawCmd.trim();
    if (cmd === '') {
      return;
    }
    if (cmd === 'clear' && this.transport.shouldEchoCommand()) {
      this.clearTerminalScreen();
      this.cmdInput = '';
      this.sandboxLineBuf = '';
      if (!this.echoBusy) {
        this.printLocalPromptIfReady();
      }
      return;
    }
    if (this.cmdHistory.length === 0 || this.cmdHistory[this.cmdHistory.length - 1] !== cmd) {
      this.cmdHistory.push(cmd);
      if (this.cmdHistory.length > 40) {
        this.cmdHistory = this.cmdHistory.slice(-40);
      }
      PrefsHelper.getInstance().setTerminalHistory(this.getHistoryStorageKey(), this.cmdHistory).catch(() => {});
    }
    this.historyCursor = -1;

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
    if (this.transport.shouldEchoCommand()) {
      if (echoPrompt) {
        if (this.promptShown && this.sandboxLineBuf === '') {
          this.appendOutput(`${cmd}\n`);
        } else {
          const sep: string = this.sandboxLineBuf !== '' ? '\r\n' : '';
          this.appendOutput(`${sep}${this.formatEchoPrompt()}${cmd}\n`);
        }
        this.sandboxLineBuf = '';
      }
      this.promptShown = false;
    }
    this.cmdInput = '';
    this.echoBusy = true;
    try {
      await this.transport.sendCommand(cmd);
    } finally {
      this.echoBusy = false;
    }
    this.printLocalPromptIfReady();
  }

  private stepHistory(direction: number): void {
    if (this.cmdHistory.length === 0) {
      showToast('暂无历史命令');
      return;
    }
    if (direction < 0) {
      if (this.historyCursor === -1) {
        this.historyCursor = this.cmdHistory.length - 1;
      } else if (this.historyCursor > 0) {
        this.historyCursor -= 1;
      }
      this.cmdInput = this.cmdHistory[this.historyCursor];
    } else {
      if (this.historyCursor === -1) {
        return;
      }
      if (this.historyCursor < this.cmdHistory.length - 1) {
        this.historyCursor += 1;
        this.cmdInput = this.cmdHistory[this.historyCursor];
      } else {
        this.historyCursor = -1;
        this.cmdInput = '';
      }
    }
  }

  private getRecentPlainOutput(limit: number): string {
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

  private async runAiCopilot(customPrompt: string, extraContext: string = ''): Promise<void> {
    if (this.aiThinking) {
      return;
    }
    this.aiThinking = true;
    this.showCopilot = true;
    const rawCtx: string = extraContext !== '' ? extraContext : this.getRecentPlainOutput(25);
    const maxCtxChars: number = 8000;
    const ctxText: string = rawCtx.length > maxCtxChars
      ? `[日志过长，已自动截取末尾 ${maxCtxChars} 字符]\n${rawCtx.slice(-maxCtxChars)}`
      : rawCtx;
    const reply: AgentReply = await AgentService.askAgent(customPrompt, ctxText);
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
              this.connectHost(false);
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
      .padding({ left: 10, right: 10, top: 10, bottom: 10 })
      .backgroundColor(AppColors.BG_TERMINAL_BAR)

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
              this.connectHost(false);
            })
          if (this.host.mode === 'ssh') {
            Button('切沙箱演练')
              .height(28)
              .fontSize(11)
              .backgroundColor(this.palette().primaryLight)
              .fontColor(this.palette().primary)
              .onClick(() => {
                this.connectHost(true);
              })
          }
        }
        .width('100%')
        .padding({ left: 10, right: 10, top: 6, bottom: 6 })
        .backgroundColor(this.palette().dangerBg)
      }

      if (isWideScreen(this.currentBreakpoint)) {
        // Tablet Split View: Terminal Left + AI Copilot Sidebar Right
        Row() {
          Column() {
            this.TerminalCorePane()
          }
          .layoutWeight(3)
          .height('100%')

          if (this.showCopilot) {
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
          if (this.showCopilot) {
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
            TerminalKeyChip({ label: 'Esc', onTap: () => { this.sendBytesToTerminal('\x1b'); } })
          }
          TerminalKeyChip({
            label: 'Tab',
            onTap: async () => {
              if (!this.transport.shouldEchoCommand()) {
                this.sendBytesToTerminal('\t');
              } else {
                const completed: string = await this.transport.autocomplete(this.cmdInput);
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
              if (!this.transport.shouldEchoCommand()) {
                this.sendBytesToTerminal('\x0c');
              } else {
                this.clearTerminalScreen();
                if (!this.echoBusy) {
                  this.printLocalPromptIfReady();
                }
              }
            }
          })
          TerminalKeyChip({
            label: '↑',
            onTap: () => {
              if (!this.transport.shouldEchoCommand()) {
                this.sendBytesToTerminal('\x1b[A');
              } else {
                this.stepHistory(-1);
              }
            }
          })
          TerminalKeyChip({
            label: '↓',
            onTap: () => {
              if (!this.transport.shouldEchoCommand()) {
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
          TerminalKeyChip({ label: '|', onTap: () => { this.cmdInput = `${this.cmdInput} | `; } })
          TerminalKeyChip({ label: '&&', onTap: () => { this.cmdInput = `${this.cmdInput} && `; } })
          if (this.host.mode === 'local') {
            TerminalKeyChip({ label: 'netcheck', onTap: () => { this.executeCommand('netcheck'); } })
          } else {
            TerminalKeyChip({ label: 'sudo ', onTap: () => { this.cmdInput = `${this.cmdInput}sudo `; } })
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
              if (this.transport.shouldEchoCommand() && !this.echoBusy) {
                this.printLocalPromptIfReady();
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

      Row({ space: 8 }) {
        Button(this.showCopilot ? 'AI▲' : 'AI▼')
          .height(38)
          .fontSize(12)
          .backgroundColor(this.palette().primaryLight)
          .fontColor(this.palette().primary)
          .onClick(() => {
            this.showCopilot = !this.showCopilot;
          })

        TextInput({ placeholder: '输入命令（支持直接在终端内敲击或此处安全校验发送）', text: this.cmdInput })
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
  onTap: () => void = () => {};

  build() {
    Text(this.label)
      .textAlign(TextAlign.Center)
      .fontSize(11)
      .fontFamily('monospace')
      .fontColor(AppColors.TEXT_TERMINAL)
      .padding({ left: 10, right: 10, top: 5, bottom: 5 })
      .backgroundColor('#1E293B')
      .borderRadius(6)
      .onClick(() => {
        this.onTap();
      })
  }
}
