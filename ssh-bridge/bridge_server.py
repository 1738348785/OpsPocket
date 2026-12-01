"""Lightweight WebSocket-SSH and SFTP HTTP bridge for OpsPocket."""

import asyncio
import hmac
import io
import ipaddress
import json
import os
import posixpath
import secrets
import socket
import ssl
import stat
import threading
import time
from collections import deque
from typing import Any, Deque, Dict, List, Set, Tuple

import paramiko
from aiohttp import WSMsgType, web

_ENV_TOKEN = os.environ.get("BRIDGE_TOKEN", "").strip()
_TOKEN_IS_EPHEMERAL = not bool(_ENV_TOKEN)
BRIDGE_TOKEN = _ENV_TOKEN if _ENV_TOKEN else secrets.token_urlsafe(24)
BRIDGE_HOST = os.environ.get("BRIDGE_HOST", "0.0.0.0")
BRIDGE_PORT = int(os.environ.get("BRIDGE_PORT", "8765"))
ALLOW_QUERY_TOKEN = os.environ.get("BRIDGE_ALLOW_QUERY_TOKEN", "0") == "1"
ALLOW_PRIVATE_NETS = os.environ.get("BRIDGE_ALLOW_PRIVATE_NETS", "1") == "1"
STRICT_HOST_KEY = os.environ.get("BRIDGE_STRICT_HOST_KEY", "0") == "1"
KNOWN_HOSTS_PATH = os.environ.get(
    "BRIDGE_KNOWN_HOSTS",
    os.path.join(os.path.dirname(os.path.abspath(__file__)), ".opspocket_known_hosts"),
)
ALLOWED_HOSTS_RAW = os.environ.get("BRIDGE_ALLOWED_HOSTS", "").strip()
ALLOWED_PORTS_RAW = os.environ.get("BRIDGE_ALLOWED_PORTS", "22").strip()
SSL_CERT_PATH = os.environ.get("BRIDGE_SSL_CERT", "").strip()
SSL_KEY_PATH = os.environ.get("BRIDGE_SSL_KEY", "").strip()
MAX_TEXT_BYTES = 200 * 1024
SFTP_CACHE_TTL_SEC = 45.0


def _parse_allowed_ports(raw: str) -> Set[int] | None:
    """Parse comma-separated allowed ports; '*' disables port allowlist."""
    if raw == "*":
        return None
    ports: Set[int] = set()
    for part in raw.split(","):
        item = part.strip()
        if not item:
            continue
        if "-" in item:
            bounds = item.split("-", 1)
            start_p = int(bounds[0].strip())
            end_p = int(bounds[1].strip())
            for p in range(max(1, start_p), min(65535, end_p) + 1):
                ports.add(p)
        else:
            p = int(item)
            if 1 <= p <= 65535:
                ports.add(p)
    return ports if ports else {22}


class _RateLimiter:
    """Simple sliding-window limiter to mitigate brute-force and SSRF probing."""

    def __init__(self, max_events: int = 30, window_sec: float = 60.0) -> None:
        self._max_events = max_events
        self._window_sec = window_sec
        self._lock = threading.Lock()
        self._hits: Dict[str, Deque[float]] = {}

    def allow(self, key: str) -> bool:
        now = time.monotonic()
        with self._lock:
            dq = self._hits.setdefault(key, deque())
            while dq and now - dq[0] > self._window_sec:
                dq.popleft()
            if len(dq) >= self._max_events:
                return False
            dq.append(now)
            return True


_auth_fail_limiter = _RateLimiter(max_events=15, window_sec=60.0)
_connect_limiter = _RateLimiter(max_events=60, window_sec=60.0)
_known_hosts_lock = threading.Lock()


class _TofuHostKeyPolicy(paramiko.MissingHostKeyPolicy):
    """Trust-On-First-Use host key policy persisted to KNOWN_HOSTS_PATH."""

    def __init__(self, known_hosts_path: str, strict: bool) -> None:
        self._path = known_hosts_path
        self._strict = strict

    def missing_host_key(self, client: paramiko.SSHClient, hostname: str, key: paramiko.PKey) -> None:
        if self._strict:
            raise paramiko.SSHException(
                f"Unknown SSH host key for {hostname} (strict host key checking enabled)"
            )
        with _known_hosts_lock:
            host_keys = client.get_host_keys()
            host_keys.add(hostname, key.get_name(), key)
            parent = os.path.dirname(self._path)
            if parent:
                os.makedirs(parent, exist_ok=True)
            host_keys.save(self._path)


