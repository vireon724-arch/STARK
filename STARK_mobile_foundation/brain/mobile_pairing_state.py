"""In-memory reference state machine for STARK mobile pairing.

This is a testable prototype only. It is NOT a production credential store:
state is lost on restart, credentials are held in process memory, and active
session teardown/rate limiting/persistent transactions are not implemented.
Do not expose this class as a network endpoint or enable remote WSS with it.
"""
from __future__ import annotations

import hashlib
import re
import secrets
import threading
import time
from dataclasses import dataclass
from typing import Callable

from mobile_device_auth import make_mobile_device_proof, verify_mobile_device_proof

_TICKET_RE = re.compile(r"^[A-Za-z0-9_-]{40,64}$")
_DEVICE_RE = re.compile(r"^[A-Za-z0-9_-]{1,128}$")
_NAME_RE = re.compile(r"^[^\x00-\x1f\x7f]{1,64}$")
_NONCE_RE = re.compile(r"^[A-Za-z0-9]{32,128}$")
_SESSION_RE = re.compile(r"^[A-Za-z0-9_-]{1,128}$")


@dataclass
class _Ticket:
    expires_at: float
    state: str = "issued"
    device_name: str | None = None
    device_id: str | None = None


@dataclass
class _Device:
    credential: bytes
    revoked: bool = False


class PairingStateError(ValueError):
    """A pairing or authentication state transition was invalid."""


