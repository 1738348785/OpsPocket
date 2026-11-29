import { router } from '@kit.ArkUI';
import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { AppColors } from '../../common/Constants';
import { copyToClipboard, formatTimestamp, showToast } from '../../common/Utils';
import { ToolHistoryDao } from '../../database/ToolHistoryDao';

interface CalcParams {
  tab?: number;
}

@Entry
@Component
struct OpsCalcPage {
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

  // 3: Encode & Hash
  @State rawText: string = 'opspocket';
  @State encodedOutput: string = '';
  @State tsInput: string = `${Math.floor(Date.now() / 1000)}`;
  @State tsOutput: string = formatTimestamp(Date.now());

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
    return `Cron 计划：分(${this.cronMin}) 时(${this.cronHour}) 日(${this.cronDom}) 月(${this.cronMon}) 周(${this.cronDow})`;
  }

  private ipToInt(ip: string): number {
    const parts: string[] = ip.trim().split('.');
    if (parts.length !== 4) {
      return -1;
    }
    let acc: number = 0;
    for (let i = 0; i < 4; i++) {
      const n: number = parseInt(parts[i], 10);
      if (isNaN(n) || n < 0 || n > 255) {
        return -1;
      }
      acc = ((acc << 8) | n) >>> 0;
    }
    return acc;
  }

  private intToIp(val: number): string {
    const u: number = val >>> 0;
    return `${(u >>> 24) & 255}.${(u >>> 16) & 255}.${(u >>> 8) & 255}.${u & 255}`;
  }

  private computeCidrSummary(): string {
    const ipInt: number = this.ipToInt(this.cidrIp);
    if (ipInt < 0) {
      return '请输入合法 IPv4 地址（例如 192.168.1.100）';
    }
    const p: number = this.cidrPrefix;
    const mask: number = p === 0 ? 0 : ((0xffffffff << (32 - p)) >>> 0);
    const network: number = (ipInt & mask) >>> 0;
    const broadcast: number = (network | (~mask >>> 0)) >>> 0;
    const total: number = p >= 31 ? (p === 32 ? 1 : 2) : Math.pow(2, 32 - p) - 2;
    const firstHost: string = p >= 31 ? this.intToIp(network) : this.intToIp((network + 1) >>> 0);
    const lastHost: string = p >= 31 ? this.intToIp(broadcast) : this.intToIp((broadcast - 1) >>> 0);
    return `子网掩码：${this.intToIp(mask)}\n网络地址：${this.intToIp(network)}\n广播地址：${this.intToIp(broadcast)}\n可用范围：${firstHost} ~ ${lastHost}\n可用主机数：${total}`;
  }

  private stringToUtf8Bytes(str: string): Uint8Array {
    const bytes: number[] = [];
    for (let i = 0; i < str.length; i++) {
      const code: number = str.charCodeAt(i);
      if (code < 0x80) {
        bytes.push(code);
      } else if (code < 0x800) {
        bytes.push(0xc0 | (code >> 6), 0x80 | (code & 0x3f));
      } else {
        bytes.push(0xe0 | (code >> 12), 0x80 | ((code >> 6) & 0x3f), 0x80 | (code & 0x3f));
      }
    }
    return new Uint8Array(bytes);
  }

  private toBase64(str: string): string {
    const table: string = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
    const bytes: Uint8Array = this.stringToUtf8Bytes(str);
    let out: string = '';
    for (let i = 0; i < bytes.length; i += 3) {
      const b0: number = bytes[i];
      const b1: number = i + 1 < bytes.length ? bytes[i + 1] : 0;
      const b2: number = i + 2 < bytes.length ? bytes[i + 2] : 0;
      const triplet: number = (b0 << 16) | (b1 << 8) | b2;
      out += table.charAt((triplet >> 18) & 63);
      out += table.charAt((triplet >> 12) & 63);
      out += i + 1 < bytes.length ? table.charAt((triplet >> 6) & 63) : '=';
      out += i + 2 < bytes.length ? table.charAt(triplet & 63) : '=';
    }
    return out;
  }

  private async computeSha256(text: string): Promise<void> {
    try {
      const md: cryptoFramework.Md = cryptoFramework.createMd('SHA256');
      const dataBlob: cryptoFramework.DataBlob = { data: this.stringToUtf8Bytes(text) };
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
        inputSummary: `SHA-256("${text}")`,
        outputSummary: hex,
        createdAt: Date.now()
      });
      showToast('已计算 SHA-256 并记录历史');
    } catch (err) {
      showToast(`哈希计算异常: ${JSON.stringify(err)}`);
    }
  }

  private async saveHistory(toolType: 'chmod' | 'cron' | 'cidr', input: string, output: string): Promise<void> {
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
          .backgroundColor(AppColors.BG_PAGE)
          .fontColor(AppColors.TEXT_PRIMARY)
          .onClick(() => {
            router.back();
          })
        Text('运维触控计算器合集')
          .fontSize(17)
          .fontWeight(FontWeight.Bold)
          .fontColor(AppColors.TEXT_PRIMARY)
          .layoutWeight(1)
      }
      .width('100%')
      .padding({ left: 14, right: 14, top: 12, bottom: 10 })
      .backgroundColor(AppColors.BG_CARD)

      // 4-Segment Tabs
      Row({ space: 6 }) {
        ForEach(['chmod', 'Cron', 'CIDR', '编码/哈希'], (label: string, idx: number) => {
          Button(label)
            .layoutWeight(1)
            .height(34)
            .fontSize(12)
            .backgroundColor(this.activeTab === idx ? AppColors.PRIMARY : AppColors.BG_CARD)
            .fontColor(this.activeTab === idx ? Color.White : AppColors.TEXT_SECONDARY)
            .onClick(() => {
              this.activeTab = idx;
            })
        }, (label: string) => label)
      }
      .padding({ left: 14, right: 14, top: 10, bottom: 4 })

      Scroll() {
        Column({ space: 14 }) {
          if (this.activeTab === 0) {
            this.ChmodPanel()
          } else if (this.activeTab === 1) {
            this.CronPanel()
          } else if (this.activeTab === 2) {
            this.CidrPanel()
          } else {
            this.HashPanel()
          }
        }
        .padding(14)
      }
      .layoutWeight(1)
    }
    .width('100%')
    .height('100%')
    .backgroundColor(AppColors.BG_PAGE)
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
        Button('755 (脚本可执行)')
          .layoutWeight(1)
          .height(32)
          .fontSize(11)
          .backgroundColor(AppColors.PRIMARY_LIGHT)
          .fontColor(AppColors.PRIMARY)
          .onClick(() => {
            this.ownerR = true; this.ownerW = true; this.ownerX = true;
            this.groupR = true; this.groupW = false; this.groupX = true;
            this.otherR = true; this.otherW = false; this.otherX = true;
          })
        Button('644 (标准配置)')
          .layoutWeight(1)
          .height(32)
          .fontSize(11)
          .backgroundColor(AppColors.PRIMARY_LIGHT)
          .fontColor(AppColors.PRIMARY)
          .onClick(() => {
            this.ownerR = true; this.ownerW = true; this.ownerX = false;
            this.groupR = true; this.groupW = false; this.groupX = false;
            this.otherR = true; this.otherW = false; this.otherX = false;
          })
        Button('600 (私钥安全)')
          .layoutWeight(1)
          .height(32)
          .fontSize(11)
          .backgroundColor(AppColors.PRIMARY_LIGHT)
          .fontColor(AppColors.PRIMARY)
          .onClick(() => {
            this.ownerR = true; this.ownerW = true; this.ownerX = false;
            this.groupR = false; this.groupW = false; this.groupX = false;
            this.otherR = false; this.otherW = false; this.otherX = false;
          })
      }

      Column({ space: 10 }) {
        Row() {
          Text('角色').layoutWeight(1).fontSize(13).fontWeight(FontWeight.Bold)
          Text('读(4)').width(60).textAlign(TextAlign.Center).fontSize(12)
          Text('写(2)').width(60).textAlign(TextAlign.Center).fontSize(12)
          Text('执行(1)').width(60).textAlign(TextAlign.Center).fontSize(12)
        }
        Row() {
          Text('Owner 拥有者').layoutWeight(1).fontSize(13)
          Checkbox().select(this.ownerR).width(60).onChange((v: boolean) => { this.ownerR = v; })
          Checkbox().select(this.ownerW).width(60).onChange((v: boolean) => { this.ownerW = v; })
          Checkbox().select(this.ownerX).width(60).onChange((v: boolean) => { this.ownerX = v; })
        }
        Row() {
          Text('Group 同组').layoutWeight(1).fontSize(13)
          Checkbox().select(this.groupR).width(60).onChange((v: boolean) => { this.groupR = v; })
          Checkbox().select(this.groupW).width(60).onChange((v: boolean) => { this.groupW = v; })
          Checkbox().select(this.groupX).width(60).onChange((v: boolean) => { this.groupX = v; })
        }
        Row() {
          Text('Other 其他').layoutWeight(1).fontSize(13)
          Checkbox().select(this.otherR).width(60).onChange((v: boolean) => { this.otherR = v; })
          Checkbox().select(this.otherW).width(60).onChange((v: boolean) => { this.otherW = v; })
          Checkbox().select(this.otherX).width(60).onChange((v: boolean) => { this.otherX = v; })
        }
      }
      .width('100%')
      .padding(14)
      .backgroundColor(AppColors.BG_CARD)
      .borderRadius(12)

      Row({ space: 8 }) {
        Button('复制命令')
          .layoutWeight(1)
          .height(38)
          .backgroundColor(AppColors.BG_CARD)
          .fontColor(AppColors.TEXT_PRIMARY)
          .onClick(() => {
            copyToClipboard(`chmod ${this.getChmodOctal()} `, '已复制 chmod 命令');
          })
        Button('保存记录')
          .layoutWeight(1)
          .height(38)
          .backgroundColor(AppColors.PRIMARY)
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
        .fontColor(AppColors.PRIMARY)
        .backgroundColor(AppColors.PRIMARY_LIGHT)
        .borderRadius(10)

      Row({ space: 8 }) {
        Button('每5分钟')
          .layoutWeight(1)
          .height(32)
          .fontSize(11)
          .backgroundColor(AppColors.BG_CARD)
          .fontColor(AppColors.TEXT_PRIMARY)
          .onClick(() => {
            this.cronMin = '*/5'; this.cronHour = '*'; this.cronDom = '*'; this.cronMon = '*'; this.cronDow = '*';
          })
        Button('每天03:00')
          .layoutWeight(1)
          .height(32)
          .fontSize(11)
          .backgroundColor(AppColors.BG_CARD)
          .fontColor(AppColors.TEXT_PRIMARY)
          .onClick(() => {
            this.cronMin = '0'; this.cronHour = '3'; this.cronDom = '*'; this.cronMon = '*'; this.cronDow = '*';
          })
        Button('每周一09:00')
          .layoutWeight(1)
          .height(32)
          .fontSize(11)
          .backgroundColor(AppColors.BG_CARD)
          .fontColor(AppColors.TEXT_PRIMARY)
          .onClick(() => {
            this.cronMin = '0'; this.cronHour = '9'; this.cronDom = '*'; this.cronMon = '*'; this.cronDow = '1';
          })
      }

      Column({ space: 8 }) {
        Row({ space: 8 }) {
          TextInput({ placeholder: '分', text: this.cronMin }).layoutWeight(1).height(38).onChange((v: string) => { this.cronMin = v; })
          TextInput({ placeholder: '时', text: this.cronHour }).layoutWeight(1).height(38).onChange((v: string) => { this.cronHour = v; })
          TextInput({ placeholder: '日', text: this.cronDom }).layoutWeight(1).height(38).onChange((v: string) => { this.cronDom = v; })
          TextInput({ placeholder: '月', text: this.cronMon }).layoutWeight(1).height(38).onChange((v: string) => { this.cronMon = v; })
          TextInput({ placeholder: '周', text: this.cronDow }).layoutWeight(1).height(38).onChange((v: string) => { this.cronDow = v; })
        }
        Text('顺序：分 (0-59)  时 (0-23)  日 (1-31)  月 (1-12)  周 (0-6)')
          .fontSize(11)
          .fontColor(AppColors.TEXT_MUTED)
      }
      .padding(12)
      .backgroundColor(AppColors.BG_CARD)
      .borderRadius(12)

      Row({ space: 8 }) {
        Button('复制 Cron')
          .layoutWeight(1)
          .height(38)
          .backgroundColor(AppColors.BG_CARD)
          .fontColor(AppColors.TEXT_PRIMARY)
          .onClick(() => {
            copyToClipboard(this.getCronExpr(), '已复制 Cron 表达式');
          })
        Button('保存记录')
          .layoutWeight(1)
          .height(38)
          .backgroundColor(AppColors.PRIMARY)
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
          .onChange((v: string) => {
            this.cidrIp = v;
          })

        Row() {
          Text(`掩码位：/${this.cidrPrefix}`)
            .fontSize(14)
            .fontWeight(FontWeight.Bold)
            .fontColor(AppColors.TEXT_PRIMARY)
          Blank()
          Text('拖动滑块 (1 ~ 32)').fontSize(11).fontColor(AppColors.TEXT_MUTED)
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
      .backgroundColor(AppColors.BG_CARD)
      .borderRadius(12)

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
          .backgroundColor(AppColors.BG_CARD)
          .fontColor(AppColors.TEXT_PRIMARY)
          .onClick(() => {
            copyToClipboard(this.computeCidrSummary(), '已复制子网计算结果');
          })
        Button('保存记录')
          .layoutWeight(1)
          .height(38)
          .backgroundColor(AppColors.PRIMARY)
          .fontColor(Color.White)
          .onClick(() => {
            this.saveHistory('cidr', `${this.cidrIp}/${this.cidrPrefix}`, this.computeCidrSummary().replace(/\n/g, ' | '));
          })
      }
    }
  }

  @Builder
  HashPanel() {
    Column({ space: 12 }) {
      Column({ space: 10 }) {
        Text('Base64 / URL / SHA-256 摘要（CryptoArchitectureKit）')
          .fontSize(14)
          .fontWeight(FontWeight.Bold)
          .fontColor(AppColors.TEXT_PRIMARY)

        TextArea({ placeholder: '输入待编码或哈希的文本...', text: this.rawText })
          .height(80)
          .onChange((v: string) => {
            this.rawText = v;
          })

        Row({ space: 8 }) {
          Button('Base64')
            .layoutWeight(1)
            .height(34)
            .fontSize(12)
            .backgroundColor(AppColors.PRIMARY_LIGHT)
            .fontColor(AppColors.PRIMARY)
            .onClick(() => {
              this.encodedOutput = this.toBase64(this.rawText);
            })
          Button('URL编码')
            .layoutWeight(1)
            .height(34)
            .fontSize(12)
            .backgroundColor(AppColors.PRIMARY_LIGHT)
            .fontColor(AppColors.PRIMARY)
            .onClick(() => {
              this.encodedOutput = encodeURIComponent(this.rawText);
            })
          Button('SHA-256')
            .layoutWeight(1)
            .height(34)
            .fontSize(12)
            .backgroundColor(AppColors.PRIMARY)
            .fontColor(Color.White)
            .onClick(() => {
              this.computeSha256(this.rawText);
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
      .backgroundColor(AppColors.BG_CARD)
      .borderRadius(12)
      .alignItems(HorizontalAlign.Start)

      Column({ space: 10 }) {
        Text('Unix 时间戳 ↔ 日期互转')
          .fontSize(14)
          .fontWeight(FontWeight.Bold)
          .fontColor(AppColors.TEXT_PRIMARY)

        Row({ space: 8 }) {
          TextInput({ placeholder: '输入10位或13位时间戳', text: this.tsInput })
            .layoutWeight(1)
            .height(38)
            .type(InputType.Number)
            .onChange((v: string) => {
              this.tsInput = v;
            })
          Button('转换')
            .height(38)
            .fontSize(12)
            .backgroundColor(AppColors.PRIMARY)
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

        Text(`对应时间：${this.tsOutput}`)
          .fontSize(13)
          .fontFamily('monospace')
          .fontColor(AppColors.CYAN)
      }
      .width('100%')
      .padding(14)
      .backgroundColor(AppColors.BG_CARD)
      .borderRadius(12)
      .alignItems(HorizontalAlign.Start)
    }
  }
}
