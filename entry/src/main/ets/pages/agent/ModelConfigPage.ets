import { router } from '@kit.ArkUI';
import { AppColors } from '../../common/Constants';
import { ThemePalette, getCardShadow, getPalette } from '../../common/ThemeManager';
import { showToast } from '../../common/Utils';
import { PrefsHelper } from '../../database/PrefsHelper';
import { ModelFetchResult, ModelProfileItem, isLocalApiEndpoint } from '../../model/AgentModel';
import { AgentService } from '../../services/AgentService';
import { WsSshTransport } from '../../services/WsSshTransport';
import { ModelProfileDialog } from '../../components/EditConfirmDialog';
import { EmptyStateView } from '../../components/CommonStateViews';

@Entry
@Component
struct ModelConfigPage {
  @StorageProp('darkMode') isDark: boolean = false;
  @State models: ModelProfileItem[] = [];
  @State activeModelId: string = '';
  @State runMode: string = 'sandbox';
  @State bridgeUrl: string = '';
  @State bridgeToken: string = '';
  @State isTesting: boolean = false;
  @State testResult: string = '';
  @State fetchingCardId: string = '';
  @State expandedCardId: string = '';
  @State modelFilter: string = '';
  @State isTestingBridge: boolean = false;
  @State bridgeTestResult: string = '';

  private dialogController: CustomDialogController | null = null;

  private palette(): ThemePalette {
    return getPalette(this.isDark);
  }

  async aboutToAppear(): Promise<void> {
    await this.reloadConfig();
  }

  async reloadConfig(): Promise<void> {
    const prefs: PrefsHelper = PrefsHelper.getInstance();
    this.models = await prefs.getModels();
    this.activeModelId = await prefs.getActiveModelId();
    this.runMode = await prefs.getRunMode();
    this.bridgeUrl = await prefs.getBridgeUrl();
    this.bridgeToken = await prefs.getBridgeToken();
  }

  private openModelDialog(target: ModelProfileItem, isCreate: boolean): void {
    this.dialogController = new CustomDialogController({
      builder: ModelProfileDialog({
        isCreate: isCreate,
        initialModel: target,
        onConfirm: async (saved: ModelProfileItem) => {
          const nextList: ModelProfileItem[] = [];
          if (isCreate) {
            for (let i = 0; i < this.models.length; i++) {
              nextList.push(this.models[i]);
            }
            nextList.push(saved);
          } else {
            for (let i = 0; i < this.models.length; i++) {
              nextList.push(this.models[i].id === saved.id ? saved : this.models[i]);
            }
          }
          await PrefsHelper.getInstance().saveModels(nextList);
          if (isCreate && this.activeModelId === '') {
            await PrefsHelper.getInstance().setActiveModelId(saved.id);
            this.activeModelId = saved.id;
          }
          this.models = nextList;
          if (saved.cachedModels !== undefined && saved.cachedModels.length > 0 && saved.modelName === '') {
            this.expandedCardId = saved.id;
          }
          showToast(isCreate ? '已添加模型接口' : '模型配置已保存');
        }
      }),
      autoCancel: true
    });
    this.dialogController.open();
  }

  private async fetchModelsForCard(item: ModelProfileItem): Promise<void> {
    if (this.fetchingCardId !== '') {
      return;
    }
    if (item.apiKey.trim() === '' && !isLocalApiEndpoint(item.baseUrl)) {
      showToast('请先点击「编辑」填写 API Key');
      return;
    }
    this.fetchingCardId = item.id;
    this.testResult = `正在向 ${item.name} 拉取模型列表...`;
    const res: ModelFetchResult = await AgentService.fetchAvailableModels(item.baseUrl, item.apiKey);
    this.fetchingCardId = '';
    if (!res.ok) {
      this.testResult = `${item.name}: ${res.errorMessage}`;
      showToast(res.errorMessage);
      return;
    }

    const updatedItem: ModelProfileItem = {
      id: item.id,
      name: item.name,
      provider: item.provider,
      baseUrl: item.baseUrl,
      apiKey: item.apiKey,
      modelName: item.modelName !== '' ? item.modelName : res.models[0],
      temperature: item.temperature,
      cachedModels: res.models
    };
    const nextList: ModelProfileItem[] = [];
    for (let i = 0; i < this.models.length; i++) {
      nextList.push(this.models[i].id === item.id ? updatedItem : this.models[i]);
    }
    await PrefsHelper.getInstance().saveModels(nextList);
    this.models = nextList;
    this.expandedCardId = item.id;
    this.modelFilter = '';
    this.testResult = `${item.name}: 已拉取 ${res.models.length} 个模型，点击下方列表即可选择`;
    showToast(`获取到 ${res.models.length} 个模型`);
  }

