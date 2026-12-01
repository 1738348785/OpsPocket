import { router } from '@kit.ArkUI';
import { AppColors } from '../../common/Constants';
import { ThemePalette, getCardShadow, getPalette } from '../../common/ThemeManager';
import { showToast } from '../../common/Utils';
import { PrefsHelper } from '../../database/PrefsHelper';
import { NativeSshTransport } from '../../services/NativeSshTransport';

@Entry
@Component
struct SshSecurityPage {
  @StorageProp('darkMode') isDark: boolean = false;
  @State sshLiveMode: boolean = true;

  private palette(): ThemePalette {
    return getPalette(this.isDark);
  }

  async aboutToAppear(): Promise<void> {
    this.sshLiveMode = await PrefsHelper.getInstance().getSshLiveMode();
  }

  build() {
    Column() {
      // Header
      Row({ space: 10 }) {
        Button('‹ 返回')
          .height(34)
          .fontSize(13)
          .padding({ left: 10, right: 10 })
          .backgroundColor(this.palette().bgInput)
          .fontColor(this.palette().textPrimary)
          .onClick(() => {
            router.back();
          })

        Text('SSH 安全与连接设置')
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
          // Direct SSH mode switch card
          Column({ space: 12 }) {
            Row({ space: 12 }) {
              Column({ space: 2 }) {
                Text('真实 SSH 直连模式')
                  .fontSize(15)
                  .fontWeight(FontWeight.Bold)
                  .fontColor(this.palette().textPrimary)
                Text('开启后 SSH 主机直接 TCP 连接目标服务器；关闭时所有主机统一走本地离线沙箱演练')
                  .fontSize(11)
                  .lineHeight(16)
                  .fontColor(this.palette().textMuted)
              }
              .alignItems(HorizontalAlign.Start)
              .layoutWeight(1)

              Toggle({ type: ToggleType.Switch, isOn: this.sshLiveMode })
                .onChange(async (isOn: boolean) => {
                  this.sshLiveMode = isOn;
                  await PrefsHelper.getInstance().setSshLiveMode(isOn);
                  showToast(isOn ? '已开启真实 SSH 直连' : '已切换为全局沙箱演练');
                })
            }
            .width('100%')

            Column({ space: 8 }) {
              Text('Native SSH2 / SFTP 直连引擎 (libssh2 + OpenSSL 3.5)')
                .fontSize(13)
                .fontWeight(FontWeight.Bold)
                .fontColor(AppColors.SUCCESS)
              Text('端侧直接建立 SSH2 会话，无需任何外部网关或宿主机代理。支持 Ed25519 / Curve25519、AES-GCM / ChaCha20-Poly1305、交互式 PTY 终端（xterm-256color）、密码与 keyboard-interactive 认证、Ed25519 / RSA / ECDSA 私钥认证以及 SFTP 文件管理与二进制流式上传/下载。')
                .fontSize(12)
                .lineHeight(18)
                .fontColor(this.palette().textSecondary)
            }
            .width('100%')
            .padding(12)
            .backgroundColor(this.palette().bgInput)
            .borderRadius(10)
            .alignItems(HorizontalAlign.Start)
          }
          .width('100%')
          .padding(16)
          .backgroundColor(this.palette().bgCard)
          .borderRadius(14)
          .shadow(getCardShadow(this.isDark))
          .alignItems(HorizontalAlign.Start)

          // TOFU known_hosts card
          Column({ space: 10 }) {
            Text('主机密钥指纹校验 (TOFU / known_hosts)')
              .fontSize(15)
              .fontWeight(FontWeight.Bold)
              .fontColor(this.palette().textPrimary)
            Text('首次连接某台 SSH 服务器时会自动记录其 SHA-256 公钥指纹至应用私有沙箱目录；若后续检测到指纹变化将自动阻断连接，防范中间人篡改攻击。如果服务器重装系统或更换了主机密钥，可在主机编辑弹窗点击「清指纹」，或在此一键清理全部记录。')
              .fontSize(12)
              .lineHeight(18)
              .fontColor(this.palette().textSecondary)

            Button('清除全部已知主机指纹 (known_hosts)')
              .width('100%')
              .height(38)
              .fontSize(12)
              .backgroundColor(this.palette().warningBg)
              .fontColor(AppColors.WARNING)
              .onClick(() => {
                const ok: boolean = NativeSshTransport.clearKnownHosts();
                showToast(ok ? '已清空 known_hosts 指纹记录' : '暂无已知主机指纹记录');
              })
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