def _is_host_explicitly_allowed(host: str, resolved_ips: List[ipaddress.IPv4Address | ipaddress.IPv6Address]) -> bool:
    if not ALLOWED_HOSTS_RAW:
        return True
    entries = [x.strip() for x in ALLOWED_HOSTS_RAW.split(",") if x.strip()]
    for entry in entries:
        if entry.lower() == host.lower():
            return True
        try:
            net = ipaddress.ip_network(entry, strict=False)
            if any(ip in net for ip in resolved_ips):
                return True
        except ValueError:
            continue
    return False


def validate_ssh_target(host: str, port: int) -> None:
    """Validate target host & port against allowlists and SSRF protections."""
    if port < 1 or port > 65535:
        raise ValueError("port must be between 1 and 65535")

    allowed_ports = _parse_allowed_ports(ALLOWED_PORTS_RAW)
    if allowed_ports is not None and port not in allowed_ports:
        raise ValueError(
            f"Target port {port} is blocked by BRIDGE_ALLOWED_PORTS ({ALLOWED_PORTS_RAW})"
        )

    try:
        addr_infos = socket.getaddrinfo(host, port, type=socket.SOCK_STREAM)
    except socket.gaierror as exc:
        raise ValueError(f"Failed to resolve host '{host}': {exc}") from exc

    resolved_ips: List[ipaddress.IPv4Address | ipaddress.IPv6Address] = []
    for info in addr_infos:
        ip_str = info[4][0].split("%", 1)[0]
        ip_obj = ipaddress.ip_address(ip_str)
        if ip_obj.is_link_local or ip_obj.is_multicast or ip_obj.is_unspecified:
            raise ValueError(f"Target IP {ip_obj} is blocked (link-local/multicast/unspecified)")
        if not ALLOW_PRIVATE_NETS and (ip_obj.is_private or ip_obj.is_loopback or ip_obj.is_reserved):
            raise ValueError(f"Private/loopback IP {ip_obj} is blocked (BRIDGE_ALLOW_PRIVATE_NETS=0)")
        resolved_ips.append(ip_obj)

    if not resolved_ips:
        raise ValueError(f"No IP addresses resolved for host '{host}'")

    if not _is_host_explicitly_allowed(host, resolved_ips):
        raise ValueError(f"Target host '{host}' is not in BRIDGE_ALLOWED_HOSTS")


def check_token(request: web.Request) -> bool:
    """Validate X-Bridge-Token header (query param disabled unless BRIDGE_ALLOW_QUERY_TOKEN=1)."""
    if not BRIDGE_TOKEN.strip():
        return False
    token = request.headers.get("X-Bridge-Token", "")
    if not token and ALLOW_QUERY_TOKEN:
        token = request.query.get("token", "")
    if not token:
        return False
    ok = hmac.compare_digest(token, BRIDGE_TOKEN)
    if not ok:
        peer = request.remote or "unknown"
        _auth_fail_limiter.allow(f"fail:{peer}")
    return ok


def _check_rate_limit(request: web.Request) -> bool:
    peer = request.remote or "unknown"
    return _connect_limiter.allow(f"req:{peer}")


def _load_private_key(pem_text: str, passphrase: str) -> paramiko.PKey:
    """Try loading Ed25519, RSA, or ECDSA private key from PEM/OpenSSH string."""
    pwd = passphrase if passphrase else None
    loaders = (paramiko.Ed25519Key, paramiko.RSAKey, paramiko.ECDSAKey)
    last_err: Exception | None = None
    for cls in loaders:
        try:
            return cls.from_private_key(io.StringIO(pem_text), password=pwd)
        except Exception as exc:
            last_err = exc
    raise ValueError(f"Unsupported or invalid private key: {last_err}")


