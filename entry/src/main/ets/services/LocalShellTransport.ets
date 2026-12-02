import sshNative, {
  LocalCertInfo,
  LocalDnsResult,
  LocalNetInterface,
  LocalPingResult,
  LocalPortScanEntry,
  LocalPortScanResult,
  LocalSysInfoResult,
  NativeProbeResult
} from 'libopspocket_ssh.so';
import { BusinessError, deviceInfo } from '@kit.BasicServicesKit';
import { fileIo } from '@kit.CoreFileKit';
import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { connection, http, socket } from '@kit.NetworkKit';
import {
  computeCidrSummaryText,
  fromBase64,
  parseLocalDateTimeMs,
  stringToUtf8Bytes,
  toBase64
} from '../common/CalcUtils';
import {
  applyTextPipelineStage,
  formatLatencyMs,
  getPortServiceLabel,
  isValidIpAddress,
  matchLocalAutocomplete,
  netmaskToPrefix,
  normalizeSandboxPath,
  ParsedCommandChainItem,
  ParsedCommandList,
  ParsedCommandStage,
  ParsedPipeline,
  parsePortSpec,
  parseShellCommandList
} from '../common/LocalShellParser';
import { delayMs, formatBytes, formatErrorMessage, formatTimestamp } from '../common/Utils';
import { HostDao } from '../database/HostDao';
import { PrefsHelper } from '../database/PrefsHelper';
import { HostItem } from '../model/HostModel';
import { RemoteFileItem, SftpActionResult, SftpReadResult } from '../model/SftpModel';
import { ITerminalTransport, TransportCallbacks } from './ITerminalTransport';
import { NativeSshTransport } from './NativeSshTransport';

const MAX_LOCAL_TEXT_BYTES: number = 512 * 1024;
const ANSI_CYAN: string = '\x1b[36m';
const ANSI_GREEN: string = '\x1b[32m';
const ANSI_YELLOW: string = '\x1b[33m';
const ANSI_RED: string = '\x1b[31m';
const ANSI_GRAY: string = '\x1b[90m';
const ANSI_RESET: string = '\x1b[0m';

interface HttpCurlCapture {
  text: string;
  bodyText: string;
  saveTarget: string;
}

export class LocalShellTransport implements ITerminalTransport {
  private callbacks: TransportCallbacks | null = null;
  private connected: boolean = false;
  private cwd: string = '/';
  private host: HostItem | null = null;
  private envVars: Map<string, string> = new Map<string, string>();
  private historyList: string[] = [];
  private activeTaskToken: number = 0;
  private runningTask: boolean = false;

  private getFilesRootDir(): string {
    return PrefsHelper.getInstance().getFilesDir();
  }

  private getSandboxRootDir(): string {
    const base: string = this.getFilesRootDir();
    if (base === '') {
      return '';
    }
    return `${base}/local_home`;
  }

  private ensureSandboxHome(): string {
    const root: string = this.getSandboxRootDir();
    if (root === '') {
      return '';
    }
    try {
      if (!fileIo.accessSync(root)) {
        fileIo.mkdirSync(root, true);
      }
      const readmePath: string = `${root}/README.txt`;
      const existing: string[] = fileIo.listFileSync(root);
      if (existing.length === 0 && !fileIo.accessSync(readmePath)) {
        const welcomeText: string =
          'OpsPocket Local Sandbox Home\n' +
          '============================\n' +
          'Try network & ops commands:\n' +
          '  ping -c 4 223.5.5.5\n' +
          '  tcping github.com 443\n' +
          '  dns baidu.com\n' +
          '  tls github.com\n' +
          '  scan 127.0.0.1 22,80,443,8080\n' +
          '  curl -I https://www.baidu.com\n' +
          '  ifconfig\n' +
          '  sysinfo\n';
        const f: fileIo.File = fileIo.openSync(readmePath, fileIo.OpenMode.CREATE | fileIo.OpenMode.WRITE_ONLY | fileIo.OpenMode.TRUNC);
        try {
          fileIo.writeSync(f.fd, welcomeText);
        } finally {
          fileIo.closeSync(f);
        }
      }
    } catch (_err) {
      // Ignore seed error if storage isn't ready
    }
    return root;
  }

  private toDiskPath(sandboxPath: string): string {
    const root: string = this.ensureSandboxHome();
    if (root === '') {
      return '';
    }
    const clean: string = normalizeSandboxPath(this.cwd, sandboxPath);
    return clean === '/' ? root : `${root}${clean}`;
  }

  private formatModePerms(mode: number, isDir: boolean): string {
    const prefix: string = isDir ? 'd' : '-';
    const chars: string[] = ['r', 'w', 'x', 'r', 'w', 'x', 'r', 'w', 'x'];
    const masks: number[] = [0o400, 0o200, 0o100, 0o040, 0o020, 0o010, 0o004, 0o002, 0o001];
    let res: string = prefix;
    for (let i = 0; i < 9; i++) {
      res += (mode & masks[i]) !== 0 ? chars[i] : '-';
    }
    return res;
  }

  async connect(host: HostItem, callbacks: TransportCallbacks): Promise<void> {
    this.host = host;
    this.callbacks = callbacks;
    this.cwd = '/';
    this.activeTaskToken += 1;
    this.runningTask = false;
    this.envVars.set('HOME', '/');
    this.envVars.set('SHELL', 'opspocket-local');
    this.envVars.set('TERM', 'xterm-256color');
    this.envVars.set('USER', 'local');
    this.ensureSandboxHome();
    this.connected = true;
    callbacks.onStatusChange(true, '本机网络终端已就绪');

    const sys: LocalSysInfoResult = sshNative.localSysInfo(this.getFilesRootDir());
    const osBanner: string = deviceInfo.osFullName !== '' ? deviceInfo.osFullName : `${sys.sysname} ${sys.release}`;
    callbacks.onOutput(
      `${ANSI_CYAN}[OpsPocket Local Terminal]${ANSI_RESET} ${osBanner} (${deviceInfo.marketName} · ${sys.machine})\n` +
      `${ANSI_GRAY}Sandbox Home: ${this.getSandboxRootDir() || '(in-memory)'}${ANSI_RESET}\n` +
      `常用实测命令: ${ANSI_GREEN}ping${ANSI_RESET}, ${ANSI_GREEN}tcping${ANSI_RESET}, ${ANSI_GREEN}dns${ANSI_RESET}, ${ANSI_GREEN}scan${ANSI_RESET}, ${ANSI_GREEN}curl${ANSI_RESET}, ${ANSI_GREEN}tls${ANSI_RESET}, ${ANSI_GREEN}ifconfig${ANSI_RESET}, ${ANSI_GREEN}netcheck${ANSI_RESET}, ${ANSI_GREEN}sysinfo${ANSI_RESET}, ${ANSI_GREEN}help${ANSI_RESET}\n`
    );
  }

  async disconnect(): Promise<void> {
    this.activeTaskToken += 1;
    this.runningTask = false;
    this.connected = false;
    this.callbacks?.onStatusChange(false, '已断开');
  }

  async resize(_cols: number, _rows: number): Promise<void> {
    // Local shell formats output responsively inside xterm
  }

  isConnected(): boolean {
    return this.connected;
  }

  shouldEchoCommand(): boolean {
    return true;
  }

  getCwd(): string {
    return this.cwd === '/' ? '~' : `~${this.cwd}`;
  }

  async sendRaw(data: string): Promise<void> {
    if (data === '\x03') {
      if (this.runningTask) {
        this.activeTaskToken += 1;
        this.runningTask = false;
        this.callbacks?.onOutput('^C\n');
      } else {
        this.callbacks?.onOutput('^C\n');
      }
    }
  }

  async autocomplete(prefix: string): Promise<string> {
    const entries: string[] = [];
    try {
      const diskDir: string = this.toDiskPath('.');
      if (diskDir !== '' && fileIo.accessSync(diskDir)) {
        const names: string[] = fileIo.listFileSync(diskDir);
        for (let i = 0; i < names.length; i++) {
          const itemPath: string = `${diskDir}/${names[i]}`;
          let suffix: string = '';
          try {
            if (fileIo.statSync(itemPath).isDirectory()) {
              suffix = '/';
            }
          } catch (_statErr) {
            // Ignore stat failure
          }
          entries.push(`${names[i]}${suffix}`);
        }
      }
    } catch (_err) {
      // Ignore directory read failures
    }
    return matchLocalAutocomplete(prefix, entries);
  }

  async sendCommand(rawCmd: string): Promise<void> {
    if (!this.connected || this.callbacks === null) {
      return;
    }
    const trimmed: string = rawCmd.trim();
    if (trimmed === '') {
      return;
    }
    this.historyList.push(trimmed);
    if (this.historyList.length > 60) {
      this.historyList = this.historyList.slice(-60);
    }

    const cmdList: ParsedCommandList = parseShellCommandList(trimmed);
    if (cmdList.error !== '') {
      this.callbacks.onOutput(`${ANSI_RED}${cmdList.error}${ANSI_RESET}\n`);
      return;
    }
    if (cmdList.items.length === 0) {
      return;
    }

    for (let idx = 0; idx < cmdList.items.length; idx++) {
      if (!this.connected || this.callbacks === null) {
        break;
      }
      const item: ParsedCommandChainItem = cmdList.items[idx];
      const ok: boolean = await this.executeParsedPipeline(item.pipeline);
      if (item.nextOp === 'and' && !ok) {
        break;
      }
    }
  }

  private didStageFail(cmd: string, output: string): boolean {
    if (output.startsWith(ANSI_RED)) {
      return true;
    }
    if (output.startsWith(`${cmd}: `) || output.startsWith('用法: ')) {
      return true;
    }
    return false;
  }

