import { router } from '@kit.ArkUI';
import { isWideScreen } from '../../common/BreakpointSystem';
import { AppColors, Routes } from '../../common/Constants';
import { THEME_KEY, ThemePalette, getCardShadow, getPalette } from '../../common/ThemeManager';
import { copyToClipboard, formatErrorMessage, showToast } from '../../common/Utils';
import { ChatDao } from '../../database/ChatDao';
import { CommandBugDao } from '../../database/CommandBugDao';
import { HostDao } from '../../database/HostDao';
import { PrefsHelper } from '../../database/PrefsHelper';
import { RdbHelper } from '../../database/RdbHelper';
import { ToolHistoryDao } from '../../database/ToolHistoryDao';
import { ProfileInfo } from '../../model/AgentModel';
import { ConfirmActionDialog, ImportBackupDialog, ProfileEditDialog } from '../../components/dialogs/CommonDialogs';

@Component
export struct ProfileTab {
  @StorageProp('currentBreakpoint') currentBreakpoint: string = 'sm';
  @StorageProp('darkMode') isDark: boolean = false;
  @Prop @Watch('onTickChanged') refreshTick: number = 0;

  @State profile: ProfileInfo = {
    name: 'OpsPocket',
    role: 'HarmonyOS / Linux 全栈运维'
  };
  @State hostCount: number = 0;
  @State snippetCount: number = 0;
  @State chatCount: number = 0;
  @State toolCount: number = 0;
  @State fontSize: number = 13;
  @State sshLiveMode: boolean = false;
  @State aiLiveMode: boolean = false;
  @State backupPreview: string = '';

  private profileDialog: CustomDialogController | null = null;
  private importDialog: CustomDialogController | null = null;
  private resetConfirmDialog: CustomDialogController | null = null;

  private palette(): ThemePalette {
    return getPalette(this.isDark);
  }

  aboutToAppear(): void {
    this.loadProfileData();
  }

  onTickChanged(): void {
    this.loadProfileData();
  }

  async loadProfileData(): Promise<void> {
    try {
      const prefs: PrefsHelper = PrefsHelper.getInstance();
      this.profile = await prefs.getProfileInfo();
      this.fontSize = await prefs.getTerminalFontSize();
      this.sshLiveMode = await prefs.getSshLiveMode();
      this.aiLiveMode = await prefs.getAiLiveMode();
    } catch (_err) {
      // Ignore prefs read failure
    }
    try {
      this.hostCount = await HostDao.count();
      this.snippetCount = await CommandBugDao.countByKind();
      this.chatCount = await ChatDao.count();
      this.toolCount = await ToolHistoryDao.count();
    } catch (_err) {
      // Ignore RdbStore count failure before initialization
    }
  }

  private openProfileEditor(): void {
    this.profileDialog = new CustomDialogController({
      builder: ProfileEditDialog({
        initialProfile: this.profile,
        onConfirm: async (updated: ProfileInfo) => {
          await PrefsHelper.getInstance().saveProfileInfo(updated);
          this.profile = updated;
          showToast('个人信息已更新');
        }
      }),
      autoCancel: true
    });
    this.profileDialog.open();
  }

  private openImportDialog(): void {
    this.importDialog = new CustomDialogController({
      builder: ImportBackupDialog({
        onConfirm: async (rawJson: string) => {
          try {
            const summary: string = await RdbHelper.getInstance().importFromJson(rawJson);
            await this.loadProfileData();
            showToast(summary);
          } catch (err) {
            showToast(`导入失败：${formatErrorMessage(err, '导入格式异常')}`);
          }
        }
      }),
      autoCancel: true
    });
    this.importDialog.open();
  }

  private openResetConfirmDialog(): void {
    this.resetConfirmDialog = new CustomDialogController({
      builder: ConfirmActionDialog({
        title: '确认恢复预置数据',
        message: '该操作会清空当前所有自定义主机、指令、排错日志、对话和工具历史并重置为初始演练样本，是否继续？',
        confirmLabel: '确认重置',
        isDanger: true,
        onConfirm: async () => {
          await RdbHelper.getInstance().resetToSeedData();
          await this.loadProfileData();
          showToast('已重置为初始预置数据');
        }
      }),
      autoCancel: true
    });
    this.resetConfirmDialog.open();
  }

  build() {
    Column() {
      // Top header bar
      Row() {
        Text('我的')
          .fontSize(20)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.palette().textPrimary)
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 14, bottom: 10 })
      .backgroundColor(this.palette().bgCard)
      .border({ width: { bottom: 0.5 }, color: this.palette().border })

