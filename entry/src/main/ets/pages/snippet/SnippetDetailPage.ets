import { router } from '@kit.ArkUI';
import { AppColors, Routes, TerminalRouteParams } from '../../common/Constants';
import { ThemePalette, getCardShadow, getPalette } from '../../common/ThemeManager';
import { copyToClipboard, formatTimestamp, isDangerousCommand, showToast } from '../../common/Utils';
import { CommandBugDao } from '../../database/CommandBugDao';
import { HostDao } from '../../database/HostDao';
import { PrefsHelper } from '../../database/PrefsHelper';
import { BugStatus, CommandBugItem, EntryKind, createDefaultCommandBug } from '../../model/CommandBugModel';
import { HostItem, sortHostsForCommandPicker } from '../../model/HostModel';
import { QuickNoteDialog } from '../../components/dialogs/AgentModelDialogs';
import { ConfirmActionDialog, DangerCommandDialog, TargetHostPickerDialog } from '../../components/dialogs/CommonDialogs';

interface SnippetDetailParams {
  id?: number;
  kind?: EntryKind;
}

@Entry
@Component
struct SnippetDetailPage {
  @StorageProp('darkMode') isDark: boolean = false;
  @State isCreateMode: boolean = true;
  @State item: CommandBugItem = createDefaultCommandBug('macro');
  @State kindInput: EntryKind = 'macro';
  @State titleInput: string = '';
  @State categoryInput: string = 'Linux';
  @State commandInput: string = '';
  @State noteInput: string = '';
  @State isSaving: boolean = false;

  private quickDialog: CustomDialogController | null = null;
  private deleteDialog: CustomDialogController | null = null;
  private dangerDialog: CustomDialogController | null = null;
  private hostPickerDialog: CustomDialogController | null = null;

  private palette(): ThemePalette {
    return getPalette(this.isDark);
  }