  private async executeParsedPipeline(pipeline: ParsedPipeline): Promise<boolean> {
    if (this.callbacks === null || !this.connected || pipeline.stages.length === 0) {
      return false;
    }
    const first: ParsedCommandStage = pipeline.stages[0];
    const hasPipelineOrRedirect: boolean = pipeline.stages.length > 1 || pipeline.redirectMode !== 'none';

    if (!hasPipelineOrRedirect && first.cmd === 'clear') {
      this.callbacks.onOutput('\x1b[2J\x1b[H');
      return true;
    }

    // Streaming interactive commands (run asynchronously and abort on Ctrl+C)
    if (!hasPipelineOrRedirect && (first.cmd === 'ping' || first.cmd === 'tcping')) {
      this.callbacks.onStatusChange(true, `正在执行 ${first.cmd} (^C 可中断)...`);
      try {
        return await this.runStreamingPing(first.cmd, first.args);
      } finally {
        if (this.connected) {
          this.callbacks?.onStatusChange(true, '本机网络终端已就绪');
        }
      }
    }
    if (!hasPipelineOrRedirect && first.cmd === 'netcheck') {
      this.callbacks.onStatusChange(true, '正在执行网络体检 (^C 可中断)...');
      try {
        return await this.runStreamingNetCheck();
      } finally {
        if (this.connected) {
          this.callbacks?.onStatusChange(true, '本机网络终端已就绪');
        }
      }
    }

    const isSlowNetCmd: boolean = first.cmd === 'scan' || first.cmd === 'nc' || first.cmd === 'curl' ||
      first.cmd === 'http' || first.cmd === 'tls' || first.cmd === 'ssl' ||
      first.cmd === 'dns' || first.cmd === 'dig' || first.cmd === 'nslookup' || first.cmd === 'probe';
    if (isSlowNetCmd) {
      this.callbacks.onStatusChange(true, `正在执行 ${first.cmd}...`);
    }

    let output: string = '';
    try {
      output = await this.executeSingleStage(first, '');
      for (let i = 1; i < pipeline.stages.length; i++) {
        const stage: ParsedCommandStage = pipeline.stages[i];
        const filtered: string | null = applyTextPipelineStage(output, stage.cmd, stage.args);
        if (filtered !== null) {
          output = filtered;
        } else {
          output = await this.executeSingleStage(stage, output);
        }
      }
    } finally {
      if (isSlowNetCmd && this.connected) {
        this.callbacks?.onStatusChange(true, '本机网络终端已就绪');
      }
    }

    if (pipeline.redirectMode !== 'none' && pipeline.redirectTarget !== '') {
      const writeErr: string = this.writeSandboxText(
        pipeline.redirectTarget,
        output.endsWith('\n') ? output : `${output}\n`,
        pipeline.redirectMode === 'append'
      );
      if (writeErr !== '') {
        this.callbacks.onOutput(`${ANSI_RED}${writeErr}${ANSI_RESET}\n`);
        return false;
      }
      return true;
    }

    if (output !== '') {
      this.callbacks.onOutput(output.endsWith('\n') ? output : `${output}\n`);
    }
    return !this.didStageFail(first.cmd, output);
  }

  private async runStreamingPing(cmdName: string, args: string[]): Promise<boolean> {
    if (this.callbacks === null) {
      return false;
    }
    let hostArg: string = '';
    let port: number = cmdName === 'tcping' ? 443 : 0;
    let count: number = 4;
    let timeoutMs: number = 2000;
    let intervalMs: number = 700;

    for (let i = 0; i < args.length; i++) {
      const a: string = args[i];
      if ((a === '-c' || a === '-n') && i + 1 < args.length) {
        const parsed: number = parseInt(args[i + 1], 10);
        if (!isNaN(parsed) && parsed >= 0) {
          count = Math.min(parsed, 100);
        }
        i += 1;
      } else if (a === '-p' && i + 1 < args.length) {
        const parsed: number = parseInt(args[i + 1], 10);
        if (!isNaN(parsed) && parsed >= 1 && parsed <= 65535) {
          port = parsed;
        }
        i += 1;
      } else if (a === '-W' && i + 1 < args.length) {
        const parsed: number = parseInt(args[i + 1], 10);
        if (!isNaN(parsed) && parsed >= 200) {
          timeoutMs = Math.min(parsed, 10000);
        }
        i += 1;
      } else if (a === '-i' && i + 1 < args.length) {
        const parsed: number = parseInt(args[i + 1], 10);
        if (!isNaN(parsed) && parsed >= 100) {
          intervalMs = Math.min(parsed, 5000);
        }
        i += 1;
      } else if (a === '-t') {
        count = 0;
      } else if (!a.startsWith('-')) {
        if (hostArg === '') {
          const colonIdx: number = a.lastIndexOf(':');
          if (colonIdx > 0 && /^\d+$/.test(a.substring(colonIdx + 1))) {
            hostArg = a.substring(0, colonIdx);
            const inlinePort: number = parseInt(a.substring(colonIdx + 1), 10);
            if (inlinePort >= 1 && inlinePort <= 65535) {
              port = inlinePort;
            }
          } else {
            hostArg = a;
          }
        } else if (cmdName === 'tcping' && /^\d+$/.test(a)) {
          const posPort: number = parseInt(a, 10);
          if (posPort >= 1 && posPort <= 65535) {
            port = posPort;
          }
        }
      }
    }

    if (hostArg === '') {
      const usage: string = cmdName === 'tcping'
        ? '用法: tcping <host> [port] [-c count] [-W timeoutMs]'
        : '用法: ping <host> [-c count] [-p port] [-t 持续至^C]';
      this.callbacks.onOutput(`${usage}\n`);
      return false;
    }

    const token: number = ++this.activeTaskToken;
    this.runningTask = true;
    const totalGoal: number = count === 0 ? 50 : count;
    let transmitted: number = 0;
    let received: number = 0;
    let minMs: number = Number.MAX_SAFE_INTEGER;
    let maxMs: number = 0;
    let sumMs: number = 0;
    let headerPrinted: boolean = false;

    try {
      for (let seq = 1; seq <= totalGoal; seq++) {
        if (this.activeTaskToken !== token || !this.connected) {
          break;
        }
        transmitted += 1;
        const res: LocalPingResult = await sshNative.localPingOnce(hostArg, port, timeoutMs, seq);
        if (this.activeTaskToken !== token || !this.connected) {
          break;
        }
        if (!headerPrinted) {
          headerPrinted = true;
          const ipDesc: string = res.resolvedIp !== '' ? res.resolvedIp : hostArg;
          this.callbacks.onOutput(
            `${ANSI_CYAN}PING ${hostArg} (${ipDesc})${ANSI_RESET} [${res.usedProtocol || (port > 0 ? `TCP:${port}` : 'AUTO')}]\n`
          );
          if (res.usedProtocol.includes('ICMP受限回退')) {
            this.callbacks.onOutput(
              `${ANSI_GRAY}(系统禁用无特权 ICMP，已自动采用 TCP 握手 RTT 探活)${ANSI_RESET}\n`
            );
          }
        }
        const latStr: string = formatLatencyMs(res.latencyMs);
        if (res.ok) {
          received += 1;
          minMs = Math.min(minMs, res.latencyMs);
          maxMs = Math.max(maxMs, res.latencyMs);
          sumMs += res.latencyMs;
          const ttlPart: string = res.ttl > 0 ? ` ttl=${res.ttl}` : '';
          const portPart: string = res.port > 0 ? `:${res.port}` : '';
          this.callbacks.onOutput(
            `Reply ${res.resolvedIp || hostArg}${portPart}: seq=${seq}${ttlPart} time=${ANSI_GREEN}${latStr}${ANSI_RESET}\n`
          );
        } else {
          const detail: string = res.error !== '' ? res.error : 'Request timeout';
          if (res.reachable && port <= 0) {
            received += 1;
            minMs = Math.min(minMs, res.latencyMs);
            maxMs = Math.max(maxMs, res.latencyMs);
            sumMs += res.latencyMs;
            this.callbacks.onOutput(
              `Probe ${res.resolvedIp || hostArg}: seq=${seq} ${res.usedProtocol} time=${ANSI_YELLOW}${latStr}${ANSI_RESET}\n`
            );
          } else {
            this.callbacks.onOutput(
              `${ANSI_RED}Timeout${ANSI_RESET} ${res.resolvedIp || hostArg}: seq=${seq} (${detail})\n`
            );
          }
        }
        if (seq < totalGoal) {
          await delayMs(intervalMs);
        }
      }
    } finally {
      if (this.activeTaskToken === token) {
        this.runningTask = false;
      }
    }

    const cancelled: boolean = this.activeTaskToken !== token;
    if (transmitted > 0 && this.connected) {
      const lossPct: string = (((transmitted - received) * 100) / transmitted).toFixed(1);
      let rttLine: string = '';
      if (received > 0) {
        const avgStr: string = formatLatencyMs(sumMs / received);
        rttLine = `\nrtt min/avg/max = ${formatLatencyMs(minMs)} / ${avgStr} / ${formatLatencyMs(maxMs)}`;
      }
      this.callbacks.onOutput(
        `--- ${hostArg} ping statistics ---\n` +
        `${transmitted} transmitted, ${received} received, ${lossPct}% loss${rttLine}\n`
      );
    }
    return !cancelled && received > 0;
  }

