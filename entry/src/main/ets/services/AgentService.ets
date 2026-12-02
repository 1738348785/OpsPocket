import { http } from '@kit.NetworkKit';
import { BusinessError } from '@kit.BasicServicesKit';
import sshNative, {
  LocalDnsResult,
  LocalPortScanEntry,
  LocalPortScanResult,
  NativeExecResult
} from 'libopspocket_ssh.so';
import {
  ChatMessageItem,
  HostPortTarget,
  ModelFetchResult,
  ModelProfileItem,
  SseChatStreamAccumulator,
  SseDeltaResult,
  SseToolCallItem,
  ToolCallRecord,
  Utf8StreamDecoder,
  extractHostPortFromText,
  extractShellCommandFromText,
  isLocalApiEndpoint,
  normalizeBaseUrl,
  parseModelIdsFromJson
} from '../model/AgentModel';
import { HostItem } from '../model/HostModel';
import { CommandBugItem } from '../model/CommandBugModel';
import { PrefsHelper } from '../database/PrefsHelper';
import { HostDao } from '../database/HostDao';
import { CommandBugDao } from '../database/CommandBugDao';
import { ToolHistoryDao } from '../database/ToolHistoryDao';
import { formatLatencyMs, getPortServiceLabel, parsePortSpec } from '../common/LocalShellParser';
import { delayMs, formatErrorMessage, isDangerousCommand } from '../common/Utils';
import { NativeSshTransport } from './NativeSshTransport';
import { inspectTlsEndpoint, TlsInspectResult } from './TlsInspectService';

export interface AgentReply {
  ok: boolean;
  content: string;
  reasoningContent: string;
  suggestedCommand: string;
  toolCalls: ToolCallRecord[];
  errorMessage: string;
  aborted?: boolean;
}

export class AgentAbortController {
  private aborted: boolean = false;
  private listeners: Array<() => void> = [];

  isAborted(): boolean {
    return this.aborted;
  }

  onAbort(cb: () => void): void {
    if (this.aborted) {
      cb();
      return;
    }
    this.listeners.push(cb);
  }

  abort(): void {
    if (this.aborted) {
      return;
    }
    this.aborted = true;
    const copy: Array<() => void> = this.listeners.slice();
    this.listeners = [];
    for (let i = 0; i < copy.length; i++) {
      try {
        copy[i]();
      } catch (_err) {
        // Ignore listener error
      }
    }
  }
}

export interface AgentStreamHooks {
  onContentDelta?: (delta: string, fullContent: string) => void;
  onReasoningDelta?: (delta: string, fullReasoning: string) => void;
  onToolStart?: (toolName: string, argsSummary: string) => void;
  onToolDone?: (record: ToolCallRecord) => void;
  confirmRemoteExec?: (host: HostItem, command: string, dangerReason: string) => Promise<boolean>;
}

interface ChatCompletionMessage {
  role: string;
  content: string;
  tool_call_id?: string;
  tool_calls?: OpenAiToolCall[];
}

interface OpenAiFunctionSpec {
  name: string;
  description: string;
  parameters: Object;
}

interface OpenAiToolDef {
  type: string;
  function: OpenAiFunctionSpec;
}

interface OpenAiToolCallFunc {
  name: string;
  arguments: string;
}

interface OpenAiToolCall {
  id: string;
  type: string;
  function: OpenAiToolCallFunc;
}

interface OpenAiChoice {
  message: ChatCompletionMessage;
}

interface OpenAiResponse {
  choices?: OpenAiChoice[];
  error?: OpenAiErrorObj;
}

interface OpenAiErrorObj {
  message?: string;
}

interface StreamStepResult {
  ok: boolean;
  aborted: boolean;
  content: string;
  reasoningContent: string;
  toolCalls: OpenAiToolCall[];
  errorMessage: string;
}

interface ToolProperty {
  type: string;
  description: string;
}

interface EmptySchemaProps {
  keyword?: ToolProperty;
}

interface SaveBugProps {
  title: ToolProperty;
  category: ToolProperty;
  commandText: ToolProperty;
  note: ToolProperty;
}

interface ProbePortProps {
  host: ToolProperty;
  port: ToolProperty;
}

interface DnsLookupProps {
  host: ToolProperty;
  family: ToolProperty;
}

interface ScanPortsProps {
  host: ToolProperty;
  ports: ToolProperty;
}

interface TlsCertProps {
  host: ToolProperty;
  port: ToolProperty;
}

interface SshExecProps {
  host: ToolProperty;
  command: ToolProperty;
}

interface ToolSchema {
  type: string;
  properties: Object;
  required: string[];
}

interface SaveBugArgs {
  title?: string;
  category?: string;
  commandText?: string;
  note?: string;
}

interface SearchCmdArgs {
  keyword?: string;
}

interface ProbePortArgs {
  host?: string;
  port?: number | string;
}

interface DnsLookupArgs {
  host?: string;
  family?: string;
}

interface ScanPortsArgs {
  host?: string;
  ports?: string;
}

interface TlsCertArgs {
  host?: string;
  port?: number | string;
}

interface SshExecArgs {
  host?: string;
  command?: string;
}

interface ChatCompletionRequestBody {
  model: string;
  messages: ChatCompletionMessage[];
  temperature: number;
  stream?: boolean;
  tools?: OpenAiToolDef[];
}

const DEFAULT_SCAN_PORTS: number[] = [22, 80, 443, 3306, 6379, 8080, 8443];

export class AgentService {
  private static buildToolsSchema(): OpenAiToolDef[] {
    const emptyProps: EmptySchemaProps = {};
    const listHostsSchema: ToolSchema = {
      type: 'object',
      properties: emptyProps,
      required: []
    };
    const searchCmdProps: EmptySchemaProps = {
      keyword: { type: 'string', description: '搜索关键词，例如 port、nginx、docker' }
    };
    const searchCmdSchema: ToolSchema = {
      type: 'object',
      properties: searchCmdProps,
      required: ['keyword']
    };
    const saveBugProps: SaveBugProps = {
      title: { type: 'string', description: '故障标题' },
      category: { type: 'string', description: '分类：Linux/Docker/Git/Nginx/ArkTS' },
      commandText: { type: 'string', description: '核心修复命令' },
      note: { type: 'string', description: '根因与复盘说明' }
    };
    const saveBugSchema: ToolSchema = {
      type: 'object',
      properties: saveBugProps,
      required: ['title', 'commandText', 'note']
    };
    const probePortProps: ProbePortProps = {
      host: { type: 'string', description: '目标主机 IP 或域名，例如 127.0.0.1 或 example.com' },
      port: { type: 'integer', description: '目标 TCP 端口号 (1-65535)，例如 22' }
    };
    const probePortSchema: ToolSchema = {
      type: 'object',
      properties: probePortProps,
      required: ['host', 'port']
    };
    const dnsLookupProps: DnsLookupProps = {
      host: { type: 'string', description: '需要解析的域名，例如 api.github.com' },
      family: { type: 'string', description: '地址族：all（默认）、v4 或 v6' }
    };
    const dnsLookupSchema: ToolSchema = {
      type: 'object',
      properties: dnsLookupProps,
      required: ['host']
    };
    const scanPortsProps: ScanPortsProps = {
      host: { type: 'string', description: '目标 IP 或域名' },
      ports: { type: 'string', description: '端口列表或范围，例如 22,80,443,3306,6379,8080 或 8000-8010（留空则扫描常用 7 端口）' }
    };
    const scanPortsSchema: ToolSchema = {
      type: 'object',
      properties: scanPortsProps,
      required: ['host']
    };
    const tlsCertProps: TlsCertProps = {
      host: { type: 'string', description: 'HTTPS/TLS 目标域名或 IP，例如 example.com' },
      port: { type: 'integer', description: 'TLS 端口，默认 443' }
    };
    const tlsCertSchema: ToolSchema = {
      type: 'object',
      properties: tlsCertProps,
      required: ['host']
    };
    const sshExecProps: SshExecProps = {
      host: { type: 'string', description: '已保存的 SSH 主机名称或主机 IP（可先调用 list_hosts 查看）' },
      command: { type: 'string', description: '要在远端主机执行的单条非交互式诊断或运维命令，例如 df -h && free -m' }
    };
    const sshExecSchema: ToolSchema = {
      type: 'object',
      properties: sshExecProps,
      required: ['host', 'command']
    };

    return [
      {
        type: 'function',
        function: {
          name: 'list_hosts',
          description: '查询用户保存在 OpsPocket 本地数据库中的主机与沙箱列表',
          parameters: listHostsSchema
        }
      },
      {
        type: 'function',
        function: {
          name: 'search_commands',
          description: '检索本地运维指令宏与历史排错记录',
          parameters: searchCmdSchema
        }
      },
      {
        type: 'function',
        function: {
          name: 'save_bug_log',
          description: '将一条故障现象与修复命令归档保存到本地排错知识库',
          parameters: saveBugSchema
        }
      },
      {
        type: 'function',
        function: {
          name: 'list_open_bugs',
          description: '查询本地所有仍处于“排查中 (open)”状态的未解决故障',
          parameters: listHostsSchema
        }
      },
      {
        type: 'function',
        function: {
          name: 'probe_tcp_port',
          description: '使用原生 C++ 双栈引擎探测目标 IP/域名单个 TCP 端口的连通性、延迟与服务 Banner',
          parameters: probePortSchema
        }
      },
      {
        type: 'function',
        function: {
          name: 'dns_lookup',
          description: '使用端侧原生引擎解析域名的 IPv4/IPv6 记录与规范名（CNAME）',
          parameters: dnsLookupSchema
        }
      },
      {
        type: 'function',
        function: {
          name: 'scan_ports',
          description: '使用原生 C++ 引擎批量并发扫描目标主机的开放端口并抓取服务 Banner',
          parameters: scanPortsSchema
        }
      },
      {
        type: 'function',
        function: {
          name: 'inspect_tls_cert',
          description: '建立 TLS 握手并使用 OpenSSL 解析对端 X.509 证书（主题、签发者、过期天数、SHA-256 指纹与 SAN 列表）',
          parameters: tlsCertSchema
        }
      },
      {
        type: 'function',
        function: {
          name: 'ssh_exec',
          description: '在用户明确弹窗授权后，通过原生 libssh2 在已保存的 SSH 主机上执行单条非交互命令并返回输出（需先确认目标主机为 ssh 类型）',
          parameters: sshExecSchema
        }
      }
    ];
  }

