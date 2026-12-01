import { router } from '@kit.ArkUI';
import { isWideScreen } from '../../common/BreakpointSystem';
import { Routes, SnippetRouteParams, TerminalRouteParams } from '../../common/Constants';
import { ThemePalette, getCardShadow, getPalette } from '../../common/ThemeManager';
import { copyToClipboard } from '../../common/Utils';
import { ChatDao } from '../../database/ChatDao';
import { CommandBugDao } from '../../database/CommandBugDao';
import { HostDao } from '../../database/HostDao';
import { ChatMessageItem } from '../../model/AgentModel';
import { CommandBugItem } from '../../model/CommandBugModel';
import { HostItem } from '../../model/HostModel';
import { EmptyStateView, LoadingStateView } from '../../components/CommonStateViews';

interface SearchHitItem {
  id: number;
  kindLabel: string;
  scope: string;
  title: string;
  subtitle: string;
  targetId: number;
}

@Entry
@Component
struct GlobalSearchPage {
  @StorageProp('currentBreakpoint') currentBreakpoint: string = 'sm';
  @StorageProp('darkMode') isDark: boolean = false;
  @State keyword: string = '';
  @State scope: string = '全部';
  @State results: SearchHitItem[] = [];
  @State isSearching: boolean = false;

  private readonly scopes: string[] = ['全部', '主机', '指令', '排错', '对话'];
  private searchSeq: number = 0;
  private debounceTimer: number = -1;

  private palette(): ThemePalette {
    return getPalette(this.isDark);
  }

  aboutToAppear(): void {
    this.runSearch();
  }

  aboutToDisappear(): void {
    if (this.debounceTimer !== -1) {
      clearTimeout(this.debounceTimer);
      this.debounceTimer = -1;
    }
  }

  private scheduleSearch(): void {
    if (this.debounceTimer !== -1) {
      clearTimeout(this.debounceTimer);
    }
    this.debounceTimer = setTimeout(() => {
      this.debounceTimer = -1;
      this.runSearch();
    }, 200);
  }

  async runSearch(): Promise<void> {
    const reqSeq: number = ++this.searchSeq;
    this.isSearching = true;
    const kw: string = this.keyword.trim();
    const scopeSnapshot: string = this.scope;
    const list: SearchHitItem[] = [];
    try {
      if (scopeSnapshot === '全部' || scopeSnapshot === '主机') {
        const hosts: HostItem[] = kw === '' ? await HostDao.queryPage('全部', 0, 10) : await HostDao.search(kw);
        for (let i = 0; i < hosts.length; i++) {
          const isLocalHost: boolean = hosts[i].mode === 'local';
          list.push({
            id: hosts[i].id,
            kindLabel: isLocalHost ? 'Local本机' : (hosts[i].mode === 'sandbox' ? '沙箱主机' : 'SSH主机'),
            scope: 'host',
            title: hosts[i].name,
            subtitle: isLocalHost ? 'local@localhost · 本机网络与工具终端' : `${hosts[i].username}@${hosts[i].host}:${hosts[i].port}`,
            targetId: hosts[i].id
          });
        }
      }

      if (scopeSnapshot === '全部' || scopeSnapshot === '指令' || scopeSnapshot === '排错') {
        const kindFilter: string = scopeSnapshot === '指令' ? 'macro' : (scopeSnapshot === '排错' ? 'bug' : 'all');
        const snippets: CommandBugItem[] = await CommandBugDao.search(kw, kindFilter);
        for (let i = 0; i < snippets.length; i++) {
          list.push({
            id: snippets[i].id,
            kindLabel: snippets[i].kind === 'bug' ? '排错日志' : '指令宏',
            scope: 'snippet',
            title: snippets[i].title,
            subtitle: snippets[i].commandText,
            targetId: snippets[i].id
          });
        }
      }

      if (scopeSnapshot === '全部' || scopeSnapshot === '对话') {
        const chats: ChatMessageItem[] = kw === '' ? await ChatDao.queryRecentAll(10) : await ChatDao.search(kw);
        for (let i = 0; i < chats.length; i++) {
          list.push({
            id: chats[i].id,
            kindLabel: 'Agent对话',
            scope: 'chat',
            title: chats[i].role === 'user' ? '我的提问' : 'Agent 回复',
            subtitle: chats[i].content,
            targetId: chats[i].id
          });
        }
      }
      if (reqSeq === this.searchSeq) {
        this.results = list;
      }
    } finally {
      if (reqSeq === this.searchSeq) {
        this.isSearching = false;
      }
    }
  }

