import { router } from '@kit.ArkUI';
import { http } from '@kit.NetworkKit';
import sshNative, {
  LocalDnsResult,
  LocalPortScanEntry,
  LocalPortScanResult
} from 'libopspocket_ssh.so';
import { AppColors } from '../../common/Constants';
import { formatLatencyMs, getPortServiceLabel, parsePortSpec } from '../../common/LocalShellParser';
import { ThemePalette, getCardShadow, getPalette } from '../../common/ThemeManager';
import { copyToClipboard, formatErrorMessage, showToast } from '../../common/Utils';
import { ToolHistoryDao } from '../../database/ToolHistoryDao';
import { PortProbeResult } from '../../model/ToolHistoryModel';
import { inspectTlsEndpoint, TlsInspectResult } from '../../services/TlsInspectService';

interface ProbeParams {
  host?: string;
  port?: number;
  mode?: string;
}

interface BatchPortItem {
  port: number;
  service: string;
  status: string;
  latencyMs: number;
  banner: string;
}

interface LabelValueRow {
  label: string;
  value: string;
  copyable: boolean;
}

interface DnsRecordRow {
  family: string;
  address: string;
}

const PRESET_COMMON_7: string = '22,80,443,3306,5432,6379,8080';
const PRESET_TOP_19: string = '21,22,23,25,53,80,110,143,443,465,587,993,1433,3306,3389,5432,6379,8080,8443';

@Entry
@Component
struct NetProbePage {
  @StorageProp('darkMode') isDark: boolean = false;
  @State probeMode: string = 'tcp';

  // TCP tab
  @State targetHost: string = '127.0.0.1';
  @State targetPort: string = '22';
  @State scanPortSpec: string = PRESET_COMMON_7;
  @State isProbing: boolean = false;
  @State isBatchScanning: boolean = false;
  @State lastResult: PortProbeResult | null = null;
  @State scanResolvedIp: string = '';
  @State batchResults: BatchPortItem[] = [];

  // HTTP tab
  @State targetUrl: string = 'https://www.baidu.com';
  @State httpResult: PortProbeResult | null = null;
  @State httpTimingRows: LabelValueRow[] = [];

  // DNS tab
  @State dnsHost: string = 'api.deepseek.com';
  @State dnsFamily: string = 'all';
  @State isDnsLoading: boolean = false;
  @State dnsResult: LocalDnsResult | null = null;
  @State dnsRows: DnsRecordRow[] = [];

  // TLS tab
  @State tlsHost: string = 'www.baidu.com';
  @State tlsPort: string = '443';
  @State isTlsLoading: boolean = false;
  @State tlsResult: TlsInspectResult | null = null;
  @State tlsCertRows: LabelValueRow[] = [];

  private readonly commonPorts: number[] = [22, 80, 443, 3306, 5432, 6379, 8080];
  private isDisposed: boolean = false;

  private palette(): ThemePalette {
    return getPalette(this.isDark);
  }

  aboutToAppear(): void {
    this.isDisposed = false;
    const rawParams: Object | undefined = router.getParams();
    if (rawParams !== undefined) {
      const p: ProbeParams = rawParams as ProbeParams;
      if (p.host !== undefined && p.host !== '') {
        this.targetHost = p.host;
        this.dnsHost = p.host;
        this.tlsHost = p.host;
      }
      if (p.port !== undefined && p.port > 0) {
        this.targetPort = `${p.port}`;
      }
      if (p.mode === 'tcp' || p.mode === 'http' || p.mode === 'dns' || p.mode === 'tls') {
        this.probeMode = p.mode;
      }
    }
  }

  aboutToDisappear(): void {
    this.isDisposed = true;
  }

  private async runTcpProbe(): Promise<void> {
    const hostStr: string = this.targetHost.trim();
    const portNum: number = parseInt(this.targetPort.trim(), 10);
    if (hostStr === '' || isNaN(portNum) || portNum <= 0 || portNum > 65535) {
      showToast('请输入有效的 IP/域名和端口 (1-65535)');
      return;
    }
    this.isProbing = true;
    try {
      const scanRes: LocalPortScanResult = await sshNative.localScanPorts(hostStr, [portNum], 4000);
      if (this.isDisposed) {
        return;
      }
      const svc: string = getPortServiceLabel(portNum);
      let result: PortProbeResult;
      if (!scanRes.ok || scanRes.results.length === 0) {
        result = {
          ok: false,
          target: `${hostStr}:${portNum}`,
          latencyMs: 0,
          detail: scanRes.error !== '' ? scanRes.error : '无法解析目标主机或建立连接'
        };
      } else {
        const entry: LocalPortScanEntry = scanRes.results[0];
        const ipTag: string = scanRes.resolvedIp !== '' && scanRes.resolvedIp !== hostStr
          ? ` (${scanRes.resolvedIp})`
          : '';
        const rttText: string = formatLatencyMs(entry.latencyMs);
        if (entry.status === 'open') {
          const bannerPart: string = entry.banner !== '' ? `\nBanner: ${entry.banner}` : '';
          result = {
            ok: true,
            target: `${hostStr}${ipTag}:${portNum} [${svc}]`,
            latencyMs: Math.round(entry.latencyMs),
            detail: `TCP 三次握手成功，往返延迟 ${rttText}${bannerPart}`
          };
        } else if (entry.status === 'closed') {
          result = {
            ok: false,
            target: `${hostStr}${ipTag}:${portNum} [${svc}]`,
            latencyMs: Math.round(entry.latencyMs),
            detail: `端口已关闭（Connection Refused，往返 ${rttText}）`
          };
        } else {
          result = {
            ok: false,
            target: `${hostStr}${ipTag}:${portNum} [${svc}]`,
            latencyMs: Math.round(entry.latencyMs),
            detail: `连接超时（${rttText}），目标主机不可达或被防火墙/安全组丢弃`
          };
        }
      }
      this.lastResult = result;
      await ToolHistoryDao.insert({
        id: 0,
        toolType: 'probe',
        inputSummary: `TCP ${hostStr}:${portNum}`,
        outputSummary: result.detail.replace(/\n/g, ' · '),
        createdAt: Date.now()
      });
      showToast(result.ok ? `TCP ${portNum} 连通` : `TCP ${portNum} 不可达`);
    } catch (err) {
      if (!this.isDisposed) {
        this.lastResult = {
          ok: false,
          target: `${hostStr}:${portNum}`,
          latencyMs: 0,
          detail: `原生探测异常: ${formatErrorMessage(err, '未知错误')}`
        };
      }
    } finally {
      this.isProbing = false;
    }
  }

