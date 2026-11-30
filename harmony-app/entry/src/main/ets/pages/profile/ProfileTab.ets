import { router } from '@kit.ArkUI';
import { common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { isWideScreen } from '../../common/BreakpointSystem';
import { AppColors, Routes } from '../../common/Constants';
import { THEME_KEY, ThemePalette, getCardShadow, getPalette } from '../../common/ThemeManager';
import { copyToClipboard, openExternalUrl, showToast } from '../../common/Utils';
import { ChatDao } from '../../database/ChatDao';
import { CommandBugDao } from '../../database/CommandBugDao';
import { HostDao } from '../../database/HostDao';
import { PrefsHelper } from '../../database/PrefsHelper';
import { RdbHelper } from '../../database/RdbHelper';
import { ToolHistoryDao } from '../../database/ToolHistoryDao';
import { ProfileInfo } from '../../model/AgentModel';
import { ImportBackupDialog, ProfileEditDialog } from '../../components/EditConfirmDialog';

@Component
export struct ProfileTab {
  @StorageProp('currentBreakpoint') currentBreakpoint: string = 'sm';
  @StorageProp('darkMode') isDark: boolean = false;
  @Prop @Watch('onTickChanged') refreshTick: number = 0;

  @State profile: ProfileInfo = {
    name: 'OpsPocket',
    role: 'HarmonyOS / Linux 全栈运维',
    githubUser: '1738348785',
    githubUrl: 'https://github.com/1738348785',
    repoUrl: 'https://github.com/1738348785/OpsPocket'
  };
  @State hostCount: number = 0;
  @State snippetCount: number = 0;
  @State chatCount: number = 0;
  @State toolCount: number = 0;
  @State fontSize: number = 13;
  @State runMode: string = 'sandbox';
  @State simulateError: boolean = false;
  @State backupPreview: string = '';

  private profileDialog: CustomDialogController | null = null;
  private importDialog: CustomDialogController | null = null;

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
    const prefs: PrefsHelper = PrefsHelper.getInstance();
    this.profile = await prefs.getProfileInfo();
    this.fontSize = await prefs.getTerminalFontSize();
    this.runMode = await prefs.getRunMode();
    this.simulateError = await prefs.getSimulateLoadError();
    this.hostCount = await HostDao.count();
    this.snippetCount = await CommandBugDao.countByKind();
    this.chatCount = await ChatDao.count();
    this.toolCount = await ToolHistoryDao.count();
  }

  private openProfileEditor(): void {
    this.profileDialog = new CustomDialogController({
      builder: ProfileEditDialog({
        initialProfile: this.profile,
        onConfirm: async (updated: ProfileInfo) => {
          await PrefsHelper.getInstance().saveProfileInfo(updated);
          this.profile = updated;
          showToast('开发者名片已更新');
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
            const e: BusinessError = err as BusinessError;
            const msg: string = e.message !== undefined && e.message !== '' ? e.message : JSON.stringify(err);
            showToast(`导入失败：${msg}`);
          }
        }
      }),
      autoCancel: true
    });
    this.importDialog.open();
  }

  private openUrl(url: string): void {
    const rawCtx: Context | undefined = this.getUIContext().getHostContext();
    if (rawCtx === undefined) {
      copyToClipboard(url, '已复制链接到剪贴板');
      return;
    }
    const ctx: common.UIAbilityContext = rawCtx as common.UIAbilityContext;
    openExternalUrl(ctx, url);
  }

  build() {
    Scroll() {
      Column({ space: 14 }) {
        // GitHub Developer Card
        Column({ space: 10 }) {
          Row({ space: 12 }) {
            Text('>_')
              .width(52)
              .height(52)
              .textAlign(TextAlign.Center)
              .fontSize(22)
              .fontWeight(FontWeight.Bold)
              .fontFamily('monospace')
              .fontColor(AppColors.TEXT_TERMINAL_CYAN)
              .backgroundColor(AppColors.BG_TERMINAL)
              .borderRadius(26)

            Column({ space: 3 }) {
              Text(this.profile.name)
                .fontSize(18)
                .fontWeight(FontWeight.Bold)
                .fontColor(this.palette().textPrimary)
              Text(this.profile.role)
                .fontSize(12)
                .fontColor(this.palette().textSecondary)
              Text(`GitHub: @${this.profile.githubUser}`)
                .fontSize(12)
                .fontColor(this.palette().primary)
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)

            Button('编辑')
              .height(32)
              .fontSize(12)
              .backgroundColor(this.palette().bgInput)
              .fontColor(this.palette().textPrimary)
              .onClick(() => {
                this.openProfileEditor();
              })
          }

          Row({ space: 8 }) {
            Button('访问 GitHub 主页')
              .layoutWeight(1)
              .height(36)
              .fontSize(12)
              .backgroundColor(AppColors.BG_TERMINAL)
              .fontColor(Color.White)
              .onClick(() => {
                this.openUrl(this.profile.githubUrl);
              })

            Button('打开开源仓库')
              .layoutWeight(1)
              .height(36)
              .fontSize(12)
              .backgroundColor(this.palette().primaryLight)
              .fontColor(this.palette().primary)
              .onClick(() => {
                this.openUrl(this.profile.repoUrl);
              })
          }

          Text(`仓库地址：${this.profile.repoUrl}（点击复制）`)
            .fontSize(11)
            .fontFamily('monospace')
            .fontColor(this.palette().textMuted)
            .onClick(() => {
              copyToClipboard(this.profile.repoUrl, '开源仓库地址已复制');
            })
        }
        .width('100%')
        .padding(16)
        .backgroundColor(this.palette().bgCard)
        .borderRadius(14)
        .shadow(getCardShadow(this.isDark))
        .alignItems(HorizontalAlign.Start)

        // RdbStore Live Stats
        Row({ space: 8 }) {
          this.StatBox(`${this.hostCount}`, '主机节点')
          this.StatBox(`${this.snippetCount}`, '指令/排错')
          this.StatBox(`${this.chatCount}`, 'Agent消息')
          this.StatBox(`${this.toolCount}`, '工具记录')
        }
        .width('100%')

        if (isWideScreen(this.currentBreakpoint)) {
          Row({ space: 14 }) {
            Column() {
              this.PreferencesCard()
            }
            .layoutWeight(1)

            Column() {
              this.DatabaseCard()
            }
            .layoutWeight(1)
          }
          .width('100%')
          .alignItems(VerticalAlign.Top)
        } else {
          this.PreferencesCard()
          this.DatabaseCard()
        }
      }
      .width('100%')
      .constraintSize({ maxWidth: 960 })
      .padding(14)
    }
    .width('100%')
    .height('100%')
    .align(Alignment.Top)
    .backgroundColor(this.palette().bgPage)
  }

  @Builder
  PreferencesCard() {
    Column({ space: 12 }) {
      Text('外观、运行模式与调试偏好（Preferences）')
        .fontSize(15)
        .fontWeight(FontWeight.Bold)
        .fontColor(this.palette().textPrimary)

      Row() {
        Column({ space: 2 }) {
          Text('深色主题（暗黑模式）')
            .fontSize(14)
            .fontColor(this.palette().textPrimary)
          Text('全局切换深色极客界面并持久化偏好')
            .fontSize(11)
            .fontColor(this.palette().textMuted)
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
        Toggle({ type: ToggleType.Switch, isOn: this.isDark })
          .onChange(async (isOn: boolean) => {
            AppStorage.setOrCreate<boolean>(THEME_KEY, isOn);
            await PrefsHelper.getInstance().setDarkMode(isOn);
            showToast(isOn ? '已切换为深色主题' : '已切换为浅色主题');
          })
      }

      Row() {
        Column({ space: 2 }) {
          Text('真实联机模式（SSH 网关 + 云端 API）')
            .fontSize(14)
            .fontColor(this.palette().textPrimary)
          Text('关闭时优先走本地仿真沙箱与离线演示引擎')
            .fontSize(11)
            .fontColor(this.palette().textMuted)
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
        Toggle({ type: ToggleType.Switch, isOn: this.runMode === 'live' })
          .onChange(async (isOn: boolean) => {
            this.runMode = isOn ? 'live' : 'sandbox';
            await PrefsHelper.getInstance().setRunMode(this.runMode);
            showToast(isOn ? '已切换为真实联机模式' : '已切换为本地沙箱模式');
          })
      }

      Row() {
        Column({ space: 2 }) {
          Text('模拟加载异常（验收测试专用开关）')
            .fontSize(14)
            .fontColor(this.palette().textPrimary)
          Text('开启后列表页与 Agent 将模拟网络超时并展示重试按钮')
            .fontSize(11)
            .fontColor(this.palette().textMuted)
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
        Toggle({ type: ToggleType.Switch, isOn: this.simulateError })
          .onChange(async (isOn: boolean) => {
            this.simulateError = isOn;
            await PrefsHelper.getInstance().setSimulateLoadError(isOn);
            showToast(isOn ? '已开启模拟失败开关' : '已恢复正常加载');
          })
      }

      Column({ space: 4 }) {
        Row() {
          Text(`终端字体大小：${this.fontSize} fp`)
            .fontSize(14)
            .fontColor(this.palette().textPrimary)
          Blank()
          Text('11 ~ 18 fp').fontSize(11).fontColor(this.palette().textMuted)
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

      Button('配置大模型 API Key 与 SSH 网关')
        .width('100%')
        .height(38)
        .backgroundColor(this.palette().primaryLight)
        .fontColor(this.palette().primary)
        .onClick(() => {
          router.pushUrl({ url: Routes.MODEL_CONFIG });
        })
    }
    .width('100%')
    .padding(14)
    .backgroundColor(this.palette().bgCard)
    .borderRadius(14)
    .shadow(getCardShadow(this.isDark))
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  DatabaseCard() {
    Column({ space: 10 }) {
      Text('本地数据库管理（RdbStore）')
        .fontSize(15)
        .fontWeight(FontWeight.Bold)
        .fontColor(this.palette().textPrimary)
      Text('支持导出/导入主机与知识库 JSON（密码/私钥自动脱敏、导入去重）')
        .fontSize(11)
        .fontColor(this.palette().textMuted)

      Row({ space: 8 }) {
        Button('导出脱敏 JSON 备份')
          .layoutWeight(1)
          .height(38)
          .fontSize(12)
          .backgroundColor(this.palette().bgInput)
          .fontColor(this.palette().textPrimary)
          .onClick(async () => {
            this.backupPreview = await RdbHelper.getInstance().exportAllToJson();
            copyToClipboard(this.backupPreview, '脱敏备份 JSON 已复制');
          })

        Button('导入 JSON 恢复')
          .layoutWeight(1)
          .height(38)
          .fontSize(12)
          .backgroundColor(this.palette().primaryLight)
          .fontColor(this.palette().primary)
          .onClick(() => {
            this.openImportDialog();
          })
      }
      .width('100%')

      Button('恢复默认预置数据')
        .width('100%')
        .height(36)
        .fontSize(12)
        .backgroundColor(this.palette().dangerBg)
        .fontColor(AppColors.DANGER)
        .onClick(async () => {
          await RdbHelper.getInstance().resetToSeedData();
          await this.loadProfileData();
          showToast('已重置为初始预置数据');
        })

      if (this.backupPreview !== '') {
        Scroll() {
          Text(this.backupPreview)
            .width('100%')
            .fontSize(11)
            .fontFamily('monospace')
            .fontColor(AppColors.TEXT_TERMINAL_GREEN)
        }
        .constraintSize({ maxHeight: 190 })
        .width('100%')
        .padding(10)
        .backgroundColor(AppColors.BG_TERMINAL)
        .borderRadius(8)
      }
    }
    .width('100%')
    .padding(14)
    .backgroundColor(this.palette().bgCard)
    .borderRadius(14)
    .shadow(getCardShadow(this.isDark))
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  StatBox(valueText: string, label: string) {
    Column({ space: 3 }) {
      Text(valueText)
        .fontSize(18)
        .fontWeight(FontWeight.Bold)
        .fontColor(this.palette().primary)
      Text(label)
        .fontSize(11)
        .fontColor(this.palette().textSecondary)
    }
    .layoutWeight(1)
    .padding({ top: 12, bottom: 12 })
    .backgroundColor(this.palette().bgCard)
    .borderRadius(12)
    .shadow(getCardShadow(this.isDark))
    .alignItems(HorizontalAlign.Center)
  }
}
