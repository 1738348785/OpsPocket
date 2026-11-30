import { AppColors } from '../common/Constants';
import { ThemePalette, getPalette } from '../common/ThemeManager';

@Component
export struct LoadingStateView {
  @StorageProp('darkMode') isDark: boolean = false;
  @Prop message: string = '正在加载数据...';

  build() {
    Column({ space: 12 }) {
      LoadingProgress()
        .width(42)
        .height(42)
        .color(this.palette().primary)
      Text(this.message)
        .fontSize(14)
        .fontColor(this.palette().textSecondary)
    }
    .width('100%')
    .padding({ top: 64, bottom: 64 })
    .justifyContent(FlexAlign.Center)
    .alignItems(HorizontalAlign.Center)
  }

  private palette(): ThemePalette {
    return getPalette(this.isDark);
  }
}

@Component
export struct EmptyStateView {
  @StorageProp('darkMode') isDark: boolean = false;
  @Prop title: string = '暂无数据';
  @Prop subtitle: string = '请尝试调整筛选条件或新建记录';
  @Prop actionLabel: string = '';
  onAction?: () => void;

  build() {
    Column({ space: 10 }) {
      Text('∅')
        .fontSize(38)
        .fontWeight(FontWeight.Bold)
        .fontColor(this.palette().textMuted)
      Text(this.title)
        .fontSize(16)
        .fontWeight(FontWeight.Medium)
        .fontColor(this.palette().textPrimary)
      Text(this.subtitle)
        .fontSize(13)
        .fontColor(this.palette().textSecondary)
        .textAlign(TextAlign.Center)
        .padding({ left: 24, right: 24 })
      if (this.actionLabel !== '' && this.onAction !== undefined) {
        Button(this.actionLabel)
          .fontSize(13)
          .height(36)
          .backgroundColor(this.palette().primaryLight)
          .fontColor(this.palette().primary)
          .borderRadius(18)
          .margin({ top: 6 })
          .onClick(() => {
            if (this.onAction !== undefined) {
              this.onAction();
            }
          })
      }
    }
    .width('100%')
    .padding({ top: 56, bottom: 56 })
    .justifyContent(FlexAlign.Center)
    .alignItems(HorizontalAlign.Center)
  }

  private palette(): ThemePalette {
    return getPalette(this.isDark);
  }
}

@Component
export struct ErrorRetryView {
  @StorageProp('darkMode') isDark: boolean = false;
  @Prop message: string = '加载失败，请稍后重试';
  onRetry?: () => void;

  build() {
    Column({ space: 12 }) {
      Text('!')
        .width(42)
        .height(42)
        .textAlign(TextAlign.Center)
        .fontSize(24)
        .fontWeight(FontWeight.Bold)
        .fontColor(AppColors.DANGER)
        .backgroundColor(this.palette().dangerBg)
        .borderRadius(21)
      Text('数据加载失败')
        .fontSize(16)
        .fontWeight(FontWeight.Medium)
        .fontColor(this.palette().textPrimary)
      Text(this.message)
        .fontSize(13)
        .fontColor(this.palette().textSecondary)
        .textAlign(TextAlign.Center)
        .padding({ left: 24, right: 24 })
      if (this.onRetry !== undefined) {
        Button('点击重试')
          .fontSize(14)
          .height(38)
          .backgroundColor(this.palette().primary)
          .fontColor(Color.White)
          .borderRadius(19)
          .onClick(() => {
            if (this.onRetry !== undefined) {
              this.onRetry();
            }
          })
      }
    }
    .width('100%')
    .padding({ top: 56, bottom: 56 })
    .justifyContent(FlexAlign.Center)
    .alignItems(HorizontalAlign.Center)
  }

  private palette(): ThemePalette {
    return getPalette(this.isDark);
  }
}
