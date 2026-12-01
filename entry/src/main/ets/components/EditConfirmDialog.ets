import { AppColors } from '../common/Constants';
import { ThemePalette, getPalette } from '../common/ThemeManager';
import { AuthType, HostItem, HostMode, createDefaultHost } from '../model/HostModel';
import {
  API_URL_PRESETS,
  ApiUrlPreset,
  ModelFetchResult,
  ModelProfileItem,
  ProfileInfo
} from '../model/AgentModel';
import { AgentService } from '../services/AgentService';
import { showToast } from '../common/Utils';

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
            TextArea({ placeholder: '粘贴 OpenSSH / PEM 私钥（-----BEGIN OPENSSH PRIVATE KEY-----）', text: this.draftPrivateKey })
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
export struct QuickNoteDialog {
  @StorageProp('darkMode') isDark: boolean = false;
  controller?: CustomDialogController;
  initialCategory: string = 'Linux';
  initialCommand: string = '';
  initialNote: string = '';
  onConfirm: (category: string, commandText: string, note: string) => void = () => {};

  @State draftCategory: string = 'Linux';
  @State draftCommand: string = '';
  @State draftNote: string = '';

  aboutToAppear(): void {
    this.draftCategory = this.initialCategory;
    this.draftCommand = this.initialCommand;
    this.draftNote = this.initialNote;
  }

  private palette(): ThemePalette {
    return getPalette(this.isDark);
  }

