import { HostItem } from '../model/HostModel';
import { RemoteFileItem, SftpActionResult, SftpReadResult } from '../model/SftpModel';
import { ITerminalTransport, TransportCallbacks } from './ITerminalTransport';
import { delayMs } from '../common/Utils';

interface SandboxState {
  files: Map<string, RemoteFileItem>;
  nginxHealthy: boolean;
  isGpuNode: boolean;
  gpuStalePidAlive: boolean;
  trainerRunning: boolean;
}

interface CommandExecResult {
  ok: boolean;
  output: string;
}

export class MockShellTransport implements ITerminalTransport {
  private static sandboxes: Map<number, SandboxState> = new Map<number, SandboxState>();
  private connected: boolean = false;
  private cwd: string = '/var/log';
  private host: HostItem | null = null;
  private callbacks: TransportCallbacks | null = null;

  static clearSandboxes(): void {
    MockShellTransport.sandboxes.clear();
  }

  static resetSandboxHost(hostId: number): void {
    MockShellTransport.sandboxes.delete(hostId);
  }

  private static getOrCreateState(host: HostItem): SandboxState {
    const existing: SandboxState | undefined = MockShellTransport.sandboxes.get(host.id);
    if (existing !== undefined) {
      return existing;
    }
    const files: Map<string, RemoteFileItem> = new Map<string, RemoteFileItem>();
    const now: number = Date.now();
    const isGpu: boolean = host.name.toLowerCase().includes('gpu');

    const entries: RemoteFileItem[] = [
      {
        name: 'etc',
        path: '/etc',
        isDir: true,
        size: 4096,
        permissions: 'drwxr-xr-x',
        modifiedAt: now - 86400000,
        content: ''
      },
      {
        name: 'nginx',
        path: '/etc/nginx',
        isDir: true,
        size: 4096,
        permissions: 'drwxr-xr-x',
        modifiedAt: now - 86400000,
        content: ''
      },
      {
        name: 'nginx.conf',
        path: '/etc/nginx/nginx.conf',
        isDir: false,
        size: 512,
        permissions: '-rw-r--r--',
        modifiedAt: now - 3600000,
        content:
          'worker_processes auto;\nevents {\n  worker_connections 1024;\n}\nhttp {\n  upstream backend {\n    server 127.0.0.1:8080;\n  }\n  server {\n    listen 80;\n    location /api/ {\n      proxy_pass http://backend;\n    }\n  }\n}\n'
      },
      {
        name: 'var',
        path: '/var',
        isDir: true,
        size: 4096,
        permissions: 'drwxr-xr-x',
        modifiedAt: now - 86400000,
        content: ''
      },
      {
        name: 'log',
        path: '/var/log',
        isDir: true,
        size: 4096,
        permissions: 'drwxr-xr-x',
        modifiedAt: now - 3600000,
        content: ''
      },
      {
        name: 'nginx',
        path: '/var/log/nginx',
        isDir: true,
        size: 4096,
        permissions: 'drwxr-xr-x',
        modifiedAt: now - 3600000,
        content: ''
      },
      {
        name: 'error.log',
        path: '/var/log/nginx/error.log',
        isDir: false,
        size: 1840,
        permissions: '-rw-r--r--',
        modifiedAt: now - 120000,
        content: isGpu
          ? '[ERROR] CUDA out of memory: Tried to allocate 2.40 GiB on GPU 0\n[WARN] worker container ops-trainer exited with code 137'
          : '2026/11/30 02:18:04 [error] 1042#1042: *88 connect() failed (111: Connection refused) while connecting to upstream, client: 10.0.2.2, server: _, request: "GET /api/health HTTP/1.1", upstream: "http://127.0.0.1:8080/api/health"\n2026/11/30 02:18:09 [crit] No space left on device while writing buffered response'
      },
      {
        name: 'huge-access.log',
        path: '/var/log/huge-access.log',
        isDir: false,
        size: 419430400,
        permissions: '-rw-r--r--',
        modifiedAt: now - 60000,
        content: '# Simulated oversized log file (400MB)\n# Delete this file or truncate it to free /dev/vda1 space.\n10.0.2.2 - - "GET /api/v1/metrics HTTP/1.1" 502 157\n'
      },
      {
        name: 'home',
        path: '/home',
        isDir: true,
        size: 4096,
        permissions: 'drwxr-xr-x',
        modifiedAt: now - 86400000,
        content: ''
      },
      {
        name: 'deploy.sh',
        path: '/home/deploy.sh',
        isDir: false,
        size: 256,
        permissions: '-rwxr-xr-x',
        modifiedAt: now - 7200000,
        content: '#!/bin/bash\nset -e\necho "Checking service health..."\nnginx -t && systemctl restart nginx\n'
      }
    ];

    if (isGpu) {
      entries.push({
        name: 'trainer.log',
        path: '/var/log/trainer.log',
        isDir: false,
        size: 1420,
        permissions: '-rw-r--r--',
        modifiedAt: now - 90000,
        content:
          '[2026-11-30 14:10:02] WARN  Stale worker PID 4096 (python3 /srv/ai/train_llm.py --stale) holding 22600MiB VRAM on GPU 0\n' +
          '[2026-11-30 14:12:41] ERROR CUDA out of memory: Tried to allocate 2.40 GiB (GPU 0 total 24564MiB, 23840MiB allocated)\n' +
          '[2026-11-30 14:12:42] FATAL Container ops-trainer exited with code 137 (OOMKilled)\n' +
          '# Hint: kill -9 4096 && docker restart ops-trainer\n'
      });
    }

    for (let i = 0; i < entries.length; i++) {
      files.set(entries[i].path, entries[i]);
    }
    const created: SandboxState = {
      files: files,
      nginxHealthy: false,
      isGpuNode: isGpu,
      gpuStalePidAlive: isGpu,
      trainerRunning: false
    };
    MockShellTransport.sandboxes.set(host.id, created);
    return created;
  }

