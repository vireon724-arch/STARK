"""Fail-closed mobile WebSocket adapter for the pinned Freefall Brain.

This is a host-side integration component, not a public listener. The embedding
host must provide a persistent, approved device authority and a TLS-terminating
WSS server with strict host/origin controls before exposing this handler.
"""
from __future__ import annotations

import asyncio
import json
import re
import ipaddress
import time
from collections import deque
from dataclasses import dataclass
from typing import Any, Callable

from mobile_session_authorizer import MobileSessionAuthorizer

_ROUTE = "/v1/mobile-session"
_MAX_HANDSHAKE_BYTES = 16 * 1024
_MAX_EVENT_BYTES = 16 * 1024
_MAX_TEXT_CHARS = 4000
_ID = re.compile(r"^[A-Za-z0-9_-]{1,128}$")


def _confidential_transport(websocket: Any) -> bool:
    """Allow direct TLS or loopback-only plaintext; deny remote plaintext."""
    transport = getattr(websocket, "transport", None)
    if transport is not None:
        try:
            if transport.get_extra_info("ssl_object") is not None:
                return True
        except Exception:
            return False
    remote = getattr(websocket, "remote_address", None)
    if isinstance(remote, tuple) and remote:
        try:
            return ipaddress.ip_address(remote[0]).is_loopback
        except ValueError:
            return False
    return False


@dataclass
class _ActiveMobileSession:
    device_id: str
    websocket: Any
    session: Any


class _ConnectionRateLimiter:
    def __init__(self, *, max_active_per_ip: int = 8, max_attempts_per_minute: int = 30):
        self._max_active = max_active_per_ip
        self._max_attempts = max_attempts_per_minute
        self._active: dict[str, int] = {}
        self._attempts: dict[str, deque[float]] = {}
        self._lock = asyncio.Lock()

    @staticmethod
    def _ip(websocket: Any) -> str | None:
        remote = getattr(websocket, "remote_address", None)
        if not isinstance(remote, tuple) or not remote:
            return None
        try:
            return str(ipaddress.ip_address(remote[0]))
        except ValueError:
            return None

    async def acquire(self, websocket: Any) -> str | None:
        ip = self._ip(websocket)
        if ip is None:
            return None
        now = time.monotonic()
        async with self._lock:
            if ip not in self._attempts and len(self._attempts) >= 1024:
                for old_ip, history in list(self._attempts.items()):
                    while history and now - history[0] >= 60.0:
                        history.popleft()
                    if not history and self._active.get(old_ip, 0) == 0:
                        self._attempts.pop(old_ip, None)
                    if len(self._attempts) < 1024:
                        break
                if len(self._attempts) >= 1024:
                    return None
            events = self._attempts.setdefault(ip, deque())
            while events and now - events[0] >= 60.0:
                events.popleft()
            if self._active.get(ip, 0) >= self._max_active or len(events) >= self._max_attempts:
                return None
            events.append(now)
            self._active[ip] = self._active.get(ip, 0) + 1
            return ip

    async def release(self, ip: str) -> None:
        async with self._lock:
            active = self._active.get(ip, 0)
            if active <= 1:
                self._active.pop(ip, None)
            else:
                self._active[ip] = active - 1


