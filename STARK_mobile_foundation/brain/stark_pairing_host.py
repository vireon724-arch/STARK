"""Opt-in host composition for STARK mobile pairing and administration.

The stock Freefall serve() entry point does not mount STARK routes. This
explicit wrapper composes the pinned Hub with the STARK mobile/admin routes.
Loopback is the default. Remote binding requires an explicit opt-in, a TLS
context, and a non-empty exact Origin allowlist.
"""
from __future__ import annotations

import asyncio
import ipaddress
import json
import os
import ssl
import sys
import threading
import time
from dataclasses import dataclass
from pathlib import Path
from typing import Any, Callable

from mobile_admin_gateway import MobileAdminGateway
from mobile_gateway import MobileGateway, make_websocket_router
from mobile_pairing_enrollment import MobilePairingEnrollmentGateway
from mobile_session_authorizer import MobileSessionAuthorizer
from owner_pairing_admin import OwnerPairingAdmin
from persistent_mobile_pairing import PersistentMobilePairingAuthority
from host_file_security import secure_private_path

_STARK_ORIGIN = "https://stark.local"


def _ensure_private_state_directory(path: Path) -> None:
    requested = path.expanduser()
    if requested.is_symlink():
        raise PermissionError("pairing state directory must not be a symlink")
    requested.mkdir(mode=0o700, parents=True, exist_ok=True)
    resolved = requested.resolve()
    home = Path.home().resolve()
    try:
        if os.path.commonpath((str(home), str(resolved))) != str(home):
            raise PermissionError("pairing state must remain under the current user profile")
    except ValueError as exc:
        raise PermissionError("invalid pairing state directory") from exc

    if os.name == "nt":
        secure_private_path(resolved, directory=True)
    if os.name == "posix":
        current = resolved
        while current != home:
            info = current.stat()
            if info.st_uid != os.getuid() or info.st_mode & 0o022:
                raise PermissionError("pairing state path must be user-owned and not group/world writable")
            if current == resolved and info.st_mode & 0o077:
                os.chmod(current, 0o700)
                info = current.stat()
                if info.st_mode & 0o077:
                    raise PermissionError("pairing state directory must be private")
            current = current.parent
        home_info = home.stat()
        if home_info.st_uid != os.getuid() or home_info.st_mode & 0o022:
            raise PermissionError("user home directory is not safe for pairing state")


class PairingDatabaseLock:
    """Prevent two host processes from sharing one pairing DB/key namespace."""

    def __init__(self, path: str):
        self.path = Path(path)
        self._fd: int | None = None

    def acquire(self) -> None:
        if self.path.is_symlink():
            raise PermissionError("pairing host lock must not be a symlink")
        flags = os.O_CREAT | os.O_RDWR
        if hasattr(os, "O_NOFOLLOW"):
            flags |= os.O_NOFOLLOW
        fd = os.open(self.path, flags, 0o600)
        try:
            secure_private_path(self.path)
            if os.name == "posix":
                import fcntl
                fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
                os.fchmod(fd, 0o600)
            elif os.name == "nt":
                import msvcrt
                if os.fstat(fd).st_size == 0:
                    os.write(fd, b"\0")
                os.lseek(fd, 0, os.SEEK_SET)
                msvcrt.locking(fd, msvcrt.LK_NBLCK, 1)
            else:
                raise RuntimeError("unsupported host locking platform")
        except Exception as exc:
            os.close(fd)
            raise RuntimeError("another STARK pairing host may already own this database") from exc
        self._fd = fd

    def close(self) -> None:
        if self._fd is None:
            return
        fd, self._fd = self._fd, None
        try:
            if os.name == "posix":
                import fcntl
                fcntl.flock(fd, fcntl.LOCK_UN)
            elif os.name == "nt":
                import msvcrt
                os.lseek(fd, 0, os.SEEK_SET)
                msvcrt.locking(fd, msvcrt.LK_UNLCK, 1)
        finally:
            os.close(fd)


