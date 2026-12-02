export type ChatRole = 'user' | 'assistant' | 'tool';

export interface ToolCallRecord {
  toolName: string;
  argsSummary: string;
  resultSummary: string;
  success: boolean;
}

export interface ChatMessageItem {
  id: number;
  sessionId: string;
  role: ChatRole;
  content: string;
  reasoningText?: string;
  toolCallsJson: string;
  suggestedCommand: string;
  createdAt: number;
}

export interface ChatSessionSummary {
  sessionId: string;
  title: string;
  messageCount: number;
  lastTime: number;
}

export interface ModelProfileItem {
  id: string;
  name: string;
  baseUrl: string;
  apiKey: string;
  modelName: string;
  temperature: number;
  cachedModels?: string[];
}

export interface ApiUrlPreset {
  label: string;
  baseUrl: string;
}

export const API_URL_PRESETS: ApiUrlPreset[] = [
  { label: 'DeepSeek', baseUrl: 'https://api.deepseek.com/v1' },
  { label: 'OpenAI', baseUrl: 'https://api.openai.com/v1' },
  { label: '通义千问', baseUrl: 'https://dashscope.aliyuncs.com/compatible-mode/v1' },
  { label: '硅基流动', baseUrl: 'https://api.siliconflow.cn/v1' },
  { label: 'OpenRouter', baseUrl: 'https://openrouter.ai/api/v1' },
  { label: 'Ollama', baseUrl: 'http://10.0.2.2:11434/v1' }
];

export interface ProfileInfo {
  name: string;
  role: string;
}

export interface ModelFetchResult {
  ok: boolean;
  models: string[];
  errorMessage: string;
}

interface RawOpenAiModelObj {
  id?: string;
}

interface RawOllamaModelObj {
  name?: string;
  model?: string;
}

interface RawModelsPayload {
  data?: RawOpenAiModelObj[];
  models?: RawOllamaModelObj[];
}

export function normalizeBaseUrl(rawUrl: string): string {
  let clean: string = rawUrl.trim();
  while (clean.endsWith('/')) {
    clean = clean.substring(0, clean.length - 1);
  }
  return clean;
}

export function isLocalApiEndpoint(baseUrl: string): boolean {
  const lower: string = baseUrl.trim().toLowerCase();
  return lower.includes('://localhost') ||
    lower.includes('://127.0.0.1') ||
    lower.includes('://10.0.2.2') ||
    lower.includes('://192.168.') ||
    lower.includes('://10.');
}

export function parseModelIdsFromJson(raw: string): string[] {
  try {
    const parsed: Object = JSON.parse(raw) as Object;
    const seen: Set<string> = new Set<string>();
    const ids: string[] = [];
    if (Array.isArray(parsed)) {
      const arr: string[] = parsed as string[];
      for (let i = 0; i < arr.length; i++) {
        if (typeof arr[i] === 'string') {
          const val: string = arr[i].trim();
          if (val !== '' && !seen.has(val)) {
            seen.add(val);
            ids.push(val);
          }
        }
      }
      ids.sort();
      return ids;
    }

    const payload: RawModelsPayload = parsed as RawModelsPayload;
    if (Array.isArray(payload.data)) {
      for (let i = 0; i < payload.data.length; i++) {
        const item: RawOpenAiModelObj = payload.data[i];
        if (typeof item.id === 'string') {
          const idVal: string = item.id.trim();
          if (idVal !== '' && !seen.has(idVal)) {
            seen.add(idVal);
            ids.push(idVal);
          }
        }
      }
    }
    if (Array.isArray(payload.models)) {
      for (let i = 0; i < payload.models.length; i++) {
        const item: RawOllamaModelObj = payload.models[i];
        const rawName: string = typeof item.name === 'string'
          ? item.name
          : (typeof item.model === 'string' ? item.model : '');
        const cleanName: string = rawName.trim();
        if (cleanName !== '' && !seen.has(cleanName)) {
          seen.add(cleanName);
          ids.push(cleanName);
        }
      }
    }
    ids.sort();
    return ids;
  } catch (_err) {
    return [];
  }
}

export function cloneModelProfile(src: ModelProfileItem): ModelProfileItem {
  const clonedModels: string[] = [];
  if (src.cachedModels !== undefined) {
    for (let i = 0; i < src.cachedModels.length; i++) {
      clonedModels.push(src.cachedModels[i]);
    }
  }
  return {
    id: src.id,
    name: src.name,
    baseUrl: src.baseUrl,
    apiKey: src.apiKey,
    modelName: src.modelName,
    temperature: src.temperature,
    cachedModels: clonedModels
  };
}

