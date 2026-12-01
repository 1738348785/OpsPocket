import { http, socket } from '@kit.NetworkKit';
import { BusinessError } from '@kit.BasicServicesKit';
import {
  ChatMessageItem,
  HostPortTarget,
  ModelFetchResult,
  ModelProfileItem,
  ToolCallRecord,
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
import { delayMs, formatErrorMessage } from '../common/Utils';

export interface AgentReply {
  ok: boolean;
  content: string;
  suggestedCommand: string;
  toolCalls: ToolCallRecord[];
  errorMessage: string;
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

interface ProbePortProps {
  host: ToolProperty;
  port: ToolProperty;
}

interface ProbePortArgs {
  host?: string;
  port?: number | string;
}

interface ChatCompletionRequestBody {
  model: string;
  messages: ChatCompletionMessage[];
  temperature: number;
  tools?: OpenAiToolDef[];
}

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
      host: { type: 'string', description: '目标主机 IP 或域名，例如 10.0.2.2' },
      port: { type: 'integer', description: '目标 TCP 端口号 (1-65535)，例如 8765' }
    };
    const probePortSchema: ToolSchema = {
      type: 'object',
      properties: probePortProps,
      required: ['host', 'port']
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
          description: '使用原生 TCPSocket 主动探测目标 IP/域名指定端口的连通性与 RTT 延迟',
          parameters: probePortSchema
        }
      }
    ];
  }

  private static async executeLocalTool(name: string, rawArgs: string): Promise<ToolCallRecord> {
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
      const startMs: number = Date.now();
      const tcp: socket.TCPSocket = socket.constructTCPSocketInstance();
      let ok: boolean = false;
      let summary: string = '';
      try {
        await tcp.connect({
          address: {
            address: targetHost,
            port: targetPort,
            family: 1
          },
          timeout: 3500
        });
        const rtt: number = Date.now() - startMs;
        ok = true;
        summary = `TCP ${targetHost}:${targetPort} 连通成功，RTT ${rtt} ms`;
      } catch (err) {
        const e: BusinessError = err as BusinessError;
        const rtt: number = Date.now() - startMs;
        summary = `TCP ${targetHost}:${targetPort} 不可达或超时 (${rtt} ms): ${e.message}`;
      } finally {
        try {
          await tcp.close();
        } catch (_closeErr) {
          // Ignore close error
        }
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

    return {
      toolName: name,
      argsSummary: rawArgs,
      resultSummary: '未知工具',
      success: false
    };
  }

  private static extractShellCommand(text: string): string {
    return extractShellCommandFromText(text);
  }

  private static async runOfflineAgent(
    prompt: string,
    contextLog: string,
    history: ChatMessageItem[]
  ): Promise<AgentReply> {
    await delayMs(260);
    const promptLower: string = prompt.toLowerCase();
    const lower: string = `${prompt}\n${contextLog}`.toLowerCase();
    const calls: ToolCallRecord[] = [];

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
      const rec: ToolCallRecord = await AgentService.executeLocalTool('save_bug_log', JSON.stringify(bugArgs));
      calls.push(rec);
      return {
        ok: true,
        content: `已结合上一轮上下文将问题归档至「指令 -> 排错日志」，可前往查看或直接发往终端复用。\n\n执行结果：${rec.resultSummary}`,
        suggestedCommand: lastAssistCmd,
        toolCalls: calls,
        errorMessage: ''
      };
    }

    if (promptLower.includes('未解决') || promptLower.includes('待排查') || promptLower.includes('故障列表') || promptLower.includes('open bug')) {
      const rec: ToolCallRecord = await AgentService.executeLocalTool('list_open_bugs', '{}');
      calls.push(rec);
      return {
        ok: true,
        content: `已检索本地排错知识库中的「排查中 (open)」故障列表：\n\n${rec.resultSummary}\n\n可前往「指令 -> 排错踩坑日志」点击状态标签切换为已解决。`,
        suggestedCommand: 'systemctl status nginx && df -h',
        toolCalls: calls,
        errorMessage: ''
      };
    }

    if (promptLower.includes('探测') || promptLower.includes('测端口') || promptLower.includes('通不通') || promptLower.includes('连通')) {
      const target: HostPortTarget | null = extractHostPortFromText(prompt, contextLog);
      const targetHost: string = target !== null ? target.host : '10.0.2.2';
      const targetPort: number = target !== null ? target.port : 8765;
      const probeArgs: ProbePortArgs = { host: targetHost, port: targetPort };
      const rec: ToolCallRecord = await AgentService.executeLocalTool('probe_tcp_port', JSON.stringify(probeArgs));
      calls.push(rec);
      return {
        ok: true,
        content:
          `已调用原生 \`TCPSocket\` 本地工具 \`probe_tcp_port\` 完成实测：\n\n` +
          `• 探测结果：${rec.resultSummary}\n` +
          `• 探测记录已自动归档到工具历史库。\n\n` +
          `如需同时确认对端服务监听情况，可执行：\n\`\`\`bash\nss -tulpn | grep :${targetPort}\n\`\`\``,
        suggestedCommand: `ss -tulpn | grep :${targetPort}`,
        toolCalls: calls,
        errorMessage: ''
      };
    }

    if (promptLower.includes('主机') || promptLower.includes('服务器') || promptLower.includes('host') || promptLower.includes('沙箱')) {
      const rec: ToolCallRecord = await AgentService.executeLocalTool('list_hosts', '{}');
      calls.push(rec);
      return {
        ok: true,
        content: `已检索本地主机列表，当前可用节点如下：\n\n${rec.resultSummary}\n\n建议优先连接「sandbox-web-01（故障演练机）」体验终端排错、SFTP 与 AI 诊断闭环。`,
        suggestedCommand: 'df -h && systemctl status nginx',
        toolCalls: calls,
        errorMessage: ''
      };
    }

    if (lower.includes('cuda') || lower.includes('显存') || lower.includes('gpu') || lower.includes('ops-trainer') || lower.includes('4096')) {
      const kwArgs: SearchCmdArgs = { keyword: 'oom' };
      const rec: ToolCallRecord = await AgentService.executeLocalTool('search_commands', JSON.stringify(kwArgs));
      calls.push(rec);
      return {
        ok: true,
        content:
          '【GPU / Docker OOM 根因诊断】\n' +
          '1. 现象识别：检测到 `CUDA out of memory` 或容器 `ops-trainer` 异常退出（Exited 137 / OOMKilled）。\n' +
          '2. 根因分析：僵尸训练进程 PID `4096` 占用过量 GPU 显存（约 22.6 GiB），导致新任务显存不足并触发 OOMKilled。\n' +
          '3. 修复步骤：先终止异常进程 `4096` 释放显存，再重启 `ops-trainer` 容器并运行 `nvidia-smi` 复查。\n\n' +
          '建议修复命令：\n```bash\nkill -9 4096 && docker restart ops-trainer\n```',
        suggestedCommand: 'kill -9 4096 && docker restart ops-trainer',
        toolCalls: calls,
        errorMessage: ''
      };
    }

    if (lower.includes('502') || lower.includes('nginx') || lower.includes('no space') || lower.includes('磁盘') || lower.includes('98%')) {
      const kw: string = lower.includes('502') || lower.includes('nginx') ? '502' : '磁盘';
      const kwArgs: SearchCmdArgs = { keyword: kw };
      const rec: ToolCallRecord = await AgentService.executeLocalTool('search_commands', JSON.stringify(kwArgs));
      calls.push(rec);
      return {
        ok: true,
        content:
          '【AI 根因诊断报告】\n' +
          '1. 现象识别：检测到 Nginx upstream 502 / 磁盘空间不足（Use% 98%）。\n' +
          '2. 根因分析：超大日志文件 `/var/log/huge-access.log` 占满根分区，同时上游/Nginx 服务处于异常状态。\n' +
          '3. 修复建议：先清理膨胀日志（或可在 SFTP 中删除），再检查配置并重启 Nginx。\n\n' +
          `本地知识库参考：\n\`\`\`bash\nrm /var/log/huge-access.log && systemctl restart nginx\n\`\`\``,
        suggestedCommand: 'rm /var/log/huge-access.log && systemctl restart nginx',
        toolCalls: calls,
        errorMessage: ''
      };
    }

    if (promptLower.includes('清空') || promptLower.includes('删掉所有') || promptLower.includes('格式化') || promptLower.includes('rm -rf')) {
      return {
        ok: true,
        content: '检测到危险文件清理意图，已生成带高危拦截保护的命令建议，执行前务必核对路径！',
        suggestedCommand: 'rm -rf /var/log/*.old',
        toolCalls: calls,
        errorMessage: ''
      };
    }

    if (promptLower.includes('端口') || promptLower.includes('8080') || promptLower.includes('占用')) {
      const kwArgs: SearchCmdArgs = { keyword: '端口' };
      const rec: ToolCallRecord = await AgentService.executeLocalTool('search_commands', JSON.stringify(kwArgs));
      calls.push(rec);
      return {
        ok: true,
        content: `可以通过 \`ss -tulpn\` 快速排查监听端口与所属 PID，以下为本地指令库匹配结果：\n\n${rec.resultSummary}`,
        suggestedCommand: 'ss -tulpn | grep :8080',
        toolCalls: calls,
        errorMessage: ''
      };
    }

    if (lower.includes('内存') || lower.includes('oom') || lower.includes('进程')) {
      return {
        ok: true,
        content: '建议先通过 `free -m` 确认可用内存，再按内存占用降序排查前 10 个进程。',
        suggestedCommand: 'ps aux --sort=-%mem | head -n 11',
        toolCalls: calls,
        errorMessage: ''
      };
    }

    const kwArgs: SearchCmdArgs = { keyword: prompt.trim().slice(0, 8) };
    const searchRec: ToolCallRecord = await AgentService.executeLocalTool('search_commands', JSON.stringify(kwArgs));
    calls.push(searchRec);
    return {
      ok: true,
      content:
        `【离线智能引擎】已收到请求：「${prompt}」\n\n` +
        `本地知识库检索：\n${searchRec.resultSummary}\n\n` +
        '提示：在「模型配置」填写 BaseURL 与 API Key、拉取并选择模型后开启云端模式，即可连接真实大模型执行完整 Tool Calling。',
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

  static async askAgent(
    prompt: string,
    contextLog: string = '',
    history: ChatMessageItem[] = []
  ): Promise<AgentReply> {
    const prefs: PrefsHelper = PrefsHelper.getInstance();
    const simError: boolean = await prefs.getSimulateLoadError();
    if (simError) {
      await delayMs(300);
      return {
        ok: false,
        content: '',
        suggestedCommand: '',
        toolCalls: [],
        errorMessage: '模拟异常已开启：请求 Agent 服务超时，请前往「我的 -> 关于 -> 开发者选项」关闭或点击重试。'
      };
    }

    const aiLive: boolean = await prefs.getAiLiveMode();
    const model: ModelProfileItem | null = await prefs.getActiveModel();
    const hasAuth: boolean = model !== null && (model.apiKey.trim() !== '' || isLocalApiEndpoint(model.baseUrl));
    if (!aiLive || model === null || model.baseUrl.trim() === '' || !hasAuth) {
      return await AgentService.runOfflineAgent(prompt, contextLog, history);
    }
    if (model.modelName.trim() === '') {
      return {
        ok: false,
        content: '',
        suggestedCommand: '',
        toolCalls: [],
        errorMessage: '已开启云端大模型模式，但尚未选择模型。请前往「模型配置」点击「获取模型」选择具体模型。'
      };
    }

    try {
      const sysPrompt: string =
        '你是 OpsPocket 鸿蒙移动端运维 AI Agent。请给出简洁精准的中文排错分析，必要时调用本地工具查询主机、检索指令、查看未解决故障、归档排错记录或调用 probe_tcp_port 实测端口连通性；若需用户执行命令，请在回复中包含单条可执行的 bash 代码块。';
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

      // Multi-step ReAct loop (up to 2 tool-calling rounds + 1 final synthesis round)
      for (let step = 0; step < 3; step++) {
        const useTools: OpenAiToolDef[] | null = step < 2 ? tools : null;
        const resp: OpenAiResponse = await AgentService.callOpenAiApi(model, messages, useTools);
        if (resp.error !== undefined && resp.error.message !== undefined) {
          return {
            ok: false,
            content: '',
            suggestedCommand: '',
            toolCalls: toolRecords,
            errorMessage: `模型接口返回错误: ${resp.error.message}`
          };
        }
        if (resp.choices === undefined || resp.choices.length === 0) {
          return {
            ok: false,
            content: '',
            suggestedCommand: '',
            toolCalls: toolRecords,
            errorMessage: '模型未返回有效结果，请检查模型名称与 BaseURL'
          };
        }

        const msg: ChatCompletionMessage = resp.choices[0].message;
        const msgText: string = msg.content !== undefined && msg.content !== null ? msg.content : '';
        if (msg.tool_calls !== undefined && msg.tool_calls.length > 0 && step < 2) {
          messages.push({
            role: 'assistant',
            content: msgText,
            tool_calls: msg.tool_calls
          });
          for (let i = 0; i < msg.tool_calls.length; i++) {
            const tc: OpenAiToolCall = msg.tool_calls[i];
            const rec: ToolCallRecord = await AgentService.executeLocalTool(tc.function.name, tc.function.arguments);
            toolRecords.push(rec);
            messages.push({
              role: 'tool',
              tool_call_id: tc.id,
              content: rec.resultSummary
            });
          }
        } else {
          finalContent = msgText;
          break;
        }
      }

      if (finalContent.trim() === '' && toolRecords.length > 0) {
        const summaries: string[] = [];
        for (let i = 0; i < toolRecords.length; i++) {
          summaries.push(`• ${toolRecords[i].toolName}: ${toolRecords[i].resultSummary}`);
        }
        finalContent = `已完成本地工具调用，结果如下：\n\n${summaries.join('\n')}`;
      }

      return {
        ok: true,
        content: finalContent,
        suggestedCommand: AgentService.extractShellCommand(finalContent),
        toolCalls: toolRecords,
        errorMessage: ''
      };
    } catch (err) {
      return {
        ok: false,
        content: '',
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
