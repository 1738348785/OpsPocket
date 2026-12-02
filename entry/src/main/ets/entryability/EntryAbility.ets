import { AbilityConstant, UIAbility, Want } from '@kit.AbilityKit';
import { window } from '@kit.ArkUI';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { PrefsHelper } from '../database/PrefsHelper';
import { RdbHelper } from '../database/RdbHelper';
import { BREAKPOINT_KEY } from '../common/BreakpointSystem';
import { THEME_KEY } from '../common/ThemeManager';
import { TERMINAL_SESSIONS_TICK_KEY, TerminalSessionManager } from '../services/TerminalSessionManager';

const DOMAIN: number = 0x0001;
const TAG: string = 'OpsPocket';

export default class EntryAbility extends UIAbility {
  onCreate(_want: Want, _launchParam: AbilityConstant.LaunchParam): void {
    hilog.info(DOMAIN, TAG, 'EntryAbility onCreate');
  }

  onDestroy(): void {
    hilog.info(DOMAIN, TAG, 'EntryAbility onDestroy');
    TerminalSessionManager.getInstance().closeAllSessions();
  }

  async onWindowStageCreate(windowStage: window.WindowStage): Promise<void> {
    hilog.info(DOMAIN, TAG, 'EntryAbility onWindowStageCreate');
    AppStorage.setOrCreate<string>(BREAKPOINT_KEY, 'sm');
    AppStorage.setOrCreate<boolean>(THEME_KEY, false);
    AppStorage.setOrCreate<number>(TERMINAL_SESSIONS_TICK_KEY, 0);
    try {
      await PrefsHelper.getInstance().init(this.context);
      await RdbHelper.getInstance().init(this.context);
      const isDark: boolean = await PrefsHelper.getInstance().getDarkMode();
      AppStorage.setOrCreate<boolean>(THEME_KEY, isDark);
    } catch (err) {
      hilog.error(DOMAIN, TAG, 'Storage init failed: %{public}s', JSON.stringify(err));
    }

    windowStage.loadContent('pages/Index', (err) => {
      if (err.code) {
        hilog.error(DOMAIN, TAG, 'Failed to load Index: %{public}s', JSON.stringify(err));
        return;
      }
      hilog.info(DOMAIN, TAG, 'Loaded pages/Index successfully');
    });
  }

  onWindowStageDestroy(): void {
    hilog.info(DOMAIN, TAG, 'EntryAbility onWindowStageDestroy');
  }

  onForeground(): void {
    hilog.info(DOMAIN, TAG, 'EntryAbility onForeground');
  }

  onBackground(): void {
    hilog.info(DOMAIN, TAG, 'EntryAbility onBackground');
  }
}
