import { router } from '@kit.ArkUI';
import { AppColors, Routes, TerminalRouteParams } from '../../common/Constants';
import { copyToClipboard, formatShortTime, isDangerousCommand, showToast } from '../../common/Utils';
import { ChatDao } from '../../database/ChatDao';
import { PrefsHelper } from '../../database/PrefsHelper';
import { ChatMessageItem, ModelProfileItem, ToolCallRecord } from '../../model/AgentModel';
import { AgentReply, AgentService } from '../../services/AgentService';
import { DangerCommandDialog } from '../../components/EditConfirmDialog';

@Component
export struct AgentChatTab {
  @Prop @Watch('onTickChanged') refreshTick: number = 0;

  @State messages: ChatMessageItem[] = [];
  @State inputText: string = '';
  @State isSending: boolean = false;
  @State lastError: string = '';
  @State lastFailedPrompt: string = '';
  @State activeModelName: string = 'DeepSeek-V3';
  @State runModeLabel: string = '离线演示引擎';

  private scroller: Scroller = new Scroller();
  private dangerDialog: CustomDialogController | null = null;
  private readonly quickPrompts: string[] = [
    '帮我查看当前有哪些主机和沙箱',
    '分析一下 Nginx 502 和磁盘 98% 怎么排查',
    '帮我查一下端口占用的命令',
    '把刚才的问题记录到排错日志'
  ];

  aboutToAppear(): void {
    this.loadState();
  }

  onTickChanged(): void {
    this.loadState();
  }

  async loadState(): Promise<void> {
    const prefs: PrefsHelper = PrefsHelper.getInstance();
    const model: ModelProfileItem | null = await prefs.getActiveModel();
    const mode: string = await prefs.getRunMode();
    if (model !== null) {
      this.activeModelName = model.name;
    }
    this.runModeLabel = (mode === 'live' && model !== null && model.apiKey.trim() !== '')
      ? '云端 Tool Calling'
      : '离线演示引擎';
    this.messages = await ChatDao.queryMessages('default', 100);
    setTimeout(() => {
      this.scroller.scrollEdge(Edge.Bottom);
    }, 50);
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

    const userMsg: ChatMessageItem = {
      id: 0,
      sessionId: 'default',
      role: 'user',
      content: prompt,
      toolCallsJson: '[]',
      suggestedCommand: '',
      createdAt: Date.now()
    };
    await ChatDao.insert(userMsg);
    this.messages = await ChatDao.queryMessages('default', 100);
    setTimeout(() => {
      this.scroller.scrollEdge(Edge.Bottom);
    }, 40);

    const reply: AgentReply = await AgentService.askAgent(prompt);
    this.isSending = false;
    if (!reply.ok) {
      this.lastError = reply.errorMessage;
      return;
    }

    const aiMsg: ChatMessageItem = {
      id: 0,
      sessionId: 'default',
      role: 'assistant',
      content: reply.content,
      toolCallsJson: JSON.stringify(reply.toolCalls),
      suggestedCommand: reply.suggestedCommand,
      createdAt: Date.now()
    };
    await ChatDao.insert(aiMsg);
    this.messages = await ChatDao.queryMessages('default', 100);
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
            .fontColor(AppColors.TEXT_PRIMARY)
          Text(`${this.activeModelName} · ${this.runModeLabel}`)
            .fontSize(12)
            .fontColor(AppColors.PRIMARY)
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)

        Button('模型/网关')
          .height(34)
          .fontSize(12)
          .backgroundColor(AppColors.PRIMARY_LIGHT)
          .fontColor(AppColors.PRIMARY)
          .onClick(() => {
            router.pushUrl({ url: Routes.MODEL_CONFIG });
          })