  private async runBatchScan(specOverride?: string): Promise<void> {
    const hostStr: string = this.targetHost.trim();
    if (hostStr === '' || this.isProbing || this.isBatchScanning) {
      showToast('请先输入目标 IP 或域名');
      return;
    }
    const spec: string = (specOverride !== undefined ? specOverride : this.scanPortSpec).trim();
    const ports: number[] = parsePortSpec(spec !== '' ? spec : PRESET_COMMON_7, 64);
    if (ports.length === 0) {
      showToast('端口格式无效，请使用如 22,80,443,8000-8010');
      return;
    }
    this.isBatchScanning = true;
    this.lastResult = null;
    this.batchResults = [];
    this.scanResolvedIp = '';
    try {
      const scanRes: LocalPortScanResult = await sshNative.localScanPorts(hostStr, ports, 1800);
      if (this.isDisposed) {
        return;
      }
      if (!scanRes.ok) {
        this.lastResult = {
          ok: false,
          target: hostStr,
          latencyMs: 0,
          detail: scanRes.error !== '' ? scanRes.error : '批量端口扫描失败'
        };
        showToast('批量扫描失败');
        return;
      }
      this.scanResolvedIp = scanRes.resolvedIp;
      const items: BatchPortItem[] = [];
      const openLabels: string[] = [];
      for (let i = 0; i < scanRes.results.length; i++) {
        const entry: LocalPortScanEntry = scanRes.results[i];
        const svc: string = getPortServiceLabel(entry.port);
        items.push({
          port: entry.port,
          service: svc,
          status: entry.status,
          latencyMs: entry.latencyMs,
          banner: entry.banner
        });
        if (entry.status === 'open') {
          openLabels.push(`${entry.port}(${svc})`);
        }
      }
      this.batchResults = items;
      await ToolHistoryDao.insert({
        id: 0,
        toolType: 'probe',
        inputSummary: `端口扫描 ${hostStr} (${ports.length}p)`,
        outputSummary: openLabels.length > 0 ? `开放端口: ${openLabels.join(', ')}` : `扫描 ${ports.length} 个端口，无开放端口`,
        createdAt: Date.now()
      });
      showToast(`扫描完成，发现 ${openLabels.length} 个开放端口`);
    } catch (err) {
      if (!this.isDisposed) {
        showToast(`扫描失败: ${formatErrorMessage(err, '原生引擎异常')}`);
      }
    } finally {
      this.isBatchScanning = false;
    }
  }

  private async runHttpProbe(): Promise<void> {
    const urlStr: string = this.targetUrl.trim();
    if (!urlStr.startsWith('http://') && !urlStr.startsWith('https://')) {
      showToast('请输入 http:// 或 https:// 开头的 URL');
      return;
    }
    this.isProbing = true;
    this.httpTimingRows = [];
    const startMs: number = Date.now();
    const req: http.HttpRequest = http.createHttp();
    try {
      const resp: http.HttpResponse = await req.request(urlStr, {
        method: http.RequestMethod.GET,
        connectTimeout: 5000,
        readTimeout: 8000
      });
      const rtt: number = Date.now() - startMs;
      const ok: boolean = resp.responseCode >= 200 && resp.responseCode < 400;
      const timingRows: LabelValueRow[] = [];
      if (resp.performanceTiming !== undefined) {
        const pt: http.PerformanceTiming = resp.performanceTiming;
        const dnsDur: number = Math.max(0, pt.dnsTiming);
        const tcpDur: number = pt.tcpTiming > dnsDur ? pt.tcpTiming - dnsDur : 0;
        const tlsDur: number = pt.tlsTiming > pt.tcpTiming ? pt.tlsTiming - pt.tcpTiming : 0;
        const ttfb: number = pt.firstReceiveTiming > 0 ? pt.firstReceiveTiming : rtt;
        timingRows.push({ label: 'DNS', value: formatLatencyMs(dnsDur), copyable: false });
        timingRows.push({ label: 'TCP', value: formatLatencyMs(tcpDur), copyable: false });
        timingRows.push({ label: 'TLS', value: urlStr.startsWith('https://') && tlsDur > 0 ? formatLatencyMs(tlsDur) : '-', copyable: false });
        timingRows.push({ label: 'TTFB', value: formatLatencyMs(ttfb), copyable: false });
      }
      const result: PortProbeResult = {
        ok: ok,
        target: urlStr,
        latencyMs: rtt,
        detail: `HTTP 状态码 ${resp.responseCode} · 总耗时 ${rtt} ms`
      };
      if (!this.isDisposed) {
        this.httpResult = result;
        this.httpTimingRows = timingRows;
      }
      await ToolHistoryDao.insert({
        id: 0,
        toolType: 'probe',
        inputSummary: `HTTP ${urlStr}`,
        outputSummary: `状态 ${resp.responseCode} · ${rtt} ms`,
        createdAt: Date.now()
      });
      showToast(`HTTP ${resp.responseCode} (${rtt}ms)`);
    } catch (err) {
      const rtt: number = Date.now() - startMs;
      const errMsg: string = formatErrorMessage(err, '连接超时或不可达');
      if (!this.isDisposed) {
        this.httpResult = {
          ok: false,
          target: urlStr,
          latencyMs: rtt,
          detail: `HTTP 请求失败: ${errMsg}`
        };
      }
      try {
        await ToolHistoryDao.insert({
          id: 0,
          toolType: 'probe',
          inputSummary: `HTTP ${urlStr}`,
          outputSummary: `请求失败 (${rtt} ms): ${errMsg}`,
          createdAt: Date.now()
        });
      } catch (_dbErr) {
        // Ignore history error
      }
    } finally {
      req.destroy();
      this.isProbing = false;
    }
  }