  async connect(host: HostItem, callbacks: TransportCallbacks): Promise<void> {
    this.host = host;
    this.callbacks = callbacks;
    this.cwd = '/var/log';
    const state: SandboxState = MockShellTransport.getOrCreateState(host);
    await delayMs(250);
    this.connected = true;
    callbacks.onStatusChange(true, '本地仿真沙箱已就绪');
    const scenarioHint: string = state.isGpuNode
      ? '故障演练：CUDA 显存满载 & 容器 ops-trainer Exited (137)，可运行 nvidia-smi、ps aux、docker ps 或 cat trainer.log。'
      : '故障演练：Nginx 502 & 根分区 98%，可运行 df -h、systemctl status nginx、cat nginx/error.log。';
    callbacks.onOutput(
      `[OpsPocket Sandbox] Connected to ${host.name} (${host.username}@${host.host})\n` +
      `${scenarioHint}\n` +
      `Tip: 输入 help 查看支持的仿真指令，或点击底部「AI▲/AI▼」副驾驶排查。\n`
    );
  }

  async disconnect(): Promise<void> {
    this.connected = false;
    if (this.callbacks !== null) {
      this.callbacks.onStatusChange(false, '已断开');
    }
  }

  async resize(_cols: number, _rows: number): Promise<void> {
    // Sandbox terminal adapts directly via layout width
  }

  isConnected(): boolean {
    return this.connected;
  }

  shouldEchoCommand(): boolean {
    return true;
  }

  getCwd(): string {
    return this.cwd;
  }

  private normalizePath(raw: string): string {
    let target: string = raw.trim();
    if (target === '' || target === '.') {
      return this.cwd;
    }
    if (!target.startsWith('/')) {
      target = this.cwd === '/' ? `/${target}` : `${this.cwd}/${target}`;
    }
    const parts: string[] = target.split('/');
    const stack: string[] = [];
    for (let i = 0; i < parts.length; i++) {
      const seg: string = parts[i];
      if (seg === '' || seg === '.') {
        continue;
      }
      if (seg === '..') {
        if (stack.length > 0) {
          stack.pop();
        }
      } else {
        stack.push(seg);
      }
    }
    return stack.length === 0 ? '/' : `/${stack.join('/')}`;
  }

  private getParentDir(path: string): string {
    if (path === '/') {
      return '/';
    }
    const idx: number = path.lastIndexOf('/');
    if (idx <= 0) {
      return '/';
    }
    return path.substring(0, idx);
  }

  private getBaseName(path: string): string {
    if (path === '/') {
      return '/';
    }
    const idx: number = path.lastIndexOf('/');
    return idx >= 0 ? path.substring(idx + 1) : path;
  }

  private formatOctalPerms(isDir: boolean, modeStr: string): string {
    const prefix: string = isDir ? 'd' : '-';
    let out: string = prefix;
    for (let i = 0; i < 3; i++) {
      const d: number = parseInt(modeStr.charAt(i), 10);
      out += (d & 4) !== 0 ? 'r' : '-';
      out += (d & 2) !== 0 ? 'w' : '-';
      out += (d & 1) !== 0 ? 'x' : '-';
    }
    return out;
  }

