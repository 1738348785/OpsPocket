import { hilog } from '@kit.PerformanceAnalysisKit';
import { describe, it, expect } from '@ohos/hypium';

export default function abilityTest() {
  describe('ActsAbilityTest', () => {
    it('assertBundleBasic', 0, () => {
      hilog.info(0x0000, 'OpsPocketTest', '%{public}s', 'abilityTest begin');
      const appName: string = 'OpsPocket';
      expect(appName).assertContain('Ops');
      expect(appName).assertEqual('OpsPocket');
    });
  });
}
