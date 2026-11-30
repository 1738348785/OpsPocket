import { router } from '@kit.ArkUI';
import { common } from '@kit.AbilityKit';
import { AppColors, ProjectMeta } from '../../common/Constants';
import { ThemePalette, getCardShadow, getPalette } from '../../common/ThemeManager';
import { copyToClipboard, openExternalUrl, showToast } from '../../common/Utils';
import { PrefsHelper } from '../../database/PrefsHelper';

@Entry
@Component
struct AboutPage {
  @StorageProp('darkMode') isDark: boolean = false;
  @State simulateError: boolean = false;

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
      this.simulateError = await PrefsHelper.getInstance().getSimulateLoadError();
    } catch (_err) {
      // Keep default state if storage is unavailable
    }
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

            Text(ProjectMeta.APP_NAME)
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

          // Fixed open-source repository & author card
          Column({ space: 0 }) {
            Row({ space: 10 }) {
              Text('开发者')
                .fontSize(14)
                .fontColor(this.palette().textPrimary)
              Blank()
              Text(`@${ProjectMeta.GITHUB_USER}`)
                .fontSize(13)
                .fontFamily('monospace')
                .fontColor(this.palette().textSecondary)
            }
            .width('100%')
            .padding({ left: 16, right: 16, top: 14, bottom: 14 })

            Divider().color(this.palette().border).strokeWidth(0.5).margin({ left: 16, right: 16 })

            Row({ space: 10 }) {
              Text('GitHub 主页')
                .fontSize(14)
                .fontColor(this.palette().textPrimary)
              Blank()
              Text(`@${ProjectMeta.GITHUB_USER}  ›`)
                .fontSize(13)
                .fontColor(this.palette().textMuted)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
            }
            .width('100%')
            .padding({ left: 16, right: 16, top: 14, bottom: 14 })
            .onClick(() => {
              this.openUrl(ProjectMeta.GITHUB_URL);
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
              this.openUrl(ProjectMeta.REPO_URL);
            })

            Divider().color(this.palette().border).strokeWidth(0.5).margin({ left: 16, right: 16 })

            Row({ space: 10 }) {
              Text('复制仓库地址')
                .fontSize(14)
                .fontColor(this.palette().textPrimary)
              Text(ProjectMeta.REPO_URL)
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
              copyToClipboard(ProjectMeta.REPO_URL, '开源仓库地址已复制');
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