def open_ssh_client(payload: Dict[str, Any]) -> paramiko.SSHClient:
    """Create and connect a Paramiko SSHClient from JSON connection payload."""
    host = str(payload.get("host", "")).strip()
    port = int(payload.get("port", 22))
    username = str(payload.get("username", "root")).strip()
    password = str(payload.get("password", ""))
    auth_type = str(payload.get("authType", "password")).strip().lower()
    private_key_pem = str(payload.get("privateKey", "")).strip()
    if not host or not username:
        raise ValueError("host and username are required")
    validate_ssh_target(host, port)

    client = paramiko.SSHClient()
    with _known_hosts_lock:
        if os.path.exists(KNOWN_HOSTS_PATH):
            client.load_host_keys(KNOWN_HOSTS_PATH)
    client.set_missing_host_key_policy(_TofuHostKeyPolicy(KNOWN_HOSTS_PATH, STRICT_HOST_KEY))
    if auth_type == "key":
        if not private_key_pem:
            raise ValueError("privateKey is required for key authentication")
        pkey = _load_private_key(private_key_pem, password)
        client.connect(
            hostname=host,
            port=port,
            username=username,
            pkey=pkey,
            timeout=10,
            allow_agent=False,
            look_for_keys=False,
        )
    else:
        client.connect(
            hostname=host,
            port=port,
            username=username,
            password=password,
            timeout=10,
            allow_agent=False,
            look_for_keys=False,
        )
    return client


async def handle_health(request: web.Request) -> web.Response:
    if not _check_rate_limit(request):
        return web.json_response({"ok": False, "error": "Too many requests"}, status=429)
    if not check_token(request):
        return web.json_response({"ok": False, "error": "Unauthorized"}, status=401)
    return web.json_response({"ok": True, "service": "opspocket-ssh-bridge"})


async def handle_ws_ssh(request: web.Request) -> web.WebSocketResponse:
    if not _check_rate_limit(request):
        raise web.HTTPTooManyRequests(text="Too many requests")
    if not check_token(request):
        raise web.HTTPUnauthorized(text="Invalid bridge token")

    ws = web.WebSocketResponse(heartbeat=25.0)
    await ws.prepare(request)

    client: paramiko.SSHClient | None = None
    channel: paramiko.Channel | None = None
    reader_task: asyncio.Task[None] | None = None

    async def pump_ssh_output() -> None:
        assert channel is not None
        try:
            while not channel.closed and not ws.closed:
                if channel.recv_ready():
                    chunk = await asyncio.to_thread(channel.recv, 4096)
                    if not chunk:
                        break
                    text = chunk.decode("utf-8", errors="replace")
                    await ws.send_json({"type": "output", "data": text})
                else:
                    if channel.exit_status_ready():
                        break
                    await asyncio.sleep(0.03)
        except Exception as exc:
            if not ws.closed:
                await ws.send_json({"type": "error", "error": str(exc)})

    try:
        async for msg in ws:
            if msg.type != WSMsgType.TEXT:
                if msg.type in (WSMsgType.CLOSE, WSMsgType.ERROR):
                    break
                continue
            try:
                frame = json.loads(msg.data)
            except json.JSONDecodeError:
                await ws.send_json({"type": "error", "error": "Invalid JSON frame"})
                continue
            if not isinstance(frame, dict):
                await ws.send_json({"type": "error", "error": "JSON frame must be an object"})
                continue

            msg_type = frame.get("type")
            if msg_type == "connect":
                if reader_task is not None:
                    reader_task.cancel()
                    try:
                        await reader_task
                    except asyncio.CancelledError:
                        pass
                    reader_task = None
                if channel is not None:
                    channel.close()
                    channel = None
                if client is not None:
                    client.close()
                    client = None
                client = await asyncio.to_thread(open_ssh_client, frame)
                channel = await asyncio.to_thread(
                    client.invoke_shell, term="xterm", width=100, height=32
                )
                await ws.send_json({"type": "connected", "data": "SSH connected"})
                reader_task = asyncio.create_task(pump_ssh_output())
            elif msg_type == "input":
                if channel is None or channel.closed:
                    await ws.send_json({"type": "error", "error": "SSH session not ready"})
                    continue
                data = str(frame.get("data", ""))
                await asyncio.to_thread(channel.send, data)
            elif msg_type == "resize":
                if channel is not None and not channel.closed:
                    cols = max(20, int(frame.get("cols", 100)))
                    rows = max(10, int(frame.get("rows", 32)))
                    await asyncio.to_thread(channel.resize_pty, width=cols, height=rows)
            elif msg_type == "ping":
                await ws.send_json({"type": "pong"})
    except Exception as exc:
        if not ws.closed:
            await ws.send_json({"type": "error", "error": str(exc)})
    finally:
        if reader_task is not None:
            reader_task.cancel()
        if channel is not None:
            channel.close()
        if client is not None:
            client.close()
        await ws.close()
    return ws