class OwnerAdminAuditLog:
    """Append-only, private audit records containing no authentication secrets."""

    def __init__(self, path: str):
        self.path = Path(path)
        _ensure_private_state_directory(self.path.parent)
        self._lock = threading.Lock()

    def __call__(self, action: str, resource_id: str, outcome: str) -> None:
        record = json.dumps({
            "timestamp": time.time(),
            "action": action,
            "resource_id": resource_id,
            "outcome": outcome,
        }, separators=(",", ":")) + "\n"
        with self._lock:
            if self.path.exists():
                secure_private_path(self.path)
            if self.path.exists() and self.path.stat().st_size >= 1_048_576:
                for index in range(4, 0, -1):
                    source = self.path.with_name(self.path.name + f".{index}")
                    destination = self.path.with_name(self.path.name + f".{index + 1}")
                    if source.exists():
                        secure_private_path(source)
                    if destination.exists():
                        secure_private_path(destination)
                    if source.exists():
                        os.replace(source, destination)
                os.replace(self.path, self.path.with_name(self.path.name + ".1"))
            flags = os.O_WRONLY | os.O_APPEND | os.O_CREAT
            if hasattr(os, "O_NOFOLLOW"):
                flags |= os.O_NOFOLLOW
            fd = os.open(self.path, flags, 0o600)
            try:
                secure_private_path(self.path)
                if os.name == "posix":
                    os.fchmod(fd, 0o600)
                remaining = memoryview(record.encode("utf-8"))
                while remaining:
                    written = os.write(fd, remaining)
                    if written <= 0:
                        raise OSError("audit log write failed")
                    remaining = remaining[written:]
                os.fsync(fd)
            finally:
                os.close(fd)


@dataclass
class PairingComponents:
    authority: PersistentMobilePairingAuthority
    mobile_gateway: MobileGateway
    admin: OwnerPairingAdmin
    admin_gateway: MobileAdminGateway
    enrollment_gateway: MobilePairingEnrollmentGateway
    router: Callable[[Any], Any]


def build_pairing_components(
    hub: Any,
    authority: PersistentMobilePairingAuthority,
    owner_token: str,
    *,
    audit: Callable[[str, str, str], None] | None = None,
) -> PairingComponents:
    """Wire persistent authority, mobile Gateway, owner admin, and router."""
    if hub is None or authority is None:
        raise ValueError("host Hub and persistent pairing authority are required")
    if not isinstance(owner_token, str) or len(owner_token.encode("utf-8")) < 32:
        raise ValueError("a valid host owner token is required")
    authorizer = MobileSessionAuthorizer(authority)
    mobile_gateway = MobileGateway(hub, authorizer)
    admin = OwnerPairingAdmin(
        authority,
        owner_token,
        audit=audit,
        revoke_device=mobile_gateway.revoke_device,
    )
    admin_gateway = MobileAdminGateway(admin)
    enrollment_gateway = MobilePairingEnrollmentGateway(authority)
    router = make_websocket_router(
        hub, mobile_gateway, admin_gateway, enrollment_gateway
    )
    return PairingComponents(
        authority=authority,
        mobile_gateway=mobile_gateway,
        admin=admin,
        admin_gateway=admin_gateway,
        enrollment_gateway=enrollment_gateway,
        router=router,
    )


def make_server_ssl_context(certfile: str, keyfile: str) -> ssl.SSLContext:
    """Create a TLS 1.2+ server context; normal client cert validation remains required."""
    secure_private_path(keyfile)
    context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    context.minimum_version = ssl.TLSVersion.TLSv1_2
    context.options |= ssl.OP_NO_COMPRESSION
    context.load_cert_chain(certfile=certfile, keyfile=keyfile)
    return context


def _is_loopback_host(host: str) -> bool:
    normalized = host.strip("[]").lower()
    if normalized == "localhost" or normalized.endswith(".localhost"):
        return True
    try:
        return ipaddress.ip_address(normalized).is_loopback
    except ValueError:
        return False


