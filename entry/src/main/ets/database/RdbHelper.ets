import { relationalStore } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';

const STORE_CONFIG: relationalStore.StoreConfig = {
  name: 'OpsPocket.db',
  securityLevel: relationalStore.SecurityLevel.S1
};

const SQL_CREATE_HOST: string = `
CREATE TABLE IF NOT EXISTS host_item (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  name TEXT NOT NULL,
  mode TEXT NOT NULL,
  host TEXT NOT NULL,
  port INTEGER NOT NULL,
  username TEXT NOT NULL,
  password TEXT NOT NULL,
  auth_type TEXT NOT NULL DEFAULT 'password',
  private_key TEXT NOT NULL DEFAULT '',
  group_name TEXT NOT NULL,
  remark TEXT NOT NULL,
  is_pinned INTEGER NOT NULL,
  updated_at INTEGER NOT NULL
)`;

const SQL_CREATE_SNIPPET: string = `
CREATE TABLE IF NOT EXISTS snippet_bug_item (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  kind TEXT NOT NULL,
  title TEXT NOT NULL,
  category TEXT NOT NULL,
  command_text TEXT NOT NULL,
  note TEXT NOT NULL,
  status TEXT NOT NULL,
  is_favorite INTEGER NOT NULL,
  updated_at INTEGER NOT NULL
)`;

const SQL_CREATE_CHAT: string = `
CREATE TABLE IF NOT EXISTS chat_message (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  session_id TEXT NOT NULL,
  role TEXT NOT NULL,
  content TEXT NOT NULL,
  tool_calls_json TEXT NOT NULL,
  suggested_command TEXT NOT NULL,
  created_at INTEGER NOT NULL
)`;

const SQL_CREATE_TOOL_HISTORY: string = `
CREATE TABLE IF NOT EXISTS tool_history (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  tool_type TEXT NOT NULL,
  input_summary TEXT NOT NULL,
  output_summary TEXT NOT NULL,
  created_at INTEGER NOT NULL
)`;

interface ExportHostEntry {
  name: string;
  mode: string;
  host: string;
  port: number;
  username: string;
  authType: string;
  password: string;
  privateKey: string;
  groupName: string;
  remark: string;
}

interface ExportSnippetEntry {
  kind: string;
  title: string;
  category: string;
  commandText: string;
  note: string;
  status: string;
}

interface ExportTablesCount {
  host_item: number;
  snippet_bug_item: number;
  chat_message: number;
  tool_history: number;
}

interface ExportSummary {
  app: string;
  exportedAt: string;
  tables: ExportTablesCount;
  hosts: ExportHostEntry[];
  snippetsAndBugs: ExportSnippetEntry[];
}

interface ImportHostEntry {
  name?: string;
  mode?: string;
  host?: string;
  port?: number;
  username?: string;
  authType?: string;
  password?: string;
  privateKey?: string;
  groupName?: string;
  remark?: string;
}

interface ImportSnippetEntry {
  kind?: string;
  title?: string;
  category?: string;
  commandText?: string;
  note?: string;
  status?: string;
}

interface ImportBackupPayload {
  app?: string;
  hosts?: ImportHostEntry[];
  snippetsAndBugs?: ImportSnippetEntry[];
}

export class RdbHelper {
  private static instance: RdbHelper | null = null;
  private store: relationalStore.RdbStore | null = null;

  private constructor() {}

  static getInstance(): RdbHelper {
    if (RdbHelper.instance === null) {
      RdbHelper.instance = new RdbHelper();
    }
    return RdbHelper.instance;
  }

  async init(context: common.UIAbilityContext): Promise<void> {
    if (this.store !== null) {
      return;
    }
    this.store = await relationalStore.getRdbStore(context, STORE_CONFIG);
    await this.store.executeSql(SQL_CREATE_HOST);
    await this.ensureHostColumns();
    await this.store.executeSql(SQL_CREATE_SNIPPET);
    await this.store.executeSql(SQL_CREATE_CHAT);
    await this.store.executeSql(SQL_CREATE_TOOL_HISTORY);
    await this.seedIfEmpty();
  }