  private static summarizeToolArgs(name: string, rawArgs: string): string {
    const clean: string = rawArgs.trim();
    if (clean === '' || clean === '{}') {
      return '{}';
    }
    try {
      if (name === 'probe_tcp_port') {
        const a: ProbePortArgs = JSON.parse(clean) as ProbePortArgs;
        return `${a.host ?? ''}:${a.port ?? ''}`;
      }
      if (name === 'dns_lookup') {
        const a: DnsLookupArgs = JSON.parse(clean) as DnsLookupArgs;
        return `${a.host ?? ''}${a.family !== undefined && a.family !== '' ? ' (' + a.family + ')' : ''}`;
      }
      if (name === 'scan_ports') {
        const a: ScanPortsArgs = JSON.parse(clean) as ScanPortsArgs;
        return `${a.host ?? ''} [${a.ports !== undefined && a.ports !== '' ? a.ports : '常用端口'}]`;
      }
      if (name === 'inspect_tls_cert') {
        const a: TlsCertArgs = JSON.parse(clean) as TlsCertArgs;
        return `${a.host ?? ''}:${a.port ?? 443}`;
      }
      if (name === 'ssh_exec') {
        const a: SshExecArgs = JSON.parse(clean) as SshExecArgs;
        return `${a.host ?? ''} $ ${(a.command ?? '').slice(0, 48)}`;
      }
    } catch (_err) {
      // Fallback to raw preview
    }
    return clean.length > 60 ? `${clean.substring(0, 60)}...` : clean;
  }

  private static matchSshHost(hosts: HostItem[], query: string): HostItem | null {
    const q: string = query.trim().toLowerCase();
    if (q === '') {
      return null;
    }
    const sshHosts: HostItem[] = [];
    for (let i = 0; i < hosts.length; i++) {
      if (hosts[i].mode === 'ssh') {
        sshHosts.push(hosts[i]);
      }
    }
    for (let i = 0; i < sshHosts.length; i++) {
      if (sshHosts[i].name.toLowerCase() === q || sshHosts[i].host.toLowerCase() === q) {
        return sshHosts[i];
      }
    }
    for (let i = 0; i < sshHosts.length; i++) {
      const h: HostItem = sshHosts[i];
      const userHost: string = `${h.username}@${h.host}`.toLowerCase();
      if (userHost === q || h.name.toLowerCase().includes(q) || h.host.toLowerCase().includes(q)) {
        return h;
      }
    }
    return null;
  }