  private async runStreamingNetCheck(): Promise<boolean> {
    if (this.callbacks === null) {
      return false;
    }
    const token: number = ++this.activeTaskToken;
    this.runningTask = true;
    try {
      this.callbacks.onOutput(`${ANSI_CYAN}=== 本机网络体检 (Live) ===${ANSI_RESET}\n`);
      const netSummary: string = await this.formatIfconfigSummary('netcheck');
      if (this.activeTaskToken !== token || !this.connected) {
        return false;
      }
      this.callbacks.onOutput(`${netSummary}\n`);

      const dnsServers: string[] = await this.queryActiveDnsServers();
      const sysDnsIp: string = dnsServers.length > 0 ? dnsServers[0] : '';

      this.callbacks.onOutput(`${ANSI_CYAN}[1/3] DNS 解析 (www.baidu.com)${ANSI_RESET}\n`);
      const dnsRes: LocalDnsResult = await sshNative.localDnsResolve('www.baidu.com', 'all');
      if (this.activeTaskToken !== token || !this.connected) {
        return false;
      }
      this.callbacks.onOutput(
        dnsRes.ok
          ? `  ${ANSI_GREEN}OK${ANSI_RESET} ${dnsRes.addresses.slice(0, 3).join(', ')} (${formatLatencyMs(dnsRes.latencyMs)})\n`
          : `  ${ANSI_RED}FAIL${ANSI_RESET} ${dnsRes.error}\n`
      );

      this.callbacks.onOutput(`${ANSI_CYAN}[2/3] 并发端口连通 (DNS & 公网 443)${ANSI_RESET}\n`);
      const pubTargetIp: string = dnsRes.ok && dnsRes.addresses.length > 0 ? dnsRes.addresses[0] : '223.5.5.5';
      const pubTargetPort: number = dnsRes.ok && dnsRes.addresses.length > 0 ? 443 : 53;
      const probePromises: Promise<LocalPingResult>[] = [
        sshNative.localPingOnce('223.5.5.5', 53, 1200, 1),
        sshNative.localPingOnce(pubTargetIp, pubTargetPort, 1200, 1)
      ];
      if (sysDnsIp !== '' && sysDnsIp !== '223.5.5.5') {
        probePromises.unshift(sshNative.localPingOnce(sysDnsIp, 53, 1000, 1));
      }
      const probeResults: LocalPingResult[] = await Promise.all(probePromises);
      if (this.activeTaskToken !== token || !this.connected) {
        return false;
      }

      let offset: number = 0;
      if (sysDnsIp !== '' && sysDnsIp !== '223.5.5.5') {
        const sysRes: LocalPingResult = probeResults[0];
        offset = 1;
        this.callbacks.onOutput(
          sysRes.ok
            ? `  ${ANSI_GREEN}OK${ANSI_RESET} 本地DNS ${sysDnsIp}:53 (${formatLatencyMs(sysRes.latencyMs)})\n`
            : `  ${ANSI_YELLOW}WARN${ANSI_RESET} 本地DNS ${sysDnsIp}:53 (${sysRes.error})\n`
        );
      }
      const aliRes: LocalPingResult = probeResults[offset];
      const pubWebRes: LocalPingResult = probeResults[offset + 1];
      this.callbacks.onOutput(
        aliRes.ok
          ? `  ${ANSI_GREEN}OK${ANSI_RESET} 223.5.5.5:53 (${formatLatencyMs(aliRes.latencyMs)})\n`
          : `  ${ANSI_YELLOW}WARN${ANSI_RESET} 223.5.5.5:53 (${aliRes.error})\n`
      );
      this.callbacks.onOutput(
        pubWebRes.ok
          ? `  ${ANSI_GREEN}OK${ANSI_RESET} ${pubTargetIp}:${pubTargetPort} (${formatLatencyMs(pubWebRes.latencyMs)})\n`
          : `  ${ANSI_RED}FAIL${ANSI_RESET} ${pubTargetIp}:${pubTargetPort} (${pubWebRes.error})\n`
      );

      this.callbacks.onOutput(`${ANSI_CYAN}[3/3] HTTPS 存活 (baidu.com)${ANSI_RESET}\n`);
      const curlCap: HttpCurlCapture = await this.executeCurl(['-I', '-v', 'https://www.baidu.com']);
      if (this.activeTaskToken !== token || !this.connected) {
        return false;
      }
      const curlLines: string[] = curlCap.text.split('\n');
      const statusSummary: string = curlLines[0] || curlCap.text;
      const timingLine: string = curlLines.find((l: string) => l.includes('Timing:')) ?? '';
      this.callbacks.onOutput(`  ${statusSummary}\n`);
      if (timingLine !== '') {
        this.callbacks.onOutput(`  ${timingLine}\n`);
      }

      const httpOk: boolean = !curlCap.text.includes('curl 失败');
      let verdict: string = `${ANSI_RED}网络异常：DNS/HTTPS 均不可达，请检查设备网络${ANSI_RESET}`;
      if (dnsRes.ok && httpOk) {
        verdict = aliRes.ok
          ? `${ANSI_GREEN}结论: DNS 解析与公网 TCP/HTTPS 链路全部正常${ANSI_RESET}`
          : `${ANSI_GREEN}结论: 公网 DNS 与 HTTPS 正常${ANSI_GRAY} (外部 53 端口被本地网络/模拟器过滤)${ANSI_RESET}`;
      } else if (dnsRes.ok && !httpOk) {
        verdict = `${ANSI_YELLOW}结论: DNS 解析正常，但 HTTPS 请求失败（检查代理或 TLS 拦截）${ANSI_RESET}`;
      }
      this.callbacks.onOutput(`${verdict}\n`);
      return dnsRes.ok && httpOk;
    } finally {
      if (this.activeTaskToken === token) {
        this.runningTask = false;
      }
    }
  }

  private async executeSingleStage(stage: ParsedCommandStage, stdinText: string): Promise<string> {
    const cmd: string = stage.cmd;
    const args: string[] = stage.args;

    switch (cmd) {
      case 'help':
      case '?':
        return this.buildHelpText(args.length > 0 ? args[0] : '');
      case 'ping':
      case 'tcping': {
        const host: string = args.find((a: string) => !a.startsWith('-')) ?? '';
        const port: number = cmd === 'tcping' ? 443 : 0;
        if (host === '') {
          return `用法: ${cmd} <host>`;
        }
        const r: LocalPingResult = await sshNative.localPingOnce(host, port, 2000, 1);
        return r.ok
          ? `Reply from ${r.resolvedIp || host}: proto=${r.usedProtocol} time=${formatLatencyMs(r.latencyMs)}`
          : `Failed ${host}: ${r.error}`;
      }
      case 'dns':
      case 'dig':
      case 'nslookup':
        return await this.runDnsCommand(args);
      case 'scan':
      case 'nc':
        return await this.runScanCommand(args);
      case 'curl':
      case 'http': {
        const cap: HttpCurlCapture = await this.executeCurl(args);
        if (cap.saveTarget !== '' && cap.bodyText !== '') {
          const err: string = this.writeSandboxText(cap.saveTarget, cap.bodyText, false);
          return err !== '' ? `${cap.text}\n[保存失败: ${err}]` : `${cap.text}\n[已保存响应正文至 ${cap.saveTarget}]`;
        }
        return cap.text;
      }
      case 'tls':
      case 'ssl':
        return await this.runTlsInspectCommand(args);
      case 'ifconfig':
      case 'ip':
      case 'netstat':
        return await this.formatIfconfigSummary(args.includes('-a') || args.includes('all') ? 'all' : 'summary');
      case 'netcheck':
        return await this.formatIfconfigSummary('netcheck');
      case 'sysinfo':
      case 'uname':
      case 'df':
        return this.runSystemInfoCommand(cmd, args);
      case 'date':
        return `${new Date().toLocaleString()} (Unix: ${Math.floor(Date.now() / 1000)})`;
      case 'ts':
        return this.runTimestampCommand(args);
      case 'id':
        return `uid=${sshNative.localSysInfo(this.getFilesRootDir()).uid}(local) groups=opspocket-sandbox`;
      case 'env': {
        const lines: string[] = [];
        this.envVars.forEach((v: string, k: string) => {
          lines.push(`${k}=${v}`);
        });
        return lines.join('\n');
      }
      case 'export':
        return this.runExportCommand(args);
      case 'pwd':
        return this.cwd === '/' ? '/' : this.cwd;
      case 'cd':
        return this.runCdCommand(args[0] ?? '/');
      case 'ls':
        return this.runLsCommand(args);
      case 'cat':
        return this.runCatCommand(args, stdinText);
      case 'head':
      case 'tail':
      case 'grep':
      case 'wc':
      case 'sort':
      case 'uniq': {
        let src: string = stdinText;
        if (src === '') {
          const fileArg: string = this.findLastNonFlagArg(args, cmd);
          if (fileArg !== '') {
            src = this.readSandboxTextOrError(fileArg);
          }
        }
        const filtered: string | null = applyTextPipelineStage(src, cmd, args);
        return filtered !== null ? filtered : '';
      }
      case 'mkdir':
        return this.runMkdirCommand(args);
      case 'touch':
        return this.runTouchCommand(args);
      case 'rm':
        return this.runRmCommand(args);
      case 'cp':
        return this.runCpCommand(args);
      case 'mv':
        return this.runMvCommand(args);
      case 'stat':
        return this.runStatCommand(args);
      case 'find':
        return this.runFindCommand(args);
      case 'echo':
        return this.expandEchoArgs(args);
      case 'cidr':
        return this.runCidrCommand(args);
      case 'chmod':
        return this.runChmodCliCommand(args);
      case 'cron':
        return this.runCronCliCommand(args);
      case 'base64':
        return this.runBase64Command(args, stdinText);
      case 'hash':
        return await this.runHashCommand(args, stdinText);
      case 'uuid':
        return this.generateUuid();
      case 'hosts':
        return await this.runHostsCommand();
      case 'probe':
        return await this.runSshProbeCommand(args);
      case 'known_hosts':
        return this.runKnownHostsCommand(args);
      case 'history':
        return this.historyList.map((h: string, idx: number) => `${(idx + 1).toString().padStart(3, ' ')}  ${h}`).join('\n');
      default:
        return `${ANSI_RED}local: command not found: ${cmd}${ANSI_RESET}\n输入 ${ANSI_GREEN}help${ANSI_RESET} 查看全部本地网络诊断、系统信息、文件与运维命令。`;
    }
  }

  private async runDnsCommand(args: string[]): Promise<string> {
    let host: string = '';
    let family: string = 'all';
    for (let i = 0; i < args.length; i++) {
      const a: string = args[i].toLowerCase();
      if (a === 'a' || a === '-4' || a === 'ipv4') {
        family = 'ipv4';
      } else if (a === 'aaaa' || a === '-6' || a === 'ipv6') {
        family = 'ipv6';
      } else if (!a.startsWith('-')) {
        host = args[i];
      }
    }
    if (host === '') {
      return '用法: dns <domain> [A|AAAA|ALL]  (别名: dig, nslookup)';
    }

    const activeDns: string[] = await this.queryActiveDnsServers();
    const res: LocalDnsResult = await sshNative.localDnsResolve(host, family);
    if (!res.ok) {
      return `${ANSI_RED}${res.error}${ANSI_RESET} (耗时 ${formatLatencyMs(res.latencyMs)})`;
    }
    const out: string[] = [];
    out.push(`${ANSI_CYAN};; DNS Query:${ANSI_RESET} ${res.host} (${family.toUpperCase()})`);
    if (activeDns.length > 0) {
      out.push(`${ANSI_GRAY};; System DNS: ${activeDns.join(', ')}${ANSI_RESET}`);
    }
    if (res.canonicalName !== '' && res.canonicalName !== res.host) {
      out.push(`Canonical: ${res.canonicalName}`);
    }
    for (let i = 0; i < res.addresses.length; i++) {
      const recType: string = i < res.families.length ? res.families[i] : 'A';
      out.push(`  ${res.host}  IN  ${recType.padEnd(4, ' ')}  ${ANSI_GREEN}${res.addresses[i]}${ANSI_RESET}`);
    }
    out.push(`${ANSI_GRAY};; Query time: ${formatLatencyMs(res.latencyMs)} (${res.addresses.length} record(s))${ANSI_RESET}`);
    return out.join('\n');
  }

