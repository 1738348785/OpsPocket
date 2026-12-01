import { AppColors } from '../../common/Constants';
import { ThemePalette, getPalette } from '../../common/ThemeManager';
import { AuthType, HostItem, HostMode, createDefaultHost } from '../../model/HostModel';
import { NativeSshTransport } from '../../services/NativeSshTransport';
import { NativeProbeResult } from 'libopspocket_ssh.so';
import { showToast } from '../../common/Utils';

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

  aboutToAppear(): void {
    this.draftName = this.initialHost.name;
    this.draftMode = this.initialHost.mode;
    this.draftHost = this.initialHost.host;
    this.draftPort = this.initialHost.port > 0 ? `${this.initialHost.port}` : '22';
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

        Row({ space: 8 }) {
          Button('SSH 远程')
            .layoutWeight(1)
            .height(34)
            .fontSize(13)
            .backgroundColor(this.draftMode === 'ssh' ? this.palette().primary : this.palette().bgInput)
            .fontColor(this.draftMode === 'ssh' ? Color.White : this.palette().textSecondary)
            .onClick(() => {
              this.draftMode = 'ssh';
              if (this.draftGroup === '仿真沙箱') {
                this.draftGroup = '云服务器';
              }
            })
          Button('本地沙箱')
            .layoutWeight(1)
            .height(34)
            .fontSize(13)
            .backgroundColor(this.draftMode === 'sandbox' ? this.palette().primary : this.palette().bgInput)
            .fontColor(this.draftMode === 'sandbox' ? Color.White : this.palette().textSecondary)
            .onClick(() => {
              this.draftMode = 'sandbox';
              this.draftGroup = '仿真沙箱';
              if (this.draftHost.trim() === '') {
                this.draftHost = '127.0.0.1';
              }
            })
        }

        TextInput({ placeholder: '节点名称（如 aliyun-ecs）', text: this.draftName })
          .height(40)
          .fontColor(this.palette().textPrimary)
          .placeholderColor(this.palette().textMuted)
          .backgroundColor(this.palette().bgInput)
          .onChange((val: string) => {
            this.draftName = val;
          })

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
            TextArea({ placeholder: '粘贴 RSA / ECDSA 私钥（PEM 或 OPENSSH 格式；密码认证支持全部 OpenSSH 服务）', text: this.draftPrivateKey })
              .height(92)
              .fontSize(11)
              .fontFamily('monospace')
              .fontColor(this.palette().textPrimary)
              .placeholderColor(this.palette().textMuted)
              .backgroundColor(this.palette().bgInput)
              .onChange((val: string) => {
                this.draftPrivateKey = val;
              })
            TextInput({ placeholder: '私钥密码短语 Passphrase（无加密可留空）', text: this.draftPass })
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

        Row({ space: 6 }) {
          ForEach(['云服务器', '实验室', '仿真沙箱'], (grp: string) => {
            Text(grp)
              .fontSize(12)
              .padding({ left: 10, right: 10, top: 6, bottom: 6 })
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
            Button(this.isTestingSsh ? '直连测试中...' : '测试直连 (SSH2)')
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
                this.testResultMsg = '正在通过 Native libssh2 握手并验证认证...';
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
                  ? `直连成功 (${res.latencyMs}ms) · ${res.fingerprint}`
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
                this.draftHost.trim() !== '' &&
                (this.draftMode === 'sandbox' || this.draftAuthType === 'password' || this.draftPrivateKey.trim() !== '')
            )
            .onClick(() => {
              const rawPort: string = this.draftPort.trim();
              let finalPort: number = 22;
              if (rawPort !== '') {
                const portNum: number = parseInt(rawPort, 10);
                if (isNaN(portNum) || portNum < 1 || portNum > 65535 || !/^\d+$/.test(rawPort)) {
                  showToast('端口号必须在 1 ~ 65535 之间');
                  return;
                }
                finalPort = portNum;
              }
              const result: HostItem = {
                id: this.initialHost.id,
                name: this.draftName.trim(),
                mode: this.draftMode,
                host: this.draftHost.trim(),
                port: finalPort,
                username: this.draftUser.trim() === '' ? 'root' : this.draftUser.trim(),
                authType: this.draftAuthType,
                password: this.draftPass,
                privateKey: this.draftPrivateKey.trim(),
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
