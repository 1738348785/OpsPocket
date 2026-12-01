import { router } from '@kit.ArkUI';
import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { AppColors } from '../../common/Constants';
import {
  computeBaseSummaryText,
  computeCidrSummaryText,
  formatBaseValue,
  fromBase64,
  parseBaseInput,
  parseLocalDateTimeMs,
  stringToUtf8Bytes,
  toBase64
} from '../../common/CalcUtils';
import { ThemePalette, getCardShadow, getPalette } from '../../common/ThemeManager';
import { copyToClipboard, formatErrorMessage, formatTimestamp, showToast } from '../../common/Utils';
import { ToolHistoryDao } from '../../database/ToolHistoryDao';
import { ToolType } from '../../model/ToolHistoryModel';
import { EmptyStateView } from '../../components/CommonStateViews';

interface CalcParams {
  tab?: number;
}

interface DictEntry {
  code: string;
  kind: string;
  title: string;
  detail: string;
}

@Component
struct PermCheckCell {
  @Link checked: boolean;

  build() {
    Row() {
      Checkbox()
        .select(this.checked)
        .width(22)
        .height(22)
        .onChange((v: boolean) => {
          this.checked = v;
        })
    }
    .width(60)
    .justifyContent(FlexAlign.Center)
  }
}

@Entry
@Component
struct OpsCalcPage {
  @StorageProp('darkMode') isDark: boolean = false;
  @State activeTab: number = 0;

  // 0: chmod 3x3 grid
  @State ownerR: boolean = true;
  @State ownerW: boolean = true;
  @State ownerX: boolean = true;
  @State groupR: boolean = true;
  @State groupW: boolean = false;
  @State groupX: boolean = true;
  @State otherR: boolean = true;
  @State otherW: boolean = false;
  @State otherX: boolean = true;

  // 1: Cron
  @State cronMin: string = '0';
  @State cronHour: string = '3';
  @State cronDom: string = '*';
  @State cronMon: string = '*';
  @State cronDow: string = '*';

  // 2: IPv4 / CIDR
  @State cidrIp: string = '192.168.1.100';
  @State cidrPrefix: number = 24;

  // 3: 4-Base Input & Two's Complement + Storage Converter
  @State inputBaseMode: string = 'DEC';
  @State baseValueInput: string = '-13';
  @State storageMbInput: string = '1024';

  // 4: Encode / Decode & Hash & Timestamp
  @State rawText: string = 'opspocket';
  @State encodedOutput: string = '';
  @State tsInput: string = `${Math.floor(Date.now() / 1000)}`;
  @State tsOutput: string = formatTimestamp(Date.now());
  @State dateInput: string = formatTimestamp(Date.now());
  @State dateToTsOutput: string = `${Math.floor(Date.now() / 1000)}`;

  // 5: HTTP & Port Dictionary
  @State dictQuery: string = '';
  @State dictFilter: string = '全部';

