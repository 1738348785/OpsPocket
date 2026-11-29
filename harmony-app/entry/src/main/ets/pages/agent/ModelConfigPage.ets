import { router } from '@kit.ArkUI';
import { AppColors } from '../../common/Constants';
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

  private openEditModel(target: ModelProfileItem): void {
    this.dialogController = new CustomDialogController({
      builder: ModelProfileDialog({
        initialModel: target,
        onConfirm: async (updated: ModelProfileItem) => {
          const nextList: ModelProfileItem[] = [];
          for (let i = 0; i < this.models.length; i++) {
            nextList.push(this.models[i].id === updated.id ? updated : this.models[i]);
          }
          await PrefsHelper.getInstance().saveModels(nextList);
          this.models = nextList;
          showToast('模型配置已保存到 Preferences');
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

              Text(`${item.provider} · ${item.modelName}`)
                .fontSize(12)
                .fontColor(AppColors.TEXT_SECONDARY)
              Text(item.baseUrl)
                .fontSize(11)
                .fontFamily('monospace')
                .fontColor(AppColors.TEXT_MUTED)
              Text(item.apiKey.trim() === '' ? 'API Key：未填写（将使用离线演示引擎）' : 'API Key：已配置（仅本地存储）')
                .fontSize(11)
                .fontColor(item.apiKey.trim() === '' ? AppColors.WARNING : AppColors.SUCCESS)

              Row({ space: 8 }) {
                Button(this.activeModelId === item.id ? '已选用' : '设为主模型')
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

                Button('编辑 Key')
                  .height(34)
                  .fontSize(12)
                  .backgroundColor(AppColors.PRIMARY_LIGHT)
                  .fontColor(AppColors.PRIMARY)
                  .onClick(() => {
                    this.openEditModel(item);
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
              }
            }
            .width('100%')
            .padding(14)
            .backgroundColor(AppColors.BG_CARD)
            .borderRadius(12)
            .alignItems(HorizontalAlign.Start)
          }, (item: ModelProfileItem) => `${item.id}_${item.apiKey}_${item.baseUrl}`)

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
      }
      .layoutWeight(1)
    }
    .width('100%')
    .height('100%')
    .backgroundColor(AppColors.BG_PAGE)
  }
}