  private async runDnsLookup(): Promise<void> {
    const cleanHost: string = this.dnsHost.trim();
    if (cleanHost === '') {
      showToast('请输入要解析的域名');
      return;
    }
    this.isDnsLoading = true;
    this.dnsRows = [];
    try {
      const res: LocalDnsResult = await sshNative.localDnsResolve(cleanHost, this.dnsFamily);
      if (this.isDisposed) {
        return;
      }
      this.dnsResult = res;
      const rows: DnsRecordRow[] = [];
      if (res.ok) {
        for (let i = 0; i < res.addresses.length; i++) {
          rows.push({
            family: i < res.families.length ? res.families[i] : 'IP',
            address: res.addresses[i]
          });
        }
      }
      this.dnsRows = rows;
      await ToolHistoryDao.insert({
        id: 0,
        toolType: 'probe',
        inputSummary: `DNS ${cleanHost} (${this.dnsFamily.toUpperCase()})`,
        outputSummary: res.ok
          ? `${rows.length} 条记录 (${formatLatencyMs(res.latencyMs)}): ${res.addresses.slice(0, 3).join(', ')}`
          : `解析失败: ${res.error}`,
        createdAt: Date.now()
      });
      showToast(res.ok ? `解析到 ${rows.length} 条记录` : 'DNS 解析失败');
    } catch (err) {
      if (!this.isDisposed) {
        showToast(`DNS 解析异常: ${formatErrorMessage(err, '未知错误')}`);
      }
    } finally {
      this.isDnsLoading = false;
    }
  }

  private async runTlsInspect(): Promise<void> {
    const cleanHost: string = this.tlsHost.trim();
    if (cleanHost === '') {
      showToast('请输入 HTTPS/TLS 目标域名或 IP');
      return;
    }
    this.isTlsLoading = true;
    this.tlsCertRows = [];
    try {
      const res: TlsInspectResult = await inspectTlsEndpoint(cleanHost, this.tlsPort.trim(), 6000);
      if (this.isDisposed) {
        return;
      }
      this.tlsResult = res;
      const rows: LabelValueRow[] = [];
      if (res.ok && res.cert !== null && res.cert.ok) {
        rows.push({ label: '加密套件 Cipher', value: res.cipherSuite, copyable: false });
        rows.push({ label: '证书主题 Subject', value: res.cert.subject, copyable: true });
        rows.push({ label: '签发机构 Issuer', value: res.cert.issuer, copyable: false });
        rows.push({ label: '有效期限 Valid', value: `${res.cert.notBefore}  ~  ${res.cert.notAfter}`, copyable: false });
        rows.push({ label: '序列号 Serial', value: res.cert.serialHex, copyable: true });
        rows.push({ label: 'SHA-256 指纹（点击复制）', value: res.cert.sha256Fingerprint, copyable: true });
      }
      this.tlsCertRows = rows;
      const summary: string = res.ok
        ? (res.cert !== null && res.cert.ok
          ? `${res.protocol} · ${res.cert.isExpired ? '已过期' : '剩余 ' + res.cert.daysRemaining + ' 天'} (${res.latencyMs} ms)`
          : `${res.protocol} (${res.latencyMs} ms)`)
        : `TLS 失败: ${res.error}`;
      await ToolHistoryDao.insert({
        id: 0,
        toolType: 'probe',
        inputSummary: `TLS ${res.host !== '' ? res.host : cleanHost}:${res.port}`,
        outputSummary: summary,
        createdAt: Date.now()
      });
      showToast(res.ok ? `TLS 握手成功 (${res.latencyMs}ms)` : 'TLS 检测失败');
    } finally {
      this.isTlsLoading = false;
    }
  }

  private countBatchByStatus(status: string): number {
    let cnt: number = 0;
    for (let i = 0; i < this.batchResults.length; i++) {
      if (this.batchResults[i].status === status) {
        cnt += 1;
      }
    }
    return cnt;
  }

  private statusBadgeLabel(b: BatchPortItem): string {
    if (b.status === 'open') {
      return `OPEN · ${formatLatencyMs(b.latencyMs)}`;
    }
    if (b.status === 'closed') {
      return `CLOSED · ${formatLatencyMs(b.latencyMs)}`;
    }
    return 'TIMEOUT';
  }

  private statusBadgeBg(status: string): string {
    if (status === 'open') {
      return this.palette().successBg;
    }
    if (status === 'closed') {
      return this.palette().dangerBg;
    }
    return this.palette().bgInput;
  }

