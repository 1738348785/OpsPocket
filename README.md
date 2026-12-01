# OpsPocket — 鸿蒙原生 AI 运维终端与开发者工具箱

> 一款基于 HarmonyOS Stage 模型（ArkTS / ArkUI + Native C++ NAPI）构建的移动运维与开发效率应用：集 **端侧直连 SSH2/SFTP（`libssh2` + `OpenSSL 3.5`）、离线 `xterm.js` 真实交互终端、真·Local 本机网络诊断与沙箱工具终端、仿真故障演练沙箱、AI Ops Agent（Function Calling + 高危命令拦截）、原生 TCP/HTTP 探针与触控运维计算器** 于一体，无需任何外部网关或宿主机代理。

## 核心亮点

1. **端侧直连 SSH2 引擎（`NativeSshTransport`）与离线 `xterm.js` 终端**
   - **纯端侧直连，零外部依赖**：通过 HarmonyOS NDK 编译集成 `libssh2` + `OpenSSL 3.5` + `zlib`（同时支持真机 `arm64-v8a` 与模拟器 `x86_64`），直接连接目标 Linux 服务器 `22` 端口；支持密码、`keyboard-interactive` 与 **Ed25519 / RSA / ECDSA** 私钥（含 Passphrase）认证，原生支持 `Curve25519`、`AES-GCM` 与 `ChaCha20-Poly1305`。
   - **离线 `xterm.js` 终端渲染**：内置离线 `xterm.js`（v5.5.0）与 `addon-fit`，支持完整 ANSI 色彩、`vim` / `htop` / `top` 全屏交互、`ResizeObserver` 动态同步 PTY 窗口尺寸、快捷控制键透传（`Esc`、`Tab`、`^C`、`^D`、`^L`、四向键）及 `KeyboardAvoidMode.RESIZE` 软键盘避让。
   - **TOFU 主机指纹安全校验**：首次连接记录服务器公钥 SHA-256 指纹至应用私有沙箱 `opspocket_known_hosts`，指纹变更时自动阻断连接，并支持在「SSH 安全与连接设置」或主机弹窗内清理指纹。
   - **Local 本机网络与工具终端（`LocalShellTransport`）**：运行在鸿蒙应用私有工作区 `~/local_home`（真实 `fileIo` 存储 + 目录导入/导出），原生支持流式 `ping` / `tcping`（支持 `^C` 中断）、`dns` / `dig` / `nslookup`、`scan` / `nc` 端口扫描、`tls` / `ssl`（OpenSSL X.509 证书指纹/有效期/SAN 解析）、`curl` / `http`、`ifconfig` / `netstat`、`netcheck` 一键网络体检、`sysinfo`、`hosts` / `probe`、`cidr` / `chmod` / `cron` / `hash` / `base64` 以及 `ls` / `cat` / `grep` / `wc` / `sort` / `uniq`、`|` 管道与 `>`/`>>` 重定向。
   - **本地仿真沙箱（双故障演练场景）**：`sandbox-web-01` 预置 Nginx 502 与根分区占用 98%（`/var/log/huge-access.log`）场景；`sandbox-gpu-02` 预置 CUDA 显存满载（`nvidia-smi` PID `4096`）与容器 `ops-trainer` `OOMKilled` 场景。
2. **SFTP 远程文件管理与双向传输**
   - 可点击面包屑导航、文件名实时过滤、按名称/大小/时间排序、新建文件/目录、改名（`rename`）、权限修改（`chmod`）、递归删除、在线文本编辑（≤ 512KB）以及基于 `DocumentViewPicker` 的 **二进制流式上传/下载**，支持一键发送文件内容给 AI 诊断。
3. **AI Ops Agent + 终端副驾驶**
   - 支持任意 OpenAI 兼容接口（端内动态拉取模型列表）与离线指令引擎双模式，支持多轮对话历史、多会话管理、工具调用轨迹展示及 **高危命令防绕过拦截**（`rm -rf`、引号/反斜杠混淆、`mkfs`、`halt`、`kill -9 -1`、`curl ... | sh` 等强制二次确认）。
4. **运维工具箱与多端自适应**
   - 原生 `TCPSocket` 单端口探测、常用端口批量扫描矩阵（`22/80/443/3306/5432/6379/8080`）与 `http` 存活检查；
   - 六合一触控运维计算器（`chmod`、Cron、IPv4/CIDR、进制/编码/哈希、状态码与端口字典）；
   - 全局深浅色主题与手机/平板自适应分栏（`BreakpointSystem`），支持 `RdbStore` 脱敏 JSON 备份导入导出。

## 页面架构

| 编号 | 页面名称 | 位置 | 负责人模块 |
| :---: | :--- | :--- | :--- |
| `P-01` | 主机资产列表页 | Tab 1（主机） | 主机与终端模块 |
| `P-02` | 远程终端 × AI 副驾驶页 | `pages/host/TerminalPage` | 主机与终端模块 |
| `P-03` | SFTP 远程文件管理页 | `pages/host/SftpPage` | 主机与终端模块 |
| `P-04` | SSH 安全与连接设置页 | `pages/host/SshSecurityPage` | 主机与终端模块 |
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
OpsPocket/                  # HarmonyOS Stage 模型工程根目录（DevEco Studio 26.0+）
├── AppScope/               # 应用全局配置与图标资源
├── entry/                  # 主模块
│   └── src/main/
│       ├── cpp/            # Native C++ NAPI 层（ssh_native.cpp + vendored OpenSSL 3.5 & libssh2）
│       ├── ets/            # ArkTS / ArkUI 源码
│       └── resources/      # 离线 xterm.js 等资源文件
├── hvigor/                 # Hvigor 构建配置（modelVersion: 26.0.0）
├── build-profile.json5     # 工程级构建配置（targetSdkVersion: 26.0.0, compatibleSdkVersion: 5.0.0(12)）
├── code-linter.json5       # 代码检查规则
├── hvigorfile.ts           # Hvigor 构建脚本
├── oh-package.json5        # 工程级包配置与测试依赖
└── README.md
```

## 快速开始

1. 使用 **DevEco Studio 26.0+（SDK 26.0.0 / HarmonyOS 5.0.0 API 12+）** 打开 `OpsPocket/` 目录，同步后即可编译运行（Native 模块同时编译 `arm64-v8a` 与 `x86_64`）。
2. **体验离线演练**：首次启动预置了两台离线沙箱节点，点击「终端」或「SFTP」即可直接体验排查流程。
3. **直连真实服务器**：点击「+ 新增 -> SSH 远程」填写主机 IP、端口、用户名与密码或 Ed25519/RSA/ECDSA 私钥，点击「测试直连 (SSH2)」确认连通后即可直接管理服务器与 SFTP 文件。
