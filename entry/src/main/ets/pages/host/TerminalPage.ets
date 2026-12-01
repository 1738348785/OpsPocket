import { router } from '@kit.ArkUI';
import { isWideScreen } from '../../common/BreakpointSystem';
import { AppColors, QUICK_COMMANDS, Routes, SftpRouteParams, TerminalRouteParams } from '../../common/Constants';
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
import { WsSshTransport } from '../../services/WsSshTransport';
import { DangerCommandDialog } from '../../components/dialogs/CommonDialogs';

@Entry
@Component
struct TerminalPage {
  @StorageProp('currentBreakpoint') @Watch('onBreakpointChanged') currentBreakpoint: string = 'sm';
  @StorageProp('darkMode') isDark: boolean = false;
  @State host: HostItem = createDefaultHost();
  @State lines: TerminalLine[] = [];
  @State pendingLine: TerminalLine | null = null;
  @State cmdInput: string = '';
  @State statusLabel: string = '正在连接...';
  @State isConnected: boolean = false;
  @State lastConnectError: string = '';
  @State fontSize: number = 13;
  @State showCopilot: boolean = false;
  @State aiPrompt: string = '';
  @State aiThinking: boolean = false;
  @State aiAnswer: string = '';
  @State aiCommand: string = '';
  @State pendingDangerCmd: string = '';

  private cmdHistory: string[] = [];
  private historyCursor: number = -1;
  private nextLineId: number = 1;
  private transport: ITerminalTransport = new MockShellTransport();
  private scroller: Scroller = new Scroller();
  private dangerDialog: CustomDialogController | null = null;
  private scrollTimer: number = -1;

  private palette(): ThemePalette {
    return getPalette(this.isDark);
  }

  onBreakpointChanged(): void {
    if (this.isConnected) {
      const cols: number = isWideScreen(this.currentBreakpoint) ? 96 : 48;
      this.transport.resize(cols, 32);
    }
  }

