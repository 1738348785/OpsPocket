import { router } from '@kit.ArkUI';
import { isWideScreen } from '../../common/BreakpointSystem';
import { AppColors, Routes, TerminalRouteParams } from '../../common/Constants';
import { ThemePalette, getCardShadow, getPalette } from '../../common/ThemeManager';
import { copyToClipboard, formatShortTime, isDangerousCommand, showToast } from '../../common/Utils';
import { ChatDao } from '../../database/ChatDao';
import { HostDao } from '../../database/HostDao';
import { PrefsHelper } from '../../database/PrefsHelper';
import {
  ChatMessageItem,
  ChatSessionSummary,
  ContentBlock,
  InlineTextSpan,
  ModelProfileItem,
  RenderedChatMessage,
  ToolCallRecord,
  buildRenderedChatMessages,
  isLocalApiEndpoint,
  splitMessageContentBlocks
} from '../../model/AgentModel';
import { HostItem, sortHostsForCommandPicker } from '../../model/HostModel';
import {
  AgentAbortController,
  AgentReply,
  AgentService,
  AgentStreamHooks
} from '../../services/AgentService';
import { SessionRenameDialog } from '../../components/dialogs/AgentModelDialogs';
import {
  ConfirmActionDialog,
  DangerCommandDialog,
  RemoteExecConfirmDialog,
  TargetHostPickerDialog
} from '../../components/dialogs/CommonDialogs';
import { EmptyStateView } from '../../components/CommonStateViews';

interface QuickPromptItem {
  label: string;
  prompt: string;
}

@Component
export struct AgentChatTab {
  @StorageProp('currentBreakpoint') currentBreakpoint: string = 'sm';
  @StorageProp('darkMode') isDark: boolean = false;
  @Prop @Watch('onTickChanged') refreshTick: number = 0;

  @State currentSessionId: string = 'default';
  @State sessions: ChatSessionSummary[] = [];
  @State renderedMessages: RenderedChatMessage[] = [];
  @State expandedToolKeys: string[] = [];
  @State expandedReasoningKeys: string[] = [];
  @State inputText: string = '';
  @State isSending: boolean = false;
  @State streamingContent: string = '';
  @State streamingReasoning: string = '';
  @State streamingReasoningExpanded: boolean = true;
  @State streamingBlocks: ContentBlock[] = [];
  @State streamingToolCalls: ToolCallRecord[] = [];
  @State activeToolHint: string = '';
  @State lastError: string = '';
  @State lastFailedPrompt: string = '';
  @State lastFailedMsgId: number = 0;
  @State lastFailedSessionId: string = '';
  @State activeModelName: string = '未选择模型';
  @State runModeLabel: string = '离线模式';

  private scroller: Scroller = new Scroller();
  private dangerDialog: CustomDialogController | null = null;
  private renameDialog: CustomDialogController | null = null;
  private deleteSessionDialog: CustomDialogController | null = null;
  private hostPickerDialog: CustomDialogController | null = null;
  private execConfirmDialog: CustomDialogController | null = null;
  private activeAbortController: AgentAbortController | null = null;
  private pendingExecResolver: ((approved: boolean) => void) | null = null;
  private lastStreamScrollMs: number = 0;
  private readonly quickPrompts: QuickPromptItem[] = [
    { label: '查主机与沙箱', prompt: '帮我查看当前有哪些主机和沙箱' },
    { label: 'DNS 解析', prompt: '帮我解析 api.deepseek.com 的 DNS 记录' },
    { label: 'TLS 证书检测', prompt: '帮我检查 www.baidu.com 的 TLS 证书有效期和指纹' },
    { label: '端口扫描', prompt: '帮我扫描 127.0.0.1 的常用端口状态' },
    { label: '未解决故障', prompt: '有哪些未解决的排查中故障？' },
    { label: '排查 502 / 磁盘', prompt: '分析一下 Nginx 502 和磁盘 98% 怎么排查' },
    { label: '归档排错日志', prompt: '把刚才的问题归档到排错日志' }
  ];

  aboutToAppear(): void {
    this.loadState(true);
  }

  aboutToDisappear(): void {
    this.stopActiveGeneration();
  }

  onTickChanged(): void {
    this.loadState(false);
  }

  private palette(): ThemePalette {
    return getPalette(this.isDark);
  }

  private scrollBottomThrottled(force: boolean = false): void {
    const now: number = Date.now();
    if (!force && now - this.lastStreamScrollMs < 180) {
      return;
    }
    this.lastStreamScrollMs = now;
    setTimeout(() => {
      this.scroller.scrollEdge(Edge.Bottom);
    }, 30);
  }

  private resetStreamingState(): void {
    this.streamingContent = '';
    this.streamingReasoning = '';
    this.streamingReasoningExpanded = true;
    this.streamingBlocks = [];
    this.streamingToolCalls = [];
    this.activeToolHint = '';
  }

  private stopActiveGeneration(): void {
    if (this.pendingExecResolver !== null) {
      const resolver: (approved: boolean) => void = this.pendingExecResolver;
      this.pendingExecResolver = null;
      resolver(false);
    }
    if (this.execConfirmDialog !== null) {
      try {
        this.execConfirmDialog.close();
      } catch (_err) {
        // Ignore dialog close error
      }
      this.execConfirmDialog = null;
    }
    if (this.activeAbortController !== null) {
      this.activeAbortController.abort();
      this.activeAbortController = null;
    }
  }

