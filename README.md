# OpsPocket — 鸿蒙原生 AI 运维终端与开发者工具箱

> 一款基于 HarmonyOS Stage 模型（ArkTS + ArkUI）构建的移动运维与开发效率复合体应用：集 **SSH/沙箱双模式终端、SFTP 远程文件管理、AI Ops Agent（Function Calling + 高危命令拦截）、原生 TCP/HTTP 探针与触控运维计算器** 于一体。

## 核心亮点

1. **双模式终端引擎（`ITerminalTransport`）与多端自适应**
   - **真实 SSH 模式**：通过 `WebSocket` 连接轻量 `ssh-bridge` 网关，支持 **密码** 及 **SSH 私钥（Ed25519 / RSA / ECDSA + 可选 Passphrase）** 认证、流式半行 PTY 输出缓冲、窗口尺寸自适应 `resize` 及断线重连/切沙箱恢复横幅。
   - **本地仿真沙箱（双故障演练场景）**：`sandbox-web-01` 预置 Nginx 502 与根分区占用 98%（`/var/log/huge-access.log`）场景；`sandbox-gpu-02` 预置 CUDA 显存满载（`nvidia-smi` PID `4096`）与容器 `ops-trainer` `OOMKilled` 场景，支持 `kill -9 4096 && docker restart ops-trainer` 联动恢复。
   - **深浅色主题 & 手机/平板自适应**：支持全局深色/浅色主题持久化切换，基于 `BreakpointSystem` 适配平板侧边导航栏、终端 AI 分栏、Agent 会话 Master-Detail 分栏与双列网格布局。
2. **SFTP 远程文件管理**
   - 可点击面包屑导航、文件名实时过滤、按名称/大小/时间排序、新建文件（`+ 文件`）、新建目录（`+ 目录`）、改名（`rename`）、八进制权限修改（`chmod`）、删除及在线文本编辑（≤ 200KB，取消不改原文件），支持一键发送日志给 AI 诊断。
3. **AI Ops Agent + 终端副驾驶**
   - 支持任意 OpenAI 兼容接口（可直接在端内通过 `GET /models` 或 Ollama `/api/tags` 动态拉取服务端最新模型列表并筛选切换，无硬编码过时模型）与离线指令引擎双模式，支持多轮对话历史（10 条窗口）、多会话切换/删除、代码块一键复制及至多 3 轮 ReAct Tool Calling。
   - 内置 5 个本地工具：`list_hosts`、`search_commands`、`save_bug_log`、`list_open_bugs`、`probe_tcp_port`（原生 `TCPSocket` 实时测端口并自动归档至工具历史库），内置 **高危命令黑名单拦截**（`rm -rf` / `mkfs` / `reboot` 等强制二次确认）。
4. **运维工具箱与数据便携闭环**
   - 原生 `TCPSocket` 单端口探测、常用端口批量扫描矩阵（`22/80/443/3306/6379/8080/8765`）与 `http` 存活检查；
   - 六合一触控计算器：`chmod` 九宫格、Cron 可视化生成器、IPv4/CIDR 滑块子网计算、四进制（DEC/HEX/BIN/OCT）原反补码与存储换算、Base64/URL/MD5/SHA-256/UUID/时间戳互转、HTTP 状态码与常见端口速查字典；
   - 支持在「WebSocket-SSH 网关」页一键测试 `ssh-bridge` `/health` 连通性与 Token 鉴权，并支持 `RdbStore` 脱敏 JSON 备份导出与按名称去重导入恢复。

## 页面架构（5 主 Tab + 9 路由页）

