"""Purpose-bound owner authorization for pairing administration.

The owner token is held only by the trusted host process. It is never returned
by this module or accepted from a mobile-device credential. Every operation
requires a fresh authority-issued nonce and an HMAC bound to the exact action
and resource identifier.
"""
from __future__ import annotations

import hashlib
import hmac
import inspect
import re
from typing import Callable

from persistent_mobile_pairing import PersistentMobilePairingAuthority

_HEX_PROOF_RE = re.compile(r"^[0-9a-f]{64}$")
_TOKEN_MIN_BYTES = 32
_ROLE = b"STARK owner pairing admin v1\n"


class OwnerPairingAdmin:
    """Owner-only operations over a persistent pairing authority."""

    def __init__(
        self,
        authority: PersistentMobilePairingAuthority,
        owner_token: str,
        *,
        audit: Callable[[str, str, str], None] | None = None,
        revoke_device: Callable[[str], object] | None = None,
    ):
        if not isinstance(owner_token, str):
            raise ValueError("a host owner token is required")
        token = owner_token.encode("utf-8")
        if len(token) < _TOKEN_MIN_BYTES or any(byte < 0x21 or byte > 0x7E for byte in token):
            raise ValueError("the host owner token is invalid")
        if authority is None:
            raise ValueError("a persistent pairing authority is required")
        self._authority = authority
        self._token = token
        self._audit = audit
        self._revoke_device = revoke_device or authority.revoke_device

    @staticmethod
    def _message(nonce: str, action: str, resource_id: str) -> bytes:
        # Each field is ASCII and regex-validated by the authority. Newlines
        # are forbidden, so this canonical representation is unambiguous.
        return _ROLE + nonce.encode("ascii") + b"\n" + action.encode("ascii") + b"\n" + resource_id.encode("ascii")

    @classmethod
    def make_proof(cls, owner_token: str, nonce: str, action: str, resource_id: str) -> str:
        """Client-side-compatible proof helper; callers must protect owner_token."""
        if not isinstance(owner_token, str):
            raise ValueError("invalid owner token")
        token = owner_token.encode("utf-8")
        if len(token) < _TOKEN_MIN_BYTES or any(byte < 0x21 or byte > 0x7E for byte in token):
            raise ValueError("invalid owner token")
        if not isinstance(nonce, str) or not re.fullmatch(r"[A-Za-z0-9]{32,128}", nonce):
            raise ValueError("invalid owner challenge")
        if not isinstance(action, str) or not re.fullmatch(r"[a-z][a-z0-9_.-]{1,63}", action):
            raise ValueError("invalid owner action")
        if not isinstance(resource_id, str) or not re.fullmatch(r"[A-Za-z0-9_.:-]{1,256}", resource_id):
            raise ValueError("invalid owner resource")
        return hmac.new(token, cls._message(nonce, action, resource_id), hashlib.sha256).hexdigest()

    def issue_challenge(self, action: str, resource_id: str) -> str:
        return self._authority.issue_owner_admin_challenge(action, resource_id)

    def _authorize(self, nonce: str, action: str, resource_id: str, proof: str) -> bool:
        # Consume the challenge before returning any operation result. A bad
        # proof or a mismatched action cannot leave a reusable nonce behind.
        bound = self._authority.consume_owner_admin_challenge(nonce, action, resource_id)
        if not bound or not isinstance(proof, str) or not _HEX_PROOF_RE.fullmatch(proof):
            self._record(action, resource_id, "denied")
            return False
        expected = hmac.new(
            self._token, self._message(nonce, action, resource_id), hashlib.sha256
        ).hexdigest()
        valid = hmac.compare_digest(expected, proof)
        self._record(action, resource_id, "authorized" if valid else "denied")
        return valid

    def _record(self, action: str, resource_id: str, outcome: str) -> None:
        if self._audit is not None:
            # Never pass tickets, credentials, proofs, or ciphertext to audit.
            self._audit(action, resource_id, outcome)

    def list_pending(self, nonce: str, proof: str) -> list[dict[str, str]]:
        action, resource_id = "pairing.list", "pending"
        if not self._authorize(nonce, action, resource_id, proof):
            raise PermissionError("owner authorization required")
        return self._authority.list_pending_pairings()

    def list_devices(self, nonce: str, proof: str) -> list[dict[str, object]]:
        action, resource_id = "device.list", "active"
        if not self._authorize(nonce, action, resource_id, proof):
            raise PermissionError("owner authorization required")
        return self._authority.list_active_devices()

    def create_ticket(self, nonce: str, proof: str) -> str:
        action, resource_id = "ticket.create", "new"
        if not self._authorize(nonce, action, resource_id, proof):
            raise PermissionError("owner authorization required")
        return self._authority.create_pairing_ticket()

    def approve(
        self, nonce: str, proof: str, request_id: str, device_id: str
    ) -> None:
        action, resource_id = "pairing.approve", request_id + ":" + device_id
        if not self._authorize(nonce, action, resource_id, proof):
            raise PermissionError("owner authorization required")
        self._authority.approve_pairing_request(request_id, device_id)

    def reject(self, nonce: str, proof: str, request_id: str) -> None:
        action, resource_id = "pairing.reject", request_id
        if not self._authorize(nonce, action, resource_id, proof):
            raise PermissionError("owner authorization required")
        self._authority.reject_pairing_request(request_id)

    async def revoke(self, nonce: str, proof: str, device_id: str) -> None:
        action, resource_id = "device.revoke", device_id
        if not self._authorize(nonce, action, resource_id, proof):
            raise PermissionError("owner authorization required")
        result = self._revoke_device(device_id)
        if inspect.isawaitable(result):
            await result

    def rotate_key(self, nonce: str, proof: str) -> tuple[str, str]:
        action, resource_id = "key.rotate", "active"
        if not self._authorize(nonce, action, resource_id, proof):
            raise PermissionError("owner authorization required")
        return self._authority.rotate_encryption_key()

    def retire_key(self, nonce: str, proof: str, key_id: str) -> None:
        action, resource_id = "key.retire", key_id
        if not self._authorize(nonce, action, resource_id, proof):
            raise PermissionError("owner authorization required")
        self._authority.retire_encryption_key(key_id)
