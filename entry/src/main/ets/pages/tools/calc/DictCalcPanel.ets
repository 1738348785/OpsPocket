import { AppColors } from '../../../common/Constants';
import { ThemePalette, getCardShadow, getPalette } from '../../../common/ThemeManager';
import { copyToClipboard } from '../../../common/Utils';
import { EmptyStateView } from '../../../components/CommonStateViews';

export interface DictEntry {
  code: string;
  kind: string;
  title: string;
  detail: string;
}

const DICT_ENTRIES: DictEntry[] = [
  { code: '200', kind: 'HTTP', title: 'OK 请求成功', detail: '标准成功响应，接口正常返回 JSON/页面内容' },
  { code: '301/302', kind: 'HTTP', title: '重定向跳转', detail: '301 永久重定向（HTTP->HTTPS），302 临时跳转（检查 Location 头）' },
  { code: '400', kind: 'HTTP', title: 'Bad Request 参数错误', detail: '请求 JSON 格式错误、缺失必填字段或类型不匹配' },
  { code: '401', kind: 'HTTP', title: 'Unauthorized 未认证', detail: 'Token / API Key 缺失、过期或 Authorization 头格式有误' },
  { code: '403', kind: 'HTTP', title: 'Forbidden 拒绝访问', detail: '权限不足、Nginx 目录无读权限或 IP 白名单拦截' },
  { code: '404', kind: 'HTTP', title: 'Not Found 路由不存在', detail: '检查请求 URL 路径、Nginx location proxy_pass 结尾斜杠' },
  { code: '429', kind: 'HTTP', title: 'Too Many Requests 限流', detail: '触发接口速率限制（Rate Limit），建议增加退避重试' },
  { code: '500', kind: 'HTTP', title: 'Internal Server Error', detail: '后端服务未捕获异常，优先查看服务端栈日志或 error.log' },
  { code: '502', kind: 'HTTP', title: 'Bad Gateway 上游网关错误', detail: 'Nginx 无法连上后端 upstream（常见原因：后端进程挂掉或端口拒绝连接）' },
  { code: '504', kind: 'HTTP', title: 'Gateway Timeout 网关超时', detail: '后端处理过慢超过 proxy_read_timeout，排查慢 SQL 或死锁' },
  { code: '22', kind: 'PORT', title: 'SSH 远程登录端口', detail: 'OpenSSH 默认端口，建议配合密钥登录与 Fail2ban 防暴力破解' },
  { code: '53', kind: 'PORT', title: 'DNS 域名解析', detail: 'UDP/TCP 53 端口，域名解析超时时可用探针或 dig 验证' },
  { code: '80 / 443', kind: 'PORT', title: 'HTTP / HTTPS Web 服务', detail: 'Nginx / Caddy / Apache 对外提供 Web 与反向代理入口' },
  { code: '3306', kind: 'PORT', title: 'MySQL / MariaDB', detail: '数据库默认端口，外网不可达优先检查 bind-address 与防火墙安全组' },
  { code: '5432', kind: 'PORT', title: 'PostgreSQL', detail: 'PG 数据库默认端口，排查 pg_hba.conf 访问控制' },
  { code: '6379', kind: 'PORT', title: 'Redis 内存缓存', detail: '切勿无密码暴露 6379 到公网，必须设置 requirepass' },
  { code: '8080', kind: 'PORT', title: '后端 API / SpringBoot', detail: '常见应用服务监听端口，Nginx 常反代转发至 127.0.0.1:8080' },
  { code: '8765', kind: 'PORT', title: 'OpsPocket ssh-bridge', detail: '本项目 WebSocket-SSH & SFTP 轻量桥接网关默认监听端口' },
  { code: '27017', kind: 'PORT', title: 'MongoDB', detail: '文档型数据库默认端口' }
];

@Component
export struct DictCalcPanel {
  @StorageProp('darkMode') isDark: boolean = false;
  @State dictQuery: string = '';
  @State dictFilter: string = '全部';
  @State filteredEntries: DictEntry[] = DICT_ENTRIES;

  private palette(): ThemePalette {
    return getPalette(this.isDark);
  }

  aboutToAppear(): void {
    this.recomputeFilter();
  }

  private recomputeFilter(): void {
    const kw: string = this.dictQuery.trim().toLowerCase();
    const list: DictEntry[] = [];
    for (let i = 0; i < DICT_ENTRIES.length; i++) {
      const item: DictEntry = DICT_ENTRIES[i];
      if (this.dictFilter !== '全部' && item.kind !== this.dictFilter) {
        continue;
      }
      if (
        kw === '' ||
        item.code.toLowerCase().includes(kw) ||
        item.title.toLowerCase().includes(kw) ||
        item.detail.toLowerCase().includes(kw)
      ) {
        list.push(item);
      }
    }
    this.filteredEntries = list;
  }

  build() {
    Column({ space: 10 }) {
      TextInput({ placeholder: '搜索状态码或端口（如 502、3306、Redis）...', text: this.dictQuery })
        .height(40)
        .fontColor(this.palette().textPrimary)
        .placeholderColor(this.palette().textMuted)
        .backgroundColor(this.palette().bgCard)
        .onChange((val: string) => {
          this.dictQuery = val;
          this.recomputeFilter();
        })

      Row({ space: 8 }) {
        ForEach(['全部', 'HTTP', 'PORT'], (f: string) => {
          Text(f === '全部' ? '全部' : (f === 'HTTP' ? 'HTTP 状态码' : '常见端口'))
            .fontSize(12)
            .padding({ left: 12, right: 12, top: 6, bottom: 6 })
            .borderRadius(14)
            .backgroundColor(this.dictFilter === f ? this.palette().primary : this.palette().bgCard)
            .fontColor(this.dictFilter === f ? Color.White : this.palette().textSecondary)
            .onClick(() => {
              this.dictFilter = f;
              this.recomputeFilter();
            })
        }, (f: string) => f)
      }
      .width('100%')

      if (this.filteredEntries.length === 0) {
        EmptyStateView({
          title: '未匹配到字典条目',
          subtitle: '请尝试清空搜索词或切换分类',
          actionLabel: '重置筛选',
          onAction: () => {
            this.dictQuery = '';
            this.dictFilter = '全部';
            this.recomputeFilter();
          }
        })
      } else {
        ForEach(this.filteredEntries, (entry: DictEntry) => {
          Row({ space: 10 }) {
            Text(entry.code)
              .fontSize(13)
              .fontWeight(FontWeight.Bold)
              .fontFamily('monospace')
              .width(66)
              .textAlign(TextAlign.Center)
              .padding({ top: 6, bottom: 6 })
              .borderRadius(8)
              .backgroundColor(entry.kind === 'HTTP' ? this.palette().primaryLight : this.palette().warningBg)
              .fontColor(entry.kind === 'HTTP' ? this.palette().primary : AppColors.WARNING)

            Column({ space: 2 }) {
              Text(entry.title)
                .fontSize(14)
                .fontWeight(FontWeight.Bold)
                .fontColor(this.palette().textPrimary)
              Text(entry.detail)
                .fontSize(12)
                .fontColor(this.palette().textSecondary)
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)
          }
          .width('100%')
          .padding(12)
          .backgroundColor(this.palette().bgCard)
          .borderRadius(12)
          .shadow(getCardShadow(this.isDark))
          .onClick(() => {
            copyToClipboard(`${entry.code} ${entry.title}: ${entry.detail}`, `已复制 ${entry.code}`);
          })
        }, (entry: DictEntry) => `${entry.kind}_${entry.code}`)
      }
    }
  }
}
