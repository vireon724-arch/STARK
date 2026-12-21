"""SQLite-backed mobile pairing authority with OS-backed AES-256-GCM AEAD.

The database never stores plaintext device credentials. Production construction
uses the platform Keychain/Credential Manager adapter; injected callbacks remain
available for isolated tests only.
"""
from __future__ import annotations

import hashlib
import os
import re
import secrets
import sqlite3
import threading
import time
from typing import Callable

from mobile_device_auth import verify_mobile_device_proof
from host_file_security import secure_private_path

_TICKET_RE = re.compile(r"^[A-Za-z0-9_-]{40,64}$")
_DEVICE_RE = re.compile(r"^[A-Za-z0-9_-]{1,128}$")
_NAME_RE = re.compile(r"^[^\x00-\x1f\x7f]{1,64}$")
_NONCE_RE = re.compile(r"^[A-Za-z0-9]{32,128}$")
_SESSION_RE = re.compile(r"^[A-Za-z0-9_-]{1,128}$")
_ADMIN_ACTION_RE = re.compile(r"^[a-z][a-z0-9_.-]{1,63}$")
_ADMIN_RESOURCE_RE = re.compile(r"^[A-Za-z0-9_.:-]{1,256}$")
_APPROVED_REDEMPTION_TTL_SECONDS = 300.0


class PersistentPairingError(ValueError):
    """Invalid pairing transition or unavailable credential."""


