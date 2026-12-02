import { fileIo, picker } from '@kit.CoreFileKit';
import { AppColors } from '../../common/Constants';
import { ThemePalette, getPalette } from '../../common/ThemeManager';
import { AuthType, HostItem, HostMode, createDefaultHost } from '../../model/HostModel';
import { NativeSshTransport } from '../../services/NativeSshTransport';
import { NativeKeypairResult, NativeProbeResult } from 'libopspocket_ssh.so';
import { copyToClipboard, formatErrorMessage, showToast } from '../../common/Utils';

@CustomDialog
export struct HostEditDialog {
  @StorageProp('darkMode') isDark: boolean = false;
  controller?: CustomDialogController;
  initialHost: HostItem = createDefaultHost();
  isEdit: boolean = false;
  onConfirm: (saved: HostItem) => void = () => {};

  @State draftName: string = '';
  @State draftMode: HostMode = 'ssh';
  @State draftHost: string = '';
  @State draftPort: string = '22';
  @State draftUser: string = 'root';
  @State draftAuthType: AuthType = 'password';
  @State draftPass: string = '';
  @State draftPrivateKey: string = '';
  @State draftGroup: string = '云服务器';
  @State draftRemark: string = '';
  @State isTestingSsh: boolean = false;
  @State testResultMsg: string = '';
  @State testResultOk: boolean = false;
  @State generatedPubKey: string = '';
  @State generatedFingerprint: string = '';

  private async importPrivateKeyFromFile(): Promise<void> {
    let opened: fileIo.File | null = null;
    try {
      const hostCtx: Context | undefined = this.getUIContext().getHostContext();
      const docPicker: picker.DocumentViewPicker = hostCtx !== undefined
        ? new picker.DocumentViewPicker(hostCtx)
        : new picker.DocumentViewPicker();
      const uris: string[] = await docPicker.select({ maxSelectNumber: 1 });
      if (uris.length === 0) {
        return;
      }
      opened = fileIo.openSync(uris[0], fileIo.OpenMode.READ_ONLY);
      const st: fileIo.Stat = fileIo.statSync(opened.fd);
      if (st.size <= 0 || st.size > 64 * 1024) {
        showToast('私钥文件为空或超过 64KB 限制');
        return;
      }
      const buf: ArrayBuffer = new ArrayBuffer(st.size);
      const n: number = fileIo.readSync(opened.fd, buf);
      if (n <= 0) {
        showToast('读取私钥文件失败');
        return;
      }
      const bytes: Uint8Array = new Uint8Array(buf, 0, n);
      let text: string = '';
      for (let i = 0; i < bytes.length; i++) {
        if (bytes[i] === 0x00) {
          showToast('所选文件包含二进制字节，不是有效的 PEM / OpenSSH 私钥');
          return;
        }
        text += String.fromCharCode(bytes[i]);
      }
      const cleaned: string = text.trim();
      if (!cleaned.includes('PRIVATE KEY')) {
        showToast('文件内容缺少 PRIVATE KEY 头，请确认所选为私钥而非公钥');
        return;
      }
      this.draftPrivateKey = cleaned;
      this.generatedPubKey = '';
      this.generatedFingerprint = '';
      showToast('已导入私钥内容');
    } catch (err) {
      showToast(`导入私钥失败：${formatErrorMessage(err, '无法读取所选文件')}`);
    } finally {
      if (opened !== null) {
        try {
          fileIo.closeSync(opened);
        } catch (_closeErr) {
          // Ignore close error
        }
      }
    }
  }

  private generateEd25519Key(): void {
    const label: string = this.draftName.trim() !== '' ? this.draftName.trim().replace(/\s+/g, '_') : 'opspocket';
    const res: NativeKeypairResult = NativeSshTransport.generateEd25519Keypair(`opspocket-${label}`, this.draftPass);
    if (!res.ok) {
      showToast(res.error !== '' ? res.error : '生成 Ed25519 密钥对失败');
      return;
    }
    this.draftPrivateKey = res.privateKeyPem.trim();
    this.generatedPubKey = res.publicKeyOpenSsh;
    this.generatedFingerprint = res.fingerprint;
    copyToClipboard(res.publicKeyOpenSsh, '已生成 Ed25519 密钥对并复制公钥，请粘贴至服务器 authorized_keys');
  }

