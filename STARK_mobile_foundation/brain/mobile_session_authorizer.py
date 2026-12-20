"""Transport-neutral mobile authorization boundary for STARK Brain integration.

This adapter deliberately does not import or mutate Freefall Hub/Session.
A future host integration must call it before constructing a mobile session,
then map the returned role/policy to a separate non-owner session type.
"""
from __future__ import annotations

from dataclasses import dataclass
from typing import Any

from mobile_device_auth import mobile_session_payload
from mobile_pairing_state import InMemoryMobilePairingAuthority


@dataclass(frozen=True)
class AuthorizedMobileSession:
    device_id: str
    role: str
    owner: bool
    owner_proof: None
    payload: dict[str, Any]


class MobileSessionAuthorizer:
    """Consume a fresh challenge and produce a least-privilege mobile session."""

    def __init__(self, authority: InMemoryMobilePairingAuthority):
        self._authority = authority

    def issue_challenge(self, device_id: str, session_id: str) -> str:
        return self._authority.issue_challenge(device_id, session_id)

    def is_device_active(self, device_id: str) -> bool:
        return self._authority.is_device_active(device_id)

    def revoke_device(self, device_id: str) -> None:
        self._authority.revoke_device(device_id)

    def authorize(
        self,
        *,
        device_id: str,
        session_id: str,
        nonce: str,
        proof: str,
        client_payload: dict[str, Any],
    ) -> AuthorizedMobileSession | None:
        if not self._authority.verify_challenge(
            device_id, session_id, nonce, proof
        ):
            return None
        return AuthorizedMobileSession(
            device_id=device_id,
            role="mobile_dry_run",
            owner=False,
            owner_proof=None,
            payload=mobile_session_payload(client_payload),
        )