  async sendRaw(data: string): Promise<void> {
    if (this.callbacks === null) {
      return;
    }
    if (data === '\x03') {
      this.callbacks.onOutput('^C\n');
    }
  }

  async autocomplete(prefix: string): Promise<string> {
    const builtins: string[] = [
      'help', 'pwd', 'ls', 'cd', 'cat', 'mkdir', 'touch', 'rm', 'mv',
      'chmod', 'grep', 'head', 'tail', 'kill -9 4096', 'df -h', 'free -m', 'ps aux',
      'ss -tulpn', 'docker ps', 'docker restart ops-trainer', 'systemctl status nginx',
      'systemctl restart nginx', 'uname -a', 'ip addr', 'nvidia-smi', 'uptime', 'clear'
    ];
    const parts: string[] = prefix.split(/\s+/);
    const lastToken: string = parts.length > 0 ? parts[parts.length - 1] : '';
    if (parts.length <= 1) {
      for (let i = 0; i < builtins.length; i++) {
        if (builtins[i].startsWith(lastToken)) {
          return builtins[i];
        }
      }
      return prefix;
    }
    if (this.host !== null) {
      const dirItems: RemoteFileItem[] = await this.listDir(this.host, this.cwd);
      for (let i = 0; i < dirItems.length; i++) {
        if (dirItems[i].name.startsWith(lastToken)) {
          parts[parts.length - 1] = dirItems[i].name;
          return parts.join(' ');
        }
      }
    }
    return prefix;
  }

  async sendCommand(cmd: string): Promise<void> {
    if (this.host === null || this.callbacks === null) {
      return;
    }
    const chained: string[] = cmd.split('&&');
    for (let c = 0; c < chained.length; c++) {
      const sub: string = chained[c].trim();
      if (sub === '') {
        continue;
      }
      const ok: boolean = await this.executePipeline(sub);
      if (!ok) {
        break;
      }
    }
  }

  private async executePipeline(pipelineCmd: string): Promise<boolean> {
    if (this.host === null || this.callbacks === null) {
      return false;
    }
    const stages: string[] = pipelineCmd.split('|');
    let pipeInput: string | null = null;
    let lastOk: boolean = true;

    for (let i = 0; i < stages.length; i++) {
      const stage: string = stages[i].trim();
      if (stage === '') {
        continue;
      }
      const res: CommandExecResult = await this.executeSingleCommand(stage, pipeInput);
      lastOk = res.ok;
      pipeInput = res.output;
      if (!res.ok) {
        break;
      }
    }

    if (pipeInput !== null && pipeInput !== '') {
      this.callbacks.onOutput(`${pipeInput}\n`);
    }
    return lastOk;
  }

  private parseLineCountAndFile(parts: string[], defaultCount: number): string[] {
    let count: number = defaultCount;
    let fileArg: string = '';
    for (let i = 1; i < parts.length; i++) {
      const tok: string = parts[i];
      if (tok === '-n' && i + 1 < parts.length) {
        const parsed: number = parseInt(parts[i + 1], 10);
        if (!isNaN(parsed) && parsed > 0) {
          count = parsed;
        }
        i += 1;
      } else if (tok.startsWith('-n') && tok.length > 2) {
        const parsed: number = parseInt(tok.substring(2), 10);
        if (!isNaN(parsed) && parsed > 0) {
          count = parsed;
        }
      } else if (!tok.startsWith('-')) {
        fileArg = tok;
      }
    }
    return [`${count}`, fileArg];
  }