  private async runScanCommand(args: string[]): Promise<string> {
    let host: string = '';
    let portSpec: string = 'top';
    let timeoutMs: number = 1400;

    for (let i = 0; i < args.length; i++) {
      const a: string = args[i];
      if (a === '-p' && i + 1 < args.length) {
        portSpec = args[i + 1];
        i += 1;
      } else if (a === '-W' && i + 1 < args.length) {
        const t: number = parseInt(args[i + 1], 10);
        if (!isNaN(t) && t >= 200) {
          timeoutMs = Math.min(t, 5000);
        }
        i += 1;
      } else if (!a.startsWith('-')) {
        if (host === '') {
          host = a;
        } else {
          portSpec = a;
        }
      }
    }
    if (host === '') {
      return '用法: scan <host> [top | 22,80,443 | 8000-8015] [-W timeoutMs]  (别名: nc)';
    }

    const ports: number[] = parsePortSpec(portSpec);
    if (ports.length === 0) {
      return '无效端口范围（支持如 top、22,80,443 或 8000-8020，单次最多 128 个端口）';
    }

    const res: LocalPortScanResult = await sshNative.localScanPorts(host, ports, timeoutMs);
    if (!res.ok) {
      return `${ANSI_RED}扫描失败: ${res.error}${ANSI_RESET}`;
    }

    const lines: string[] = [];
    lines.push(`${ANSI_CYAN}PORT SCAN ${res.host} (${res.resolvedIp})${ANSI_RESET} · 共 ${res.results.length} 端口`);
    lines.push('PORT    SERVICE     STATE     RTT      BANNER');
    let openCount: number = 0;
    for (let i = 0; i < res.results.length; i++) {
      const row: LocalPortScanEntry = res.results[i];
      if (row.status === 'open') {
        openCount += 1;
      }
      if (res.results.length > 25 && row.status !== 'open') {
        continue;
      }
      const pCol: string = `${row.port}`.padEnd(7, ' ');
      const svcCol: string = getPortServiceLabel(row.port).padEnd(11, ' ');
      const stColor: string = row.status === 'open' ? ANSI_GREEN : (row.status === 'closed' ? ANSI_GRAY : ANSI_YELLOW);
      const stCol: string = `${stColor}${row.status.toUpperCase().padEnd(9, ' ')}${ANSI_RESET}`;
      const rttCol: string = formatLatencyMs(row.latencyMs).padEnd(9, ' ');
      lines.push(`${pCol} ${svcCol} ${stCol} ${rttCol} ${row.banner}`);
    }
    if (res.results.length > 25) {
      lines.push(`${ANSI_GRAY}(端口数 > 25，已折叠关闭/超时端口；共开放 ${openCount} 个)${ANSI_RESET}`);
    } else {
      lines.push(`${ANSI_GRAY}Done: ${openCount}/${res.results.length} port(s) open${ANSI_RESET}`);
    }
    return lines.join('\n');
  }

  private async executeCurl(args: string[]): Promise<HttpCurlCapture> {
    let url: string = '';
    let method: string = 'GET';
    let headOnly: boolean = false;
    let includeHeaders: boolean = false;
    let verboseTiming: boolean = false;
    let bodyData: string = '';
    let saveTarget: string = '';
    const customHeaders: Record<string, string> = {
      'User-Agent': 'OpsPocket-LocalCurl/1.0'
    };

    for (let i = 0; i < args.length; i++) {
      const a: string = args[i];
      if (a === '-I' || a === '--head') {
        headOnly = true;
        method = 'HEAD';
      } else if (a === '-i') {
        includeHeaders = true;
      } else if (a === '-v' || a === '--verbose') {
        verboseTiming = true;
      } else if (a === '-X' && i + 1 < args.length) {
        method = args[i + 1].toUpperCase();
        i += 1;
      } else if (a === '-H' && i + 1 < args.length) {
        const rawHdr: string = args[i + 1];
        const colonIdx: number = rawHdr.indexOf(':');
        if (colonIdx > 0) {
          customHeaders[rawHdr.substring(0, colonIdx).trim()] = rawHdr.substring(colonIdx + 1).trim();
        }
        i += 1;
      } else if ((a === '-d' || a === '--data') && i + 1 < args.length) {
        bodyData = args[i + 1];
        if (method === 'GET') {
          method = 'POST';
        }
        i += 1;
      } else if (a === '-o' && i + 1 < args.length) {
        saveTarget = args[i + 1];
        i += 1;
      } else if (!a.startsWith('-')) {
        url = a;
      }
    }

    if (url === '') {
      return {
        text: '用法: curl [-I|-i|-v] [-X METHOD] [-H "K: V"] [-d body] [-o file] <url>',
        bodyText: '',
        saveTarget: ''
      };
    }
    if (!url.startsWith('http://') && !url.startsWith('https://')) {
      url = `https://${url}`;
    }

    let reqMethod: http.RequestMethod = http.RequestMethod.GET;
    if (method === 'HEAD') {
      reqMethod = http.RequestMethod.HEAD;
    } else if (method === 'POST') {
      reqMethod = http.RequestMethod.POST;
    } else if (method === 'PUT') {
      reqMethod = http.RequestMethod.PUT;
    } else if (method === 'DELETE') {
      reqMethod = http.RequestMethod.DELETE;
    }

    const startMs: number = Date.now();
    const req: http.HttpRequest = http.createHttp();
    try {
      const opts: http.HttpRequestOptions = {
        method: reqMethod,
        header: customHeaders,
        connectTimeout: 8000,
        readTimeout: 12000
      };
      if (bodyData !== '') {
        opts.extraData = bodyData;
      }
      const resp: http.HttpResponse = await req.request(url, opts);
      const rtt: number = Date.now() - startMs;
      const lines: string[] = [];
      const statusColor: string = resp.responseCode < 400 ? ANSI_GREEN : ANSI_RED;
      lines.push(`${statusColor}HTTP ${resp.responseCode}${ANSI_RESET} ${method} ${url} (${rtt} ms)`);

      if (verboseTiming && resp.performanceTiming !== undefined) {
        const pt: http.PerformanceTiming = resp.performanceTiming;
        const dnsDur: number = Math.max(0, pt.dnsTiming);
        const tcpDur: number = pt.tcpTiming > dnsDur ? pt.tcpTiming - dnsDur : 0;
        const tlsDur: number = pt.tlsTiming > pt.tcpTiming ? pt.tlsTiming - pt.tcpTiming : 0;
        const ttfb: number = pt.firstReceiveTiming > 0 ? pt.firstReceiveTiming : rtt;
        const parts: string[] = [
          `DNS ${formatLatencyMs(dnsDur)}`,
          `TCP ${formatLatencyMs(tcpDur)}`
        ];
        if (url.startsWith('https://') && tlsDur > 0) {
          parts.push(`TLS ${formatLatencyMs(tlsDur)}`);
        }
        parts.push(`TTFB ${formatLatencyMs(ttfb)}`);
        lines.push(`${ANSI_GRAY}* Timing: ${parts.join(' | ')}${ANSI_RESET}`);
      }

      if (headOnly || includeHeaders || (verboseTiming && !headOnly)) {
        const hdrObj: Record<string, Object> = resp.header as Record<string, Object>;
        const keys: string[] = Object.keys(hdrObj);
        for (let i = 0; i < keys.length; i++) {
          const k: string = keys[i];
          lines.push(`${ANSI_CYAN}${k}${ANSI_RESET}: ${String(hdrObj[k])}`);
        }
      }

      const rawBody: string = typeof resp.result === 'string'
        ? resp.result
        : (resp.result !== undefined && resp.result !== null ? JSON.stringify(resp.result) : '');
      if (!headOnly && rawBody !== '') {
        if (includeHeaders) {
          lines.push('');
        }
        const preview: string = rawBody.length > 4096
          ? `${rawBody.substring(0, 4096)}\n... [truncated ${rawBody.length} chars; use -o <file> to save full body]`
          : rawBody;
        lines.push(preview);
      }
      return {
        text: lines.join('\n'),
        bodyText: rawBody,
        saveTarget: saveTarget
      };
    } catch (err) {
      const e: BusinessError = err as BusinessError;
      return {
        text: `${ANSI_RED}curl 失败 (${Date.now() - startMs} ms): ${e.message}${ANSI_RESET}`,
        bodyText: '',
        saveTarget: ''
      };
    } finally {
      req.destroy();
    }
  }