  private async selectModelOnCard(item: ModelProfileItem, chosenModel: string): Promise<void> {
    const updatedItem: ModelProfileItem = {
      id: item.id,
      name: item.name,
      provider: item.provider,
      baseUrl: item.baseUrl,
      apiKey: item.apiKey,
      modelName: chosenModel,
      temperature: item.temperature,
      cachedModels: item.cachedModels
    };
    const nextList: ModelProfileItem[] = [];
    for (let i = 0; i < this.models.length; i++) {
      nextList.push(this.models[i].id === item.id ? updatedItem : this.models[i]);
    }
    await PrefsHelper.getInstance().saveModels(nextList);
    await PrefsHelper.getInstance().setActiveModelId(item.id);
    this.models = nextList;
    this.activeModelId = item.id;
    showToast(`已选用 ${chosenModel}`);
  }

  private filterCachedModels(list?: string[]): string[] {
    if (list === undefined || list.length === 0) {
      return [];
    }
    const kw: string = this.modelFilter.trim().toLowerCase();
    if (kw === '') {
      return list;
    }
    const out: string[] = [];
    for (let i = 0; i < list.length; i++) {
      if (list[i].toLowerCase().includes(kw)) {
        out.push(list[i]);
      }
    }
    return out;
  }

  private getKeyStatusText(item: ModelProfileItem): string {
    if (item.apiKey.trim() !== '') {
      return 'API Key：已配置（仅本地存储）';
    }
    if (isLocalApiEndpoint(item.baseUrl)) {
      return 'API Key：本地接口（可留空直接调用）';
    }
    return 'API Key：未填写（请点击「编辑」填写后拉取模型）';
  }