| 编号 | 页面名称 | 位置 | 负责人模块 |
| :---: | :--- | :--- | :--- |
| `P-01` | 主机资产列表页 | Tab 1（主机） | 主机与终端模块 |
| `P-02` | 远程终端 × AI 副驾驶页 | `pages/host/TerminalPage` | 主机与终端模块 |
| `P-03` | SFTP 远程文件管理页 | `pages/host/SftpPage` | 主机与终端模块 |
| `P-04` | WebSocket-SSH 网关配置页 | `pages/host/SshGatewayPage` | 主机与终端模块 |
| `P-05` | AI 运维 Agent 对话页 | Tab 3（Agent） | Agent 模块 |
| `P-06` | 大模型 API 配置页 | `pages/agent/ModelConfigPage` | Agent 模块 |
| `P-07` | 个人中心页 | Tab 5（我的） | 个人中心模块 |
| `P-08` | 关于 OpsPocket 页 | `pages/profile/AboutPage` | 个人中心模块 |
| `P-09` | 快捷指令与排错知识库页 | Tab 2（指令） | 指令与搜索模块 |
| `P-10` | 指令/排错详情与新建页 | `pages/snippet/SnippetDetailPage` | 指令与搜索模块 |
| `P-11` | 全局搜索与筛选页 | `pages/snippet/GlobalSearchPage` | 指令与搜索模块 |
| `P-12` | 运维工具箱首页 | Tab 4（工具） | 探针与工具模块 |
| `P-13` | TCP 端口 & HTTP 存活探针页 | `pages/tools/NetProbePage` | 探针与工具模块 |
| `P-14` | 运维触控计算器合集页 | `pages/tools/OpsCalcPage` | 探针与工具模块 |

## 仓库目录

```text
OpsPocket/                  # HarmonyOS Stage 模型工程根目录（直接在 DevEco Studio 26.0 中打开此目录）
├── AppScope/               # 应用全局配置与图标资源
├── entry/                  # 主模块（ArkTS/ArkUI 源码、资源、local test & ohosTest）
├── hvigor/                 # Hvigor 构建配置（modelVersion: 26.0.0）
├── ssh-bridge/             # 轻量 Python (aiohttp + paramiko) WebSocket-SSH & SFTP 网关
├── build-profile.json5     # 工程级构建配置（targetSdkVersion: 26.0.0, compatibleSdkVersion: 5.0.0(12)）
├── code-linter.json5       # DevEco Studio 26.0 代码检查规则
├── hvigorfile.ts           # 工程级 Hvigor 构建脚本
├── oh-package.json5        # 工程级包配置与测试依赖
├── oh-package-lock.json5   # 依赖锁文件
├── README.md
└── LICENSE
```

## 快速开始

### 1. 运行鸿蒙客户端
1. 直接将仓库根目录 `OpsPocket/` 在 **DevEco Studio 26.0+（SDK 26.0.0，兼容 HarmonyOS 5.0.0 / API 12+）** 中打开并等待同步完成。
2. 推荐使用 **HarmonyOS 模拟器（Emulator）或真机** 运行（完整支持 `RdbStore`、`Preferences`、`TCPSocket`、`http`）。
3. 首次启动会自动注入预置沙箱主机、运维宏命令与排错样本，无需任何配置即可体验完整终端、SFTP、AI 诊断与持久化功能。

### 2. 启动轻量 SSH/SFTP 网关（可选，真连真实 Linux）
```bash
cd ssh-bridge
pip install -r requirements.txt
set BRIDGE_TOKEN=opspocket-dev-token
python bridge_server.py
```
在 App 的「主机 -> 网关」或「我的 -> WebSocket-SSH 网关」填写网关地址（模拟器访问宿主机常用 `ws://10.0.2.2:8765`）与 `Bridge Token` 即可连接真实主机。

## 后续规划

- [ ] 通过 NAPI 封装 `libssh2` 实现端侧直连 22 端口（`NativeSshTransport` 实现 `ITerminalTransport`）
- [ ] 使用 `@kit.AssetStoreKit` 关键资产存储加密保存 SSH 密码、私钥与 LLM API Key
- [ ] SFTP 支持二进制文件分片上传/下载与断点续传
- [ ] 多标签页终端会话保活与 ANSI VT100 色彩渲染增强