  private async ensureHostColumns(): Promise<void> {
    if (this.store === null) {
      return;
    }
    try {
      await this.store.executeSql("ALTER TABLE host_item ADD COLUMN auth_type TEXT NOT NULL DEFAULT 'password'");
    } catch (_e) {
      // Column already exists
    }
    try {
      await this.store.executeSql("ALTER TABLE host_item ADD COLUMN private_key TEXT NOT NULL DEFAULT ''");
    } catch (_e) {
      // Column already exists
    }
  }

  getStore(): relationalStore.RdbStore {
    if (this.store === null) {
      throw new Error('RdbStore has not been initialized');
    }
    return this.store;
  }

  async seedIfEmpty(): Promise<void> {
    const store: relationalStore.RdbStore = this.getStore();
    const rs: relationalStore.ResultSet = await store.querySql('SELECT COUNT(*) AS cnt FROM host_item');
    let hostCount: number = 0;
    try {
      if (rs.goToFirstRow()) {
        const idx: number = rs.getColumnIndex('cnt');
        hostCount = rs.getLong(idx >= 0 ? idx : 0);
      }
    } finally {
      rs.close();
    }
    if (hostCount === 0) {
      await this.insertSeedData();
    }
  }

  async resetToSeedData(): Promise<void> {
    const store: relationalStore.RdbStore = this.getStore();
    await store.executeSql('DELETE FROM host_item');
    await store.executeSql('DELETE FROM snippet_bug_item');
    await store.executeSql('DELETE FROM chat_message');
    await store.executeSql('DELETE FROM tool_history');
    await this.insertSeedData();
  }

  async exportAllToJson(): Promise<string> {
    const store: relationalStore.RdbStore = this.getStore();
    const hostsCount: number = await this.countTable(store, 'host_item');
    const snippetsCount: number = await this.countTable(store, 'snippet_bug_item');
    const chatsCount: number = await this.countTable(store, 'chat_message');
    const toolsCount: number = await this.countTable(store, 'tool_history');
    const hostsList: ExportHostEntry[] = [];
    const rsHosts: relationalStore.ResultSet = await store.querySql('SELECT * FROM host_item ORDER BY id ASC');
    try {
      while (rsHosts.goToNextRow()) {
        const rawPwd: string = rsHosts.getString(rsHosts.getColumnIndex('password'));
        const rawKey: string = rsHosts.getString(rsHosts.getColumnIndex('private_key'));
        hostsList.push({
          name: rsHosts.getString(rsHosts.getColumnIndex('name')),
          mode: rsHosts.getString(rsHosts.getColumnIndex('mode')),
          host: rsHosts.getString(rsHosts.getColumnIndex('host')),
          port: rsHosts.getLong(rsHosts.getColumnIndex('port')),
          username: rsHosts.getString(rsHosts.getColumnIndex('username')),
          authType: rsHosts.getString(rsHosts.getColumnIndex('auth_type')),
          password: rawPwd !== '' ? '***MASKED***' : '',
          privateKey: rawKey !== '' ? '***PRIVATE_KEY_MASKED***' : '',
          groupName: rsHosts.getString(rsHosts.getColumnIndex('group_name')),
          remark: rsHosts.getString(rsHosts.getColumnIndex('remark'))
        });
      }
    } finally {
      rsHosts.close();
    }

    const snippetsList: ExportSnippetEntry[] = [];
    const rsSnip: relationalStore.ResultSet = await store.querySql('SELECT * FROM snippet_bug_item ORDER BY id ASC');
    try {
      while (rsSnip.goToNextRow()) {
        snippetsList.push({
          kind: rsSnip.getString(rsSnip.getColumnIndex('kind')),
          title: rsSnip.getString(rsSnip.getColumnIndex('title')),
          category: rsSnip.getString(rsSnip.getColumnIndex('category')),
          commandText: rsSnip.getString(rsSnip.getColumnIndex('command_text')),
          note: rsSnip.getString(rsSnip.getColumnIndex('note')),
          status: rsSnip.getString(rsSnip.getColumnIndex('status'))
        });
      }
    } finally {
      rsSnip.close();
    }

    const tables: ExportTablesCount = {
      host_item: hostsCount,
      snippet_bug_item: snippetsCount,
      chat_message: chatsCount,
      tool_history: toolsCount
    };
    const payload: ExportSummary = {
      app: 'OpsPocket',
      exportedAt: new Date().toISOString(),
      tables: tables,
      hosts: hostsList,
      snippetsAndBugs: snippetsList
    };
    const summary: string = JSON.stringify(payload, null, 2);
    return summary;
  }

