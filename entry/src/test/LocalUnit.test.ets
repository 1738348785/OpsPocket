import { describe, it, expect } from '@ohos/hypium';
import { parseAnsiTextToLines, appendAnsiStreamChunk } from '../main/ets/common/AnsiParser';
import { formatBytes, isDangerousCommand, padTwo } from '../main/ets/common/Utils';

export default function localUnitTest() {
  describe('OpsPocketLocalUnitTest', () => {
    it('padTwoFormatsSingleAndDoubleDigits', 0, () => {
      expect(padTwo(3)).assertEqual('03');
      expect(padTwo(12)).assertEqual('12');
    });

    it('formatBytesFormatsUnits', 0, () => {
      expect(formatBytes(512)).assertEqual('512 B');
      expect(formatBytes(2048)).assertEqual('2.0 KB');
    });

    it('isDangerousCommandDetectsBlacklist', 0, () => {
      expect(isDangerousCommand('rm -rf /var/log').length > 0).assertTrue();
      expect(isDangerousCommand('ls -la').length).assertEqual(0);
    });

    it('parseAnsiTextStripsEscapeSequences', 0, () => {
      const lines = parseAnsiTextToLines('\x1b[32m[OK] nginx running\x1b[0m\n', 1);
      expect(lines.length).assertEqual(1);
      expect(lines[0].text).assertEqual('[OK] nginx running');
    });

    it('appendAnsiStreamChunkBuffersPartialLine', 0, () => {
      const first = appendAnsiStreamChunk('hello ', null, 1);
      expect(first.completedLines.length).assertEqual(0);
      expect(first.pendingLine?.text).assertEqual('hello ');

      const second = appendAnsiStreamChunk('world\n', first.pendingLine, first.nextId);
      expect(second.completedLines.length).assertEqual(1);
      expect(second.completedLines[0].text).assertEqual('hello world');
      expect(second.pendingLine).assertNull();
    });
  });
}
