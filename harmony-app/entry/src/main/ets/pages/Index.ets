import { AppColors } from '../common/Constants';
import { HostListTab } from './host/HostListTab';
import { SnippetBugTab } from './snippet/SnippetBugTab';
import { AgentChatTab } from './agent/AgentChatTab';
import { ToolsHomeTab } from './tools/ToolsHomeTab';
import { ProfileTab } from './profile/ProfileTab';

@Entry
@Component
struct Index {
  @State currentIndex: number = 0;
  @State refreshTick: number = 0;
  private tabsController: TabsController = new TabsController();

  onPageShow(): void {
    this.refreshTick += 1;
  }

  @Builder
  TabBarItem(index: number, iconText: string, label: string) {
    Column({ space: 2 }) {
      Text(iconText)
        .fontSize(16)
        .fontWeight(FontWeight.Bold)
        .fontColor(this.currentIndex === index ? AppColors.PRIMARY : AppColors.TEXT_MUTED)
      Text(label)
        .fontSize(11)
        .fontWeight(this.currentIndex === index ? FontWeight.Medium : FontWeight.Normal)
        .fontColor(this.currentIndex === index ? AppColors.PRIMARY : AppColors.TEXT_MUTED)
    }
    .width('100%')
    .height('100%')
    .justifyContent(FlexAlign.Center)
    .alignItems(HorizontalAlign.Center)
  }

  build() {
    Tabs({ barPosition: BarPosition.End, controller: this.tabsController }) {
      TabContent() {
        HostListTab({ refreshTick: this.refreshTick })
      }
      .tabBar(this.TabBarItem(0, '>_', '主机'))

      TabContent() {
        SnippetBugTab({ refreshTick: this.refreshTick })
      }
      .tabBar(this.TabBarItem(1, '{}', '指令'))

      TabContent() {
        AgentChatTab({ refreshTick: this.refreshTick })
      }
      .tabBar(this.TabBarItem(2, 'AI', 'Agent'))

      TabContent() {
        ToolsHomeTab({ refreshTick: this.refreshTick })
      }
      .tabBar(this.TabBarItem(3, '#', '工具'))

      TabContent() {
        ProfileTab({ refreshTick: this.refreshTick })
      }
      .tabBar(this.TabBarItem(4, '@', '我的'))
    }
    .barHeight(56)
    .barBackgroundColor(AppColors.BG_CARD)
    .backgroundColor(AppColors.BG_PAGE)
    .onChange((idx: number) => {
      this.currentIndex = idx;
      this.refreshTick += 1;
    })
  }
}