  private async runTlsInspectCommand(args: string[]): Promise<string> {
    const rawTarget: string = args.find((a: string) => !a.startsWith('-')) ?? '';
    if (rawTarget === '') {
      return '用法: tls <host[:port]> [port]  (别名: ssl)';
    }
    let host: string = rawTarget;
    let port: number = 443;
    if (rawTarget.startsWith('[')) {
      const closeIdx: number = rawTarget.indexOf(']');
      if (closeIdx > 1) {
        host = rawTarget.substring(1, closeIdx);
        const rest: string = rawTarget.substring(closeIdx + 1);
        if (rest.startsWith(':') && /^\d+$/.test(rest.substring(1))) {
          const parsedPort: number = parseInt(rest.substring(1), 10);
          if (parsedPort >= 1 && parsedPort <= 65535) {
            port = parsedPort;
          }
        }
      }
    } else {
      const firstColon: number = rawTarget.indexOf(':');
      const lastColon: number = rawTarget.lastIndexOf(':');
      if (firstColon > 0 && firstColon === lastColon && /^\d+$/.test(rawTarget.substring(lastColon + 1))) {
        host = rawTarget.substring(0, lastColon);
        const parsedPort: number = parseInt(rawTarget.substring(lastColon + 1), 10);
        if (parsedPort >= 1 && parsedPort <= 65535) {
          port = parsedPort;
        }
      } else if (args.length >= 2 && /^\d+$/.test(args[1])) {
        const posPort: number = parseInt(args[1], 10);
        if (posPort >= 1 && posPort <= 65535) {
          port = posPort;
        }
      }
    }
    if (rawTarget.startsWith('[') && args.length >= 2 && /^\d+$/.test(args[1])) {
      const posPort: number = parseInt(args[1], 10);
      if (posPort >= 1 && posPort <= 65535) {
        port = posPort;
      }
    }

    const isIpv6Literal: boolean = host.includes(':');
    const addrFamily: number = isIpv6Literal ? 2 : 1;
    const bindAddr: string = isIpv6Literal ? '::' : '0.0.0.0';
    const tls: socket.TLSSocket = socket.constructTLSSocketInstance();
    const startMs: number = Date.now();
    try {
      await tls.bind({ address: bindAddr, port: 0, family: addrFamily });
      await tls.connect({
        address: { address: host, port: port, family: addrFamily },
        secureOptions: {},
        skipRemoteValidation: true,
        timeout: 6000
      });
      const rtt: number = Date.now() - startMs;
      const protocol: string = await tls.getProtocol();
      const ciphers: string[] = await tls.getCipherSuite();
      const remoteCert: socket.X509CertRawData = await tls.getRemoteCertificate();
      const certInfo: LocalCertInfo = sshNative.localInspectX509Cert(
        remoteCert.data,
        remoteCert.encodingFormat === 1
      );

      const out: string[] = [];
      out.push(`${ANSI_CYAN}TLS Handshake ${host}:${port}${ANSI_RESET} (${rtt} ms)`);
      out.push(`Protocol : ${ANSI_GREEN}${protocol}${ANSI_RESET}`);
      out.push(`Cipher   : ${ciphers.length > 0 ? ciphers.join(', ') : '(negotiated)'}`);
      if (!certInfo.ok) {
        out.push(`${ANSI_YELLOW}Cert Warn: ${certInfo.error}${ANSI_RESET}`);
      } else {
        const expColor: string = certInfo.isExpired
          ? ANSI_RED
          : (certInfo.daysRemaining <= 14 ? ANSI_YELLOW : ANSI_GREEN);
        const expStatus: string = certInfo.isExpired
          ? '已过期'
          : `剩余 ${certInfo.daysRemaining} 天`;
        out.push(`Subject  : ${certInfo.subject}`);
        out.push(`Issuer   : ${certInfo.issuer}`);
        out.push(`ValidFrom: ${certInfo.notBefore}`);
        out.push(`ValidTo  : ${certInfo.notAfter} (${expColor}${expStatus}${ANSI_RESET})`);
        out.push(`PubKey   : ${certInfo.pubKeyInfo} · Sig: ${certInfo.sigAlg}`);
        out.push(`Serial   : ${certInfo.serialHex}`);
        out.push(`SHA-256  : ${certInfo.sha256Fingerprint}`);
        if (certInfo.sanList.length > 0) {
          const sanPreview: string = certInfo.sanList.slice(0, 8).join(', ');
          const extra: string = certInfo.sanList.length > 8 ? ` (+${certInfo.sanList.length - 8} more)` : '';
          out.push(`SANs     : ${sanPreview}${extra}`);
        }
      }
      return out.join('\n');
    } catch (err) {
      const e: BusinessError = err as BusinessError;
      return `${ANSI_RED}TLS 连接 ${host}:${port} 失败: ${e.message}${ANSI_RESET}`;
    } finally {
      try {
        await tls.close();
      } catch (_closeErr) {
        // Ignore close errors
      }
    }
  }

  private async queryActiveDnsServers(): Promise<string[]> {
    try {
      const netHandle: connection.NetHandle = await connection.getDefaultNet();
      if (netHandle.netId <= 0) {
        return [];
      }
      const props: connection.ConnectionProperties = await connection.getConnectionProperties(netHandle);
      const servers: string[] = [];
      for (let i = 0; i < props.dnses.length; i++) {
        const candidate: string = props.dnses[i].address.trim();
        if (isValidIpAddress(candidate) && !servers.includes(candidate)) {
          servers.push(candidate);
        }
      }
      return servers;
    } catch (_err) {
      return [];
    }
  }

  private describeBearerType(bear: connection.NetBearType): string {
    if (bear === connection.NetBearType.BEARER_WIFI) {
      return 'Wi-Fi';
    }
    if (bear === connection.NetBearType.BEARER_CELLULAR) {
      return 'Cellular';
    }
    if (bear === connection.NetBearType.BEARER_ETHERNET) {
      return 'Ethernet';
    }
    if (bear === connection.NetBearType.BEARER_VPN) {
      return 'VPN';
    }
    return `Net(${bear})`;
  }

  private async formatIfconfigSummary(mode: 'netcheck' | 'summary' | 'all'): Promise<string> {
    const out: string[] = [];
    let activeNetCount: number = 0;
    try {
      const nets: connection.NetHandle[] = await connection.getAllNets();
      const defaultNet: connection.NetHandle = await connection.getDefaultNet();
      activeNetCount = nets.length;
      if (nets.length > 0) {
        out.push(`${ANSI_CYAN}[Active Networks (${nets.length})]${ANSI_RESET}`);
        for (let i = 0; i < nets.length; i++) {
          const nh: connection.NetHandle = nets[i];
          const isDef: string = nh.netId === defaultNet.netId ? ' *default' : '';
          try {
            const props: connection.ConnectionProperties = await connection.getConnectionProperties(nh);
            const caps: connection.NetCapabilities = await connection.getNetCapabilities(nh);
            const bears: string = caps.bearerTypes.map((b: connection.NetBearType) => this.describeBearerType(b)).join('/');
            const validAddrs: string[] = [];
            for (let a = 0; a < props.linkAddresses.length; a++) {
              const la: connection.LinkAddress = props.linkAddresses[a];
              if (isValidIpAddress(la.address.address)) {
                if (mode === 'netcheck' && la.address.address.toLowerCase().startsWith('fe80:')) {
                  continue;
                }
                validAddrs.push(`${la.address.address}/${la.prefixLength}`);
              }
            }
            const validDns: string[] = [];
            for (let d = 0; d < props.dnses.length; d++) {
              const dnsAddr: string = props.dnses[d].address.trim();
              if (isValidIpAddress(dnsAddr) && !validDns.includes(dnsAddr)) {
                validDns.push(dnsAddr);
              }
            }
            const gwList: string[] = [];
            for (let r = 0; r < props.routes.length; r++) {
              const gwAddr: string = props.routes[r].gateway.address.trim();
              if (props.routes[r].isDefaultRoute && props.routes[r].hasGateway && isValidIpAddress(gwAddr)) {
                if (!gwList.includes(gwAddr)) {
                  gwList.push(gwAddr);
                }
              }
            }
            out.push(`  #${nh.netId}${isDef} [${bears}] ${props.interfaceName || '-'} mtu=${props.mtu}`);
            if (validAddrs.length > 0) {
              out.push(`    ip : ${validAddrs.join(', ')}`);
            }
            if (gwList.length > 0) {
              out.push(`    gw : ${gwList.join(', ')}`);
            }
            if (validDns.length > 0) {
              out.push(`    dns: ${validDns.join(', ')}`);
            }
          } catch (_netErr) {
            out.push(`  #${nh.netId}${isDef}`);
          }
        }
      }
    } catch (err) {
      out.push(`${ANSI_YELLOW}NetManager unavailable: ${formatErrorMessage(err, 'no active net')}${ANSI_RESET}`);
    }

    const needPosix: boolean = mode !== 'netcheck' || activeNetCount === 0;
    if (needPosix) {
      const ifaces: LocalNetInterface[] = sshNative.localNetworkInterfaces();
      const groupedNames: string[] = [];
      const groupedLines: Map<string, string[]> = new Map<string, string[]>();
      const groupedFlags: Map<string, string> = new Map<string, string>();

      for (let i = 0; i < ifaces.length; i++) {
        const iface: LocalNetInterface = ifaces[i];
        const lowerAddr: string = iface.address.toLowerCase();
        if (mode !== 'all') {
          if (iface.loopback && iface.family === 'IPv6') {
            continue;
          }
          if (iface.family === 'IPv6' && (lowerAddr.startsWith('fe80:') || lowerAddr.startsWith('fec0:'))) {
            continue;
          }
        }
        if (!groupedLines.has(iface.name)) {
          groupedNames.push(iface.name);
          groupedLines.set(iface.name, []);
          const flags: string[] = [];
          if (iface.up) {
            flags.push('UP');
          }
          if (iface.running) {
            flags.push('RUNNING');
          }
          if (iface.loopback) {
            flags.push('LOOP');
          }
          groupedFlags.set(iface.name, flags.join(','));
        }
        const prefix: string = netmaskToPrefix(iface.netmask, iface.family);
        groupedLines.get(iface.name)?.push(`    ${iface.family} ${iface.address}${prefix}`);
      }

      if (groupedNames.length > 0) {
        const hint: string = mode === 'summary' ? ` ${ANSI_GRAY}(ifconfig -a 查看全量 IPv6)${ANSI_RESET}` : '';
        out.push(`${ANSI_CYAN}[Interfaces]${ANSI_RESET}${hint}`);
        for (let i = 0; i < groupedNames.length; i++) {
          const name: string = groupedNames[i];
          const flagText: string = groupedFlags.get(name) ?? '';
          out.push(`  ${ANSI_GREEN}${name}${ANSI_RESET} <${flagText}>`);
          const addrLines: string[] = groupedLines.get(name) ?? [];
          for (let j = 0; j < addrLines.length; j++) {
            out.push(addrLines[j]);
          }
        }
      }
    }
    return out.length > 0 ? out.join('\n') : '未获取到活动网络接口';
  }

  private runSystemInfoCommand(cmd: string, args: string[]): string {
    const sys: LocalSysInfoResult = sshNative.localSysInfo(this.getFilesRootDir());
    if (cmd === 'uname') {
      if (args.includes('-a')) {
        return `${sys.sysname} ${sys.nodename} ${sys.release} ${sys.version} ${sys.machine}`;
      }
      return sys.sysname;
    }
    if (cmd === 'df') {
      const used: number = Math.max(0, sys.fsTotalBytes - sys.fsFreeBytes);
      const pct: string = sys.fsTotalBytes > 0 ? `${Math.round((used * 100) / sys.fsTotalBytes)}%` : '-';
      return (
        'Filesystem           Size       Used      Avail  Use%  Mounted on\n' +
        `sandbox-files   ${formatBytes(sys.fsTotalBytes).padStart(9, ' ')}  ${formatBytes(used).padStart(9, ' ')}  ${formatBytes(sys.fsFreeBytes).padStart(9, ' ')}  ${pct.padStart(4, ' ')}  ~`
      );
    }
    const used: number = Math.max(0, sys.fsTotalBytes - sys.fsFreeBytes);
    return [
      `${ANSI_CYAN}=== HarmonyOS Device & Runtime ===${ANSI_RESET}`,
      `Device    : ${deviceInfo.brand} ${deviceInfo.marketName} (${deviceInfo.productModel})`,
      `OS        : ${deviceInfo.osFullName} (API ${deviceInfo.sdkApiVersion})`,
      `ABIs      : ${deviceInfo.abiList}`,
      `Kernel    : ${sys.sysname} ${sys.release} (${sys.machine})`,
      `UID       : ${sys.uid}`,
      `Sandbox FS: ${formatBytes(sys.fsFreeBytes)} free / ${formatBytes(sys.fsTotalBytes)} total (${formatBytes(used)} used)`,
      `Home Path : ${this.getSandboxRootDir() || '-'}`
    ].join('\n');
  }