  build() {
    Column() {
      // Search Header
      Row({ space: 8 }) {
        Button('返回')
          .height(36)
          .fontSize(12)
          .backgroundColor(this.palette().bgInput)
          .fontColor(this.palette().textPrimary)
          .onClick(() => {
            router.back();
          })

        TextInput({ placeholder: '搜主机 IP、Nginx、端口、报错关键词...', text: this.keyword })
          .layoutWeight(1)
          .height(38)
          .fontColor(this.palette().textPrimary)
          .placeholderColor(this.palette().textMuted)
          .backgroundColor(this.palette().bgInput)
          .onChange((val: string) => {
            this.keyword = val;
            this.scheduleSearch();
          })

        if (this.keyword !== '') {
          Button('清空')
            .height(36)
            .fontSize(12)
            .backgroundColor(this.palette().bgInput)
            .fontColor(this.palette().textSecondary)
            .onClick(() => {
              this.keyword = '';
              this.runSearch();
            })
        }
      }
      .width('100%')
      .padding({ left: 12, right: 12, top: 12, bottom: 10 })
      .backgroundColor(this.palette().bgCard)

      // Scope Filter Pills
      Row({ space: 8 }) {
        ForEach(this.scopes, (s: string) => {
          Text(s)
            .fontSize(12)
            .padding({ left: 12, right: 12, top: 6, bottom: 6 })
            .borderRadius(14)
            .backgroundColor(this.scope === s ? this.palette().primary : this.palette().bgCard)
            .fontColor(this.scope === s ? Color.White : this.palette().textSecondary)
            .onClick(() => {
              this.scope = s;
              this.runSearch();
            })
        }, (s: string) => s)
      }
      .width('100%')
      .padding({ left: 14, right: 14, top: 10, bottom: 6 })

      if (this.isSearching) {
        LoadingStateView({ message: '正在检索本地库...' })
      } else if (this.results.length === 0) {
        EmptyStateView({
          title: '未找到匹配结果',
          subtitle: `未检索到与「${this.keyword}」相关的内容，请尝试更换关键词或切换范围`,
          actionLabel: '重置搜索条件',
          onAction: () => {
            this.keyword = '';
            this.scope = '全部';
            this.runSearch();
          }
        })
      } else {
        List({ space: 8 }) {
          ForEach(this.results, (hit: SearchHitItem, idx: number) => {
            ListItem() {
              Column({ space: 4 }) {
                Row({ space: 8 }) {
                  Text(hit.kindLabel)
                    .fontSize(10)
                    .padding({ left: 6, right: 6, top: 2, bottom: 2 })
                    .borderRadius(6)
                    .backgroundColor(this.palette().primaryLight)
                    .fontColor(this.palette().primary)
                  Text(hit.title)
                    .fontSize(14)
                    .fontWeight(FontWeight.Bold)
                    .fontColor(this.palette().textPrimary)
                    .layoutWeight(1)
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                }
                Text(hit.subtitle)
                  .fontSize(12)
                  .fontColor(this.palette().textSecondary)
                  .maxLines(2)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
              }
              .width('100%')
              .padding(12)
              .backgroundColor(this.palette().bgCard)
              .borderRadius(10)
              .shadow(getCardShadow(this.isDark))
              .alignItems(HorizontalAlign.Start)
              .onClick(() => {
                if (hit.scope === 'host') {
                  const routeParams: TerminalRouteParams = { hostId: hit.targetId };
                  router.pushUrl({ url: Routes.TERMINAL, params: routeParams });
                } else if (hit.scope === 'snippet') {
                  const routeParams: SnippetRouteParams = { id: hit.targetId };
                  router.pushUrl({ url: Routes.SNIPPET_DETAIL, params: routeParams });
                } else {
                  copyToClipboard(hit.subtitle, '已复制搜索结果内容');
                }
              })
            }
          }, (hit: SearchHitItem, idx: number) => `${hit.scope}_${hit.id}_${idx}`)
        }
        .layoutWeight(1)
        .lanes(isWideScreen(this.currentBreakpoint) ? 2 : 1, 12)
        .padding({ left: 14, right: 14, top: 4, bottom: 14 })
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.palette().bgPage)
  }
}
