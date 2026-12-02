import { router } from '@kit.ArkUI';
import { NativeKnownHostEntry } from 'libopspocket_ssh.so';
import { AppColors } from '../../common/Constants';
import { ThemePalette, getCardShadow, getPalette } from '../../common/ThemeManager';
import { copyToClipboard, showToast } from '../../common/Utils';
import { PrefsHelper } from '../../database/PrefsHelper';
import { RdbHelper } from '../../database/RdbHelper';
import { SecretVault } from '../../database/SecretVault';
import { NativeSshTransport } from '../../services/NativeSshTransport';
import { ConfirmActionDialog } from '../../components/dialogs/CommonDialogs';

@Entry
@Component
struct SshSecurityPage {
  @StorageProp('darkMode') isDark: boolean = false;
  @State sshLiveMode: boolean = true;
  @State strictHostKey: boolean = false;
  @State dbEncrypted: boolean = false;
  @State vaultHardwareBacked: boolean = false;
  @State knownHosts: NativeKnownHostEntry[] = [];

  private clearAllDialog: CustomDialogController | null = null;

  private palette(): ThemePalette {
    return getPalette(this.isDark);
  }

  async aboutToAppear(): Promise<void> {
    await this.loadState();
  }

  onPageShow(): void {
    this.loadState();
  }

  private async loadState(): Promise<void> {
    const prefs: PrefsHelper = PrefsHelper.getInstance();
    this.sshLiveMode = await prefs.getSshLiveMode();
    this.strictHostKey = await prefs.getStrictHostKey();
    this.dbEncrypted = RdbHelper.getInstance().isDatabaseEncrypted();
    this.vaultHardwareBacked = SecretVault.getInstance().isHardwareBacked();
    this.refreshKnownHosts();
  }

  private refreshKnownHosts(): void {
    this.knownHosts = NativeSshTransport.listKnownHosts();
  }

