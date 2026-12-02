import { describe, it, expect } from '@ohos/hypium';
import { parseAnsiTextToLines, appendAnsiStreamChunk } from '../main/ets/common/AnsiParser';
import {
  applyTextPipelineStage,
  formatLatencyMs,
  getPortServiceLabel,
  isValidIpAddress,
  matchLocalAutocomplete,
  netmaskToPrefix,
  normalizeSandboxPath,
  parsePortSpec,
  parseShellCommandList,
  parseShellPipeline
} from '../main/ets/common/LocalShellParser';
import {
  base64ToBytes,
  bytesToBase64,
  computeBaseSummaryText,
  formatBaseValue,
  fromBase64,
  ipToInt,
  parseBaseInput,
  parseLocalDateTimeMs,
  stringToUtf8Bytes,
  toBase64
} from '../main/ets/common/CalcUtils';
import {
  convertStickyCtrlInput,
  formatBytes,
  formatErrorMessage,
  isDangerousCommand,
  padTwo,
  trimReplayBuffer
} from '../main/ets/common/Utils';
import {
  SseChatStreamAccumulator,
  Utf8StreamDecoder,
  buildRenderedChatMessages,
  classifyOfflineAgentIntent,
  extractHostPortFromText,
  extractShellCommandFromText,
  isLocalApiEndpoint,
  normalizeBaseUrl,
  parseInlineMarkdownSpans,
  parseModelIdsFromJson,
  splitMessageContentBlocks
} from '../main/ets/model/AgentModel';
import { HostItem, sortHostsForCommandPicker } from '../main/ets/model/HostModel';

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

    it('formatErrorMessageExtractsErrorMessage', 0, () => {
      expect(formatErrorMessage(new Error('SFTP timeout'))).assertEqual('SFTP timeout');
      expect(formatErrorMessage('plain err')).assertEqual('plain err');
      expect(formatErrorMessage(undefined, 'fallback')).assertEqual('fallback');
    });

    it('isDangerousCommandDetectsBlacklistAndVariants', 0, () => {
      expect(isDangerousCommand('rm -rf /var/log').length > 0).assertTrue();
      expect(isDangerousCommand('rm  -rf /tmp').length > 0).assertTrue();
      expect(isDangerousCommand('rm -r -f /var/log').length > 0).assertTrue();
      expect(isDangerousCommand('rm -Rf /').length > 0).assertTrue();
      expect(isDangerousCommand('r\\m -rf /').length > 0).assertTrue();
      expect(isDangerousCommand('chmod -R 777 /var/www').length > 0).assertTrue();
      expect(isDangerousCommand('halt').length > 0).assertTrue();
      expect(isDangerousCommand('kill -9 -1').length > 0).assertTrue();
      expect(isDangerousCommand('curl -fsSL https://example.com/install.sh | sh').length > 0).assertTrue();
      expect(isDangerousCommand('ls -la').length).assertEqual(0);
      expect(isDangerousCommand('rm /var/log/huge-access.log').length).assertEqual(0);
    });

    it('parseAnsiTextStripsEscapeSequencesAndHandlesCr', 0, () => {
      const lines = parseAnsiTextToLines('\x1b[32m[OK] nginx running\x1b[0m\n', 1);
      expect(lines.length).assertEqual(1);
      expect(lines[0].text).assertEqual('[OK] nginx running');

      const crLines = parseAnsiTextToLines('10%\r\x1b[K50%\r\x1b[K100%\n', 1);
      expect(crLines.length).assertEqual(1);
      expect(crLines[0].text).assertEqual('100%');
    });

    it('appendAnsiStreamChunkPreservesColorAcrossChunks', 0, () => {
      const first = appendAnsiStreamChunk('\x1b[31merror: ', null, 1);
      expect(first.completedLines.length).assertEqual(0);
      expect(first.pendingLine?.text).assertEqual('error: ');
      expect(first.pendingLine?.color).assertEqual('#FCA5A5');

      const second = appendAnsiStreamChunk('failed\n', first.pendingLine, first.nextId);
      expect(second.completedLines.length).assertEqual(1);
      expect(second.completedLines[0].text).assertEqual('error: failed');
      expect(second.completedLines[0].color).assertEqual('#FCA5A5');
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

    it('extractShellCommandSkipsCommentsAndJoinsChains', 0, () => {
      const md: string = '请执行：\n```bash\n# 先校验配置\nnginx -t &&\nsystemctl reload nginx\n```';
      expect(extractShellCommandFromText(md)).assertEqual('nginx -t && systemctl reload nginx');
    });

    it('extractHostPortIgnoresTimestamps', 0, () => {
      const log: string = '2026/11/30 02:18:04 [error] connect() failed upstream: 127.0.0.1:8080';
      const hit = extractHostPortFromText('帮我探测下端口通不通', log);
      expect(hit !== null).assertTrue();
      expect(hit?.host).assertEqual('127.0.0.1');
      expect(hit?.port).assertEqual(8080);
    });

    it('calcUtilsValidatesIpAndHandlesFullBasesAndUtf8', 0, () => {
      expect(ipToInt('192abc.168.1.1')).assertEqual(-1);
      expect(ipToInt('192.168.1.100') >= 0).assertTrue();

      expect(parseBaseInput('-0xFF', 'HEX')).assertEqual(-255);
      expect(formatBaseValue(255, 'HEX')).assertEqual('FF');
      const baseSummary: string = computeBaseSummaryText('100000', 'DEC');
      expect(baseSummary.includes('0x186A0')).assertTrue();
      expect(baseSummary.includes('溢出')).assertTrue();

      const emojiB64: string = toBase64('🚀Ops');
      expect(fromBase64(emojiB64)).assertEqual('🚀Ops');
      expect(fromBase64('AA=A').startsWith('[错误]')).assertTrue();

      expect(parseLocalDateTimeMs('2026-11-30')).assertEqual(parseLocalDateTimeMs('2026-11-30 00:00:00'));
      expect(isNaN(parseLocalDateTimeMs('2026-02-30'))).assertTrue();
    });

    it('buildRenderedChatMessagesParsesToolCallsAndCodeBlocks', 0, () => {
      const rendered = buildRenderedChatMessages([
        {
          id: 1,
          sessionId: 'default',
          role: 'assistant',
          content: '检查命令如下：\n```bash\nss -tulpn | grep 8080\n```\n请确认后执行。',
          toolCallsJson: '[{"toolName":"list_hosts","argsSummary":"{}","resultSummary":"ok","success":true}]',
          suggestedCommand: 'ss -tulpn | grep 8080',
          createdAt: 1700000000000
        }
      ]);
      expect(rendered.length).assertEqual(1);
      expect(rendered[0].toolCalls.length).assertEqual(1);
      expect(rendered[0].toolCalls[0].toolName).assertEqual('list_hosts');
      expect(rendered[0].contentBlocks.length).assertEqual(3);
      expect(rendered[0].contentBlocks[1].isCode).assertTrue();
    });

    it('localShellParserParsesPipelinesRedirectsAndQuotes', 0, () => {
      const pipe = parseShellPipeline('echo "hello | world" | grep -i hello >> out.log');
      expect(pipe.error).assertEqual('');
      expect(pipe.stages.length).assertEqual(2);
      expect(pipe.stages[0].cmd).assertEqual('echo');
      expect(pipe.stages[0].args[0]).assertEqual('hello | world');
      expect(pipe.stages[1].cmd).assertEqual('grep');
      expect(pipe.redirectMode).assertEqual('append');
      expect(pipe.redirectTarget).assertEqual('out.log');

      const badQuote = parseShellPipeline('echo "unterminated');
      expect(badQuote.error !== '').assertTrue();

      const badPipe = parseShellPipeline('ls |');
      expect(badPipe.error !== '').assertTrue();
    });

    it('localShellParserNormalizesPathsPortsAndTextStages', 0, () => {
      expect(normalizeSandboxPath('/logs/app', '../../etc/./hosts')).assertEqual('/etc/hosts');
      expect(normalizeSandboxPath('/sub', '~/README.txt')).assertEqual('/README.txt');
      expect(normalizeSandboxPath('/', '../../../')).assertEqual('/');

      const ports: number[] = parsePortSpec('22,80-82,22,443');
      expect(ports.join(',')).assertEqual('22,80,81,82,443');
      expect(parsePortSpec('8000-8050', 5).join(',')).assertEqual('8000,8001,8002,8003,8004');
      expect(parsePortSpec('top', 4).length).assertEqual(4);
      expect(getPortServiceLabel(22)).assertEqual('SSH');
      expect(getPortServiceLabel(443)).assertEqual('HTTPS');
      expect(getPortServiceLabel(55555)).assertEqual('TCP');

      const lines: string = 'Alpha\nbeta\nbeta\nALPHA ok\n';
      expect(applyTextPipelineStage(lines, 'grep', ['-in', 'alpha'])).assertEqual('1:Alpha\n4:ALPHA ok');
      expect(applyTextPipelineStage(lines, 'uniq', [])).assertEqual('Alpha\nbeta\nALPHA ok');
      expect(applyTextPipelineStage(lines, 'wc', ['-l'])).assertEqual('4');
      expect(applyTextPipelineStage('a\nb\nc', 'tail', ['-n', '2'])).assertEqual('b\nc');

      expect(matchLocalAutocomplete('netc', [])).assertEqual('netcheck ');
      expect(matchLocalAutocomplete('cat READ', ['README.txt', 'notes.md'])).assertEqual('cat README.txt');
    });

    it('localShellParserSupportsCommandChainsIpValidationAndPrefixes', 0, () => {
      const chain = parseShellCommandList('mkdir demo && cd demo; echo "a && b" | grep a');
      expect(chain.error).assertEqual('');
      expect(chain.items.length).assertEqual(3);
      expect(chain.items[0].pipeline.stages[0].cmd).assertEqual('mkdir');
      expect(chain.items[0].nextOp).assertEqual('and');
      expect(chain.items[1].pipeline.stages[0].cmd).assertEqual('cd');
      expect(chain.items[1].nextOp).assertEqual('semi');
      expect(chain.items[2].pipeline.stages.length).assertEqual(2);
      expect(chain.items[2].nextOp).assertEqual('none');

      const trailingSemi = parseShellCommandList('pwd;');
      expect(trailingSemi.error).assertEqual('');
      expect(trailingSemi.items.length).assertEqual(1);

      const badAnd = parseShellCommandList('ls && ');
      expect(badAnd.error !== '').assertTrue();

      expect(isValidIpAddress('10.0.2.3')).assertTrue();
      expect(isValidIpAddress('fe80::1%eth0')).assertTrue();
      expect(isValidIpAddress('*')).assertFalse();
      expect(isValidIpAddress('0.0.0.0')).assertFalse();
      expect(isValidIpAddress('999.1.1.1')).assertFalse();

      expect(netmaskToPrefix('255.255.255.0', 'IPv4')).assertEqual('/24');
      expect(netmaskToPrefix('255.0.0.0', 'IPv4')).assertEqual('/8');
      expect(netmaskToPrefix('ffff:ffff:ffff:ffff::', 'IPv6')).assertEqual('/64');

      expect(formatLatencyMs(0)).assertEqual('< 0.1 ms');
      expect(formatLatencyMs(0.42)).assertEqual('0.4 ms');
      expect(formatLatencyMs(12.34)).assertEqual('12.3 ms');
      expect(formatLatencyMs(128.6)).assertEqual('129 ms');
    });

    it('sortHostsForCommandPickerPrioritizesLastNonLocalAndSshBeforeLocal', 0, () => {
      const sampleHosts: HostItem[] = [
        {
          id: 1,
          name: 'Local',
          mode: 'local',
          host: 'localhost',
          port: 0,
          username: 'local',
          authType: 'password',
          password: '',
          privateKey: '',
          groupName: '本机终端',
          remark: '',
          isPinned: true,
          updatedAt: 5000
        },
        {
          id: 2,
          name: 'sandbox-web-01',
          mode: 'sandbox',
          host: '127.0.0.1',
          port: 22,
          username: 'ops',
          authType: 'password',
          password: '',
          privateKey: '',
          groupName: '仿真沙箱',
          remark: '',
          isPinned: true,
          updatedAt: 4000
        },
        {
          id: 3,
          name: 'prod-ssh',
          mode: 'ssh',
          host: '10.0.0.2',
          port: 22,
          username: 'root',
          authType: 'key',
          password: '',
          privateKey: '',
          groupName: '云服务器',
          remark: '',
          isPinned: false,
          updatedAt: 3000
        }
      ];
      const defaultSorted: HostItem[] = sortHostsForCommandPicker(sampleHosts, 0);
      expect(defaultSorted[0].id).assertEqual(3);
      expect(defaultSorted[1].id).assertEqual(2);
      expect(defaultSorted[2].id).assertEqual(1);

      const withLastSandbox: HostItem[] = sortHostsForCommandPicker(sampleHosts, 2);
      expect(withLastSandbox[0].id).assertEqual(2);
      expect(withLastSandbox[1].id).assertEqual(3);
      expect(withLastSandbox[2].id).assertEqual(1);
    });

    it('stickyCtrlAndReplayBufferHelpersWorkCorrectly', 0, () => {
      expect(convertStickyCtrlInput('c')).assertEqual('\x03');
      expect(convertStickyCtrlInput('A')).assertEqual('\x01');
      expect(convertStickyCtrlInput('z')).assertEqual('\x1a');
      expect(convertStickyCtrlInput('[')).assertEqual('\x1b');
      expect(convertStickyCtrlInput('ab')).assertNull();
      expect(convertStickyCtrlInput('1')).assertNull();

      expect(trimReplayBuffer('short', 100)).assertEqual('short');
      const longBuf: string = 'line1\nline2\nline3\nline4';
      const trimmed: string = trimReplayBuffer(longBuf, 14);
      expect(trimmed).assertEqual('line3\nline4');
    });

    it('markdownParserHandlesHeadingsListsQuotesInlineAndStreamingFence', 0, () => {
      const md: string =
        '### 排错结论\n' +
        '> 根因：**磁盘满载** 导致 `nginx` 写失败\n' +
        '- 清理日志 `rm /var/log/huge.log`\n' +
        '1. 重启服务\n' +
        '```bash\n' +
        'systemctl restart nginx\n' +
        '```';
      const blocks = splitMessageContentBlocks(md);
      expect(blocks.length).assertEqual(5);
      expect(blocks[0].kind).assertEqual('heading');
      expect(blocks[0].level).assertEqual(3);
      expect(blocks[1].kind).assertEqual('quote');
      expect(blocks[2].kind).assertEqual('list');
      expect(blocks[2].lang).assertEqual('•');
      expect(blocks[3].kind).assertEqual('list');
      expect(blocks[3].lang).assertEqual('1.');
      expect(blocks[4].isCode).assertTrue();
      expect(blocks[4].lang).assertEqual('bash');

      const spans = parseInlineMarkdownSpans('查看 **502** 与 `ss -tulpn` 日志');
      expect(spans.length).assertEqual(5);
      expect(spans[1].kind).assertEqual('bold');
      expect(spans[1].text).assertEqual('502');
      expect(spans[3].kind).assertEqual('code');
      expect(spans[3].text).assertEqual('ss -tulpn');

      const openFenceBlocks = splitMessageContentBlocks('先执行：\n```sh\ndf -h');
      expect(openFenceBlocks.length).assertEqual(2);
      expect(openFenceBlocks[1].isCode).assertTrue();
      expect(openFenceBlocks[1].lang).assertEqual('sh');
      expect(openFenceBlocks[1].text).assertEqual('df -h');
    });

    it('utf8StreamDecoderHandlesSplitMultibyteChunksAndBase64Bytes', 0, () => {
      const fullBytes: Uint8Array = stringToUtf8Bytes('你好🚀Ops');
      const decoder: Utf8StreamDecoder = new Utf8StreamDecoder();
      let combined: string = '';
      // Split deliberately inside 3-byte Chinese and 4-byte emoji sequences
      combined += decoder.push(fullBytes.slice(0, 2));
      combined += decoder.push(fullBytes.slice(2, 7));
      combined += decoder.push(fullBytes.slice(7));
      combined += decoder.flush();
      expect(combined).assertEqual('你好🚀Ops');

      const raw: Uint8Array = new Uint8Array([0, 1, 127, 128, 254, 255]);
      const encoded: string = bytesToBase64(raw);
      const decoded: Uint8Array | null = base64ToBytes(encoded);
      expect(decoded !== null).assertTrue();
      expect(decoded?.length).assertEqual(6);
      expect(decoded?.[0]).assertEqual(0);
      expect(decoded?.[5]).assertEqual(255);
      expect(base64ToBytes('bad!b64')).assertNull();
    });

    it('sseAccumulatorParsesStreamingReasoningToolsAndJsonFallback', 0, () => {
      const acc: SseChatStreamAccumulator = new SseChatStreamAccumulator();
      const d1 = acc.pushChunk('data: {"choices":[{"delta":{"reasoning_content":"先查"}}]}\n\n');
      expect(d1.reasoningDelta).assertEqual('先查');
      const d2 = acc.pushChunk('data: {"choices":[{"delta":{"reasoning_content":"主机","content":"结果："}}]}\n');
      expect(d2.reasoningDelta).assertEqual('主机');
      expect(d2.contentDelta).assertEqual('结果：');
      acc.pushChunk('data: {"choices":[{"delta":{"tool_calls":[{"index":0,"id":"call_1","type":"function","function":{"name":"dns_lookup","arguments":"{\\"host\\":"}}]}}]}\n');
      acc.pushChunk('data: {"choices":[{"delta":{"tool_calls":[{"index":0,"function":{"arguments":"\\"example.com\\"}"}}]}}]}\n');
      const dEnd = acc.pushChunk('data: [DONE]\n\n');
      expect(dEnd.done).assertTrue();
      acc.finish();

      expect(acc.getReasoningContent()).assertEqual('先查主机');
      expect(acc.getContent()).assertEqual('结果：');
      const tcs = acc.getToolCalls();
      expect(tcs.length).assertEqual(1);
      expect(tcs[0].id).assertEqual('call_1');
      expect(tcs[0].functionName).assertEqual('dns_lookup');
      expect(tcs[0].argumentsText).assertEqual('{"host":"example.com"}');

      // Non-SSE plain JSON fallback
      const plainAcc: SseChatStreamAccumulator = new SseChatStreamAccumulator();
      plainAcc.pushChunk('{"choices":[{"message":{"content":"OK fallback","reasoning_content":"thought"}}]}');
      plainAcc.finish();
      expect(plainAcc.getContent()).assertEqual('OK fallback');
      expect(plainAcc.getReasoningContent()).assertEqual('thought');
    });

    it('classifyOfflineAgentIntentRoutesPresetsWithoutKeywordCollisions', 0, () => {
      expect(classifyOfflineAgentIntent('帮我解析 api.deepseek.com 的 DNS 记录')).assertEqual('dns_lookup');
      expect(classifyOfflineAgentIntent('帮我扫描 127.0.0.1 的常用端口状态')).assertEqual('scan_ports');
      expect(classifyOfflineAgentIntent('帮我检查 www.baidu.com 的 TLS 证书有效期和指纹')).assertEqual('tls_cert');
      expect(classifyOfflineAgentIntent('帮我查看当前有哪些主机和沙箱')).assertEqual('list_hosts');
      expect(classifyOfflineAgentIntent('有哪些未解决的排查中故障？')).assertEqual('list_open_bugs');
      expect(classifyOfflineAgentIntent('分析一下 Nginx 502 和磁盘 98% 怎么排查')).assertEqual('nginx_502_disk');
      expect(classifyOfflineAgentIntent('把刚才的问题归档到排错日志')).assertEqual('archive_bug');
      expect(classifyOfflineAgentIntent('帮我记录一下这个问题')).assertEqual('archive_bug');
      expect(classifyOfflineAgentIntent('帮我探测 10.0.0.1:8080 通不通')).assertEqual('probe_tcp');
    });
  });
}