async def serve_with_pairing(
    cfg: Any,
    *,
    database_path: str,
    host: str = "127.0.0.1",
    port: int = 8765,
    ssl_context: ssl.SSLContext | None = None,
    origins: list[str] | None = None,
    allow_remote: bool = False,
) -> None:
    """Run pinned Freefall Hub plus STARK routes; remote access is opt-in.

    A remote bind is rejected unless allow_remote=True, TLS is configured, and
    the caller supplies exact allowed Origins. The mobile/admin handlers also
    reject plaintext peers whose remote address is not loopback.
    """
    if not database_path or database_path == ":memory:":
        raise ValueError("a persistent pairing database path is required")
    if not isinstance(host, str) or not host or host != host.strip():
        raise ValueError("a valid non-empty listener host is required")
    if not isinstance(port, int) or isinstance(port, bool) or not 1 <= port <= 65535:
        raise ValueError("listener port must be an integer between 1 and 65535")
    loopback = _is_loopback_host(host)
    if not loopback and not allow_remote:
        raise ValueError("remote Gateway binding is disabled")
    if not loopback and (ssl_context is None or not origins):
        raise ValueError("remote Gateway requires TLS and an exact Origin allowlist")
    if not loopback and _STARK_ORIGIN not in origins:
        raise ValueError("remote Origin allowlist must include the STARK app origin")
    if origins is not None:
        from urllib.parse import urlsplit

        if not isinstance(origins, list) or not origins:
            raise ValueError("Origin allowlist must be a non-empty list")
        for origin in origins:
            if (
                not isinstance(origin, str)
                or not origin
                or len(origin) > 512
                or any(character.isspace() for character in origin)
                or origin == "*"
            ):
                raise ValueError("invalid exact Origin allowlist entry")
            try:
                parsed_origin = urlsplit(origin)
                # Force port parsing here so malformed/out-of-range ports fail
                # before the WebSocket listener is created.
                _ = parsed_origin.port
            except ValueError as exc:
                raise ValueError("invalid exact Origin allowlist entry") from exc
            expected_scheme = "https" if not loopback else parsed_origin.scheme
            if (
                parsed_origin.scheme not in ({"https"} if not loopback else {"https", "http"})
                or parsed_origin.hostname is None
                or parsed_origin.username is not None
                or parsed_origin.password is not None
                or parsed_origin.path != ""
                or parsed_origin.query
                or parsed_origin.fragment
                or origin != f"{parsed_origin.scheme}://{parsed_origin.netloc}"
                or parsed_origin.scheme != expected_scheme
            ):
                raise ValueError("Origin entries must be exact origins without paths or credentials")

    from freefall.server import Hub, _start_windows_control, socket_path, take_owner_token, ws_logger
    from websockets.asyncio.server import serve as listen

    owner_token = take_owner_token()
    if owner_token is None:
        raise RuntimeError("Freefall owner authentication is required for STARK pairing administration")
    hub = Hub(cfg, owner_token=owner_token)

    requested_db_path = Path(database_path).expanduser()
    if requested_db_path.is_symlink():
        raise PermissionError("pairing database must not be a symlink")
    _ensure_private_state_directory(requested_db_path.parent)
    db_path = requested_db_path.resolve()

    instance_lock = PairingDatabaseLock(str(db_path) + ".lock")
    instance_lock.acquire()
    authority = None
    try:
        authority = PersistentMobilePairingAuthority.from_platform_keystore(str(db_path))
        audit = OwnerAdminAuditLog(str(db_path.parent / "owner-admin-audit.jsonl"))
        components = build_pairing_components(hub, authority, owner_token, audit=audit)

        control_path = socket_path(port)
        allowed_origins = origins if not loopback else ([None, _STARK_ORIGIN] if origins is None else origins)
        async with listen(
            components.router,
            host,
            port,
            ssl=ssl_context,
            compression=None,
            max_size=8 << 20,
            max_queue=16,
            open_timeout=10,
            ping_interval=20,
            ping_timeout=20,
            close_timeout=5,
            origins=allowed_origins,
            logger=ws_logger(),
        ):
            control = None
            try:
                if sys.platform == "win32":
                    control = await _start_windows_control(hub, control_path)
                else:
                    control = await asyncio.start_unix_server(hub.control, control_path)
                async with control:
                    await asyncio.Future()
            finally:
                if control is not None:
                    await hub.cancel_control()
    finally:
        if authority is not None:
            authority.close()
        instance_lock.close()