  private requestRemoteExecApproval(host: HostItem, command: string, dangerReason: string): Promise<boolean> {
    return new Promise<boolean>((resolve) => {
      let settled: boolean = false;
      const finish = (approved: boolean): void => {
        if (settled) {
          return;
        }
        settled = true;
        if (this.pendingExecResolver === finish) {
          this.pendingExecResolver = null;
        }
        this.execConfirmDialog = null;
        resolve(approved);
      };
      this.pendingExecResolver = finish;
      this.execConfirmDialog = new CustomDialogController({
        builder: RemoteExecConfirmDialog({
          hostName: host.name,
          hostEndpoint: `${host.username}@${host.host}:${host.port}`,
          commandText: command,
          dangerReason: dangerReason,
          onDecision: (approved: boolean) => {
            finish(approved);
          }
        }),
        autoCancel: false,
        cancel: () => {
          finish(false);
        }
      });
      this.execConfirmDialog.open();
    });
  }

  async loadState(scrollToBottom: boolean = true): Promise<void> {
    try {
      const prefs: PrefsHelper = PrefsHelper.getInstance();
      const model: ModelProfileItem | null = await prefs.getActiveModel();
      const aiLive: boolean = await prefs.getAiLiveMode();
      if (model !== null) {
        this.activeModelName = model.modelName.trim() !== ''
          ? `${model.name} · ${model.modelName}`
          : `${model.name} (待选模型)`;
      } else {
        this.activeModelName = '未配置模型接口';
      }
      const hasAuth: boolean = model !== null && (model.apiKey.trim() !== '' || isLocalApiEndpoint(model.baseUrl));
      this.runModeLabel = (aiLive && model !== null && model.baseUrl.trim() !== '' && model.modelName.trim() !== '' && hasAuth)
        ? '云端流式'
        : '离线模式';
      this.sessions = await ChatDao.listSessions();
      let foundActive: boolean = false;
      for (let i = 0; i < this.sessions.length; i++) {
        if (this.sessions[i].sessionId === this.currentSessionId) {
          foundActive = true;
          break;
        }
      }
      if (!foundActive && this.sessions.length > 0) {
        this.currentSessionId = this.sessions[0].sessionId;
      }
      const rows: ChatMessageItem[] = await ChatDao.queryMessages(this.currentSessionId, 120);
      this.renderedMessages = buildRenderedChatMessages(rows);
      if (scrollToBottom) {
        this.scrollBottomThrottled(true);
      }
    } catch (_err) {
      // Ignore storage read failure before initialization
    }
  }

  private async createNewSession(): Promise<void> {
    const existingIds: Set<string> = new Set<string>();
    for (let i = 0; i < this.sessions.length; i++) {
      existingIds.add(this.sessions[i].sessionId);
    }
    let num: number = 1;
    while (existingIds.has(`会话-${num}`)) {
      num += 1;
    }
    const newId: string = `会话-${num}`;
    this.currentSessionId = newId;
    await ChatDao.insert({
      id: 0,
      sessionId: newId,
      role: 'assistant',
      content: `已开启新会话「${newId}」，可直接输入想排查的问题或调用端侧网络/SSH 工具。`,
      reasoningText: '',
      toolCallsJson: '[]',
      suggestedCommand: '',
      createdAt: Date.now()
    });
    await this.loadState();
    showToast(`已切换到 ${newId}`);
  }

  private async deleteSession(sess: ChatSessionSummary): Promise<void> {
    await ChatDao.clearSession(sess.sessionId);
    const remaining: ChatSessionSummary[] = await ChatDao.listSessions();
    if (this.currentSessionId === sess.sessionId) {
      this.currentSessionId = remaining.length > 0 ? remaining[0].sessionId : '会话-1';
    }
    await this.loadState();
    showToast(`已删除 ${sess.title}`);
  }

  private openRenameSessionDialog(sess: ChatSessionSummary): void {
    this.renameDialog = new CustomDialogController({
      builder: SessionRenameDialog({
        initialName: sess.title,
        onConfirm: async (newName: string) => {
          if (sess.messageCount === 0) {
            this.currentSessionId = newName;
            await ChatDao.insert({
              id: 0,
              sessionId: newName,
              role: 'assistant',
              content: `已创建会话「${newName}」。`,
              reasoningText: '',
              toolCallsJson: '[]',
              suggestedCommand: '',
              createdAt: Date.now()
            });
            await this.loadState();
            showToast(`已重命名为 ${newName}`);
            return;
          }
          const ok: boolean = await ChatDao.renameSession(sess.sessionId, newName);
          if (!ok) {
            showToast('重命名失败：名称重复或无效');
            return;
          }
          if (this.currentSessionId === sess.sessionId) {
            this.currentSessionId = newName;
          }
          await this.loadState();
          showToast(`已重命名为 ${newName}`);
        }
      }),
      autoCancel: true
    });
    this.renameDialog.open();
  }

  private activeSessionSummary(): ChatSessionSummary {
    for (let i = 0; i < this.sessions.length; i++) {
      if (this.sessions[i].sessionId === this.currentSessionId) {
        return this.sessions[i];
      }
    }
    const fallback: ChatSessionSummary = {
      sessionId: this.currentSessionId,
      title: this.currentSessionId === 'default' ? '默认运维会话' : this.currentSessionId,
      messageCount: this.renderedMessages.length,
      lastTime: 0
    };
    return fallback;
  }

