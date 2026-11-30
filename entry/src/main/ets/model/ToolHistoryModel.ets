export type ToolType = 'probe' | 'chmod' | 'cron' | 'cidr' | 'hash' | 'base';

export interface ToolHistoryItem {
  id: number;
  toolType: ToolType;
  inputSummary: string;
  outputSummary: string;
  createdAt: number;
}

export interface PortProbeResult {
  ok: boolean;
  target: string;
  latencyMs: number;
  detail: string;
}