  private statusBadgeColor(status: string): string {
    if (status === 'open') {
      return AppColors.SUCCESS;
    }
    if (status === 'closed') {
      return AppColors.DANGER;
    }
    return this.palette().textMuted;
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
        Text('原生网络诊断套件')
          .fontSize(17)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.palette().textPrimary)
          .layoutWeight(1)
      }
      .width('100%')
      .padding({ left: 14, right: 14, top: 12, bottom: 10 })
      .backgroundColor(this.palette().bgCard)

      Scroll() {
        Column({ space: 14 }) {
          // 4-in-1 Mode Switcher
          Row({ space: 6 }) {
            Button('TCP 扫描')
              .layoutWeight(1)
              .height(35)
              .fontSize(12)
              .padding({ left: 4, right: 4 })
              .backgroundColor(this.probeMode === 'tcp' ? this.palette().primary : this.palette().bgCard)
              .fontColor(this.probeMode === 'tcp' ? Color.White : this.palette().textSecondary)
              .onClick(() => {
                this.probeMode = 'tcp';
              })

            Button('HTTP 存活')
              .layoutWeight(1)
              .height(35)
              .fontSize(12)
              .padding({ left: 4, right: 4 })
              .backgroundColor(this.probeMode === 'http' ? this.palette().primary : this.palette().bgCard)
              .fontColor(this.probeMode === 'http' ? Color.White : this.palette().textSecondary)
              .onClick(() => {
                this.probeMode = 'http';
              })

            Button('DNS 解析')
              .layoutWeight(1)
              .height(35)
              .fontSize(12)
              .padding({ left: 4, right: 4 })
              .backgroundColor(this.probeMode === 'dns' ? this.palette().primary : this.palette().bgCard)
              .fontColor(this.probeMode === 'dns' ? Color.White : this.palette().textSecondary)
              .onClick(() => {
                this.probeMode = 'dns';
              })

            Button('TLS 证书')
              .layoutWeight(1)
              .height(35)
              .fontSize(12)
              .padding({ left: 4, right: 4 })
              .backgroundColor(this.probeMode === 'tls' ? this.palette().primary : this.palette().bgCard)
              .fontColor(this.probeMode === 'tls' ? Color.White : this.palette().textSecondary)
              .onClick(() => {
                this.probeMode = 'tls';
              })
          }
          .width('100%')

          // ================= TAB 1: TCP SCAN =================
          if (this.probeMode === 'tcp') {
            Column({ space: 10 }) {
              TextInput({ placeholder: '目标 IPv4 / IPv6 或域名', text: this.targetHost })
                .height(42)
                .fontColor(this.palette().textPrimary)
                .placeholderColor(this.palette().textMuted)
                .backgroundColor(this.palette().bgInput)
                .onChange((val: string) => {
                  this.targetHost = val;
                })

              Row({ space: 8 }) {
                TextInput({ placeholder: '单端口 (1-65535)', text: this.targetPort })
                  .layoutWeight(1)
                  .height(42)
                  .type(InputType.Number)
                  .fontColor(this.palette().textPrimary)
                  .placeholderColor(this.palette().textMuted)
                  .backgroundColor(this.palette().bgInput)
                  .onChange((val: string) => {
                    this.targetPort = val;
                  })

                Button(this.isProbing ? '探测中...' : '单端口探测')
                  .height(42)
                  .fontSize(13)
                  .backgroundColor(this.palette().primary)
                  .fontColor(Color.White)
                  .enabled(!this.isProbing && !this.isBatchScanning && this.targetHost.trim() !== '' && this.targetPort.trim() !== '')
                  .onClick(() => {
                    this.runTcpProbe();
                  })
              }
              .width('100%')

              Scroll() {
                Row({ space: 6 }) {
                  ForEach(this.commonPorts, (p: number) => {
                    Text(`${p} ${getPortServiceLabel(p)}`)
                      .fontSize(11)
                      .padding({ left: 9, right: 9, top: 5, bottom: 5 })
                      .borderRadius(12)
                      .backgroundColor(this.targetPort === `${p}` ? this.palette().primaryLight : this.palette().bgInput)
                      .fontColor(this.targetPort === `${p}` ? this.palette().primary : this.palette().textSecondary)
                      .onClick(() => {
                        this.targetPort = `${p}`;
                      })
                  }, (p: number) => `${p}`)
                }
              }
              .scrollable(ScrollDirection.Horizontal)
              .scrollBar(BarState.Off)
              .align(Alignment.Start)
              .width('100%')

              Divider().color(this.palette().border)

              Text('原生并发端口扫描 + Banner 识别（最多 64 端口）')
                .fontSize(12)
                .fontWeight(FontWeight.Medium)
                .fontColor(this.palette().textSecondary)

              TextInput({ placeholder: '端口列表或区间，如 22,80,443,8000-8010', text: this.scanPortSpec })
                .height(40)
                .fontSize(12)
                .fontFamily('monospace')
                .fontColor(this.palette().textPrimary)
                .placeholderColor(this.palette().textMuted)
                .backgroundColor(this.palette().bgInput)
                .onChange((val: string) => {
                  this.scanPortSpec = val;
                })

              Row({ space: 8 }) {
                Button('常用 7 端口')
                  .height(34)
                  .fontSize(12)
                  .backgroundColor(this.palette().bgInput)
                  .fontColor(this.palette().textSecondary)
                  .onClick(() => {
                    this.scanPortSpec = PRESET_COMMON_7;
                  })
                Button('Top 19 端口')
                  .height(34)
                  .fontSize(12)
                  .backgroundColor(this.palette().bgInput)
                  .fontColor(this.palette().textSecondary)
                  .onClick(() => {
                    this.scanPortSpec = PRESET_TOP_19;
                  })
                Blank()
                Button(this.isBatchScanning ? '扫描中...' : '开始并发扫描')
                  .height(36)
                  .fontSize(12)
                  .backgroundColor(this.palette().primaryLight)
                  .fontColor(this.palette().primary)
                  .enabled(!this.isProbing && !this.isBatchScanning && this.targetHost.trim() !== '')
                  .onClick(() => {
                    this.runBatchScan();
                  })
              }
              .width('100%')
            }
            .width('100%')
            .padding(14)
            .backgroundColor(this.palette().bgCard)
            .borderRadius(12)
            .shadow(getCardShadow(this.isDark))
            .alignItems(HorizontalAlign.Start)

            if (this.isProbing || this.isBatchScanning) {
              Row({ space: 10 }) {
                LoadingProgress().width(24).height(24).color(this.palette().primary)
                Text(this.isBatchScanning ? '正在调用 C++ 双栈引擎并发扫描端口并抓取 Banner...' : '正在建立原生 TCP 探测连接...')
                  .fontSize(13)
                  .fontColor(this.palette().textSecondary)
                  .layoutWeight(1)
              }
              .width('100%')
              .padding(14)
              .backgroundColor(this.palette().bgCard)
              .borderRadius(12)
            }

            if (this.lastResult !== null && !this.isProbing) {
              Column({ space: 8 }) {
                Row({ space: 8 }) {
                  Text(this.lastResult.ok ? 'OPEN' : 'FAILED')
                    .fontSize(11)
                    .fontWeight(FontWeight.Bold)
                    .padding({ left: 8, right: 8, top: 3, bottom: 3 })
                    .borderRadius(6)
                    .backgroundColor(this.lastResult.ok ? this.palette().successBg : this.palette().dangerBg)
                    .fontColor(this.lastResult.ok ? AppColors.SUCCESS : AppColors.DANGER)
                  Text(this.lastResult.target)
                    .fontSize(14)
                    .fontWeight(FontWeight.Bold)
                    .fontColor(this.palette().textPrimary)
                    .layoutWeight(1)
                }
                Text(this.lastResult.detail)
                  .fontSize(13)
                  .fontFamily('monospace')
                  .lineHeight(19)
                  .fontColor(this.palette().textSecondary)

                if (!this.lastResult.ok) {
                  Button('立即重试')
                    .height(34)
                    .fontSize(12)
                    .backgroundColor(AppColors.DANGER)
                    .fontColor(Color.White)
                    .onClick(() => {
                      this.runTcpProbe();
                    })
                }
              }
              .width('100%')
              .padding(14)
              .backgroundColor(this.palette().bgCard)
              .borderRadius(12)
              .shadow(getCardShadow(this.isDark))
              .alignItems(HorizontalAlign.Start)
            }

            if (this.batchResults.length > 0) {
              Column({ space: 8 }) {
                Row({ space: 8 }) {
                  Text(`端口扫描矩阵 (${this.targetHost}${this.scanResolvedIp !== '' && this.scanResolvedIp !== this.targetHost ? ' · ' + this.scanResolvedIp : ''})`)
                    .fontSize(14)
                    .fontWeight(FontWeight.Bold)
                    .fontColor(this.palette().textPrimary)
                    .layoutWeight(1)
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                }
                .width('100%')

                Text(`共 ${this.batchResults.length} 端口 · 开放 ${this.countBatchByStatus('open')} · 关闭 ${this.countBatchByStatus('closed')} · 超时 ${this.countBatchByStatus('timeout')}`)
                  .fontSize(11)
                  .fontColor(this.palette().textMuted)

                ForEach(this.batchResults, (b: BatchPortItem) => {
                  Column({ space: 4 }) {
                    Row({ space: 10 }) {
                      Text(`${b.port}`)
                        .width(52)
                        .fontSize(13)
                        .fontWeight(FontWeight.Bold)
                        .fontFamily('monospace')
                        .fontColor(this.palette().textPrimary)
                      Text(b.service)
                        .layoutWeight(1)
                        .fontSize(13)
                        .fontColor(this.palette().textSecondary)
                      Text(this.statusBadgeLabel(b))
                        .fontSize(11)
                        .fontWeight(FontWeight.Bold)
                        .fontFamily('monospace')
                        .padding({ left: 8, right: 8, top: 3, bottom: 3 })
                        .borderRadius(8)
                        .backgroundColor(this.statusBadgeBg(b.status))
                        .fontColor(this.statusBadgeColor(b.status))
                    }
                    .width('100%')

                    if (b.banner !== '') {
                      Text(`Banner: ${b.banner}`)
                        .width('100%')
                        .fontSize(11)
                        .fontFamily('monospace')
                        .fontColor(AppColors.TEXT_TERMINAL_CYAN)
                        .padding({ left: 8, right: 8, top: 4, bottom: 4 })
                        .backgroundColor(AppColors.BG_TERMINAL)
                        .borderRadius(6)
                        .maxLines(2)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                        .onClick(() => {
                          copyToClipboard(b.banner, '已复制服务 Banner');
                        })
                    }
                  }
                  .width('100%')
                  .padding({ top: 6, bottom: 6 })
                  .border({ width: { bottom: 0.5 }, color: this.palette().border })
                }, (b: BatchPortItem) => `${b.port}_${b.status}_${b.latencyMs}`)
              }
              .width('100%')
              .padding(14)
              .backgroundColor(this.palette().bgCard)
              .borderRadius(12)
              .shadow(getCardShadow(this.isDark))
              .alignItems(HorizontalAlign.Start)
            }
          }

          // ================= TAB 2: HTTP PROBE =================
          if (this.probeMode === 'http') {
            Column({ space: 10 }) {
              TextInput({ placeholder: '完整 URL（如 https://www.baidu.com）', text: this.targetUrl })
                .height(42)
                .fontColor(this.palette().textPrimary)
                .placeholderColor(this.palette().textMuted)
                .backgroundColor(this.palette().bgInput)
                .onChange((val: string) => {
                  this.targetUrl = val;
                })

              Button(this.isProbing ? '正在请求中...' : '检测 HTTP 存活与耗时分解')
                .width('100%')
                .height(42)
                .backgroundColor(this.palette().primary)
                .fontColor(Color.White)
                .enabled(!this.isProbing && this.targetUrl.trim() !== '')
                .onClick(() => {
                  this.runHttpProbe();
                })
            }
            .width('100%')
            .padding(14)
            .backgroundColor(this.palette().bgCard)
            .borderRadius(12)
            .shadow(getCardShadow(this.isDark))
            .alignItems(HorizontalAlign.Start)

            if (this.isProbing) {
              Row({ space: 10 }) {
                LoadingProgress().width(24).height(24).color(this.palette().primary)
                Text('正在发送 HTTP 请求并采集 DNS / TCP / TLS / TTFB 耗时...')
                  .fontSize(13)
                  .fontColor(this.palette().textSecondary)
                  .layoutWeight(1)
              }
              .width('100%')
              .padding(14)
              .backgroundColor(this.palette().bgCard)
              .borderRadius(12)
            }

            if (this.httpResult !== null && !this.isProbing) {
              Column({ space: 10 }) {
                Row({ space: 8 }) {
                  Text(this.httpResult.ok ? 'ALIVE' : 'ERROR')
                    .fontSize(11)
                    .fontWeight(FontWeight.Bold)
                    .padding({ left: 8, right: 8, top: 3, bottom: 3 })
                    .borderRadius(6)
                    .backgroundColor(this.httpResult.ok ? this.palette().successBg : this.palette().dangerBg)
                    .fontColor(this.httpResult.ok ? AppColors.SUCCESS : AppColors.DANGER)
                  Text(this.httpResult.target)
                    .fontSize(13)
                    .fontWeight(FontWeight.Bold)
                    .fontColor(this.palette().textPrimary)
                    .layoutWeight(1)
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                }
                Text(this.httpResult.detail)
                  .fontSize(13)
                  .fontColor(this.palette().textSecondary)

                if (this.httpTimingRows.length > 0) {
                  Row({ space: 6 }) {
                    ForEach(this.httpTimingRows, (row: LabelValueRow) => {
                      Column({ space: 2 }) {
                        Text(row.label)
                          .fontSize(10)
                          .fontColor(this.palette().textMuted)
                        Text(row.value)
                          .fontSize(12)
                          .fontWeight(FontWeight.Bold)
                          .fontFamily('monospace')
                          .fontColor(this.palette().textPrimary)
                      }
                      .layoutWeight(1)
                      .padding({ top: 8, bottom: 8, left: 6, right: 6 })
                      .backgroundColor(this.palette().bgInput)
                      .borderRadius(8)
                      .alignItems(HorizontalAlign.Center)
                    }, (row: LabelValueRow) => `${row.label}_${row.value}`)
                  }
                  .width('100%')
                }

                if (!this.httpResult.ok) {
                  Button('立即重试')
                    .height(34)
                    .fontSize(12)
                    .backgroundColor(AppColors.DANGER)
                    .fontColor(Color.White)
                    .onClick(() => {
                      this.runHttpProbe();
                    })
                }
              }
              .width('100%')
              .padding(14)
              .backgroundColor(this.palette().bgCard)
              .borderRadius(12)
              .shadow(getCardShadow(this.isDark))
              .alignItems(HorizontalAlign.Start)
            }
          }

          // ================= TAB 3: DNS RESOLVE =================
          if (this.probeMode === 'dns') {
            Column({ space: 10 }) {
              TextInput({ placeholder: '输入域名，例如 api.deepseek.com', text: this.dnsHost })
                .height(42)
                .fontColor(this.palette().textPrimary)
                .placeholderColor(this.palette().textMuted)
                .backgroundColor(this.palette().bgInput)
                .onChange((val: string) => {
                  this.dnsHost = val;
                })

              Row({ space: 8 }) {
                Button('ALL 双栈')
                  .layoutWeight(1)
                  .height(34)
                  .fontSize(12)
                  .backgroundColor(this.dnsFamily === 'all' ? this.palette().primaryLight : this.palette().bgInput)
                  .fontColor(this.dnsFamily === 'all' ? this.palette().primary : this.palette().textSecondary)
                  .onClick(() => {
                    this.dnsFamily = 'all';
                  })
                Button('IPv4 (A)')
                  .layoutWeight(1)
                  .height(34)
                  .fontSize(12)
                  .backgroundColor(this.dnsFamily === 'v4' ? this.palette().primaryLight : this.palette().bgInput)
                  .fontColor(this.dnsFamily === 'v4' ? this.palette().primary : this.palette().textSecondary)
                  .onClick(() => {
                    this.dnsFamily = 'v4';
                  })
                Button('IPv6 (AAAA)')
                  .layoutWeight(1)
                  .height(34)
                  .fontSize(12)
                  .backgroundColor(this.dnsFamily === 'v6' ? this.palette().primaryLight : this.palette().bgInput)
                  .fontColor(this.dnsFamily === 'v6' ? this.palette().primary : this.palette().textSecondary)
                  .onClick(() => {
                    this.dnsFamily = 'v6';
                  })
              }
              .width('100%')

              Button(this.isDnsLoading ? '正在解析...' : '原生 DNS 解析')
                .width('100%')
                .height(42)
                .backgroundColor(this.palette().primary)
                .fontColor(Color.White)
                .enabled(!this.isDnsLoading && this.dnsHost.trim() !== '')
                .onClick(() => {
                  this.runDnsLookup();
                })
            }
            .width('100%')
            .padding(14)
            .backgroundColor(this.palette().bgCard)
            .borderRadius(12)
            .shadow(getCardShadow(this.isDark))
            .alignItems(HorizontalAlign.Start)

            if (this.isDnsLoading) {
              Row({ space: 10 }) {
                LoadingProgress().width(24).height(24).color(this.palette().primary)
                Text('正在调用原生 getaddrinfo 执行双栈解析...')
                  .fontSize(13)
                  .fontColor(this.palette().textSecondary)
              }
              .width('100%')
              .padding(14)
              .backgroundColor(this.palette().bgCard)
              .borderRadius(12)
            }

            if (this.dnsResult !== null && !this.isDnsLoading) {
              Column({ space: 8 }) {
                Row({ space: 8 }) {
                  Text(this.dnsResult.ok ? `${this.dnsRows.length} 条记录` : '解析失败')
                    .fontSize(11)
                    .fontWeight(FontWeight.Bold)
                    .padding({ left: 8, right: 8, top: 3, bottom: 3 })
                    .borderRadius(6)
                    .backgroundColor(this.dnsResult.ok ? this.palette().successBg : this.palette().dangerBg)
                    .fontColor(this.dnsResult.ok ? AppColors.SUCCESS : AppColors.DANGER)
                  Text(this.dnsResult.host)
                    .fontSize(14)
                    .fontWeight(FontWeight.Bold)
                    .fontColor(this.palette().textPrimary)
                    .layoutWeight(1)
                  Text(formatLatencyMs(this.dnsResult.latencyMs))
                    .fontSize(12)
                    .fontFamily('monospace')
                    .fontColor(this.palette().textMuted)
                }
                .width('100%')

                if (this.dnsResult.canonicalName !== '' && this.dnsResult.canonicalName !== this.dnsResult.host) {
                  Text(`CNAME / 规范名: ${this.dnsResult.canonicalName}`)
                    .fontSize(12)
                    .fontFamily('monospace')
                    .fontColor(this.palette().textSecondary)
                }

                if (!this.dnsResult.ok) {
                  Text(this.dnsResult.error)
                    .fontSize(13)
                    .fontColor(AppColors.DANGER)
                } else {
                  ForEach(this.dnsRows, (row: DnsRecordRow, idx: number) => {
                    Row({ space: 8 }) {
                      Text(row.family)
                        .fontSize(10)
                        .fontWeight(FontWeight.Bold)
                        .padding({ left: 6, right: 6, top: 3, bottom: 3 })
                        .borderRadius(6)
                        .backgroundColor(this.palette().primaryLight)
                        .fontColor(this.palette().primary)

                      Text(row.address)
                        .fontSize(13)
                        .fontFamily('monospace')
                        .fontColor(this.palette().textPrimary)
                        .layoutWeight(1)
                        .onClick(() => {
                          copyToClipboard(row.address, '已复制 IP 地址');
                        })

                      Button('测端口')
                        .height(28)
                        .fontSize(11)
                        .padding({ left: 10, right: 10 })
                        .backgroundColor(this.palette().bgInput)
                        .fontColor(this.palette().primary)
                        .onClick(() => {
                          this.targetHost = row.address;
                          this.probeMode = 'tcp';
                          showToast(`已填入 TCP 目标 ${row.address}`);
                        })
                    }
                    .width('100%')
                    .padding({ top: 6, bottom: 6 })
                    .border({ width: { bottom: 0.5 }, color: this.palette().border })
                  }, (row: DnsRecordRow, idx: number) => `${idx}_${row.address}`)
                }
              }
              .width('100%')
              .padding(14)
              .backgroundColor(this.palette().bgCard)
              .borderRadius(12)
              .shadow(getCardShadow(this.isDark))
              .alignItems(HorizontalAlign.Start)
            }
          }

          // ================= TAB 4: TLS CERT INSPECT =================
          if (this.probeMode === 'tls') {
            Column({ space: 10 }) {
              Row({ space: 8 }) {
                TextInput({ placeholder: '域名或 IP（如 www.baidu.com）', text: this.tlsHost })
                  .layoutWeight(1)
                  .height(42)
                  .fontColor(this.palette().textPrimary)
                  .placeholderColor(this.palette().textMuted)
                  .backgroundColor(this.palette().bgInput)
                  .onChange((val: string) => {
                    this.tlsHost = val;
                  })

                TextInput({ placeholder: '端口', text: this.tlsPort })
                  .width(84)
                  .height(42)
                  .type(InputType.Number)
                  .fontColor(this.palette().textPrimary)
                  .placeholderColor(this.palette().textMuted)
                  .backgroundColor(this.palette().bgInput)
                  .onChange((val: string) => {
                    this.tlsPort = val;
                  })
              }
              .width('100%')

              Button(this.isTlsLoading ? '正在握手并解析 X.509...' : '检测 TLS 证书与指纹')
                .width('100%')
                .height(42)
                .backgroundColor(this.palette().primary)
                .fontColor(Color.White)
                .enabled(!this.isTlsLoading && this.tlsHost.trim() !== '')
                .onClick(() => {
                  this.runTlsInspect();
                })
            }
            .width('100%')
            .padding(14)
            .backgroundColor(this.palette().bgCard)
            .borderRadius(12)
            .shadow(getCardShadow(this.isDark))
            .alignItems(HorizontalAlign.Start)

            if (this.isTlsLoading) {
              Row({ space: 10 }) {
                LoadingProgress().width(24).height(24).color(this.palette().primary)
                Text('正在建立 TLS 握手并通过 OpenSSL 解析对端证书...')
                  .fontSize(13)
                  .fontColor(this.palette().textSecondary)
                  .layoutWeight(1)
              }
              .width('100%')
              .padding(14)
              .backgroundColor(this.palette().bgCard)
              .borderRadius(12)
            }

            if (this.tlsResult !== null && !this.isTlsLoading) {
              Column({ space: 8 }) {
                Row({ space: 8 }) {
                  Text(this.tlsResult.ok ? this.tlsResult.protocol : 'HANDSHAKE FAILED')
                    .fontSize(11)
                    .fontWeight(FontWeight.Bold)
                    .padding({ left: 8, right: 8, top: 3, bottom: 3 })
                    .borderRadius(6)
                    .backgroundColor(this.tlsResult.ok ? this.palette().successBg : this.palette().dangerBg)
                    .fontColor(this.tlsResult.ok ? AppColors.SUCCESS : AppColors.DANGER)
                  Text(`${this.tlsResult.host}:${this.tlsResult.port}`)
                    .fontSize(14)
                    .fontWeight(FontWeight.Bold)
                    .fontColor(this.palette().textPrimary)
                    .layoutWeight(1)
                  Text(`${this.tlsResult.latencyMs} ms`)
                    .fontSize(12)
                    .fontFamily('monospace')
                    .fontColor(this.palette().textMuted)
                }
                .width('100%')

                if (!this.tlsResult.ok) {
                  Text(this.tlsResult.error)
                    .fontSize(13)
                    .fontColor(AppColors.DANGER)
                } else {
                  if (this.tlsResult.cert !== null && this.tlsResult.cert.ok) {
                    Row({ space: 8 }) {
                      Text(this.tlsResult.cert.isExpired
                        ? '证书已过期'
                        : `有效期剩余 ${this.tlsResult.cert.daysRemaining} 天`)
                        .fontSize(12)
                        .fontWeight(FontWeight.Bold)
                        .padding({ left: 8, right: 8, top: 4, bottom: 4 })
                        .borderRadius(6)
                        .backgroundColor(this.tlsResult.cert.isExpired
                          ? this.palette().dangerBg
                          : (this.tlsResult.cert.daysRemaining <= 14 ? this.palette().warningBg : this.palette().successBg))
                        .fontColor(this.tlsResult.cert.isExpired
                          ? AppColors.DANGER
                          : (this.tlsResult.cert.daysRemaining <= 14 ? AppColors.WARNING : AppColors.SUCCESS))
                      Text(`${this.tlsResult.cert.pubKeyInfo} · ${this.tlsResult.cert.sigAlg}`)
                        .fontSize(11)
                        .fontFamily('monospace')
                        .fontColor(this.palette().textMuted)
                        .layoutWeight(1)
                        .maxLines(1)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                    }
                    .width('100%')

                    ForEach(this.tlsCertRows, (row: LabelValueRow) => {
                      Column({ space: 2 }) {
                        Text(row.label)
                          .fontSize(11)
                          .fontColor(this.palette().textMuted)
                        Text(row.value)
                          .width('100%')
                          .fontSize(12)
                          .fontFamily(row.copyable ? 'monospace' : 'sans-serif')
                          .fontColor(row.copyable ? this.palette().primary : this.palette().textPrimary)
                      }
                      .width('100%')
                      .alignItems(HorizontalAlign.Start)
                      .padding({ top: 4, bottom: 4 })
                      .onClick(() => {
                        if (row.copyable && row.value !== '') {
                          copyToClipboard(row.value, `已复制 ${row.label}`);
                        }
                      })
                    }, (row: LabelValueRow) => `${row.label}_${row.value}`)

                    if (this.tlsResult.cert.sanList.length > 0) {
                      Column({ space: 6 }) {
                        Text(`SAN 覆盖域名 (${this.tlsResult.cert.sanList.length})`)
                          .fontSize(11)
                          .fontColor(this.palette().textMuted)
                        Scroll() {
                          Row({ space: 6 }) {
                            ForEach(this.tlsResult.cert.sanList.slice(0, 12), (san: string) => {
                              Text(san)
                                .fontSize(11)
                                .fontFamily('monospace')
                                .padding({ left: 8, right: 8, top: 4, bottom: 4 })
                                .borderRadius(10)
                                .backgroundColor(this.palette().bgInput)
                                .fontColor(this.palette().textSecondary)
                                .onClick(() => {
                                  copyToClipboard(san, '已复制 SAN 域名');
                                })
                            }, (san: string) => san)
                          }
                        }
                        .scrollable(ScrollDirection.Horizontal)
                        .scrollBar(BarState.Off)
                        .align(Alignment.Start)
                        .width('100%')
                      }
                      .width('100%')
                      .alignItems(HorizontalAlign.Start)
                    }
                  } else {
                    Text(`握手成功，但证书解析告警：${this.tlsResult.error}`)
                      .fontSize(12)
                      .fontColor(AppColors.WARNING)
                  }
                }
              }
              .width('100%')
              .padding(14)
              .backgroundColor(this.palette().bgCard)
              .borderRadius(12)
              .shadow(getCardShadow(this.isDark))
              .alignItems(HorizontalAlign.Start)
            }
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
}
