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

export interface ContentBlock {
  isCode: boolean;
  text: string;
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

export function splitMessageContentBlocks(raw: string): ContentBlock[] {
  const blocks: ContentBlock[] = [];
  const fenceRegex: RegExp = /```(?:[a-zA-Z0-9_-]+)?\s*\n([\s\S]*?)```/g;
  let lastIndex: number = 0;
  let match: RegExpExecArray | null = fenceRegex.exec(raw);
  while (match !== null) {
    if (match.index > lastIndex) {
      const prose: string = raw.substring(lastIndex, match.index).trim();
      if (prose !== '') {
        blocks.push({ isCode: false, text: prose });
      }
    }
    const codeBody: string = match[1].trim();
    if (codeBody !== '') {
      blocks.push({ isCode: true, text: codeBody });
    }
    lastIndex = match.index + match[0].length;
    match = fenceRegex.exec(raw);
  }
  if (lastIndex < raw.length) {
    const tailProse: string = raw.substring(lastIndex).trim();
    if (tailProse !== '') {
      blocks.push({ isCode: false, text: tailProse });
    }
  }
  if (blocks.length === 0) {
    blocks.push({ isCode: false, text: raw });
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
