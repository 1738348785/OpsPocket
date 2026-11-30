import { router } from '@kit.ArkUI';
import { AppColors, CARD_SHADOW } from '../../common/Constants';
import { showToast } from '../../common/Utils';
import { PrefsHelper } from '../../database/PrefsHelper';
import { ModelProfileItem } from '../../model/AgentModel';
import { AgentService } from '../../services/AgentService';
import { ModelProfileDialog } from '../../components/EditConfirmDialog';

@Entry
@Component
struct ModelConfigPage {
  @State models: ModelProfileItem[] = [];
  @State activeModelId: string = '';
  @State bridgeUrl: string = '';
  @State bridgeToken: string = '';
  @State isTesting: boolean = false;
  @State testResult: string = '';

  private dialogController: CustomDialogController | null = null;

  async aboutToAppear(): Promise<void> {
    await this.reloadConfig();
  }

  async reloadConfig(): Promise<void> {
    const prefs: PrefsHelper = PrefsHelper.getInstance();
    this.models = await prefs.getModels();
    this.activeModelId = await prefs.getActiveModelId();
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
          this.models = nextList;
          showToast(isCreate ? '已新增自定义模型' : '模型配置已保存到 Preferences');
        }
      }),
      autoCancel: true
    });
    this.dialogController.open();
  }

  build() {
    Column() {
      // Header
      Row({ space: 10 }) {
        Button('返回')
          .height(34)
          .fontSize(12)
          .backgroundColor(AppColors.BG_PAGE)
          .fontColor(AppColors.TEXT_PRIMARY)
          .onClick(() => {
            router.back();
          })
        Text('模型 API 与 SSH 网关配置')
          .fontSize(17)
          .fontWeight(FontWeight.Bold)
          .fontColor(AppColors.TEXT_PRIMARY)
          .layoutWeight(1)

        Button('+ 模型')
          .height(34)
          .fontSize(12)
          .backgroundColor(AppColors.PRIMARY)
          .fontColor(Color.White)
          .onClick(() => {
            this.openModelDialog({
              id: '',
              name: '',
              provider: 'OpenAI Compatible',
              baseUrl: 'https://api.openai.com/v1',
              apiKey: '',
              modelName: '',
              temperature: 0.3
            }, true);
          })
      }
      .width('100%')
      .padding({ left: 14, right: 14, top: 12, bottom: 10 })
      .backgroundColor(AppColors.BG_CARD)

      Scroll() {
        Column({ space: 14 }) {
          // SSH Bridge Section
          Column({ space: 10 }) {
            Text('WebSocket-SSH 轻量网关设置')
              .fontSize(15)
              .fontWeight(FontWeight.Bold)
              .fontColor(AppColors.TEXT_PRIMARY)
            Text('模拟器访问宿主机服务请用 ws://10.0.2.2:8765，真机请填局域网 IP。')
              .fontSize(12)
              .fontColor(AppColors.TEXT_SECONDARY)

            TextInput({ placeholder: '网关地址（如 ws://10.0.2.2:8765）', text: this.bridgeUrl })
              .height(40)
              .onChange((val: string) => {
                this.bridgeUrl = val;
              })

            TextInput({ placeholder: 'Bridge Token (X-Bridge-Token)', text: this.bridgeToken })
              .height(40)
              .type(InputType.Password)
              .onChange((val: string) => {
                this.bridgeToken = val;
              })

            Button('保存网关配置')
              .width('100%')
              .height(38)
              .backgroundColor(AppColors.PRIMARY)
              .fontColor(Color.White)
              .enabled(this.bridgeUrl.trim() !== '')
              .onClick(async () => {
                await PrefsHelper.getInstance().setBridgeUrl(this.bridgeUrl);
                await PrefsHelper.getInstance().setBridgeToken(this.bridgeToken);
                showToast('SSH 网关配置已保存');
              })
          }
          .width('100%')
          .padding(14)
          .backgroundColor(AppColors.BG_CARD)
          .borderRadius(12)
          .shadow(CARD_SHADOW)
          .alignItems(HorizontalAlign.Start)

          // Model Profiles Section
          Text('大模型 API 配置（OpenAI 兼容接口）')
            .fontSize(15)
            .fontWeight(FontWeight.Bold)
            .fontColor(AppColors.TEXT_PRIMARY)
            .width('100%')

          ForEach(this.models, (item: ModelProfileItem) => {
            Column({ space: 8 }) {
              Row({ space: 8 }) {
                Text(item.name)
                  .fontSize(15)
                  .fontWeight(FontWeight.Bold)
                  .fontColor(AppColors.TEXT_PRIMARY)
                  .layoutWeight(1)
                if (this.activeModelId === item.id) {
                  Text('当前启用')
                    .fontSize(11)
                    .padding({ left: 8, right: 8, top: 3, bottom: 3 })
                    .borderRadius(10)
                    .backgroundColor(AppColors.SUCCESS_BG)
                    .fontColor(AppColors.SUCCESS)
                }
              }

              Text(`${item.provider} · ${item.modelName} · temp=${item.temperature}`)
                .fontSize(12)
                .fontColor(AppColors.TEXT_SECONDARY)
              Text(item.baseUrl)
                .fontSize(11)
                .fontFamily('monospace')
                .fontColor(AppColors.TEXT_MUTED)
              Text(item.apiKey.trim() === '' ? 'API Key：未填写（将使用离线演示引擎）' : 'API Key：已配置（仅本地存储）')
                .fontSize(11)
                .fontColor(item.apiKey.trim() === '' ? AppColors.WARNING : AppColors.SUCCESS)

              Row({ space: 6 }) {
                Button(this.activeModelId === item.id ? '已选用' : '启用')
                  .layoutWeight(1)
                  .height(34)
                  .fontSize(12)
                  .enabled(this.activeModelId !== item.id)
                  .backgroundColor(this.activeModelId === item.id ? AppColors.BG_PAGE : AppColors.PRIMARY)
                  .fontColor(this.activeModelId === item.id ? AppColors.TEXT_MUTED : Color.White)
                  .onClick(async () => {
                    await PrefsHelper.getInstance().setActiveModelId(item.id);
                    this.activeModelId = item.id;
                    showToast(`已切换主模型为 ${item.name}`);
                  })

                Button('编辑')
                  .height(34)
                  .fontSize(12)
                  .backgroundColor(AppColors.PRIMARY_LIGHT)
                  .fontColor(AppColors.PRIMARY)
                  .onClick(() => {
                    this.openModelDialog(item, false);
                  })

                Button(this.isTesting ? '测试中' : '测连通')
                  .height(34)
                  .fontSize(12)
                  .enabled(!this.isTesting)
                  .backgroundColor(AppColors.BG_PAGE)
                  .fontColor(AppColors.TEXT_PRIMARY)
                  .onClick(async () => {
                    this.isTesting = true;
                    this.testResult = '正在发起连通性探测...';
                    const msg: string = await AgentService.testModelConnectivity(item);
                    this.isTesting = false;
                    this.testResult = `${item.name}: ${msg}`;
                    showToast(msg);
                  })

                if (this.models.length > 1 && this.activeModelId !== item.id) {
                  Button('删')
                    .height(34)
                    .fontSize(12)
                    .backgroundColor(AppColors.DANGER_BG)
                    .fontColor(AppColors.DANGER)
                    .onClick(async () => {
                      const remaining: ModelProfileItem[] = [];
                      for (let i = 0; i < this.models.length; i++) {
                        if (this.models[i].id !== item.id) {
                          remaining.push(this.models[i]);
                        }
                      }
                      await PrefsHelper.getInstance().saveModels(remaining);
                      this.models = remaining;
                      showToast(`已删除 ${item.name}`);
                    })
                }
              }
            }
            .width('100%')
            .padding(14)
            .backgroundColor(AppColors.BG_CARD)
            .borderRadius(12)
            .shadow(CARD_SHADOW)
            .alignItems(HorizontalAlign.Start)
          }, (item: ModelProfileItem) => `${item.id}_${item.name}_${item.apiKey}_${item.baseUrl}_${item.temperature}`)

          if (this.testResult !== '') {
            Text(this.testResult)
              .width('100%')
              .padding(12)
              .fontSize(12)
              .fontColor(AppColors.TEXT_PRIMARY)
              .backgroundColor(AppColors.BG_CARD)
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
    .backgroundColor(AppColors.BG_PAGE)
  }
}
