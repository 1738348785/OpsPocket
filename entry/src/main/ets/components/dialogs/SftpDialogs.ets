import { AppColors } from '../../common/Constants';
import { ThemePalette, getPalette } from '../../common/ThemeManager';
import { showToast } from '../../common/Utils';

@CustomDialog
export struct TextFileEditDialog {
  @StorageProp('darkMode') isDark: boolean = false;
  controller?: CustomDialogController;
  filePath: string = '';
  initialContent: string = '';
  onSave: (newContent: string) => void = () => {};
  onDiagnose: (content: string) => void = () => {};

  @State draftContent: string = '';

  aboutToAppear(): void {
    this.draftContent = this.initialContent;
  }

  private palette(): ThemePalette {
    return getPalette(this.isDark);
  }

  build() {
    Column({ space: 10 }) {
      Text('在线查看 / 编辑文件')
        .fontSize(17)
        .fontWeight(FontWeight.Bold)
        .fontColor(this.palette().textPrimary)
      Text(this.filePath)
        .fontSize(12)
        .fontColor(AppColors.CYAN)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })

      TextArea({ text: this.draftContent })
        .height(240)
        .fontSize(12)
        .fontFamily('monospace')
        .backgroundColor(AppColors.BG_TERMINAL)
        .fontColor(AppColors.TEXT_TERMINAL)
        .placeholderColor(AppColors.TEXT_MUTED)
        .borderRadius(10)
        .onChange((val: string) => {
          this.draftContent = val;
        })

      Button('一键发给 AI 诊断此日志/配置')
        .width('100%')
        .height(36)
        .fontSize(13)
        .backgroundColor(this.palette().primaryLight)
        .fontColor(this.palette().primary)
        .onClick(() => {
          this.controller?.close();
          this.onDiagnose(this.draftContent);
        })

