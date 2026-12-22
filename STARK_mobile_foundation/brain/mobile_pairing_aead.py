"""AES-256-GCM envelope provider for persistent mobile pairing.

This module supplies the AEAD implementation only. Production use requires an
OS-backed key-store adapter; this module intentionally has no file, environment,
SQLite, or bundled-key fallback. A key-store adapter must keep raw key material
inside the platform keystore boundary and return key bytes only to this process
when the crypto operation requires them.
"""
from __future__ import annotations

import os
import re
from typing import Protocol

from cryptography.exceptions import InvalidTag
from cryptography.hazmat.primitives.ciphers.aead import AESGCM

_MAGIC = b"STAE"
_VERSION = 1
_NONCE_BYTES = 12
_TAG_BYTES = 16
_MAX_KEY_ID_BYTES = 64
_KEY_ID_RE = re.compile(rb"^[A-Za-z0-9._-]{1,64}$")
_FIXED_HEADER_BYTES = len(_MAGIC) + 1 + 1 + _NONCE_BYTES


class MobilePairingKeyStore(Protocol):
    """Platform keystore boundary; implementations must fail closed."""

    def active_key_id(self) -> str:
        """Return the identifier of the currently active encryption key."""

    def get_key(self, key_id: str) -> bytes | None:
        """Return a 32-byte key for this ID, or None when unavailable."""


class MobilePairingAEADError(ValueError):
    """Malformed envelope, unavailable key, or authentication failure."""


class AES256GCMEnvelope:
    """Versioned AES-256-GCM envelope with per-record associated data.

    The key store owns key creation, persistence, access control, rotation and
    retirement. Older key IDs remain decrypt-only when the store retains them.
    """

    def __init__(self, key_store: MobilePairingKeyStore):
        if key_store is None:
            raise ValueError("an OS-backed pairing key store is required")
        self._key_store = key_store

    @staticmethod
    def _key_id_bytes(key_id: str) -> bytes:
        if not isinstance(key_id, str):
            raise MobilePairingAEADError("invalid pairing key identifier")
        try:
            encoded = key_id.encode("ascii")
        except UnicodeEncodeError as exc:
            raise MobilePairingAEADError("invalid pairing key identifier") from exc
        if not _KEY_ID_RE.fullmatch(encoded):
            raise MobilePairingAEADError("invalid pairing key identifier")
        return encoded

    @staticmethod
    def _aad(associated_data: bytes) -> bytes:
        if not isinstance(associated_data, bytes) or len(associated_data) > 4096:
            raise MobilePairingAEADError("invalid associated data")
        # The version and purpose are authenticated, not merely parsed.
        return b"STARK/mobile-pairing-credential/v1\x00" + associated_data

    def encrypt(self, plaintext: bytes, associated_data: bytes) -> bytes:
        if not isinstance(plaintext, bytes) or not plaintext or len(plaintext) > 4096:
            raise MobilePairingAEADError("invalid pairing credential plaintext")
        key_id = self._key_id_bytes(self._key_store.active_key_id())
        key = self._key_store.get_key(key_id.decode("ascii"))
        if not isinstance(key, bytes) or len(key) != 32:
            raise MobilePairingAEADError("active pairing key is unavailable")
        nonce = os.urandom(_NONCE_BYTES)
        ciphertext = AESGCM(key).encrypt(nonce, plaintext, self._aad(associated_data))
        return _MAGIC + bytes((_VERSION, len(key_id))) + key_id + nonce + ciphertext

    @staticmethod
    def key_id_from_envelope(envelope: bytes) -> str:
        if (
            not isinstance(envelope, bytes)
            or len(envelope) < _FIXED_HEADER_BYTES + 1 + _TAG_BYTES
            or envelope[:4] != _MAGIC
            or envelope[4] != _VERSION
        ):
            raise MobilePairingAEADError("invalid pairing credential envelope")
        key_id_length = envelope[5]
        key_id_end = 6 + key_id_length
        if (
            not 1 <= key_id_length <= _MAX_KEY_ID_BYTES
            or len(envelope) < key_id_end + _NONCE_BYTES + _TAG_BYTES
        ):
            raise MobilePairingAEADError("invalid pairing key identifier")
        key_id_bytes = envelope[6:key_id_end]
        if not _KEY_ID_RE.fullmatch(key_id_bytes):
            raise MobilePairingAEADError("invalid pairing key identifier")
        return key_id_bytes.decode("ascii")

    def decrypt(self, envelope: bytes, associated_data: bytes) -> bytes:
        if not isinstance(envelope, bytes) or len(envelope) < _FIXED_HEADER_BYTES + 1 + _TAG_BYTES:
            raise MobilePairingAEADError("invalid pairing credential envelope")
        if envelope[:4] != _MAGIC or envelope[4] != _VERSION:
            raise MobilePairingAEADError("unsupported pairing credential envelope")
        key_id_length = envelope[5]
        if not 1 <= key_id_length <= _MAX_KEY_ID_BYTES:
            raise MobilePairingAEADError("invalid pairing key identifier")
        key_id_end = 6 + key_id_length
        if len(envelope) < key_id_end + _NONCE_BYTES + _TAG_BYTES:
            raise MobilePairingAEADError("truncated pairing credential envelope")
        key_id_bytes = envelope[6:key_id_end]
        if not _KEY_ID_RE.fullmatch(key_id_bytes):
            raise MobilePairingAEADError("invalid pairing key identifier")
        key_id = key_id_bytes.decode("ascii")
        key = self._key_store.get_key(key_id)
        if not isinstance(key, bytes) or len(key) != 32:
            raise MobilePairingAEADError("pairing key is unavailable")
        nonce = envelope[key_id_end:key_id_end + _NONCE_BYTES]
        ciphertext = envelope[key_id_end + _NONCE_BYTES:]
        try:
            return AESGCM(key).decrypt(nonce, ciphertext, self._aad(associated_data))
        except (InvalidTag, ValueError) as exc:
            raise MobilePairingAEADError("pairing credential authentication failed") from exc