  private openDeleteSessionDialog(sess: ChatSessionSummary): void {
    this.deleteSessionDialog = new CustomDialogController({
      builder: ConfirmActionDialog({
        title: '确认删除会话',
        message: `确定要删除「${sess.title}」及其全部 ${sess.messageCount} 条对话记录吗？该操作不可撤销。`,
        confirmLabel: '确认删除',
        isDanger: true,
        onConfirm: () => {
          this.deleteSession(sess);
        }
      }),
      autoCancel: true
    });
    this.deleteSessionDialog.open();
  }

  private sessionMenuItems(sess: ChatSessionSummary): MenuElement[] {
    return [
      {
        value: '重命名会话',
        action: () => {
          this.openRenameSessionDialog(sess);
        }
      },
      {
        value: '删除会话',
        action: () => {
          this.openDeleteSessionDialog(sess);
        }
      }
    ];
  }

  private isToolExpanded(key: string): boolean {
    return this.expandedToolKeys.includes(key);
  }

  private toggleToolExpanded(key: string): void {
    const next: string[] = [];
    let removed: boolean = false;
    for (let i = 0; i < this.expandedToolKeys.length; i++) {
      if (this.expandedToolKeys[i] === key) {
        removed = true;
      } else {
        next.push(this.expandedToolKeys[i]);
      }
    }
    if (!removed) {
      next.push(key);
    }
    this.expandedToolKeys = next;
  }

  private isReasoningExpanded(key: string): boolean {
    return this.expandedReasoningKeys.includes(key);
  }

  private toggleReasoningExpanded(key: string): void {
    const next: string[] = [];
    let removed: boolean = false;
    for (let i = 0; i < this.expandedReasoningKeys.length; i++) {
      if (this.expandedReasoningKeys[i] === key) {
        removed = true;
      } else {
        next.push(this.expandedReasoningKeys[i]);
      }
    }
    if (!removed) {
      next.push(key);
    }
    this.expandedReasoningKeys = next;
  }

  private async sendPrompt(textOverride?: string, isRetry: boolean = false): Promise<void> {
    const prompt: string = (textOverride !== undefined ? textOverride : this.inputText).trim();
    if (prompt === '' || this.isSending) {
      return;
    }
    this.isSending = true;
    this.resetStreamingState();
    this.lastError = '';
    this.lastFailedPrompt = prompt;
    if (textOverride === undefined) {
      this.inputText = '';
    }

    const targetSessionId: string = isRetry && this.lastFailedSessionId !== ''
      ? this.lastFailedSessionId
      : this.currentSessionId;
    let prevHistory: ChatMessageItem[];
    let failedUserMsgId: number = this.lastFailedMsgId;

    if (isRetry && failedUserMsgId > 0) {
      const recent: ChatMessageItem[] = await ChatDao.getRecentMessages(targetSessionId, 12);
      const filtered: ChatMessageItem[] = [];
      for (let i = 0; i < recent.length; i++) {
        if (recent[i].id !== failedUserMsgId) {
          filtered.push(recent[i]);
        }
      }
      prevHistory = filtered.length > 10 ? filtered.slice(filtered.length - 10) : filtered;
    } else {
      prevHistory = await ChatDao.getRecentMessages(targetSessionId, 10);
      const userMsg: ChatMessageItem = {
        id: 0,
        sessionId: targetSessionId,
        role: 'user',
        content: prompt,
        reasoningText: '',
        toolCallsJson: '[]',
        suggestedCommand: '',
        createdAt: Date.now()
      };
      failedUserMsgId = await ChatDao.insert(userMsg);
      if (this.currentSessionId === targetSessionId) {
        const rows: ChatMessageItem[] = await ChatDao.queryMessages(targetSessionId, 120);
        this.renderedMessages = buildRenderedChatMessages(rows);
        this.scrollBottomThrottled(true);
      }
    }

    const abortController: AgentAbortController = new AgentAbortController();
    this.activeAbortController = abortController;
    const hooks: AgentStreamHooks = {
      onReasoningDelta: (_delta: string, fullReasoning: string) => {
        if (this.currentSessionId === targetSessionId) {
          this.streamingReasoning = fullReasoning;
          this.scrollBottomThrottled(false);
        }
      },
      onContentDelta: (_delta: string, fullContent: string) => {
        if (this.currentSessionId === targetSessionId) {
          this.activeToolHint = '';
          this.streamingContent = fullContent;
          this.streamingBlocks = splitMessageContentBlocks(fullContent);
          this.scrollBottomThrottled(false);
        }
      },
      onToolStart: (toolName: string, argsSummary: string) => {
        if (this.currentSessionId === targetSessionId) {
          this.activeToolHint = `正在调用 ${toolName}(${argsSummary})...`;
          this.scrollBottomThrottled(true);
        }
      },
      onToolDone: (record: ToolCallRecord) => {
        if (this.currentSessionId === targetSessionId) {
          this.activeToolHint = '';
          const nextTools: ToolCallRecord[] = this.streamingToolCalls.slice();
          nextTools.push(record);
          this.streamingToolCalls = nextTools;
          this.scrollBottomThrottled(true);
        }
      },
      confirmRemoteExec: (host: HostItem, command: string, dangerReason: string): Promise<boolean> => {
        return this.requestRemoteExecApproval(host, command, dangerReason);
      }
    };

    const reply: AgentReply = await AgentService.askAgent(prompt, '', prevHistory, hooks, abortController);
    if (this.activeAbortController === abortController) {
      this.activeAbortController = null;
    }
    this.isSending = false;
    this.resetStreamingState();

    if (!reply.ok) {
      this.lastError = reply.errorMessage;
      this.lastFailedMsgId = failedUserMsgId;
      this.lastFailedSessionId = targetSessionId;
      return;
    }

    this.lastFailedMsgId = 0;
    this.lastFailedSessionId = '';
    const aiMsg: ChatMessageItem = {
      id: 0,
      sessionId: targetSessionId,
      role: 'assistant',
      content: reply.content,
      reasoningText: reply.reasoningContent,
      toolCallsJson: JSON.stringify(reply.toolCalls),
      suggestedCommand: reply.suggestedCommand,
      createdAt: Date.now()
    };
    await ChatDao.insert(aiMsg);
    this.sessions = await ChatDao.listSessions();
    if (this.currentSessionId === targetSessionId) {
      const rows: ChatMessageItem[] = await ChatDao.queryMessages(targetSessionId, 120);
      this.renderedMessages = buildRenderedChatMessages(rows);
      this.scrollBottomThrottled(true);
    }
  }