  private readonly tabLabels: string[] = ['chmod', 'Cron', 'CIDR', '进制补码', '编解码/哈希', '状态码/端口'];
  private readonly baseModes: string[] = ['DEC', 'HEX', 'BIN', 'OCT'];
  private readonly dictData: DictEntry[] = [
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

  private palette(): ThemePalette {
    return getPalette(this.isDark);
  }

  aboutToAppear(): void {
    const rawParams: Object | undefined = router.getParams();
    if (rawParams !== undefined) {
      const p: CalcParams = rawParams as CalcParams;
      if (p.tab !== undefined) {
        this.activeTab = p.tab;
      }
    }
  }

  private calcTripleDigit(r: boolean, w: boolean, x: boolean): number {
    return (r ? 4 : 0) + (w ? 2 : 0) + (x ? 1 : 0);
  }

  private calcTripleStr(r: boolean, w: boolean, x: boolean): string {
    return `${r ? 'r' : '-'}${w ? 'w' : '-'}${x ? 'x' : '-'}`;
  }

  private getChmodOctal(): string {
    const o: number = this.calcTripleDigit(this.ownerR, this.ownerW, this.ownerX);
    const g: number = this.calcTripleDigit(this.groupR, this.groupW, this.groupX);
    const t: number = this.calcTripleDigit(this.otherR, this.otherW, this.otherX);
    return `${o}${g}${t}`;
  }

  private getChmodSymbolic(): string {
    return this.calcTripleStr(this.ownerR, this.ownerW, this.ownerX) +
      this.calcTripleStr(this.groupR, this.groupW, this.groupX) +
      this.calcTripleStr(this.otherR, this.otherW, this.otherX);
  }

  private getCronExpr(): string {
    return `${this.cronMin} ${this.cronHour} ${this.cronDom} ${this.cronMon} ${this.cronDow}`;
  }

  private getCronDesc(): string {
    const expr: string = this.getCronExpr();
    if (expr === '* * * * *') {
      return '每分钟执行一次';
    }
    if (expr === '*/5 * * * *') {
      return '每隔 5 分钟执行一次';
    }
    if (expr === '0 * * * *') {
      return '每小时整点执行一次';
    }
    if (expr === '0 3 * * *') {
      return '每天凌晨 03:00 执行（适合备份/日志轮转）';
    }
    if (expr === '0 9 * * 1') {
      return '每周一上午 09:00 执行';
    }
    if (expr === '0 0 1 * *') {
      return '每月 1 日零点执行（月度归档）';
    }
    return `Cron 计划：分(${this.cronMin}) 时(${this.cronHour}) 日(${this.cronDom}) 月(${this.cronMon}) 周(${this.cronDow})`;
  }

  private computeCidrSummary(): string {
    return computeCidrSummaryText(this.cidrIp, this.cidrPrefix);
  }

  private computeBaseSummary(): string {
    return computeBaseSummaryText(this.baseValueInput, this.inputBaseMode);
  }

  private computeStorageSummary(): string {
    const val: number = parseFloat(this.storageMbInput.trim());
    if (isNaN(val) || val < 0) {
      return '请输入非负数值（单位 MB）';
    }
    const bytes: number = val * 1000 * 1000;
    const mib: number = bytes / (1024 * 1024);
    const gib: number = bytes / (1024 * 1024 * 1024);
    return `${val} MB (10^6 B) = ${mib.toFixed(2)} MiB = ${gib.toFixed(4)} GiB`;
  }

  private generateUuidV4(): string {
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

  private async computeDigest(algName: string, text: string): Promise<void> {
    try {
      const md: cryptoFramework.Md = cryptoFramework.createMd(algName);
      const dataBlob: cryptoFramework.DataBlob = { data: stringToUtf8Bytes(text) };
      await md.update(dataBlob);
      const digest: cryptoFramework.DataBlob = await md.digest();
      let hex: string = '';
      for (let i = 0; i < digest.data.length; i++) {
        const h: string = digest.data[i].toString(16);
        hex += h.length === 1 ? `0${h}` : h;
      }
      this.encodedOutput = hex;
      await ToolHistoryDao.insert({
        id: 0,
        toolType: 'hash',
        inputSummary: `${algName}("${text}")`,
        outputSummary: hex,
        createdAt: Date.now()
      });
      showToast(`已计算 ${algName} 并记录历史`);
    } catch (err) {
      showToast(`哈希计算异常: ${formatErrorMessage(err, '摘要计算失败')}`);
    }
  }

  private getFilteredDict(): DictEntry[] {
    const kw: string = this.dictQuery.trim().toLowerCase();
    const list: DictEntry[] = [];
    for (let i = 0; i < this.dictData.length; i++) {
      const item: DictEntry = this.dictData[i];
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
    return list;
  }

  private async saveHistory(toolType: ToolType, input: string, output: string): Promise<void> {
    await ToolHistoryDao.insert({
      id: 0,
      toolType: toolType,
      inputSummary: input,
      outputSummary: output,
      createdAt: Date.now()
    });
    showToast('已保存至工具历史');
  }

  build() {
    Column() {
      Row({ space: 8 }) {
        Button('返回')
          .height(34)
          .fontSize(12)
          .backgroundColor(this.palette().bgInput)
          .fontColor(this.palette().textPrimary)
          .onClick(() => {
            router.back();
          })
        Text('运维触控计算器与字典')
          .fontSize(17)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.palette().textPrimary)
          .layoutWeight(1)
      }
      .width('100%')
      .padding({ left: 14, right: 14, top: 12, bottom: 10 })
      .backgroundColor(this.palette().bgCard)

      // Horizontal 6-Tab Bar
      Scroll() {
        Row({ space: 8 }) {
          ForEach(this.tabLabels, (label: string, idx: number) => {
            Text(label)
              .fontSize(12)
              .fontWeight(this.activeTab === idx ? FontWeight.Bold : FontWeight.Normal)
              .padding({ left: 12, right: 12, top: 7, bottom: 7 })
              .borderRadius(16)
              .backgroundColor(this.activeTab === idx ? this.palette().primary : this.palette().bgCard)
              .fontColor(this.activeTab === idx ? Color.White : this.palette().textSecondary)
              .onClick(() => {
                this.activeTab = idx;
              })
          }, (label: string) => label)
        }
        .padding({ left: 14, right: 14, top: 10, bottom: 4 })
      }
      .scrollable(ScrollDirection.Horizontal)
      .scrollBar(BarState.Off)
      .align(Alignment.Start)
      .width('100%')

      Scroll() {
        Column({ space: 14 }) {
          if (this.activeTab === 0) {
            this.ChmodPanel()
          } else if (this.activeTab === 1) {
            this.CronPanel()
          } else if (this.activeTab === 2) {
            this.CidrPanel()
          } else if (this.activeTab === 3) {
            this.BasePanel()
          } else if (this.activeTab === 4) {
            this.HashPanel()
          } else {
            this.DictPanel()
          }
        }
        .padding(14)
        .width('100%')
        .constraintSize({ maxWidth: 840 })
      }
      .layoutWeight(1)
      .align(Alignment.Top)
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.palette().bgPage)
  }

  @Builder
  ChmodPanel() {
    Column({ space: 12 }) {
      Text(`chmod ${this.getChmodOctal()}   (${this.getChmodSymbolic()})`)
        .width('100%')
        .padding(14)
        .fontSize(18)
        .fontWeight(FontWeight.Bold)
        .fontFamily('monospace')
        .fontColor(AppColors.TEXT_TERMINAL_CYAN)
        .backgroundColor(AppColors.BG_TERMINAL)
        .borderRadius(10)
        .textAlign(TextAlign.Center)

      Row({ space: 8 }) {
        Button('755 (可执行)')
          .layoutWeight(1)
          .height(32)
          .fontSize(11)
          .backgroundColor(this.palette().primaryLight)
          .fontColor(this.palette().primary)
          .onClick(() => {
            this.ownerR = true; this.ownerW = true; this.ownerX = true;
            this.groupR = true; this.groupW = false; this.groupX = true;
            this.otherR = true; this.otherW = false; this.otherX = true;
          })
        Button('644 (配置)')
          .layoutWeight(1)
          .height(32)
          .fontSize(11)
          .backgroundColor(this.palette().primaryLight)
          .fontColor(this.palette().primary)
          .onClick(() => {
            this.ownerR = true; this.ownerW = true; this.ownerX = false;
            this.groupR = true; this.groupW = false; this.groupX = false;
            this.otherR = true; this.otherW = false; this.otherX = false;
          })
        Button('600 (私钥)')
          .layoutWeight(1)
          .height(32)
          .fontSize(11)
          .backgroundColor(this.palette().primaryLight)
          .fontColor(this.palette().primary)
          .onClick(() => {
            this.ownerR = true; this.ownerW = true; this.ownerX = false;
            this.groupR = false; this.groupW = false; this.groupX = false;
            this.otherR = false; this.otherW = false; this.otherX = false;
          })
      }

      Column({ space: 10 }) {
        Row() {
          Text('角色').layoutWeight(1).fontSize(13).fontWeight(FontWeight.Bold).fontColor(this.palette().textPrimary)
          Text('读(4)').width(60).textAlign(TextAlign.Center).fontSize(12).fontColor(this.palette().textSecondary)
          Text('写(2)').width(60).textAlign(TextAlign.Center).fontSize(12).fontColor(this.palette().textSecondary)
          Text('执行(1)').width(60).textAlign(TextAlign.Center).fontSize(12).fontColor(this.palette().textSecondary)
        }
        Row() {
          Text('Owner 拥有者').layoutWeight(1).fontSize(13).fontColor(this.palette().textPrimary)
          PermCheckCell({ checked: this.ownerR })
          PermCheckCell({ checked: this.ownerW })
          PermCheckCell({ checked: this.ownerX })
        }
        Row() {
          Text('Group 同组').layoutWeight(1).fontSize(13).fontColor(this.palette().textPrimary)
          PermCheckCell({ checked: this.groupR })
          PermCheckCell({ checked: this.groupW })
          PermCheckCell({ checked: this.groupX })
        }
        Row() {
          Text('Other 其他').layoutWeight(1).fontSize(13).fontColor(this.palette().textPrimary)
          PermCheckCell({ checked: this.otherR })
          PermCheckCell({ checked: this.otherW })
          PermCheckCell({ checked: this.otherX })
        }
      }
      .width('100%')
      .padding(14)
      .backgroundColor(this.palette().bgCard)
      .borderRadius(12)
      .shadow(getCardShadow(this.isDark))

      Row({ space: 8 }) {
        Button('复制命令')
          .layoutWeight(1)
          .height(38)
          .backgroundColor(this.palette().bgCard)
          .fontColor(this.palette().textPrimary)
          .onClick(() => {
            copyToClipboard(`chmod ${this.getChmodOctal()} `, '已复制 chmod 命令');
          })
        Button('保存记录')
          .layoutWeight(1)
          .height(38)
          .backgroundColor(this.palette().primary)
          .fontColor(Color.White)
          .onClick(() => {
            this.saveHistory('chmod', this.getChmodSymbolic(), `chmod ${this.getChmodOctal()}`);
          })
      }
    }
  }

  @Builder
  CronPanel() {
    Column({ space: 12 }) {
      Text(this.getCronExpr())
        .width('100%')
        .padding(14)
        .fontSize(22)
        .fontWeight(FontWeight.Bold)
        .fontFamily('monospace')
        .fontColor(AppColors.TEXT_TERMINAL_GREEN)
        .backgroundColor(AppColors.BG_TERMINAL)
        .borderRadius(10)
        .textAlign(TextAlign.Center)

      Text(this.getCronDesc())
        .width('100%')
        .padding(12)
        .fontSize(13)
        .fontColor(this.palette().primary)
        .backgroundColor(this.palette().primaryLight)
        .borderRadius(10)

      Row({ space: 6 }) {
        Button('每分钟')
          .layoutWeight(1)
          .height(32)
          .fontSize(11)
          .backgroundColor(this.palette().bgCard)
          .fontColor(this.palette().textPrimary)
          .onClick(() => {
            this.cronMin = '*'; this.cronHour = '*'; this.cronDom = '*'; this.cronMon = '*'; this.cronDow = '*';
          })
        Button('每5分钟')
          .layoutWeight(1)
          .height(32)
          .fontSize(11)
          .backgroundColor(this.palette().bgCard)
          .fontColor(this.palette().textPrimary)
          .onClick(() => {
            this.cronMin = '*/5'; this.cronHour = '*'; this.cronDom = '*'; this.cronMon = '*'; this.cronDow = '*';
          })
        Button('每小时')
          .layoutWeight(1)
          .height(32)
          .fontSize(11)
          .backgroundColor(this.palette().bgCard)
          .fontColor(this.palette().textPrimary)
          .onClick(() => {
            this.cronMin = '0'; this.cronHour = '*'; this.cronDom = '*'; this.cronMon = '*'; this.cronDow = '*';
          })
      }

      Row({ space: 6 }) {
        Button('每天03:00')
          .layoutWeight(1)
          .height(32)
          .fontSize(11)
          .backgroundColor(this.palette().bgCard)
          .fontColor(this.palette().textPrimary)
          .onClick(() => {
            this.cronMin = '0'; this.cronHour = '3'; this.cronDom = '*'; this.cronMon = '*'; this.cronDow = '*';
          })
        Button('每周一09:00')
          .layoutWeight(1)
          .height(32)
          .fontSize(11)
          .backgroundColor(this.palette().bgCard)
          .fontColor(this.palette().textPrimary)
          .onClick(() => {
            this.cronMin = '0'; this.cronHour = '9'; this.cronDom = '*'; this.cronMon = '*'; this.cronDow = '1';
          })
        Button('每月1日0点')
          .layoutWeight(1)
          .height(32)
          .fontSize(11)
          .backgroundColor(this.palette().bgCard)
          .fontColor(this.palette().textPrimary)
          .onClick(() => {
            this.cronMin = '0'; this.cronHour = '0'; this.cronDom = '1'; this.cronMon = '*'; this.cronDow = '*';
          })
      }

      Column({ space: 8 }) {
        Row({ space: 8 }) {
          TextInput({ placeholder: '分', text: this.cronMin }).layoutWeight(1).height(38).fontColor(this.palette().textPrimary).placeholderColor(this.palette().textMuted).backgroundColor(this.palette().bgInput).onChange((v: string) => { this.cronMin = v; })
          TextInput({ placeholder: '时', text: this.cronHour }).layoutWeight(1).height(38).fontColor(this.palette().textPrimary).placeholderColor(this.palette().textMuted).backgroundColor(this.palette().bgInput).onChange((v: string) => { this.cronHour = v; })
          TextInput({ placeholder: '日', text: this.cronDom }).layoutWeight(1).height(38).fontColor(this.palette().textPrimary).placeholderColor(this.palette().textMuted).backgroundColor(this.palette().bgInput).onChange((v: string) => { this.cronDom = v; })
          TextInput({ placeholder: '月', text: this.cronMon }).layoutWeight(1).height(38).fontColor(this.palette().textPrimary).placeholderColor(this.palette().textMuted).backgroundColor(this.palette().bgInput).onChange((v: string) => { this.cronMon = v; })
          TextInput({ placeholder: '周', text: this.cronDow }).layoutWeight(1).height(38).fontColor(this.palette().textPrimary).placeholderColor(this.palette().textMuted).backgroundColor(this.palette().bgInput).onChange((v: string) => { this.cronDow = v; })
        }
        Text('顺序：分 (0-59)  时 (0-23)  日 (1-31)  月 (1-12)  周 (0-6)')
          .fontSize(11)
          .fontColor(this.palette().textMuted)
      }
      .padding(12)
      .backgroundColor(this.palette().bgCard)
      .borderRadius(12)
      .shadow(getCardShadow(this.isDark))

      Row({ space: 8 }) {
        Button('复制 Cron')
          .layoutWeight(1)
          .height(38)
          .backgroundColor(this.palette().bgCard)
          .fontColor(this.palette().textPrimary)
          .onClick(() => {
            copyToClipboard(this.getCronExpr(), '已复制 Cron 表达式');
          })
        Button('保存记录')
          .layoutWeight(1)
          .height(38)
          .backgroundColor(this.palette().primary)
          .fontColor(Color.White)
          .onClick(() => {
            this.saveHistory('cron', this.getCronExpr(), this.getCronDesc());
          })
      }
    }
  }

  @Builder
  CidrPanel() {
    Column({ space: 12 }) {
      Column({ space: 10 }) {
        TextInput({ placeholder: 'IPv4 地址（如 192.168.1.100）', text: this.cidrIp })
          .height(40)
          .fontColor(this.palette().textPrimary)
          .placeholderColor(this.palette().textMuted)
          .backgroundColor(this.palette().bgInput)
          .onChange((v: string) => {
            this.cidrIp = v;
          })

        Row() {
          Text(`掩码位：/${this.cidrPrefix}`)
            .fontSize(14)
            .fontWeight(FontWeight.Bold)
            .fontColor(this.palette().textPrimary)
          Blank()
          Text('拖动滑块 (1 ~ 32)').fontSize(11).fontColor(this.palette().textMuted)
        }
        .width('100%')

        Slider({
          value: this.cidrPrefix,
          min: 1,
          max: 32,
          step: 1
        })
          .onChange((val: number) => {
            this.cidrPrefix = Math.round(val);
          })
      }
      .padding(14)
      .backgroundColor(this.palette().bgCard)
      .borderRadius(12)
      .shadow(getCardShadow(this.isDark))

      Text(this.computeCidrSummary())
        .width('100%')
        .padding(14)
        .fontSize(13)
        .lineHeight(22)
        .fontFamily('monospace')
        .fontColor(AppColors.TEXT_TERMINAL_CYAN)
        .backgroundColor(AppColors.BG_TERMINAL)
        .borderRadius(10)

      Row({ space: 8 }) {
        Button('复制结果')
          .layoutWeight(1)
          .height(38)
          .backgroundColor(this.palette().bgCard)
          .fontColor(this.palette().textPrimary)
          .onClick(() => {
            copyToClipboard(this.computeCidrSummary(), '已复制子网计算结果');
          })
        Button('保存记录')
          .layoutWeight(1)
          .height(38)
          .backgroundColor(this.palette().primary)
          .fontColor(Color.White)
          .onClick(() => {
            this.saveHistory('cidr', `${this.cidrIp}/${this.cidrPrefix}`, this.computeCidrSummary().replace(/\n/g, ' | '));
          })
      }
    }
  }

  @Builder
  BasePanel() {
    Column({ space: 12 }) {
      Column({ space: 10 }) {
        Text('四进制输入联动与 8/16 位原反补码计算')
          .fontSize(14)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.palette().textPrimary)

        Row({ space: 6 }) {
          ForEach(this.baseModes, (bm: string) => {
            Button(bm)
              .layoutWeight(1)
              .height(32)
              .fontSize(12)
              .backgroundColor(this.inputBaseMode === bm ? this.palette().primary : this.palette().bgInput)
              .fontColor(this.inputBaseMode === bm ? Color.White : this.palette().textSecondary)
              .onClick(() => {
                const prevMode: string = this.inputBaseMode;
                if (prevMode === bm) {
                  return;
                }
                const currentNum: number = parseBaseInput(this.baseValueInput, prevMode);
                this.inputBaseMode = bm;
                if (!isNaN(currentNum)) {
                  this.baseValueInput = formatBaseValue(currentNum, bm);
                } else if (bm === 'HEX') {
                  this.baseValueInput = 'FF';
                } else if (bm === 'BIN') {
                  this.baseValueInput = '1101';
                } else if (bm === 'OCT') {
                  this.baseValueInput = '755';
                } else {
                  this.baseValueInput = '-13';
                }
              })
          }, (bm: string) => bm)
        }

        TextInput({ placeholder: `输入 ${this.inputBaseMode} 整数（支持负数）`, text: this.baseValueInput })
          .height(40)
          .fontColor(this.palette().textPrimary)
          .placeholderColor(this.palette().textMuted)
          .backgroundColor(this.palette().bgInput)
          .onChange((v: string) => {
            this.baseValueInput = v;
          })

        Text(this.computeBaseSummary())
          .width('100%')
          .padding(12)
          .fontSize(12)
          .lineHeight(20)
          .fontFamily('monospace')
          .fontColor(AppColors.TEXT_TERMINAL_CYAN)
          .backgroundColor(AppColors.BG_TERMINAL)
          .borderRadius(10)

        Row({ space: 8 }) {
          Button('复制结果')
            .layoutWeight(1)
            .height(36)
            .backgroundColor(this.palette().bgInput)
            .fontColor(this.palette().textPrimary)
            .onClick(() => {
              copyToClipboard(this.computeBaseSummary(), '已复制进制补码结果');
            })
          Button('保存记录')
            .layoutWeight(1)
            .height(36)
            .backgroundColor(this.palette().primary)
            .fontColor(Color.White)
            .onClick(() => {
              this.saveHistory('base', `${this.inputBaseMode} ${this.baseValueInput}`, this.computeBaseSummary().replace(/\n/g, ' | '));
            })
        }
      }
      .width('100%')
      .padding(14)
      .backgroundColor(this.palette().bgCard)
      .borderRadius(12)
      .shadow(getCardShadow(this.isDark))
      .alignItems(HorizontalAlign.Start)

      Column({ space: 8 }) {
        Text('存储单位换算 (MB ↔ MiB / GiB)')
          .fontSize(14)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.palette().textPrimary)
        TextInput({ placeholder: '输入十进制 MB 数值', text: this.storageMbInput })
          .height(38)
          .type(InputType.Number)
          .fontColor(this.palette().textPrimary)
          .placeholderColor(this.palette().textMuted)
          .backgroundColor(this.palette().bgInput)
          .onChange((v: string) => {
            this.storageMbInput = v;
          })
        Text(this.computeStorageSummary())
          .fontSize(12)
          .fontFamily('monospace')
          .fontColor(AppColors.CYAN)
      }
      .width('100%')
      .padding(14)
      .backgroundColor(this.palette().bgCard)
      .borderRadius(12)
      .shadow(getCardShadow(this.isDark))
      .alignItems(HorizontalAlign.Start)
    }
  }