  build() {
    Column({ space: 10 }) {
      Text('编辑指令与复盘备注')
        .fontSize(17)
        .fontWeight(FontWeight.Bold)
        .fontColor(this.palette().textPrimary)

      Row({ space: 6 }) {
        ForEach(['Linux', 'Docker', 'Git', 'Nginx', 'ArkTS'], (cat: string) => {
          Text(cat)
            .fontSize(12)
            .padding({ left: 8, right: 8, top: 5, bottom: 5 })
            .borderRadius(12)
            .backgroundColor(this.draftCategory === cat ? this.palette().primary : this.palette().bgInput)
            .fontColor(this.draftCategory === cat ? Color.White : this.palette().textSecondary)
            .onClick(() => {
              this.draftCategory = cat;
            })
        }, (cat: string) => cat)
      }

      TextInput({ placeholder: '核心命令', text: this.draftCommand })
        .height(40)
        .fontColor(this.palette().textPrimary)
        .placeholderColor(this.palette().textMuted)
        .backgroundColor(this.palette().bgInput)
        .onChange((val: string) => {
          this.draftCommand = val;
        })

      TextArea({ placeholder: '复盘说明 / 根因备注', text: this.draftNote })
        .height(100)
        .fontColor(this.palette().textPrimary)
        .placeholderColor(this.palette().textMuted)
        .backgroundColor(this.palette().bgInput)
        .onChange((val: string) => {
          this.draftNote = val;
        })

      Row({ space: 10 }) {
        Button('取消')
          .layoutWeight(1)
          .height(40)
          .backgroundColor(this.palette().bgInput)
          .fontColor(this.palette().textSecondary)
          .onClick(() => {
            showToast('已取消，原记录保持不变');
            this.controller?.close();
          })
        Button('保存修改')
          .layoutWeight(1)
          .height(40)
          .backgroundColor(this.palette().primary)
          .fontColor(Color.White)
          .enabled(this.draftCommand.trim() !== '')
          .onClick(() => {
            this.onConfirm(this.draftCategory, this.draftCommand.trim(), this.draftNote.trim());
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
export struct ModelProfileDialog {
  @StorageProp('darkMode') isDark: boolean = false;
  controller?: CustomDialogController;
  isCreate: boolean = false;
  initialModel: ModelProfileItem = {
    id: '',
    name: '',
    baseUrl: '',
    apiKey: '',
    modelName: '',
    temperature: 0.3,
    cachedModels: []
  };
  onConfirm: (updated: ModelProfileItem) => void = () => {};

  @State draftName: string = '';
  @State draftBaseUrl: string = '';
  @State draftApiKey: string = '';
  @State draftModelName: string = '';
  @State draftTempVal: number = 0.3;
  @State fetchedModels: string[] = [];
  @State modelFilter: string = '';
  @State isFetchingModels: boolean = false;
  @State fetchStatus: string = '';

  aboutToAppear(): void {
    this.draftName = this.initialModel.name;
    this.draftBaseUrl = this.initialModel.baseUrl;
    this.draftApiKey = this.initialModel.apiKey;
    this.draftModelName = this.initialModel.modelName;
    const rawTemp: number = this.initialModel.temperature;
    this.draftTempVal = isNaN(rawTemp) || rawTemp < 0 || rawTemp > 2
      ? 0.3
      : Math.round(rawTemp * 10) / 10;
    if (this.initialModel.cachedModels !== undefined && this.initialModel.cachedModels.length > 0) {
      const copy: string[] = [];
      for (let i = 0; i < this.initialModel.cachedModels.length; i++) {
        copy.push(this.initialModel.cachedModels[i]);
      }
      this.fetchedModels = copy;
      this.fetchStatus = `已缓存 ${copy.length} 个模型，点击可切换`;
    }
  }

  private isPresetLabel(name: string): boolean {
    const trimmed: string = name.trim();
    for (let i = 0; i < API_URL_PRESETS.length; i++) {
      if (API_URL_PRESETS[i].label === trimmed) {
        return true;
      }
    }
    return false;
  }

  private tempHint(): string {
    if (this.draftTempVal <= 0.3) {
      return '严谨精确';
    }
    if (this.draftTempVal <= 0.7) {
      return '均衡自然';
    }
    if (this.draftTempVal <= 1.2) {
      return '灵活创作';
    }
    return '高度发散';
  }

  private palette(): ThemePalette {
    return getPalette(this.isDark);
  }

  private filteredModels(): string[] {
    const kw: string = this.modelFilter.trim().toLowerCase();
    if (kw === '') {
      return this.fetchedModels;
    }
    const hits: string[] = [];
    for (let i = 0; i < this.fetchedModels.length; i++) {
      if (this.fetchedModels[i].toLowerCase().includes(kw)) {
        hits.push(this.fetchedModels[i]);
      }
    }
    return hits;
  }

  private tempPresetLabel(val: number): string {
    if (val <= 0.15) {
      return '0.1 严谨';
    }
    if (val <= 0.35) {
      return '0.3 默认';
    }
    if (val <= 0.75) {
      return '0.7 均衡';
    }
    return '1.2 发散';
  }

  private async fetchModels(): Promise<void> {
    if (this.isFetchingModels) {
      return;
    }
    this.isFetchingModels = true;
    this.fetchStatus = '正在请求 /models 获取可用模型列表...';
    const res: ModelFetchResult = await AgentService.fetchAvailableModels(this.draftBaseUrl, this.draftApiKey);
    this.isFetchingModels = false;
    if (res.ok) {
      this.fetchedModels = res.models;
      this.fetchStatus = `已获取 ${res.models.length} 个模型，点击下方选择`;
      if (this.draftModelName.trim() === '' && res.models.length > 0) {
        this.draftModelName = res.models[0];
      }
      showToast(`获取到 ${res.models.length} 个模型`);
    } else {
      this.fetchStatus = res.errorMessage;
      showToast(res.errorMessage);
    }
  }

  build() {
    Column({ space: 12 }) {
      Text(this.isCreate ? '添加大模型接口' : '编辑大模型接口')
        .fontSize(17)
        .fontWeight(FontWeight.Bold)
        .fontColor(this.palette().textPrimary)

      Scroll() {
        Column({ space: 10 }) {
          Text('配置名称')
            .width('100%')
            .fontSize(11)
            .fontColor(this.palette().textMuted)

          TextInput({ placeholder: '配置名称（如 DeepSeek / 硅基流动 / 本地 Ollama）', text: this.draftName })
            .height(38)
            .fontColor(this.palette().textPrimary)
            .placeholderColor(this.palette().textMuted)
            .backgroundColor(this.palette().bgInput)
            .onChange((val: string) => {
              this.draftName = val;
            })

          // API address presets only
          Text('API 地址预设（OpenAI 兼容接口）')
            .width('100%')
            .fontSize(11)
            .fontColor(this.palette().textMuted)

          Scroll() {
            Row({ space: 6 }) {
              ForEach(API_URL_PRESETS, (preset: ApiUrlPreset) => {
                Text(preset.label)
                  .fontSize(11)
                  .padding({ left: 9, right: 9, top: 4, bottom: 4 })
                  .borderRadius(10)
                  .backgroundColor(
                    this.draftBaseUrl.trim() === preset.baseUrl
                      ? this.palette().primaryLight
                      : this.palette().bgInput
                  )
                  .fontColor(
                    this.draftBaseUrl.trim() === preset.baseUrl
                      ? this.palette().primary
                      : this.palette().textSecondary
                  )
                  .onClick(() => {
                    this.draftBaseUrl = preset.baseUrl;
                    if (this.draftName.trim() === '' || this.isPresetLabel(this.draftName)) {
                      this.draftName = preset.label;
                    }
                  })
              }, (preset: ApiUrlPreset) => preset.label)
            }
          }
          .scrollable(ScrollDirection.Horizontal)
          .scrollBar(BarState.Off)
          .width('100%')

          TextInput({ placeholder: 'Base URL（如 https://api.deepseek.com/v1）', text: this.draftBaseUrl })
            .height(38)
            .fontColor(this.palette().textPrimary)
            .placeholderColor(this.palette().textMuted)
            .backgroundColor(this.palette().bgInput)
            .onChange((val: string) => {
              this.draftBaseUrl = val;
            })
          TextInput({ placeholder: 'API Key（本地 Ollama 可留空）', text: this.draftApiKey })
            .height(38)
            .type(InputType.Password)
            .fontColor(this.palette().textPrimary)
            .placeholderColor(this.palette().textMuted)
            .backgroundColor(this.palette().bgInput)
            .onChange((val: string) => {
              this.draftApiKey = val;
            })

          Row({ space: 8 }) {
            TextInput({ placeholder: '模型标识（点右侧拉取或手填）', text: this.draftModelName })
              .layoutWeight(1)
              .height(38)
              .fontColor(this.palette().textPrimary)
              .placeholderColor(this.palette().textMuted)
              .backgroundColor(this.palette().bgInput)
              .onChange((val: string) => {
                this.draftModelName = val;
              })
            Button(this.isFetchingModels ? '拉取中' : '获取模型')
              .height(38)
              .fontSize(12)
              .enabled(!this.isFetchingModels && this.draftBaseUrl.trim() !== '')
              .backgroundColor(this.palette().primaryLight)
              .fontColor(this.palette().primary)
              .onClick(() => {
                this.fetchModels();
              })
          }
          .width('100%')

          if (this.fetchStatus !== '') {
            Text(this.fetchStatus)
              .width('100%')
              .fontSize(11)
              .fontColor(this.fetchedModels.length > 0 ? AppColors.SUCCESS : this.palette().textSecondary)
          }

          if (this.fetchedModels.length > 0) {
            if (this.fetchedModels.length > 6) {
              TextInput({ placeholder: '过滤模型名...', text: this.modelFilter })
                .height(34)
                .fontSize(12)
                .fontColor(this.palette().textPrimary)
                .placeholderColor(this.palette().textMuted)
                .backgroundColor(this.palette().bgInput)
                .onChange((val: string) => {
                  this.modelFilter = val;
                })
            }

            Scroll() {
              Flex({ wrap: FlexWrap.Wrap }) {
                ForEach(this.filteredModels(), (mId: string) => {
                  Text(mId)
                    .fontSize(11)
                    .fontFamily('monospace')
                    .padding({ left: 8, right: 8, top: 4, bottom: 4 })
                    .margin({ right: 6, bottom: 6 })
                    .borderRadius(8)
                    .backgroundColor(
                      this.draftModelName.trim() === mId
                        ? this.palette().primary
                        : this.palette().bgInput
                    )
                    .fontColor(
                      this.draftModelName.trim() === mId
                        ? Color.White
                        : this.palette().textPrimary
                    )
                    .onClick(() => {
                      this.draftModelName = mId;
                      if (this.draftName.trim() === '') {
                        this.draftName = mId;
                      }
                    })
                }, (mId: string) => mId)
              }
              .width('100%')
            }
            .constraintSize({ maxHeight: 130 })
            .width('100%')
          }

          Column({ space: 6 }) {
            Row() {
              Text('采样温度 (Temperature)')
                .fontSize(12)
                .fontWeight(FontWeight.Medium)
                .fontColor(this.palette().textSecondary)
                .layoutWeight(1)
              Text(`${this.draftTempVal.toFixed(1)} · ${this.tempHint()}`)
                .fontSize(12)
                .fontWeight(FontWeight.Bold)
                .fontColor(this.palette().primary)
            }
            .width('100%')

            Slider({
              value: this.draftTempVal,
              min: 0,
              max: 2,
              step: 0.1,
              style: SliderStyle.OutSet
            })
              .blockColor(this.palette().primary)
              .trackColor(this.palette().border)
              .selectedColor(this.palette().primary)
              .showTips(false)
              .onChange((val: number) => {
                this.draftTempVal = Math.round(val * 10) / 10;
              })

            Row({ space: 6 }) {
              ForEach([0.1, 0.3, 0.7, 1.2], (val: number) => {
                Text(this.tempPresetLabel(val))
                  .layoutWeight(1)
                  .textAlign(TextAlign.Center)
                  .fontSize(11)
                  .padding({ top: 4, bottom: 4 })
                  .borderRadius(8)
                  .backgroundColor(
                    Math.abs(this.draftTempVal - val) < 0.05
                      ? this.palette().primaryLight
                      : this.palette().bgCard
                  )
                  .fontColor(
                    Math.abs(this.draftTempVal - val) < 0.05
                      ? this.palette().primary
                      : this.palette().textSecondary
                  )
                  .onClick(() => {
                    this.draftTempVal = val;
                  })
              }, (val: number) => `${val}`)
            }
            .width('100%')
          }
          .width('100%')
          .padding(10)
          .borderRadius(10)
          .backgroundColor(this.palette().bgInput)
        }
        .width('100%')
      }
      .constraintSize({ maxHeight: 440 })
      .scrollBar(BarState.Off)
      .width('100%')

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
          .enabled(this.draftName.trim() !== '' && this.draftBaseUrl.trim() !== '')
          .onClick(() => {
            const safeTemp: number = Math.round(this.draftTempVal * 10) / 10;
            const finalId: string = this.initialModel.id !== '' ? this.initialModel.id : `custom_${Date.now()}`;
            this.onConfirm({
              id: finalId,
              name: this.draftName.trim(),
              baseUrl: this.draftBaseUrl.trim(),
              apiKey: this.draftApiKey.trim(),
              modelName: this.draftModelName.trim(),
              temperature: safeTemp,
              cachedModels: this.fetchedModels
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
export struct SessionRenameDialog {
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
      Text('重命名会话')
        .fontSize(17)
        .fontWeight(FontWeight.Bold)
        .fontColor(this.palette().textPrimary)
      TextInput({ placeholder: '输入新的会话名称', text: this.draftName })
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
        Button('保存')
          .layoutWeight(1)
          .height(40)
          .backgroundColor(this.palette().primary)
          .fontColor(Color.White)
          .enabled(this.draftName.trim() !== '' && this.draftName.trim() !== this.initialName)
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
