"""STARK mobile-device authentication primitives.

This module is intentionally not wired into Freefall's Hub yet. It provides
role-separated proof verification and a server-side dry-run policy helper.
A production host must call these only after host-approved, single-use pairing,
and must add persistent device storage, revocation, challenge lifecycle,
gateway/TLS enforcement, and active-session teardown.
"""
from __future__ import annotations

import hashlib
import hmac
import re
from typing import Any

_ROLE_PREFIX = b"stark mobile device\n"
_DEVICE_ID = re.compile(r"^[A-Za-z0-9_-]{1,128}$")
_NONCE = re.compile(r"^[A-Za-z0-9]{32,128}$")
_SESSION_ID = re.compile(r"^[A-Za-z0-9_-]{1,128}$")
_MIN_CREDENTIAL_BYTES = 32


def _valid_identifier(value: object, pattern: re.Pattern[str]) -> bool:
    return isinstance(value, str) and pattern.fullmatch(value) is not None


def make_mobile_device_proof(
    credential: bytes, device_id: str, nonce: str, session_id: str
) -> str:
    """Create a proof bound to the mobile role, device, challenge, and session."""
    _validate_inputs(credential, device_id, nonce, session_id)
    message = (
        _ROLE_PREFIX
        + device_id.encode("ascii")
        + b"\n"
        + session_id.encode("ascii")
        + b"\n"
        + nonce.encode("ascii")
    )
    return hmac.new(credential, message, hashlib.sha256).hexdigest()


def verify_mobile_device_proof(
    credential: bytes,
    device_id: str,
    nonce: str,
    session_id: str,
    presented_proof: str,
) -> bool:
    """Constant-time verification; caller must enforce single-use challenge state."""
    try:
        expected = make_mobile_device_proof(credential, device_id, nonce, session_id)
    except (TypeError, ValueError, UnicodeError):
        return False
    if not isinstance(presented_proof, str) or len(presented_proof) != 64:
        return False
    if not re.fullmatch(r"[0-9a-f]{64}", presented_proof):
        return False
    return hmac.compare_digest(expected, presented_proof)


def mobile_session_payload(client_data: dict[str, Any]) -> dict[str, Any]:
    """Return server-enforced restrictions for an authenticated mobile session.

    The caller must authenticate the device before invoking this helper.
    No client-supplied field can loosen this policy.
    """
    if not isinstance(client_data, dict):
        raise TypeError("client session data must be a dictionary")
    data = dict(client_data)
    data.update(
        {
            "mode": "dry-run",
            "modes": ["dry-run"],
            "drive_consent": False,
            "confirmations": True,
            # Freefall interprets app capture without a target_app as capture
            # nothing. This avoids inheriting its default full-screen capture.
            "capture": "app",
            "capabilities": [],
            "app_notes": False,
        }
    )
    data.pop("target_app", None)
    # Mobile identity is never Freefall desktop-owner identity. Strip legacy
    # owner-auth fields so they cannot leak into a gateway/session payload.
    for key in ("owner_nonce", "owner_proof", "owner_token"):
        data.pop(key, None)
    return data


def _validate_inputs(
    credential: bytes, device_id: str, nonce: str, session_id: str
) -> None:
    if not isinstance(credential, bytes) or len(credential) < _MIN_CREDENTIAL_BYTES:
        raise ValueError("mobile credential must contain at least 256 bits")
    if not _valid_identifier(device_id, _DEVICE_ID):
        raise ValueError("invalid mobile device identifier")
    if not _valid_identifier(nonce, _NONCE):
        raise ValueError("invalid or insufficiently random challenge nonce")
    if not _valid_identifier(session_id, _SESSION_ID):
        raise ValueError("invalid session identifier")