  build() {
    Column() {
      // Header
      Row({ space: 10 }) {
        Button('返回')
          .height(34)
          .fontSize(12)
          .backgroundColor(this.palette().bgInput)
          .fontColor(this.palette().textPrimary)
          .onClick(() => {
            router.back();
          })
        Text('模型 API 与 SSH 网关配置')
          .fontSize(17)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.palette().textPrimary)
          .layoutWeight(1)

        Button('+ 接口')
          .height(34)
          .fontSize(12)
          .backgroundColor(this.palette().primary)
          .fontColor(Color.White)
          .onClick(() => {
            this.openModelDialog({
              id: '',
              name: '',
              provider: 'OpenAI Compatible',
              baseUrl: 'https://api.deepseek.com/v1',
              apiKey: '',
              modelName: '',
              temperature: 0.3,
              cachedModels: []
            }, true);
          })
      }
      .width('100%')
      .padding({ left: 14, right: 14, top: 12, bottom: 10 })
      .backgroundColor(this.palette().bgCard)

      Scroll() {
        Column({ space: 14 }) {
          // Live / Offline mode toggle right on ModelConfigPage
          Row({ space: 12 }) {
            Column({ space: 2 }) {
              Text('Agent 真实云端模式')
                .fontSize(14)
                .fontWeight(FontWeight.Bold)
                .fontColor(this.palette().textPrimary)
              Text(
                this.runMode === 'live'
                  ? '已开启：将请求当前启用的模型接口（/chat/completions）'
                  : '未开启：当前使用本地离线引擎，配好接口与模型后可在此打开'
              )
                .fontSize(11)
                .fontColor(this.palette().textSecondary)
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)

            Toggle({ type: ToggleType.Switch, isOn: this.runMode === 'live' })
              .onChange(async (isOn: boolean) => {
                this.runMode = isOn ? 'live' : 'sandbox';
                await PrefsHelper.getInstance().setRunMode(this.runMode);
                showToast(isOn ? '已切换为真实云端模式' : '已切换为本地离线模式');
              })
          }
          .width('100%')
          .padding(14)
          .backgroundColor(this.palette().bgCard)
          .borderRadius(12)
          .shadow(getCardShadow(this.isDark))

          // Model Profiles Section
          Row() {
            Text('大模型接口（支持 /models 动态拉取）')
              .fontSize(15)
              .fontWeight(FontWeight.Bold)
              .fontColor(this.palette().textPrimary)
              .layoutWeight(1)
          }
          .width('100%')

          if (this.models.length === 0) {
            EmptyStateView({
              title: '暂无模型接口配置',
              subtitle: '点击右上角「+ 接口」添加任意 OpenAI 兼容服务并拉取模型',
              actionLabel: '添加模型接口',
              onAction: () => {
                this.openModelDialog({
                  id: '',
                  name: '',
                  provider: 'OpenAI Compatible',
                  baseUrl: 'https://api.deepseek.com/v1',
                  apiKey: '',
                  modelName: '',
                  temperature: 0.3,
                  cachedModels: []
                }, true);
              }
            })
          }

          ForEach(this.models, (item: ModelProfileItem) => {
            Column({ space: 8 }) {
              Row({ space: 8 }) {
                Text(item.name)
                  .fontSize(15)
                  .fontWeight(FontWeight.Bold)
                  .fontColor(this.palette().textPrimary)
                  .layoutWeight(1)
                if (this.activeModelId === item.id) {
                  Text('当前启用')
                    .fontSize(11)
                    .padding({ left: 8, right: 8, top: 3, bottom: 3 })
                    .borderRadius(10)
                    .backgroundColor(this.palette().successBg)
                    .fontColor(AppColors.SUCCESS)
                }
              }

              Text(
                item.modelName.trim() !== ''
                  ? `${item.provider} · 模型: ${item.modelName} · temp=${item.temperature}`
                  : `${item.provider} · 尚未选择模型（请点击「获取模型」）`
              )
                .fontSize(12)
                .fontColor(item.modelName.trim() !== '' ? this.palette().textSecondary : AppColors.WARNING)
              Text(item.baseUrl)
                .fontSize(11)
                .fontFamily('monospace')
                .fontColor(this.palette().textMuted)
              Text(this.getKeyStatusText(item))
                .fontSize(11)
                .fontColor(
                  item.apiKey.trim() !== '' || isLocalApiEndpoint(item.baseUrl)
                    ? AppColors.SUCCESS
                    : AppColors.WARNING
                )

              Row({ space: 6 }) {
                Button(this.activeModelId === item.id ? '已选用' : '启用')
                  .height(34)
                  .fontSize(12)
                  .enabled(this.activeModelId !== item.id)
                  .backgroundColor(this.activeModelId === item.id ? this.palette().bgInput : this.palette().primary)
                  .fontColor(this.activeModelId === item.id ? this.palette().textMuted : Color.White)
                  .onClick(async () => {
                    await PrefsHelper.getInstance().setActiveModelId(item.id);
                    this.activeModelId = item.id;
                    showToast(`已切换主接口为 ${item.name}`);
                  })

                Button(this.fetchingCardId === item.id ? '拉取中' : '获取模型')
                  .layoutWeight(1)
                  .height(34)
                  .fontSize(12)
                  .enabled(this.fetchingCardId === '' && item.baseUrl.trim() !== '')
                  .backgroundColor(this.palette().primaryLight)
                  .fontColor(this.palette().primary)
                  .onClick(() => {
                    this.fetchModelsForCard(item);
                  })

                Button('编辑')
                  .height(34)
                  .fontSize(12)
                  .backgroundColor(this.palette().bgInput)
                  .fontColor(this.palette().textPrimary)
                  .onClick(() => {
                    this.openModelDialog(item, false);
                  })

                Button(this.isTesting ? '测试中' : '测连通')
                  .height(34)
                  .fontSize(12)
                  .enabled(!this.isTesting)
                  .backgroundColor(this.palette().bgInput)
                  .fontColor(this.palette().textPrimary)
                  .onClick(async () => {
                    this.isTesting = true;
                    this.testResult = '正在发起连通性探测...';
                    const msg: string = await AgentService.testModelConnectivity(item);
                    this.isTesting = false;
                    this.testResult = `${item.name}: ${msg}`;
                    showToast(msg);
                  })

                Button('删')
                  .height(34)
                  .fontSize(12)
                  .backgroundColor(this.palette().dangerBg)
                  .fontColor(AppColors.DANGER)
                  .onClick(async () => {
                    const remaining: ModelProfileItem[] = [];
                    for (let i = 0; i < this.models.length; i++) {
                      if (this.models[i].id !== item.id) {
                        remaining.push(this.models[i]);
                      }
                    }
                    await PrefsHelper.getInstance().saveModels(remaining);
                    if (this.activeModelId === item.id) {
                      const nextId: string = remaining.length > 0 ? remaining[0].id : '';
                      await PrefsHelper.getInstance().setActiveModelId(nextId);
                      this.activeModelId = nextId;
                    }
                    this.models = remaining;
                    showToast(`已删除 ${item.name}`);
                  })
              }

              // Inline toggle / display for cached fetched models
              if (item.cachedModels !== undefined && item.cachedModels.length > 0) {
                Row({ space: 8 }) {
                  Text(
                    this.expandedCardId === item.id
                      ? `收起模型列表（共 ${item.cachedModels.length} 个）`
                      : `选择已拉取模型（共 ${item.cachedModels.length} 个）▾`
                  )
                    .fontSize(12)
                    .fontColor(this.palette().primary)
                    .onClick(() => {
                      this.expandedCardId = this.expandedCardId === item.id ? '' : item.id;
                      this.modelFilter = '';
                    })
                }
                .width('100%')
                .padding({ top: 2 })

                if (this.expandedCardId === item.id) {
                  Column({ space: 8 }) {
                    if (item.cachedModels.length > 6) {
                      TextInput({ placeholder: '搜索筛选模型名...', text: this.modelFilter })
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
                        ForEach(this.filterCachedModels(item.cachedModels), (mId: string) => {
                          Text(mId)
                            .fontSize(11)
                            .fontFamily('monospace')
                            .padding({ left: 9, right: 9, top: 5, bottom: 5 })
                            .margin({ right: 6, bottom: 6 })
                            .borderRadius(8)
                            .backgroundColor(
                              item.modelName === mId ? this.palette().primary : this.palette().bgInput
                            )
                            .fontColor(
                              item.modelName === mId ? Color.White : this.palette().textPrimary
                            )
                            .onClick(() => {
                              this.selectModelOnCard(item, mId);
                            })
                        }, (mId: string) => `${item.id}_${mId}`)
                      }
                      .width('100%')
                    }
                    .constraintSize({ maxHeight: 180 })
                    .width('100%')
                  }
                  .width('100%')
                  .padding(10)
                  .backgroundColor(this.palette().bgPage)
                  .borderRadius(10)
                }
              }
            }
            .width('100%')
            .padding(14)
            .backgroundColor(this.palette().bgCard)
            .borderRadius(12)
            .shadow(getCardShadow(this.isDark))
            .alignItems(HorizontalAlign.Start)
          }, (item: ModelProfileItem) => {
            const cnt: number = item.cachedModels !== undefined ? item.cachedModels.length : 0;
            return `${item.id}_${item.name}_${item.apiKey}_${item.baseUrl}_${item.modelName}_${item.temperature}_${cnt}`;
          })

          if (this.testResult !== '') {
            Text(this.testResult)
              .width('100%')
              .padding(12)
              .fontSize(12)
              .fontColor(this.palette().textPrimary)
              .backgroundColor(this.palette().bgCard)
              .borderRadius(10)
          }

          // SSH Bridge Section
          Column({ space: 10 }) {
            Text('WebSocket-SSH 轻量网关设置')
              .fontSize(15)
              .fontWeight(FontWeight.Bold)
              .fontColor(this.palette().textPrimary)
            Text('模拟器访问宿主机服务请用 ws://10.0.2.2:8765，真机请填局域网 IP。')
              .fontSize(12)
              .fontColor(this.palette().textSecondary)

            TextInput({ placeholder: '网关地址（如 ws://10.0.2.2:8765）', text: this.bridgeUrl })
              .height(40)
              .fontColor(this.palette().textPrimary)
              .placeholderColor(this.palette().textMuted)
              .backgroundColor(this.palette().bgInput)
              .onChange((val: string) => {
                this.bridgeUrl = val;
              })

            TextInput({ placeholder: 'Bridge Token (X-Bridge-Token)', text: this.bridgeToken })
              .height(40)
              .type(InputType.Password)
              .fontColor(this.palette().textPrimary)
              .placeholderColor(this.palette().textMuted)
              .backgroundColor(this.palette().bgInput)
              .onChange((val: string) => {
                this.bridgeToken = val;
              })

            Row({ space: 8 }) {
              Button('保存网关配置')
                .layoutWeight(1)
                .height(38)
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
                .height(38)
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
          .padding(14)
          .backgroundColor(this.palette().bgCard)
          .borderRadius(12)
          .shadow(getCardShadow(this.isDark))
          .alignItems(HorizontalAlign.Start)
        }
        .padding(14)
        .width('100%')
        .constraintSize({ maxWidth: 840 })
      }
      .layoutWeight(1)
      .align(Alignment.Top)
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.palette().bgPage)
  }
}
