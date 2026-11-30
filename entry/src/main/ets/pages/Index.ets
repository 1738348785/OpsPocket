import { BreakpointSystem, isWideScreen } from '../common/BreakpointSystem';
import { ThemePalette, getPalette } from '../common/ThemeManager';
import { HostListTab } from './host/HostListTab';
import { SnippetBugTab } from './snippet/SnippetBugTab';
import { AgentChatTab } from './agent/AgentChatTab';
import { ToolsHomeTab } from './tools/ToolsHomeTab';
import { ProfileTab } from './profile/ProfileTab';

@Entry
@Component
struct Index {
  @StorageProp('currentBreakpoint') currentBreakpoint: string = 'sm';
  @StorageProp('darkMode') isDark: boolean = false;
  @State currentIndex: number = 0;
  @State refreshTick: number = 0;
  private tabsController: TabsController = new TabsController();

  aboutToAppear(): void {
    BreakpointSystem.getInstance().register();
  }

  aboutToDisappear(): void {
    BreakpointSystem.getInstance().unregister();
  }

  onPageShow(): void {
    this.refreshTick += 1;
  }

  private palette(): ThemePalette {
    return getPalette(this.isDark);
  }

  @Builder
  TabBarItem(index: number, iconText: string, label: string) {
    Column({ space: 3 }) {
      Text(iconText)
        .fontSize(12)
        .fontWeight(FontWeight.Bold)
        .fontFamily('monospace')
        .padding({ left: 10, right: 10, top: 3, bottom: 3 })
        .borderRadius(12)
        .backgroundColor(this.currentIndex === index ? this.palette().primaryLight : Color.Transparent)
        .fontColor(this.currentIndex === index ? this.palette().primary : this.palette().textMuted)
      Text(label)
        .fontSize(11)
        .fontWeight(this.currentIndex === index ? FontWeight.Bold : FontWeight.Normal)
        .fontColor(this.currentIndex === index ? this.palette().primary : this.palette().textMuted)
    }
    .width('100%')
    .height(isWideScreen(this.currentBreakpoint) ? 72 : '100%')
    .justifyContent(FlexAlign.Center)
    .alignItems(HorizontalAlign.Center)
    .border(
      isWideScreen(this.currentBreakpoint)
        ? { width: { right: 0.5 }, color: this.palette().border }
        : { width: { top: 0.5 }, color: this.palette().border }
    )
  }

  build() {
    Tabs({
      barPosition: isWideScreen(this.currentBreakpoint) ? BarPosition.Start : BarPosition.End,
      controller: this.tabsController
    }) {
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
    .vertical(isWideScreen(this.currentBreakpoint))
    .scrollable(false)
    .barWidth(isWideScreen(this.currentBreakpoint) ? 82 : '100%')
    .barHeight(isWideScreen(this.currentBreakpoint) ? '100%' : 60)
    .barBackgroundColor(this.palette().bgCard)
    .backgroundColor(this.palette().bgPage)
    .onChange((idx: number) => {
      this.currentIndex = idx;
      this.refreshTick += 1;
    })
  }
}