  private async executeSingleCommand(trimmed: string, pipeInput: string | null): Promise<CommandExecResult> {
    if (this.host === null || this.callbacks === null) {
      return { ok: false, output: '' };
    }
    const state: SandboxState = MockShellTransport.getOrCreateState(this.host);
    await delayMs(pipeInput !== null ? 20 : 90);

    const parts: string[] = trimmed.split(/\s+/);
    const bin: string = parts[0];
    const arg1: string = parts.length > 1 ? parts[1] : '';
    const arg2: string = parts.length > 2 ? parts[2] : '';
    let out: string = '';
    let ok: boolean = true;

    if (bin === 'clear') {
      return { ok: true, output: '' };
    } else if (bin === 'help') {
      out =
        '内置仿真命令: help, pwd, ls, ls -la, cd <dir>, cat <file>, head [-n N] <file>, tail [-n N] <file>, mkdir <dir>, touch <file>, mv <src> <dst>, chmod <755> <file>, rm <file>, grep <kw> [file], kill -9 <pid>, df -h, free -m, ps aux, ss -tulpn, docker ps, docker restart <name>, systemctl status nginx, systemctl restart nginx, uname -a, ip addr, nvidia-smi, uptime, whoami, clear (支持 && 与 | 管道)';
    } else if (bin === 'pwd') {
      out = this.cwd;
    } else if (bin === 'whoami') {
      out = this.host.username;
    } else if (bin === 'uname') {
      out = 'Linux opspocket-sandbox 6.8.0-45-generic #45-Ubuntu SMP x86_64 GNU/Linux';
    } else if (bin === 'ip') {
      out = `1: lo: <LOOPBACK,UP> inet 127.0.0.1/8\n2: eth0: <BROADCAST,MULTICAST,UP> inet ${this.host.host}/24`;
    } else if (bin === 'ss') {
      const port80Line: string = state.nginxHealthy ? 'LISTEN 0 511 0.0.0.0:80 0.0.0.0:* users:(("nginx",pid=1042,fd=6))\n' : '';
      out = `Netid State  Local Address:Port  Peer Address:Port\n${port80Line}LISTEN 0 128 0.0.0.0:22 0.0.0.0:* users:(("sshd",pid=811,fd=3))\nLISTEN 0 128 127.0.0.1:8080 0.0.0.0:* users:(("node",pid=2084,fd=18))`;
    } else if (bin === 'nvidia-smi') {
      if (state.isGpuNode) {
        const memLine: string = state.gpuStalePidAlive
          ? '| 97%   78C    P2   345W / 450W |  23840MiB / 24564MiB |     98%      Default |'
          : '| 12%   42C    P8    32W / 450W |   1240MiB / 24564MiB |      4%      Default |';
        const procLine: string = state.gpuStalePidAlive
          ? '|    0   N/A  N/A      4096      C   python3 /srv/ai/train_llm.py   22600MiB |'
          : (state.trainerRunning
            ? '|    0   N/A  N/A      5120      C   python3 /srv/ai/ops_trainer.py   980MiB |'
            : '|  No stale compute processes found                                           |');
        out =
          '+-----------------------------------------------------------------------------+\n' +
          '| NVIDIA-SMI 550.90.07   Driver Version: 550.90.07   CUDA Version: 12.4       |\n' +
          '| GPU  Name        Persistence-M | Bus-Id        Disp.A | Volatile Uncorr. ECC |\n' +
          '|   0  NVIDIA RTX 4090       Off | 00000000:01:00.0 Off |                  Off |\n' +
          `${memLine}\n` +
          '+-----------------------------------------------------------------------------+\n' +
          '| Processes:                                                                  |\n' +
          `${procLine}\n` +
          '+-----------------------------------------------------------------------------+';
      } else {
        out = '+-----------------------------------------------------------------------------+\n| NVIDIA-SMI 550.90.07   Driver Version: 550.90.07   CUDA Version: 12.4       |\n| GPU  Name        Persistence-M | Bus-Id        Disp.A | Volatile Uncorr. ECC |\n|   0  NVIDIA RTX 4090       Off | 00000000:01:00.0 Off |                  Off |\n| 38%   54C    P2   165W / 450W |  21840MiB / 24564MiB |     42%      Default |\n+-----------------------------------------------------------------------------+';
      }
    } else if (bin === 'uptime') {
      out = '14:18:12 up 14 days,  5:42,  1 user,  load average: 1.85, 1.42, 0.96';
    } else if (bin === 'ls') {
      let targetDir: string = this.cwd;
      const showLong: boolean = trimmed.includes('-l');
      for (let i = 1; i < parts.length; i++) {
        if (!parts[i].startsWith('-')) {
          targetDir = this.normalizePath(parts[i]);
          break;
        }
      }
      if (targetDir !== '/' && !state.files.has(targetDir)) {
        ok = false;
        out = `ls: cannot access '${targetDir}': No such file or directory`;
      } else {
        const items: RemoteFileItem[] = await this.listDir(this.host, targetDir);
        if (items.length === 0) {
          out = '(empty directory)';
        } else {
          const lines: string[] = [];
          for (let i = 0; i < items.length; i++) {
            const it: RemoteFileItem = items[i];
            lines.push(showLong ? `${it.permissions}  ${it.size}  ${it.name}${it.isDir ? '/' : ''}` : `${it.name}${it.isDir ? '/' : ''}`);
          }
          out = lines.join(showLong ? '\n' : '  ');
        }
      }
    } else if (bin === 'cd') {
      const target: string = this.normalizePath(arg1 === '' ? '/home' : arg1);
      const entry: RemoteFileItem | undefined = state.files.get(target);
      if (target === '/' || (entry !== undefined && entry.isDir)) {
        this.cwd = target;
        out = `cwd -> ${this.cwd}`;
      } else {
        ok = false;
        out = `bash: cd: ${arg1}: No such directory`;
      }
    } else if (bin === 'cat' || bin === 'head' || bin === 'tail') {
      if (bin !== 'cat' && pipeInput !== null && parts.length <= 3 && !parts[parts.length - 1].startsWith('/') &&
        (parts.length === 1 || parts[1].startsWith('-') || /^\d+$/.test(parts[parts.length - 1]))) {
        const parsedArgs: string[] = this.parseLineCountAndFile(parts, 10);
        const lineCnt: number = parseInt(parsedArgs[0], 10);
        const rows: string[] = pipeInput.split('\n');
        out = bin === 'head' ? rows.slice(0, lineCnt).join('\n') : rows.slice(-lineCnt).join('\n');
      } else {
        const parsedArgs: string[] = bin === 'cat' ? ['0', arg1] : this.parseLineCountAndFile(parts, 10);
        const lineCnt: number = parseInt(parsedArgs[0], 10);
        const fileOperand: string = parsedArgs[1];
        if (fileOperand === '') {
          if (pipeInput !== null) {
            const rows: string[] = pipeInput.split('\n');
            out = bin === 'cat' ? pipeInput : (bin === 'head' ? rows.slice(0, lineCnt).join('\n') : rows.slice(-lineCnt).join('\n'));
          } else {
            ok = false;
            out = `${bin}: missing file operand`;
          }
        } else {
          const target: string = this.normalizePath(fileOperand);
          const res: SftpReadResult = await this.readFile(this.host, target);
          if (!res.ok) {
            ok = false;
            out = `${bin}: ${fileOperand}: ${res.error}`;
          } else if (bin === 'head') {
            out = res.content.split('\n').slice(0, lineCnt).join('\n');
          } else if (bin === 'tail') {
            out = res.content.split('\n').slice(-lineCnt).join('\n');
          } else {
            out = res.content;
          }
        }
      }
    } else if (bin === 'mkdir') {
      const targetArg: string = arg1 === '-p' ? arg2 : arg1;
      if (targetArg === '') {
        ok = false;
        out = 'mkdir: missing operand';
      } else {
        const target: string = this.normalizePath(targetArg);
        const res: SftpActionResult = await this.makeDir(this.host, target);
        ok = res.ok;
        out = res.ok ? `created directory ${target}` : `mkdir: ${res.error}`;
      }
    } else if (bin === 'touch') {
      if (arg1 === '') {
        ok = false;
        out = 'touch: missing file operand';
      } else {
        const target: string = this.normalizePath(arg1);
        const existing: RemoteFileItem | undefined = state.files.get(target);
        if (existing !== undefined) {
          state.files.set(target, {
            name: existing.name,
            path: existing.path,
            isDir: existing.isDir,
            size: existing.size,
            permissions: existing.permissions,
            modifiedAt: Date.now(),
            content: existing.content
          });
          out = `updated timestamp ${target}`;
        } else {
          const res: SftpActionResult = await this.writeFile(this.host, target, '');
          ok = res.ok;
          out = res.ok ? `touched ${target}` : `touch: ${res.error}`;
        }
      }
    } else if (bin === 'mv') {
      if (arg1 === '' || arg2 === '') {
        ok = false;
        out = 'Usage: mv <source> <dest>';
      } else {
        const src: string = this.normalizePath(arg1);
        const dst: string = this.normalizePath(arg2);
        const res: SftpActionResult = await this.renamePath(this.host, src, dst);
        ok = res.ok;
        out = res.ok ? `renamed ${src} -> ${dst}` : `mv: ${res.error}`;
      }
    } else if (bin === 'chmod') {
      if (arg1 === '' || arg2 === '') {
        ok = false;
        out = 'Usage: chmod <755> <path>';
      } else {
        const target: string = this.normalizePath(arg2);
        const res: SftpActionResult = await this.chmodPath(this.host, target, arg1);
        ok = res.ok;
        out = res.ok ? `mode of ${target} changed to ${arg1}` : `chmod: ${res.error}`;
      }
    } else if (bin === 'rm') {
      let rawTarget: string = '';
      for (let i = 1; i < parts.length; i++) {
        if (!parts[i].startsWith('-')) {
          rawTarget = parts[i];
          break;
        }
      }
      if (rawTarget === '') {
        ok = false;
        out = 'rm: missing operand';
      } else {
        const target: string = this.normalizePath(rawTarget);
        const res: SftpActionResult = await this.deletePath(this.host, target);
        ok = res.ok;
        out = res.ok ? `removed ${target}` : `rm: ${res.error}`;
      }
    } else if (bin === 'grep') {
      const nonFlagArgs: string[] = [];
      for (let i = 1; i < parts.length; i++) {
        if (!parts[i].startsWith('-')) {
          nonFlagArgs.push(parts[i]);
        }
      }
      if (nonFlagArgs.length === 0) {
        ok = false;
        out = 'Usage: grep <keyword> [file]';
      } else if (nonFlagArgs.length === 1 && pipeInput !== null) {
        const kw: string = nonFlagArgs[0].toLowerCase();
        const rows: string[] = pipeInput.split('\n');
        const matched: string[] = [];
        for (let i = 0; i < rows.length; i++) {
          if (rows[i].toLowerCase().includes(kw)) {
            matched.push(rows[i]);
          }
        }
        out = matched.length > 0 ? matched.join('\n') : '(no matches)';
      } else if (nonFlagArgs.length < 2) {
        ok = false;
        out = 'Usage: grep <keyword> <file>';
      } else {
        const kw: string = nonFlagArgs[0];
        const target: string = this.normalizePath(nonFlagArgs[1]);
        const res: SftpReadResult = await this.readFile(this.host, target);
        if (!res.ok) {
          ok = false;
          out = `grep: ${res.error}`;
        } else {
          const matched: string[] = [];
          const rows: string[] = res.content.split('\n');
          for (let i = 0; i < rows.length; i++) {
            if (rows[i].toLowerCase().includes(kw.toLowerCase())) {
              matched.push(`${i + 1}: ${rows[i]}`);
            }
          }
          out = matched.length > 0 ? matched.join('\n') : '(no matches)';
        }
      }
    } else if (bin === 'wc' && arg1 === '-l' && pipeInput !== null) {
      const linesCount: number = pipeInput === '' ? 0 : pipeInput.split('\n').length;
      out = `${linesCount}`;
    } else if (bin === 'df') {
      const hugeExists: boolean = state.files.has('/var/log/huge-access.log');
      if (hugeExists) {
        out =
          'Filesystem      Size  Used Avail Use% Mounted on\n' +
          '/dev/vda1        40G   39G  1.0G  98% /\n' +
          'tmpfs           3.9G   12M  3.9G   1% /dev/shm';
      } else {
        out =
          'Filesystem      Size  Used Avail Use% Mounted on\n' +
          '/dev/vda1        40G   12G   28G  30% /\n' +
          'tmpfs           3.9G   12M  3.9G   1% /dev/shm';
      }
    } else if (bin === 'free') {
      out =
        '              total        used        free      shared  buff/cache   available\n' +
        'Mem:           7942        3410        1820          42        2712        4210\n' +
        'Swap:          2048           0        2048';
    } else if (bin === 'ps') {
      out =
        'USER       PID %CPU %MEM    VSZ   RSS COMMAND\n' +
        'root         1  0.0  0.1 168940 11240 /sbin/init\n' +
        (state.nginxHealthy ? 'www-data  1042  0.2  0.5  56210 21400 nginx: worker process\n' : '') +
        (state.isGpuNode && state.gpuStalePidAlive ? 'ai-lab    4096 98.4 62.0 24180400 18420100 python3 /srv/ai/train_llm.py --stale\n' : '') +
        (state.isGpuNode && state.trainerRunning ? 'ai-lab    5120 18.2 12.4 4812000 1980400 python3 /srv/ai/ops_trainer.py\n' : '') +
        'ops       2084  0.8  1.4 312040 58120 node /srv/api/server.js';
    } else if (bin === 'kill') {
      const targetPid: string = parts.length > 1 ? parts[parts.length - 1] : '';
      if (targetPid === '' || targetPid.startsWith('-')) {
        ok = false;
        out = 'Usage: kill [-9] <pid>';
      } else if (state.isGpuNode && targetPid === '4096') {
        if (state.gpuStalePidAlive) {
          state.gpuStalePidAlive = false;
          out = '[OK] Sent SIGKILL to PID 4096 -> GPU VRAM freed (22600MiB released).';
        } else {
          ok = false;
          out = 'bash: kill: (4096) - No such process (already terminated)';
        }
      } else {
        ok = false;
        out = `bash: kill: (${targetPid}) - No such process`;
      }
    } else if (bin === 'docker') {
      if (arg1 === 'restart' || arg1 === 'start') {
        const containerName: string = arg2;
        if (containerName === '') {
          ok = false;
          out = `Usage: docker ${arg1} <container>`;
        } else if (state.isGpuNode && containerName === 'ops-trainer') {
          if (state.gpuStalePidAlive) {
            ok = false;
            out =
              '[ERROR] Cannot start ops-trainer: GPU 0 VRAM critically full (23840MiB/24564MiB).\n' +
              'Hint: run `ps aux` or `nvidia-smi` to find stale PID 4096, then `kill -9 4096` first.';
          } else {
            state.trainerRunning = true;
            out = '[OK] ops-trainer restarted -> Up Less than a minute (GPU healthy)';
          }
        } else if (containerName === 'ops-redis' || containerName === 'ops-mysql') {
          out = `[OK] ${containerName} ${arg1}ed`;
        } else {
          ok = false;
          out = `Error response from daemon: No such container: ${containerName}`;
        }
      } else {
        const baseContainers: string =
          'CONTAINER ID   IMAGE              STATUS                      PORTS                    NAMES\n' +
          'a3f92c18d012   redis:7-alpine     Up 6 days                   0.0.0.0:6379->6379/tcp   ops-redis\n' +
          '9b18e44c2f71   mysql:8.0          Up 6 days                   0.0.0.0:3306->3306/tcp   ops-mysql';
        if (state.isGpuNode) {
          const trainerLine: string = state.trainerRunning
            ? '\nc418a902b7e1   pytorch:2.4-cuda12 Up Less than a minute         0.0.0.0:8888->8888/tcp   ops-trainer'
            : '\nc418a902b7e1   pytorch:2.4-cuda12 Exited (137) 4 minutes ago  OOMKilled                ops-trainer';
          out = `${baseContainers}${trainerLine}`;
        } else {
          out = baseContainers;
        }
      }
    } else if (trimmed === 'systemctl status nginx') {
      if (state.nginxHealthy) {
        out =
          '[OK] nginx.service - A high performance web server\n' +
          '   Loaded: loaded (/lib/systemd/system/nginx.service; enabled)\n' +
          '   Active: active (running) since Mon 2026-11-30 14:18:10 CST';
      } else {
        ok = false;
        out =
          '[ERROR] nginx.service - A high performance web server\n' +
          '   Loaded: loaded (/lib/systemd/system/nginx.service; enabled)\n' +
          '   Active: failed (Result: exit-code)\n' +
          '  Process: ExecStart=/usr/sbin/nginx (code=exited, status=1/FAILURE) - upstream 502 / disk full';
      }
    } else if (trimmed === 'systemctl restart nginx' || trimmed === 'systemctl reload nginx') {
      state.nginxHealthy = true;
      out = '[OK] nginx configuration test is successful.\n[OK] nginx.service restarted -> active (running).';
    } else if (bin === 'nginx' && arg1 === '-t') {
      out = '[OK] nginx: the configuration file /etc/nginx/nginx.conf syntax is ok';
    } else if (bin === 'echo') {
      out = trimmed.length > 5 ? trimmed.substring(5) : '';
    } else {
      out = `[sandbox] executed: ${trimmed}\n(提示: 本节点为本地离线沙箱，输入 help 查看内置可交互命令；新增「SSH 远程」主机即可连接真实 Linux 服务器)`;
    }

    return { ok: ok, output: out };
  }