        Button('清空')
          .height(34)
          .fontSize(12)
          .backgroundColor(AppColors.BG_PAGE)
          .fontColor(AppColors.TEXT_SECONDARY)
          .onClick(async () => {
            await ChatDao.clearSession('default');
            await ChatDao.insert({
              id: 0,
              sessionId: 'default',
              role: 'assistant',
              content: '会话已重置。请告诉我你想排查的服务器故障或需要的运维操作。',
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
      .backgroundColor(AppColors.BG_CARD)

      // Quick Prompts
      Scroll() {
        Row({ space: 8 }) {
          ForEach(this.quickPrompts, (qp: string) => {
            Text(qp)
              .fontSize(12)
              .padding({ left: 10, right: 10, top: 6, bottom: 6 })
              .borderRadius(14)
              .backgroundColor(AppColors.BG_CARD)
              .fontColor(AppColors.TEXT_SECONDARY)
              .onClick(() => {
                this.sendPrompt(qp);
              })
          }, (qp: string) => qp)
        }
        .padding({ left: 14, right: 14, top: 8, bottom: 6 })
      }
      .scrollable(ScrollDirection.Horizontal)
      .scrollBar(BarState.Off)
      .width('100%')

      // Message Stream
      List({ space: 10, scroller: this.scroller }) {
        ForEach(this.messages, (msg: ChatMessageItem) => {
          ListItem() {
            Column({ space: 6 }) {
              Row() {
                Text(msg.role === 'user' ? '我' : 'OpsPocket Agent')
                  .fontSize(11)
                  .fontWeight(FontWeight.Bold)
                  .fontColor(msg.role === 'user' ? AppColors.PRIMARY : AppColors.CYAN)
                Blank()
                Text(formatShortTime(msg.createdAt))
                  .fontSize(10)
                  .fontColor(AppColors.TEXT_MUTED)
              }
              .width('100%')

              // Tool Calling Cards
              ForEach(this.parseToolCalls(msg.toolCallsJson), (tc: ToolCallRecord, idx: number) => {
                Column({ space: 4 }) {
                  Row({ space: 6 }) {
                    Text('TOOL CALL')
                      .fontSize(10)
                      .fontWeight(FontWeight.Bold)
                      .padding({ left: 6, right: 6, top: 2, bottom: 2 })
                      .borderRadius(4)
                      .backgroundColor(tc.success ? AppColors.SUCCESS_BG : AppColors.DANGER_BG)
                      .fontColor(tc.success ? AppColors.SUCCESS : AppColors.DANGER)
                    Text(`${tc.toolName}(${tc.argsSummary})`)
                      .fontSize(11)
                      .fontFamily('monospace')
                      .fontColor(AppColors.TEXT_PRIMARY)
                      .layoutWeight(1)
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                  }
                  Text(tc.resultSummary)
                    .fontSize(11)
                    .fontFamily('monospace')
                    .fontColor(AppColors.TEXT_SECONDARY)
                    .maxLines(4)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                }
                .width('100%')
                .padding(8)
                .backgroundColor(AppColors.BG_PAGE)
                .borderRadius(8)
                .alignItems(HorizontalAlign.Start)
              }, (tc: ToolCallRecord, idx: number) => `${msg.id}_tc_${idx}`)

              Text(msg.content)
                .width('100%')
                .fontSize(14)
                .lineHeight(20)
                .fontColor(AppColors.TEXT_PRIMARY)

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
                      .backgroundColor(AppColors.BG_PAGE)
                      .fontColor(AppColors.TEXT_PRIMARY)
                      .onClick(() => {
                        copyToClipboard(msg.suggestedCommand, '命令已复制');
                      })
                    Button('带入终端执行')
                      .height(30)
                      .fontSize(11)
                      .backgroundColor(AppColors.PRIMARY_LIGHT)
                      .fontColor(AppColors.PRIMARY)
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
            .backgroundColor(msg.role === 'user' ? '#EEF4FF' : AppColors.BG_CARD)
            .borderRadius(12)
            .alignItems(HorizontalAlign.Start)
          }
        }, (msg: ChatMessageItem) => `${msg.id}_${msg.createdAt}`)
      }
      .layoutWeight(1)
      .padding({ left: 14, right: 14, top: 4, bottom: 8 })

      // Error & Retry Banner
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
        .backgroundColor(AppColors.DANGER_BG)
      }

      // Bottom Input Bar
      Row({ space: 8 }) {
        TextInput({ placeholder: '问 Agent：查主机、分析报错、生成命令...', text: this.inputText })
          .layoutWeight(1)
          .height(40)
          .backgroundColor(AppColors.BG_PAGE)
          .onChange((val: string) => {
            this.inputText = val;
          })
          .onSubmit(() => {
            this.sendPrompt();
          })

        if (this.isSending) {
          LoadingProgress().width(28).height(28).color(AppColors.PRIMARY)
        }

        Button(this.isSending ? '思考中' : '发送')
          .height(40)
          .fontSize(13)
          .enabled(!this.isSending && this.inputText.trim() !== '')
          .backgroundColor(AppColors.PRIMARY)
          .fontColor(Color.White)
          .onClick(() => {
            this.sendPrompt();
          })
      }
      .width('100%')
      .padding({ left: 12, right: 12, top: 8, bottom: 10 })
      .backgroundColor(AppColors.BG_CARD)
    }
    .width('100%')
    .height('100%')
    .backgroundColor(AppColors.BG_PAGE)
  }
}