  private async openHostPickerForCommand(cmd: string): Promise<void> {
    try {
      const allHosts: HostItem[] = await HostDao.queryPage('全部', 0, 50);
      const lastHostId: number = await PrefsHelper.getInstance().getLastTerminalHostId();
      const sorted: HostItem[] = sortHostsForCommandPicker(allHosts, lastHostId);
      if (sorted.length === 0) {
        const routeParams: TerminalRouteParams = { initialCommand: cmd };
        router.pushUrl({ url: Routes.TERMINAL, params: routeParams });
        return;
      }
      this.hostPickerDialog = new CustomDialogController({
        builder: TargetHostPickerDialog({
          hosts: sorted,
          commandPreview: cmd,
          lastHostId: lastHostId,
          onSelectHost: (target: HostItem) => {
            if (target.id > 0 && target.mode !== 'local') {
              PrefsHelper.getInstance().setLastTerminalHostId(target.id).catch(() => {});
            }
            const routeParams: TerminalRouteParams = {
              hostId: target.id,
              hostMode: target.mode,
              initialCommand: cmd
            };
            router.pushUrl({
              url: Routes.TERMINAL,
              params: routeParams
            });
          }
        }),
        autoCancel: true
      });
      this.hostPickerDialog.open();
    } catch (_err) {
      const routeParams: TerminalRouteParams = { initialCommand: cmd };
      router.pushUrl({ url: Routes.TERMINAL, params: routeParams });
    }
  }

  private launchCommandToTerminal(cmd: string): void {
    const danger: string = isDangerousCommand(cmd);
    if (danger !== '') {
      this.dangerDialog = new CustomDialogController({
        builder: DangerCommandDialog({
          commandText: cmd,
          reason: danger,
          onConfirmExecute: () => {
            this.openHostPickerForCommand(cmd);
          }
        }),
        autoCancel: true
      });
      this.dangerDialog.open();
      return;
    }
    this.openHostPickerForCommand(cmd);
  }