  private static async executeLocalTool(
    name: string,
    rawArgs: string,
    hooks?: AgentStreamHooks
  ): Promise<ToolCallRecord> {
    if (name === 'list_hosts') {
      const hosts: HostItem[] = await HostDao.queryPage('全部', 0, 20);
      const summaryLines: string[] = [];
      for (let i = 0; i < hosts.length; i++) {
        summaryLines.push(`${hosts[i].name} [${hosts[i].mode}] (${hosts[i].username}@${hosts[i].host}:${hosts[i].port})`);
      }
      return {
        toolName: 'list_hosts',
        argsSummary: '{}',
        resultSummary: summaryLines.length > 0 ? summaryLines.join('\n') : '暂无主机记录',
        success: true
      };
    }

    if (name === 'search_commands') {
      let keyword: string = '';
      try {
        const parsed: SearchCmdArgs = JSON.parse(rawArgs) as SearchCmdArgs;
        keyword = parsed.keyword !== undefined ? parsed.keyword : '';
      } catch (_e) {
        keyword = rawArgs;
      }
      const hits: CommandBugItem[] = await CommandBugDao.search(keyword, 'all');
      const lines: string[] = [];
      for (let i = 0; i < Math.min(hits.length, 5); i++) {
        lines.push(`[${hits[i].category}] ${hits[i].title}: ${hits[i].commandText}`);
      }
      return {
        toolName: 'search_commands',
        argsSummary: `keyword="${keyword}"`,
        resultSummary: lines.length > 0 ? lines.join('\n') : '未匹配到本地指令或排错记录',
        success: true
      };
    }

    if (name === 'save_bug_log') {
      try {
        const args: SaveBugArgs = JSON.parse(rawArgs) as SaveBugArgs;
        const item: CommandBugItem = {
          id: 0,
          kind: 'bug',
          title: args.title !== undefined && args.title !== '' ? args.title : 'AI 归档排错记录',
          category: args.category !== undefined && args.category !== '' ? args.category : 'Linux',
          commandText: args.commandText !== undefined ? args.commandText : '',
          note: args.note !== undefined ? args.note : '',
          status: 'open',
          isFavorite: true,
          updatedAt: Date.now()
        };
        const newId: number = await CommandBugDao.insert(item);
        return {
          toolName: 'save_bug_log',
          argsSummary: item.title,
          resultSummary: `已写入排错知识库 (id=${newId})`,
          success: true
        };
      } catch (err) {
        return {
          toolName: 'save_bug_log',
          argsSummary: rawArgs,
          resultSummary: `保存失败: ${formatErrorMessage(err, '写入排错库异常')}`,
          success: false
        };
      }
    }

    if (name === 'list_open_bugs') {
      const openList: CommandBugItem[] = await CommandBugDao.search('', 'bug');
      const lines: string[] = [];
      for (let i = 0; i < openList.length; i++) {
        if (openList[i].status === 'open') {
          lines.push(`[${openList[i].category}] ${openList[i].title} -> ${openList[i].commandText}`);
        }
      }
      return {
        toolName: 'list_open_bugs',
        argsSummary: '{}',
        resultSummary: lines.length > 0 ? lines.join('\n') : '当前暂无待排查的 open 故障记录',
        success: true
      };
    }

    if (name === 'probe_tcp_port') {
      let targetHost: string = '';
      let targetPort: number = 0;
      try {
        const args: ProbePortArgs = JSON.parse(rawArgs) as ProbePortArgs;
        targetHost = typeof args.host === 'string' ? args.host.trim() : '';
        if (typeof args.port === 'number') {
          targetPort = Math.floor(args.port);
        } else if (typeof args.port === 'string') {
          targetPort = parseInt(args.port.trim(), 10);
        }
      } catch (_parseErr) {
        return {
          toolName: 'probe_tcp_port',
          argsSummary: rawArgs,
          resultSummary: '参数解析失败，需提供 JSON 格式的 host 与 port',
          success: false
        };
      }
      if (targetHost === '' || isNaN(targetPort) || targetPort < 1 || targetPort > 65535) {
        return {
          toolName: 'probe_tcp_port',
          argsSummary: rawArgs,
          resultSummary: '参数无效：请提供有效的 host 与 1~65535 端口',
          success: false
        };
      }
      let ok: boolean = false;
      let summary: string = '';
      try {
        const scanRes: LocalPortScanResult = await sshNative.localScanPorts(targetHost, [targetPort], 3500);
        if (!scanRes.ok || scanRes.results.length === 0) {
          summary = `TCP ${targetHost}:${targetPort} 探测失败: ${scanRes.error !== '' ? scanRes.error : '无法解析目标地址'}`;
        } else {
          const entry: LocalPortScanEntry = scanRes.results[0];
          const ipTag: string = scanRes.resolvedIp !== '' && scanRes.resolvedIp !== targetHost
            ? ` (${scanRes.resolvedIp})`
            : '';
          const svc: string = getPortServiceLabel(targetPort);
          const rttStr: string = formatLatencyMs(entry.latencyMs);
          if (entry.status === 'open') {
            ok = true;
            const bannerPart: string = entry.banner !== '' ? ` · Banner: ${entry.banner}` : '';
            summary = `TCP ${targetHost}${ipTag}:${targetPort} [${svc}] 连通成功，RTT ${rttStr}${bannerPart}`;
          } else if (entry.status === 'closed') {
            summary = `TCP ${targetHost}${ipTag}:${targetPort} [${svc}] 端口已关闭（Connection Refused，RTT ${rttStr}）`;
          } else {
            summary = `TCP ${targetHost}${ipTag}:${targetPort} [${svc}] 连接超时（${rttStr}），可能被防火墙/安全组丢弃`;
          }
        }
      } catch (err) {
        summary = `TCP ${targetHost}:${targetPort} 探测异常: ${formatErrorMessage(err, '原生探测失败')}`;
      }
      try {
        await ToolHistoryDao.insert({
          id: 0,
          toolType: 'probe',
          inputSummary: `Agent TCP ${targetHost}:${targetPort}`,
          outputSummary: summary,
          createdAt: Date.now()
        });
      } catch (_dbErr) {
        // Ignore history logging error
      }
      return {
        toolName: 'probe_tcp_port',
        argsSummary: `${targetHost}:${targetPort}`,
        resultSummary: summary,
        success: ok
      };
    }

    if (name === 'dns_lookup') {
      let targetHost: string = '';
      let family: string = 'all';
      try {
        const args: DnsLookupArgs = JSON.parse(rawArgs) as DnsLookupArgs;
        targetHost = typeof args.host === 'string' ? args.host.trim() : '';
        if (typeof args.family === 'string') {
          const fLower: string = args.family.trim().toLowerCase();
          if (fLower === 'v4' || fLower === 'ipv4' || fLower === 'a') {
            family = 'v4';
          } else if (fLower === 'v6' || fLower === 'ipv6' || fLower === 'aaaa') {
            family = 'v6';
          }
        }
      } catch (_e) {
        targetHost = rawArgs.trim();
      }
      if (targetHost === '') {
        return {
          toolName: 'dns_lookup',
          argsSummary: rawArgs,
          resultSummary: '请提供需要解析的域名或主机名',
          success: false
        };
      }
      try {
        const res: LocalDnsResult = await sshNative.localDnsResolve(targetHost, family);
        if (!res.ok) {
          return {
            toolName: 'dns_lookup',
            argsSummary: `${targetHost} (${family})`,
            resultSummary: `DNS 解析 ${targetHost} 失败: ${res.error}`,
            success: false
          };
        }
        const lines: string[] = [];
        lines.push(`域名: ${res.host}${res.canonicalName !== '' && res.canonicalName !== res.host ? ' (CNAME: ' + res.canonicalName + ')' : ''} · 耗时 ${formatLatencyMs(res.latencyMs)}`);
        for (let i = 0; i < res.addresses.length; i++) {
          const fam: string = i < res.families.length ? res.families[i] : 'IP';
          lines.push(`[${fam}] ${res.addresses[i]}`);
        }
        const summary: string = lines.join('\n');
        try {
          await ToolHistoryDao.insert({
            id: 0,
            toolType: 'probe',
            inputSummary: `Agent DNS ${targetHost} (${family})`,
            outputSummary: `${res.addresses.length} 条记录 (${formatLatencyMs(res.latencyMs)})`,
            createdAt: Date.now()
          });
        } catch (_dbErr) {
          // Ignore
        }
        return {
          toolName: 'dns_lookup',
          argsSummary: `${targetHost} (${family})`,
          resultSummary: summary,
          success: true
        };
      } catch (err) {
        return {
          toolName: 'dns_lookup',
          argsSummary: targetHost,
          resultSummary: `DNS 解析异常: ${formatErrorMessage(err, '原生解析失败')}`,
          success: false
        };
      }
    }

    if (name === 'scan_ports') {
      let targetHost: string = '';
      let portsSpec: string = '';
      try {
        const args: ScanPortsArgs = JSON.parse(rawArgs) as ScanPortsArgs;
        targetHost = typeof args.host === 'string' ? args.host.trim() : '';
        portsSpec = typeof args.ports === 'string' ? args.ports.trim() : '';
      } catch (_e) {
        return {
          toolName: 'scan_ports',
          argsSummary: rawArgs,
          resultSummary: '参数解析失败，需提供 JSON 格式的 host 与可选 ports',
          success: false
        };
      }
      if (targetHost === '') {
        return {
          toolName: 'scan_ports',
          argsSummary: rawArgs,
          resultSummary: '目标主机不能为空',
          success: false
        };
      }
      const parsedPorts: number[] = portsSpec !== '' ? parsePortSpec(portsSpec, 32) : DEFAULT_SCAN_PORTS.slice();
      const scanList: number[] = parsedPorts.length > 0 ? parsedPorts : DEFAULT_SCAN_PORTS.slice();
      try {
        const res: LocalPortScanResult = await sshNative.localScanPorts(targetHost, scanList, 1800);
        if (!res.ok) {
          return {
            toolName: 'scan_ports',
            argsSummary: `${targetHost} (${scanList.length} ports)`,
            resultSummary: `端口扫描失败: ${res.error}`,
            success: false
          };
        }
        const openLines: string[] = [];
        let closedCnt: number = 0;
        let timeoutCnt: number = 0;
        for (let i = 0; i < res.results.length; i++) {
          const item: LocalPortScanEntry = res.results[i];
          if (item.status === 'open') {
            const bannerText: string = item.banner !== '' ? ` · Banner: ${item.banner}` : '';
            openLines.push(`OPEN ${item.port}/${getPortServiceLabel(item.port)} (${formatLatencyMs(item.latencyMs)})${bannerText}`);
          } else if (item.status === 'closed') {
            closedCnt += 1;
          } else {
            timeoutCnt += 1;
          }
        }
        const header: string = `目标 ${res.host}${res.resolvedIp !== '' ? ' (' + res.resolvedIp + ')' : ''} · 扫描 ${res.results.length} 个端口：开放 ${openLines.length} / 关闭 ${closedCnt} / 超时 ${timeoutCnt}`;
        const summary: string = openLines.length > 0 ? `${header}\n${openLines.join('\n')}` : `${header}\n未发现开放端口`;
        try {
          await ToolHistoryDao.insert({
            id: 0,
            toolType: 'probe',
            inputSummary: `Agent Scan ${targetHost} (${scanList.length}p)`,
            outputSummary: header,
            createdAt: Date.now()
          });
        } catch (_dbErr) {
          // Ignore
        }
        return {
          toolName: 'scan_ports',
          argsSummary: `${targetHost} (${scanList.length} ports)`,
          resultSummary: summary,
          success: true
        };
      } catch (err) {
        return {
          toolName: 'scan_ports',
          argsSummary: targetHost,
          resultSummary: `端口扫描异常: ${formatErrorMessage(err, '原生扫描失败')}`,
          success: false
        };
      }
    }

    if (name === 'inspect_tls_cert') {
      let targetHost: string = '';
      let portStr: string = '';
      try {
        const args: TlsCertArgs = JSON.parse(rawArgs) as TlsCertArgs;
        targetHost = typeof args.host === 'string' ? args.host.trim() : '';
        if (typeof args.port === 'number' && args.port >= 1 && args.port <= 65535) {
          portStr = `${Math.floor(args.port)}`;
        } else if (typeof args.port === 'string') {
          portStr = args.port.trim();
        }
      } catch (_e) {
        targetHost = rawArgs.trim();
      }
      if (targetHost === '') {
        return {
          toolName: 'inspect_tls_cert',
          argsSummary: rawArgs,
          resultSummary: '请提供需要检测 TLS 证书的域名或 IP',
          success: false
        };
      }
      const res: TlsInspectResult = await inspectTlsEndpoint(targetHost, portStr, 6000);
      if (!res.ok) {
        return {
          toolName: 'inspect_tls_cert',
          argsSummary: `${res.host !== '' ? res.host : targetHost}:${res.port}`,
          resultSummary: `TLS 证书检测失败: ${res.error}`,
          success: false
        };
      }
      const lines: string[] = [];
      lines.push(`TLS ${res.host}:${res.port} (${res.latencyMs} ms) · ${res.protocol} · ${res.cipherSuite}`);
      if (res.cert !== null && res.cert.ok) {
        const expTag: string = res.cert.isExpired ? '已过期' : `剩余 ${res.cert.daysRemaining} 天`;
        lines.push(`Subject: ${res.cert.subject}`);
        lines.push(`Issuer: ${res.cert.issuer}`);
        lines.push(`Valid: ${res.cert.notBefore} ~ ${res.cert.notAfter} (${expTag})`);
        lines.push(`Key/Sig: ${res.cert.pubKeyInfo} · ${res.cert.sigAlg}`);
        lines.push(`SHA-256: ${res.cert.sha256Fingerprint}`);
        if (res.cert.sanList.length > 0) {
          lines.push(`SANs: ${res.cert.sanList.slice(0, 6).join(', ')}`);
        }
      } else {
        lines.push(`证书解析告警: ${res.error}`);
      }
      const summary: string = lines.join('\n');
      try {
        await ToolHistoryDao.insert({
          id: 0,
          toolType: 'probe',
          inputSummary: `Agent TLS ${res.host}:${res.port}`,
          outputSummary: res.cert !== null && res.cert.ok
            ? `${res.protocol} · ${res.cert.isExpired ? '已过期' : '剩余 ' + res.cert.daysRemaining + ' 天'}`
            : `${res.protocol} (${res.latencyMs} ms)`,
          createdAt: Date.now()
        });
      } catch (_dbErr) {
        // Ignore
      }
      return {
        toolName: 'inspect_tls_cert',
        argsSummary: `${res.host}:${res.port}`,
        resultSummary: summary,
        success: true
      };
    }

    if (name === 'ssh_exec') {
      let targetQuery: string = '';
      let command: string = '';
      try {
        const args: SshExecArgs = JSON.parse(rawArgs) as SshExecArgs;
        targetQuery = typeof args.host === 'string' ? args.host.trim() : '';
        command = typeof args.command === 'string' ? args.command.trim() : '';
      } catch (_e) {
        return {
          toolName: 'ssh_exec',
          argsSummary: rawArgs,
          resultSummary: '参数解析失败，需提供 JSON 格式的 host 与 command',
          success: false
        };
      }
      if (targetQuery === '' || command === '') {
        return {
          toolName: 'ssh_exec',
          argsSummary: rawArgs,
          resultSummary: 'host 与 command 参数均不能为空',
          success: false
        };
      }
      const allHosts: HostItem[] = await HostDao.queryPage('全部', 0, 50);
      const matched: HostItem | null = AgentService.matchSshHost(allHosts, targetQuery);
      if (matched === null) {
        const sshNames: string[] = [];
        for (let i = 0; i < allHosts.length; i++) {
          if (allHosts[i].mode === 'ssh') {
            sshNames.push(`${allHosts[i].name} (${allHosts[i].host})`);
          }
        }
        return {
          toolName: 'ssh_exec',
          argsSummary: `${targetQuery} $ ${command.slice(0, 48)}`,
          resultSummary: sshNames.length > 0
            ? `未找到名为「${targetQuery}」的 SSH 主机。当前可用 SSH 主机：${sshNames.join('、')}`
            : `未找到名为「${targetQuery}」的 SSH 主机（当前尚未配置真实 SSH 主机，仅支持对 ssh 模式主机执行远程命令）`,
          success: false
        };
      }

      if (hooks === undefined || hooks.confirmRemoteExec === undefined) {
        return {
          toolName: 'ssh_exec',
          argsSummary: `${matched.name} $ ${command.slice(0, 48)}`,
          resultSummary: '当前会话入口未启用用户授权弹窗，安全策略已拒绝自动执行远程命令。请在回复中给出建议命令供用户手动发往终端执行。',
          success: false
        };
      }

      const dangerReason: string = isDangerousCommand(command);
      let approved: boolean = false;
      try {
        approved = await hooks.confirmRemoteExec(matched, command, dangerReason);
      } catch (_confirmErr) {
        approved = false;
      }
      if (!approved) {
        return {
          toolName: 'ssh_exec',
          argsSummary: `${matched.name} $ ${command.slice(0, 48)}`,
          resultSummary: `用户拒绝了在 ${matched.name} (${matched.username}@${matched.host}:${matched.port}) 上执行命令：${command}`,
          success: false
        };
      }

      const execRes: NativeExecResult = await NativeSshTransport.execCommand(matched, command, 10000);
      const outParts: string[] = [];
      outParts.push(`主机: ${matched.name} (${matched.username}@${matched.host}:${matched.port}) · exit=${execRes.exitCode} · ${execRes.durationMs} ms`);
      if (!execRes.ok && execRes.error !== '') {
        outParts.push(`错误: ${execRes.error}`);
      }
      if (execRes.stdout.trim() !== '') {
        const clippedOut: string = execRes.stdout.length > 3000
          ? `${execRes.stdout.substring(0, 3000)}\n...[输出已截断]`
          : execRes.stdout.trim();
        outParts.push(`STDOUT:\n${clippedOut}`);
      }
      if (execRes.stderr.trim() !== '') {
        const clippedErr: string = execRes.stderr.length > 1500
          ? `${execRes.stderr.substring(0, 1500)}\n...[错误输出已截断]`
          : execRes.stderr.trim();
        outParts.push(`STDERR:\n${clippedErr}`);
      }
      if (execRes.stdout.trim() === '' && execRes.stderr.trim() === '' && execRes.ok) {
        outParts.push('(命令已执行完成，无标准输出)');
      }

      try {
        await ToolHistoryDao.insert({
          id: 0,
          toolType: 'probe',
          inputSummary: `Agent SSH ${matched.host}: ${command.slice(0, 60)}`,
          outputSummary: execRes.ok ? `exit=${execRes.exitCode} (${execRes.durationMs} ms)` : execRes.error,
          createdAt: Date.now()
        });
      } catch (_dbErr) {
        // Ignore
      }

      return {
        toolName: 'ssh_exec',
        argsSummary: `${matched.name} $ ${command.slice(0, 48)}`,
        resultSummary: outParts.join('\n'),
        success: execRes.ok && execRes.exitCode === 0
      };
    }

    return {
      toolName: name,
      argsSummary: rawArgs,
      resultSummary: '未知工具',
      success: false
    };
  }