  async listDir(host: HostItem, path: string): Promise<RemoteFileItem[]> {
    const state: SandboxState = MockShellTransport.getOrCreateState(host);
    const cleanPath: string = path.trim() === '' ? '/' : path.trim();
    const list: RemoteFileItem[] = [];
    state.files.forEach((item: RemoteFileItem) => {
      const parent: string = this.getParentDir(item.path);
      if (item.path !== cleanPath && parent === cleanPath) {
        list.push(item);
      }
    });
    list.sort((a: RemoteFileItem, b: RemoteFileItem) => {
      if (a.isDir !== b.isDir) {
        return a.isDir ? -1 : 1;
      }
      return a.name.localeCompare(b.name);
    });
    return list;
  }

  async readFile(host: HostItem, path: string): Promise<SftpReadResult> {
    const state: SandboxState = MockShellTransport.getOrCreateState(host);
    const item: RemoteFileItem | undefined = state.files.get(path);
    if (item === undefined) {
      return { ok: false, content: '', error: '文件不存在' };
    }
    if (item.isDir) {
      return { ok: false, content: '', error: '目标为目录，不可作为文本预览' };
    }
    return { ok: true, content: item.content, error: '' };
  }

  async writeFile(host: HostItem, path: string, content: string): Promise<SftpActionResult> {
    const state: SandboxState = MockShellTransport.getOrCreateState(host);
    const parent: string = this.getParentDir(path);
    const parentEntry: RemoteFileItem | undefined = state.files.get(parent);
    if (parent !== '/' && (parentEntry === undefined || !parentEntry.isDir)) {
      return { ok: false, error: `父目录不存在: ${parent}` };
    }
    const existing: RemoteFileItem | undefined = state.files.get(path);
    if (existing !== undefined && existing.isDir) {
      return { ok: false, error: '目标为目录，不可写入文件内容' };
    }
    const name: string = this.getBaseName(path);
    state.files.set(path, {
      name: name,
      path: path,
      isDir: false,
      size: content.length,
      permissions: existing !== undefined ? existing.permissions : '-rw-r--r--',
      modifiedAt: Date.now(),
      content: content
    });
    return { ok: true, error: '' };
  }

