import { router } from '@kit.ArkUI';
import { http, socket } from '@kit.NetworkKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { AppColors } from '../../common/Constants';
import { showToast } from '../../common/Utils';
import { ToolHistoryDao } from '../../database/ToolHistoryDao';
import { PortProbeResult } from '../../model/ToolHistoryModel';

interface ProbeParams {
  host?: string;
  port?: number;
}

@Entry
@Component
struct NetProbePage {
  @State probeMode: string = 'tcp';
  @State targetHost: string = '10.0.2.2';
  @State targetPort: string = '8765';
  @State targetUrl: string = 'https://www.baidu.com';
  @State isProbing: boolean = false;
  @State lastResult: PortProbeResult | null = null;

  private readonly commonPorts: number[] = [22, 80, 443, 3306, 6379, 8080, 8765];

  aboutToAppear(): void {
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

  private async runTcpProbe(): Promise<void> {
    const hostStr: string = this.targetHost.trim();
    const portNum: number = parseInt(this.targetPort.trim(), 10);
    if (hostStr === '' || isNaN(portNum) || portNum <= 0 || portNum > 65535) {
      showToast('请输入有效的 IP/域名和端口 (1-65535)');
      return;
    }
    this.isProbing = true;
    const startMs: number = Date.now();
    const tcp: socket.TCPSocket = socket.constructTCPSocketInstance();
    try {
      await tcp.connect({
        address: {
          address: hostStr,
          port: portNum,
          family: 1
        },
        timeout: 4000
      });
      const rtt: number = Date.now() - startMs;
      const result: PortProbeResult = {
        ok: true,
        target: `${hostStr}:${portNum}`,
        latencyMs: rtt,
        detail: `TCP 三次握手成功，往返延迟 ${rtt} ms`
      };
      this.lastResult = result;
      await ToolHistoryDao.insert({
        id: 0,
        toolType: 'probe',
        inputSummary: `TCP ${result.target}`,
        outputSummary: `连通成功 · RTT ${rtt} ms`,
        createdAt: Date.now()
      });
      showToast(`TCP ${portNum} 连通 (${rtt}ms)`);
    } catch (err) {
      const e: BusinessError = err as BusinessError;
      const rtt: number = Date.now() - startMs;
      const result: PortProbeResult = {
        ok: false,
        target: `${hostStr}:${portNum}`,
        latencyMs: rtt,
        detail: `连接失败或超时 (${e.message})`
      };
      this.lastResult = result;
      await ToolHistoryDao.insert({
        id: 0,
        toolType: 'probe',
        inputSummary: `TCP ${result.target}`,
        outputSummary: `不可达: ${e.message}`,
        createdAt: Date.now()
      });
    } finally {
      try {
        await tcp.close();
      } catch (_closeErr) {
        // Ignore close error
      }
      this.isProbing = false;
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
      this.lastResult = result;
      await ToolHistoryDao.insert({
        id: 0,
        toolType: 'probe',
        inputSummary: `HTTP ${urlStr}`,
        outputSummary: `状态 ${resp.responseCode} · ${rtt} ms`,
        createdAt: Date.now()
      });
      showToast(`HTTP ${resp.responseCode} (${rtt}ms)`);
    } catch (err) {
      const e: BusinessError = err as BusinessError;
      const rtt: number = Date.now() - startMs;
      this.lastResult = {
        ok: false,
        target: urlStr,
        latencyMs: rtt,
        detail: `HTTP 请求失败: ${e.message}`
      };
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
          .backgroundColor(AppColors.BG_PAGE)
          .fontColor(AppColors.TEXT_PRIMARY)
          .onClick(() => {
            router.back();
          })
        Text('原生 TCP 端口 & HTTP 探针')
          .fontSize(17)
          .fontWeight(FontWeight.Bold)
          .fontColor(AppColors.TEXT_PRIMARY)
          .layoutWeight(1)
      }
      .width('100%')
      .padding({ left: 14, right: 14, top: 12, bottom: 10 })
      .backgroundColor(AppColors.BG_CARD)

      Scroll() {
        Column({ space: 14 }) {
        Row({ space: 8 }) {
          Button('TCP 端口探测')
            .layoutWeight(1)
            .height(36)
            .fontSize(13)
            .backgroundColor(this.probeMode === 'tcp' ? AppColors.PRIMARY : AppColors.BG_CARD)
            .fontColor(this.probeMode === 'tcp' ? Color.White : AppColors.TEXT_SECONDARY)
            .onClick(() => {
              this.probeMode = 'tcp';
            })

          Button('HTTP 存活检查')
            .layoutWeight(1)
            .height(36)
            .fontSize(13)
            .backgroundColor(this.probeMode === 'http' ? AppColors.PRIMARY : AppColors.BG_CARD)
            .fontColor(this.probeMode === 'http' ? Color.White : AppColors.TEXT_SECONDARY)
            .onClick(() => {
              this.probeMode = 'http';
            })
        }

        Column({ space: 10 }) {
          if (this.probeMode === 'tcp') {
            TextInput({ placeholder: '目标 IP 或域名', text: this.targetHost })
              .height(42)
              .onChange((val: string) => {
                this.targetHost = val;
              })

            TextInput({ placeholder: '端口号', text: this.targetPort })
              .height(42)
              .type(InputType.Number)
              .onChange((val: string) => {
                this.targetPort = val;
              })

            Row({ space: 6 }) {
              ForEach(this.commonPorts, (p: number) => {
                Text(`${p}`)
                  .fontSize(12)
                  .padding({ left: 10, right: 10, top: 5, bottom: 5 })
                  .borderRadius(12)
                  .backgroundColor(this.targetPort === `${p}` ? AppColors.PRIMARY_LIGHT : AppColors.BG_PAGE)
                  .fontColor(this.targetPort === `${p}` ? AppColors.PRIMARY : AppColors.TEXT_SECONDARY)
                  .onClick(() => {
                    this.targetPort = `${p}`;
                  })
              }, (p: number) => `${p}`)
            }

            Button(this.isProbing ? '正在探测中...' : '发起 TCP 探测')
              .width('100%')
              .height(42)
              .backgroundColor(AppColors.PRIMARY)
              .fontColor(Color.White)
              .enabled(!this.isProbing && this.targetHost.trim() !== '' && this.targetPort.trim() !== '')
              .onClick(() => {
                this.runTcpProbe();
              })
          } else {
            TextInput({ placeholder: '完整 URL（如 https://www.baidu.com）', text: this.targetUrl })
              .height(42)
              .onChange((val: string) => {
                this.targetUrl = val;
              })

            Button(this.isProbing ? '正在请求中...' : '检测 HTTP 状态')
              .width('100%')
              .height(42)
              .backgroundColor(AppColors.PRIMARY)
              .fontColor(Color.White)
              .enabled(!this.isProbing && this.targetUrl.trim() !== '')
              .onClick(() => {
                this.runHttpProbe();
              })
          }
        }
        .width('100%')
        .padding(14)
        .backgroundColor(AppColors.BG_CARD)
        .borderRadius(12)
        .alignItems(HorizontalAlign.Start)

        if (this.isProbing) {
          Row({ space: 10 }) {
            LoadingProgress().width(24).height(24).color(AppColors.PRIMARY)
            Text('正在建立原生 Socket / HTTP 探测连接...').fontSize(13).fontColor(AppColors.TEXT_SECONDARY)
          }
          .width('100%')
          .padding(14)
          .backgroundColor(AppColors.BG_CARD)
          .borderRadius(12)
        } else if (this.lastResult !== null) {
          Column({ space: 8 }) {
            Row({ space: 8 }) {
              Text(this.lastResult.ok ? '探测通过' : '探测失败')
                .fontSize(12)
                .fontWeight(FontWeight.Bold)
                .padding({ left: 8, right: 8, top: 3, bottom: 3 })
                .borderRadius(6)
                .backgroundColor(this.lastResult.ok ? AppColors.SUCCESS_BG : AppColors.DANGER_BG)
                .fontColor(this.lastResult.ok ? AppColors.SUCCESS : AppColors.DANGER)
              Text(this.lastResult.target)
                .fontSize(14)
                .fontWeight(FontWeight.Bold)
                .fontColor(AppColors.TEXT_PRIMARY)
                .layoutWeight(1)
            }
            Text(this.lastResult.detail)
              .fontSize(13)
              .fontColor(AppColors.TEXT_SECONDARY)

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
          .backgroundColor(AppColors.BG_CARD)
          .borderRadius(12)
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
    .backgroundColor(AppColors.BG_PAGE)
  }
}