class MobileGateway:
    """Separate mobile-only route; never inserts mobile sessions into Hub.sessions."""

    def __init__(
        self,
        hub: Any,
        authorizer: MobileSessionAuthorizer,
        *,
        session_factory: Callable[..., Any] | None = None,
        max_active_sessions: int = 8,
    ) -> None:
        self._hub = hub
        self._authorizer = authorizer
        if not isinstance(max_active_sessions, int) or not 1 <= max_active_sessions <= 32:
            raise ValueError("mobile session limit must be between 1 and 32")
        self._session_factory = session_factory
        self._max_active_sessions = max_active_sessions
        self.mobile_sessions: set[Any] = set()
        self._active: dict[str, _ActiveMobileSession] = {}
        self._lock = asyncio.Lock()

    def _new_session(self, websocket: Any) -> Any:
        if self._session_factory is None:
            # Import the real pinned Freefall Session only when a connection is
            # authenticated; tests can inject a contract-compatible fake.
            from freefall.server.session import Session

            factory = Session
        else:
            factory = self._session_factory
        return factory(self._hub.cfg, websocket, task_ids=self._hub.task_ids)

    @staticmethod
    def _decode(raw: Any, limit: int) -> dict[str, Any]:
        if not isinstance(raw, str) or len(raw.encode("utf-8")) > limit:
            raise ValueError("invalid mobile message size or type")
        value = json.loads(raw)
        if not isinstance(value, dict) or not isinstance(value.get("data"), dict):
            raise ValueError("invalid mobile message envelope")
        if not isinstance(value.get("type"), str):
            raise ValueError("invalid mobile message type")
        return value

    @staticmethod
    async def _send(websocket: Any, kind: str, data: dict[str, Any]) -> None:
        await websocket.send(json.dumps({"type": kind, "data": data}, separators=(",", ":")))

    async def __call__(self, websocket: Any) -> None:
        if getattr(getattr(websocket, "request", None), "path", None) != _ROUTE:
            await websocket.close(1008, "mobile route only")
            return
        if not _confidential_transport(websocket):
            await websocket.close(1008, "secure transport required")
            return

        session = None
        device_id = None
        try:
            # Authentication is a separate three-message exchange. No
            # Freefall Session exists until the device proof is accepted.
            async with asyncio.timeout(10):
                start = self._decode(await websocket.recv(), _MAX_HANDSHAKE_BYTES)
                if start["type"] != "auth.start":
                    raise ValueError("authentication required")
                device_id = start["data"].get("device_id")
                session_id = start["data"].get("session_id")
                if not isinstance(device_id, str) or not _ID.fullmatch(device_id):
                    raise ValueError("invalid device identifier")
                if not isinstance(session_id, str) or not _ID.fullmatch(session_id):
                    raise ValueError("invalid session identifier")

                async with self._lock:
                    if device_id in self._active:
                        raise ValueError("device already has an active session")
                    if len(self._active) >= self._max_active_sessions:
                        raise ValueError("mobile session capacity reached")

                nonce = self._authorizer.issue_challenge(device_id, session_id)
                await self._send(websocket, "auth.challenge", {"session_id": session_id, "nonce": nonce})

                proof_event = self._decode(await websocket.recv(), _MAX_HANDSHAKE_BYTES)
                if proof_event["type"] != "auth.proof":
                    raise ValueError("authentication proof required")
                proof_data = proof_event["data"]
                if proof_data.get("nonce") != nonce or not isinstance(proof_data.get("proof"), str):
                    raise ValueError("invalid authentication proof")

                authorized = self._authorizer.authorize(
                    device_id=device_id,
                    session_id=session_id,
                    nonce=nonce,
                    proof=proof_data["proof"],
                    client_payload={},
                )
                if authorized is None or authorized.owner is not False or authorized.owner_proof is not None:
                    raise ValueError("mobile device authorization failed")

                create_event = self._decode(await websocket.recv(), _MAX_HANDSHAKE_BYTES)
                if create_event["type"] != "session.create":
                    raise ValueError("session.create required")

                async with self._lock:
                    if (
                        device_id in self._active
                        or len(self._active) >= self._max_active_sessions
                        or not self._authorizer.is_device_active(device_id)
                    ):
                        raise ValueError("device is no longer authorized or capacity is full")
                    session = self._new_session(websocket)
                    # Bind the Freefall session identifier to the challenge
                    # identifier. Never accept a client-provided owner proof.
                    session.id = session_id
                    session.owner = False
                    session.owner_proof = None
                    await session.create(authorized.payload)
                    active = _ActiveMobileSession(device_id, websocket, session)
                    self._active[device_id] = active
                    self.mobile_sessions.add(session)

            # Mobile clients may submit text only. In particular, binary
            # frames, screen/audio, state, computer results, capability
            # negotiation and arbitrary Freefall event types are rejected.
            while True:
                try:
                    async with asyncio.timeout(300):
                        raw = await websocket.recv()
                except StopAsyncIteration:
                    break
                if not isinstance(raw, str) or len(raw.encode("utf-8")) > _MAX_EVENT_BYTES:
                    await websocket.close(1008, "text-only mobile session")
                    break
                try:
                    event = json.loads(raw)
                except (ValueError, TypeError):
                    await websocket.close(1008, "invalid mobile event")
                    break
                if not isinstance(event, dict) or event.get("type") != "input.text.append":
                    await websocket.close(1008, "unsupported mobile event")
                    break
                data = event.get("data")
                text = data.get("text") if isinstance(data, dict) else None
                if not isinstance(text, str) or not text.strip() or len(text) > _MAX_TEXT_CHARS:
                    await websocket.close(1008, "invalid text input")
                    break
                # Rebuild the event from a tiny allowlist; never forward
                # client replay/spoken flags, owner fields, or other metadata.
                safe_event = json.dumps({
                    "type": "input.text.append",
                    "data": {"text": text, "replay": False, "spoken": False},
                })
                try:
                    await session.receive(safe_event)
                except asyncio.CancelledError:
                    raise
                except Exception:
                    await session.emit(
                        "error", code="bad_event",
                        message="Invalid event or busy mobile session",
                    )
        except asyncio.CancelledError:
            raise
        except Exception:
            # Do not disclose whether a device exists, is revoked, or supplied
            # a bad proof. Never log tickets, credentials, proofs, or payloads.
            try:
                await websocket.close(1008, "mobile authentication or session rejected")
            except Exception:
                pass
        finally:
            if session is not None:
                async with self._lock:
                    current = self._active.get(device_id)
                    if current is not None and current.session is session:
                        self._active.pop(device_id, None)
                    self.mobile_sessions.discard(session)
                try:
                    await session.close()
                except Exception:
                    pass

    async def revoke_device(self, device_id: str) -> None:
        """Revoke future auth and terminate this device's currently active socket."""
        # Update authorization and snapshot the socket while holding the lock,
        # but never await the network close handshake under the lock. The
        # handler's finally block needs this same lock to unregister its session.
        async with self._lock:
            self._authorizer.revoke_device(device_id)
            active = self._active.get(device_id)
        if active is not None:
            await active.websocket.close(1008, "mobile device revoked")



def make_websocket_router(
    hub: Any,
    gateway: MobileGateway | None = None,
    admin_gateway: Any | None = None,
    enrollment_gateway: Any | None = None,
) -> Callable[[Any], Any]:
    """Preserve desktop routing; mobile/admin routes are opt-in and fail closed."""
    limiter = _ConnectionRateLimiter()

    async def route(websocket: Any) -> None:
        path = getattr(getattr(websocket, "request", None), "path", None)
        # Preserve the upstream Freefall desktop route exactly: STARK's
        # mobile-specific connection quotas must not cap existing desktop
        # sessions or alter their reconnect behavior.
        if path == "/v1/session":
            await hub.websocket(websocket)
            return

        ip = await limiter.acquire(websocket)
        if ip is None:
            await websocket.close(1013, "connection rate limit")
            return
        try:
            if path == _ROUTE and gateway is not None:
                await gateway(websocket)
            elif path == "/v1/mobile-admin" and admin_gateway is not None:
                await admin_gateway(websocket)
            elif path == "/v1/mobile-pairing" and enrollment_gateway is not None:
                await enrollment_gateway(websocket)
            else:
                await websocket.close(1008, "route unavailable")
        finally:
            await limiter.release(ip)
    return route