  async makeDir(host: HostItem, path: string): Promise<SftpActionResult> {
    const state: SandboxState = MockShellTransport.getOrCreateState(host);
    if (path === '/' || state.files.has(path)) {
      return { ok: false, error: '路径已存在' };
    }
    const parent: string = this.getParentDir(path);
    const parentEntry: RemoteFileItem | undefined = state.files.get(parent);
    if (parent !== '/' && (parentEntry === undefined || !parentEntry.isDir)) {
      return { ok: false, error: `父目录不存在: ${parent}` };
    }
    state.files.set(path, {
      name: this.getBaseName(path),
      path: path,
      isDir: true,
      size: 4096,
      permissions: 'drwxr-xr-x',
      modifiedAt: Date.now(),
      content: ''
    });
    return { ok: true, error: '' };
  }

  async renamePath(host: HostItem, oldPath: string, newPath: string): Promise<SftpActionResult> {
    const state: SandboxState = MockShellTransport.getOrCreateState(host);
    const oldItem: RemoteFileItem | undefined = state.files.get(oldPath);
    if (oldItem === undefined) {
      return { ok: false, error: '原路径不存在' };
    }
    if (state.files.has(newPath)) {
      return { ok: false, error: '目标名称已存在' };
    }
    const newName: string = this.getBaseName(newPath);
    state.files.delete(oldPath);
    state.files.set(newPath, {
      name: newName,
      path: newPath,
      isDir: oldItem.isDir,
      size: oldItem.size,
      permissions: oldItem.permissions,
      modifiedAt: Date.now(),
      content: oldItem.content
    });
    if (oldItem.isDir) {
      const prefix: string = `${oldPath}/`;
      const moves: RemoteFileItem[] = [];
      state.files.forEach((child: RemoteFileItem, k: string) => {
        if (k.startsWith(prefix)) {
          moves.push(child);
        }
      });
      for (let i = 0; i < moves.length; i++) {
        const ch: RemoteFileItem = moves[i];
        state.files.delete(ch.path);
        const movedPath: string = `${newPath}/${ch.path.substring(prefix.length)}`;
        state.files.set(movedPath, {
          name: ch.name,
          path: movedPath,
          isDir: ch.isDir,
          size: ch.size,
          permissions: ch.permissions,
          modifiedAt: ch.modifiedAt,
          content: ch.content
        });
      }
    }
    return { ok: true, error: '' };
  }