  private openClearAllDialog(): void {
    this.clearAllDialog = new CustomDialogController({
      builder: ConfirmActionDialog({
        title: '清空全部主机指纹',
        message: `确定要清除全部 ${this.knownHosts.length} 条 known_hosts 记录吗？下次连接 SSH 服务器将重新验证主机公钥指纹。`,
        confirmLabel: '确认清空',
        isDanger: true,
        onConfirm: () => {
          const ok: boolean = NativeSshTransport.clearKnownHosts();
          this.refreshKnownHosts();
          showToast(ok ? '已清空 known_hosts 指纹记录' : '暂无已知主机指纹记录');
        }
      }),
      autoCancel: true
    });
    this.clearAllDialog.open();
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
                Text('SSH 真实连接')
                  .fontSize(15)
                  .fontWeight(FontWeight.Bold)
                  .fontColor(this.palette().textPrimary)
                Text('开启后连接实际服务器；关闭时所有 SSH 主机统一切换为本地离线沙箱演练')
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
                  showToast(isOn ? '已开启真实 SSH 连接' : '已切换为全局沙箱演练');
                })
            }
            .width('100%')

            Divider().color(this.palette().border).strokeWidth(0.5)

            Row({ space: 12 }) {
              Column({ space: 2 }) {
                Text('严格主机密钥校验 (StrictHostKey)')
                  .fontSize(14)
                  .fontWeight(FontWeight.Bold)
                  .fontColor(this.palette().textPrimary)
                Text('开启后拒绝连接未记录的未知主机；关闭时采用 TOFU 首次信任并自动记录指纹')
                  .fontSize(11)
                  .lineHeight(16)
                  .fontColor(this.palette().textMuted)
              }
              .alignItems(HorizontalAlign.Start)
              .layoutWeight(1)

              Toggle({ type: ToggleType.Switch, isOn: this.strictHostKey })
                .onChange(async (isOn: boolean) => {
                  this.strictHostKey = isOn;
                  await PrefsHelper.getInstance().setStrictHostKey(isOn);
                  showToast(isOn ? '已开启严格主机密钥校验' : '已切换为 TOFU 首次信任模式');
                })
            }
            .width('100%')

            Column({ space: 8 }) {
              Text('SSH2 / SFTP 安全传输引擎 (libssh2 + OpenSSL 3.5)')
                .fontSize(13)
                .fontWeight(FontWeight.Bold)
                .fontColor(AppColors.SUCCESS)
              Text('端侧建立加密 SSH2 会话与 SFTP 长连接，支持 Ed25519 / Curve25519、AES-GCM / ChaCha20-Poly1305、密码与 keyboard-interactive 认证、应用内生成/导入 Ed25519/RSA/ECDSA 私钥及带进度与取消控制的流式文件传输。')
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

          // Local Data & Credential Encryption Status Card
          Column({ space: 10 }) {
            Text('本地数据与凭据加密状态')
              .fontSize(15)
              .fontWeight(FontWeight.Bold)
              .fontColor(this.palette().textPrimary)

            Row({ space: 10 }) {
              Column({ space: 2 }) {
                Text('RdbStore 数据库加密 (S2)')
                  .fontSize(13)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(this.palette().textPrimary)
                Text('主机密码、SSH 私钥与会话记录落盘加密保护')
                  .fontSize(11)
                  .fontColor(this.palette().textMuted)
              }
              .alignItems(HorizontalAlign.Start)
              .layoutWeight(1)

              Text(this.dbEncrypted ? '已开启 AES' : '兼容模式')
                .fontSize(11)
                .fontWeight(FontWeight.Bold)
                .padding({ left: 8, right: 8, top: 4, bottom: 4 })
                .borderRadius(8)
                .backgroundColor(this.dbEncrypted ? this.palette().successBg : this.palette().warningBg)
                .fontColor(this.dbEncrypted ? AppColors.SUCCESS : AppColors.WARNING)
            }
            .width('100%')

            Divider().color(this.palette().border).strokeWidth(0.5)

            Row({ space: 10 }) {
              Column({ space: 2 }) {
                Text('HUKS 密钥库保护 API Key')
                  .fontSize(13)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(this.palette().textPrimary)
                Text('大模型 API Key 经系统 HUKS AES-256-GCM 加密后存储')
                  .fontSize(11)
                  .fontColor(this.palette().textMuted)
              }
              .alignItems(HorizontalAlign.Start)
              .layoutWeight(1)

              Text(this.vaultHardwareBacked ? 'HUKS 已激活' : '兼容降级')
                .fontSize(11)
                .fontWeight(FontWeight.Bold)
                .padding({ left: 8, right: 8, top: 4, bottom: 4 })
                .borderRadius(8)
                .backgroundColor(this.vaultHardwareBacked ? this.palette().successBg : this.palette().warningBg)
                .fontColor(this.vaultHardwareBacked ? AppColors.SUCCESS : AppColors.WARNING)
            }
            .width('100%')
          }
          .width('100%')
          .padding(16)
          .backgroundColor(this.palette().bgCard)
          .borderRadius(14)
          .shadow(getCardShadow(this.isDark))
          .alignItems(HorizontalAlign.Start)

          // Visual known_hosts Manager Card
          Column({ space: 10 }) {
            Row({ space: 8 }) {
              Text(`已知主机指纹 (${this.knownHosts.length})`)
                .fontSize(15)
                .fontWeight(FontWeight.Bold)
                .fontColor(this.palette().textPrimary)
                .layoutWeight(1)

              if (this.knownHosts.length > 0) {
                Text('清空全部')
                  .fontSize(12)
                  .fontColor(AppColors.DANGER)
                  .onClick(() => {
                    this.openClearAllDialog();
                  })
              }
            }
            .width('100%')

            Text('检测到已记录主机公钥指纹变化时将自动阻断连接以防范中间人攻击。服务器重装或更换密钥后，可在下方单条移除旧指纹。')
              .fontSize(12)
              .lineHeight(18)
              .fontColor(this.palette().textSecondary)

            if (this.knownHosts.length === 0) {
              Text('暂无已记录的 SSH 主机指纹（首次成功连接真实 SSH 服务器后会自动写入）')
                .width('100%')
                .padding(12)
                .fontSize(12)
                .fontColor(this.palette().textMuted)
                .backgroundColor(this.palette().bgInput)
                .borderRadius(10)
            } else {
              Column({ space: 8 }) {
                ForEach(this.knownHosts, (entry: NativeKnownHostEntry) => {
                  Column({ space: 6 }) {
                    Row({ space: 8 }) {
                      Text(entry.target)
                        .fontSize(13)
                        .fontWeight(FontWeight.Bold)
                        .fontFamily('monospace')
                        .fontColor(this.palette().textPrimary)
                        .layoutWeight(1)
                        .maxLines(1)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })

                      Text(entry.keyType)
                        .fontSize(10)
                        .fontFamily('monospace')
                        .padding({ left: 6, right: 6, top: 2, bottom: 2 })
                        .borderRadius(6)
                        .backgroundColor(this.palette().primaryLight)
                        .fontColor(this.palette().primary)

                      Button('移除')
                        .height(26)
                        .fontSize(11)
                        .padding({ left: 8, right: 8 })
                        .backgroundColor(this.palette().dangerBg)
                        .fontColor(AppColors.DANGER)
                        .onClick(() => {
                          const removed: boolean = NativeSshTransport.removeKnownHost(entry.host, entry.port);
                          this.refreshKnownHosts();
                          showToast(removed ? `已移除 ${entry.target}` : '移除失败');
                        })
                    }
                    .width('100%')

                    Text(entry.fingerprint)
                      .width('100%')
                      .fontSize(11)
                      .fontFamily('monospace')
                      .fontColor(this.palette().textSecondary)
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                      .onClick(() => {
                        copyToClipboard(entry.fingerprint, '已复制 SHA-256 指纹');
                      })
                  }
                  .width('100%')
                  .padding(10)
                  .backgroundColor(this.palette().bgInput)
                  .borderRadius(10)
                  .alignItems(HorizontalAlign.Start)
                }, (entry: NativeKnownHostEntry) => `${entry.target}_${entry.keyType}_${entry.fingerprint}`)
              }
              .width('100%')
            }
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