  private static extractDomainOrHost(text: string): string {
    const urlMatch: RegExpMatchArray | null = text.match(/https?:\/\/([a-zA-Z0-9.-]+(?::\d{1,5})?)/i);
    if (urlMatch !== null && urlMatch.length > 1) {
      return urlMatch[1];
    }
    const ipv4Match: RegExpMatchArray | null = text.match(/\b(\d{1,3}(?:\.\d{1,3}){3}(?::\d{1,5})?)\b/);
    if (ipv4Match !== null && ipv4Match.length > 1) {
      return ipv4Match[1];
    }
    const domainMatch: RegExpMatchArray | null = text.match(/\b([a-zA-Z0-9-]+(?:\.[a-zA-Z0-9-]+)+(?::\d{1,5})?)\b/);
    if (domainMatch !== null && domainMatch.length > 1) {
      return domainMatch[1];
    }
    return '';
  }

  private static extractShellCommand(text: string): string {
    return extractShellCommandFromText(text);
  }

  private static async runOfflineAgent(
    prompt: string,
    contextLog: string,
    history: ChatMessageItem[],
    hooks?: AgentStreamHooks
  ): Promise<AgentReply> {
    await delayMs(200);
    const promptLower: string = prompt.toLowerCase();
    const lower: string = `${prompt}\n${contextLog}`.toLowerCase();
    const calls: ToolCallRecord[] = [];

    const runTool = async (toolName: string, rawArgs: string): Promise<ToolCallRecord> => {
      hooks?.onToolStart?.(toolName, AgentService.summarizeToolArgs(toolName, rawArgs));
      const rec: ToolCallRecord = await AgentService.executeLocalTool(toolName, rawArgs, hooks);
      calls.push(rec);
      hooks?.onToolDone?.(rec);
      return rec;
    };

    const wantsArchive: boolean =
      promptLower.includes('记录') ||
      promptLower.includes('归档') ||
      promptLower.includes('写入排错') ||
      (promptLower.includes('保存') &&
        (promptLower.includes('日志') || promptLower.includes('排错') || promptLower.includes('问题') || promptLower.includes('bug')));
    if (wantsArchive) {
      let lastAssistNote: string = `由 OpsPocket AI Agent 根据会话自动归档。原始描述：${prompt}`;
      let lastAssistCmd: string = 'ss -tulpn && df -h';
      for (let i = history.length - 1; i >= 0; i--) {
        if (history[i].role === 'assistant') {
          lastAssistNote = history[i].content;
          if (history[i].suggestedCommand !== '') {
            lastAssistCmd = history[i].suggestedCommand;
          }
          break;
        }
      }
      const bugArgs: SaveBugArgs = {
        title: `AI 协同排错记录：${prompt.substring(0, 18)}`,
        category: 'Linux',
        commandText: lastAssistCmd,
        note: lastAssistNote
      };
      const rec: ToolCallRecord = await runTool('save_bug_log', JSON.stringify(bugArgs));
      return {
        ok: true,
        content: `已结合上一轮上下文将问题归档至「指令 -> 排错日志」，可前往查看或直接发往终端复用。\n\n执行结果：${rec.resultSummary}`,
        reasoningContent: '',
        suggestedCommand: lastAssistCmd,
        toolCalls: calls,
        errorMessage: ''
      };
    }

    if (promptLower.includes('未解决') || promptLower.includes('待排查') || promptLower.includes('故障列表') || promptLower.includes('open bug')) {
      const rec: ToolCallRecord = await runTool('list_open_bugs', '{}');
      return {
        ok: true,
        content: `已检索本地排错知识库中的「排查中 (open)」故障列表：\n\n${rec.resultSummary}\n\n可前往「指令 -> 排错踩坑日志」点击状态标签切换为已解决。`,
        reasoningContent: '',
        suggestedCommand: 'systemctl status nginx && df -h',
        toolCalls: calls,
        errorMessage: ''
      };
    }

    if (promptLower.includes('证书') || promptLower.includes('tls') || promptLower.includes('ssl')) {
      const target: string = AgentService.extractDomainOrHost(prompt) !== ''
        ? AgentService.extractDomainOrHost(prompt)
        : AgentService.extractDomainOrHost(contextLog);
      const cleanHost: string = target !== '' ? target : 'www.baidu.com';
      const tlsArgs: TlsCertArgs = { host: cleanHost };
      const rec: ToolCallRecord = await runTool('inspect_tls_cert', JSON.stringify(tlsArgs));
      return {
        ok: true,
        content: `### TLS 证书端侧实测\n已调用原生 OpenSSL 工具 \`inspect_tls_cert\` 完成握手与 X.509 解析：\n\n\`\`\`text\n${rec.resultSummary}\n\`\`\``,
        reasoningContent: '',
        suggestedCommand: `tls ${cleanHost}`,
        toolCalls: calls,
        errorMessage: ''
      };
    }

    if (promptLower.includes('dns') || promptLower.includes('解析域名') || promptLower.includes('域名解析')) {
      const target: string = AgentService.extractDomainOrHost(prompt) !== ''
        ? AgentService.extractDomainOrHost(prompt)
        : AgentService.extractDomainOrHost(contextLog);
      const hostOnly: string = (target !== '' ? target : 'api.deepseek.com').split(':')[0];
      const dnsArgs: DnsLookupArgs = { host: hostOnly, family: 'all' };
      const rec: ToolCallRecord = await runTool('dns_lookup', JSON.stringify(dnsArgs));
      return {
        ok: true,
        content: `### DNS 原生解析结果\n已调用 \`dns_lookup\` 完成双栈解析：\n\n\`\`\`text\n${rec.resultSummary}\n\`\`\``,
        reasoningContent: '',
        suggestedCommand: `dns ${hostOnly}`,
        toolCalls: calls,
        errorMessage: ''
      };
    }

    if (promptLower.includes('扫端口') || promptLower.includes('端口扫描') || promptLower.includes('scan')) {
      const target: string = AgentService.extractDomainOrHost(prompt) !== ''
        ? AgentService.extractDomainOrHost(prompt)
        : AgentService.extractDomainOrHost(contextLog);
      const hostOnly: string = (target !== '' ? target : '127.0.0.1').split(':')[0];
      const scanArgs: ScanPortsArgs = { host: hostOnly };
      const rec: ToolCallRecord = await runTool('scan_ports', JSON.stringify(scanArgs));
      return {
        ok: true,
        content: `### 端口并发扫描结果\n已调用原生 C++ 工具 \`scan_ports\` 对 **${hostOnly}** 完成常用端口扫描：\n\n\`\`\`text\n${rec.resultSummary}\n\`\`\``,
        reasoningContent: '',
        suggestedCommand: `scan ${hostOnly}`,
        toolCalls: calls,
        errorMessage: ''
      };
    }

    if (promptLower.includes('探测') || promptLower.includes('测端口') || promptLower.includes('通不通') || promptLower.includes('连通')) {
      const target: HostPortTarget | null = extractHostPortFromText(prompt, contextLog);
      const targetHost: string = target !== null ? target.host : '127.0.0.1';
      const targetPort: number = target !== null ? target.port : 22;
      const probeArgs: ProbePortArgs = { host: targetHost, port: targetPort };
      const rec: ToolCallRecord = await runTool('probe_tcp_port', JSON.stringify(probeArgs));
      return {
        ok: true,
        content:
          `已调用原生 C++ 双栈工具 \`probe_tcp_port\` 完成实测：\n\n` +
          `- 探测结果：${rec.resultSummary}\n` +
          `- 探测记录已自动归档到工具历史库。\n\n` +
          `如需同时确认对端服务监听情况，可执行：\n\`\`\`bash\nss -tulpn | grep :${targetPort}\n\`\`\``,
        reasoningContent: '',
        suggestedCommand: `ss -tulpn | grep :${targetPort}`,
        toolCalls: calls,
        errorMessage: ''
      };
    }

    if (promptLower.includes('主机') || promptLower.includes('服务器') || promptLower.includes('host') || promptLower.includes('沙箱')) {
      const rec: ToolCallRecord = await runTool('list_hosts', '{}');
      return {
        ok: true,
        content: `已检索本地主机列表，当前可用节点如下：\n\n${rec.resultSummary}\n\n建议优先连接「sandbox-web-01（故障演练机）」体验终端排错、SFTP 与 AI 诊断闭环。`,
        reasoningContent: '',
        suggestedCommand: 'df -h && systemctl status nginx',
        toolCalls: calls,
        errorMessage: ''
      };
    }

    if (lower.includes('cuda') || lower.includes('显存') || lower.includes('gpu') || lower.includes('ops-trainer') || lower.includes('4096')) {
      const kwArgs: SearchCmdArgs = { keyword: 'oom' };
      await runTool('search_commands', JSON.stringify(kwArgs));
      return {
        ok: true,
        content:
          '### GPU / Docker OOM 根因诊断\n' +
          '1. **现象识别**：检测到 `CUDA out of memory` 或容器 `ops-trainer` 异常退出（Exited 137 / OOMKilled）。\n' +
          '2. **根因分析**：僵尸训练进程 PID `4096` 占用过量 GPU 显存（约 22.6 GiB），导致新任务显存不足并触发 OOMKilled。\n' +
          '3. **修复步骤**：先终止异常进程 `4096` 释放显存，再重启 `ops-trainer` 容器并运行 `nvidia-smi` 复查。\n\n' +
          '建议修复命令：\n```bash\nkill -9 4096 && docker restart ops-trainer\n```',
        reasoningContent: '',
        suggestedCommand: 'kill -9 4096 && docker restart ops-trainer',
        toolCalls: calls,
        errorMessage: ''
      };
    }

    if (lower.includes('502') || lower.includes('nginx') || lower.includes('no space') || lower.includes('磁盘') || lower.includes('98%')) {
      const kw: string = lower.includes('502') || lower.includes('nginx') ? '502' : '磁盘';
      const kwArgs: SearchCmdArgs = { keyword: kw };
      await runTool('search_commands', JSON.stringify(kwArgs));
      return {
        ok: true,
        content:
          '### AI 根因诊断报告\n' +
          '1. **现象识别**：检测到 Nginx upstream 502 / 磁盘空间不足（Use% 98%）。\n' +
          '2. **根因分析**：超大日志文件 `/var/log/huge-access.log` 占满根分区，同时上游/Nginx 服务处于异常状态。\n' +
          '3. **修复建议**：先清理膨胀日志（或可在 SFTP 中删除），再检查配置并重启 Nginx。\n\n' +
          `本地知识库参考：\n\`\`\`bash\nrm /var/log/huge-access.log && systemctl restart nginx\n\`\`\``,
        reasoningContent: '',
        suggestedCommand: 'rm /var/log/huge-access.log && systemctl restart nginx',
        toolCalls: calls,
        errorMessage: ''
      };
    }

    if (promptLower.includes('清空') || promptLower.includes('删掉所有') || promptLower.includes('格式化') || promptLower.includes('rm -rf')) {
      return {
        ok: true,
        content: '检测到危险文件清理意图，已生成带高危拦截保护的命令建议，执行前务必核对路径！',
        reasoningContent: '',
        suggestedCommand: 'rm -rf /var/log/*.old',
        toolCalls: calls,
        errorMessage: ''
      };
    }

    if (promptLower.includes('端口') || promptLower.includes('8080') || promptLower.includes('占用')) {
      const kwArgs: SearchCmdArgs = { keyword: '端口' };
      const rec: ToolCallRecord = await runTool('search_commands', JSON.stringify(kwArgs));
      return {
        ok: true,
        content: `可以通过 \`ss -tulpn\` 快速排查监听端口与所属 PID，以下为本地指令库匹配结果：\n\n${rec.resultSummary}`,
        reasoningContent: '',
        suggestedCommand: 'ss -tulpn | grep :8080',
        toolCalls: calls,
        errorMessage: ''
      };
    }

    if (lower.includes('内存') || lower.includes('oom') || lower.includes('进程')) {
      return {
        ok: true,
        content: '建议先通过 `free -m` 确认可用内存，再按内存占用降序排查前 10 个进程。',
        reasoningContent: '',
        suggestedCommand: 'ps aux --sort=-%mem | head -n 11',
        toolCalls: calls,
        errorMessage: ''
      };
    }

    const kwArgs: SearchCmdArgs = { keyword: prompt.trim().slice(0, 8) };
    const searchRec: ToolCallRecord = await runTool('search_commands', JSON.stringify(kwArgs));
    return {
      ok: true,
      content:
        `### 离线智能引擎\n已收到请求：**「${prompt}」**\n\n` +
        `本地知识库检索：\n${searchRec.resultSummary}\n\n` +
        '> 提示：可在离线模式直接输入「解析 api.deepseek.com DNS」「检查 example.com TLS 证书」「扫描 127.0.0.1 端口」体验原生工具；或在「模型配置」开启云端流式模式连接真实大模型执行完整 ReAct + 授权 SSH 巡检。',
      reasoningContent: '',
      suggestedCommand: 'df -h && free -m',
      toolCalls: calls,
      errorMessage: ''
    };
  }

