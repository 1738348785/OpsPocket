import { describe, it, expect } from '@ohos/hypium';
import { parseAnsiTextToLines, appendAnsiStreamChunk } from '../main/ets/common/AnsiParser';
import { formatBytes, isDangerousCommand, padTwo } from '../main/ets/common/Utils';
import { isLocalApiEndpoint, normalizeBaseUrl, parseModelIdsFromJson } from '../main/ets/model/AgentModel';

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

    it('normalizeBaseUrlAndLocalDetection', 0, () => {
      expect(normalizeBaseUrl(' https://api.deepseek.com/v1/// ')).assertEqual('https://api.deepseek.com/v1');
      expect(isLocalApiEndpoint('http://10.0.2.2:11434/v1')).assertTrue();
      expect(isLocalApiEndpoint('http://127.0.0.1:8000/v1')).assertTrue();
      expect(isLocalApiEndpoint('https://api.deepseek.com/v1')).assertFalse();
    });

    it('parseModelIdsSupportsOpenAiAndOllamaPayloads', 0, () => {
      const openAiJson: string = '{"object":"list","data":[{"id":"deepseek-reasoner"},{"id":"deepseek-chat"},{"id":"deepseek-chat"}]}';
      const parsedOpenAi: string[] = parseModelIdsFromJson(openAiJson);
      expect(parsedOpenAi.length).assertEqual(2);
      expect(parsedOpenAi[0]).assertEqual('deepseek-chat');
      expect(parsedOpenAi[1]).assertEqual('deepseek-reasoner');

      const ollamaJson: string = '{"models":[{"name":"qwen3:14b"},{"name":"llama3.3:latest"}]}';
      const parsedOllama: string[] = parseModelIdsFromJson(ollamaJson);
      expect(parsedOllama.length).assertEqual(2);
      expect(parsedOllama[0]).assertEqual('llama3.3:latest');
      expect(parsedOllama[1]).assertEqual('qwen3:14b');
    });
  });
}
