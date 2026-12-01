import { router } from '@kit.ArkUI';
import { AppColors } from '../../common/Constants';
import { ThemePalette, getCardShadow, getPalette } from '../../common/ThemeManager';
import { showToast } from '../../common/Utils';
import { PrefsHelper, SSH_ENGINE_BRIDGE, SSH_ENGINE_NATIVE } from '../../database/PrefsHelper';
import { NativeSshTransport } from '../../services/NativeSshTransport';
import { WsSshTransport } from '../../services/WsSshTransport';

@Entry
@Component
struct SshGatewayPage {
  @StorageProp('darkMode') isDark: boolean = false;
  @State sshEngine: string = SSH_ENGINE_NATIVE;
  @State sshLiveMode: boolean = true;
  @State bridgeUrl: string = '';
  @State bridgeToken: string = '';
  @State isTestingBridge: boolean = false;
  @State bridgeTestResult: string = '';

  private palette(): ThemePalette {
    return getPalette(this.isDark);
  }

  async aboutToAppear(): Promise<void> {
    const prefs: PrefsHelper = PrefsHelper.getInstance();
    this.sshEngine = await prefs.getSshEngine();
    this.sshLiveMode = await prefs.getSshLiveMode();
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

        Text('SSH 引擎与网关设置')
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
          // Engine selector card
          Column({ space: 10 }) {
            Row() {
              Column({ space: 2 }) {
                Text('真实 SSH 连接模式')
                  .fontSize(15)
                  .fontWeight(FontWeight.Bold)
                  .fontColor(this.palette().textPrimary)
                Text('开启后 SSH 主机直连真实服务器；关闭时一律走离线沙箱')
                  .fontSize(11)
                  .fontColor(this.palette().textMuted)
              }
              .alignItems(HorizontalAlign.Start)
              .layoutWeight(1)

              Toggle({ type: ToggleType.Switch, isOn: this.sshLiveMode })
                .onChange(async (isOn: boolean) => {
                  this.sshLiveMode = isOn;
                  await PrefsHelper.getInstance().setSshLiveMode(isOn);
                  showToast(isOn ? '已开启真实 SSH 连接' : '已切换为全局沙箱演练');
                })
            }
            .width('100%')

            Row({ space: 8 }) {
              Button('手机端 Native 直连（推荐）')
                .layoutWeight(1)
                .height(38)
                .fontSize(12)
                .backgroundColor(this.sshEngine === SSH_ENGINE_NATIVE ? this.palette().primary : this.palette().bgInput)
                .fontColor(this.sshEngine === SSH_ENGINE_NATIVE ? Color.White : this.palette().textSecondary)
                .onClick(async () => {
                  this.sshEngine = SSH_ENGINE_NATIVE;
                  await PrefsHelper.getInstance().setSshEngine(SSH_ENGINE_NATIVE);
                  showToast('已切换为手机端 Native SSH2 直连引擎');
                })

              Button('WS-SSH 网关中转')
                .layoutWeight(1)
                .height(38)
                .fontSize(12)
                .backgroundColor(this.sshEngine === SSH_ENGINE_BRIDGE ? this.palette().primary : this.palette().bgInput)
                .fontColor(this.sshEngine === SSH_ENGINE_BRIDGE ? Color.White : this.palette().textSecondary)
                .onClick(async () => {
                  this.sshEngine = SSH_ENGINE_BRIDGE;
                  await PrefsHelper.getInstance().setSshEngine(SSH_ENGINE_BRIDGE);
                  showToast('已切换为 ssh-bridge WebSocket 网关模式');
                })
            }
            .width('100%')

            if (this.sshEngine === SSH_ENGINE_NATIVE) {
              Column({ space: 8 }) {
                Text('Native 直连引擎 (libssh2 + MbedTLS)')
                  .fontSize(13)
                  .fontWeight(FontWeight.Bold)
                  .fontColor(AppColors.SUCCESS)
                Text('无需启动任何电脑/宿主机 bridge 程序，手机或模拟器直接 TCP 连接目标主机 22 端口完成 SSH2 握手、交互式 PTY 终端与 SFTP 文件读写。支持密码、keyboard-interactive 及 RSA / ECDSA 私钥，并启用首次信任 (TOFU) 主机指纹校验。')
                  .fontSize(12)
                  .lineHeight(18)
                  .fontColor(this.palette().textSecondary)

                Row({ space: 8 }) {
                  Button('清除全部已知主机指纹 (known_hosts)')
                    .layoutWeight(1)
                    .height(36)
                    .fontSize(12)
                    .backgroundColor(this.palette().warningBg)
                    .fontColor(AppColors.WARNING)
                    .onClick(() => {
                      const ok: boolean = NativeSshTransport.clearKnownHosts();
                      showToast(ok ? '已清空 known_hosts 指纹记录' : '暂无已知主机指纹记录');
                    })
                }
                .width('100%')
              }
              .width('100%')
              .padding(12)
              .backgroundColor(this.palette().bgInput)
              .borderRadius(10)
              .alignItems(HorizontalAlign.Start)
            }
          }
          .width('100%')
          .padding(16)
          .backgroundColor(this.palette().bgCard)
          .borderRadius(14)
          .shadow(getCardShadow(this.isDark))
          .alignItems(HorizontalAlign.Start)

          // Bridge Settings Card
          Column({ space: 10 }) {
            Text('WebSocket-SSH 桥接网关（可选中转方案）')
              .fontSize(15)
              .fontWeight(FontWeight.Bold)
              .fontColor(this.palette().textPrimary)
            Text('当目标机器处于内网或需要跳板机中转（例如使用 ssh-bridge 代理 Ed25519 私钥）时，可切换为「WS-SSH 网关中转」并配置地址：')
              .fontSize(12)
              .fontColor(this.palette().textSecondary)

            TextInput({ placeholder: '网关地址（如 ws://10.0.2.2:8765 或 wss://...）', text: this.bridgeUrl })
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

            if (this.sshEngine === SSH_ENGINE_BRIDGE && WsSshTransport.isPlaintextRemoteBridge(this.bridgeUrl)) {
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

          if (this.sshEngine === SSH_ENGINE_BRIDGE) {
            Column({ space: 6 }) {
              Text('跳板机网关启动参考')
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
