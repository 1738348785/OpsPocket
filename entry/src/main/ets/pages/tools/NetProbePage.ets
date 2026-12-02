import { router } from '@kit.ArkUI';
import { http, socket } from '@kit.NetworkKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { AppColors } from '../../common/Constants';
import { ThemePalette, getCardShadow, getPalette } from '../../common/ThemeManager';
import { formatErrorMessage, showToast } from '../../common/Utils';
import { ToolHistoryDao } from '../../database/ToolHistoryDao';
import { PortProbeResult } from '../../model/ToolHistoryModel';

interface ProbeParams {
  host?: string;
  port?: number;
}

interface BatchPortItem {
  port: number;
  service: string;
  ok: boolean;
  latencyMs: number;
}

@Entry
@Component
struct NetProbePage {
  @StorageProp('darkMode') isDark: boolean = false;
  @State probeMode: string = 'tcp';
  @State targetHost: string = '127.0.0.1';
  @State targetPort: string = '22';
  @State targetUrl: string = 'https://www.baidu.com';
  @State isProbing: boolean = false;
  @State isBatchScanning: boolean = false;
  @State lastResult: PortProbeResult | null = null;
  @State batchResults: BatchPortItem[] = [];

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
      }
      if (p.port !== undefined && p.port > 0) {
        this.targetPort = `${p.port}`;
      }
    }
  }

  aboutToDisappear(): void {
    this.isDisposed = true;
  }

  private getPortServiceLabel(port: number): string {
    switch (port) {
      case 22:
        return 'SSH';
      case 80:
        return 'HTTP';
      case 443:
        return 'HTTPS';
      case 3306:
        return 'MySQL';
      case 5432:
        return 'PGSQL';
      case 6379:
        return 'Redis';
      case 8080:
        return 'API';
      default:
        return 'TCP';
    }
  }

  private async probeSinglePort(hostStr: string, portNum: number, timeoutMs: number): Promise<PortProbeResult> {
    const startMs: number = Date.now();
    const tcp: socket.TCPSocket = socket.constructTCPSocketInstance();
    try {
      await tcp.connect({
        address: {
          address: hostStr,
          port: portNum,
          family: 1
        },
        timeout: timeoutMs
      });
      const rtt: number = Date.now() - startMs;
      return {
        ok: true,
        target: `${hostStr}:${portNum}`,
        latencyMs: rtt,
        detail: `TCP 三次握手成功，往返延迟 ${rtt} ms`
      };
    } catch (err) {
      const e: BusinessError = err as BusinessError;
      const rtt: number = Date.now() - startMs;
      return {
        ok: false,
        target: `${hostStr}:${portNum}`,
        latencyMs: rtt,
        detail: `连接失败或超时 (${e.message})`
      };
    } finally {
      try {
        await tcp.close();
      } catch (_closeErr) {
        // Ignore close error
      }
    }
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
      const result: PortProbeResult = await this.probeSinglePort(hostStr, portNum, 4000);
      this.lastResult = result;
      await ToolHistoryDao.insert({
        id: 0,
        toolType: 'probe',
        inputSummary: `TCP ${result.target}`,
        outputSummary: result.ok ? `连通成功 · RTT ${result.latencyMs} ms` : result.detail,
        createdAt: Date.now()
      });
      showToast(result.ok ? `TCP ${portNum} 连通 (${result.latencyMs}ms)` : `TCP ${portNum} 不可达`);
    } finally {
      this.isProbing = false;
    }
  }

  private async runBatchScan(): Promise<void> {
    const hostStr: string = this.targetHost.trim();
    if (hostStr === '' || this.isProbing || this.isBatchScanning) {
      showToast('请先输入目标 IP 或域名');
      return;
    }
    this.isBatchScanning = true;
    this.lastResult = null;
    this.batchResults = [];
    const openPorts: string[] = [];
    try {
      const tasks: Promise<BatchPortItem>[] = this.commonPorts.map(async (p: number): Promise<BatchPortItem> => {
        const res: PortProbeResult = await this.probeSinglePort(hostStr, p, 1800);
        return {
          port: p,
          service: this.getPortServiceLabel(p),
          ok: res.ok,
          latencyMs: res.latencyMs
        };
      });
      const results: BatchPortItem[] = await Promise.all(tasks);
      if (this.isDisposed) {
        return;
      }
      this.batchResults = results;
      for (let i = 0; i < results.length; i++) {
        if (results[i].ok) {
          openPorts.push(`${results[i].port}(${results[i].service})`);
        }
      }
      await ToolHistoryDao.insert({
        id: 0,
        toolType: 'probe',
        inputSummary: `批量扫描 ${hostStr}`,
        outputSummary: openPorts.length > 0 ? `开放端口: ${openPorts.join(', ')}` : '常用端口均未开放',
        createdAt: Date.now()
      });
      showToast(`扫描完成，发现 ${openPorts.length} 个开放端口`);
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
      const result: PortProbeResult = {
        ok: ok,
        target: urlStr,
        latencyMs: rtt,
        detail: `HTTP 状态码 ${resp.responseCode} · 耗时 ${rtt} ms`
      };
      if (!this.isDisposed) {
        this.lastResult = result;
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
        this.lastResult = {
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
        Text('原生 TCP 端口 & HTTP 探针')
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
          Row({ space: 8 }) {
            Button('TCP 端口探测')
              .layoutWeight(1)
              .height(36)
              .fontSize(13)
              .backgroundColor(this.probeMode === 'tcp' ? this.palette().primary : this.palette().bgCard)
              .fontColor(this.probeMode === 'tcp' ? Color.White : this.palette().textSecondary)
              .onClick(() => {
                this.probeMode = 'tcp';
              })

            Button('HTTP 存活检查')
              .layoutWeight(1)
              .height(36)
              .fontSize(13)
              .backgroundColor(this.probeMode === 'http' ? this.palette().primary : this.palette().bgCard)
              .fontColor(this.probeMode === 'http' ? Color.White : this.palette().textSecondary)
              .onClick(() => {
                this.probeMode = 'http';
              })
          }

          Column({ space: 10 }) {
            if (this.probeMode === 'tcp') {
              TextInput({ placeholder: '目标 IP 或域名', text: this.targetHost })
                .height(42)
                .fontColor(this.palette().textPrimary)
                .placeholderColor(this.palette().textMuted)
                .backgroundColor(this.palette().bgInput)
                .onChange((val: string) => {
                  this.targetHost = val;
                })

              TextInput({ placeholder: '端口号', text: this.targetPort })
                .height(42)
                .type(InputType.Number)
                .fontColor(this.palette().textPrimary)
                .placeholderColor(this.palette().textMuted)
                .backgroundColor(this.palette().bgInput)
                .onChange((val: string) => {
                  this.targetPort = val;
                })

              Scroll() {
                Row({ space: 6 }) {
                  ForEach(this.commonPorts, (p: number) => {
                    Text(`${p}`)
                      .fontSize(12)
                      .padding({ left: 10, right: 10, top: 5, bottom: 5 })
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

              Row({ space: 8 }) {
                Button(this.isProbing ? '探测中...' : '单端口探测')
                  .layoutWeight(1)
                  .height(42)
                  .backgroundColor(this.palette().primary)
                  .fontColor(Color.White)
                  .enabled(!this.isProbing && !this.isBatchScanning && this.targetHost.trim() !== '' && this.targetPort.trim() !== '')
                  .onClick(() => {
                    this.runTcpProbe();
                  })

                Button(this.isBatchScanning ? '扫描中...' : '批量扫常用端口')
                  .layoutWeight(1)
                  .height(42)
                  .backgroundColor(this.palette().primaryLight)
                  .fontColor(this.palette().primary)
                  .enabled(!this.isProbing && !this.isBatchScanning && this.targetHost.trim() !== '')
                  .onClick(() => {
                    this.runBatchScan();
                  })
              }
            } else {
              TextInput({ placeholder: '完整 URL（如 https://www.baidu.com）', text: this.targetUrl })
                .height(42)
                .fontColor(this.palette().textPrimary)
                .placeholderColor(this.palette().textMuted)
                .backgroundColor(this.palette().bgInput)
                .onChange((val: string) => {
                  this.targetUrl = val;
                })

              Button(this.isProbing ? '正在请求中...' : '检测 HTTP 状态')
                .width('100%')
                .height(42)
                .backgroundColor(this.palette().primary)
                .fontColor(Color.White)
                .enabled(!this.isProbing && this.targetUrl.trim() !== '')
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

          if (this.isProbing || this.isBatchScanning) {
            Row({ space: 10 }) {
              LoadingProgress().width(24).height(24).color(this.palette().primary)
              Text(this.isBatchScanning ? '正在依次探测常用端口 (22/80/443/3306/5432/6379/8080)...' : '正在建立原生 Socket / HTTP 探测连接...')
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
                Text(this.lastResult.ok ? '探测通过' : '探测失败')
                  .fontSize(12)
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
                .fontColor(this.palette().textSecondary)

              if (!this.lastResult.ok) {
                Button('立即重试')
                  .height(34)
                  .fontSize(12)
                  .backgroundColor(AppColors.DANGER)
                  .fontColor(Color.White)
                  .onClick(() => {
                    if (this.probeMode === 'tcp') {
                      this.runTcpProbe();
                    } else {
                      this.runHttpProbe();
                    }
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
              Text(`端口扫描矩阵 (${this.targetHost})`)
                .fontSize(14)
                .fontWeight(FontWeight.Bold)
                .fontColor(this.palette().textPrimary)

              ForEach(this.batchResults, (b: BatchPortItem) => {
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
                  Text(b.ok ? `开放 · ${b.latencyMs}ms` : '关闭/超时')
                    .fontSize(11)
                    .fontWeight(FontWeight.Bold)
                    .padding({ left: 8, right: 8, top: 3, bottom: 3 })
                    .borderRadius(8)
                    .backgroundColor(b.ok ? this.palette().successBg : this.palette().bgInput)
                    .fontColor(b.ok ? AppColors.SUCCESS : this.palette().textMuted)
                }
                .width('100%')
                .padding({ top: 6, bottom: 6 })
              }, (b: BatchPortItem) => `${b.port}_${b.ok}_${b.latencyMs}`)
            }
            .width('100%')
            .padding(14)
            .backgroundColor(this.palette().bgCard)
            .borderRadius(12)
            .shadow(getCardShadow(this.isDark))
            .alignItems(HorizontalAlign.Start)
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
