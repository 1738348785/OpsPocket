import { AppColors } from '../../common/Constants';
import { ThemePalette, getPalette } from '../../common/ThemeManager';
import { ProfileInfo } from '../../model/AgentModel';
import { HostItem } from '../../model/HostModel';

@CustomDialog
export struct ProfileEditDialog {
  @StorageProp('darkMode') isDark: boolean = false;
  controller?: CustomDialogController;
  initialProfile: ProfileInfo = {
    name: '',
    role: ''
  };
  onConfirm: (updated: ProfileInfo) => void = () => {};

  @State draftName: string = '';
  @State draftRole: string = '';

  aboutToAppear(): void {
    this.draftName = this.initialProfile.name;
    this.draftRole = this.initialProfile.role;
  }

  private palette(): ThemePalette {
    return getPalette(this.isDark);
  }

  build() {
    Column({ space: 12 }) {
      Text('编辑个人资料')
        .fontSize(17)
        .fontWeight(FontWeight.Bold)
        .fontColor(this.palette().textPrimary)

      TextInput({ placeholder: '昵称 / 名称', text: this.draftName })
        .height(40)
        .fontColor(this.palette().textPrimary)
        .placeholderColor(this.palette().textMuted)
        .backgroundColor(this.palette().bgInput)
        .onChange((val: string) => {
          this.draftName = val;
        })
      TextInput({ placeholder: '技术方向 / 个人签名', text: this.draftRole })
        .height(40)
        .fontColor(this.palette().textPrimary)
        .placeholderColor(this.palette().textMuted)
        .backgroundColor(this.palette().bgInput)
        .onChange((val: string) => {
          this.draftRole = val;
        })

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
          .enabled(this.draftName.trim() !== '')
          .onClick(() => {
            this.onConfirm({
              name: this.draftName.trim(),
              role: this.draftRole.trim()
            });
            this.controller?.close();
          })
      }
    }
    .width('100%')
    .constraintSize({ maxWidth: 480 })
    .padding(18)
    .backgroundColor(this.palette().bgCard)
    .borderRadius(16)
  }
}

@CustomDialog
export struct DangerCommandDialog {
  @StorageProp('darkMode') isDark: boolean = false;
  controller?: CustomDialogController;
  commandText: string = '';
  reason: string = '';
  onConfirmExecute: () => void = () => {};

  private palette(): ThemePalette {
    return getPalette(this.isDark);
  }

  build() {
    Column({ space: 12 }) {
      Text('高危指令安全拦截')
        .fontSize(18)
        .fontWeight(FontWeight.Bold)
        .fontColor(AppColors.DANGER)
      Text(this.reason)
        .fontSize(13)
        .fontColor(this.palette().textPrimary)
      Text(this.commandText)
        .width('100%')
        .padding(10)
        .fontSize(13)
        .fontFamily('monospace')
        .fontColor('#FCA5A5')
        .backgroundColor(AppColors.BG_TERMINAL)
        .borderRadius(8)

      Row({ space: 10 }) {
        Button('取消拦截')
          .layoutWeight(1)
          .height(40)
          .backgroundColor(this.palette().bgInput)
          .fontColor(this.palette().textSecondary)
          .onClick(() => {
            this.controller?.close();
          })
        Button('确认执行')
          .layoutWeight(1)
          .height(40)
          .backgroundColor(AppColors.DANGER)
          .fontColor(Color.White)
          .onClick(() => {
            this.onConfirmExecute();
            this.controller?.close();
          })
      }
    }
    .width('100%')
    .constraintSize({ maxWidth: 480 })
    .padding(18)
    .backgroundColor(this.palette().bgCard)
    .borderRadius(16)
  }
}

@CustomDialog
export struct ImportBackupDialog {
  @StorageProp('darkMode') isDark: boolean = false;
  controller?: CustomDialogController;
  onConfirm: (rawJson: string) => void = () => {};
  @State draftJson: string = '';

  private palette(): ThemePalette {
    return getPalette(this.isDark);
  }

  build() {
    Column({ space: 10 }) {
      Text('导入 JSON 备份恢复')
        .fontSize(17)
        .fontWeight(FontWeight.Bold)
        .fontColor(this.palette().textPrimary)
      Text('粘贴导出的 OpsPocket JSON，将按名称去重后追加至本地数据（已脱敏的密码/私钥置空）。')
        .fontSize(12)
        .fontColor(this.palette().textSecondary)
      TextArea({ placeholder: '在此粘贴 {"app": "OpsPocket", ...} 备份 JSON', text: this.draftJson })
        .height(220)
        .fontSize(11)
        .fontFamily('monospace')
        .fontColor(this.palette().textPrimary)
        .placeholderColor(this.palette().textMuted)
        .backgroundColor(this.palette().bgInput)
        .borderRadius(10)
        .onChange((val: string) => {
          this.draftJson = val;
        })
      Row({ space: 10 }) {
        Button('取消')
          .layoutWeight(1)
          .height(40)
          .backgroundColor(this.palette().bgInput)
          .fontColor(this.palette().textSecondary)
          .onClick(() => {
            this.controller?.close();
          })
        Button('开始导入')
          .layoutWeight(1)
          .height(40)
          .backgroundColor(this.palette().primary)
          .fontColor(Color.White)
          .enabled(this.draftJson.trim().startsWith('{'))
          .onClick(() => {
            this.onConfirm(this.draftJson.trim());
            this.controller?.close();
          })
      }
    }
    .width('100%')
    .constraintSize({ maxWidth: 640 })
    .padding(18)
    .backgroundColor(this.palette().bgCard)
    .borderRadius(16)
  }
}