export function cloneProfileInfo(src: ProfileInfo): ProfileInfo {
  return {
    name: src.name,
    role: src.role
  };
}

export interface HostPortTarget {
  host: string;
  port: number;
}

export function extractShellCommandFromText(text: string): string {
  const codeMatch: RegExpMatchArray | null = text.match(/```(?:bash|sh|shell|zsh)?[ \t]*\r?\n([\s\S]*?)```/);
  if (codeMatch !== null && codeMatch.length > 1) {
    const rawLines: string[] = codeMatch[1].replace(/\r\n/g, '\n').split('\n');
    const collected: string[] = [];
    let collecting: boolean = false;
    for (let i = 0; i < rawLines.length; i++) {
      const trimmed: string = rawLines[i].trim();
      if (trimmed === '' || trimmed.startsWith('#')) {
        if (collecting && !collected[collected.length - 1].endsWith('&&') && !collected[collected.length - 1].endsWith('||')) {
          break;
        }
        continue;
      }
      collecting = true;
      if (trimmed.endsWith('\\')) {
        collected.push(trimmed.substring(0, trimmed.length - 1).trim());
        continue;
      }
      collected.push(trimmed);
      if (!trimmed.endsWith('&&') && !trimmed.endsWith('||')) {
        break;
      }
    }
    if (collected.length > 0) {
      return collected.join(' ').trim();
    }
  }
  const inlineMatch: RegExpMatchArray | null = text.match(/`([^`\n]{3,90})`/);
  if (inlineMatch !== null && inlineMatch.length > 1) {
    return inlineMatch[1].trim();
  }
  return '';
}

function findHostPortInSegment(segment: string): HostPortTarget | null {
  const re: RegExp = /([a-zA-Z0-9.-]+):(\d{1,5})/g;
  let m: RegExpExecArray | null = re.exec(segment);
  while (m !== null) {
    const hostPart: string = m[1];
    const portPart: number = parseInt(m[2], 10);
    const nextIdx: number = m.index + m[0].length;
    const followedByColon: boolean = nextIdx < segment.length && segment.charAt(nextIdx) === ':';
    const isShortNumeric: boolean = /^\d{1,2}$/.test(hostPart);
    if (!followedByColon && !isShortNumeric && hostPart !== '' && !hostPart.startsWith('.') &&
      !isNaN(portPart) && portPart >= 1 && portPart <= 65535) {
      return { host: hostPart, port: portPart };
    }
    m = re.exec(segment);
  }
  return null;
}

export type InlineSpanKind = 'text' | 'bold' | 'code';

export interface InlineTextSpan {
  kind: InlineSpanKind;
  text: string;
}

export type ContentBlockKind = 'paragraph' | 'code' | 'heading' | 'list' | 'quote';

export interface ContentBlock {
  isCode: boolean;
  kind: ContentBlockKind;
  lang: string;
  level: number;
  text: string;
  spans: InlineTextSpan[];
}

export interface RenderedChatMessage {
  msg: ChatMessageItem;
  toolCalls: ToolCallRecord[];
  contentBlocks: ContentBlock[];
}

export function parseToolCallsJson(raw: string): ToolCallRecord[] {
  if (raw === '' || raw === '[]') {
    return [];
  }
  try {
    const list: ToolCallRecord[] = JSON.parse(raw) as ToolCallRecord[];
    return Array.isArray(list) ? list : [];
  } catch (_err) {
    return [];
  }
}

export function parseInlineMarkdownSpans(text: string): InlineTextSpan[] {
  if (text === '') {
    return [];
  }
  const spans: InlineTextSpan[] = [];
  let plainBuf: string = '';
  const flushPlain = (): void => {
    if (plainBuf !== '') {
      spans.push({ kind: 'text', text: plainBuf });
      plainBuf = '';
    }
  };

  let i: number = 0;
  const len: number = text.length;
  while (i < len) {
    const ch: string = text.charAt(i);
    if (ch === '`') {
      const endIdx: number = text.indexOf('`', i + 1);
      if (endIdx > i + 1) {
        const inner: string = text.substring(i + 1, endIdx);
        if (!inner.includes('\n')) {
          flushPlain();
          spans.push({ kind: 'code', text: inner });
          i = endIdx + 1;
          continue;
        }
      }
    } else if (ch === '*' && i + 1 < len && text.charAt(i + 1) === '*') {
      const endIdx: number = text.indexOf('**', i + 2);
      if (endIdx > i + 2) {
        const inner: string = text.substring(i + 2, endIdx);
        if (!inner.includes('\n')) {
          flushPlain();
          spans.push({ kind: 'bold', text: inner });
          i = endIdx + 2;
          continue;
        }
      }
    }
    plainBuf += ch;
    i += 1;
  }
  flushPlain();
  if (spans.length === 0) {
    spans.push({ kind: 'text', text: text });
  }
  return spans;
}

