import { router } from '@kit.ArkUI';
import { AppColors } from '../../common/Constants';
import { ThemePalette, getCardShadow, getPalette } from '../../common/ThemeManager';
import { showToast } from '../../common/Utils';
import { PrefsHelper } from '../../database/PrefsHelper';
import { WsSshTransport } from '../../services/WsSshTransport';

@Entry
@Component
struct SshGatewayPage {
  @StorageProp('darkMode') isDark: boolean = false;
  @State bridgeUrl: string = '';
  @State bridgeToken: string = '';
  @State isTestingBridge: boolean = false;
  @State bridgeTestResult: string = '';

  private palette(): ThemePalette {
    return getPalette(this.isDark);
  }

  async aboutToAppear(): Promise<void> {
    const prefs: PrefsHelper = PrefsHelper.getInstance();
    this.bridgeUrl = await prefs.getBridgeUrl();
    this.bridgeToken = await prefs.getBridgeToken();
  }

  build() {
    Column() {
      // Header
      Row({ space: 10 }) {
        Button('‹ 返回')
          .height(34)
          .fontSize(13)
          .backgroundColor(this.palette().bgInput)
          .fontColor(this.palette().textPrimary)
          .onClick(() => {
            router.back();
          })

        Text('WebSocket-SSH 网关')
          .fontSize(17)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.palette().textPrimary)
          .layoutWeight(1)
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 12, bottom: 12 })
      .backgroundColor(this.palette().bgCard)
      .border({ width: { bottom: 0.5 }, color: this.palette().border })

      Scroll() {
        Column({ space: 14 }) {
          Column({ space: 10 }) {
            Text('SSH / SFTP 桥接网关设置')
              .fontSize(15)
              .fontWeight(FontWeight.Bold)
              .fontColor(this.palette().textPrimary)
            Text('用于连接真实 Linux 服务器。模拟器访问宿主机服务请填 ws://10.0.2.2:8765，真机请填写局域网 IP。')
              .fontSize(12)
              .fontColor(this.palette().textSecondary)

            TextInput({ placeholder: '网关地址（如 ws://10.0.2.2:8765）', text: this.bridgeUrl })
              .height(42)
              .fontColor(this.palette().textPrimary)
              .placeholderColor(this.palette().textMuted)
              .backgroundColor(this.palette().bgInput)
              .onChange((val: string) => {
                this.bridgeUrl = val;
              })

            TextInput({ placeholder: 'Bridge Token (X-Bridge-Token，勿留空)', text: this.bridgeToken })
              .height(42)
              .type(InputType.Password)
              .fontColor(this.palette().textPrimary)
              .placeholderColor(this.palette().textMuted)
              .backgroundColor(this.palette().bgInput)
              .onChange((val: string) => {
                this.bridgeToken = val;
              })

            if (WsSshTransport.isPlaintextRemoteBridge(this.bridgeUrl)) {
              Text('安全提示：检测到非本地地址使用明文 ws://，公网/跨网段强烈建议在 ssh-bridge 启用 TLS 并填写 wss:// 地址。')
                .width('100%')
                .padding(8)
                .fontSize(11)
                .fontColor(AppColors.WARNING)
                .backgroundColor(this.palette().warningBg)
                .borderRadius(8)
            }

            Row({ space: 8 }) {
              Button('保存网关配置')
                .layoutWeight(1)
                .height(40)
                .fontSize(13)
                .backgroundColor(this.palette().primary)
                .fontColor(Color.White)
                .enabled(this.bridgeUrl.trim() !== '')
                .onClick(async () => {
                  await PrefsHelper.getInstance().setBridgeUrl(this.bridgeUrl);
                  await PrefsHelper.getInstance().setBridgeToken(this.bridgeToken);
                  showToast('SSH 网关配置已保存');
                })

              Button(this.isTestingBridge ? '探测中...' : '测网关连通')
                .height(40)
                .fontSize(13)
                .enabled(!this.isTestingBridge && this.bridgeUrl.trim() !== '')
                .backgroundColor(this.palette().primaryLight)
                .fontColor(this.palette().primary)
                .onClick(async () => {
                  this.isTestingBridge = true;
                  this.bridgeTestResult = '正在请求 /health 检查网关连通性与 Token...';
                  const msg: string = await WsSshTransport.testBridgeHealth(this.bridgeUrl, this.bridgeToken);
                  this.isTestingBridge = false;
                  this.bridgeTestResult = msg;
                  showToast(msg);
                })
            }
            .width('100%')

            if (this.bridgeTestResult !== '') {
              Text(this.bridgeTestResult)
                .width('100%')
                .padding(10)
                .fontSize(12)
                .fontColor(this.bridgeTestResult.includes('正常') ? AppColors.SUCCESS : this.palette().textSecondary)
                .backgroundColor(this.palette().bgInput)
                .borderRadius(8)
            }
          }
          .width('100%')
          .padding(16)
          .backgroundColor(this.palette().bgCard)
          .borderRadius(14)
          .shadow(getCardShadow(this.isDark))
          .alignItems(HorizontalAlign.Start)

          Column({ space: 6 }) {
            Text('宿主机网关启动参考')
              .fontSize(13)
              .fontWeight(FontWeight.Bold)
              .fontColor(this.palette().textPrimary)
            Text('cd ssh-bridge && pip install -r requirements.txt\n# 设置强随机密钥，未设置时服务端每次启动会自动生成临时 Token：\nBRIDGE_TOKEN=<your-strong-token> python bridge_server.py')
              .width('100%')
              .padding(12)
              .fontSize(11)
              .fontFamily('monospace')
              .fontColor(AppColors.TEXT_TERMINAL_CYAN)
              .backgroundColor(AppColors.BG_TERMINAL)
              .borderRadius(10)
          }
          .width('100%')
          .padding(16)
          .backgroundColor(this.palette().bgCard)
          .borderRadius(14)
          .shadow(getCardShadow(this.isDark))
          .alignItems(HorizontalAlign.Start)
        }
        .padding(14)
        .width('100%')
        .constraintSize({ maxWidth: 720 })
      }
      .layoutWeight(1)
      .align(Alignment.Top)
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.palette().bgPage)
  }
}