  async importFromJson(rawJson: string): Promise<string> {
    let parsed: ImportBackupPayload;
    try {
      parsed = JSON.parse(rawJson) as ImportBackupPayload;
    } catch (_err) {
      throw new Error('JSON 解析失败，请检查粘贴内容格式');
    }
    if (parsed === null || typeof parsed !== 'object') {
      throw new Error('备份内容必须为 JSON 对象');
    }
    const hasHostsArray: boolean = parsed.hosts !== undefined && Array.isArray(parsed.hosts);
    const hasSnippetsArray: boolean = parsed.snippetsAndBugs !== undefined && Array.isArray(parsed.snippetsAndBugs);
    if (!hasHostsArray && !hasSnippetsArray) {
      throw new Error('无效备份：未找到 hosts 或 snippetsAndBugs 数组');
    }

    const store: relationalStore.RdbStore = this.getStore();
    const existingHostKeys: Set<string> = new Set<string>();
    const rsHosts: relationalStore.ResultSet = await store.querySql('SELECT name, host, port FROM host_item');
    try {
      while (rsHosts.goToNextRow()) {
        const hName: string = rsHosts.getString(rsHosts.getColumnIndex('name'));
        const hAddr: string = rsHosts.getString(rsHosts.getColumnIndex('host'));
        const hPort: number = rsHosts.getLong(rsHosts.getColumnIndex('port'));
        existingHostKeys.add(`${hName}|${hAddr}|${hPort}`);
      }
    } finally {
      rsHosts.close();
    }

    const existingSnippetKeys: Set<string> = new Set<string>();
    const rsSnip: relationalStore.ResultSet = await store.querySql('SELECT kind, title FROM snippet_bug_item');
    try {
      while (rsSnip.goToNextRow()) {
        const sKind: string = rsSnip.getString(rsSnip.getColumnIndex('kind'));
        const sTitle: string = rsSnip.getString(rsSnip.getColumnIndex('title'));
        existingSnippetKeys.add(`${sKind}|${sTitle}`);
      }
    } finally {
      rsSnip.close();
    }

    let addedHosts: number = 0;
    let addedSnippets: number = 0;
    let skipped: number = 0;
    const now: number = Date.now();

    if (hasHostsArray && parsed.hosts !== undefined) {
      for (let i = 0; i < parsed.hosts.length; i++) {
        const item: ImportHostEntry = parsed.hosts[i];
        const name: string = typeof item.name === 'string' ? item.name.trim() : '';
        const hostAddr: string = typeof item.host === 'string' ? item.host.trim() : '';
        if (name === '' || hostAddr === '') {
          skipped += 1;
          continue;
        }
        const rawPort: number = typeof item.port === 'number' ? Math.floor(item.port) : 22;
        const port: number = rawPort > 0 && rawPort <= 65535 ? rawPort : 22;
        const dedupKey: string = `${name}|${hostAddr}|${port}`;
        if (existingHostKeys.has(dedupKey)) {
          skipped += 1;
          continue;
        }
        existingHostKeys.add(dedupKey);

        const mode: string = item.mode === 'sandbox' ? 'sandbox' : 'ssh';
        const authType: string = item.authType === 'key' ? 'key' : 'password';
        const rawPwd: string = typeof item.password === 'string' ? item.password : '';
        const password: string = rawPwd === '***MASKED***' ? '' : rawPwd;
        const rawKey: string = typeof item.privateKey === 'string' ? item.privateKey : '';
        const privateKey: string = rawKey === '***PRIVATE_KEY_MASKED***' ? '' : rawKey;
        const username: string = typeof item.username === 'string' && item.username.trim() !== ''
          ? item.username.trim()
          : 'root';
        const groupName: string = typeof item.groupName === 'string' && item.groupName.trim() !== ''
          ? item.groupName.trim()
          : (mode === 'sandbox' ? '仿真沙箱' : '云服务器');
        const remark: string = typeof item.remark === 'string' ? item.remark : '';

        const bucket: relationalStore.ValuesBucket = {
          'name': name,
          'mode': mode,
          'host': hostAddr,
          'port': port,
          'username': username,
          'password': password,
          'auth_type': authType,
          'private_key': privateKey,
          'group_name': groupName,
          'remark': remark,
          'is_pinned': 0,
          'updated_at': now
        };
        await store.insert('host_item', bucket);
        addedHosts += 1;
      }
    }

    if (hasSnippetsArray && parsed.snippetsAndBugs !== undefined) {
      for (let i = 0; i < parsed.snippetsAndBugs.length; i++) {
        const snip: ImportSnippetEntry = parsed.snippetsAndBugs[i];
        const title: string = typeof snip.title === 'string' ? snip.title.trim() : '';
        const commandText: string = typeof snip.commandText === 'string' ? snip.commandText.trim() : '';
        if (title === '' || commandText === '') {
          skipped += 1;
          continue;
        }
        const kind: string = snip.kind === 'bug' ? 'bug' : 'macro';
        const dedupKey: string = `${kind}|${title}`;
        if (existingSnippetKeys.has(dedupKey)) {
          skipped += 1;
          continue;
        }
        existingSnippetKeys.add(dedupKey);

        const category: string = typeof snip.category === 'string' && snip.category.trim() !== ''
          ? snip.category.trim()
          : 'Linux';
        const note: string = typeof snip.note === 'string' ? snip.note : '';
        const status: string = kind === 'bug' && snip.status === 'open' ? 'open' : 'resolved';

        const bucket: relationalStore.ValuesBucket = {
          'kind': kind,
          'title': title,
          'category': category,
          'command_text': commandText,
          'note': note,
          'status': status,
          'is_favorite': 0,
          'updated_at': now
        };
        await store.insert('snippet_bug_item', bucket);
        addedSnippets += 1;
      }
    }

    return `导入完成：新增主机 ${addedHosts} 台、指令/排错 ${addedSnippets} 条（跳过重复 ${skipped} 条）`;
  }