class InMemoryMobilePairingAuthority:
    """Single-process pairing state machine intended only for tests/prototyping.

    All state transitions are lock-protected. Pairing tickets are 256-bit
    random URL-safe values; only their SHA-256 digests are used as map keys.
    A ticket moves issued -> pending -> approved -> consumed exactly once.
    """

    def __init__(
        self,
        *,
        ticket_ttl_seconds: float = 60.0,
        challenge_ttl_seconds: float = 30.0,
        clock: Callable[[], float] = time.monotonic,
        random_bytes: Callable[[int], bytes] = secrets.token_bytes,
    ):
        if not (1.0 <= ticket_ttl_seconds <= 300.0):
            raise ValueError("pairing ticket TTL must be between 1 and 300 seconds")
        if not (1.0 <= challenge_ttl_seconds <= 120.0):
            raise ValueError("challenge TTL must be between 1 and 120 seconds")
        self._ticket_ttl = ticket_ttl_seconds
        self._challenge_ttl = challenge_ttl_seconds
        self._clock = clock
        self._random_bytes = random_bytes
        self._lock = threading.RLock()
        self._tickets: dict[str, _Ticket] = {}
        self._devices: dict[str, _Device] = {}
        self._challenges: dict[tuple[str, str, str], float] = {}

    @staticmethod
    def _ticket_key(ticket: str) -> str:
        if not isinstance(ticket, str) or not _TICKET_RE.fullmatch(ticket):
            raise PairingStateError("invalid pairing ticket")
        return hashlib.sha256(ticket.encode("ascii")).hexdigest()

    def create_pairing_ticket(self) -> str:
        ticket = secrets.token_urlsafe(32)
        key = self._ticket_key(ticket)
        with self._lock:
            self._tickets[key] = _Ticket(self._clock() + self._ticket_ttl)
        return ticket

    def request_pairing(self, ticket: str, device_name: str, device_id: str) -> None:
        key = self._ticket_key(ticket)
        if not isinstance(device_name, str) or not _NAME_RE.fullmatch(device_name.strip()):
            raise PairingStateError("invalid device name")
        if not isinstance(device_id, str) or not _DEVICE_RE.fullmatch(device_id):
            raise PairingStateError("invalid device identifier")
        with self._lock:
            record = self._tickets.get(key)
            if record is None or self._clock() >= record.expires_at or record.state != "issued":
                raise PairingStateError("ticket expired, unknown, or already used")
            record.device_name = device_name.strip()
            record.device_id = device_id
            record.state = "pending"

    def approve_pairing(self, ticket: str, device_id: str) -> None:
        key = self._ticket_key(ticket)
        if not isinstance(device_id, str) or not _DEVICE_RE.fullmatch(device_id):
            raise PairingStateError("invalid device identifier")
        with self._lock:
            record = self._tickets.get(key)
            if record is None or self._clock() >= record.expires_at or record.state != "pending":
                raise PairingStateError("pairing request is not pending or has expired")
            if record.device_id != device_id:
                raise PairingStateError("pairing request is bound to another device")
            if device_id in self._devices:
                raise PairingStateError("device identifier already exists")
            credential = self._random_bytes(32)
            if not isinstance(credential, bytes) or len(credential) != 32:
                raise PairingStateError("secure credential generation failed")
            self._devices[device_id] = _Device(credential=credential)
            record.device_id = device_id
            record.state = "approved"

    def take_approved_credential(self, ticket: str) -> tuple[str, bytes]:
        key = self._ticket_key(ticket)
        with self._lock:
            record = self._tickets.get(key)
            if record is None or self._clock() >= record.expires_at or record.state != "approved":
                raise PairingStateError("approved credential is unavailable")
            assert record.device_id is not None
            device = self._devices[record.device_id]
            record.state = "consumed"
            return record.device_id, device.credential

    def list_pending_pairings(self) -> list[dict[str, str]]:
        """Return safe host-UI summaries; never expose pairing tickets or credentials."""
        with self._lock:
            now = self._clock()
            pending = []
            for request_id, record in self._tickets.items():
                if record.state == "pending" and now < record.expires_at:
                    pending.append({
                        "request_id": request_id,
                        "device_name": record.device_name or "Unknown device",
                        "device_id": record.device_id or "",
                    })
            return pending

    def approve_pairing_request(self, request_id: str, device_id: str) -> None:
        """Host-side approval by opaque request ID; credential remains one-time retrievable."""
        if not isinstance(request_id, str) or not re.fullmatch(r"[0-9a-f]{64}", request_id):
            raise PairingStateError("invalid pairing request")
        if not isinstance(device_id, str) or not _DEVICE_RE.fullmatch(device_id):
            raise PairingStateError("invalid device identifier")
        with self._lock:
            record = self._tickets.get(request_id)
            if record is None or self._clock() >= record.expires_at or record.state != "pending":
                raise PairingStateError("pairing request is not pending or has expired")
            if record.device_id != device_id:
                raise PairingStateError("pairing request is bound to another device")
            if device_id in self._devices:
                raise PairingStateError("device identifier already exists")
            credential = self._random_bytes(32)
            if not isinstance(credential, bytes) or len(credential) != 32:
                raise PairingStateError("secure credential generation failed")
            self._devices[device_id] = _Device(credential=credential)
            record.device_id = device_id
            record.state = "approved"

    def reject_pairing_request(self, request_id: str) -> None:
        """Explicitly reject a pending request; no credential is created."""
        if not isinstance(request_id, str) or not re.fullmatch(r"[0-9a-f]{64}", request_id):
            raise PairingStateError("invalid pairing request")
        with self._lock:
            record = self._tickets.get(request_id)
            if record is None or self._clock() >= record.expires_at or record.state != "pending":
                raise PairingStateError("pairing request is not pending or has expired")
            record.state = "rejected"

    def issue_challenge(self, device_id: str, session_id: str) -> str:
        if not isinstance(device_id, str) or not _DEVICE_RE.fullmatch(device_id):
            raise PairingStateError("invalid device identifier")
        if not isinstance(session_id, str) or not _SESSION_RE.fullmatch(session_id):
            raise PairingStateError("invalid session identifier")
        with self._lock:
            device = self._devices.get(device_id)
            if device is None or device.revoked:
                raise PairingStateError("device is unknown or revoked")
            nonce = self._random_bytes(32).hex()
            if not _NONCE_RE.fullmatch(nonce):
                raise PairingStateError("secure challenge generation failed")
            self._challenges[(device_id, session_id, nonce)] = self._clock() + self._challenge_ttl
            return nonce

    def verify_challenge(
        self, device_id: str, session_id: str, nonce: str, presented_proof: str
    ) -> bool:
        key = (device_id, session_id, nonce)
        with self._lock:
            expires_at = self._challenges.pop(key, None)
            device = self._devices.get(device_id)
            if (
                expires_at is None
                or self._clock() >= expires_at
                or device is None
                or device.revoked
            ):
                return False
            return verify_mobile_device_proof(
                device.credential, device_id, nonce, session_id, presented_proof
            )

    def is_device_active(self, device_id: str) -> bool:
        """Return whether a known device is currently approved and not revoked."""
        with self._lock:
            device = self._devices.get(device_id)
            return device is not None and not device.revoked

    def revoke_device(self, device_id: str) -> None:
        with self._lock:
            device = self._devices.get(device_id)
            if device is None:
                raise PairingStateError("unknown device")
            device.revoked = True
            for key in [key for key in self._challenges if key[0] == device_id]:
                self._challenges.pop(key, None)

    def make_proof_for_test(self, device_id: str, nonce: str, session_id: str) -> str:
        """Test helper; production clients must create proofs on the device."""
        with self._lock:
            device = self._devices.get(device_id)
            if device is None or device.revoked:
                raise PairingStateError("device is unknown or revoked")
            return make_mobile_device_proof(device.credential, device_id, nonce, session_id)