@CustomDialog
export struct ConfirmActionDialog {
  @StorageProp('darkMode') isDark: boolean = false;
  controller?: CustomDialogController;
  title: string = '确认操作';
  message: string = '';
  confirmLabel: string = '确认';
  isDanger: boolean = true;
  onConfirm: () => void = () => {};

  private palette(): ThemePalette {
    return getPalette(this.isDark);
  }

  build() {
    Column({ space: 12 }) {
      Text(this.title)
        .fontSize(17)
        .fontWeight(FontWeight.Bold)
        .fontColor(this.isDanger ? AppColors.DANGER : this.palette().textPrimary)
      Text(this.message)
        .fontSize(13)
        .lineHeight(19)
        .fontColor(this.palette().textSecondary)

      Row({ space: 10 }) {
        Button('取消')
          .layoutWeight(1)
          .height(40)
          .backgroundColor(this.palette().bgInput)
          .fontColor(this.palette().textSecondary)
          .onClick(() => {
            this.controller?.close();
          })
        Button(this.confirmLabel)
          .layoutWeight(1)
          .height(40)
          .backgroundColor(this.isDanger ? AppColors.DANGER : this.palette().primary)
          .fontColor(Color.White)
          .onClick(() => {
            this.controller?.close();
            this.onConfirm();
          })
      }
      .margin({ top: 4 })
    }
    .width('100%')
    .constraintSize({ maxWidth: 460 })
    .padding(18)
    .backgroundColor(this.palette().bgCard)
    .borderRadius(16)
  }
}

@CustomDialog
export struct TargetHostPickerDialog {
  @StorageProp('darkMode') isDark: boolean = false;
  controller?: CustomDialogController;
  hosts: HostItem[] = [];
  commandPreview: string = '';
  lastHostId: number = 0;
  onSelectHost: (host: HostItem) => void = () => {};

  private palette(): ThemePalette {
    return getPalette(this.isDark);
  }

  private badgeLabel(item: HostItem): string {
    if (item.mode === 'local') {
      return 'LOCAL';
    }
    if (item.mode === 'sandbox') {
      return '沙箱';
    }
    return 'SSH';
  }

  private badgeBg(item: HostItem): string {
    if (item.mode === 'sandbox') {
      return this.palette().successBg;
    }
    return this.palette().primaryLight;
  }

  private badgeColor(item: HostItem): string {
    if (item.mode === 'local') {
      return AppColors.CYAN;
    }
    if (item.mode === 'sandbox') {
      return AppColors.SUCCESS;
    }
    return this.palette().primary;
  }

  build() {
    Column({ space: 10 }) {
      Text('选择目标终端主机')
        .fontSize(17)
        .fontWeight(FontWeight.Bold)
        .fontColor(this.palette().textPrimary)

      if (this.commandPreview.trim() !== '') {
        Text(this.commandPreview.trim())
          .width('100%')
          .padding(9)
          .fontSize(11)
          .fontFamily('monospace')
          .fontColor(AppColors.TEXT_TERMINAL_CYAN)
          .backgroundColor(AppColors.BG_TERMINAL)
          .borderRadius(8)
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }

      Scroll() {
        Column({ space: 8 }) {
          ForEach(this.hosts, (item: HostItem) => {
            Row({ space: 10 }) {
              Text(this.badgeLabel(item))
                .fontSize(10)
                .fontWeight(FontWeight.Bold)
                .padding({ left: 7, right: 7, top: 3, bottom: 3 })
                .borderRadius(6)
                .backgroundColor(this.badgeBg(item))
                .fontColor(this.badgeColor(item))

              Column({ space: 2 }) {
                Row({ space: 6 }) {
                  Text(item.name)
                    .fontSize(13)
                    .fontWeight(FontWeight.Medium)
                    .fontColor(this.palette().textPrimary)
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                    .layoutWeight(1)
                  if (this.lastHostId > 0 && item.id === this.lastHostId) {
                    Text('上次使用')
                      .fontSize(10)
                      .padding({ left: 6, right: 6, top: 2, bottom: 2 })
                      .borderRadius(8)
                      .backgroundColor(this.palette().primaryLight)
                      .fontColor(this.palette().primary)
                  }
                }
                .width('100%')

                Text(item.mode === 'local'
                  ? '本机诊断终端（仅支持 ping / dns / tls / scan / curl 等内置命令）'
                  : `${item.username}@${item.host}:${item.port}`)
                  .fontSize(11)
                  .fontFamily(item.mode === 'local' ? 'sans-serif' : 'monospace')
                  .fontColor(this.palette().textMuted)
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
              }
              .alignItems(HorizontalAlign.Start)
              .layoutWeight(1)

              Text('›')
                .fontSize(16)
                .fontColor(this.palette().textMuted)
            }
            .width('100%')
            .padding(11)
            .backgroundColor(this.palette().bgInput)
            .borderRadius(10)
            .onClick(() => {
              this.controller?.close();
              this.onSelectHost(item);
            })
          }, (item: HostItem) => `${item.id}_${item.mode}_${item.name}`)
        }
        .width('100%')
      }
      .constraintSize({ maxHeight: 280 })
      .scrollBar(BarState.Off)
      .width('100%')

      Button('取消')
        .width('100%')
        .height(38)
        .fontSize(13)
        .backgroundColor(this.palette().bgInput)
        .fontColor(this.palette().textSecondary)
        .onClick(() => {
          this.controller?.close();
        })
    }
    .width('100%')
    .constraintSize({ maxWidth: 480 })
    .padding(18)
    .backgroundColor(this.palette().bgCard)
    .borderRadius(16)
  }
}

