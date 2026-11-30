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
  provider: string;
  baseUrl: string;
  apiKey: string;
  modelName: string;
  temperature: number;
  cachedModels?: string[];
}

export interface EndpointPreset {
  label: string;
  provider: string;
  baseUrl: string;
  requiresKey: boolean;
}

export const API_ENDPOINT_PRESETS: EndpointPreset[] = [
  { label: 'DeepSeek', provider: 'DeepSeek', baseUrl: 'https://api.deepseek.com/v1', requiresKey: true },
  { label: 'OpenAI', provider: 'OpenAI', baseUrl: 'https://api.openai.com/v1', requiresKey: true },
  { label: '通义千问', provider: 'Aliyun DashScope', baseUrl: 'https://dashscope.aliyuncs.com/compatible-mode/v1', requiresKey: true },
  { label: '硅基流动', provider: 'SiliconFlow', baseUrl: 'https://api.siliconflow.cn/v1', requiresKey: true },
  { label: 'OpenRouter', provider: 'OpenRouter', baseUrl: 'https://openrouter.ai/api/v1', requiresKey: true },
  { label: 'Ollama', provider: 'Ollama', baseUrl: 'http://10.0.2.2:11434/v1', requiresKey: false }
];

export interface ProfileInfo {
  name: string;
  role: string;
  githubUser: string;
  githubUrl: string;
  repoUrl: string;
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
    provider: src.provider,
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
    role: src.role,
    githubUser: src.githubUser,
    githubUrl: src.githubUrl,
    repoUrl: src.repoUrl
  };
}
