# OpsPocket — 鸿蒙原生 AI 运维终端与开发者工具箱

> 一款基于 HarmonyOS Stage 模型（ArkTS + ArkUI）构建的移动运维与开发效率复合体应用：集 **SSH/沙箱双模式终端、SFTP 远程文件管理、AI Ops Agent（Function Calling + 高危命令拦截）、原生 TCP/HTTP 探针与触控运维计算器** 于一体。

## 核心亮点

1. **双模式终端引擎（`ITerminalTransport` 抽象）**
   - **真实 SSH 模式**：通过 `WebSocket` 连接轻量 `ssh-bridge` 网关，真连真实 Linux 服务器。
   - **本地仿真沙箱（零配置开箱体验）**：纯 ArkTS 状态机模拟真实 Linux Shell 与虚拟文件系统（预置 Nginx 502 与磁盘爆满 98% 演练场景，删大日志后 `df -h` 联动恢复）。
2. **SFTP 远程文件管理**
   - 面包屑目录浏览、文件名过滤、新建目录、删除、在线预览与弹窗编辑文本配置（≤ 200KB，取消不改原文件），支持一键发送日志给 AI 诊断。
3. **AI Ops Agent + 终端副驾驶**
   - 支持 OpenAI 兼容接口（DeepSeek / 通义千问 / 硅基流动 / 本地 Ollama）与 **离线零配置演示引擎** 双模式。
   - 支持本地 **Function Calling** 读写 `RdbStore`（查主机、搜指令、归档排错日志），内置 **高危命令黑名单拦截**（`rm -rf` / `mkfs` / `reboot` 等强制二次确认）。
4. **实用手机端运维工具**
   - 原生 `TCPSocket` 端口 RTT 探测 & `http` 存活检查；
   - `chmod` 九宫格权限勾选、Cron 可视化生成器、IPv4/CIDR 滑块子网计算、时间戳/Base64/URL/SHA-256（`@kit.CryptoArchitectureKit`）。

## 12 页面架构（5 主 Tab + 7 路由页）

| 编号 | 页面名称 | 位置 | 负责人模块 |
| :---: | :--- | :--- | :--- |
| `P-01` | 主机资产列表页 | Tab 1（主机） | 主机与终端模块 |
| `P-02` | 远程终端 × AI 副驾驶页 | `pages/host/TerminalPage` | 主机与终端模块 |
| `P-03` | SFTP 远程文件管理页 | `pages/host/SftpPage` | 主机与终端模块 |
| `P-04` | AI 运维 Agent 对话页 | Tab 3（Agent） | Agent 模块 |
| `P-05` | 模型 API 与网关配置页 | `pages/agent/ModelConfigPage` | Agent 模块 |
| `P-06` | 个人中心与 GitHub 名片页 | Tab 5（我的） | 个人中心模块 |
| `P-07` | 快捷指令与排错知识库页 | Tab 2（指令） | 指令与搜索模块 |
| `P-08` | 指令/排错详情与新建页 | `pages/snippet/SnippetDetailPage` | 指令与搜索模块 |
| `P-09` | 全局搜索与筛选页 | `pages/snippet/GlobalSearchPage` | 指令与搜索模块 |
| `P-10` | 运维工具箱首页 | Tab 4（工具） | 探针与工具模块 |
| `P-11` | TCP 端口 & HTTP 存活探针页 | `pages/tools/NetProbePage` | 探针与工具模块 |
| `P-12` | 运维触控计算器合集页 | `pages/tools/OpsCalcPage` | 探针与工具模块 |

## 仓库目录

```text
OpsPocket/
├── harmony-app/        # HarmonyOS Stage 模型 (API 12+) ArkTS 工程，在 DevEco Studio 中打开此目录
├── ssh-bridge/         # 轻量 Python (aiohttp + paramiko) WebSocket-SSH & SFTP 网关
├── README.md
└── LICENSE
```

## 快速开始

### 1. 运行鸿蒙客户端
1. 将 `harmony-app/` 目录在 **DevEco Studio（API 12 / HarmonyOS 5.0.0+）** 中打开并等待同步完成。
2. 推荐使用 **HarmonyOS 模拟器（Emulator）或真机** 运行（完整支持 `RdbStore`、`Preferences`、`TCPSocket`、`http`）。
3. 首次启动会自动注入预置沙箱主机、运维宏命令与排错样本，无需任何配置即可体验完整终端、SFTP、AI 诊断与持久化功能。

### 2. 启动轻量 SSH/SFTP 网关（可选，真连真实 Linux）
```bash
cd ssh-bridge
pip install -r requirements.txt
set BRIDGE_TOKEN=opspocket-dev-token
python bridge_server.py
```
在 App 的「Agent -> 模型与网关配置」或「个人中心」填写网关地址（模拟器访问宿主机常用 `ws://10.0.2.2:8765`）与 `Bridge Token` 即可连接真实主机。

## v2.0 开源 Roadmap

- [ ] 通过 NAPI 封装 `libssh2` 实现端侧直连 22 端口（`NativeSshTransport` 实现 `ITerminalTransport`）
- [ ] 使用 `@kit.AssetStoreKit` 关键资产存储加密保存 SSH 密码、私钥与 LLM API Key
- [ ] SFTP 支持二进制文件分片上传/下载与断点续传
- [ ] 多标签页终端会话保活与 ANSI VT100 色彩渲染增强