  private static async requestGetModels(url: string, apiKey: string): Promise<ModelFetchResult> {
    const headers: Record<string, string> = {
      'Accept': 'application/json'
    };
    const cleanKey: string = apiKey.trim();
    if (cleanKey !== '') {
      headers['Authorization'] = `Bearer ${cleanKey}`;
    }
    const req: http.HttpRequest = http.createHttp();
    try {
      const resp: http.HttpResponse = await req.request(url, {
        method: http.RequestMethod.GET,
        header: headers,
        connectTimeout: 10000,
        readTimeout: 15000
      });
      const raw: string = typeof resp.result === 'string' ? resp.result : JSON.stringify(resp.result);
      if (resp.responseCode < 200 || resp.responseCode >= 300) {
        let errDetail: string = `HTTP ${resp.responseCode}`;
        try {
          const errObj: OpenAiResponse = JSON.parse(raw) as OpenAiResponse;
          if (errObj.error !== undefined && errObj.error.message !== undefined && errObj.error.message !== '') {
            errDetail = `${errDetail}: ${errObj.error.message}`;
          }
        } catch (_e) {
          // Keep HTTP status message
        }
        return { ok: false, models: [], errorMessage: errDetail };
      }
      const models: string[] = parseModelIdsFromJson(raw);
      if (models.length === 0) {
        return { ok: false, models: [], errorMessage: '接口返回成功但未解析到模型列表，可手动输入模型标识' };
      }
      return { ok: true, models: models, errorMessage: '' };
    } catch (err) {
      const e: BusinessError = err as BusinessError;
      return { ok: false, models: [], errorMessage: `请求失败: ${e.message}` };
    } finally {
      req.destroy();
    }
  }