  private runTimestampCommand(args: string[]): string {
    if (args.length === 0) {
      const nowMs: number = Date.now();
      return `Epoch(s) : ${Math.floor(nowMs / 1000)}\nEpoch(ms): ${nowMs}\nLocal    : ${formatTimestamp(nowMs)}\nISO UTC  : ${new Date(nowMs).toISOString()}`;
    }
    const raw: string = args.join(' ').trim();
    if (/^-?\d+$/.test(raw)) {
      const num: number = parseInt(raw, 10);
      const ms: number = Math.abs(num) >= 1000000000000 ? num : num * 1000;
      return `Input    : ${raw}\nLocal    : ${formatTimestamp(ms)}\nISO UTC  : ${new Date(ms).toISOString()}`;
    }
    const parsedMs: number = parseLocalDateTimeMs(raw);
    if (isNaN(parsedMs)) {
      return '用法: ts [秒/毫秒时间戳 | "YYYY-MM-DD HH:mm:ss"]';
    }
    return `Local    : ${formatTimestamp(parsedMs)}\nEpoch(s) : ${Math.floor(parsedMs / 1000)}\nEpoch(ms): ${parsedMs}`;
  }

  private runExportCommand(args: string[]): string {
    if (args.length === 0) {
      return this.envVars.size > 0 ? '请提供 KEY=VALUE，或输入 env 查看全部变量' : '';
    }
    const expr: string = args[0];
    const eqIdx: number = expr.indexOf('=');
    if (eqIdx <= 0) {
      return '用法: export KEY=VALUE';
    }
    this.envVars.set(expr.substring(0, eqIdx), expr.substring(eqIdx + 1));
    return '';
  }

  private expandEchoArgs(args: string[]): string {
    const out: string[] = [];
    for (let i = 0; i < args.length; i++) {
      const a: string = args[i];
      if (a.startsWith('$') && a.length > 1) {
        const key: string = a.substring(1);
        out.push(this.envVars.get(key) ?? '');
      } else {
        out.push(a);
      }
    }
    return out.join(' ');
  }

  private runCdCommand(target: string): string {
    const nextPath: string = normalizeSandboxPath(this.cwd, target);
    const diskPath: string = this.toDiskPath(nextPath);
    try {
      if (diskPath === '' || !fileIo.accessSync(diskPath) || !fileIo.statSync(diskPath).isDirectory()) {
        return `cd: ${target}: No such directory`;
      }
      this.cwd = nextPath;
      return '';
    } catch (err) {
      return `cd: ${target}: ${formatErrorMessage(err, '访问失败')}`;
    }
  }

  private runLsCommand(args: string[]): string {
    let longMode: boolean = false;
    let showHidden: boolean = false;
    let target: string = '.';
    for (let i = 0; i < args.length; i++) {
      const a: string = args[i];
      if (a.startsWith('-') && a.length > 1) {
        if (a.includes('l')) {
          longMode = true;
        }
        if (a.includes('a')) {
          showHidden = true;
        }
      } else {
        target = a;
      }
    }
    const diskPath: string = this.toDiskPath(target);
    try {
      if (diskPath === '' || !fileIo.accessSync(diskPath)) {
        return `ls: ${target}: No such file or directory`;
      }
      const targetStat: fileIo.Stat = fileIo.statSync(diskPath);
      if (!targetStat.isDirectory()) {
        const perms: string = this.formatModePerms(targetStat.mode, false);
        return longMode ? `${perms} ${formatBytes(targetStat.size).padStart(8, ' ')} ${formatTimestamp(targetStat.mtime * 1000)} ${target}` : target;
      }
      const names: string[] = fileIo.listFileSync(diskPath);
      names.sort((a: string, b: string) => a.localeCompare(b));
      const lines: string[] = [];
      for (let i = 0; i < names.length; i++) {
        const n: string = names[i];
        if (!showHidden && n.startsWith('.')) {
          continue;
        }
        const full: string = `${diskPath}/${n}`;
        try {
          const st: fileIo.Stat = fileIo.statSync(full);
          const isDir: boolean = st.isDirectory();
          const dispName: string = isDir ? `${ANSI_CYAN}${n}/${ANSI_RESET}` : n;
          if (longMode) {
            const perms: string = this.formatModePerms(st.mode, isDir);
            lines.push(`${perms} ${formatBytes(st.size).padStart(8, ' ')} ${formatTimestamp(st.mtime * 1000)} ${dispName}`);
          } else {
            lines.push(dispName);
          }
        } catch (_stErr) {
          lines.push(n);
        }
      }
      return longMode ? lines.join('\n') : lines.join('  ');
    } catch (err) {
      return `ls: ${formatErrorMessage(err, '读取目录失败')}`;
    }
  }

  private isDiskFileBinary(diskPath: string): boolean {
    let f: fileIo.File | null = null;
    try {
      f = fileIo.openSync(diskPath, fileIo.OpenMode.READ_ONLY);
      const sampleBuf: ArrayBuffer = new ArrayBuffer(8192);
      const readLen: number = fileIo.readSync(f.fd, sampleBuf);
      if (readLen <= 0) {
        return false;
      }
      const bytes: Uint8Array = new Uint8Array(sampleBuf, 0, readLen);
      let suspectCount: number = 0;
      for (let i = 0; i < bytes.length; i++) {
        const ch: number = bytes[i];
        if (ch === 0x00) {
          return true;
        }
        if (ch < 0x09 || (ch >= 0x0E && ch <= 0x1F && ch !== 0x1B)) {
          suspectCount += 1;
        }
      }
      return (suspectCount * 10) > bytes.length;
    } catch (_err) {
      return false;
    } finally {
      if (f !== null) {
        try {
          fileIo.closeSync(f);
        } catch (_closeErr) {
          // Ignore close error
        }
      }
    }
  }

  private readSandboxTextOrError(sandboxPath: string): string {
    const diskPath: string = this.toDiskPath(sandboxPath);
    try {
      if (diskPath === '' || !fileIo.accessSync(diskPath)) {
        return `cat: ${sandboxPath}: No such file`;
      }
      const st: fileIo.Stat = fileIo.statSync(diskPath);
      if (st.isDirectory()) {
        return `cat: ${sandboxPath}: Is a directory`;
      }
      if (st.size > MAX_LOCAL_TEXT_BYTES) {
        return `文件过大 (${formatBytes(st.size)})，超过 512KB 终端预览上限`;
      }
      if (this.isDiskFileBinary(diskPath)) {
        return `cat: ${sandboxPath}: 检测到二进制文件，暂不支持文本预览`;
      }
      return fileIo.readTextSync(diskPath);
    } catch (err) {
      return `读取失败: ${formatErrorMessage(err, 'IO error')}`;
    }
  }

  private writeSandboxText(sandboxPath: string, content: string, append: boolean): string {
    const cleanPath: string = normalizeSandboxPath(this.cwd, sandboxPath);
    if (cleanPath === '/') {
      return '目标不能为根目录';
    }
    const diskPath: string = this.toDiskPath(cleanPath);
    try {
      const flags: number = fileIo.OpenMode.CREATE | fileIo.OpenMode.WRITE_ONLY | (append ? fileIo.OpenMode.APPEND : fileIo.OpenMode.TRUNC);
      const file: fileIo.File = fileIo.openSync(diskPath, flags);
      try {
        fileIo.writeSync(file.fd, content);
      } finally {
        fileIo.closeSync(file);
      }
      return '';
    } catch (err) {
      return `写入 ${sandboxPath} 失败: ${formatErrorMessage(err, 'IO error')}`;
    }
  }

  private runCatCommand(args: string[], stdinText: string): string {
    if (args.length === 0) {
      return stdinText !== '' ? stdinText : '用法: cat <file>';
    }
    const parts: string[] = [];
    for (let i = 0; i < args.length; i++) {
      parts.push(this.readSandboxTextOrError(args[i]));
    }
    return parts.join('\n');
  }

  private findLastNonFlagArg(args: string[], cmd: string): string {
    for (let i = 0; i < args.length; i++) {
      const a: string = args[i];
      if ((cmd === 'head' || cmd === 'tail') && a === '-n' && i + 1 < args.length) {
        i += 1;
        continue;
      }
      if (!a.startsWith('-')) {
        if (cmd === 'grep') {
          // For standalone grep <pattern> <file>, second positional arg is file
          for (let j = i + 1; j < args.length; j++) {
            if (!args[j].startsWith('-')) {
              return args[j];
            }
          }
          return '';
        }
        return a;
      }
    }
    return '';
  }

  private runMkdirCommand(args: string[]): string {
    let recursive: boolean = false;
    const targets: string[] = [];
    for (let i = 0; i < args.length; i++) {
      if (args[i] === '-p') {
        recursive = true;
      } else if (!args[i].startsWith('-')) {
        targets.push(args[i]);
      }
    }
    if (targets.length === 0) {
      return '用法: mkdir [-p] <dir>';
    }
    const errs: string[] = [];
    for (let i = 0; i < targets.length; i++) {
      const diskPath: string = this.toDiskPath(targets[i]);
      try {
        fileIo.mkdirSync(diskPath, recursive);
      } catch (err) {
        errs.push(`mkdir: ${targets[i]}: ${formatErrorMessage(err, '创建失败')}`);
      }
    }
    return errs.join('\n');
  }

  private runTouchCommand(args: string[]): string {
    if (args.length === 0) {
      return '用法: touch <file>';
    }
    const errs: string[] = [];
    for (let i = 0; i < args.length; i++) {
      const diskPath: string = this.toDiskPath(args[i]);
      try {
        if (!fileIo.accessSync(diskPath)) {
          const f: fileIo.File = fileIo.openSync(diskPath, fileIo.OpenMode.CREATE | fileIo.OpenMode.WRITE_ONLY);
          fileIo.closeSync(f);
        }
      } catch (err) {
        errs.push(`touch: ${args[i]}: ${formatErrorMessage(err, '创建失败')}`);
      }
    }
    return errs.join('\n');
  }

