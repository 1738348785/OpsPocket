import { router } from '@kit.ArkUI';
import { common } from '@kit.AbilityKit';
import { AppColors } from '../../common/Constants';
import { ThemePalette, getCardShadow, getPalette } from '../../common/ThemeManager';
import { copyToClipboard, openExternalUrl, showToast } from '../../common/Utils';
import { PrefsHelper } from '../../database/PrefsHelper';
import { ProfileInfo } from '../../model/AgentModel';
import { ProfileEditDialog } from '../../components/EditConfirmDialog';

@Entry
@Component
struct AboutPage {
  @StorageProp('darkMode') isDark: boolean = false;
  @State profile: ProfileInfo = {
    name: 'OpsPocket',
    role: 'HarmonyOS / Linux 全栈运维',
    githubUser: '1738348785',
    githubUrl: 'https://github.com/1738348785',
    repoUrl: 'https://github.com/1738348785/OpsPocket'
  };
  @State simulateError: boolean = false;

  private profileDialog: CustomDialogController | null = null;

  private palette(): ThemePalette {
    return getPalette(this.isDark);
  }

  aboutToAppear(): void {
    this.loadAboutData();
  }

  onPageShow(): void {
    this.loadAboutData();
  }

  private async loadAboutData(): Promise<void> {
    try {
      const prefs: PrefsHelper = PrefsHelper.getInstance();
      this.profile = await prefs.getProfileInfo();
      this.simulateError = await prefs.getSimulateLoadError();
    } catch (_err) {
      // Keep default state if storage is unavailable
    }
  }

  private openProfileEditor(): void {
    this.profileDialog = new CustomDialogController({
      builder: ProfileEditDialog({
        initialProfile: this.profile,
        onConfirm: async (updated: ProfileInfo) => {
          await PrefsHelper.getInstance().saveProfileInfo(updated);
          this.profile = updated;
          showToast('作者与仓库信息已更新');
        }
      }),
      autoCancel: true
    });
    this.profileDialog.open();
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
    Column() {
      // Top navigation bar
      Row({ space: 10 }) {
        Button('‹ 返回')
          .height(34)
          .fontSize(13)
          .backgroundColor(this.palette().bgInput)
          .fontColor(this.palette().textPrimary)
          .onClick(() => {
            router.back();
          })

        Text('关于 OpsPocket')
          .fontSize(18)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.palette().textPrimary)
          .layoutWeight(1)
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 12, bottom: 12 })
      .backgroundColor(this.palette().bgCard)
      .border({ width: { bottom: 0.5 }, color: this.palette().border })

      Scroll() {
        Column({ space: 16 }) {
          // App identity block
          Column({ space: 8 }) {
            Text('>_')
              .width(60)
              .height(60)
              .textAlign(TextAlign.Center)
              .fontSize(24)
              .fontWeight(FontWeight.Bold)
              .fontFamily('monospace')
              .fontColor(AppColors.TEXT_TERMINAL_CYAN)
              .backgroundColor(AppColors.BG_TERMINAL)
              .borderRadius(16)

            Text('OpsPocket')
              .fontSize(20)
              .fontWeight(FontWeight.Bold)
              .fontColor(this.palette().textPrimary)

            Text('鸿蒙移动运维终端与开发者工具箱')
              .fontSize(13)
              .fontColor(this.palette().textSecondary)

            Text('HarmonyOS Stage · ArkTS / ArkUI')
              .fontSize(11)
              .fontFamily('monospace')
              .fontColor(this.palette().textMuted)
          }
          .width('100%')
          .padding({ top: 20, bottom: 12, left: 16, right: 16 })
          .alignItems(HorizontalAlign.Center)

          // Author & open-source repository card
          Column({ space: 0 }) {
            Row({ space: 12 }) {
              Column({ space: 3 }) {
                Text(this.profile.name)
                  .fontSize(16)
                  .fontWeight(FontWeight.Bold)
                  .fontColor(this.palette().textPrimary)
                Text(this.profile.role)
                  .fontSize(12)
                  .fontColor(this.palette().textSecondary)
                Text(`@${this.profile.githubUser}`)
                  .fontSize(12)
                  .fontFamily('monospace')
                  .fontColor(this.palette().primary)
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
            .padding({ left: 16, right: 16, top: 14, bottom: 14 })

            Divider().color(this.palette().border).strokeWidth(0.5).margin({ left: 16, right: 16 })

            Row({ space: 10 }) {
              Text('GitHub 主页')
                .fontSize(14)
                .fontColor(this.palette().textPrimary)
              Blank()
              Text(`@${this.profile.githubUser}  ›`)
                .fontSize(13)
                .fontColor(this.palette().textMuted)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
            }
            .width('100%')
            .padding({ left: 16, right: 16, top: 14, bottom: 14 })
            .onClick(() => {
              this.openUrl(this.profile.githubUrl);
            })

            Divider().color(this.palette().border).strokeWidth(0.5).margin({ left: 16, right: 16 })

            Row({ space: 10 }) {
              Text('开源仓库')
                .fontSize(14)
                .fontColor(this.palette().textPrimary)
              Blank()
              Text('打开 GitHub 仓库  ›')
                .fontSize(13)
                .fontColor(this.palette().primary)
            }
            .width('100%')
            .padding({ left: 16, right: 16, top: 14, bottom: 14 })
            .onClick(() => {
              this.openUrl(this.profile.repoUrl);
            })

            Divider().color(this.palette().border).strokeWidth(0.5).margin({ left: 16, right: 16 })

            Row({ space: 10 }) {
              Text('复制仓库地址')
                .fontSize(14)
                .fontColor(this.palette().textPrimary)
              Text(this.profile.repoUrl)
                .layoutWeight(1)
                .textAlign(TextAlign.End)
                .fontSize(11)
                .fontFamily('monospace')
                .fontColor(this.palette().textMuted)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
            }
            .width('100%')
            .padding({ left: 16, right: 16, top: 14, bottom: 14 })
            .onClick(() => {
              copyToClipboard(this.profile.repoUrl, '开源仓库地址已复制');
            })
          }
          .width('100%')
          .backgroundColor(this.palette().bgCard)
          .borderRadius(14)
          .shadow(getCardShadow(this.isDark))

          // Developer options section
          Column({ space: 6 }) {
            Text('开发者选项')
              .fontSize(12)
              .fontColor(this.palette().textMuted)
              .padding({ left: 6 })

            Row({ space: 12 }) {
              Column({ space: 2 }) {
                Text('模拟加载异常')
                  .fontSize(14)
                  .fontColor(this.palette().textPrimary)
                Text('开启后列表与 Agent 模拟网络超时，用于异常重试演示')
                  .fontSize(11)
                  .fontColor(this.palette().textMuted)
              }
              .alignItems(HorizontalAlign.Start)
              .layoutWeight(1)

              Toggle({ type: ToggleType.Switch, isOn: this.simulateError })
                .onChange(async (isOn: boolean) => {
                  this.simulateError = isOn;
                  await PrefsHelper.getInstance().setSimulateLoadError(isOn);
                  showToast(isOn ? '已开启模拟加载异常' : '已关闭模拟加载异常');
                })
            }
            .width('100%')
            .padding(16)
            .backgroundColor(this.palette().bgCard)
            .borderRadius(14)
            .shadow(getCardShadow(this.isDark))
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)
        }
        .width('100%')
        .constraintSize({ maxWidth: 720 })
        .padding({ left: 16, right: 16, bottom: 24 })
      }
      .layoutWeight(1)
      .align(Alignment.Top)
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.palette().bgPage)
  }
}