  static async fetchAvailableModels(baseUrl: string, apiKey: string): Promise<ModelFetchResult> {
    const cleanBase: string = normalizeBaseUrl(baseUrl);
    if (!cleanBase.startsWith('http://') && !cleanBase.startsWith('https://')) {
      return { ok: false, models: [], errorMessage: 'Base URL 必须以 http:// 或 https:// 开头' };
    }
    const primary: ModelFetchResult = await AgentService.requestGetModels(`${cleanBase}/models`, apiKey);
    if (primary.ok) {
      return primary;
    }
    if (cleanBase.endsWith('/v1')) {
      const rootBase: string = cleanBase.substring(0, cleanBase.length - 3);
      const ollamaFallback: ModelFetchResult = await AgentService.requestGetModels(`${rootBase}/api/tags`, '');
      if (ollamaFallback.ok) {
        return ollamaFallback;
      }
    }
    return primary;
  }

  private static async callOpenAiApi(
    profile: ModelProfileItem,
    messages: ChatCompletionMessage[],
    tools: OpenAiToolDef[] | null
  ): Promise<OpenAiResponse> {
    const cleanBase: string = normalizeBaseUrl(profile.baseUrl);
    const url: string = `${cleanBase}/chat/completions`;
    const bodyObj: ChatCompletionRequestBody = tools !== null
      ? {
          model: profile.modelName,
          messages: messages,
          temperature: profile.temperature,
          tools: tools
        }
      : {
          model: profile.modelName,
          messages: messages,
          temperature: profile.temperature
        };

    const headers: Record<string, string> = {
      'Content-Type': 'application/json'
    };
    const cleanKey: string = profile.apiKey.trim();
    if (cleanKey !== '') {
      headers['Authorization'] = `Bearer ${cleanKey}`;
    }
    const req: http.HttpRequest = http.createHttp();
    try {
      const resp: http.HttpResponse = await req.request(url, {
        method: http.RequestMethod.POST,
        header: headers,
        extraData: JSON.stringify(bodyObj),
        connectTimeout: 10000,
        readTimeout: 35000
      });
      const raw: string = typeof resp.result === 'string' ? resp.result : JSON.stringify(resp.result);
      if (resp.responseCode < 200 || resp.responseCode >= 300) {
        try {
          const errParsed: OpenAiResponse = JSON.parse(raw) as OpenAiResponse;
          if (errParsed.error !== undefined && errParsed.error.message !== undefined) {
            return errParsed;
          }
        } catch (_parseErr) {
          // Fallback to raw HTTP status message
        }
        return {
          error: { message: `HTTP ${resp.responseCode}: ${raw.slice(0, 120)}` }
        };
      }
      try {
        return JSON.parse(raw) as OpenAiResponse;
      } catch (_jsonErr) {
        return {
          error: { message: `接口返回非 JSON 响应: ${raw.slice(0, 120)}` }
        };
      }
    } finally {
      req.destroy();
    }
  }

