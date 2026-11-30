# OpsPocket SSH & SFTP Bridge

轻量级 WebSocket-SSH 与 SFTP HTTP 桥接网关，使 HarmonyOS 端无需交叉编译 `libssh2` 即可安全连接真实 Linux 服务器。

## 安装与启动

```bash
pip install -r requirements.txt

# Windows PowerShell:
$env:BRIDGE_TOKEN="opspocket-secret"
python bridge_server.py

# Linux / macOS:
BRIDGE_TOKEN=opspocket-secret python3 bridge_server.py
```

默认监听 `0.0.0.0:8765`，支持 **密码认证** 与 **Ed25519 / RSA / ECDSA 私钥（含可选 Passphrase）认证**：
- `GET /health`：健康检查与 Token 校验
- `GET /ws/ssh`：WebSocket 交互式 SSH Shell 隧道（支持 `connect`、`input`、`resize` PTY 窗口同步、`ping` 心跳帧）
- `POST /api/sftp/{action}`：SFTP 文件管理接口，支持 `list` / `read` / `write` / `mkdir` / `rename` / `chmod` / `delete`（单文件文本读写限制 200KB）

> 所有请求均需通过请求头 `X-Bridge-Token` 或查询参数 `?token=...` 携带 `BRIDGE_TOKEN`。