@CustomDialog
export struct RemoteExecConfirmDialog {
  @StorageProp('darkMode') isDark: boolean = false;
  controller?: CustomDialogController;
  hostName: string = '';
  hostEndpoint: string = '';
  commandText: string = '';
  dangerReason: string = '';
  onDecision: (approved: boolean) => void = () => {};
  private decided: boolean = false;

  aboutToDisappear(): void {
    if (!this.decided) {
      this.decided = true;
      this.onDecision(false);
    }
  }

  private resolve(approved: boolean): void {
    if (!this.decided) {
      this.decided = true;
      this.onDecision(approved);
    }
    this.controller?.close();
  }

  private palette(): ThemePalette {
    return getPalette(this.isDark);
  }

  build() {
    Column({ space: 12 }) {
      Row({ space: 8 }) {
        Text('SSH')
          .fontSize(11)
          .fontWeight(FontWeight.Bold)
          .padding({ left: 8, right: 8, top: 3, bottom: 3 })
          .borderRadius(6)
          .backgroundColor(this.dangerReason !== '' ? this.palette().dangerBg : this.palette().primaryLight)
          .fontColor(this.dangerReason !== '' ? AppColors.DANGER : this.palette().primary)

        Text('AI 请求远程执行授权')
          .fontSize(17)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.dangerReason !== '' ? AppColors.DANGER : this.palette().textPrimary)
          .layoutWeight(1)
      }
      .width('100%')

      Column({ space: 2 }) {
        Text(`目标主机：${this.hostName}`)
          .fontSize(13)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.palette().textPrimary)
        Text(this.hostEndpoint)
          .fontSize(11)
          .fontFamily('monospace')
          .fontColor(this.palette().textSecondary)
      }
      .width('100%')
      .padding(10)
      .backgroundColor(this.palette().bgInput)
      .borderRadius(10)
      .alignItems(HorizontalAlign.Start)

      if (this.dangerReason !== '') {
        Column({ space: 3 }) {
          Text('高危命令安全预警')
            .fontSize(12)
            .fontWeight(FontWeight.Bold)
            .fontColor(AppColors.DANGER)
          Text(this.dangerReason)
            .fontSize(12)
            .fontColor(AppColors.DANGER)
        }
        .width('100%')
        .padding(10)
        .backgroundColor(this.palette().dangerBg)
        .borderRadius(10)
        .alignItems(HorizontalAlign.Start)
      }

      Column({ space: 4 }) {
        Text('待执行命令（超时上限 10 秒）')
          .fontSize(11)
          .fontColor(this.palette().textMuted)
        Text(this.commandText)
          .width('100%')
          .padding(10)
          .fontSize(12)
          .fontFamily('monospace')
          .fontColor(this.dangerReason !== '' ? '#FCA5A5' : AppColors.TEXT_TERMINAL_GREEN)
          .backgroundColor(AppColors.BG_TERMINAL)
          .borderRadius(8)
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)

      Row({ space: 10 }) {
        Button('拒绝')
          .layoutWeight(1)
          .height(40)
          .backgroundColor(this.palette().bgInput)
          .fontColor(this.palette().textSecondary)
          .onClick(() => {
            this.resolve(false);
          })
        Button(this.dangerReason !== '' ? '仍要授权执行' : '授权执行')
          .layoutWeight(1)
          .height(40)
          .backgroundColor(this.dangerReason !== '' ? AppColors.DANGER : this.palette().primary)
          .fontColor(Color.White)
          .onClick(() => {
            this.resolve(true);
          })
      }
      .margin({ top: 2 })
    }
    .width('100%')
    .constraintSize({ maxWidth: 480 })
    .padding(18)
    .backgroundColor(this.palette().bgCard)
    .borderRadius(16)
  }
}
