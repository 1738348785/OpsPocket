"""Lightweight WebSocket-SSH and SFTP HTTP bridge for OpsPocket."""

import asyncio
import hmac
import io
import json
import os
import posixpath
import stat
import threading
import time
from typing import Any, Dict, List, Tuple

import paramiko
from aiohttp import WSMsgType, web

BRIDGE_TOKEN = os.environ.get("BRIDGE_TOKEN", "opspocket-dev-token")
BRIDGE_HOST = os.environ.get("BRIDGE_HOST", "0.0.0.0")
BRIDGE_PORT = int(os.environ.get("BRIDGE_PORT", "8765"))
MAX_TEXT_BYTES = 200 * 1024
SFTP_CACHE_TTL_SEC = 45.0


def check_token(request: web.Request) -> bool:
    """Validate X-Bridge-Token header or token query parameter."""
    if not BRIDGE_TOKEN.strip():
        return False
    token = request.headers.get("X-Bridge-Token") or request.query.get("token", "")
    return hmac.compare_digest(token, BRIDGE_TOKEN)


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

    client = paramiko.SSHClient()
    client.set_missing_host_key_policy(paramiko.AutoAddPolicy())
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
    if not check_token(request):
        return web.json_response({"ok": False, "error": "Unauthorized"}, status=401)
    return web.json_response({"ok": True, "service": "opspocket-ssh-bridge"})


async def handle_ws_ssh(request: web.Request) -> web.WebSocketResponse:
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
    if not check_token(request):
        return web.json_response({"ok": False, "error": "Unauthorized"}, status=401)
    action = request.match_info["action"]
    try:
        payload = await request.json()
        result = await asyncio.to_thread(_sftp_op, action, payload)
        status = 200 if result.get("ok") else 400
        return web.json_response(result, status=status)
    except Exception as exc:
        return web.json_response({"ok": False, "error": str(exc)}, status=500)


def create_app() -> web.Application:
    app = web.Application()
    app.router.add_get("/health", handle_health)
    app.router.add_get("/ws/ssh", handle_ws_ssh)
    app.router.add_post("/api/sftp/{action}", handle_sftp)
    return app


if __name__ == "__main__":
    print(f"[OpsPocket ssh-bridge] listening on ws://{BRIDGE_HOST}:{BRIDGE_PORT}")
    web.run_app(create_app(), host=BRIDGE_HOST, port=BRIDGE_PORT)
