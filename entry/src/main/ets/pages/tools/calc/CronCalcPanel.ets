import { AppColors } from '../../../common/Constants';
import { ThemePalette, getCardShadow, getPalette } from '../../../common/ThemeManager';
import { copyToClipboard, showToast } from '../../../common/Utils';
import { ToolHistoryDao } from '../../../database/ToolHistoryDao';

@Component
export struct CronCalcPanel {
  @StorageProp('darkMode') isDark: boolean = false;
  @State cronMin: string = '0';
  @State cronHour: string = '3';
  @State cronDom: string = '*';
  @State cronMon: string = '*';
  @State cronDow: string = '*';

  private palette(): ThemePalette {
    return getPalette(this.isDark);
  }

  private getCronExpr(): string {
    return `${this.cronMin} ${this.cronHour} ${this.cronDom} ${this.cronMon} ${this.cronDow}`;
  }

  private getCronDesc(): string {
    const expr: string = this.getCronExpr();
    if (expr === '* * * * *') {
      return '每分钟执行一次';
    }
    if (expr === '*/5 * * * *') {
      return '每隔 5 分钟执行一次';
    }
    if (expr === '0 * * * *') {
      return '每小时整点执行一次';
    }
    if (expr === '0 3 * * *') {
      return '每天凌晨 03:00 执行（适合备份/日志轮转）';
    }
    if (expr === '0 9 * * 1') {
      return '每周一上午 09:00 执行';
    }
    if (expr === '0 0 1 * *') {
      return '每月 1 日零点执行（月度归档）';
    }
    return `Cron 计划：分(${this.cronMin}) 时(${this.cronHour}) 日(${this.cronDom}) 月(${this.cronMon}) 周(${this.cronDow})`;
  }

  build() {
    Column({ space: 12 }) {
      Text(this.getCronExpr())
        .width('100%')
        .padding(14)
        .fontSize(22)
        .fontWeight(FontWeight.Bold)
        .fontFamily('monospace')
        .fontColor(AppColors.TEXT_TERMINAL_GREEN)
        .backgroundColor(AppColors.BG_TERMINAL)
        .borderRadius(10)
        .textAlign(TextAlign.Center)

      Text(this.getCronDesc())
        .width('100%')
        .padding(12)
        .fontSize(13)
        .fontColor(this.palette().primary)
        .backgroundColor(this.palette().primaryLight)
        .borderRadius(10)

      Row({ space: 6 }) {
        Button('每分钟')
          .layoutWeight(1)
          .height(32)
          .fontSize(11)
          .backgroundColor(this.palette().bgCard)
          .fontColor(this.palette().textPrimary)
          .onClick(() => {
            this.cronMin = '*'; this.cronHour = '*'; this.cronDom = '*'; this.cronMon = '*'; this.cronDow = '*';
          })
        Button('每5分钟')
          .layoutWeight(1)
          .height(32)
          .fontSize(11)
          .backgroundColor(this.palette().bgCard)
          .fontColor(this.palette().textPrimary)
          .onClick(() => {
            this.cronMin = '*/5'; this.cronHour = '*'; this.cronDom = '*'; this.cronMon = '*'; this.cronDow = '*';
          })
        Button('每小时')
          .layoutWeight(1)
          .height(32)
          .fontSize(11)
          .backgroundColor(this.palette().bgCard)
          .fontColor(this.palette().textPrimary)
          .onClick(() => {
            this.cronMin = '0'; this.cronHour = '*'; this.cronDom = '*'; this.cronMon = '*'; this.cronDow = '*';
          })
      }

      Row({ space: 6 }) {
        Button('每天03:00')
          .layoutWeight(1)
          .height(32)
          .fontSize(11)
          .backgroundColor(this.palette().bgCard)
          .fontColor(this.palette().textPrimary)
          .onClick(() => {
            this.cronMin = '0'; this.cronHour = '3'; this.cronDom = '*'; this.cronMon = '*'; this.cronDow = '*';
          })
        Button('每周一09:00')
          .layoutWeight(1)
          .height(32)
          .fontSize(11)
          .backgroundColor(this.palette().bgCard)
          .fontColor(this.palette().textPrimary)
          .onClick(() => {
            this.cronMin = '0'; this.cronHour = '9'; this.cronDom = '*'; this.cronMon = '*'; this.cronDow = '1';
          })
        Button('每月1日0点')
          .layoutWeight(1)
          .height(32)
          .fontSize(11)
          .backgroundColor(this.palette().bgCard)
          .fontColor(this.palette().textPrimary)
          .onClick(() => {
            this.cronMin = '0'; this.cronHour = '0'; this.cronDom = '1'; this.cronMon = '*'; this.cronDow = '*';
          })
      }

      Column({ space: 8 }) {
        Row({ space: 8 }) {
          TextInput({ placeholder: '分', text: this.cronMin }).layoutWeight(1).height(38).fontColor(this.palette().textPrimary).placeholderColor(this.palette().textMuted).backgroundColor(this.palette().bgInput).onChange((v: string) => { this.cronMin = v; })
          TextInput({ placeholder: '时', text: this.cronHour }).layoutWeight(1).height(38).fontColor(this.palette().textPrimary).placeholderColor(this.palette().textMuted).backgroundColor(this.palette().bgInput).onChange((v: string) => { this.cronHour = v; })
          TextInput({ placeholder: '日', text: this.cronDom }).layoutWeight(1).height(38).fontColor(this.palette().textPrimary).placeholderColor(this.palette().textMuted).backgroundColor(this.palette().bgInput).onChange((v: string) => { this.cronDom = v; })
          TextInput({ placeholder: '月', text: this.cronMon }).layoutWeight(1).height(38).fontColor(this.palette().textPrimary).placeholderColor(this.palette().textMuted).backgroundColor(this.palette().bgInput).onChange((v: string) => { this.cronMon = v; })
          TextInput({ placeholder: '周', text: this.cronDow }).layoutWeight(1).height(38).fontColor(this.palette().textPrimary).placeholderColor(this.palette().textMuted).backgroundColor(this.palette().bgInput).onChange((v: string) => { this.cronDow = v; })
        }
        Text('顺序：分 (0-59)  时 (0-23)  日 (1-31)  月 (1-12)  周 (0-6)')
          .fontSize(11)
          .fontColor(this.palette().textMuted)
      }
      .padding(12)
      .backgroundColor(this.palette().bgCard)
      .borderRadius(12)
      .shadow(getCardShadow(this.isDark))

      Row({ space: 8 }) {
        Button('复制 Cron')
          .layoutWeight(1)
          .height(38)
          .backgroundColor(this.palette().bgCard)
          .fontColor(this.palette().textPrimary)
          .onClick(() => {
            copyToClipboard(this.getCronExpr(), '已复制 Cron 表达式');
          })
        Button('保存记录')
          .layoutWeight(1)
          .height(38)
          .backgroundColor(this.palette().primary)
          .fontColor(Color.White)
          .onClick(async () => {
            await ToolHistoryDao.insert({
              id: 0,
              toolType: 'cron',
              inputSummary: this.getCronExpr(),
              outputSummary: this.getCronDesc(),
              createdAt: Date.now()
            });
            showToast('已保存至工具历史');
          })
      }
    }
  }
}