  private static async callOpenAiStreamApi(
    profile: ModelProfileItem,
    messages: ChatCompletionMessage[],
    tools: OpenAiToolDef[] | null,
    reasoningPrefix: string,
    hooks?: AgentStreamHooks,
    abortController?: AgentAbortController
  ): Promise<StreamStepResult> {
    if (abortController !== undefined && abortController.isAborted()) {
      return {
        ok: true,
        aborted: true,
        content: '',
        reasoningContent: '',
        toolCalls: [],
        errorMessage: ''
      };
    }

    const cleanBase: string = normalizeBaseUrl(profile.baseUrl);
    const url: string = `${cleanBase}/chat/completions`;
    const bodyObj: ChatCompletionRequestBody = tools !== null
      ? {
          model: profile.modelName,
          messages: messages,
          temperature: profile.temperature,
          stream: true,
          tools: tools
        }
      : {
          model: profile.modelName,
          messages: messages,
          temperature: profile.temperature,
          stream: true
        };

    const headers: Record<string, string> = {
      'Content-Type': 'application/json',
      'Accept': 'text/event-stream, application/json'
    };
    const cleanKey: string = profile.apiKey.trim();
    if (cleanKey !== '') {
      headers['Authorization'] = `Bearer ${cleanKey}`;
    }

    const req: http.HttpRequest = http.createHttp();
    const decoder: Utf8StreamDecoder = new Utf8StreamDecoder();
    const acc: SseChatStreamAccumulator = new SseChatStreamAccumulator();
    let reqDestroyed: boolean = false;
    const safeDestroy = (): void => {
      if (reqDestroyed) {
        return;
      }
      reqDestroyed = true;
      try {
        req.off('dataReceive');
      } catch (_offErr) {
        // Ignore off errors
      }
      try {
        req.destroy();
      } catch (_destErr) {
        // Ignore destroy errors
      }
    };

    const emitDeltas = (delta: SseDeltaResult): void => {
      if (delta.reasoningDelta !== '' && hooks?.onReasoningDelta !== undefined) {
        const combinedReasoning: string = reasoningPrefix !== ''
          ? `${reasoningPrefix}\n\n${acc.getReasoningContent()}`
          : acc.getReasoningContent();
        hooks.onReasoningDelta(delta.reasoningDelta, combinedReasoning);
      }
      if (delta.contentDelta !== '' && hooks?.onContentDelta !== undefined) {
        hooks.onContentDelta(delta.contentDelta, acc.getContent());
      }
    };

    if (abortController !== undefined) {
      abortController.onAbort(() => {
        safeDestroy();
      });
    }

    req.on('dataReceive', (data: ArrayBuffer) => {
      if (abortController !== undefined && abortController.isAborted()) {
        return;
      }
      const chunkText: string = decoder.push(new Uint8Array(data));
      if (chunkText !== '') {
        const delta: SseDeltaResult = acc.pushChunk(chunkText);
        emitDeltas(delta);
      }
    });

    try {
      const responseCode: number = await req.requestInStream(url, {
        method: http.RequestMethod.POST,
        header: headers,
        extraData: JSON.stringify(bodyObj),
        connectTimeout: 10000,
        readTimeout: 60000
      });

      const remainingText: string = decoder.flush();
      if (remainingText !== '') {
        emitDeltas(acc.pushChunk(remainingText));
      }
      emitDeltas(acc.finish());

      if (abortController !== undefined && abortController.isAborted()) {
        return {
          ok: true,
          aborted: true,
          content: acc.getContent(),
          reasoningContent: acc.getReasoningContent(),
          toolCalls: [],
          errorMessage: ''
        };
      }

      if (responseCode < 200 || responseCode >= 300) {
        const apiErr: string = acc.getApiError();
        const detail: string = apiErr !== ''
          ? apiErr
          : `HTTP ${responseCode}: ${acc.getRawBody().slice(0, 140)}`;
        return {
          ok: false,
          aborted: false,
          content: '',
          reasoningContent: '',
          toolCalls: [],
          errorMessage: detail
        };
      }

      if (acc.getApiError() !== '' && acc.getContent() === '' && acc.getToolCalls().length === 0) {
        return {
          ok: false,
          aborted: false,
          content: '',
          reasoningContent: '',
          toolCalls: [],
          errorMessage: acc.getApiError()
        };
      }

      const sseCalls: SseToolCallItem[] = acc.getToolCalls();
      const mappedCalls: OpenAiToolCall[] = [];
      for (let i = 0; i < sseCalls.length; i++) {
        mappedCalls.push({
          id: sseCalls[i].id,
          type: sseCalls[i].type,
          function: {
            name: sseCalls[i].functionName,
            arguments: sseCalls[i].argumentsText
          }
        });
      }

      return {
        ok: true,
        aborted: false,
        content: acc.getContent(),
        reasoningContent: acc.getReasoningContent(),
        toolCalls: mappedCalls,
        errorMessage: ''
      };
    } catch (err) {
      const remainingText: string = decoder.flush();
      if (remainingText !== '') {
        acc.pushChunk(remainingText);
      }
      acc.finish();
      if (abortController !== undefined && abortController.isAborted()) {
        return {
          ok: true,
          aborted: true,
          content: acc.getContent(),
          reasoningContent: acc.getReasoningContent(),
          toolCalls: [],
          errorMessage: ''
        };
      }
      return {
        ok: false,
        aborted: false,
        content: '',
        reasoningContent: '',
        toolCalls: [],
        errorMessage: `流式请求失败: ${formatErrorMessage(err, '网络中断或超时')}`
      };
    } finally {
      safeDestroy();
    }
  }