  async aboutToAppear(): Promise<void> {
    this.fontSize = await PrefsHelper.getInstance().getTerminalFontSize();
    const rawParams: Object | undefined = router.getParams();
    let hostId: number = 0;
    let initialCmd: string = '';
    let diagnosePath: string = '';
    let diagnoseContent: string = '';

    if (rawParams !== undefined) {
      const p: TerminalRouteParams = rawParams as TerminalRouteParams;
      if (p.hostId !== undefined) {
        hostId = p.hostId;
      }
      if (p.initialCommand !== undefined) {
        initialCmd = p.initialCommand;
      }
      if (p.diagnoseFilePath !== undefined) {
        diagnosePath = p.diagnoseFilePath;
      }
      if (p.diagnoseContent !== undefined) {
        diagnoseContent = p.diagnoseContent;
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

    await this.connectHost();
    if (initialCmd !== '') {
      this.cmdInput = initialCmd;
    }
    if (diagnosePath !== '' && diagnoseContent !== '') {
      this.appendOutput(`[SFTP 传入诊断上下文] ${diagnosePath}\n`);
      await this.runAiCopilot(`请诊断以下文件 (${diagnosePath}) 的异常原因并给出修复命令`, diagnoseContent);
    }
  }

  aboutToDisappear(): void {
    if (this.scrollTimer !== -1) {
      clearTimeout(this.scrollTimer);
      this.scrollTimer = -1;
    }
    this.transport.disconnect();
  }

  private appendOutput(text: string): void {
    const res: StreamChunkResult = appendAnsiStreamChunk(text, this.pendingLine, this.nextLineId);
    this.nextLineId = res.nextId;
    this.pendingLine = res.pendingLine;

    if (res.completedLines.length > 0) {
      const combined: TerminalLine[] = this.lines.concat(res.completedLines);
      this.lines = combined.length > 240 ? combined.slice(combined.length - 240) : combined;
    }
    if (this.scrollTimer === -1) {
      this.scrollTimer = setTimeout(() => {
        this.scrollTimer = -1;
        this.scroller.scrollEdge(Edge.Bottom);
      }, 40);
    }
  }

  private async connectHost(forceSandbox: boolean = false): Promise<void> {
    await this.transport.disconnect();
    this.pendingLine = null;
    this.lastConnectError = '';
    const sshLive: boolean = await PrefsHelper.getInstance().getSshLiveMode();
    if (!forceSandbox && this.host.mode === 'ssh' && sshLive) {
      this.transport = new WsSshTransport();
    } else {
      this.transport = new MockShellTransport();
      if (forceSandbox) {
        this.appendOutput('[演练切换] 已以本地仿真沙箱接管当前会话（不影响原有 SSH 凭据）。\n');
      } else if (this.host.mode === 'ssh') {
        this.appendOutput('[提示] 当前处于离线沙箱模式，如需真实 SSH 请在「我的」打开真实 SSH 联机并启动 ssh-bridge。\n');
      }
    }

    await this.transport.connect(this.host, {
      onOutput: (text: string) => {
        this.appendOutput(text);
      },
      onStatusChange: (connected: boolean, label: string) => {
        this.isConnected = connected;
        this.statusLabel = forceSandbox && connected ? '本地沙箱演练中' : label;
        if (connected) {
          this.lastConnectError = '';
          const cols: number = isWideScreen(this.currentBreakpoint) ? 96 : 48;
          this.transport.resize(cols, 32);
        }
      },
      onError: (msg: string) => {
        this.lastConnectError = msg;
        this.appendOutput(`[ERROR] ${msg}\n`);
        showToast(msg);
      }
    });
  }

  private executeCommand(rawCmd: string): void {
    const cmd: string = rawCmd.trim();
    if (cmd === '') {
      return;
    }
    if (cmd === 'clear') {
      this.lines = [];
      this.pendingLine = null;
      this.cmdInput = '';
      return;
    }
    this.cmdHistory.push(cmd);
    if (this.cmdHistory.length > 40) {
      this.cmdHistory = this.cmdHistory.slice(-40);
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
            this.forceRunCommand(this.pendingDangerCmd);
          }
        }),
        autoCancel: true
      });
      this.dangerDialog.open();
      return;
    }
    this.forceRunCommand(cmd);
  }

  private forceRunCommand(cmd: string): void {
    if (this.transport.shouldEchoCommand()) {
      this.appendOutput(`${this.host.username}@${this.host.name}:${this.transport.getCwd()}$ ${cmd}\n`);
    }
    this.cmdInput = '';
    this.transport.sendCommand(cmd);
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

  private async runAiCopilot(customPrompt: string, extraContext: string = ''): Promise<void> {
    if (this.aiThinking) {
      return;
    }
    this.aiThinking = true;
    this.showCopilot = true;
    const recentLines: string[] = [];
    const tail: TerminalLine[] = this.lines.slice(-25);
    for (let i = 0; i < tail.length; i++) {
      recentLines.push(tail[i].text);
    }
    if (this.pendingLine !== null) {
      recentLines.push(this.pendingLine.text);
    }
    const rawCtx: string = extraContext !== '' ? extraContext : recentLines.join('\n');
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
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)

        if (!this.isConnected) {
          Button('重连')
            .height(32)
            .fontSize(12)
            .backgroundColor(AppColors.WARNING)
            .fontColor(Color.White)
            .onClick(() => {
              this.connectHost(false);
            })
        }

        Button('SFTP')
          .height(32)
          .fontSize(12)
          .backgroundColor(AppColors.BG_TERMINAL_BAR)
          .fontColor(AppColors.TEXT_TERMINAL_CYAN)
          .onClick(() => {
            const routeParams: SftpRouteParams = { hostId: this.host.id };
            router.pushUrl({
              url: Routes.SFTP,
              params: routeParams
            });
          })

        Button('AI诊断')
          .height(32)
          .fontSize(12)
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
          Button('切沙箱演练')
            .height(28)
            .fontSize(11)
            .backgroundColor(this.palette().primaryLight)
            .fontColor(this.palette().primary)
            .onClick(() => {
              this.connectHost(true);
            })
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
      Scroll(this.scroller) {
        Column({ space: 3 }) {
          ForEach(this.lines, (line: TerminalLine) => {
            Text(line.text)
              .width('100%')
              .fontSize(this.fontSize)
              .fontFamily('monospace')
              .fontColor(line.color)
              .textAlign(TextAlign.Start)
              .copyOption(CopyOptions.LocalDevice)
          }, (line: TerminalLine) => `${line.id}`)

          if (this.pendingLine !== null && this.pendingLine.text !== '') {
            Text(this.pendingLine.text)
              .width('100%')
              .fontSize(this.fontSize)
              .fontFamily('monospace')
              .fontColor(this.pendingLine.color)
              .textAlign(TextAlign.Start)
              .copyOption(CopyOptions.LocalDevice)
          }
        }
        .width('100%')
        .padding(12)
        .alignItems(HorizontalAlign.Start)
      }
      .layoutWeight(1)
      .backgroundColor(AppColors.BG_TERMINAL)
      .align(Alignment.TopStart)

      Scroll() {
        Row({ space: 6 }) {
          ForEach(QUICK_COMMANDS, (qCmd: string) => {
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
          TerminalKeyChip({ label: '^C', onTap: () => { this.transport.sendRaw('\x03'); } })
          TerminalKeyChip({
            label: 'Tab补全',
            onTap: async () => {
              const completed: string = await this.transport.autocomplete(this.cmdInput);
              if (completed !== '' && completed !== this.cmdInput) {
                this.cmdInput = completed;
              }
            }
          })
          TerminalKeyChip({ label: '↑', onTap: () => { this.stepHistory(-1); } })
          TerminalKeyChip({ label: '↓', onTap: () => { this.stepHistory(1); } })
          TerminalKeyChip({ label: '|', onTap: () => { this.cmdInput = `${this.cmdInput} | `; } })
          TerminalKeyChip({ label: '&&', onTap: () => { this.cmdInput = `${this.cmdInput} && `; } })
          TerminalKeyChip({ label: 'sudo ', onTap: () => { this.cmdInput = `${this.cmdInput}sudo `; } })
          TerminalKeyChip({
            label: '复制输出',
            onTap: () => {
              const tail: TerminalLine[] = this.lines.slice(-15);
              const textArr: string[] = [];
              for (let i = 0; i < tail.length; i++) {
                textArr.push(tail[i].text);
              }
              if (this.pendingLine !== null) {
                textArr.push(this.pendingLine.text);
              }
              copyToClipboard(textArr.join('\n'), '已复制最近 15 行终端输出');
            }
          })
          TerminalKeyChip({
            label: '清屏',
            onTap: () => {
              this.lines = [];
              this.pendingLine = null;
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

        TextInput({ placeholder: '输入 Linux 命令...', text: this.cmdInput })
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
