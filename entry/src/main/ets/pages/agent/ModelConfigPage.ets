import { router } from '@kit.ArkUI';
import { AppColors } from '../../common/Constants';
import { ThemePalette, getCardShadow, getPalette } from '../../common/ThemeManager';
import { showToast } from '../../common/Utils';
import { PrefsHelper } from '../../database/PrefsHelper';
import { ModelFetchResult, ModelProfileItem, isLocalApiEndpoint } from '../../model/AgentModel';
import { AgentService } from '../../services/AgentService';
import { ModelProfileDialog } from '../../components/dialogs/AgentModelDialogs';
import { ConfirmActionDialog } from '../../components/dialogs/CommonDialogs';
import { EmptyStateView } from '../../components/CommonStateViews';

@Entry
@Component
struct ModelConfigPage {
  @StorageProp('darkMode') isDark: boolean = false;
  @State models: ModelProfileItem[] = [];
  @State activeModelId: string = '';
  @State aiLiveMode: boolean = false;
  @State testingCardId: string = '';
  @State testResult: string = '';
  @State fetchingCardId: string = '';
  @State expandedCardId: string = '';
  @State modelFilter: string = '';

  private dialogController: CustomDialogController | null = null;
  private deleteDialogController: CustomDialogController | null = null;

  private openDeleteModelDialog(item: ModelProfileItem): void {
    this.deleteDialogController = new CustomDialogController({
      builder: ConfirmActionDialog({
        title: '确认删除模型接口',
        message: `确定要删除「${item.name}」接口配置（含本地保存的 API Key 与模型缓存）吗？`,
        confirmLabel: '确认删除',
        isDanger: true,
        onConfirm: async () => {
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
        }
      }),
      autoCancel: true
    });
    this.deleteDialogController.open();
  }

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
    this.aiLiveMode = await prefs.getAiLiveMode();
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
        Button('‹ 返回')
          .height(34)
          .fontSize(13)
          .backgroundColor(this.palette().bgInput)
          .fontColor(this.palette().textPrimary)
          .onClick(() => {
            router.back();
          })
        Text('大模型 API 配置')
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
      .border({ width: { bottom: 0.5 }, color: this.palette().border })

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
                this.aiLiveMode
                  ? '已开启：将请求当前启用的 OpenAI 兼容接口（不影响终端沙箱设置）'
                  : '未开启：当前使用本地离线引擎，配好接口与模型后可在此打开'
              )
                .fontSize(11)
                .fontColor(this.palette().textSecondary)
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)

            Toggle({ type: ToggleType.Switch, isOn: this.aiLiveMode })
              .onChange(async (isOn: boolean) => {
                this.aiLiveMode = isOn;
                await PrefsHelper.getInstance().setAiLiveMode(isOn);
                showToast(isOn ? '已切换为云端大模型模式' : '已切换为本地离线引擎');
              })
          }
          .width('100%')
          .padding(14)
          .backgroundColor(this.palette().bgCard)
          .borderRadius(12)
          .shadow(getCardShadow(this.isDark))

          Text('模型接口列表（OpenAI 兼容，支持 /models 拉取）')
            .fontSize(14)
            .fontWeight(FontWeight.Bold)
            .fontColor(this.palette().textPrimary)
            .width('100%')

          if (this.models.length === 0) {
            EmptyStateView({
              title: '暂无模型接口配置',
              subtitle: '点击右上角「+ 接口」添加 OpenAI 兼容服务并拉取模型',
              actionLabel: '添加模型接口',
              onAction: () => {
                this.openModelDialog({
                  id: '',
                  name: '',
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
                  ? `模型: ${item.modelName} · temp=${item.temperature}`
                  : '尚未选择模型（请点击「获取模型」）'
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

                Button(this.testingCardId === item.id ? '测试中' : '测连通')
                  .height(34)
                  .fontSize(12)
                  .enabled(this.testingCardId === '')
                  .backgroundColor(this.palette().bgInput)
                  .fontColor(this.palette().textPrimary)
                  .onClick(async () => {
                    this.testingCardId = item.id;
                    this.testResult = '正在发起连通性探测...';
                    const msg: string = await AgentService.testModelConnectivity(item);
                    this.testingCardId = '';
                    this.testResult = `${item.name}: ${msg}`;
                    showToast(msg);
                  })

                Button('删')
                  .height(34)
                  .fontSize(12)
                  .backgroundColor(this.palette().dangerBg)
                  .fontColor(AppColors.DANGER)
                  .onClick(() => {
                    this.openDeleteModelDialog(item);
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
            const cachedStr: string = item.cachedModels !== undefined ? item.cachedModels.join(',') : '';
            return `${item.id}_${item.name}_${item.apiKey}_${item.baseUrl}_${item.modelName}_${item.temperature}_${cachedStr}`;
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