  @Builder
  MarkdownBlockView(blk: ContentBlock) {
    if (blk.isCode) {
      Column({ space: 6 }) {
        Row() {
          Text(blk.lang !== '' ? blk.lang.toUpperCase() : 'CODE')
            .fontSize(10)
            .fontWeight(FontWeight.Bold)
            .fontFamily('monospace')
            .fontColor(AppColors.TEXT_TERMINAL_CYAN)
          Blank()
          Text('点击复制')
            .fontSize(10)
            .fontColor(AppColors.TEXT_MUTED)
        }
        .width('100%')

        Text(blk.text)
          .width('100%')
          .fontSize(12)
          .fontFamily('monospace')
          .lineHeight(18)
          .fontColor(AppColors.TEXT_TERMINAL_GREEN)
      }
      .width('100%')
      .padding(10)
      .backgroundColor(AppColors.BG_TERMINAL)
      .borderRadius(8)
      .alignItems(HorizontalAlign.Start)
      .onClick(() => {
        copyToClipboard(blk.text, '已复制代码片段');
      })
    } else if (blk.kind === 'heading') {
      Text() {
        ForEach(blk.spans, (sp: InlineTextSpan, sIdx: number) => {
          Span(sp.text)
            .fontWeight(FontWeight.Bold)
            .fontFamily(sp.kind === 'code' ? 'monospace' : 'sans-serif')
            .fontColor(sp.kind === 'code' ? this.palette().primary : this.palette().textPrimary)
        }, (sp: InlineTextSpan, sIdx: number) => `h_${sIdx}_${sp.kind}_${sp.text.length}`)
      }
      .width('100%')
      .fontSize(blk.level === 1 ? 16 : (blk.level === 2 ? 15 : 14))
      .lineHeight(22)
      .margin({ top: 2 })
    } else if (blk.kind === 'quote') {
      Column() {
        Text() {
          ForEach(blk.spans, (sp: InlineTextSpan, sIdx: number) => {
            Span(sp.text)
              .fontWeight(sp.kind === 'bold' ? FontWeight.Bold : FontWeight.Normal)
              .fontFamily(sp.kind === 'code' ? 'monospace' : 'sans-serif')
              .fontColor(sp.kind === 'code' ? this.palette().primary : this.palette().textSecondary)
          }, (sp: InlineTextSpan, sIdx: number) => `q_${sIdx}_${sp.kind}_${sp.text.length}`)
        }
        .width('100%')
        .fontSize(13)
        .lineHeight(19)
      }
      .width('100%')
      .padding({ left: 10, right: 10, top: 6, bottom: 6 })
      .backgroundColor(this.palette().bgInput)
      .border({ width: { left: 3 }, color: this.palette().primary })
      .borderRadius(6)
      .alignItems(HorizontalAlign.Start)
    } else if (blk.kind === 'list') {
      Row({ space: 6 }) {
        Text(blk.lang !== '' ? blk.lang : '•')
          .fontSize(13)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.palette().primary)
          .lineHeight(20)
        Text() {
          ForEach(blk.spans, (sp: InlineTextSpan, sIdx: number) => {
            Span(sp.text)
              .fontWeight(sp.kind === 'bold' ? FontWeight.Bold : FontWeight.Normal)
              .fontFamily(sp.kind === 'code' ? 'monospace' : 'sans-serif')
              .fontSize(sp.kind === 'code' ? 13 : 14)
              .fontColor(sp.kind === 'code' ? this.palette().primary : this.palette().textPrimary)
          }, (sp: InlineTextSpan, sIdx: number) => `l_${sIdx}_${sp.kind}_${sp.text.length}`)
        }
        .layoutWeight(1)
        .fontSize(14)
        .lineHeight(20)
      }
      .width('100%')
      .padding({ left: 2 })
      .alignItems(VerticalAlign.Top)
    } else {
      Text() {
        ForEach(blk.spans, (sp: InlineTextSpan, sIdx: number) => {
          Span(sp.text)
            .fontWeight(sp.kind === 'bold' ? FontWeight.Bold : FontWeight.Normal)
            .fontFamily(sp.kind === 'code' ? 'monospace' : 'sans-serif')
            .fontSize(sp.kind === 'code' ? 13 : 14)
            .fontColor(sp.kind === 'code' ? this.palette().primary : this.palette().textPrimary)
        }, (sp: InlineTextSpan, sIdx: number) => `p_${sIdx}_${sp.kind}_${sp.text.length}`)
      }
      .width('100%')
      .fontSize(14)
      .lineHeight(20)
    }
  }

  build() {
    Column() {
      // Header
      Row({ space: 8 }) {
        Column({ space: 2 }) {
          Text('AI 运维 Agent')
            .fontSize(20)
            .fontWeight(FontWeight.Bold)
            .fontColor(this.palette().textPrimary)
          Text(`${this.activeModelName} · ${this.runModeLabel}`)
            .fontSize(12)
            .fontColor(this.palette().textSecondary)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)

        Button('模型配置')
          .height(34)
          .fontSize(12)
          .backgroundColor(this.palette().primaryLight)
          .fontColor(this.palette().primary)
          .onClick(() => {
            router.pushUrl({ url: Routes.MODEL_CONFIG });
          })
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 14, bottom: 10 })
      .backgroundColor(this.palette().bgCard)
      .border({ width: { bottom: 0.5 }, color: this.palette().border })

      if (isWideScreen(this.currentBreakpoint)) {
        // Tablet Master-Detail Layout
        Row() {
          Column({ space: 8 }) {
            Button('+ 开启新会话')
              .width('100%')
              .height(36)
              .fontSize(12)
              .backgroundColor(this.palette().primary)
              .fontColor(Color.White)
              .onClick(() => {
                this.createNewSession();
              })

            List({ space: 6 }) {
              ForEach(this.sessions, (sess: ChatSessionSummary) => {
                ListItem() {
                  Row({ space: 6 }) {
                    Column({ space: 2 }) {
                      Text(sess.title)
                        .fontSize(13)
                        .fontWeight(this.currentSessionId === sess.sessionId ? FontWeight.Bold : FontWeight.Medium)
                        .fontColor(this.currentSessionId === sess.sessionId ? this.palette().primary : this.palette().textPrimary)
                        .maxLines(1)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                      Text(`${sess.messageCount} 条消息`)
                        .fontSize(11)
                        .fontColor(this.palette().textMuted)
                    }
                    .alignItems(HorizontalAlign.Start)
                    .layoutWeight(1)
                    .onClick(() => {
                      this.currentSessionId = sess.sessionId;
                      this.loadState();
                    })

                    Text('···')
                      .fontSize(14)
                      .fontWeight(FontWeight.Bold)
                      .fontColor(this.palette().textSecondary)
                      .padding({ left: 8, right: 8, top: 4, bottom: 4 })
                      .borderRadius(8)
                      .bindMenu(this.sessionMenuItems(sess))
                  }
                  .width('100%')
                  .padding(10)
                  .borderRadius(10)
                  .backgroundColor(this.currentSessionId === sess.sessionId ? this.palette().primaryLight : this.palette().bgInput)
                }
              }, (sess: ChatSessionSummary) => `${sess.sessionId}_${sess.messageCount}`)
            }
            .width('100%')
            .layoutWeight(1)
          }
          .width(220)
          .height('100%')
          .padding(12)
          .backgroundColor(this.palette().bgCard)
          .border({ width: { right: 0.5 }, color: this.palette().border })

          Column() {
            this.ChatWorkspacePane()
          }
          .layoutWeight(1)
          .height('100%')
        }
        .layoutWeight(1)
        .width('100%')
      } else {
        // Phone Top Session Pills + Action Menu + Chat Workspace
        Row({ space: 8 }) {
          Scroll() {
            Row({ space: 8 }) {
              Text('+ 新会话')
                .fontSize(12)
                .fontWeight(FontWeight.Bold)
                .padding({ left: 10, right: 10, top: 5, bottom: 5 })
                .borderRadius(14)
                .backgroundColor(this.palette().primaryLight)
                .fontColor(this.palette().primary)
                .onClick(() => {
                  this.createNewSession();
                })

              ForEach(this.sessions, (sess: ChatSessionSummary) => {
                Text(`${sess.title} (${sess.messageCount})`)
                  .fontSize(12)
                  .padding({ left: 12, right: 12, top: 5, bottom: 5 })
                  .borderRadius(14)
                  .backgroundColor(this.currentSessionId === sess.sessionId ? this.palette().primary : this.palette().bgCard)
                  .fontColor(this.currentSessionId === sess.sessionId ? Color.White : this.palette().textSecondary)
                  .onClick(() => {
                    this.currentSessionId = sess.sessionId;
                    this.loadState();
                  })
              }, (sess: ChatSessionSummary) => `${sess.sessionId}_${sess.messageCount}`)
            }
          }
          .scrollable(ScrollDirection.Horizontal)
          .scrollBar(BarState.Off)
          .align(Alignment.Start)
          .layoutWeight(1)

          Text('···')
            .fontSize(13)
            .fontWeight(FontWeight.Bold)
            .padding({ left: 10, right: 10, top: 5, bottom: 5 })
            .borderRadius(14)
            .backgroundColor(this.palette().bgCard)
            .border({ width: 0.5, color: this.palette().border })
            .fontColor(this.palette().textSecondary)
            .bindMenu(this.sessionMenuItems(this.activeSessionSummary()))
        }
        .padding({ left: 14, right: 14, top: 8, bottom: 4 })
        .width('100%')

        this.ChatWorkspacePane()
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.palette().bgPage)
  }

  @Builder
  ChatWorkspacePane() {
    Column() {
      if (this.renderedMessages.length === 0 && !this.isSending) {
        Column() {
          EmptyStateView({
            title: '当前会话暂无消息',
            subtitle: '在下方输入问题或点击快捷提示即可开始对话'
          })
        }
        .layoutWeight(1)
        .width('100%')
        .justifyContent(FlexAlign.Center)
        .padding(14)
      } else {
        List({ space: 10, scroller: this.scroller }) {
          ForEach(this.renderedMessages, (rendered: RenderedChatMessage) => {
            ListItem() {
              Column({ space: 8 }) {
                Row({ space: 8 }) {
                  Text(rendered.msg.role === 'user' ? '我' : 'OpsPocket Agent')
                    .fontSize(11)
                    .fontWeight(FontWeight.Bold)
                    .fontColor(rendered.msg.role === 'user' ? this.palette().primary : AppColors.CYAN)
                  Blank()
                  if (rendered.msg.role === 'assistant') {
                    Text('复制')
                      .fontSize(10)
                      .padding({ left: 6, right: 6, top: 2, bottom: 2 })
                      .borderRadius(6)
                      .backgroundColor(this.palette().bgInput)
                      .fontColor(this.palette().textSecondary)
                      .onClick(() => {
                        copyToClipboard(rendered.msg.content, '已复制 Agent 回复');
                      })
                  }
                  Text(formatShortTime(rendered.msg.createdAt))
                    .fontSize(10)
                    .fontColor(this.palette().textMuted)
                }
                .width('100%')

                if (rendered.msg.role === 'assistant' && (rendered.msg.reasoningText ?? '') !== '') {
                  Column({ space: 6 }) {
                    Row({ space: 6 }) {
                      Text('深度思考')
                        .fontSize(10)
                        .fontWeight(FontWeight.Bold)
                        .padding({ left: 6, right: 6, top: 2, bottom: 2 })
                        .borderRadius(4)
                        .backgroundColor(this.palette().primaryLight)
                        .fontColor(this.palette().primary)
                      Text(`${(rendered.msg.reasoningText ?? '').length} 字`)
                        .fontSize(11)
                        .fontColor(this.palette().textMuted)
                      Blank()
                      Text(this.isReasoningExpanded(`r_${rendered.msg.id}`) ? '收起 ▲' : '展开 ▼')
                        .fontSize(10)
                        .fontColor(this.palette().primary)
                    }
                    .width('100%')

                    if (this.isReasoningExpanded(`r_${rendered.msg.id}`)) {
                      Text(rendered.msg.reasoningText ?? '')
                        .width('100%')
                        .fontSize(12)
                        .lineHeight(18)
                        .fontColor(this.palette().textSecondary)
                    }
                  }
                  .width('100%')
                  .padding(8)
                  .backgroundColor(this.palette().bgInput)
                  .borderRadius(8)
                  .alignItems(HorizontalAlign.Start)
                  .onClick(() => {
                    this.toggleReasoningExpanded(`r_${rendered.msg.id}`);
                  })
                }

                ForEach(rendered.toolCalls, (tc: ToolCallRecord, idx: number) => {
                  Column({ space: 4 }) {
                    Row({ space: 6 }) {
                      Text('TOOL')
                        .fontSize(10)
                        .fontWeight(FontWeight.Bold)
                        .padding({ left: 6, right: 6, top: 2, bottom: 2 })
                        .borderRadius(4)
                        .backgroundColor(tc.success ? this.palette().successBg : this.palette().dangerBg)
                        .fontColor(tc.success ? AppColors.SUCCESS : AppColors.DANGER)
                      Text(`${tc.toolName}(${tc.argsSummary})`)
                        .fontSize(11)
                        .fontFamily('monospace')
                        .fontColor(this.palette().textPrimary)
                        .layoutWeight(1)
                        .maxLines(1)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                      Text(this.isToolExpanded(`${rendered.msg.id}_tc_${idx}`) ? '收起 ▲' : '详情 ▼')
                        .fontSize(10)
                        .fontColor(this.palette().primary)
                    }
                    if (this.isToolExpanded(`${rendered.msg.id}_tc_${idx}`)) {
                      Text(tc.resultSummary)
                        .fontSize(11)
                        .fontFamily('monospace')
                        .fontColor(this.palette().textSecondary)
                    }
                  }
                  .width('100%')
                  .padding(8)
                  .backgroundColor(this.palette().bgInput)
                  .borderRadius(8)
                  .alignItems(HorizontalAlign.Start)
                  .onClick(() => {
                    this.toggleToolExpanded(`${rendered.msg.id}_tc_${idx}`);
                  })
                }, (tc: ToolCallRecord, idx: number) => `${rendered.msg.id}_tc_${idx}`)

                ForEach(rendered.contentBlocks, (blk: ContentBlock, bIdx: number) => {
                  this.MarkdownBlockView(blk)
                }, (blk: ContentBlock, bIdx: number) => `${rendered.msg.id}_blk_${bIdx}_${blk.kind}`)

                if (rendered.msg.suggestedCommand !== '') {
                  Column({ space: 6 }) {
                    Text(rendered.msg.suggestedCommand)
                      .width('100%')
                      .padding(10)
                      .fontSize(12)
                      .fontFamily('monospace')
                      .fontColor(AppColors.TEXT_TERMINAL_CYAN)
                      .backgroundColor(AppColors.BG_TERMINAL)
                      .borderRadius(8)

                    Row({ space: 8 }) {
                      Button('复制命令')
                        .height(30)
                        .fontSize(11)
                        .backgroundColor(this.palette().bgInput)
                        .fontColor(this.palette().textPrimary)
                        .onClick(() => {
                          copyToClipboard(rendered.msg.suggestedCommand, '命令已复制');
                        })
                      Button('带入终端执行')
                        .height(30)
                        .fontSize(11)
                        .backgroundColor(this.palette().primaryLight)
                        .fontColor(this.palette().primary)
                        .onClick(() => {
                          this.launchCommandToTerminal(rendered.msg.suggestedCommand);
                        })
                    }
                  }
                  .width('100%')
                  .alignItems(HorizontalAlign.Start)
                }
              }
              .width('100%')
              .padding(12)
              .backgroundColor(rendered.msg.role === 'user' ? this.palette().userBubbleBg : this.palette().bgCard)
              .borderRadius(12)
              .shadow(getCardShadow(this.isDark))
              .alignItems(HorizontalAlign.Start)
            }
          }, (rendered: RenderedChatMessage) => `${rendered.msg.id}_${rendered.msg.createdAt}`)

          if (this.isSending) {
            ListItem() {
              Column({ space: 8 }) {
                Row({ space: 8 }) {
                  Text('OpsPocket Agent')
                    .fontSize(11)
                    .fontWeight(FontWeight.Bold)
                    .fontColor(AppColors.CYAN)
                  LoadingProgress()
                    .width(14)
                    .height(14)
                    .color(this.palette().primary)
                  Text(this.activeToolHint !== ''
                    ? this.activeToolHint
                    : (this.streamingReasoning !== '' && this.streamingContent === '' ? '深度推理中...' : '实时生成中...'))
                    .fontSize(11)
                    .fontColor(this.palette().textMuted)
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                    .layoutWeight(1)
                }
                .width('100%')

                if (this.streamingReasoning !== '') {
                  Column({ space: 6 }) {
                    Row({ space: 6 }) {
                      Text('深度思考')
                        .fontSize(10)
                        .fontWeight(FontWeight.Bold)
                        .padding({ left: 6, right: 6, top: 2, bottom: 2 })
                        .borderRadius(4)
                        .backgroundColor(this.palette().primaryLight)
                        .fontColor(this.palette().primary)
                      Text(`${this.streamingReasoning.length} 字`)
                        .fontSize(11)
                        .fontColor(this.palette().textMuted)
                      Blank()
                      Text(this.streamingReasoningExpanded ? '收起 ▲' : '展开 ▼')
                        .fontSize(10)
                        .fontColor(this.palette().primary)
                    }
                    .width('100%')

                    if (this.streamingReasoningExpanded) {
                      Text(this.streamingReasoning)
                        .width('100%')
                        .fontSize(12)
                        .lineHeight(18)
                        .fontColor(this.palette().textSecondary)
                    }
                  }
                  .width('100%')
                  .padding(8)
                  .backgroundColor(this.palette().bgInput)
                  .borderRadius(8)
                  .alignItems(HorizontalAlign.Start)
                  .onClick(() => {
                    this.streamingReasoningExpanded = !this.streamingReasoningExpanded;
                  })
                }

                ForEach(this.streamingToolCalls, (tc: ToolCallRecord, idx: number) => {
                  Row({ space: 6 }) {
                    Text('TOOL')
                      .fontSize(10)
                      .fontWeight(FontWeight.Bold)
                      .padding({ left: 6, right: 6, top: 2, bottom: 2 })
                      .borderRadius(4)
                      .backgroundColor(tc.success ? this.palette().successBg : this.palette().dangerBg)
                      .fontColor(tc.success ? AppColors.SUCCESS : AppColors.DANGER)
                    Text(`${tc.toolName}(${tc.argsSummary})`)
                      .fontSize(11)
                      .fontFamily('monospace')
                      .fontColor(this.palette().textPrimary)
                      .layoutWeight(1)
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                  }
                  .width('100%')
                  .padding(8)
                  .backgroundColor(this.palette().bgInput)
                  .borderRadius(8)
                }, (tc: ToolCallRecord, idx: number) => `live_tc_${idx}_${tc.toolName}`)

                if (this.streamingBlocks.length > 0) {
                  ForEach(this.streamingBlocks, (blk: ContentBlock, bIdx: number) => {
                    this.MarkdownBlockView(blk)
                  }, (blk: ContentBlock, bIdx: number) => `live_blk_${bIdx}_${blk.kind}_${blk.text.length}`)
                } else if (this.streamingReasoning === '') {
                  Text(this.activeToolHint !== '' ? '正在执行端侧诊断工具，请稍候...' : '正在等待模型响应...')
                    .fontSize(13)
                    .fontColor(this.palette().textMuted)
                }
              }
              .width('100%')
              .padding(12)
              .backgroundColor(this.palette().bgCard)
              .borderRadius(12)
              .border({ width: 1, color: this.palette().primaryLight })
              .shadow(getCardShadow(this.isDark))
              .alignItems(HorizontalAlign.Start)
            }
          }
        }
        .layoutWeight(1)
        .padding({ left: 14, right: 14, top: 4, bottom: 8 })
      }

      if (this.lastError !== '') {
        Row({ space: 8 }) {
          Text(this.lastError)
            .layoutWeight(1)
            .fontSize(12)
            .fontColor(AppColors.DANGER)
          Button('重试')
            .height(30)
            .fontSize(12)
            .backgroundColor(AppColors.DANGER)
            .fontColor(Color.White)
            .onClick(() => {
              this.sendPrompt(this.lastFailedPrompt, true);
            })
        }
        .width('100%')
        .padding({ left: 14, right: 14, top: 8, bottom: 8 })
        .backgroundColor(this.palette().dangerBg)
      }

      Column({ space: 0 }) {
        Scroll() {
          Row({ space: 6 }) {
            ForEach(this.quickPrompts, (qp: QuickPromptItem) => {
              Text(qp.label)
                .fontSize(11)
                .padding({ left: 10, right: 10, top: 5, bottom: 5 })
                .borderRadius(12)
                .backgroundColor(this.palette().bgInput)
                .fontColor(this.palette().textSecondary)
                .onClick(() => {
                  this.inputText = qp.prompt;
                })
            }, (qp: QuickPromptItem) => qp.label)
          }
          .padding({ left: 12, right: 12, top: 8, bottom: 4 })
        }
        .scrollable(ScrollDirection.Horizontal)
        .scrollBar(BarState.Off)
        .align(Alignment.Start)
        .width('100%')

        Row({ space: 8 }) {
          TextInput({ placeholder: '问 Agent：查主机、DNS/TLS 诊断、分析报错...', text: this.inputText })
            .layoutWeight(1)
            .height(40)
            .fontColor(this.palette().textPrimary)
            .placeholderColor(this.palette().textMuted)
            .backgroundColor(this.palette().bgInput)
            .onChange((val: string) => {
              this.inputText = val;
            })
            .onSubmit(() => {
              this.sendPrompt();
            })

          if (this.isSending) {
            Button('停止')
              .height(40)
              .fontSize(13)
              .backgroundColor(AppColors.DANGER)
              .fontColor(Color.White)
              .onClick(() => {
                this.stopActiveGeneration();
              })
          } else {
            Button('发送')
              .height(40)
              .fontSize(13)
              .enabled(this.inputText.trim() !== '')
              .backgroundColor(this.palette().primary)
              .fontColor(Color.White)
              .onClick(() => {
                this.sendPrompt();
              })
          }
        }
        .width('100%')
        .padding({ left: 12, right: 12, top: 6, bottom: 10 })
      }
      .width('100%')
      .backgroundColor(this.palette().bgCard)
      .border({ width: { top: 0.5 }, color: this.palette().border })
    }
    .width('100%')
    .layoutWeight(1)
  }
}