      Row({ space: 10 }) {
        Button('取消')
          .layoutWeight(1)
          .height(40)
          .backgroundColor(this.palette().bgInput)
          .fontColor(this.palette().textSecondary)
          .onClick(() => {
            showToast('已取消，原文件未修改');
            this.controller?.close();
          })
        Button('保存写回')
          .layoutWeight(1)
          .height(40)
          .backgroundColor(this.palette().primary)
          .fontColor(Color.White)
          .onClick(() => {
            this.onSave(this.draftContent);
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
export struct MkdirDialog {
  @StorageProp('darkMode') isDark: boolean = false;
  controller?: CustomDialogController;
  onConfirm: (dirName: string) => void = () => {};
  @State draftDir: string = '';

  private palette(): ThemePalette {
    return getPalette(this.isDark);
  }

  build() {
    Column({ space: 12 }) {
      Text('新建远程目录')
        .fontSize(17)
        .fontWeight(FontWeight.Bold)
        .fontColor(this.palette().textPrimary)
      TextInput({ placeholder: '输入目录名称（如 logs_backup）', text: this.draftDir })
        .height(40)
        .fontColor(this.palette().textPrimary)
        .placeholderColor(this.palette().textMuted)
        .backgroundColor(this.palette().bgInput)
        .onChange((val: string) => {
          this.draftDir = val;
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
        Button('创建')
          .layoutWeight(1)
          .height(40)
          .backgroundColor(this.palette().primary)
          .fontColor(Color.White)
          .enabled(
            this.draftDir.trim() !== '' &&
              this.draftDir.trim() !== '.' &&
              this.draftDir.trim() !== '..' &&
              !this.draftDir.includes('/')
          )
          .onClick(() => {
            this.onConfirm(this.draftDir.trim());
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
export struct NewFileDialog {
  @StorageProp('darkMode') isDark: boolean = false;
  controller?: CustomDialogController;
  onConfirm: (fileName: string) => void = () => {};
  @State draftName: string = '';

  private palette(): ThemePalette {
    return getPalette(this.isDark);
  }

  build() {
    Column({ space: 12 }) {
      Text('新建远程文本文件')
        .fontSize(17)
        .fontWeight(FontWeight.Bold)
        .fontColor(this.palette().textPrimary)
      TextInput({ placeholder: '输入文件名（如 .env 或 app.conf）', text: this.draftName })
        .height(40)
        .fontColor(this.palette().textPrimary)
        .placeholderColor(this.palette().textMuted)
        .backgroundColor(this.palette().bgInput)
        .onChange((val: string) => {
          this.draftName = val;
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
        Button('创建并编辑')
          .layoutWeight(1)
          .height(40)
          .backgroundColor(this.palette().primary)
          .fontColor(Color.White)
          .enabled(
            this.draftName.trim() !== '' &&
              this.draftName.trim() !== '.' &&
              this.draftName.trim() !== '..' &&
              !this.draftName.includes('/')
          )
          .onClick(() => {
            this.onConfirm(this.draftName.trim());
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
export struct RenamePathDialog {
  @StorageProp('darkMode') isDark: boolean = false;
  controller?: CustomDialogController;
  initialName: string = '';
  onConfirm: (newName: string) => void = () => {};
  @State draftName: string = '';

  aboutToAppear(): void {
    this.draftName = this.initialName;
  }

  private palette(): ThemePalette {
    return getPalette(this.isDark);
  }

  build() {
    Column({ space: 12 }) {
      Text('重命名文件 / 目录')
        .fontSize(17)
        .fontWeight(FontWeight.Bold)
        .fontColor(this.palette().textPrimary)
      TextInput({ placeholder: '输入新名称', text: this.draftName })
        .height(40)
        .fontColor(this.palette().textPrimary)
        .placeholderColor(this.palette().textMuted)
        .backgroundColor(this.palette().bgInput)
        .onChange((val: string) => {
          this.draftName = val;
        })
      Row({ space: 10 }) {
        Button('取消')
          .layoutWeight(1)
          .height(40)
          .backgroundColor(this.palette().bgInput)
          .fontColor(this.palette().textSecondary)
          .onClick(() => {
            showToast('已取消重命名');
            this.controller?.close();
          })
        Button('确认改名')
          .layoutWeight(1)
          .height(40)
          .backgroundColor(this.palette().primary)
          .fontColor(Color.White)
          .enabled(
            this.draftName.trim() !== '' &&
              this.draftName.trim() !== '.' &&
              this.draftName.trim() !== '..' &&
              this.draftName.trim() !== this.initialName &&
              !this.draftName.includes('/')
          )
          .onClick(() => {
            this.onConfirm(this.draftName.trim());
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
export struct ChmodPathDialog {
  @StorageProp('darkMode') isDark: boolean = false;
  controller?: CustomDialogController;
  targetName: string = '';
  onConfirm: (octalMode: string) => void = () => {};
  @State draftMode: string = '755';

  private palette(): ThemePalette {
    return getPalette(this.isDark);
  }

  build() {
    Column({ space: 12 }) {
      Text(`修改权限 · ${this.targetName}`)
        .fontSize(17)
        .fontWeight(FontWeight.Bold)
        .fontColor(this.palette().textPrimary)
      Row({ space: 8 }) {
        ForEach(['755', '644', '600', '777'], (preset: string) => {
          Text(preset)
            .fontSize(12)
            .fontFamily('monospace')
            .padding({ left: 12, right: 12, top: 6, bottom: 6 })
            .borderRadius(12)
            .backgroundColor(this.draftMode === preset ? this.palette().primary : this.palette().bgInput)
            .fontColor(this.draftMode === preset ? Color.White : this.palette().textSecondary)
            .onClick(() => {
              this.draftMode = preset;
            })
        }, (preset: string) => preset)
      }
      TextInput({ placeholder: '3位八进制权限（如 755）', text: this.draftMode })
        .height(40)
        .type(InputType.Number)
        .fontColor(this.palette().textPrimary)
        .placeholderColor(this.palette().textMuted)
        .backgroundColor(this.palette().bgInput)
        .onChange((val: string) => {
          this.draftMode = val;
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
        Button('应用权限')
          .layoutWeight(1)
          .height(40)
          .backgroundColor(this.palette().primary)
          .fontColor(Color.White)
          .enabled(/^[0-7]{3}$/.test(this.draftMode.trim()))
          .onClick(() => {
            this.onConfirm(this.draftMode.trim());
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
