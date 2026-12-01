# OpsPocket SSH & SFTP Bridge

轻量级 WebSocket-SSH 与 SFTP HTTP 桥接网关，使 HarmonyOS 端无需交叉编译 `libssh2` 即可安全连接真实 Linux 服务器。

## 安装与启动

```bash
pip install -r requirements.txt

# Windows PowerShell（推荐显式设置强随机 Token）:
$env:BRIDGE_TOKEN="your-strong-random-token"
python bridge_server.py

# Linux / macOS:
BRIDGE_TOKEN="your-strong-random-token" python3 bridge_server.py
```

若未设置 `BRIDGE_TOKEN`，服务端每次启动会自动生成随机临时 Token 并打印到控制台（不再使用固定默认密码）。

默认监听 `0.0.0.0:8765`，支持 **密码认证** 与 **Ed25519 / RSA / ECDSA 私钥（含可选 Passphrase）认证**：
- `GET /health`：健康检查与 Token 校验
- `GET /ws/ssh`：WebSocket 交互式 SSH Shell 隧道（通过请求头 `X-Bridge-Token` 鉴权，支持 `connect`、`input`、`resize` PTY 窗口同步、`ping` 心跳帧）
- `POST /api/sftp/{action}`：SFTP 文件管理接口，支持 `list` / `read` / `write` / `mkdir` / `rename` / `chmod` / `delete`（单文件文本读写限制 200KB）

## 安全配置环境变量

- `BRIDGE_TOKEN`：网关鉴权密钥（建议 24+ 位随机串）
- `BRIDGE_ALLOWED_PORTS`：允许连接的目标 SSH 端口白名单，默认 `22`（可设为 `22,2222` 或 `*`）
- `BRIDGE_ALLOWED_HOSTS`：允许连接的目标主机 IP / CIDR / 域名白名单（逗号分隔，默认不限制）
- `BRIDGE_ALLOW_PRIVATE_NETS`：是否允许访问私有/回环网段（默认 `1`，公网部署建议设为 `0` 并配合 `BRIDGE_ALLOWED_HOSTS`）
- `BRIDGE_STRICT_HOST_KEY`：SSH 主机密钥校验模式；默认 `0` 采用 TOFU 首次信任并持久化至 `.opspocket_known_hosts` 防止中间人篡改，设为 `1` 仅信任预先录入的指纹
- `BRIDGE_SSL_CERT` / `BRIDGE_SSL_KEY`：配置 TLS 证书路径以启用 `wss://` 与 `https://` 加密传输
- `BRIDGE_ALLOW_QUERY_TOKEN`：默认 `0`（禁用 URL `?token=` 以避免日志泄漏凭证），客户端已默认通过 `X-Bridge-Token` 请求头传递
