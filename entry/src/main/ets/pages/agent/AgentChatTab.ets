import { router } from '@kit.ArkUI';
import { isWideScreen } from '../../common/BreakpointSystem';
import { AppColors, Routes, TerminalRouteParams } from '../../common/Constants';
import { ThemePalette, getCardShadow, getPalette } from '../../common/ThemeManager';
import { copyToClipboard, formatShortTime, isDangerousCommand, showToast } from '../../common/Utils';
import { ChatDao } from '../../database/ChatDao';
import { PrefsHelper } from '../../database/PrefsHelper';
import {
  ChatMessageItem,
  ChatSessionSummary,
  ModelProfileItem,
  ToolCallRecord,
  isLocalApiEndpoint
} from '../../model/AgentModel';
import { AgentReply, AgentService } from '../../services/AgentService';
import { DangerCommandDialog } from '../../components/EditConfirmDialog';

interface ContentBlock {
  isCode: boolean;
  text: string;
}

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
  @State messages: ChatMessageItem[] = [];
  @State expandedToolKeys: string[] = [];
  @State inputText: string = '';
  @State isSending: boolean = false;
  @State lastError: string = '';
  @State lastFailedPrompt: string = '';
  @State activeModelName: string = '未选择模型';
  @State runModeLabel: string = '离线模式';

  private scroller: Scroller = new Scroller();
  private dangerDialog: CustomDialogController | null = null;
  private readonly quickPrompts: QuickPromptItem[] = [
    { label: '查主机与沙箱', prompt: '帮我查看当前有哪些主机和沙箱' },
    { label: '未解决故障', prompt: '有哪些未解决的排查中故障？' },
    { label: '探测端口', prompt: '帮我探测 10.0.2.2:8765 端口连通性' },
    { label: '排查 502 / 磁盘', prompt: '分析一下 Nginx 502 和磁盘 98% 怎么排查' },
    { label: '归档排错日志', prompt: '把刚才的问题归档到排错日志' }
  ];

  aboutToAppear(): void {
    this.loadState();
  }

  onTickChanged(): void {
    this.loadState();
  }

  private palette(): ThemePalette {
    return getPalette(this.isDark);
  }

  async loadState(): Promise<void> {
    try {
      const prefs: PrefsHelper = PrefsHelper.getInstance();
      const model: ModelProfileItem | null = await prefs.getActiveModel();
      const mode: string = await prefs.getRunMode();
      if (model !== null) {
        this.activeModelName = model.modelName.trim() !== ''
          ? `${model.name} · ${model.modelName}`
          : `${model.name} (待选模型)`;
      } else {
        this.activeModelName = '未配置模型接口';
      }
      const hasAuth: boolean = model !== null && (model.apiKey.trim() !== '' || isLocalApiEndpoint(model.baseUrl));
      this.runModeLabel = (mode === 'live' && model !== null && model.baseUrl.trim() !== '' && model.modelName.trim() !== '' && hasAuth)
        ? '云端模式'
        : '离线模式';
      this.sessions = await ChatDao.listSessions();
      this.messages = await ChatDao.queryMessages(this.currentSessionId, 120);
      setTimeout(() => {
        this.scroller.scrollEdge(Edge.Bottom);
      }, 50);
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
      content: `已开启新会话「${newId}」。支持多轮上下文追问、本地主机/排错/端口探测工具调用与一键命令执行。`,
      toolCallsJson: '[]',
      suggestedCommand: '',
      createdAt: Date.now()
    });
    await this.loadState();
    showToast(`已切换到 ${newId}`);
  }

  private async deleteSession(sid: string): Promise<void> {
    if (sid === 'default') {
      return;
    }
    await ChatDao.clearSession(sid);
    if (this.currentSessionId === sid) {
      this.currentSessionId = 'default';
    }
    await this.loadState();
    showToast(`已删除 ${sid}`);
  }

  private parseToolCalls(raw: string): ToolCallRecord[] {
    if (raw === '' || raw === '[]') {
      return [];
    }
    try {
      const list: ToolCallRecord[] = JSON.parse(raw) as ToolCallRecord[];
      return Array.isArray(list) ? list : [];
    } catch (_err) {
      return [];
    }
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

  private splitContentBlocks(raw: string): ContentBlock[] {
    const blocks: ContentBlock[] = [];
    const fenceRegex: RegExp = /```(?:[a-zA-Z0-9_-]+)?\s*\n([\s\S]*?)```/g;
    let lastIndex: number = 0;
    let match: RegExpExecArray | null = fenceRegex.exec(raw);
    while (match !== null) {
      if (match.index > lastIndex) {
        const prose: string = raw.substring(lastIndex, match.index).trim();
        if (prose !== '') {
          blocks.push({ isCode: false, text: prose });
        }
      }
      const codeBody: string = match[1].trim();
      if (codeBody !== '') {
        blocks.push({ isCode: true, text: codeBody });
      }
      lastIndex = match.index + match[0].length;
      match = fenceRegex.exec(raw);
    }
    if (lastIndex < raw.length) {
      const tailProse: string = raw.substring(lastIndex).trim();
      if (tailProse !== '') {
        blocks.push({ isCode: false, text: tailProse });
      }
    }
    if (blocks.length === 0) {
      blocks.push({ isCode: false, text: raw });
    }
    return blocks;
  }

  private async sendPrompt(textOverride?: string): Promise<void> {
    const prompt: string = (textOverride !== undefined ? textOverride : this.inputText).trim();
    if (prompt === '' || this.isSending) {
      return;
    }
    this.isSending = true;
    this.lastError = '';
    this.lastFailedPrompt = prompt;
    if (textOverride === undefined) {
      this.inputText = '';
    }

    const prevHistory: ChatMessageItem[] = await ChatDao.getRecentMessages(this.currentSessionId, 10);
    const userMsg: ChatMessageItem = {
      id: 0,
      sessionId: this.currentSessionId,
      role: 'user',
      content: prompt,
      toolCallsJson: '[]',
      suggestedCommand: '',
      createdAt: Date.now()
    };
    await ChatDao.insert(userMsg);
    this.messages = await ChatDao.queryMessages(this.currentSessionId, 120);
    setTimeout(() => {
      this.scroller.scrollEdge(Edge.Bottom);
    }, 40);

    const reply: AgentReply = await AgentService.askAgent(prompt, '', prevHistory);
    this.isSending = false;
    if (!reply.ok) {
      this.lastError = reply.errorMessage;
      return;
    }

    const aiMsg: ChatMessageItem = {
      id: 0,
      sessionId: this.currentSessionId,
      role: 'assistant',
      content: reply.content,
      toolCallsJson: JSON.stringify(reply.toolCalls),
      suggestedCommand: reply.suggestedCommand,
      createdAt: Date.now()
    };
    await ChatDao.insert(aiMsg);
    this.sessions = await ChatDao.listSessions();
    this.messages = await ChatDao.queryMessages(this.currentSessionId, 120);
    setTimeout(() => {
      this.scroller.scrollEdge(Edge.Bottom);
    }, 40);
  }

  private launchCommandToTerminal(cmd: string): void {
    const danger: string = isDangerousCommand(cmd);
    if (danger !== '') {
      this.dangerDialog = new CustomDialogController({
        builder: DangerCommandDialog({
          commandText: cmd,
          reason: danger,
          onConfirmExecute: () => {
            const routeParams: TerminalRouteParams = { initialCommand: cmd };
            router.pushUrl({
              url: Routes.TERMINAL,
              params: routeParams
            });
          }
        }),
        autoCancel: true
      });
      this.dangerDialog.open();
      return;
    }
    const routeParams: TerminalRouteParams = { initialCommand: cmd };
    router.pushUrl({
      url: Routes.TERMINAL,
      params: routeParams
    });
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

        Button('模型/网关')
          .height(34)
          .fontSize(12)
          .backgroundColor(this.palette().primaryLight)
          .fontColor(this.palette().primary)
          .onClick(() => {
            router.pushUrl({ url: Routes.MODEL_CONFIG });
          })

        Button('清空')
          .height(34)
          .fontSize(12)
          .backgroundColor(this.palette().bgInput)
          .fontColor(this.palette().textSecondary)
          .onClick(async () => {
            await ChatDao.clearSession(this.currentSessionId);
            await ChatDao.insert({
              id: 0,
              sessionId: this.currentSessionId,
              role: 'assistant',
              content: '当前会话已清空。请告诉我你想排查的服务器故障或需要的运维操作。',
              toolCallsJson: '[]',
              suggestedCommand: '',
              createdAt: Date.now()
            });
            await this.loadState();
            showToast('对话记录已清空');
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

                    if (sess.sessionId !== 'default') {
                      Text('×')
                        .fontSize(14)
                        .fontColor(AppColors.DANGER)
                        .padding({ left: 6, right: 4 })
                        .onClick(() => {
                          this.deleteSession(sess.sessionId);
                        })
                    }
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
        // Phone Top Session Pills + Chat Workspace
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
              Row({ space: 4 }) {
                Text(`${sess.title} (${sess.messageCount})`)
                  .fontSize(12)
                  .fontColor(this.currentSessionId === sess.sessionId ? Color.White : this.palette().textSecondary)
                  .onClick(() => {
                    this.currentSessionId = sess.sessionId;
                    this.loadState();
                  })
                if (sess.sessionId !== 'default') {
                  Text('×')
                    .fontSize(13)
                    .padding({ left: 4, right: 2 })
                    .fontColor(this.currentSessionId === sess.sessionId ? Color.White : AppColors.DANGER)
                    .onClick(() => {
                      this.deleteSession(sess.sessionId);
                    })
                }
              }
              .padding({ left: 10, right: 10, top: 5, bottom: 5 })
              .borderRadius(14)
              .backgroundColor(this.currentSessionId === sess.sessionId ? this.palette().primary : this.palette().bgCard)
            }, (sess: ChatSessionSummary) => `${sess.sessionId}_${sess.messageCount}`)
          }
          .padding({ left: 14, right: 14, top: 8, bottom: 4 })
        }
        .scrollable(ScrollDirection.Horizontal)
        .scrollBar(BarState.Off)
        .align(Alignment.Start)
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
      List({ space: 10, scroller: this.scroller }) {
        ForEach(this.messages, (msg: ChatMessageItem) => {
          ListItem() {
            Column({ space: 8 }) {
              Row({ space: 8 }) {
                Text(msg.role === 'user' ? '我' : 'OpsPocket Agent')
                  .fontSize(11)
                  .fontWeight(FontWeight.Bold)
                  .fontColor(msg.role === 'user' ? this.palette().primary : AppColors.CYAN)
                Blank()
                if (msg.role === 'assistant') {
                  Text('复制')
                    .fontSize(10)
                    .padding({ left: 6, right: 6, top: 2, bottom: 2 })
                    .borderRadius(6)
                    .backgroundColor(this.palette().bgInput)
                    .fontColor(this.palette().textSecondary)
                    .onClick(() => {
                      copyToClipboard(msg.content, '已复制 Agent 回复');
                    })
                }
                Text(formatShortTime(msg.createdAt))
                  .fontSize(10)
                  .fontColor(this.palette().textMuted)
              }
              .width('100%')

              ForEach(this.parseToolCalls(msg.toolCallsJson), (tc: ToolCallRecord, idx: number) => {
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
                    Text(this.isToolExpanded(`${msg.id}_tc_${idx}`) ? '收起 ▲' : '详情 ▼')
                      .fontSize(10)
                      .fontColor(this.palette().primary)
                  }
                  if (this.isToolExpanded(`${msg.id}_tc_${idx}`)) {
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
                  this.toggleToolExpanded(`${msg.id}_tc_${idx}`);
                })
              }, (tc: ToolCallRecord, idx: number) => `${msg.id}_tc_${idx}`)

              ForEach(this.splitContentBlocks(msg.content), (blk: ContentBlock, bIdx: number) => {
                if (blk.isCode) {
                  Column({ space: 4 }) {
                    Text(blk.text)
                      .width('100%')
                      .fontSize(12)
                      .fontFamily('monospace')
                      .fontColor(AppColors.TEXT_TERMINAL_GREEN)
                    Text('点击复制代码片段')
                      .fontSize(10)
                      .fontColor(AppColors.TEXT_MUTED)
                  }
                  .width('100%')
                  .padding(10)
                  .backgroundColor(AppColors.BG_TERMINAL)
                  .borderRadius(8)
                  .alignItems(HorizontalAlign.Start)
                  .onClick(() => {
                    copyToClipboard(blk.text, '已复制代码片段');
                  })
                } else {
                  Text(blk.text)
                    .width('100%')
                    .fontSize(14)
                    .lineHeight(20)
                    .fontColor(this.palette().textPrimary)
                }
              }, (blk: ContentBlock, bIdx: number) => `${msg.id}_blk_${bIdx}`)

              if (msg.suggestedCommand !== '') {
                Column({ space: 6 }) {
                  Text(msg.suggestedCommand)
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
                        copyToClipboard(msg.suggestedCommand, '命令已复制');
                      })
                    Button('带入终端执行')
                      .height(30)
                      .fontSize(11)
                      .backgroundColor(this.palette().primaryLight)
                      .fontColor(this.palette().primary)
                      .onClick(() => {
                        this.launchCommandToTerminal(msg.suggestedCommand);
                      })
                  }
                }
                .width('100%')
                .alignItems(HorizontalAlign.Start)
              }
            }
            .width('100%')
            .padding(12)
            .backgroundColor(msg.role === 'user' ? this.palette().userBubbleBg : this.palette().bgCard)
            .borderRadius(12)
            .shadow(getCardShadow(this.isDark))
            .alignItems(HorizontalAlign.Start)
          }
        }, (msg: ChatMessageItem) => `${msg.id}_${msg.createdAt}`)
      }
      .layoutWeight(1)
      .padding({ left: 14, right: 14, top: 4, bottom: 8 })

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
              this.sendPrompt(this.lastFailedPrompt);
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
          TextInput({ placeholder: '问 Agent：查主机、分析报错、生成命令...', text: this.inputText })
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
            LoadingProgress().width(28).height(28).color(this.palette().primary)
          }

          Button(this.isSending ? '思考中' : '发送')
            .height(40)
            .fontSize(13)
            .enabled(!this.isSending && this.inputText.trim() !== '')
            .backgroundColor(this.palette().primary)
            .fontColor(Color.White)
            .onClick(() => {
              this.sendPrompt();
            })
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