  static async askAgent(
    prompt: string,
    contextLog: string = '',
    history: ChatMessageItem[] = [],
    hooks?: AgentStreamHooks,
    abortController?: AgentAbortController
  ): Promise<AgentReply> {
    const prefs: PrefsHelper = PrefsHelper.getInstance();
    const simError: boolean = await prefs.getSimulateLoadError();
    if (simError) {
      await delayMs(300);
      return {
        ok: false,
        content: '',
        reasoningContent: '',
        suggestedCommand: '',
        toolCalls: [],
        errorMessage: '模拟异常已开启：请求 Agent 服务超时，请前往「我的 -> 关于 -> 开发者选项」关闭或点击重试。'
      };
    }

    const aiLive: boolean = await prefs.getAiLiveMode();
    const model: ModelProfileItem | null = await prefs.getActiveModel();
    const hasAuth: boolean = model !== null && (model.apiKey.trim() !== '' || isLocalApiEndpoint(model.baseUrl));
    if (!aiLive || model === null || model.baseUrl.trim() === '' || !hasAuth) {
      return await AgentService.runOfflineAgent(prompt, contextLog, history, hooks);
    }
    if (model.modelName.trim() === '') {
      return {
        ok: false,
        content: '',
        reasoningContent: '',
        suggestedCommand: '',
        toolCalls: [],
        errorMessage: '已开启云端大模型模式，但尚未选择模型。请前往「模型配置」点击「获取模型」选择具体模型。'
      };
    }

    try {
      const sysPrompt: string =
        '你是 OpsPocket 鸿蒙移动端运维 AI Agent。请使用清晰简洁的中文（支持 Markdown 标题/列表/加粗/代码块）进行排错分析。' +
        '你可以调用端侧工具：list_hosts（查主机）、search_commands（查指令库）、list_open_bugs（查未解决故障）、save_bug_log（归档故障）、' +
        'probe_tcp_port（单端口连通与 Banner 探测）、dns_lookup（DNS 解析）、scan_ports（并发端口扫描）、inspect_tls_cert（TLS 证书检查）、' +
        '以及 ssh_exec（经用户弹窗授权后在真实 SSH 主机执行非交互诊断命令，禁止执行持续阻塞的 top/tail -f）。若建议用户手动执行命令，请在回复中给出单条可执行的 bash 代码块。';
      const maxCtxChars: number = 8000;
      const trimmedLog: string = contextLog.trim();
      const safeLog: string = trimmedLog.length > maxCtxChars
        ? `[上下文过长，已自动截取末尾 ${maxCtxChars} 字符]\n${trimmedLog.slice(-maxCtxChars)}`
        : trimmedLog;
      const userContent: string = safeLog !== ''
        ? `${prompt}\n\n[附带终端/日志上下文]\n${safeLog}`
        : prompt;

      const messages: ChatCompletionMessage[] = [
        { role: 'system', content: sysPrompt }
      ];
      const recentHistory: ChatMessageItem[] = history.length > 10 ? history.slice(history.length - 10) : history;
      for (let i = 0; i < recentHistory.length; i++) {
        const h: ChatMessageItem = recentHistory[i];
        if (h.role === 'user' || h.role === 'assistant') {
          messages.push({ role: h.role, content: h.content });
        }
      }
      messages.push({ role: 'user', content: userContent });
      const tools: OpenAiToolDef[] = AgentService.buildToolsSchema();
      const toolRecords: ToolCallRecord[] = [];
      let finalContent: string = '';
      let combinedReasoning: string = '';
      let wasAborted: boolean = false;

      // Multi-step ReAct loop (up to 3 tool-calling rounds + 1 final synthesis round)
      for (let step = 0; step < 4; step++) {
        if (abortController !== undefined && abortController.isAborted()) {
          wasAborted = true;
          break;
        }
        const useTools: OpenAiToolDef[] | null = step < 3 ? tools : null;
        const stepRes: StreamStepResult = await AgentService.callOpenAiStreamApi(
          model,
          messages,
          useTools,
          combinedReasoning,
          hooks,
          abortController
        );

        if (stepRes.reasoningContent.trim() !== '') {
          combinedReasoning = combinedReasoning !== ''
            ? `${combinedReasoning}\n\n${stepRes.reasoningContent.trim()}`
            : stepRes.reasoningContent.trim();
        }

        if (stepRes.aborted) {
          wasAborted = true;
          if (stepRes.content.trim() !== '') {
            finalContent = stepRes.content;
          }
          break;
        }

        if (!stepRes.ok) {
          return {
            ok: false,
            content: '',
            reasoningContent: combinedReasoning,
            suggestedCommand: '',
            toolCalls: toolRecords,
            errorMessage: `模型接口返回错误: ${stepRes.errorMessage}`
          };
        }

        if (stepRes.toolCalls.length > 0 && step < 3) {
          messages.push({
            role: 'assistant',
            content: stepRes.content,
            tool_calls: stepRes.toolCalls
          });
          for (let i = 0; i < stepRes.toolCalls.length; i++) {
            if (abortController !== undefined && abortController.isAborted()) {
              wasAborted = true;
              break;
            }
            const tc: OpenAiToolCall = stepRes.toolCalls[i];
            const argsPreview: string = AgentService.summarizeToolArgs(tc.function.name, tc.function.arguments);
            hooks?.onToolStart?.(tc.function.name, argsPreview);
            const rec: ToolCallRecord = await AgentService.executeLocalTool(
              tc.function.name,
              tc.function.arguments,
              hooks
            );
            toolRecords.push(rec);
            hooks?.onToolDone?.(rec);
            messages.push({
              role: 'tool',
              tool_call_id: tc.id,
              content: rec.resultSummary
            });
          }
          if (wasAborted) {
            break;
          }
        } else {
          finalContent = stepRes.content;
          break;
        }
      }

      if (wasAborted) {
        const partialContent: string = finalContent.trim() !== ''
          ? `${finalContent.trim()}\n\n> [已手动停止生成]`
          : '已手动停止本次生成。';
        return {
          ok: true,
          content: partialContent,
          reasoningContent: combinedReasoning,
          suggestedCommand: AgentService.extractShellCommand(finalContent),
          toolCalls: toolRecords,
          errorMessage: '',
          aborted: true
        };
      }

      if (finalContent.trim() === '' && toolRecords.length > 0) {
        const summaries: string[] = [];
        for (let i = 0; i < toolRecords.length; i++) {
          summaries.push(`- **${toolRecords[i].toolName}**: ${toolRecords[i].resultSummary}`);
        }
        finalContent = `已完成端侧工具调用，结果如下：\n\n${summaries.join('\n')}`;
      }

      return {
        ok: true,
        content: finalContent,
        reasoningContent: combinedReasoning,
        suggestedCommand: AgentService.extractShellCommand(finalContent),
        toolCalls: toolRecords,
        errorMessage: ''
      };
    } catch (err) {
      return {
        ok: false,
        content: '',
        reasoningContent: '',
        suggestedCommand: '',
        toolCalls: [],
        errorMessage: `网络请求失败: ${formatErrorMessage(err, '未知网络异常')}`
      };
    }
  }

  static async testModelConnectivity(profile: ModelProfileItem): Promise<string> {
    if (profile.baseUrl.trim() === '') {
      return '请先填写 Base URL';
    }
    if (profile.apiKey.trim() === '' && !isLocalApiEndpoint(profile.baseUrl)) {
      return '未填写 API Key（若需连接远程服务请先填写 Key）';
    }
    if (profile.modelName.trim() === '') {
      return '未选择模型：请先点击「获取模型」从接口拉取并选择模型';
    }
    try {
      const resp: OpenAiResponse = await AgentService.callOpenAiApi(
        profile,
        [{ role: 'user', content: 'Reply OK in one word.' }],
        null
      );
      if (resp.error !== undefined && resp.error.message !== undefined) {
        return `失败: ${resp.error.message}`;
      }
      if (resp.choices !== undefined && resp.choices.length > 0) {
        return `连接成功 (${profile.modelName})`;
      }
      return '连接失败：响应结构异常';
    } catch (err) {
      const e: BusinessError = err as BusinessError;
      return `连接异常: ${e.message}`;
    }
  }
}
