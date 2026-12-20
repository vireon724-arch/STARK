"""OS-backed key storage for STARK mobile-pairing AEAD.

macOS: login Keychain through the Security framework.
Windows: per-user Windows Credential Manager (DPAPI-protected by Windows).
Other platforms fail closed. No key is written to an application file, SQLite,
environment variable, or repository.
"""
from __future__ import annotations

import base64
import secrets
import sys
import threading

_KEY_ID_PREFIX = "stark-pairing-"
_ACTIVE_ACCOUNT = "active-key-id"
_KEY_ACCOUNT_PREFIX = "key-"


class PlatformPairingKeyStore:
    """Small OS-keystore adapter implementing MobilePairingKeyStore.

    Keep one instance in the host process. Key creation/rotation is serialized
    within that process. Multiple independent host processes must not share the
    same service namespace; the Freefall host is expected to have one Hub owner.
    """

    def __init__(self, service: str = "com.vireonlabs.stark.mobile-pairing"):
        if not isinstance(service, str) or not service or len(service) > 128:
            raise ValueError("invalid pairing key-store service")
        self._service = service
        self._lock = threading.RLock()

    def _read(self, account: str) -> bytes | None:
        if sys.platform == "darwin":
            import Security

            query = {
                Security.kSecClass: Security.kSecClassGenericPassword,
                Security.kSecAttrService: self._service,
                Security.kSecAttrAccount: account,
                Security.kSecReturnData: True,
                Security.kSecMatchLimit: Security.kSecMatchLimitOne,
            }
            status, result = Security.SecItemCopyMatching(query, None)
            if status == Security.errSecItemNotFound:
                return None
            if status != Security.errSecSuccess:
                raise RuntimeError(f"macOS Keychain read failed (OSStatus {status})")
            return bytes(result)

        if sys.platform == "win32":
            import win32cred

            try:
                item = win32cred.CredRead(
                    self._target(account), win32cred.CRED_TYPE_GENERIC, 0
                )
            except Exception as exc:
                # ERROR_NOT_FOUND is 1168. Do not mask other OS errors.
                code = getattr(exc, "winerror", None)
                if code is None and getattr(exc, "args", None):
                    code = exc.args[0] if isinstance(exc.args[0], int) else None
                if code == 1168:
                    return None
                raise RuntimeError("Windows Credential Manager read failed") from exc
            value = item.get("CredentialBlob")
            if value is None:
                return None
            try:
                # pywin32 versions may expose generic CredentialBlob as a
                # Unicode string or as the UTF-16LE byte representation.
                # CredentialBlob is written as base64 ASCII text below so
                # arbitrary key bytes never cross the Win32 string boundary.
                if isinstance(value, str):
                    encoded = value.encode("ascii", errors="strict")
                elif isinstance(value, (bytes, bytearray, memoryview)):
                    raw = bytes(value)
                    if not raw:
                        raise ValueError("empty credential blob")
                    try:
                        encoded = raw.decode("utf-16-le", errors="strict").encode("ascii")
                    except UnicodeDecodeError:
                        encoded = raw.decode("ascii", errors="strict").encode("ascii")
                else:
                    raise ValueError("unsupported credential blob type")
                decoded = base64.b64decode(encoded, validate=True)
            except (UnicodeDecodeError, UnicodeEncodeError, ValueError) as exc:
                raise RuntimeError("Windows Credential Manager returned an invalid blob") from exc
            return decoded

        raise RuntimeError("no supported secure OS key store on this platform")

    def _write(self, account: str, value: bytes) -> None:
        if not isinstance(value, bytes) or not value or len(value) > 4096:
            raise ValueError("invalid key-store value")

        if sys.platform == "darwin":
            import Security

            query = {
                Security.kSecClass: Security.kSecClassGenericPassword,
                Security.kSecAttrService: self._service,
                Security.kSecAttrAccount: account,
            }
            attributes = {Security.kSecValueData: value}
            status = Security.SecItemUpdate(query, attributes)
            # PyObjC exposes some Security.framework APIs with their out
            # parameters as a tuple: (OSStatus, result). Normalize before
            # comparing so a successful update is not treated as a failure.
            if isinstance(status, tuple):
                status = status[0]
            if status == Security.errSecItemNotFound:
                insertion = dict(query)
                insertion.update(attributes)
                status = Security.SecItemAdd(insertion, None)
                if isinstance(status, tuple):
                    status = status[0]
            if status != Security.errSecSuccess:
                raise RuntimeError(f"macOS Keychain write failed (OSStatus {status})")
            return

        if sys.platform == "win32":
            import win32cred

            try:
                blob_text = base64.b64encode(value).decode("ascii")
                win32cred.CredWrite(
                    {
                        "Type": win32cred.CRED_TYPE_GENERIC,
                        "TargetName": self._target(account),
                        "CredentialBlob": blob_text,
                        "Persist": win32cred.CRED_PERSIST_LOCAL_MACHINE,
                        "UserName": "STARK mobile pairing",
                    },
                    0,
                )
            except Exception as exc:
                raise RuntimeError("Windows Credential Manager write failed") from exc
            return

        raise RuntimeError("no supported secure OS key store on this platform")

    def _delete(self, account: str) -> None:
        if sys.platform == "darwin":
            import Security

            query = {
                Security.kSecClass: Security.kSecClassGenericPassword,
                Security.kSecAttrService: self._service,
                Security.kSecAttrAccount: account,
            }
            status = Security.SecItemDelete(query)
            if status not in (Security.errSecSuccess, Security.errSecItemNotFound):
                raise RuntimeError(f"macOS Keychain delete failed (OSStatus {status})")
            return

        if sys.platform == "win32":
            import win32cred

            try:
                win32cred.CredDelete(self._target(account), win32cred.CRED_TYPE_GENERIC, 0)
            except Exception as exc:
                code = getattr(exc, "winerror", None)
                if code is None and getattr(exc, "args", None):
                    code = exc.args[0] if isinstance(exc.args[0], int) else None
                if code != 1168:
                    raise RuntimeError("Windows Credential Manager delete failed") from exc
            return

        raise RuntimeError("no supported secure OS key store on this platform")

    def _target(self, account: str) -> str:
        return self._service + "/" + account

    def active_key_id(self) -> str:
        with self._lock:
            active = self._read(_ACTIVE_ACCOUNT)
            if active is not None:
                try:
                    key_id = active.decode("ascii")
                except UnicodeDecodeError as exc:
                    raise RuntimeError("invalid active pairing key metadata") from exc
                if not key_id.startswith(_KEY_ID_PREFIX) or len(key_id) > 64:
                    raise RuntimeError("invalid active pairing key metadata")
                if self.get_key(key_id) is None:
                    raise RuntimeError("active pairing key is missing")
                return key_id

            key_id = _KEY_ID_PREFIX + secrets.token_hex(12)
            self._write(_KEY_ACCOUNT_PREFIX + key_id, secrets.token_bytes(32))
            self._write(_ACTIVE_ACCOUNT, key_id.encode("ascii"))
            return key_id

    def get_key(self, key_id: str) -> bytes | None:
        if (
            not isinstance(key_id, str)
            or not key_id.startswith(_KEY_ID_PREFIX)
            or len(key_id) > 64
            or not key_id.isascii()
        ):
            return None
        value = self._read(_KEY_ACCOUNT_PREFIX + key_id)
        if value is None:
            return None
        if len(value) != 32:
            raise RuntimeError("stored pairing key has an invalid length")
        return value

    def rotate(self) -> str:
        """Create a new active key; retain older keys for decrypt-only use."""
        with self._lock:
            key_id = _KEY_ID_PREFIX + secrets.token_hex(12)
            self._write(_KEY_ACCOUNT_PREFIX + key_id, secrets.token_bytes(32))
            self._write(_ACTIVE_ACCOUNT, key_id.encode("ascii"))
            return key_id

    def activate(self, key_id: str) -> None:
        """Select an existing key as active without creating or changing key material."""
        if self.get_key(key_id) is None:
            raise RuntimeError("cannot activate an unavailable pairing key")
        with self._lock:
            self._write(_ACTIVE_ACCOUNT, key_id.encode("ascii"))

    def retire(self, key_id: str) -> None:
        """Delete a retired key only when it is not the active encryption key."""
        with self._lock:
            if key_id == self.active_key_id():
                raise ValueError("cannot retire the active pairing key")
            if self.get_key(key_id) is None:
                return
            self._delete(_KEY_ACCOUNT_PREFIX + key_id)