  aboutToAppear(): void {
    this.draftName = this.initialHost.name;
    this.draftMode = this.initialHost.mode;
    this.draftHost = this.initialHost.host;
    this.draftPort = this.initialHost.mode === 'local'
      ? '0'
      : (this.initialHost.port > 0 ? `${this.initialHost.port}` : '22');
    this.draftUser = this.initialHost.username;
    this.draftAuthType = this.initialHost.authType;
    this.draftPass = this.initialHost.password;
    this.draftPrivateKey = this.initialHost.privateKey;
    this.draftGroup = this.initialHost.groupName;
    this.draftRemark = this.initialHost.remark;
  }

  private palette(): ThemePalette {
    return getPalette(this.isDark);
  }

  build() {
    Scroll() {
      Column({ space: 10 }) {
        Text(this.isEdit ? '编辑主机节点' : '新增主机节点')
          .fontSize(18)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.palette().textPrimary)

        Row({ space: 6 }) {
          Button('SSH 远程')
            .layoutWeight(1)
            .height(34)
            .fontSize(12)
            .backgroundColor(this.draftMode === 'ssh' ? this.palette().primary : this.palette().bgInput)
            .fontColor(this.draftMode === 'ssh' ? Color.White : this.palette().textSecondary)
            .onClick(() => {
              this.draftMode = 'ssh';
              if (this.draftGroup === '仿真沙箱' || this.draftGroup === '本机终端') {
                this.draftGroup = '云服务器';
              }
              if (this.draftHost.trim() === 'localhost') {
                this.draftHost = '';
              }
              if (this.draftPort.trim() === '0' || this.draftPort.trim() === '') {
                this.draftPort = '22';
              }
              if (this.draftUser.trim() === 'local' || this.draftUser.trim() === '') {
                this.draftUser = 'root';
              }
            })
          Button('Local 本机')
            .layoutWeight(1)
            .height(34)
            .fontSize(12)
            .backgroundColor(this.draftMode === 'local' ? this.palette().primary : this.palette().bgInput)
            .fontColor(this.draftMode === 'local' ? Color.White : this.palette().textSecondary)
            .onClick(() => {
              this.draftMode = 'local';
              this.draftGroup = '本机终端';
              if (this.draftName.trim() === '') {
                this.draftName = 'Local（本机网络与工具终端）';
              }
              this.draftHost = 'localhost';
              this.draftPort = '0';
              this.draftUser = 'local';
            })
          Button('仿真沙箱')
            .layoutWeight(1)
            .height(34)
            .fontSize(12)
            .backgroundColor(this.draftMode === 'sandbox' ? this.palette().primary : this.palette().bgInput)
            .fontColor(this.draftMode === 'sandbox' ? Color.White : this.palette().textSecondary)
            .onClick(() => {
              this.draftMode = 'sandbox';
              this.draftGroup = '仿真沙箱';
              if (this.draftHost.trim() === '' || this.draftHost.trim() === 'localhost') {
                this.draftHost = '127.0.0.1';
              }
              if (this.draftPort.trim() === '0' || this.draftPort.trim() === '') {
                this.draftPort = '22';
              }
              if (this.draftUser.trim() === 'local' || this.draftUser.trim() === '') {
                this.draftUser = 'ops';
              }
            })
        }

        TextInput({ placeholder: this.draftMode === 'local' ? '节点名称（如 Local 本机终端）' : '节点名称（如 aliyun-ecs）', text: this.draftName })
          .height(40)
          .fontColor(this.palette().textPrimary)
          .placeholderColor(this.palette().textMuted)
          .backgroundColor(this.palette().bgInput)
          .onChange((val: string) => {
            this.draftName = val;
          })

        if (this.draftMode === 'local') {
          Text('Local 模式直接运行在当前鸿蒙设备与沙箱目录（~/local_home）：支持真实 ping / dns / tls / scan / curl / ifconfig / netcheck 与真实沙箱文件操作。')
            .width('100%')
            .padding(10)
            .fontSize(12)
            .lineHeight(18)
            .fontColor(this.palette().textSecondary)
            .backgroundColor(this.palette().bgInput)
            .borderRadius(8)
        } else {
          Row({ space: 8 }) {
            TextInput({ placeholder: 'IP / 域名', text: this.draftHost })
              .layoutWeight(3)
              .height(40)
              .fontColor(this.palette().textPrimary)
              .placeholderColor(this.palette().textMuted)
              .backgroundColor(this.palette().bgInput)
              .onChange((val: string) => {
                this.draftHost = val;
              })
            TextInput({ placeholder: '端口', text: this.draftPort })
              .layoutWeight(1)
              .height(40)
              .type(InputType.Number)
              .fontColor(this.palette().textPrimary)
              .placeholderColor(this.palette().textMuted)
              .backgroundColor(this.palette().bgInput)
              .onChange((val: string) => {
                this.draftPort = val;
              })
          }

          TextInput({ placeholder: '用户名', text: this.draftUser })
            .height(40)
            .fontColor(this.palette().textPrimary)
            .placeholderColor(this.palette().textMuted)
            .backgroundColor(this.palette().bgInput)
            .onChange((val: string) => {
              this.draftUser = val;
            })
        }

        if (this.draftMode === 'ssh') {
          Row({ space: 8 }) {
            Button('密码认证')
              .layoutWeight(1)
              .height(32)
              .fontSize(12)
              .backgroundColor(this.draftAuthType === 'password' ? this.palette().primaryLight : this.palette().bgInput)
              .fontColor(this.draftAuthType === 'password' ? this.palette().primary : this.palette().textSecondary)
              .onClick(() => {
                this.draftAuthType = 'password';
              })
            Button('SSH 私钥')
              .layoutWeight(1)
              .height(32)
              .fontSize(12)
              .backgroundColor(this.draftAuthType === 'key' ? this.palette().primaryLight : this.palette().bgInput)
              .fontColor(this.draftAuthType === 'key' ? this.palette().primary : this.palette().textSecondary)
              .onClick(() => {
                this.draftAuthType = 'key';
              })
          }

          if (this.draftAuthType === 'key') {
            Row({ space: 8 }) {
              Button('导入私钥文件')
                .layoutWeight(1)
                .height(30)
                .fontSize(11)
                .backgroundColor(this.palette().bgInput)
                .fontColor(this.palette().textPrimary)
                .onClick(() => {
                  this.importPrivateKeyFromFile();
                })
              Button('生成 Ed25519 密钥')
                .layoutWeight(1)
                .height(30)
                .fontSize(11)
                .backgroundColor(this.palette().primaryLight)
                .fontColor(this.palette().primary)
                .onClick(() => {
                  this.generateEd25519Key();
                })
            }
            .width('100%')

            TextArea({ placeholder: '粘贴或导入 Ed25519 / RSA / ECDSA 私钥（OPENSSH 或 PEM 格式）', text: this.draftPrivateKey })
              .height(92)
              .fontSize(11)
              .fontFamily('monospace')
              .fontColor(this.palette().textPrimary)
              .placeholderColor(this.palette().textMuted)
              .backgroundColor(this.palette().bgInput)
              .onChange((val: string) => {
                this.draftPrivateKey = val;
              })

            if (this.generatedPubKey !== '') {
              Column({ space: 6 }) {
                Row({ space: 6 }) {
                  Text(`已生成 Ed25519 公钥 · ${this.generatedFingerprint}`)
                    .fontSize(10)
                    .fontFamily('monospace')
                    .fontColor(AppColors.SUCCESS)
                    .layoutWeight(1)
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                  Button('复制公钥')
                    .height(24)
                    .fontSize(10)
                    .padding({ left: 8, right: 8 })
                    .backgroundColor(this.palette().primary)
                    .fontColor(Color.White)
                    .onClick(() => {
                      copyToClipboard(this.generatedPubKey, '已复制 OpenSSH 公钥');
                    })
                }
                .width('100%')

                Text(this.generatedPubKey)
                  .width('100%')
                  .fontSize(10)
                  .fontFamily('monospace')
                  .fontColor(this.palette().textSecondary)
                  .maxLines(2)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
              }
              .width('100%')
              .padding(8)
              .backgroundColor(this.palette().successBg)
              .borderRadius(8)
            }

            TextInput({ placeholder: '私钥密码短语 Passphrase（无加密可留空；生成密钥时亦可作为加密口令）', text: this.draftPass })
              .height(38)
              .type(InputType.Password)
              .fontColor(this.palette().textPrimary)
              .placeholderColor(this.palette().textMuted)
              .backgroundColor(this.palette().bgInput)
              .onChange((val: string) => {
                this.draftPass = val;
              })
          } else {
            TextInput({ placeholder: 'SSH 登录密码', text: this.draftPass })
              .height(40)
              .type(InputType.Password)
              .fontColor(this.palette().textPrimary)
              .placeholderColor(this.palette().textMuted)
              .backgroundColor(this.palette().bgInput)
              .onChange((val: string) => {
                this.draftPass = val;
              })
          }
        }

        Flex({ wrap: FlexWrap.Wrap }) {
          ForEach(['本机终端', '云服务器', '实验室', '仿真沙箱'], (grp: string) => {
            Text(grp)
              .fontSize(12)
              .padding({ left: 10, right: 10, top: 6, bottom: 6 })
              .margin({ right: 6, bottom: 6 })
              .borderRadius(14)
              .backgroundColor(this.draftGroup === grp ? this.palette().primaryLight : this.palette().bgInput)
              .fontColor(this.draftGroup === grp ? this.palette().primary : this.palette().textSecondary)
              .onClick(() => {
                this.draftGroup = grp;
              })
          }, (grp: string) => grp)
        }
        .width('100%')

        TextInput({ placeholder: '用途备注', text: this.draftRemark })
          .height(40)
          .fontColor(this.palette().textPrimary)
          .placeholderColor(this.palette().textMuted)
          .backgroundColor(this.palette().bgInput)
          .onChange((val: string) => {
            this.draftRemark = val;
          })

        if (this.draftMode === 'ssh') {
          Row({ space: 8 }) {
            Button(this.isTestingSsh ? '测试中...' : '测试连接')
              .layoutWeight(1)
              .height(34)
              .fontSize(12)
              .enabled(!this.isTestingSsh && this.draftHost.trim() !== '')
              .backgroundColor(this.palette().primaryLight)
              .fontColor(this.palette().primary)
              .onClick(async () => {
                const rawPort: string = this.draftPort.trim();
                let portNum: number = 22;
                if (rawPort !== '') {
                  const p: number = parseInt(rawPort, 10);
                  if (isNaN(p) || p < 1 || p > 65535 || !/^\d+$/.test(rawPort)) {
                    showToast('端口号必须在 1 ~ 65535 之间');
                    return;
                  }
                  portNum = p;
                }
                this.isTestingSsh = true;
                this.testResultMsg = '正在连接服务器并验证 SSH 认证...';
                this.testResultOk = false;
                const probeTarget: HostItem = {
                  id: this.initialHost.id,
                  name: this.draftName.trim() === '' ? 'probe' : this.draftName.trim(),
                  mode: 'ssh',
                  host: this.draftHost.trim(),
                  port: portNum,
                  username: this.draftUser.trim() === '' ? 'root' : this.draftUser.trim(),
                  authType: this.draftAuthType,
                  password: this.draftPass,
                  privateKey: this.draftPrivateKey.trim(),
                  groupName: this.draftGroup,
                  remark: this.draftRemark,
                  isPinned: false,
                  updatedAt: Date.now()
                };
                const res: NativeProbeResult = await NativeSshTransport.probeHost(probeTarget);
                this.isTestingSsh = false;
                this.testResultOk = res.ok;
                this.testResultMsg = res.ok
                  ? `连接成功 (${res.latencyMs}ms) · ${res.fingerprint}`
                  : res.message;
              })

            if (this.draftHost.trim() !== '') {
              Button('清指纹')
                .height(34)
                .fontSize(11)
                .backgroundColor(this.palette().bgInput)
                .fontColor(this.palette().textSecondary)
                .onClick(() => {
                  const p: number = parseInt(this.draftPort.trim(), 10);
                  const removed: boolean = NativeSshTransport.removeKnownHost(
                    this.draftHost.trim(),
                    !isNaN(p) && p > 0 && p <= 65535 ? p : 22
                  );
                  showToast(removed ? '已移除该主机旧指纹记录' : '未找到该主机的历史指纹');
                })
            }
          }
          .width('100%')

          if (this.testResultMsg !== '') {
            Text(this.testResultMsg)
              .width('100%')
              .padding(8)
              .fontSize(11)
              .fontColor(this.testResultOk ? AppColors.SUCCESS : AppColors.DANGER)
              .backgroundColor(this.palette().bgInput)
              .borderRadius(8)
          }
        }

        Row({ space: 10 }) {
          Button('取消')
            .layoutWeight(1)
            .height(40)
            .backgroundColor(this.palette().bgInput)
            .fontColor(this.palette().textSecondary)
            .onClick(() => {
              this.controller?.close();
            })
          Button('保存')
            .layoutWeight(1)
            .height(40)
            .backgroundColor(this.palette().primary)
            .fontColor(Color.White)
            .enabled(
              this.draftName.trim() !== '' &&
                (this.draftMode === 'local' || this.draftHost.trim() !== '') &&
                (this.draftMode !== 'ssh' || this.draftAuthType === 'password' || this.draftPrivateKey.trim() !== '')
            )
            .onClick(() => {
              let finalHost: string = this.draftHost.trim();
              let finalPort: number = 22;
              let finalUser: string = this.draftUser.trim() === '' ? 'root' : this.draftUser.trim();
              let finalAuthType: AuthType = this.draftAuthType;
              let finalPass: string = this.draftPass;
              let finalPrivateKey: string = this.draftPrivateKey.trim();

              if (this.draftMode === 'local') {
                finalHost = 'localhost';
                finalPort = 0;
                finalUser = 'local';
                finalAuthType = 'password';
                finalPass = '';
                finalPrivateKey = '';
              } else {
                const rawPort: string = this.draftPort.trim();
                if (rawPort !== '') {
                  const portNum: number = parseInt(rawPort, 10);
                  if (isNaN(portNum) || portNum < 1 || portNum > 65535 || !/^\d+$/.test(rawPort)) {
                    showToast('端口号必须在 1 ~ 65535 之间');
                    return;
                  }
                  finalPort = portNum;
                }
              }
              const result: HostItem = {
                id: this.initialHost.id,
                name: this.draftName.trim(),
                mode: this.draftMode,
                host: finalHost,
                port: finalPort,
                username: finalUser,
                authType: finalAuthType,
                password: finalPass,
                privateKey: finalPrivateKey,
                groupName: this.draftGroup,
                remark: this.draftRemark.trim(),
                isPinned: this.initialHost.isPinned,
                updatedAt: Date.now()
              };
              this.onConfirm(result);
              this.controller?.close();
            })
        }
        .margin({ top: 4 })
      }
      .width('100%')
    }
    .constraintSize({ maxHeight: 560, maxWidth: 480 })
    .width('100%')
    .padding(18)
    .backgroundColor(this.palette().bgCard)
    .borderRadius(16)
  }
}