  async chmodPath(host: HostItem, path: string, octalMode: string): Promise<SftpActionResult> {
    const cleanMode: string = octalMode.trim();
    if (!/^[0-7]{3}$/.test(cleanMode)) {
      return { ok: false, error: '权限格式应为 3 位八进制数字（如 755）' };
    }
    const state: SandboxState = MockShellTransport.getOrCreateState(host);
    const existing: RemoteFileItem | undefined = state.files.get(path);
    if (existing === undefined) {
      return { ok: false, error: '目标不存在' };
    }
    state.files.set(path, {
      name: existing.name,
      path: existing.path,
      isDir: existing.isDir,
      size: existing.size,
      permissions: this.formatOctalPerms(existing.isDir, cleanMode),
      modifiedAt: Date.now(),
      content: existing.content
    });
    return { ok: true, error: '' };
  }

  async deletePath(host: HostItem, path: string): Promise<SftpActionResult> {
    if (path === '/') {
      return { ok: false, error: '拒绝删除根目录 /' };
    }
    const state: SandboxState = MockShellTransport.getOrCreateState(host);
    if (!state.files.has(path)) {
      return { ok: false, error: '目标不存在' };
    }
    const toRemove: string[] = [];
    state.files.forEach((_v: RemoteFileItem, k: string) => {
      if (k === path || k.startsWith(`${path}/`)) {
        toRemove.push(k);
      }
    });
    for (let i = 0; i < toRemove.length; i++) {
      state.files.delete(toRemove[i]);
    }
    return { ok: true, error: '' };
  }
}