function appendProseMarkdownBlocks(prose: string, blocks: ContentBlock[]): void {
  const lines: string[] = prose.replace(/\r\n/g, '\n').split('\n');
  const paraBuf: string[] = [];
  const quoteBuf: string[] = [];

  const flushParagraph = (): void => {
    if (paraBuf.length === 0) {
      return;
    }
    const joined: string = paraBuf.join('\n').trim();
    paraBuf.length = 0;
    if (joined !== '') {
      blocks.push({
        isCode: false,
        kind: 'paragraph',
        lang: '',
        level: 0,
        text: joined,
        spans: parseInlineMarkdownSpans(joined)
      });
    }
  };

  const flushQuote = (): void => {
    if (quoteBuf.length === 0) {
      return;
    }
    const joined: string = quoteBuf.join('\n').trim();
    quoteBuf.length = 0;
    if (joined !== '') {
      blocks.push({
        isCode: false,
        kind: 'quote',
        lang: '',
        level: 0,
        text: joined,
        spans: parseInlineMarkdownSpans(joined)
      });
    }
  };

  for (let i = 0; i < lines.length; i++) {
    const rawLine: string = lines[i];
    const trimmed: string = rawLine.trim();
    if (trimmed === '') {
      flushParagraph();
      flushQuote();
      continue;
    }

    const headingMatch: RegExpMatchArray | null = trimmed.match(/^(#{1,3})\s+(.+)$/);
    if (headingMatch !== null) {
      flushParagraph();
      flushQuote();
      const headingText: string = headingMatch[2].trim();
      blocks.push({
        isCode: false,
        kind: 'heading',
        lang: '',
        level: headingMatch[1].length,
        text: headingText,
        spans: parseInlineMarkdownSpans(headingText)
      });
      continue;
    }

    if (trimmed.startsWith('>')) {
      flushParagraph();
      quoteBuf.push(trimmed.substring(1).trim());
      continue;
    }
    flushQuote();

    const unorderedMatch: RegExpMatchArray | null = trimmed.match(/^[-*•]\s+(.+)$/);
    if (unorderedMatch !== null) {
      flushParagraph();
      const body: string = unorderedMatch[1].trim();
      blocks.push({
        isCode: false,
        kind: 'list',
        lang: '•',
        level: 0,
        text: body,
        spans: parseInlineMarkdownSpans(body)
      });
      continue;
    }

    const orderedMatch: RegExpMatchArray | null = trimmed.match(/^(\d{1,2}\.)\s+(.+)$/);
    if (orderedMatch !== null) {
      flushParagraph();
      const body: string = orderedMatch[2].trim();
      blocks.push({
        isCode: false,
        kind: 'list',
        lang: orderedMatch[1],
        level: 0,
        text: body,
        spans: parseInlineMarkdownSpans(body)
      });
      continue;
    }

    paraBuf.push(rawLine);
  }
  flushParagraph();
  flushQuote();
}

export function splitMessageContentBlocks(raw: string): ContentBlock[] {
  const normalized: string = raw.replace(/\r\n/g, '\n');
  const blocks: ContentBlock[] = [];
  const fenceRegex: RegExp = /```([a-zA-Z0-9_+-]*)[ \t]*\n([\s\S]*?)```/g;
  let lastIndex: number = 0;
  let match: RegExpExecArray | null = fenceRegex.exec(normalized);
  while (match !== null) {
    if (match.index > lastIndex) {
      const prose: string = normalized.substring(lastIndex, match.index).trim();
      if (prose !== '') {
        appendProseMarkdownBlocks(prose, blocks);
      }
    }
    const langTag: string = (match[1] ?? '').trim();
    const codeBody: string = match[2].trim();
    if (codeBody !== '') {
      blocks.push({
        isCode: true,
        kind: 'code',
        lang: langTag,
        level: 0,
        text: codeBody,
        spans: []
      });
    }
    lastIndex = match.index + match[0].length;
    match = fenceRegex.exec(normalized);
  }
  if (lastIndex < normalized.length) {
    const tail: string = normalized.substring(lastIndex);
    const openFenceMatch: RegExpMatchArray | null = tail.match(/^([\s\S]*?)```([a-zA-Z0-9_+-]*)[ \t]*\n([\s\S]*)$/);
    if (openFenceMatch !== null) {
      const preProse: string = openFenceMatch[1].trim();
      if (preProse !== '') {
        appendProseMarkdownBlocks(preProse, blocks);
      }
      const streamLang: string = (openFenceMatch[2] ?? '').trim();
      const streamCode: string = openFenceMatch[3].trim();
      if (streamCode !== '') {
        blocks.push({
          isCode: true,
          kind: 'code',
          lang: streamLang,
          level: 0,
          text: streamCode,
          spans: []
        });
      }
    } else {
      const tailProse: string = tail.trim();
      if (tailProse !== '') {
        appendProseMarkdownBlocks(tailProse, blocks);
      }
    }
  }
  if (blocks.length === 0) {
    blocks.push({
      isCode: false,
      kind: 'paragraph',
      lang: '',
      level: 0,
      text: raw,
      spans: parseInlineMarkdownSpans(raw)
    });
  }
  return blocks;
}

export function buildRenderedChatMessages(list: ChatMessageItem[]): RenderedChatMessage[] {
  const out: RenderedChatMessage[] = [];
  for (let i = 0; i < list.length; i++) {
    const msg: ChatMessageItem = list[i];
    out.push({
      msg: msg,
      toolCalls: parseToolCallsJson(msg.toolCallsJson),
      contentBlocks: splitMessageContentBlocks(msg.content)
    });
  }
  return out;
}

export function extractHostPortFromText(prompt: string, contextLog: string = ''): HostPortTarget | null {
  const fromPrompt: HostPortTarget | null = findHostPortInSegment(prompt);
  if (fromPrompt !== null) {
    return fromPrompt;
  }
  if (contextLog !== '') {
    return findHostPortInSegment(contextLog);
  }
  return null;
}

export class Utf8StreamDecoder {
  private pending: number[] = [];

  push(chunk: Uint8Array): string {
    const totalLen: number = this.pending.length + chunk.length;
    if (totalLen === 0) {
      return '';
    }
    const bytes: Uint8Array = new Uint8Array(totalLen);
    for (let i = 0; i < this.pending.length; i++) {
      bytes[i] = this.pending[i];
    }
    for (let i = 0; i < chunk.length; i++) {
      bytes[this.pending.length + i] = chunk[i];
    }
    this.pending = [];

    let out: string = '';
    let idx: number = 0;
    while (idx < bytes.length) {
      const b0: number = bytes[idx];
      if ((b0 & 0x80) === 0) {
        out += String.fromCharCode(b0);
        idx += 1;
      } else if ((b0 & 0xE0) === 0xC0) {
        if (idx + 1 >= bytes.length) {
          this.pending = [b0];
          break;
        }
        const b1: number = bytes[idx + 1];
        if ((b1 & 0xC0) !== 0x80) {
          out += '\uFFFD';
          idx += 1;
          continue;
        }
        const cp: number = ((b0 & 0x1F) << 6) | (b1 & 0x3F);
        out += String.fromCharCode(cp);
        idx += 2;
      } else if ((b0 & 0xF0) === 0xE0) {
        if (idx + 2 >= bytes.length) {
          for (let k = idx; k < bytes.length; k++) {
            this.pending.push(bytes[k]);
          }
          break;
        }
        const b1: number = bytes[idx + 1];
        const b2: number = bytes[idx + 2];
        if ((b1 & 0xC0) !== 0x80 || (b2 & 0xC0) !== 0x80) {
          out += '\uFFFD';
          idx += 1;
          continue;
        }
        const cp: number = ((b0 & 0x0F) << 12) | ((b1 & 0x3F) << 6) | (b2 & 0x3F);
        out += String.fromCharCode(cp);
        idx += 3;
      } else if ((b0 & 0xF8) === 0xF0) {
        if (idx + 3 >= bytes.length) {
          for (let k = idx; k < bytes.length; k++) {
            this.pending.push(bytes[k]);
          }
          break;
        }
        const b1: number = bytes[idx + 1];
        const b2: number = bytes[idx + 2];
        const b3: number = bytes[idx + 3];
        if ((b1 & 0xC0) !== 0x80 || (b2 & 0xC0) !== 0x80 || (b3 & 0xC0) !== 0x80) {
          out += '\uFFFD';
          idx += 1;
          continue;
        }
        const cp: number = (((b0 & 0x07) << 18) | ((b1 & 0x3F) << 12) | ((b2 & 0x3F) << 6) | (b3 & 0x3F)) - 0x10000;
        if (cp >= 0 && cp <= 0xFFFFF) {
          out += String.fromCharCode(0xD800 + (cp >> 10), 0xDC00 + (cp & 0x3FF));
        } else {
          out += '\uFFFD';
        }
        idx += 4;
      } else {
        out += '\uFFFD';
        idx += 1;
      }
    }
    return out;
  }

  flush(): string {
    if (this.pending.length === 0) {
      return '';
    }
    this.pending = [];
    return '\uFFFD';
  }
}

export interface SseToolCallItem {
  id: string;
  type: string;
  functionName: string;
  argumentsText: string;
}

export interface SseDeltaResult {
  contentDelta: string;
  reasoningDelta: string;
  done: boolean;
}

interface SseToolCallFnDelta {
  name?: string;
  arguments?: string;
}

interface SseToolCallDelta {
  index?: number;
  id?: string;
  type?: string;
  function?: SseToolCallFnDelta;
}

interface SseChoiceDelta {
  content?: string | null;
  reasoning_content?: string | null;
  reasoning?: string | null;
  tool_calls?: SseToolCallDelta[];
}

interface SseChoiceMessage {
  content?: string | null;
  reasoning_content?: string | null;
  reasoning?: string | null;
  tool_calls?: SseToolCallDelta[];
}

interface SseChoiceItem {
  delta?: SseChoiceDelta;
  message?: SseChoiceMessage;
  finish_reason?: string | null;
}

interface SseErrorObj {
  message?: string;
}

interface SseChunkPayload {
  choices?: SseChoiceItem[];
  error?: SseErrorObj;
}

export class SseChatStreamAccumulator {
  private lineBuffer: string = '';
  private rawBody: string = '';
  private sawSseData: boolean = false;
  private content: string = '';
  private reasoning: string = '';
  private apiError: string = '';
  private done: boolean = false;
  private toolCallsMap: Map<number, SseToolCallItem> = new Map<number, SseToolCallItem>();

  pushChunk(text: string): SseDeltaResult {
    if (text === '') {
      return { contentDelta: '', reasoningDelta: '', done: this.done };
    }
    if (this.rawBody.length < 524288) {
      this.rawBody += text;
    }
    this.lineBuffer += text;
    let contentDelta: string = '';
    let reasoningDelta: string = '';

    let newlineIdx: number = this.lineBuffer.indexOf('\n');
    while (newlineIdx >= 0) {
      const line: string = this.lineBuffer.substring(0, newlineIdx);
      this.lineBuffer = this.lineBuffer.substring(newlineIdx + 1);
      const step: SseDeltaResult = this.processLine(line);
      if (step.contentDelta !== '') {
        contentDelta += step.contentDelta;
      }
      if (step.reasoningDelta !== '') {
        reasoningDelta += step.reasoningDelta;
      }
      newlineIdx = this.lineBuffer.indexOf('\n');
    }
    return { contentDelta: contentDelta, reasoningDelta: reasoningDelta, done: this.done };
  }

  finish(): SseDeltaResult {
    let contentDelta: string = '';
    let reasoningDelta: string = '';
    if (this.lineBuffer.trim() !== '') {
      const tailStep: SseDeltaResult = this.processLine(this.lineBuffer);
      this.lineBuffer = '';
      contentDelta += tailStep.contentDelta;
      reasoningDelta += tailStep.reasoningDelta;
    }
    if (!this.sawSseData) {
      const trimmed: string = this.rawBody.trim();
      if (trimmed.startsWith('{')) {
        const jsonStep: SseDeltaResult = this.applyJsonPayload(trimmed);
        contentDelta += jsonStep.contentDelta;
        reasoningDelta += jsonStep.reasoningDelta;
      }
    }
    return { contentDelta: contentDelta, reasoningDelta: reasoningDelta, done: this.done };
  }

  private processLine(rawLine: string): SseDeltaResult {
    const clean: string = rawLine.endsWith('\r') ? rawLine.substring(0, rawLine.length - 1) : rawLine;
    const trimmed: string = clean.trim();
    if (trimmed === '' || trimmed.startsWith(':') || trimmed.startsWith('event:')) {
      return { contentDelta: '', reasoningDelta: '', done: this.done };
    }
    if (!trimmed.startsWith('data:')) {
      return { contentDelta: '', reasoningDelta: '', done: this.done };
    }
    this.sawSseData = true;
    const payload: string = trimmed.substring(5).trim();
    if (payload === '' || payload === '[DONE]') {
      if (payload === '[DONE]') {
        this.done = true;
      }
      return { contentDelta: '', reasoningDelta: '', done: this.done };
    }
    return this.applyJsonPayload(payload);
  }

  private applyJsonPayload(jsonText: string): SseDeltaResult {
    let parsed: SseChunkPayload;
    try {
      parsed = JSON.parse(jsonText) as SseChunkPayload;
    } catch (_err) {
      return { contentDelta: '', reasoningDelta: '', done: this.done };
    }
    if (parsed.error !== undefined && typeof parsed.error.message === 'string' && parsed.error.message !== '') {
      this.apiError = parsed.error.message;
    }
    if (parsed.choices === undefined || parsed.choices.length === 0) {
      return { contentDelta: '', reasoningDelta: '', done: this.done };
    }
    const first: SseChoiceItem = parsed.choices[0];
    let contentDelta: string = '';
    let reasoningDelta: string = '';

    if (first.delta !== undefined) {
      const d: SseChoiceDelta = first.delta;
      if (typeof d.reasoning_content === 'string' && d.reasoning_content !== '') {
        this.reasoning += d.reasoning_content;
        reasoningDelta += d.reasoning_content;
      } else if (typeof d.reasoning === 'string' && d.reasoning !== '') {
        this.reasoning += d.reasoning;
        reasoningDelta += d.reasoning;
      }
      if (typeof d.content === 'string' && d.content !== '') {
        this.content += d.content;
        contentDelta += d.content;
      }
      if (d.tool_calls !== undefined && Array.isArray(d.tool_calls)) {
        this.mergeToolCallDeltas(d.tool_calls);
      }
    } else if (first.message !== undefined) {
      const m: SseChoiceMessage = first.message;
      if (typeof m.reasoning_content === 'string' && m.reasoning_content !== '') {
        this.reasoning += m.reasoning_content;
        reasoningDelta += m.reasoning_content;
      } else if (typeof m.reasoning === 'string' && m.reasoning !== '') {
        this.reasoning += m.reasoning;
        reasoningDelta += m.reasoning;
      }
      if (typeof m.content === 'string' && m.content !== '') {
        this.content += m.content;
        contentDelta += m.content;
      }
      if (m.tool_calls !== undefined && Array.isArray(m.tool_calls)) {
        this.mergeToolCallDeltas(m.tool_calls);
      }
    }

    if (typeof first.finish_reason === 'string' && first.finish_reason !== '') {
      this.done = true;
    }
    return { contentDelta: contentDelta, reasoningDelta: reasoningDelta, done: this.done };
  }

  private mergeToolCallDeltas(deltas: SseToolCallDelta[]): void {
    for (let i = 0; i < deltas.length; i++) {
      const item: SseToolCallDelta = deltas[i];
      const idx: number = typeof item.index === 'number' ? item.index : i;
      let existing: SseToolCallItem | undefined = this.toolCallsMap.get(idx);
      if (existing === undefined) {
        existing = {
          id: `call_${idx}`,
          type: 'function',
          functionName: '',
          argumentsText: ''
        };
        this.toolCallsMap.set(idx, existing);
      }
      if (typeof item.id === 'string' && item.id !== '') {
        existing.id = item.id;
      }
      if (typeof item.type === 'string' && item.type !== '') {
        existing.type = item.type;
      }
      if (item.function !== undefined) {
        if (typeof item.function.name === 'string' && item.function.name !== '') {
          existing.functionName += item.function.name;
        }
        if (typeof item.function.arguments === 'string' && item.function.arguments !== '') {
          existing.argumentsText += item.function.arguments;
        }
      }
    }
  }

  getContent(): string {
    return this.content;
  }

  getReasoningContent(): string {
    return this.reasoning;
  }

  getToolCalls(): SseToolCallItem[] {
    const keys: number[] = Array.from(this.toolCallsMap.keys());
    keys.sort((a: number, b: number) => a - b);
    const out: SseToolCallItem[] = [];
    for (let i = 0; i < keys.length; i++) {
      const item: SseToolCallItem | undefined = this.toolCallsMap.get(keys[i]);
      if (item !== undefined && item.functionName !== '') {
        out.push(item);
      }
    }
    return out;
  }

  getApiError(): string {
    return this.apiError;
  }

  getRawBody(): string {
    return this.rawBody;
  }
}

export type OfflineAgentIntent =
  | 'archive_bug'
  | 'list_open_bugs'
  | 'tls_cert'
  | 'dns_lookup'
  | 'scan_ports'
  | 'probe_tcp'
  | 'list_hosts'
  | 'gpu_oom'
  | 'nginx_502_disk'
  | 'danger_cleanup'
  | 'port_process_help'
  | 'memory_oom_help'
  | 'fallback_search';

export function classifyOfflineAgentIntent(prompt: string, contextLog: string = ''): OfflineAgentIntent {
  const promptLower: string = prompt.toLowerCase();
  const lower: string = `${prompt}\n${contextLog}`.toLowerCase();

  // Archive only on explicit persistence intent, avoiding false positives on nouns like "DNS 记录".
  const wantsArchive: boolean =
    promptLower.includes('归档') ||
    promptLower.includes('写入排错') ||
    promptLower.includes('记录排错') ||
    promptLower.includes('记录故障') ||
    promptLower.includes('记录bug') ||
    promptLower.includes('记录 bug') ||
    promptLower.includes('记录问题') ||
    promptLower.includes('记录刚才') ||
    promptLower.includes('记录本次') ||
    promptLower.includes('记录一下') ||
    promptLower.includes('记录下来') ||
    promptLower.includes('记一下') ||
    (promptLower.includes('保存') &&
      (promptLower.includes('日志') ||
        promptLower.includes('排错') ||
        promptLower.includes('问题') ||
        promptLower.includes('bug') ||
        promptLower.includes('故障')));
  if (wantsArchive) {
    return 'archive_bug';
  }

  if (
    promptLower.includes('未解决') ||
    promptLower.includes('待排查') ||
    promptLower.includes('故障列表') ||
    promptLower.includes('open bug')
  ) {
    return 'list_open_bugs';
  }

  if (promptLower.includes('证书') || promptLower.includes('tls') || promptLower.includes('ssl')) {
    return 'tls_cert';
  }

  if (promptLower.includes('dns') || promptLower.includes('解析域名') || promptLower.includes('域名解析')) {
    return 'dns_lookup';
  }

  if (
    promptLower.includes('扫端口') ||
    promptLower.includes('端口扫描') ||
    promptLower.includes('scan') ||
    (promptLower.includes('扫描') && promptLower.includes('端口'))
  ) {
    return 'scan_ports';
  }

  if (
    promptLower.includes('探测') ||
    promptLower.includes('测端口') ||
    promptLower.includes('通不通') ||
    promptLower.includes('连通')
  ) {
    return 'probe_tcp';
  }

  if (
    promptLower.includes('主机') ||
    promptLower.includes('服务器') ||
    promptLower.includes('host') ||
    promptLower.includes('沙箱')
  ) {
    return 'list_hosts';
  }

  if (
    lower.includes('cuda') ||
    lower.includes('显存') ||
    lower.includes('gpu') ||
    lower.includes('ops-trainer') ||
    lower.includes('4096')
  ) {
    return 'gpu_oom';
  }

  if (
    lower.includes('502') ||
    lower.includes('nginx') ||
    lower.includes('no space') ||
    lower.includes('磁盘') ||
    lower.includes('98%')
  ) {
    return 'nginx_502_disk';
  }

  if (
    promptLower.includes('清空') ||
    promptLower.includes('删掉所有') ||
    promptLower.includes('格式化') ||
    promptLower.includes('rm -rf')
  ) {
    return 'danger_cleanup';
  }

  if (promptLower.includes('端口') || promptLower.includes('8080') || promptLower.includes('占用')) {
    return 'port_process_help';
  }

  if (lower.includes('内存') || lower.includes('oom') || lower.includes('进程')) {
    return 'memory_oom_help';
  }

  return 'fallback_search';
}