def _format_mode(mode: int) -> str:
    prefix = "d" if stat.S_ISDIR(mode) else "-"
    perms = ""
    for shift in (6, 3, 0):
        bits = (mode >> shift) & 0o7
        perms += "r" if (bits & 4) else "-"
        perms += "w" if (bits & 2) else "-"
        perms += "x" if (bits & 1) else "-"
    return prefix + perms


class _SftpConnectionPool:
    """Short-lived thread-safe SFTP connection cache to avoid per-click SSH handshakes."""

    def __init__(self, ttl_sec: float = SFTP_CACHE_TTL_SEC) -> None:
        self._ttl_sec = ttl_sec
        self._lock = threading.Lock()
        self._entries: Dict[Tuple[str, int, str, str, str, str], Tuple[paramiko.SSHClient, paramiko.SFTPClient, float]] = {}

    @staticmethod
    def _make_key(payload: Dict[str, Any]) -> Tuple[str, int, str, str, str, str]:
        return (
            str(payload.get("host", "")).strip(),
            int(payload.get("port", 22)),
            str(payload.get("username", "root")).strip(),
            str(payload.get("authType", "password")).strip().lower(),
            str(payload.get("password", "")),
            str(payload.get("privateKey", "")).strip(),
        )

    def acquire(self, payload: Dict[str, Any]) -> Tuple[Tuple[str, int, str, str, str, str], paramiko.SSHClient, paramiko.SFTPClient]:
        key = self._make_key(payload)
        now = time.monotonic()
        with self._lock:
            self._evict_expired_locked(now)
            cached = self._entries.pop(key, None)
        if cached is not None:
            client, sftp, _ts = cached
            transport = client.get_transport()
            if transport is not None and transport.is_active():
                return key, client, sftp
            self._close_pair(client, sftp)
        client = open_ssh_client(payload)
        try:
            sftp = client.open_sftp()
        except Exception:
            client.close()
            raise
        return key, client, sftp

    def release(self, key: Tuple[str, int, str, str, str, str], client: paramiko.SSHClient, sftp: paramiko.SFTPClient) -> None:
        transport = client.get_transport()
        if transport is None or not transport.is_active():
            self._close_pair(client, sftp)
            return
        with self._lock:
            old = self._entries.pop(key, None)
            self._entries[key] = (client, sftp, time.monotonic())
        if old is not None:
            self._close_pair(old[0], old[1])

    def discard(self, client: paramiko.SSHClient, sftp: paramiko.SFTPClient) -> None:
        self._close_pair(client, sftp)

    def _evict_expired_locked(self, now: float) -> None:
        expired_keys = [k for k, (_, _, ts) in self._entries.items() if now - ts > self._ttl_sec]
        for k in expired_keys:
            client, sftp, _ = self._entries.pop(k)
            self._close_pair(client, sftp)

    @staticmethod
    def _close_pair(client: paramiko.SSHClient, sftp: paramiko.SFTPClient) -> None:
        try:
            sftp.close()
        except Exception:
            pass
        try:
            client.close()
        except Exception:
            pass


_sftp_pool = _SftpConnectionPool()