  private deleteDiskRecursive(diskPath: string): void {
    const st: fileIo.Stat = fileIo.statSync(diskPath);
    if (!st.isDirectory()) {
      fileIo.unlinkSync(diskPath);
      return;
    }
    const children: string[] = fileIo.listFileSync(diskPath);
    for (let i = 0; i < children.length; i++) {
      this.deleteDiskRecursive(`${diskPath}/${children[i]}`);
    }
    fileIo.rmdirSync(diskPath);
  }

  private runRmCommand(args: string[]): string {
    let recursive: boolean = false;
    const targets: string[] = [];
    for (let i = 0; i < args.length; i++) {
      const a: string = args[i];
      if (a.startsWith('-')) {
        if (a.includes('r') || a.includes('R')) {
          recursive = true;
        }
      } else {
        targets.push(a);
      }
    }
    if (targets.length === 0) {
      return '用法: rm [-rf] <path>';
    }
    const errs: string[] = [];
    for (let i = 0; i < targets.length; i++) {
      const cleanPath: string = normalizeSandboxPath(this.cwd, targets[i]);
      if (cleanPath === '/') {
        errs.push('rm: 拒绝删除工作区根目录 ~');
        continue;
      }
      const diskPath: string = this.toDiskPath(cleanPath);
      try {
        if (!fileIo.accessSync(diskPath)) {
          errs.push(`rm: ${targets[i]}: No such file or directory`);
          continue;
        }
        const st: fileIo.Stat = fileIo.statSync(diskPath);
        if (st.isDirectory() && !recursive) {
          errs.push(`rm: ${targets[i]}: Is a directory (使用 rm -rf)`);
          continue;
        }
        this.deleteDiskRecursive(diskPath);
      } catch (err) {
        errs.push(`rm: ${targets[i]}: ${formatErrorMessage(err, '删除失败')}`);
      }
    }
    return errs.join('\n');
  }

  private runCpCommand(args: string[]): string {
    if (args.length < 2) {
      return '用法: cp <src> <dst>';
    }
    const srcDisk: string = this.toDiskPath(args[0]);
    const dstDisk: string = this.toDiskPath(args[1]);
    try {
      fileIo.copyFileSync(srcDisk, dstDisk);
      return '';
    } catch (err) {
      return `cp: ${formatErrorMessage(err, '复制失败')}`;
    }
  }

  private runMvCommand(args: string[]): string {
    if (args.length < 2) {
      return '用法: mv <src> <dst>';
    }
    const srcDisk: string = this.toDiskPath(args[0]);
    const dstDisk: string = this.toDiskPath(args[1]);
    try {
      fileIo.renameSync(srcDisk, dstDisk);
      return '';
    } catch (err) {
      return `mv: ${formatErrorMessage(err, '移动/重命名失败')}`;
    }
  }

  private runStatCommand(args: string[]): string {
    if (args.length === 0) {
      return '用法: stat <path>';
    }
    const clean: string = normalizeSandboxPath(this.cwd, args[0]);
    const diskPath: string = this.toDiskPath(clean);
    try {
      const st: fileIo.Stat = fileIo.statSync(diskPath);
      const isDir: boolean = st.isDirectory();
      return [
        `  File: ${clean}`,
        `  Type: ${isDir ? 'directory' : 'regular file'}`,
        `  Size: ${st.size} bytes (${formatBytes(st.size)})`,
        `  Mode: ${this.formatModePerms(st.mode, isDir)}`,
        `Modify: ${formatTimestamp(st.mtime * 1000)}`
      ].join('\n');
    } catch (err) {
      return `stat: ${formatErrorMessage(err, '读取失败')}`;
    }
  }

  private walkFind(diskBase: string, relBase: string, nameFilter: string, out: string[]): void {
    const names: string[] = fileIo.listFileSync(diskBase);
    for (let i = 0; i < names.length && out.length < 200; i++) {
      const n: string = names[i];
      const rel: string = relBase === '/' ? `/${n}` : `${relBase}/${n}`;
      const full: string = `${diskBase}/${n}`;
      if (nameFilter === '' || n.toLowerCase().includes(nameFilter.toLowerCase())) {
        out.push(rel);
      }
      try {
        if (fileIo.statSync(full).isDirectory()) {
          this.walkFind(full, rel, nameFilter, out);
        }
      } catch (_err) {
        // Ignore unreadable subdir
      }
    }
  }

  private runFindCommand(args: string[]): string {
    let baseArg: string = '.';
    let nameFilter: string = '';
    for (let i = 0; i < args.length; i++) {
      if (args[i] === '-name' && i + 1 < args.length) {
        nameFilter = args[i + 1].replace(/\*/g, '');
        i += 1;
      } else if (!args[i].startsWith('-')) {
        baseArg = args[i];
      }
    }
    const cleanBase: string = normalizeSandboxPath(this.cwd, baseArg);
    const diskBase: string = this.toDiskPath(cleanBase);
    try {
      const results: string[] = [cleanBase];
      if (fileIo.statSync(diskBase).isDirectory()) {
        this.walkFind(diskBase, cleanBase, nameFilter, results);
      }
      return results.join('\n');
    } catch (err) {
      return `find: ${formatErrorMessage(err, '遍历失败')}`;
    }
  }

  private runCidrCommand(args: string[]): string {
    if (args.length === 0) {
      return '用法: cidr <ip/prefix>  (例: cidr 192.168.10.25/24)';
    }
    const spec: string = args[0];
    const slashIdx: number = spec.indexOf('/');
    const ipStr: string = slashIdx > 0 ? spec.substring(0, slashIdx) : spec;
    const prefixNum: number = slashIdx > 0 ? parseInt(spec.substring(slashIdx + 1), 10) : 24;
    return computeCidrSummaryText(ipStr, isNaN(prefixNum) ? 24 : prefixNum);
  }

  private runChmodCliCommand(args: string[]): string {
    if (args.length === 0) {
      return '用法: chmod <755|644|rwxr-xr-x>';
    }
    const raw: string = args[0].trim();
    const symMap: string[] = ['---', '--x', '-w-', '-wx', 'r--', 'r-x', 'rw-', 'rwx'];
    if (/^[0-7]{3}$/.test(raw)) {
      const u: number = parseInt(raw.charAt(0), 10);
      const g: number = parseInt(raw.charAt(1), 10);
      const o: number = parseInt(raw.charAt(2), 10);
      return `八进制: ${raw}\n符号位: ${symMap[u]}${symMap[g]}${symMap[o]}`;
    }
    if (/^[rwx-]{9}$/.test(raw)) {
      let oct: string = '';
      for (let i = 0; i < 9; i += 3) {
        const d: number = (raw.charAt(i) === 'r' ? 4 : 0) + (raw.charAt(i + 1) === 'w' ? 2 : 0) + (raw.charAt(i + 2) === 'x' ? 1 : 0);
        oct += `${d}`;
      }
      return `符号位: ${raw}\n八进制: ${oct}`;
    }
    return '格式支持 3 位八进制 (如 755) 或 9 位符号权限 (如 rwxr-xr-x)';
  }

  private runCronCliCommand(args: string[]): string {
    const expr: string = args.join(' ').trim();
    const parts: string[] = expr.split(/\s+/);
    if (parts.length !== 5) {
      return '用法: cron "<分> <时> <日> <月> <周>"  (例: cron "0 3 * * *")';
    }
    return `表达式: ${parts.join(' ')}\n含义  : 分(${parts[0]}) · 时(${parts[1]}) · 日(${parts[2]}) · 月(${parts[3]}) · 周(${parts[4]})`;
  }

  private runBase64Command(args: string[], stdinText: string): string {
    let decode: boolean = false;
    const textParts: string[] = [];
    for (let i = 0; i < args.length; i++) {
      if (args[i] === '-d' || args[i] === '--decode') {
        decode = true;
      } else {
        textParts.push(args[i]);
      }
    }
    const input: string = textParts.length > 0 ? textParts.join(' ') : stdinText;
    if (input === '') {
      return '用法: base64 [-d] <text>';
    }
    return decode ? fromBase64(input) : toBase64(input);
  }

  private async runHashCommand(args: string[], stdinText: string): Promise<string> {
    if (args.length === 0) {
      return '用法: hash <md5|sha1|sha256|sha512> <text>';
    }
    const algRaw: string = args[0].toUpperCase();
    let alg: string = 'SHA256';
    let textStart: number = 1;
    if (algRaw === 'MD5' || algRaw === 'SHA1' || algRaw === 'SHA256' || algRaw === 'SHA512') {
      alg = algRaw;
    } else {
      textStart = 0;
    }
    const text: string = args.length > textStart ? args.slice(textStart).join(' ') : stdinText;
    if (text === '') {
      return '请提供要计算哈希的内容';
    }
    try {
      const md: cryptoFramework.Md = cryptoFramework.createMd(alg);
      await md.update({ data: stringToUtf8Bytes(text) });
      const digest: cryptoFramework.DataBlob = await md.digest();
      let hex: string = '';
      for (let i = 0; i < digest.data.length; i++) {
        hex += digest.data[i].toString(16).padStart(2, '0');
      }
      return `${alg}: ${hex}`;
    } catch (err) {
      return `哈希计算失败: ${formatErrorMessage(err, alg)}`;
    }
  }

  private generateUuid(): string {
    const bytes: Uint8Array = new Uint8Array(16);
    try {
      const rand: cryptoFramework.Random = cryptoFramework.createRandom();
      const blob: cryptoFramework.DataBlob = rand.generateRandomSync(16);
      for (let i = 0; i < 16 && i < blob.data.length; i++) {
        bytes[i] = blob.data[i];
      }
    } catch (_err) {
      for (let i = 0; i < 16; i++) {
        bytes[i] = Math.floor(Math.random() * 256);
      }
    }
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    let out: string = '';
    for (let i = 0; i < 16; i++) {
      if (i === 4 || i === 6 || i === 8 || i === 10) {
        out += '-';
      }
      out += bytes[i].toString(16).padStart(2, '0');
    }
    return out;
  }