  private openDeleteConfirmDialog(): void {
    this.deleteDialog = new CustomDialogController({
      builder: ConfirmActionDialog({
        title: '确认删除记录',
        message: `确定要删除「${this.item.title}」吗？该操作不可撤销。`,
        confirmLabel: '确认删除',
        isDanger: true,
        onConfirm: async () => {
          await CommandBugDao.deleteById(this.item.id);
          showToast('已删除该条记录');
          router.back();
        }
      }),
      autoCancel: true
    });
    this.deleteDialog.open();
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

  async aboutToAppear(): Promise<void> {
    const rawParams: Object | undefined = router.getParams();
    let itemId: number = 0;
    let kind: EntryKind = 'macro';
    if (rawParams !== undefined) {
      const p: SnippetDetailParams = rawParams as SnippetDetailParams;
      if (p.id !== undefined) {
        itemId = p.id;
      }
      if (p.kind !== undefined) {
        kind = p.kind;
      }
    }

    if (itemId > 0) {
      const found: CommandBugItem | null = await CommandBugDao.getById(itemId);
      if (found !== null) {
        this.isCreateMode = false;
        this.item = found;
        this.kindInput = found.kind;
        this.titleInput = found.title;
        this.categoryInput = found.category;
        this.commandInput = found.commandText;
        this.noteInput = found.note;
        return;
      }
    }
    this.isCreateMode = true;
    this.kindInput = kind;
    this.item = createDefaultCommandBug(kind);
  }

  private openQuickEditDialog(): void {
    this.quickDialog = new CustomDialogController({
      builder: QuickNoteDialog({
        initialCategory: this.item.category,
        initialCommand: this.item.commandText,
        initialNote: this.item.note,
        onConfirm: async (cat: string, cmd: string, note: string) => {
          const updated: CommandBugItem = {
            id: this.item.id,
            kind: this.item.kind,
            title: this.item.title,
            category: cat,
            commandText: cmd,
            note: note,
            status: this.item.status,
            isFavorite: this.item.isFavorite,
            updatedAt: Date.now()
          };
          await CommandBugDao.update(updated);
          this.item = updated;
          this.categoryInput = cat;
          this.commandInput = cmd;
          this.noteInput = note;
          showToast('修改已保存');
        }
      }),
      autoCancel: true
    });
    this.quickDialog.open();
  }

  private async saveNewEntry(): Promise<void> {
    if (this.titleInput.trim() === '' || this.commandInput.trim() === '' || this.isSaving) {
      return;
    }
    this.isSaving = true;
    try {
      const newItem: CommandBugItem = {
        id: 0,
        kind: this.kindInput,
        title: this.titleInput.trim(),
        category: this.categoryInput,
        commandText: this.commandInput.trim(),
        note: this.noteInput.trim(),
        status: this.kindInput === 'bug' ? 'open' : 'resolved',
        isFavorite: false,
        updatedAt: Date.now()
      };
      await CommandBugDao.insert(newItem);
      showToast('新增成功，已持久化到本地数据库');
      router.back();
    } finally {
      this.isSaving = false;
    }
  }

  build() {
    Column() {
      Row({ space: 8 }) {
        Button('返回')
          .height(34)
          .fontSize(12)
          .backgroundColor(this.palette().bgInput)
          .fontColor(this.palette().textPrimary)
          .onClick(() => {
            router.back();
          })

        Text(this.isCreateMode
          ? (this.kindInput === 'bug' ? '新建排错日志' : '新建运维指令')
          : '条目详情与编辑')
          .fontSize(17)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.palette().textPrimary)
          .layoutWeight(1)

        if (!this.isCreateMode) {
          Button('删除')
            .height(34)
            .fontSize(12)
            .backgroundColor(this.palette().dangerBg)
            .fontColor(AppColors.DANGER)
            .onClick(() => {
              this.openDeleteConfirmDialog();
            })
        }
      }
      .width('100%')
      .padding({ left: 14, right: 14, top: 12, bottom: 10 })
      .backgroundColor(this.palette().bgCard)

      Scroll() {
        Column({ space: 14 }) {
          if (this.isCreateMode) {
            // Create Form
            Column({ space: 12 }) {
              Row({ space: 8 }) {
                Button('运维指令宏')
                  .layoutWeight(1)
                  .height(34)
                  .fontSize(12)
                  .backgroundColor(this.kindInput === 'macro' ? this.palette().primary : this.palette().bgInput)
                  .fontColor(this.kindInput === 'macro' ? Color.White : this.palette().textSecondary)
                  .onClick(() => {
                    this.kindInput = 'macro';
                  })
                Button('排错踩坑日志')
                  .layoutWeight(1)
                  .height(34)
                  .fontSize(12)
                  .backgroundColor(this.kindInput === 'bug' ? this.palette().primary : this.palette().bgInput)
                  .fontColor(this.kindInput === 'bug' ? Color.White : this.palette().textSecondary)
                  .onClick(() => {
                    this.kindInput = 'bug';
                  })
              }

              TextInput({ placeholder: '标题（必填，例如：排查 8080 端口占用）', text: this.titleInput })
                .height(42)
                .fontColor(this.palette().textPrimary)
                .placeholderColor(this.palette().textMuted)
                .backgroundColor(this.palette().bgInput)
                .onChange((val: string) => {
                  this.titleInput = val;
                })

              Row({ space: 6 }) {
                ForEach(['Linux', 'Docker', 'Git', 'Nginx', 'ArkTS'], (cat: string) => {
                  Text(cat)
                    .fontSize(12)
                    .padding({ left: 10, right: 10, top: 6, bottom: 6 })
                    .borderRadius(12)
                    .backgroundColor(this.categoryInput === cat ? this.palette().primary : this.palette().bgInput)
                    .fontColor(this.categoryInput === cat ? Color.White : this.palette().textSecondary)
                    .onClick(() => {
                      this.categoryInput = cat;
                    })
                }, (cat: string) => cat)
              }

              TextArea({ placeholder: '核心命令 / 修复脚本（必填）', text: this.commandInput })
                .height(110)
                .fontFamily('monospace')
                .fontSize(13)
                .fontColor(this.palette().textPrimary)
                .placeholderColor(this.palette().textMuted)
                .backgroundColor(this.palette().bgInput)
                .onChange((val: string) => {
                  this.commandInput = val;
                })

              TextArea({ placeholder: '现象、根因分析与注意事项（选填）', text: this.noteInput })
                .height(100)
                .fontSize(13)
                .fontColor(this.palette().textPrimary)
                .placeholderColor(this.palette().textMuted)
                .backgroundColor(this.palette().bgInput)
                .onChange((val: string) => {
                  this.noteInput = val;
                })

              Button(this.isSaving ? '正在保存...' : '保存到本地数据库')
                .width('100%')
                .height(42)
                .fontSize(14)
                .backgroundColor(this.palette().primary)
                .fontColor(Color.White)
                .enabled(!this.isSaving && this.titleInput.trim() !== '' && this.commandInput.trim() !== '')
                .onClick(() => {
                  this.saveNewEntry();
                })
            }
            .width('100%')
            .padding(16)
            .backgroundColor(this.palette().bgCard)
            .borderRadius(14)
            .shadow(getCardShadow(this.isDark))
            .alignItems(HorizontalAlign.Start)
          } else {
            // Detail View
            Column({ space: 12 }) {
              Row({ space: 8 }) {
                Text(this.item.category)
                  .fontSize(12)
                  .padding({ left: 10, right: 10, top: 4, bottom: 4 })
                  .borderRadius(8)
                  .backgroundColor(this.palette().primaryLight)
                  .fontColor(this.palette().primary)
                if (this.item.kind === 'bug') {
                  Text(this.item.status === 'resolved' ? '已解决' : '排查中')
                    .fontSize(12)
                    .padding({ left: 10, right: 10, top: 4, bottom: 4 })
                    .borderRadius(8)
                    .backgroundColor(this.item.status === 'resolved' ? this.palette().successBg : this.palette().warningBg)
                    .fontColor(this.item.status === 'resolved' ? AppColors.SUCCESS : AppColors.WARNING)
                    .onClick(async () => {
                      const nextStatus: BugStatus = this.item.status === 'resolved' ? 'open' : 'resolved';
                      await CommandBugDao.toggleStatus(this.item.id, nextStatus);
                      const refreshed: CommandBugItem | null = await CommandBugDao.getById(this.item.id);
                      if (refreshed !== null) {
                        this.item = refreshed;
                      }
                      showToast('状态已切换');
                    })
                }
              }

              Text(this.item.title)
                .fontSize(18)
                .fontWeight(FontWeight.Bold)
                .fontColor(this.palette().textPrimary)

              Text(`最近更新：${formatTimestamp(this.item.updatedAt)}`)
                .fontSize(11)
                .fontColor(this.palette().textMuted)

              Text(this.item.commandText)
                .width('100%')
                .padding(14)
                .fontSize(13)
                .fontFamily('monospace')
                .fontColor(AppColors.TEXT_TERMINAL_CYAN)
                .backgroundColor(AppColors.BG_TERMINAL)
                .borderRadius(10)

              Column({ space: 6 }) {
                Text('复盘说明与根因备注')
                  .fontSize(13)
                  .fontWeight(FontWeight.Bold)
                  .fontColor(this.palette().textPrimary)
                Text(this.item.note !== '' ? this.item.note : '暂无备注，可点击下方弹窗补充')
                  .fontSize(13)
                  .lineHeight(20)
                  .fontColor(this.palette().textSecondary)
              }
              .width('100%')
              .padding(12)
              .backgroundColor(this.palette().bgInput)
              .borderRadius(10)
              .alignItems(HorizontalAlign.Start)

              Row({ space: 8 }) {
                Button('复制命令')
                  .layoutWeight(1)
                  .height(38)
                  .fontSize(13)
                  .backgroundColor(this.palette().bgInput)
                  .fontColor(this.palette().textPrimary)
                  .onClick(() => {
                    copyToClipboard(this.item.commandText, '已复制命令');
                  })

                Button('弹窗编辑备注')
                  .layoutWeight(1)
                  .height(38)
                  .fontSize(13)
                  .backgroundColor(this.palette().primaryLight)
                  .fontColor(this.palette().primary)
                  .onClick(() => {
                    this.openQuickEditDialog();
                  })
              }

              Button('带入终端执行')
                .width('100%')
                .height(40)
                .fontSize(14)
                .backgroundColor(this.palette().primary)
                .fontColor(Color.White)
                .onClick(() => {
                  this.launchCommandToTerminal(this.item.commandText);
                })
            }
            .width('100%')
            .padding(16)
            .backgroundColor(this.palette().bgCard)
            .borderRadius(14)
            .shadow(getCardShadow(this.isDark))
            .alignItems(HorizontalAlign.Start)
          }
        }
        .padding(14)
        .width('100%')
        .constraintSize({ maxWidth: 840 })
      }
      .layoutWeight(1)
      .align(Alignment.Top)
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.palette().bgPage)
  }
}