      Scroll() {
        Column({ space: 14 }) {
          // Compact User Header Card
          Row({ space: 12 }) {
            Text('>_')
              .width(48)
              .height(48)
              .textAlign(TextAlign.Center)
              .fontSize(20)
              .fontWeight(FontWeight.Bold)
              .fontFamily('monospace')
              .fontColor(AppColors.TEXT_TERMINAL_CYAN)
              .backgroundColor(AppColors.BG_TERMINAL)
              .borderRadius(14)

            Column({ space: 3 }) {
              Text(this.profile.name)
                .fontSize(17)
                .fontWeight(FontWeight.Bold)
                .fontColor(this.palette().textPrimary)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
              Text(this.profile.role)
                .fontSize(12)
                .fontColor(this.palette().textSecondary)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)

            Button('编辑')
              .height(30)
              .fontSize(12)
              .backgroundColor(this.palette().bgInput)
              .fontColor(this.palette().textPrimary)
              .onClick(() => {
                this.openProfileEditor();
              })
          }
          .width('100%')
          .padding(16)
          .backgroundColor(this.palette().bgCard)
          .borderRadius(14)
          .shadow(getCardShadow(this.isDark))

          // Unified Reactive 4-Column Stats Card (no primitive @Builder parameters)
          Row() {
            Column({ space: 3 }) {
              Text(`${this.hostCount}`)
                .fontSize(19)
                .fontWeight(FontWeight.Bold)
                .fontColor(this.palette().textPrimary)
              Text('主机')
                .fontSize(11)
                .fontColor(this.palette().textMuted)
            }
            .layoutWeight(1)
            .alignItems(HorizontalAlign.Center)

            Column()
              .width(0.5)
              .height(28)
              .backgroundColor(this.palette().border)

            Column({ space: 3 }) {
              Text(`${this.snippetCount}`)
                .fontSize(19)
                .fontWeight(FontWeight.Bold)
                .fontColor(this.palette().textPrimary)
              Text('指令')
                .fontSize(11)
                .fontColor(this.palette().textMuted)
            }
            .layoutWeight(1)
            .alignItems(HorizontalAlign.Center)

            Column()
              .width(0.5)
              .height(28)
              .backgroundColor(this.palette().border)

            Column({ space: 3 }) {
              Text(`${this.chatCount}`)
                .fontSize(19)
                .fontWeight(FontWeight.Bold)
                .fontColor(this.palette().textPrimary)
              Text('会话')
                .fontSize(11)
                .fontColor(this.palette().textMuted)
            }
            .layoutWeight(1)
            .alignItems(HorizontalAlign.Center)

            Column()
              .width(0.5)
              .height(28)
              .backgroundColor(this.palette().border)

            Column({ space: 3 }) {
              Text(`${this.toolCount}`)
                .fontSize(19)
                .fontWeight(FontWeight.Bold)
                .fontColor(this.palette().textPrimary)
              Text('记录')
                .fontSize(11)
                .fontColor(this.palette().textMuted)
            }
            .layoutWeight(1)
            .alignItems(HorizontalAlign.Center)
          }
          .width('100%')
          .padding({ top: 14, bottom: 14 })
          .backgroundColor(this.palette().bgCard)
          .borderRadius(14)
          .shadow(getCardShadow(this.isDark))

          if (isWideScreen(this.currentBreakpoint)) {
            Row({ space: 14 }) {
              Column({ space: 14 }) {
                this.AppearanceCard()
                this.ConnectionCard()
              }
              .layoutWeight(1)

              Column({ space: 14 }) {
                this.DataCard()
                this.AboutCard()
              }
              .layoutWeight(1)
            }
            .width('100%')
            .alignItems(VerticalAlign.Top)
          } else {
            this.AppearanceCard()
            this.ConnectionCard()
            this.DataCard()
            this.AboutCard()
          }
        }
        .width('100%')
        .constraintSize({ maxWidth: 960 })
        .padding(14)
      }
      .layoutWeight(1)
      .align(Alignment.Top)
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.palette().bgPage)
  }

  @Builder
  AppearanceCard() {
    Column({ space: 6 }) {
      Text('外观与终端')
        .fontSize(12)
        .fontColor(this.palette().textMuted)
        .padding({ left: 6 })

      Column({ space: 0 }) {
        Row({ space: 12 }) {
          Column({ space: 2 }) {
            Text('深色模式')
              .fontSize(14)
              .fontColor(this.palette().textPrimary)
            Text('切换深浅色界面并自动保存')
              .fontSize(11)
              .fontColor(this.palette().textMuted)
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)

          Toggle({ type: ToggleType.Switch, isOn: this.isDark })
            .onChange(async (isOn: boolean) => {
              AppStorage.setOrCreate<boolean>(THEME_KEY, isOn);
              await PrefsHelper.getInstance().setDarkMode(isOn);
              showToast(isOn ? '已切换为深色模式' : '已切换为浅色模式');
            })
        }
        .width('100%')
        .padding({ left: 16, right: 16, top: 12, bottom: 12 })

        Divider().color(this.palette().border).strokeWidth(0.5).margin({ left: 16, right: 16 })

        Column({ space: 4 }) {
          Row() {
            Text('终端字号')
              .fontSize(14)
              .fontColor(this.palette().textPrimary)
            Blank()
            Text(`${this.fontSize} fp`)
              .fontSize(12)
              .fontFamily('monospace')
              .fontColor(this.palette().textMuted)
          }
          .width('100%')

          Slider({
            value: this.fontSize,
            min: 11,
            max: 18,
            step: 1
          })
            .onChange(async (val: number) => {
              const rounded: number = Math.round(val);
              this.fontSize = rounded;
              await PrefsHelper.getInstance().setTerminalFontSize(rounded);
            })
        }
        .width('100%')
        .padding({ left: 16, right: 16, top: 12, bottom: 10 })
      }
      .width('100%')
      .backgroundColor(this.palette().bgCard)
      .borderRadius(14)
      .shadow(getCardShadow(this.isDark))
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  ConnectionCard() {
    Column({ space: 6 }) {
      Text('连接与服务')
        .fontSize(12)
        .fontColor(this.palette().textMuted)
        .padding({ left: 6 })

      Column({ space: 0 }) {
        Row({ space: 12 }) {
          Column({ space: 2 }) {
            Text('真实 SSH 连接模式')
              .fontSize(14)
              .fontColor(this.palette().textPrimary)
            Text('开启时直连真实服务器；关闭时 SSH 主机也使用本地沙箱演练')
              .fontSize(11)
              .fontColor(this.palette().textMuted)
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)

          Toggle({ type: ToggleType.Switch, isOn: this.sshLiveMode })
            .onChange(async (isOn: boolean) => {
              this.sshLiveMode = isOn;
              await PrefsHelper.getInstance().setSshLiveMode(isOn);
              showToast(isOn ? '已开启真实 SSH 连接模式' : '已切换为本地沙箱终端');
            })
        }
        .width('100%')
        .padding({ left: 16, right: 16, top: 12, bottom: 12 })

        Divider().color(this.palette().border).strokeWidth(0.5).margin({ left: 16, right: 16 })

        Row({ space: 12 }) {
          Column({ space: 2 }) {
            Text('AI Agent 云端模式')
              .fontSize(14)
              .fontColor(this.palette().textPrimary)
            Text('关闭时使用本地离线命令引擎')
              .fontSize(11)
              .fontColor(this.palette().textMuted)
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)

          Toggle({ type: ToggleType.Switch, isOn: this.aiLiveMode })
            .onChange(async (isOn: boolean) => {
              this.aiLiveMode = isOn;
              await PrefsHelper.getInstance().setAiLiveMode(isOn);
              showToast(isOn ? '已开启 AI 云端大模型模式' : '已切换为本地离线引擎');
            })
        }
        .width('100%')
        .padding({ left: 16, right: 16, top: 12, bottom: 12 })

        Divider().color(this.palette().border).strokeWidth(0.5).margin({ left: 16, right: 16 })

        Row({ space: 10 }) {
          Column({ space: 2 }) {
            Text('大模型 API 配置')
              .fontSize(14)
              .fontColor(this.palette().textPrimary)
            Text('配置 OpenAI 兼容地址、API Key 并拉取模型')
              .fontSize(11)
              .fontColor(this.palette().textMuted)
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)

          Text('›')
            .fontSize(18)
            .fontColor(this.palette().textMuted)
        }
        .width('100%')
        .padding({ left: 16, right: 16, top: 12, bottom: 12 })
        .onClick(() => {
          router.pushUrl({ url: Routes.MODEL_CONFIG });
        })

        Divider().color(this.palette().border).strokeWidth(0.5).margin({ left: 16, right: 16 })

        Row({ space: 10 }) {
          Column({ space: 2 }) {
            Text('SSH 引擎与网关设置')
              .fontSize(14)
              .fontColor(this.palette().textPrimary)
            Text('切换手机端 Native 直连 / ssh-bridge 网关与已知主机指纹')
              .fontSize(11)
              .fontColor(this.palette().textMuted)
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)

          Text('›')
            .fontSize(18)
            .fontColor(this.palette().textMuted)
        }
        .width('100%')
        .padding({ left: 16, right: 16, top: 12, bottom: 12 })
        .onClick(() => {
          router.pushUrl({ url: Routes.SSH_GATEWAY });
        })
      }
      .width('100%')
      .backgroundColor(this.palette().bgCard)
      .borderRadius(14)
      .shadow(getCardShadow(this.isDark))
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  DataCard() {
    Column({ space: 6 }) {
      Text('数据与备份')
        .fontSize(12)
        .fontColor(this.palette().textMuted)
        .padding({ left: 6 })

      Column({ space: 0 }) {
        Row({ space: 10 }) {
          Column({ space: 2 }) {
            Text('导出脱敏备份')
              .fontSize(14)
              .fontColor(this.palette().textPrimary)
            Text('导出主机与知识库 JSON，密码与私钥自动脱敏')
              .fontSize(11)
              .fontColor(this.palette().textMuted)
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)

          Text('导出 ›')
            .fontSize(12)
            .fontColor(this.palette().primary)
        }
        .width('100%')
        .padding({ left: 16, right: 16, top: 12, bottom: 12 })
        .onClick(async () => {
          this.backupPreview = await RdbHelper.getInstance().exportAllToJson();
          copyToClipboard(this.backupPreview, '脱敏备份 JSON 已复制');
        })

        Divider().color(this.palette().border).strokeWidth(0.5).margin({ left: 16, right: 16 })

        Row({ space: 10 }) {
          Column({ space: 2 }) {
            Text('导入 JSON 恢复')
              .fontSize(14)
              .fontColor(this.palette().textPrimary)
            Text('按名称去重后追加恢复至本地数据')
              .fontSize(11)
              .fontColor(this.palette().textMuted)
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)

          Text('导入 ›')
            .fontSize(12)
            .fontColor(this.palette().primary)
        }
        .width('100%')
        .padding({ left: 16, right: 16, top: 12, bottom: 12 })
        .onClick(() => {
          this.openImportDialog();
        })

        Divider().color(this.palette().border).strokeWidth(0.5).margin({ left: 16, right: 16 })

        Row({ space: 10 }) {
          Column({ space: 2 }) {
            Text('恢复预置数据')
              .fontSize(14)
              .fontColor(AppColors.DANGER)
            Text('重置主机、指令与会话为初始演练样本')
              .fontSize(11)
              .fontColor(this.palette().textMuted)
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)

          Text('重置')
            .fontSize(12)
            .fontColor(AppColors.DANGER)
        }
        .width('100%')
        .padding({ left: 16, right: 16, top: 12, bottom: 12 })
        .onClick(() => {
          this.openResetConfirmDialog();
        })

        if (this.backupPreview !== '') {
          Divider().color(this.palette().border).strokeWidth(0.5).margin({ left: 16, right: 16 })

          Column({ space: 8 }) {
            Row() {
              Text('备份预览')
                .fontSize(11)
                .fontColor(this.palette().textMuted)
              Blank()
              Text('收起')
                .fontSize(11)
                .fontColor(this.palette().primary)
                .onClick(() => {
                  this.backupPreview = '';
                })
            }
            .width('100%')

            Scroll() {
              Text(this.backupPreview)
                .width('100%')
                .fontSize(11)
                .fontFamily('monospace')
                .fontColor(AppColors.TEXT_TERMINAL_GREEN)
            }
            .constraintSize({ maxHeight: 160 })
            .width('100%')
            .padding(10)
            .backgroundColor(AppColors.BG_TERMINAL)
            .borderRadius(8)
          }
          .width('100%')
          .padding({ left: 16, right: 16, top: 10, bottom: 14 })
        }
      }
      .width('100%')
      .backgroundColor(this.palette().bgCard)
      .borderRadius(14)
      .shadow(getCardShadow(this.isDark))
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  AboutCard() {
    Column({ space: 6 }) {
      Text('关于')
        .fontSize(12)
        .fontColor(this.palette().textMuted)
        .padding({ left: 6 })

      Row({ space: 10 }) {
        Column({ space: 2 }) {
          Text('关于 OpsPocket')
            .fontSize(14)
            .fontColor(this.palette().textPrimary)
          Text('开源仓库、作者信息与调试选项')
            .fontSize(11)
            .fontColor(this.palette().textMuted)
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)

        Text('›')
          .fontSize(18)
          .fontColor(this.palette().textMuted)
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 14, bottom: 14 })
      .backgroundColor(this.palette().bgCard)
      .borderRadius(14)
      .shadow(getCardShadow(this.isDark))
      .onClick(() => {
        router.pushUrl({ url: Routes.ABOUT });
      })
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }
}