class PersistentMobilePairingAuthority:
    """Transactional SQLite registry; encryption key remains outside SQLite.

    encrypt(plaintext, associated_data) and decrypt(ciphertext, associated_data)
    MUST be a reviewed AEAD implementation with unique nonces and key versioning.
    The associated data binds each ciphertext to its device ID and schema version.
    """

    def __init__(
        self,
        database_path: str,
        *,
        encrypt: Callable[[bytes, bytes], bytes],
        decrypt: Callable[[bytes, bytes], bytes],
        ticket_ttl_seconds: float = 60.0,
        challenge_ttl_seconds: float = 30.0,
        clock: Callable[[], float] = time.time,
        random_bytes: Callable[[int], bytes] = secrets.token_bytes,
    ):
        if not callable(encrypt) or not callable(decrypt):
            raise ValueError("an external authenticated-encryption provider is required")
        if not (1.0 <= ticket_ttl_seconds <= 300.0):
            raise ValueError("pairing ticket TTL must be between 1 and 300 seconds")
        if not (1.0 <= challenge_ttl_seconds <= 120.0):
            raise ValueError("challenge TTL must be between 1 and 120 seconds")
        self._encrypt, self._decrypt = encrypt, decrypt
        self._platform_key_store = None
        self._aead_provider = None
        self._ticket_ttl, self._challenge_ttl = ticket_ttl_seconds, challenge_ttl_seconds
        self._clock, self._random_bytes = clock, random_bytes
        self._lock = threading.RLock()
        if database_path != ":memory:":
            if os.path.exists(database_path):
                secure_private_path(database_path)
            for suffix in ("-wal", "-shm"):
                sidecar = database_path + suffix
                if os.path.exists(sidecar):
                    secure_private_path(sidecar)
        self._db = sqlite3.connect(database_path, timeout=10, check_same_thread=False, isolation_level=None)
        if database_path != ":memory:":
            try:
                secure_private_path(database_path)
            except Exception:
                self._db.close()
                raise
        self._db.row_factory = sqlite3.Row
        with self._lock:
            self._db.execute("PRAGMA foreign_keys=ON")
            self._db.execute("PRAGMA journal_mode=WAL")
            if database_path != ":memory:":
                try:
                    for suffix in ("-wal", "-shm"):
                        sidecar = database_path + suffix
                        if os.path.exists(sidecar):
                            secure_private_path(sidecar)
                except Exception:
                    self._db.close()
                    raise
            self._db.execute("PRAGMA synchronous=FULL")
            self._db.execute("PRAGMA busy_timeout=10000")
            self._db.executescript("""
                CREATE TABLE IF NOT EXISTS pairing_tickets (
                    ticket_hash TEXT PRIMARY KEY,
                    expires_at REAL NOT NULL,
                    state TEXT NOT NULL CHECK(state IN ('issued','pending','approved','rejected','consumed')),
                    device_name TEXT,
                    device_id TEXT
                );
                CREATE TABLE IF NOT EXISTS mobile_devices (
                    device_id TEXT PRIMARY KEY,
                    credential_ciphertext BLOB NOT NULL,
                    revoked INTEGER NOT NULL DEFAULT 0 CHECK(revoked IN (0,1)),
                    created_at REAL NOT NULL
                );
                CREATE TABLE IF NOT EXISTS mobile_challenges (
                    device_id TEXT NOT NULL,
                    session_id TEXT NOT NULL,
                    nonce_hash TEXT NOT NULL,
                    expires_at REAL NOT NULL,
                    PRIMARY KEY(device_id, session_id, nonce_hash),
                    FOREIGN KEY(device_id) REFERENCES mobile_devices(device_id)
                );
                CREATE INDEX IF NOT EXISTS pairing_pending_expiry
                    ON pairing_tickets(state, expires_at);
                CREATE INDEX IF NOT EXISTS mobile_challenge_expiry
                    ON mobile_challenges(expires_at);
                CREATE TABLE IF NOT EXISTS owner_admin_challenges (
                    nonce_hash TEXT PRIMARY KEY,
                    action TEXT NOT NULL,
                    resource_id TEXT NOT NULL,
                    expires_at REAL NOT NULL
                );
                CREATE INDEX IF NOT EXISTS owner_admin_challenge_expiry
                    ON owner_admin_challenges(expires_at);
            """)

    @classmethod
    def from_platform_keystore(cls, database_path: str, **kwargs):
        """Create the production authority using AES-256-GCM and an OS keystore.

        The platform adapter fails closed when no supported OS keystore is
        available. Tests should continue injecting explicitly test-only
        encrypt/decrypt callbacks rather than calling this factory.
        """
        from mobile_pairing_aead import AES256GCMEnvelope
        from mobile_pairing_keystore import PlatformPairingKeyStore

        normalized_path = os.path.realpath(os.path.expanduser(database_path))
        service_suffix = hashlib.sha256(normalized_path.encode("utf-8")).hexdigest()[:16]
        key_store = PlatformPairingKeyStore(
            service="com.vireonlabs.stark.mobile-pairing." + service_suffix
        )
        provider = AES256GCMEnvelope(key_store)
        authority = cls(
            database_path,
            encrypt=provider.encrypt,
            decrypt=provider.decrypt,
            **kwargs,
        )
        authority._platform_key_store = key_store
        authority._aead_provider = provider
        return authority

    def rotate_encryption_key(self) -> tuple[str, str]:
        """Rotate the OS-keystore key and re-encrypt every active device credential."""
        if self._platform_key_store is None or self._aead_provider is None:
            raise PersistentPairingError("production OS key store is not configured")
        previous_key_id = self._platform_key_store.active_key_id()
        new_key_id = self._platform_key_store.rotate()
        with self._lock:
            try:
                self._db.execute("BEGIN IMMEDIATE")
                rows = self._db.execute(
                    "SELECT device_id,credential_ciphertext FROM mobile_devices WHERE revoked=0"
                ).fetchall()
                for row in rows:
                    device_id = row["device_id"]
                    plaintext = self._decrypt(
                        bytes(row["credential_ciphertext"]), self._aad(device_id)
                    )
                    if not isinstance(plaintext, bytes) or len(plaintext) != 32:
                        raise PersistentPairingError("credential decryption failed during key rotation")
                    ciphertext = self._encrypt(plaintext, self._aad(device_id))
                    if not isinstance(ciphertext, bytes) or len(ciphertext) < 16:
                        raise PersistentPairingError("credential encryption failed during key rotation")
                    self._db.execute(
                        "UPDATE mobile_devices SET credential_ciphertext=? WHERE device_id=? AND revoked=0",
                        (ciphertext, device_id),
                    )
                self._db.commit()
                return previous_key_id, new_key_id
            except Exception:
                self._db.rollback()
                # Restore the previous active key after a failed DB migration.
                # If cleanup fails, retain both keys rather than risk data loss.
                try:
                    self._platform_key_store.activate(previous_key_id)
                    self._platform_key_store.retire(new_key_id)
                except Exception:
                    pass
                raise

    def retire_encryption_key(self, key_id: str) -> None:
        """Retire a non-active key only after no active credential uses it."""
        if self._platform_key_store is None or self._aead_provider is None:
            raise PersistentPairingError("production OS key store is not configured")
        if not isinstance(key_id, str) or not key_id:
            raise PersistentPairingError("invalid pairing key identifier")
        with self._lock:
            if self._platform_key_store.get_key(key_id) is None:
                raise PersistentPairingError("pairing key is unavailable")
            if key_id == self._platform_key_store.active_key_id():
                raise PersistentPairingError("cannot retire the active pairing key")
            rows = self._db.execute(
                "SELECT device_id,credential_ciphertext FROM mobile_devices WHERE revoked=0"
            ).fetchall()
            for row in rows:
                envelope = bytes(row["credential_ciphertext"])
                stored_key_id = self._aead_provider.key_id_from_envelope(envelope)
                if stored_key_id == key_id:
                    raise PersistentPairingError("pairing key is still used by an active device")
                plaintext = self._decrypt(envelope, self._aad(row["device_id"]))
                if not isinstance(plaintext, bytes) or len(plaintext) != 32:
                    raise PersistentPairingError("an active credential cannot be verified; key retirement refused")
            self._platform_key_store.retire(key_id)

    @staticmethod
    def _ticket_hash(ticket: str) -> str:
        if not isinstance(ticket, str) or not _TICKET_RE.fullmatch(ticket):
            raise PersistentPairingError("invalid pairing ticket")
        return hashlib.sha256(ticket.encode("ascii")).hexdigest()

    @staticmethod
    def _aad(device_id: str) -> bytes:
        return ("stark-mobile-device:v1:" + device_id).encode("ascii")

    def close(self) -> None:
        with self._lock:
            self._db.close()

    def create_pairing_ticket(self) -> str:
        ticket = secrets.token_urlsafe(32)
        digest = self._ticket_hash(ticket)
        with self._lock:
            self._db.execute(
                "INSERT INTO pairing_tickets(ticket_hash,expires_at,state) VALUES(?,?,'issued')",
                (digest, self._clock() + self._ticket_ttl),
            )
        return ticket

    def request_pairing(self, ticket: str, device_name: str, device_id: str) -> None:
        digest = self._ticket_hash(ticket)
        if not isinstance(device_name, str) or not _NAME_RE.fullmatch(device_name.strip()):
            raise PersistentPairingError("invalid device name")
        if not isinstance(device_id, str) or not _DEVICE_RE.fullmatch(device_id):
            raise PersistentPairingError("invalid device identifier")
        with self._lock:
            cur = self._db.execute(
                """UPDATE pairing_tickets SET state='pending',device_name=?,device_id=?
                   WHERE ticket_hash=? AND state='issued' AND expires_at>?""",
                (device_name.strip(), device_id, digest, self._clock()),
            )
            if cur.rowcount != 1:
                raise PersistentPairingError("ticket expired, unknown, or already used")

    def list_pending_pairings(self) -> list[dict[str, str]]:
        with self._lock:
            rows = self._db.execute(
                """SELECT ticket_hash AS request_id,device_name,device_id FROM pairing_tickets
                   WHERE state='pending' AND expires_at>? ORDER BY expires_at""",
                (self._clock(),),
            ).fetchall()
            return [{"request_id": row["request_id"],
                     "device_name": row["device_name"] or "Unknown device",
                     "device_id": row["device_id"]} for row in rows]

    def approve_pairing_request(self, request_id: str, device_id: str) -> None:
        if not isinstance(request_id, str) or not re.fullmatch(r"[0-9a-f]{64}", request_id):
            raise PersistentPairingError("invalid pairing request")
        if not isinstance(device_id, str) or not _DEVICE_RE.fullmatch(device_id):
            raise PersistentPairingError("invalid device identifier")
        credential = self._random_bytes(32)
        if not isinstance(credential, bytes) or len(credential) != 32:
            raise PersistentPairingError("secure credential generation failed")
        ciphertext = self._encrypt(credential, self._aad(device_id))
        if not isinstance(ciphertext, bytes) or len(ciphertext) < 16:
            raise PersistentPairingError("credential encryption failed")
        with self._lock:
            try:
                self._db.execute("BEGIN IMMEDIATE")
                row = self._db.execute(
                    """SELECT device_id FROM pairing_tickets
                       WHERE ticket_hash=? AND state='pending' AND expires_at>?""",
                    (request_id, self._clock()),
                ).fetchone()
                if row is None or row["device_id"] != device_id:
                    raise PersistentPairingError("pairing request is not pending, expired, or bound to this device")
                now = self._clock()
                existing = self._db.execute(
                    "SELECT revoked FROM mobile_devices WHERE device_id=?",
                    (device_id,),
                ).fetchone()
                if existing is not None and not existing["revoked"]:
                    raise PersistentPairingError("device is already paired")
                if existing is None:
                    self._db.execute(
                        "INSERT INTO mobile_devices(device_id,credential_ciphertext,created_at) VALUES(?,?,?)",
                        (device_id, ciphertext, now),
                    )
                else:
                    self._db.execute(
                        "UPDATE mobile_devices SET credential_ciphertext=?,revoked=0,created_at=? WHERE device_id=? AND revoked=1",
                        (ciphertext, now, device_id),
                    )
                self._db.execute(
                    "UPDATE pairing_tickets SET state='approved',device_id=?,expires_at=? WHERE ticket_hash=?",
                    (device_id, self._clock() + _APPROVED_REDEMPTION_TTL_SECONDS, request_id),
                )
                self._db.commit()
            except Exception:
                self._db.rollback()
                raise

    def take_approved_credential(
        self, ticket: str, *, expected_device_id: str | None = None
    ) -> tuple[str, bytes]:
        digest = self._ticket_hash(ticket)
        if expected_device_id is not None and (
            not isinstance(expected_device_id, str) or not _DEVICE_RE.fullmatch(expected_device_id)
        ):
            raise PersistentPairingError("invalid device identifier")
        with self._lock:
            try:
                self._db.execute("BEGIN IMMEDIATE")
                row = self._db.execute(
                    """SELECT device_id FROM pairing_tickets
                       WHERE ticket_hash=? AND state='approved' AND expires_at>?""",
                    (digest, self._clock()),
                ).fetchone()
                if row is None:
                    raise PersistentPairingError("approved credential is unavailable")
                device_id = row["device_id"]
                if expected_device_id is not None and device_id != expected_device_id:
                    raise PersistentPairingError("approved credential is unavailable")
                device = self._db.execute(
                    "SELECT credential_ciphertext FROM mobile_devices WHERE device_id=? AND revoked=0",
                    (device_id,),
                ).fetchone()
                if device is None:
                    raise PersistentPairingError("approved credential is unavailable")
                credential = self._decrypt(bytes(device["credential_ciphertext"]), self._aad(device_id))
                if not isinstance(credential, bytes) or len(credential) != 32:
                    raise PersistentPairingError("credential decryption failed")
                self._db.execute(
                    "UPDATE pairing_tickets SET state='consumed' WHERE ticket_hash=?",
                    (digest,),
                )
                self._db.commit()
                return device_id, credential
            except Exception:
                self._db.rollback()
                raise

    def reject_pairing_request(self, request_id: str) -> None:
        if not isinstance(request_id, str) or not re.fullmatch(r"[0-9a-f]{64}", request_id):
            raise PersistentPairingError("invalid pairing request")
        with self._lock:
            cur = self._db.execute(
                """UPDATE pairing_tickets SET state='rejected'
                   WHERE ticket_hash=? AND state='pending' AND expires_at>?""",
                (request_id, self._clock()),
            )
            if cur.rowcount != 1:
                raise PersistentPairingError("pairing request is not pending or has expired")

    def issue_challenge(self, device_id: str, session_id: str) -> str:
        if not isinstance(device_id, str) or not _DEVICE_RE.fullmatch(device_id):
            raise PersistentPairingError("invalid device identifier")
        if not isinstance(session_id, str) or not _SESSION_RE.fullmatch(session_id):
            raise PersistentPairingError("invalid session identifier")
        nonce_bytes = self._random_bytes(32)
        if not isinstance(nonce_bytes, bytes) or len(nonce_bytes) != 32:
            raise PersistentPairingError("secure challenge generation failed")
        nonce = nonce_bytes.hex()
        if not _NONCE_RE.fullmatch(nonce):
            raise PersistentPairingError("secure challenge generation failed")
        with self._lock:
            try:
                self._db.execute("BEGIN IMMEDIATE")
                self._db.execute(
                    "DELETE FROM mobile_challenges WHERE expires_at<=?",
                    (self._clock(),),
                )
                row = self._db.execute(
                    "SELECT 1 FROM mobile_devices WHERE device_id=? AND revoked=0",
                    (device_id,),
                ).fetchone()
                if row is None:
                    raise PersistentPairingError("device is unknown or revoked")
                self._db.execute(
                    """INSERT INTO mobile_challenges(device_id,session_id,nonce_hash,expires_at)
                       VALUES(?,?,?,?)""",
                    (device_id, session_id, hashlib.sha256(nonce.encode("ascii")).hexdigest(),
                     self._clock() + self._challenge_ttl),
                )
                self._db.commit()
                return nonce
            except Exception:
                self._db.rollback()
                raise

    def verify_challenge(self, device_id: str, session_id: str, nonce: str, proof: str) -> bool:
        if (
            not isinstance(device_id, str) or not _DEVICE_RE.fullmatch(device_id)
            or not isinstance(session_id, str) or not _SESSION_RE.fullmatch(session_id)
            or not isinstance(nonce, str) or not _NONCE_RE.fullmatch(nonce)
            or not isinstance(proof, str)
        ):
            return False
        nonce_hash = hashlib.sha256(nonce.encode("ascii")).hexdigest()
        with self._lock:
            try:
                self._db.execute("BEGIN IMMEDIATE")
                row = self._db.execute(
                    """SELECT c.expires_at,d.credential_ciphertext
                       FROM mobile_challenges c JOIN mobile_devices d USING(device_id)
                       WHERE c.device_id=? AND c.session_id=? AND c.nonce_hash=? AND d.revoked=0""",
                    (device_id, session_id, nonce_hash),
                ).fetchone()
                # Consume the challenge in the same transaction as checking
                # revocation and verifying the proof. This gives verification
                # and revocation a single serialized order: a proof cannot be
                # accepted after a concurrent revoke has committed.
                self._db.execute(
                    "DELETE FROM mobile_challenges WHERE device_id=? AND session_id=? AND nonce_hash=?",
                    (device_id, session_id, nonce_hash),
                )
                if row is None or self._clock() >= row["expires_at"]:
                    self._db.commit()
                    return False
                try:
                    credential = self._decrypt(
                        bytes(row["credential_ciphertext"]), self._aad(device_id)
                    )
                    valid = (
                        isinstance(credential, bytes)
                        and len(credential) == 32
                        and verify_mobile_device_proof(
                            credential, device_id, nonce, session_id, proof
                        )
                    )
                except Exception:
                    valid = False
                self._db.commit()
                return valid
            except Exception:
                self._db.rollback()
                return False

    def issue_owner_admin_challenge(
        self, action: str, resource_id: str, *, ttl_seconds: float = 30.0
    ) -> str:
        """Issue a short-lived, one-use nonce bound to one admin operation."""
        if (
            not isinstance(action, str) or not _ADMIN_ACTION_RE.fullmatch(action)
            or not isinstance(resource_id, str) or not _ADMIN_RESOURCE_RE.fullmatch(resource_id)
            or not isinstance(ttl_seconds, (int, float)) or not 1.0 <= ttl_seconds <= 60.0
        ):
            raise PersistentPairingError("invalid owner administration challenge")
        nonce_bytes = self._random_bytes(32)
        if not isinstance(nonce_bytes, bytes) or len(nonce_bytes) != 32:
            raise PersistentPairingError("secure owner challenge generation failed")
        nonce = nonce_bytes.hex()
        with self._lock:
            try:
                self._db.execute("BEGIN IMMEDIATE")
                now = self._clock()
                self._db.execute(
                    "DELETE FROM owner_admin_challenges WHERE expires_at<=?",
                    (now,),
                )
                self._db.execute(
                    "INSERT INTO owner_admin_challenges(nonce_hash,action,resource_id,expires_at) VALUES(?,?,?,?)",
                    (
                        hashlib.sha256(nonce.encode("ascii")).hexdigest(),
                        action,
                        resource_id,
                        now + float(ttl_seconds),
                    ),
                )
                self._db.commit()
            except Exception:
                self._db.rollback()
                raise
        return nonce

    def consume_owner_admin_challenge(self, nonce: str, action: str, resource_id: str) -> bool:
        """Consume an admin nonce once, even when its operation binding is wrong."""
        if (
            not isinstance(nonce, str) or not _NONCE_RE.fullmatch(nonce)
            or not isinstance(action, str) or not _ADMIN_ACTION_RE.fullmatch(action)
            or not isinstance(resource_id, str) or not _ADMIN_RESOURCE_RE.fullmatch(resource_id)
        ):
            return False
        digest = hashlib.sha256(nonce.encode("ascii")).hexdigest()
        with self._lock:
            try:
                self._db.execute("BEGIN IMMEDIATE")
                row = self._db.execute(
                    "SELECT action,resource_id,expires_at FROM owner_admin_challenges WHERE nonce_hash=?",
                    (digest,),
                ).fetchone()
                self._db.execute(
                    "DELETE FROM owner_admin_challenges WHERE nonce_hash=?",
                    (digest,),
                )
                self._db.commit()
                return bool(
                    row is not None
                    and self._clock() < row["expires_at"]
                    and row["action"] == action
                    and row["resource_id"] == resource_id
                )
            except Exception:
                self._db.rollback()
                return False

    def list_active_devices(self) -> list[dict[str, object]]:
        with self._lock:
            rows = self._db.execute(
                """
                SELECT d.device_id,d.created_at,
                    (SELECT p.device_name FROM pairing_tickets p
                     WHERE p.device_id=d.device_id AND p.state IN ('approved','consumed')
                     ORDER BY p.expires_at DESC LIMIT 1) AS device_name
                FROM mobile_devices d
                WHERE d.revoked=0
                ORDER BY d.created_at DESC
                """
            ).fetchall()
        return [
            {
                "device_id": row["device_id"],
                "device_name": row["device_name"] or "Paired device",
                "created_at": row["created_at"],
            }
            for row in rows
        ]

    def is_device_active(self, device_id: str) -> bool:
        with self._lock:
            return self._db.execute(
                "SELECT 1 FROM mobile_devices WHERE device_id=? AND revoked=0",
                (device_id,),
            ).fetchone() is not None

    def revoke_device(self, device_id: str) -> None:
        with self._lock:
            try:
                self._db.execute("BEGIN IMMEDIATE")
                cur = self._db.execute(
                    "UPDATE mobile_devices SET revoked=1,credential_ciphertext=? WHERE device_id=? AND revoked=0",
                    (b"", device_id),
                )
                if cur.rowcount != 1:
                    raise PersistentPairingError("unknown device")
                self._db.execute("DELETE FROM mobile_challenges WHERE device_id=?", (device_id,))
                self._db.commit()
            except Exception:
                self._db.rollback()
                raise
