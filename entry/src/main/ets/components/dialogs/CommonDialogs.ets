import { AppColors } from '../../common/Constants';
import { ThemePalette, getPalette } from '../../common/ThemeManager';
import { ProfileInfo } from '../../model/AgentModel';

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