  private async countTable(store: relationalStore.RdbStore, table: string): Promise<number> {
    const rs: relationalStore.ResultSet = await store.querySql(`SELECT COUNT(*) AS cnt FROM ${table}`);
    let cnt: number = 0;
    try {
      if (rs.goToFirstRow()) {
        const idx: number = rs.getColumnIndex('cnt');
        cnt = rs.getLong(idx >= 0 ? idx : 0);
      }
    } finally {
      rs.close();
    }
    return cnt;
  }

  private async insertSeedData(): Promise<void> {
    const store: relationalStore.RdbStore = this.getStore();
    const now: number = Date.now();

    const hosts: relationalStore.ValuesBucket[] = [
      {
        'name': 'sandbox-web-01（故障演练机）',
        'mode': 'sandbox',
        'host': '127.0.0.1',
        'port': 22,
        'username': 'ops',
        'password': '',
        'group_name': '仿真沙箱',
        'remark': '内置 Nginx 502 与磁盘占用 98% 故障场景，可结合 SFTP 与 AI 诊断修复',
        'is_pinned': 1,
        'updated_at': now
      },
      {
        'name': 'sandbox-gpu-02（算力演练机）',
        'mode': 'sandbox',
        'host': '127.0.0.2',
        'port': 22,
        'username': 'ai-lab',
        'password': '',
        'group_name': '仿真沙箱',
        'remark': '模拟 Docker 容器异常退出与 CUDA 显存满载排查',
        'is_pinned': 1,
        'updated_at': now - 10000
      },
      {
        'name': 'aliyun-ecs-prod（SSH 示例）',
        'mode': 'ssh',
        'host': '192.168.1.100',
        'port': 22,
        'username': 'root',
        'password': '',
        'group_name': '云服务器',
        'remark': '配置真实 IP/密码并启动 ssh-bridge 后即可远程直连',
        'is_pinned': 0,
        'updated_at': now - 20000
      },
      {
        'name': 'lab-ubuntu-4090（实验室主机）',
        'mode': 'ssh',
        'host': '10.10.20.88',
        'port': 22,
        'username': 'ubuntu',
        'password': '',
        'group_name': '实验室',
        'remark': '校园内网深度学习训练节点',
        'is_pinned': 0,
        'updated_at': now - 30000
      },
      {
        'name': 'tencent-lighthouse-blog',
        'mode': 'ssh',
        'host': '192.168.10.21',
        'port': 22,
        'username': 'lighthouse',
        'password': '',
        'group_name': '云服务器',
        'remark': '个人博客与 Hexo 静态部署机',
        'is_pinned': 0,
        'updated_at': now - 40000
      },
      {
        'name': 'raspberrypi-home-nas',
        'mode': 'ssh',
        'host': '192.168.31.12',
        'port': 22,
        'username': 'pi',
        'password': '',
        'group_name': '实验室',
        'remark': '树莓派 5 家庭轻量化容器节点',
        'is_pinned': 0,
        'updated_at': now - 50000
      },
      {
        'name': 'wsl2-local-dev',
        'mode': 'ssh',
        'host': '10.0.2.2',
        'port': 2222,
        'username': 'dev',
        'password': '',
        'group_name': '实验室',
        'remark': '宿主机 WSL2 Ubuntu 24.04 开发环境',
        'is_pinned': 0,
        'updated_at': now - 60000
      },
      {
        'name': 'k8s-worker-node-01',
        'mode': 'ssh',
        'host': '172.16.0.15',
        'port': 22,
        'username': 'ops',
        'password': '',
        'group_name': '云服务器',
        'remark': '容器编排测试集群工作节点',
        'is_pinned': 0,
        'updated_at': now - 70000
      },
      {
        'name': 'mysql-master-db',
        'mode': 'ssh',
        'host': '172.16.0.33',
        'port': 22,
        'username': 'dba',
        'password': '',
        'group_name': '云服务器',
        'remark': '主数据库节点（3306 端口探针常用目标）',
        'is_pinned': 0,
        'updated_at': now - 80000
      },
      {
        'name': 'redis-cache-01',
        'mode': 'ssh',
        'host': '172.16.0.40',
        'port': 22,
        'username': 'ops',
        'password': '',
        'group_name': '云服务器',
        'remark': 'Redis 缓存节点（6379）',
        'is_pinned': 0,
        'updated_at': now - 90000
      }
    ];
    for (let i = 0; i < hosts.length; i++) {
      await store.insert('host_item', hosts[i]);
    }

    const snippets: relationalStore.ValuesBucket[] = [
      {
        'kind': 'macro',
        'title': '排查占用端口的进程',
        'category': 'Linux',
        'command_text': 'ss -tulpn | grep :8080',
        'note': '比 netstat 更快的现代 Linux Socket 排查命令，查看监听端口与 PID。',
        'status': 'resolved',
        'is_favorite': 1,
        'updated_at': now - 1000
      },
      {
        'kind': 'macro',
        'title': '定位目录中最大的 10 个文件',
        'category': 'Linux',
        'command_text': 'du -ah /var/log | sort -rh | head -n 10',
        'note': '磁盘报警 95%+ 时快速定位体积膨胀的日志目录。',
        'status': 'resolved',
        'is_favorite': 1,
        'updated_at': now - 2000
      },
      {
        'kind': 'macro',
        'title': '实时追踪 Nginx 错误日志',
        'category': 'Nginx',
        'command_text': 'tail -n 50 -f /var/log/nginx/error.log',
        'note': '出现 502/504 时配合请求复现第一时间看 upstream 报错。',
        'status': 'resolved',
        'is_favorite': 1,
        'updated_at': now - 3000
      },
      {
        'kind': 'macro',
        'title': '检测 Nginx 配置语法并平滑重载',
        'category': 'Nginx',
        'command_text': 'nginx -t && systemctl reload nginx',
        'note': '先校验配置再 reload，防止配置错误导致服务直接挂掉。',
        'status': 'resolved',
        'is_favorite': 0,
        'updated_at': now - 4000
      },
      {
        'kind': 'macro',
        'title': '查看容器资源占用实时面板',
        'category': 'Docker',
        'command_text': 'docker stats --no-stream',
        'note': '一次性输出所有容器 CPU、内存与网络 IO 快照。',
        'status': 'resolved',
        'is_favorite': 1,
        'updated_at': now - 5000
      },
      {
        'kind': 'macro',
        'title': '清理悬空镜像释放磁盘空间',
        'category': 'Docker',
        'command_text': 'docker image prune -f',
        'note': '安全清理无标签（dangling）镜像，不影响运行中容器。',
        'status': 'resolved',
        'is_favorite': 0,
        'updated_at': now - 6000
      },
      {
        'kind': 'macro',
        'title': '查看最近 15 条图形化 Git 提交历史',
        'category': 'Git',
        'command_text': 'git log --oneline --graph --decorate -n 15',
        'note': '快速梳理分支合并与 Commit 位置。',
        'status': 'resolved',
        'is_favorite': 0,
        'updated_at': now - 7000
      },
      {
        'kind': 'macro',
        'title': '撤销最近一次本地 Commit 但保留修改',
        'category': 'Git',
        'command_text': 'git reset --soft HEAD~1',
        'note': '提交写错分支或漏文件时保留工作区与暂存区改动。',
        'status': 'resolved',
        'is_favorite': 1,
        'updated_at': now - 8000
      },
      {
        'kind': 'macro',
        'title': 'ArkTS hdc 查看运行日志过滤 Tag',
        'category': 'ArkTS',
        'command_text': 'hdc shell hilog -T OpsPocket',
        'note': '真机或模拟器联调时筛选应用自定义 hilog 日志输出。',
        'status': 'resolved',
        'is_favorite': 1,
        'updated_at': now - 9000
      },
      {
        'kind': 'macro',
        'title': '查看内存占满前 10 进程',
        'category': 'Linux',
        'command_text': 'ps aux --sort=-%mem | head -n 11',
        'note': '快速揪出 OOM 罪魁祸首进程。',
        'status': 'resolved',
        'is_favorite': 0,
        'updated_at': now - 10000
      },
      {
        'kind': 'bug',
        'title': 'Nginx 访问返回 502 Bad Gateway',
        'category': 'Nginx',
        'command_text': 'systemctl restart nginx && ss -tulpn | grep 8080',
        'note': '现象：访问接口返回 502；根因：上游 127.0.0.1:8080 后端未启动或端口拒绝连接；处理：先拉起后端再验证 nginx -t。',
        'status': 'open',
        'is_favorite': 1,
        'updated_at': now - 11000
      },
      {
        'kind': 'bug',
        'title': '根分区磁盘占用 98% 导致数据库写入失败',
        'category': 'Linux',
        'command_text': 'rm /var/log/huge-access.log',
        'note': '现象：No space left on device；根因：未配置 logrotate 导致 access.log 膨胀；建议配按天轮转。',
        'status': 'open',
        'is_favorite': 1,
        'updated_at': now - 12000
      },
      {
        'kind': 'bug',
        'title': 'ArkTS @CustomDialog 取消修改却污染父状态',
        'category': 'ArkTS',
        'command_text': '@State draftName: string = "" // aboutToAppear 深拷贝初值',
        'note': '原因：弹窗内 TextInput 直接双向绑定父组件对象属性；修复：仅在确定回调中提交 draft 副本。',
        'status': 'resolved',
        'is_favorite': 1,
        'updated_at': now - 13000
      },
      {
        'kind': 'bug',
        'title': 'Docker 容器内无法访问宿主机桥接端口',
        'category': 'Docker',
        'command_text': 'ufw allow in on docker0 to any port 8765',
        'note': '原因：宿主机防火墙拦截了 docker0 网桥流量；放行对应网口后恢复。',
        'status': 'resolved',
        'is_favorite': 0,
        'updated_at': now - 14000
      },
      {
        'kind': 'bug',
        'title': '模拟器访问宿主机 localhost 失败',
        'category': 'ArkTS',
        'command_text': 'ws://10.0.2.2:8765',
        'note': '模拟器内部 127.0.0.1 指向模拟器自身，连接宿主机服务需改为 10.0.2.2 或局域网 IP。',
        'status': 'resolved',
        'is_favorite': 1,
        'updated_at': now - 15000
      },
      {
        'kind': 'bug',
        'title': 'Git Push 提示 remote rejected（非快进合并）',
        'category': 'Git',
        'command_text': 'git pull --rebase origin main',
        'note': '远端已有新提交时优先 rebase 拉取，避免产生无意义 merge commit。',
        'status': 'resolved',
        'is_favorite': 0,
        'updated_at': now - 16000
      },
      {
        'kind': 'bug',
        'title': 'MySQL 3306 端口外网超时不可达',
        'category': 'Linux',
        'command_text': 'grep bind-address /etc/mysql/mysql.conf.d/mysqld.cnf',
        'note': '默认绑定 127.0.0.1 或安全组未放行，可通过 OpsPocket 探针页先验证 TCP RTT。',
        'status': 'open',
        'is_favorite': 0,
        'updated_at': now - 17000
      },
      {
        'kind': 'bug',
        'title': 'RdbStore 查询后未关闭 ResultSet 引发句柄泄露',
        'category': 'ArkTS',
        'command_text': 'try { ... } finally { resultSet.close(); }',
        'note': '每次 RdbStore 查询必须在 finally 中关闭 ResultSet 游标释放底层资源。',
        'status': 'resolved',
        'is_favorite': 0,
        'updated_at': now - 18000
      }
    ];
    for (let i = 0; i < snippets.length; i++) {
      await store.insert('snippet_bug_item', snippets[i]);
    }

    const welcomeMsg: relationalStore.ValuesBucket = {
      'session_id': 'default',
      'role': 'assistant',
      'content': '你好！我是 OpsPocket AI 运维 Agent。\n\n你可以直接向我提问，例如：\n• 「帮我查看当前有哪些主机和沙箱」\n• 「分析一下 Nginx 502 和磁盘 98% 怎么排查」\n• 「帮我查一下端口占用的命令」\n• 「把刚才的问题记录到排错日志」\n\n支持配置 DeepSeek / 通义千问 / 硅基流动 / 本地 Ollama，也内置离线演示引擎（支持查询本地主机、指令与排错记录）。',
      'tool_calls_json': '[]',
      'suggested_command': 'df -h && systemctl status nginx',
      'created_at': now
    };
    await store.insert('chat_message', welcomeMsg);

    const histories: relationalStore.ValuesBucket[] = [
      {
        'tool_type': 'chmod',
        'input_summary': 'Owner:rwx Group:r-x Other:r-x',
        'output_summary': '755 (rwxr-xr-x) -> chmod 755 app.sh',
        'created_at': now - 5000
      },
      {
        'tool_type': 'cidr',
        'input_summary': '192.168.1.100/24',
        'output_summary': '网络: 192.168.1.0 | 掩码: 255.255.255.0 | 可用主机: 254',
        'created_at': now - 15000
      },
      {
        'tool_type': 'cron',
        'input_summary': '0 3 * * *',
        'output_summary': '每天凌晨 03:00 执行日志轮转与备份',
        'created_at': now - 25000
      },
      {
        'tool_type': 'probe',
        'input_summary': 'TCP 127.0.0.1:80',
        'output_summary': '连通成功 · RTT 4 ms',
        'created_at': now - 35000
      },
      {
        'tool_type': 'hash',
        'input_summary': 'SHA-256("opspocket")',
        'output_summary': '9c7f...（CryptoArchitectureKit 摘要）',
        'created_at': now - 45000
      },
      {
        'tool_type': 'chmod',
        'input_summary': 'Owner:rw- Group:r-- Other:r--',
        'output_summary': '644 (rw-r--r--) -> chmod 644 nginx.conf',
        'created_at': now - 55000
      }
    ];
    for (let i = 0; i < histories.length; i++) {
      await store.insert('tool_history', histories[i]);
    }
  }
}
