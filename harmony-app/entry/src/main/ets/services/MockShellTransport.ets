import { HostItem } from '../model/HostModel';
import { RemoteFileItem, SftpActionResult, SftpReadResult } from '../model/SftpModel';
import { ITerminalTransport, TransportCallbacks } from './ITerminalTransport';
import { delayMs } from '../common/Utils';

interface SandboxState {
  files: Map<string, RemoteFileItem>;
  nginxHealthy: boolean;
}

export class MockShellTransport implements ITerminalTransport {
  private static sandboxes: Map<number, SandboxState> = new Map<number, SandboxState>();
  private connected: boolean = false;
  private cwd: string = '/var/log';
  private host: HostItem | null = null;
  private callbacks: TransportCallbacks | null = null;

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

    for (let i = 0; i < entries.length; i++) {
      files.set(entries[i].path, entries[i]);
    }
    const created: SandboxState = {
      files: files,
      nginxHealthy: false
    };
    MockShellTransport.sandboxes.set(host.id, created);
    return created;
  }

  async connect(host: HostItem, callbacks: TransportCallbacks): Promise<void> {
    this.host = host;
    this.callbacks = callbacks;
    this.cwd = '/var/log';
    MockShellTransport.getOrCreateState(host);
    await delayMs(250);
    this.connected = true;
    callbacks.onStatusChange(true, '本地仿真沙箱已就绪');
    callbacks.onOutput(
      `[OpsPocket Sandbox] Connected to ${host.name} (${host.username}@${host.host})\n` +
      `Tip: 输入 help 查看支持的仿真指令，或点击底部「AI 副驾驶」用自然语言生成/诊断命令。\n`
    );
  }

  async disconnect(): Promise<void> {
    this.connected = false;
    if (this.callbacks !== null) {
      this.callbacks.onStatusChange(false, '已断开');
    }
  }

  isConnected(): boolean {
    return this.connected;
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

  async sendCommand(cmd: string): Promise<void> {
    if (this.host === null || this.callbacks === null) {
      return;
    }
    const trimmed: string = cmd.trim();
    if (trimmed === '') {
      return;
    }
    const state: SandboxState = MockShellTransport.getOrCreateState(this.host);
    await delayMs(120);

    const parts: string[] = trimmed.split(/\s+/);
    const bin: string = parts[0];
    const arg1: string = parts.length > 1 ? parts[1] : '';
    let out: string = '';

    if (bin === 'help') {
      out =
        '内置仿真命令: help, pwd, ls, ls -la, cd <dir>, cat <file>, mkdir <dir>, touch <file>, rm <file>, grep <kw> <file>, df -h, free -m, ps aux, docker ps, systemctl status nginx, systemctl restart nginx, uptime, whoami, clear';
    } else if (bin === 'pwd') {
      out = this.cwd;
    } else if (bin === 'whoami') {
      out = this.host.username;
    } else if (bin === 'uptime') {
      out = '02:58:12 up 14 days,  5:42,  1 user,  load average: 1.85, 1.42, 0.96';
    } else if (bin === 'ls') {
      let targetDir: string = this.cwd;
      const showLong: boolean = trimmed.includes('-l');
      for (let i = 1; i < parts.length; i++) {
        if (!parts[i].startsWith('-')) {
          targetDir = this.normalizePath(parts[i]);
          break;
        }
      }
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
    } else if (bin === 'cd') {
      const target: string = this.normalizePath(arg1 === '' ? '/home' : arg1);
      const entry: RemoteFileItem | undefined = state.files.get(target);
      if (target === '/' || (entry !== undefined && entry.isDir)) {
        this.cwd = target;
        out = `cwd -> ${this.cwd}`;
      } else {
        out = `bash: cd: ${arg1}: No such directory`;
      }
    } else if (bin === 'cat') {
      if (arg1 === '') {
        out = 'cat: missing file operand';
      } else {
        const target: string = this.normalizePath(arg1);
        const res: SftpReadResult = await this.readFile(this.host, target);
        out = res.ok ? res.content : `cat: ${arg1}: ${res.error}`;
      }
    } else if (bin === 'mkdir') {
      if (arg1 === '') {
        out = 'mkdir: missing operand';
      } else {
        const target: string = this.normalizePath(arg1);
        const res: SftpActionResult = await this.makeDir(this.host, target);
        out = res.ok ? `created directory ${target}` : `mkdir: ${res.error}`;
      }
    } else if (bin === 'touch') {
      if (arg1 === '') {
        out = 'touch: missing file operand';
      } else {
        const target: string = this.normalizePath(arg1);
        const res: SftpActionResult = await this.writeFile(this.host, target, '');
        out = res.ok ? `touched ${target}` : `touch: ${res.error}`;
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
        out = 'rm: missing operand';
      } else {
        const target: string = this.normalizePath(rawTarget);
        const res: SftpActionResult = await this.deletePath(this.host, target);
        out = res.ok ? `removed ${target}` : `rm: ${res.error}`;
      }
    } else if (bin === 'grep') {
      if (parts.length < 3) {
        out = 'Usage: grep <keyword> <file>';
      } else {
        const kw: string = parts[1];
        const target: string = this.normalizePath(parts[2]);
        const res: SftpReadResult = await this.readFile(this.host, target);
        if (!res.ok) {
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
        'ops       2084  0.8  1.4 312040 58120 node /srv/api/server.js';
    } else if (bin === 'docker') {
      out =
        'CONTAINER ID   IMAGE              STATUS                    PORTS                    NAMES\n' +
        'a3f92c18d012   redis:7-alpine     Up 6 days                 0.0.0.0:6379->6379/tcp   ops-redis\n' +
        '9b18e44c2f71   mysql:8.0          Up 6 days                 0.0.0.0:3306->3306/tcp   ops-mysql';
    } else if (trimmed === 'systemctl status nginx') {
      if (state.nginxHealthy) {
        out =
          '● nginx.service - A high performance web server\n' +
          '   Loaded: loaded (/lib/systemd/system/nginx.service; enabled)\n' +
          '   Active: active (running) since Mon 2026-11-30 02:59:10 CST';
      } else {
        out =
          '× nginx.service - A high performance web server\n' +
          '   Loaded: loaded (/lib/systemd/system/nginx.service; enabled)\n' +
          '   Active: failed (Result: exit-code)\n' +
          '  Process: ExecStart=/usr/sbin/nginx (code=exited, status=1/FAILURE) - upstream 502 / disk full';
      }
    } else if (trimmed === 'systemctl restart nginx' || trimmed === 'nginx -t && systemctl reload nginx') {
      state.nginxHealthy = true;
      out = '[OK] nginx configuration test is successful.\n[OK] nginx.service restarted -> active (running).';
    } else if (bin === 'echo') {
      out = trimmed.length > 5 ? trimmed.substring(5) : '';
    } else {
      out = `[sandbox] executed: ${trimmed}\n(提示: 本节点为本地离线沙箱，输入 help 查看内置可交互命令；配置 ssh-bridge 后可连真实 Linux)`;
    }

    this.callbacks.onOutput(`${out}\n`);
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
    const existing: RemoteFileItem | undefined = state.files.get(path);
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
    if (state.files.has(path)) {
      return { ok: false, error: '路径已存在' };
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

  async deletePath(host: HostItem, path: string): Promise<SftpActionResult> {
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