def _run_sftp_action(sftp: paramiko.SFTPClient, action: str, payload: Dict[str, Any]) -> Dict[str, Any]:
    path = str(payload.get("path", "/")).strip() or "/"
    if action == "list":
        entries: List[Dict[str, Any]] = []
        for attr in sftp.listdir_attr(path):
            full_path = posixpath.join(path, attr.filename)
            entries.append(
                {
                    "name": attr.filename,
                    "path": full_path,
                    "isDir": stat.S_ISDIR(attr.st_mode or 0),
                    "size": int(attr.st_size or 0),
                    "permissions": _format_mode(attr.st_mode or 0),
                    "modifiedAt": int((attr.st_mtime or 0) * 1000),
                }
            )
        entries.sort(key=lambda item: (not item["isDir"], item["name"].lower()))
        return {"ok": True, "data": entries}
    if action == "read":
        st = sftp.stat(path)
        if stat.S_ISDIR(st.st_mode or 0):
            return {"ok": False, "error": "Target is a directory"}
        if (st.st_size or 0) > MAX_TEXT_BYTES:
            return {"ok": False, "error": "File exceeds 200KB text preview limit"}
        with sftp.open(path, "rb") as fp:
            content = fp.read().decode("utf-8", errors="replace")
        return {"ok": True, "data": {"path": path, "content": content}}
    if action == "write":
        content = str(payload.get("content", ""))
        raw = content.encode("utf-8")
        if len(raw) > MAX_TEXT_BYTES:
            return {"ok": False, "error": "Content exceeds 200KB write limit"}
        with sftp.open(path, "wb") as fp:
            fp.write(raw)
        return {"ok": True, "data": {"path": path}}
    if action == "mkdir":
        sftp.mkdir(path)
        return {"ok": True, "data": {"path": path}}
    if action == "rename":
        new_path = str(payload.get("newPath", "")).strip()
        if not new_path:
            return {"ok": False, "error": "newPath is required"}
        sftp.rename(path, new_path)
        return {"ok": True, "data": {"path": new_path}}
    if action == "chmod":
        mode_str = str(payload.get("mode", "")).strip()
        if len(mode_str) != 3 or not all(c in "01234567" for c in mode_str):
            return {"ok": False, "error": "Invalid octal mode (expected e.g. 755)"}
        sftp.chmod(path, int(mode_str, 8))
        return {"ok": True, "data": {"path": path, "mode": mode_str}}
    if action == "delete":
        st = sftp.stat(path)
        if stat.S_ISDIR(st.st_mode or 0):
            if sftp.listdir(path):
                return {"ok": False, "error": "目录非空，请先删除目录内的文件或子目录"}
            sftp.rmdir(path)
        else:
            sftp.remove(path)
        return {"ok": True, "data": {"path": path}}
    return {"ok": False, "error": f"Unsupported action: {action}"}


def _sftp_op(action: str, payload: Dict[str, Any]) -> Dict[str, Any]:
    for attempt in range(2):
        key, client, sftp = _sftp_pool.acquire(payload)
        try:
            result = _run_sftp_action(sftp, action, payload)
        except (paramiko.SSHException, EOFError, ConnectionError):
            _sftp_pool.discard(client, sftp)
            if attempt == 0:
                continue
            raise
        except Exception:
            _sftp_pool.release(key, client, sftp)
            raise
        _sftp_pool.release(key, client, sftp)
        return result
    raise RuntimeError("SFTP operation failed after retry")


async def handle_sftp(request: web.Request) -> web.Response:
    if not _check_rate_limit(request):
        return web.json_response({"ok": False, "error": "Too many requests"}, status=429)
    if not check_token(request):
        return web.json_response({"ok": False, "error": "Unauthorized"}, status=401)
    action = request.match_info["action"]
    try:
        payload = await request.json()
        result = await asyncio.to_thread(_sftp_op, action, payload)
        status = 200 if result.get("ok") else 400
        return web.json_response(result, status=status)
    except ValueError as exc:
        return web.json_response({"ok": False, "error": str(exc)}, status=400)
    except paramiko.SSHException as exc:
        return web.json_response({"ok": False, "error": f"SSH security/protocol error: {exc}"}, status=403)
    except Exception as exc:
        return web.json_response({"ok": False, "error": str(exc)}, status=500)


def create_app() -> web.Application:
    app = web.Application()
    app.router.add_get("/health", handle_health)
    app.router.add_get("/ws/ssh", handle_ws_ssh)
    app.router.add_post("/api/sftp/{action}", handle_sftp)
    return app


def _build_ssl_context() -> ssl.SSLContext | None:
    if not SSL_CERT_PATH or not SSL_KEY_PATH:
        return None
    ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    ctx.minimum_version = ssl.TLSVersion.TLSv1_2
    ctx.load_cert_chain(certfile=SSL_CERT_PATH, keyfile=SSL_KEY_PATH)
    return ctx


if __name__ == "__main__":
    ssl_ctx = _build_ssl_context()
    scheme = "wss" if ssl_ctx is not None else "ws"
    print(f"[OpsPocket ssh-bridge] listening on {scheme}://{BRIDGE_HOST}:{BRIDGE_PORT}")
    if _TOKEN_IS_EPHEMERAL:
        print(f"[OpsPocket ssh-bridge] GENERATED ephemeral BRIDGE_TOKEN={BRIDGE_TOKEN}")
    if ssl_ctx is None and BRIDGE_HOST != "127.0.0.1":
        print("[OpsPocket ssh-bridge] WARNING: Running plaintext ws://; configure BRIDGE_SSL_CERT/KEY for wss:// in non-local networks.")
    web.run_app(create_app(), host=BRIDGE_HOST, port=BRIDGE_PORT, ssl_context=ssl_ctx)