  private async runHostsCommand(): Promise<string> {
    const list: HostItem[] = await HostDao.queryPage('全部', 0, 100);
    if (list.length === 0) {
      return '数据库暂无主机配置';
    }
    const lines: string[] = ['ID   MODE     NAME                         TARGET'];
    for (let i = 0; i < list.length; i++) {
      const h: HostItem = list[i];
      const idCol: string = `${h.id}`.padEnd(4, ' ');
      const modeCol: string = h.mode.toUpperCase().padEnd(8, ' ');
      const targetStr: string = h.mode === 'local' ? 'localhost' : `${h.username}@${h.host}:${h.port}`;
      lines.push(`${idCol} ${modeCol} ${h.name.padEnd(28, ' ')} ${targetStr}`);
    }
    return lines.join('\n');
  }

  private async runSshProbeCommand(args: string[]): Promise<string> {
    if (args.length === 0) {
      return '用法: probe <hostId | 主机名关键词>  (输入 hosts 查看列表)';
    }
    const q: string = args.join(' ').trim();
    const list: HostItem[] = await HostDao.queryPage('全部', 0, 100);
    let target: HostItem | null = null;
    for (let i = 0; i < list.length; i++) {
      if (`${list[i].id}` === q || list[i].name.toLowerCase().includes(q.toLowerCase()) || list[i].host === q) {
        target = list[i];
        break;
      }
    }
    if (target === null) {
      return `未匹配到主机 "${q}"，输入 hosts 查看保存的主机列表`;
    }
    if (target.mode !== 'ssh') {
      return `[${target.name}] 模式为 ${target.mode}，无需 SSH 远程探测`;
    }
    const res: NativeProbeResult = await NativeSshTransport.probeHost(target);
    return res.ok
      ? `${ANSI_GREEN}SSH Probe OK${ANSI_RESET} ${target.name} (${res.latencyMs} ms)\nFingerprint: ${res.fingerprint}\n${res.message}`
      : `${ANSI_RED}SSH Probe FAIL${ANSI_RESET} ${target.name}: ${res.message}`;
  }

  private runKnownHostsCommand(args: string[]): string {
    const sub: string = args.length > 0 ? args[0].toLowerCase() : 'list';
    const path: string = PrefsHelper.getInstance().getKnownHostsPath();
    if (sub === 'clear') {
      const ok: boolean = NativeSshTransport.clearKnownHosts();
      return ok ? '已清空 OpsPocket known_hosts 指纹记录' : '暂无 known_hosts 记录';
    }
    if (sub === 'rm' && args.length >= 2) {
      const p: number = args.length >= 3 && /^\d+$/.test(args[2]) ? parseInt(args[2], 10) : 22;
      const removed: boolean = NativeSshTransport.removeKnownHost(args[1], p);
      return removed ? `已移除 [${args[1]}]:${p} 指纹记录` : `未找到 [${args[1]}]:${p} 记录`;
    }
    if (path === '' || !fileIo.accessSync(path)) {
      return '暂无 known_hosts 记录';
    }
    try {
      const content: string = fileIo.readTextSync(path).trim();
      return content === '' ? 'known_hosts 为空' : content;
    } catch (err) {
      return `读取 known_hosts 失败: ${formatErrorMessage(err, 'IO error')}`;
    }
  }

  private buildHelpText(topic: string): string {
    if (topic === 'net' || topic === 'network') {
      return [
        `${ANSI_CYAN}=== 网络诊断命令 ===${ANSI_RESET}`,
        '  ping [-c N] [-p port] <host>    真实 ICMP/TCP 回退连通测试 (Ctrl+C 中断)',
        '  tcping <host> [port] [-c N]     指定端口 TCP 三次握手测延迟',
        '  dns <domain> [A|AAAA|ALL]       真实 DNS 查询（含 dig / nslookup 别名）',
        '  scan <host> [top|22,80|8000-8020]  并发 TCP 端口扫描与 Banner 探测',
        '  curl [-I|-i|-v] [-X METHOD] [-d body] [-o file] <url>  HTTP 请求调试 (-v 含阶段耗时)',
        '  tls <host[:port]>               查看对端 TLS 版本、套件与 OpenSSL X.509 证书',
        '  ifconfig [-a]                   查看网卡与 HarmonyOS 活跃网络/网关/DNS',
        '  netcheck                        一键全链路网络体检'
      ].join('\n');
    }
    return [
      `${ANSI_CYAN}=== OpsPocket Local 终端命令速查 ===${ANSI_RESET}`,
      `${ANSI_GREEN}网络诊断${ANSI_RESET} : ping, tcping, dns/dig/nslookup, scan/nc, curl/http, tls/ssl, ifconfig/ip, netcheck`,
      `${ANSI_GREEN}设备与运维${ANSI_RESET}: sysinfo, uname, df, date, ts, cidr, chmod, cron, base64, hash, uuid`,
      `${ANSI_GREEN}资产联动${ANSI_RESET} : hosts, probe <主机名/ID>, known_hosts [list|rm|clear]`,
      `${ANSI_GREEN}本地文件${ANSI_RESET} : pwd, cd, ls, cat, head, tail, grep, wc, sort, uniq, mkdir, touch, rm, cp, mv, stat, find, echo`,
      `${ANSI_GRAY}支持 && / ; 串联、| 管道（如 scan 127.0.0.1 | grep OPEN）与 > / >> 重定向；Tab 补全，^C 中断任务${ANSI_RESET}`
    ].join('\n');
  }

  // ===== SftpPage / Local File Browser Integration =====

  async listDir(_host: HostItem, path: string): Promise<RemoteFileItem[]> {
    const clean: string = normalizeSandboxPath('/', path);
    const diskDir: string = this.toDiskPath(clean);
    if (diskDir === '' || !fileIo.accessSync(diskDir)) {
      return [];
    }
    const names: string[] = fileIo.listFileSync(diskDir);
    const items: RemoteFileItem[] = [];
    for (let i = 0; i < names.length; i++) {
      const name: string = names[i];
      const childSandbox: string = clean === '/' ? `/${name}` : `${clean}/${name}`;
      const childDisk: string = `${diskDir}/${name}`;
      try {
        const st: fileIo.Stat = fileIo.statSync(childDisk);
        const isDir: boolean = st.isDirectory();
        items.push({
          name: name,
          path: childSandbox,
          isDir: isDir,
          size: isDir ? 0 : st.size,
          permissions: this.formatModePerms(st.mode, isDir),
          modifiedAt: st.mtime * 1000,
          content: ''
        });
      } catch (_err) {
        // Skip unreadable entry
      }
    }
    return items;
  }

  async readFile(_host: HostItem, path: string): Promise<SftpReadResult> {
    const clean: string = normalizeSandboxPath('/', path);
    const diskPath: string = this.toDiskPath(clean);
    try {
      const st: fileIo.Stat = fileIo.statSync(diskPath);
      if (st.isDirectory()) {
        return { ok: false, content: '', error: '目标为目录，无法按文本打开' };
      }
      if (st.size > MAX_LOCAL_TEXT_BYTES) {
        return { ok: false, content: '', error: '文件超过 512KB 文本预览限制，请使用「导出」查看' };
      }
      if (this.isDiskFileBinary(diskPath)) {
        return { ok: false, content: '', error: '检测到二进制文件，暂不支持在线文本编辑，请使用「导出」查看' };
      }
      return { ok: true, content: fileIo.readTextSync(diskPath), error: '' };
    } catch (err) {
      return { ok: false, content: '', error: formatErrorMessage(err, '读取本地文件失败') };
    }
  }

  async writeFile(_host: HostItem, path: string, content: string): Promise<SftpActionResult> {
    const err: string = this.writeSandboxText(path, content, false);
    return { ok: err === '', error: err };
  }

  async makeDir(_host: HostItem, path: string): Promise<SftpActionResult> {
    const diskPath: string = this.toDiskPath(path);
    try {
      fileIo.mkdirSync(diskPath, true);
      return { ok: true, error: '' };
    } catch (err) {
      return { ok: false, error: formatErrorMessage(err, '创建目录失败') };
    }
  }

  async renamePath(_host: HostItem, oldPath: string, newPath: string): Promise<SftpActionResult> {
    try {
      fileIo.renameSync(this.toDiskPath(oldPath), this.toDiskPath(newPath));
      return { ok: true, error: '' };
    } catch (err) {
      return { ok: false, error: formatErrorMessage(err, '重命名失败') };
    }
  }

  async chmodPath(_host: HostItem, _path: string, _octalMode: string): Promise<SftpActionResult> {
    return { ok: false, error: '应用沙箱目录由系统托管权限，不支持 chmod 修改' };
  }

  async deletePath(_host: HostItem, targetPath: string): Promise<SftpActionResult> {
    const clean: string = normalizeSandboxPath('/', targetPath);
    if (clean === '/') {
      return { ok: false, error: '禁止删除本地工作区根目录' };
    }
    try {
      this.deleteDiskRecursive(this.toDiskPath(clean));
      return { ok: true, error: '' };
    } catch (err) {
      return { ok: false, error: formatErrorMessage(err, '删除失败') };
    }
  }

  importFromFd(srcFd: number, sandboxTargetPath: string): number {
    const diskPath: string = this.toDiskPath(sandboxTargetPath);
    const outFile: fileIo.File = fileIo.openSync(diskPath, fileIo.OpenMode.CREATE | fileIo.OpenMode.WRITE_ONLY | fileIo.OpenMode.TRUNC);
    let total: number = 0;
    try {
      const buf: ArrayBuffer = new ArrayBuffer(32768);
      while (true) {
        const n: number = fileIo.readSync(srcFd, buf);
        if (n <= 0) {
          break;
        }
        const chunk: ArrayBuffer = n < buf.byteLength ? buf.slice(0, n) : buf;
        fileIo.writeSync(outFile.fd, chunk);
        total += n;
      }
    } finally {
      fileIo.closeSync(outFile);
    }
    return total;
  }

  exportToFd(sandboxSourcePath: string, dstFd: number): number {
    const diskPath: string = this.toDiskPath(sandboxSourcePath);
    const inFile: fileIo.File = fileIo.openSync(diskPath, fileIo.OpenMode.READ_ONLY);
    let total: number = 0;
    try {
      const buf: ArrayBuffer = new ArrayBuffer(32768);
      while (true) {
        const n: number = fileIo.readSync(inFile.fd, buf);
        if (n <= 0) {
          break;
        }
        const chunk: ArrayBuffer = n < buf.byteLength ? buf.slice(0, n) : buf;
        fileIo.writeSync(dstFd, chunk);
        total += n;
      }
    } finally {
      fileIo.closeSync(inFile);
    }
    return total;
  }
}
