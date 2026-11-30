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
}

export interface ProfileInfo {
  name: string;
  role: string;
  githubUser: string;
  githubUrl: string;
  repoUrl: string;
}

export function cloneModelProfile(src: ModelProfileItem): ModelProfileItem {
  return {
    id: src.id,
    name: src.name,
    provider: src.provider,
    baseUrl: src.baseUrl,
    apiKey: src.apiKey,
    modelName: src.modelName,
    temperature: src.temperature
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