  @Builder
  HashPanel() {
    Column({ space: 12 }) {
      Column({ space: 10 }) {
        Text('Base64 / URL 编解码 · MD5 & SHA-256 · UUID')
          .fontSize(14)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.palette().textPrimary)

        TextArea({ placeholder: '输入待编码、解码或哈希的文本...', text: this.rawText })
          .height(80)
          .fontColor(this.palette().textPrimary)
          .placeholderColor(this.palette().textMuted)
          .backgroundColor(this.palette().bgInput)
          .onChange((v: string) => {
            this.rawText = v;
          })

        Row({ space: 6 }) {
          Button('B64编码')
            .layoutWeight(1)
            .height(32)
            .fontSize(11)
            .backgroundColor(this.palette().primaryLight)
            .fontColor(this.palette().primary)
            .onClick(() => {
              this.encodedOutput = toBase64(this.rawText);
            })
          Button('B64解码')
            .layoutWeight(1)
            .height(32)
            .fontSize(11)
            .backgroundColor(this.palette().primaryLight)
            .fontColor(this.palette().primary)
            .onClick(() => {
              this.encodedOutput = fromBase64(this.rawText);
            })
          Button('URL编码')
            .layoutWeight(1)
            .height(32)
            .fontSize(11)
            .backgroundColor(this.palette().bgInput)
            .fontColor(this.palette().textPrimary)
            .onClick(() => {
              this.encodedOutput = encodeURIComponent(this.rawText);
            })
          Button('URL解码')
            .layoutWeight(1)
            .height(32)
            .fontSize(11)
            .backgroundColor(this.palette().bgInput)
            .fontColor(this.palette().textPrimary)
            .onClick(() => {
              try {
                this.encodedOutput = decodeURIComponent(this.rawText);
              } catch (_e) {
                this.encodedOutput = '[错误] 非法 URL 编码串';
              }
            })
        }

        Row({ space: 6 }) {
          Button('MD5')
            .layoutWeight(1)
            .height(34)
            .fontSize(12)
            .backgroundColor(this.palette().primary)
            .fontColor(Color.White)
            .onClick(() => {
              this.computeDigest('MD5', this.rawText);
            })
          Button('SHA-256')
            .layoutWeight(1)
            .height(34)
            .fontSize(12)
            .backgroundColor(this.palette().primary)
            .fontColor(Color.White)
            .onClick(() => {
              this.computeDigest('SHA256', this.rawText);
            })
          Button('生成 UUID')
            .layoutWeight(1)
            .height(34)
            .fontSize(12)
            .backgroundColor(AppColors.BG_TERMINAL)
            .fontColor(AppColors.TEXT_TERMINAL_CYAN)
            .onClick(() => {
              this.encodedOutput = this.generateUuidV4();
              copyToClipboard(this.encodedOutput, '已生成并复制 UUID v4');
            })
        }

        if (this.encodedOutput !== '') {
          Text(this.encodedOutput)
            .width('100%')
            .padding(10)
            .fontSize(12)
            .fontFamily('monospace')
            .fontColor(AppColors.TEXT_TERMINAL_GREEN)
            .backgroundColor(AppColors.BG_TERMINAL)
            .borderRadius(8)
            .onClick(() => {
              copyToClipboard(this.encodedOutput, '已复制转换结果');
            })
        }
      }
      .width('100%')
      .padding(14)
      .backgroundColor(this.palette().bgCard)
      .borderRadius(12)
      .shadow(getCardShadow(this.isDark))
      .alignItems(HorizontalAlign.Start)

      Column({ space: 10 }) {
        Text('Unix 时间戳 ↔ 日期双向互转')
          .fontSize(14)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.palette().textPrimary)

        Row({ space: 8 }) {
          TextInput({ placeholder: '输入10位或13位时间戳', text: this.tsInput })
            .layoutWeight(1)
            .height(38)
            .type(InputType.Number)
            .fontColor(this.palette().textPrimary)
            .placeholderColor(this.palette().textMuted)
            .backgroundColor(this.palette().bgInput)
            .onChange((v: string) => {
              this.tsInput = v;
            })
          Button('转日期')
            .height(38)
            .fontSize(12)
            .backgroundColor(this.palette().primary)
            .fontColor(Color.White)
            .onClick(() => {
              const n: number = parseInt(this.tsInput.trim(), 10);
              if (isNaN(n)) {
                showToast('请输入数字时间戳');
                return;
              }
              const ms: number = this.tsInput.trim().length <= 10 ? n * 1000 : n;
              this.tsOutput = formatTimestamp(ms);
            })
        }
        Text(`对应日期：${this.tsOutput}`)
          .fontSize(12)
          .fontFamily('monospace')
          .fontColor(AppColors.CYAN)

        Row({ space: 8 }) {
          TextInput({ placeholder: 'YYYY-MM-DD HH:mm:ss', text: this.dateInput })
            .layoutWeight(1)
            .height(38)
            .fontColor(this.palette().textPrimary)
            .placeholderColor(this.palette().textMuted)
            .backgroundColor(this.palette().bgInput)
            .onChange((v: string) => {
              this.dateInput = v;
            })
          Button('转秒数')
            .height(38)
            .fontSize(12)
            .backgroundColor(this.palette().primaryLight)
            .fontColor(this.palette().primary)
            .onClick(() => {
              const parsed: number = parseLocalDateTimeMs(this.dateInput);
              if (isNaN(parsed)) {
                showToast('日期格式示例：2026-11-30 14:30:00');
                return;
              }
              this.dateToTsOutput = `${Math.floor(parsed / 1000)}`;
            })
        }
        Text(`对应秒数：${this.dateToTsOutput} s`)
          .fontSize(12)
          .fontFamily('monospace')
          .fontColor(AppColors.CYAN)
      }
      .width('100%')
      .padding(14)
      .backgroundColor(this.palette().bgCard)
      .borderRadius(12)
      .shadow(getCardShadow(this.isDark))
      .alignItems(HorizontalAlign.Start)
    }
  }

  @Builder
  DictPanel() {
    Column({ space: 10 }) {
      TextInput({ placeholder: '搜索状态码或端口（如 502、3306、Redis）...', text: this.dictQuery })
        .height(40)
        .fontColor(this.palette().textPrimary)
        .placeholderColor(this.palette().textMuted)
        .backgroundColor(this.palette().bgCard)
        .onChange((val: string) => {
          this.dictQuery = val;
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
            })
        }, (f: string) => f)
      }
      .width('100%')

      if (this.getFilteredDict().length === 0) {
        EmptyStateView({
          title: '未匹配到字典条目',
          subtitle: '请尝试清空搜索词或切换分类',
          actionLabel: '重置筛选',
          onAction: () => {
            this.dictQuery = '';
            this.dictFilter = '全部';
          }
        })
      } else {
        ForEach(this.getFilteredDict(), (entry: DictEntry) => {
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
