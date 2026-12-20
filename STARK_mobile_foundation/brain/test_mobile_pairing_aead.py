"""Tests for the AES-GCM envelope; the in-memory key store is test-only."""
import pytest

from mobile_pairing_aead import AES256GCMEnvelope, MobilePairingAEADError


class TestOnlyMemoryKeyStore:
    def __init__(self):
        self.active = "key-1"
        self.keys = {"key-1": bytes(range(32))}

    def active_key_id(self):
        return self.active

    def get_key(self, key_id):
        return self.keys.get(key_id)


def test_round_trip_and_device_associated_data():
    store = TestOnlyMemoryKeyStore()
    provider = AES256GCMEnvelope(store)
    plaintext = bytes(range(32, 64))
    envelope = provider.encrypt(plaintext, b"stark-mobile-device:v1:ipad_A")
    assert provider.decrypt(envelope, b"stark-mobile-device:v1:ipad_A") == plaintext
    with pytest.raises(MobilePairingAEADError):
        provider.decrypt(envelope, b"stark-mobile-device:v1:ipad_B")


def test_ciphertext_and_header_tampering_fail_closed():
    provider = AES256GCMEnvelope(TestOnlyMemoryKeyStore())
    envelope = provider.encrypt(b"credential", b"device-A")
    for index in (0, 4, 6, len(envelope) - 1):
        changed = bytearray(envelope)
        changed[index] ^= 1
        with pytest.raises(MobilePairingAEADError):
            provider.decrypt(bytes(changed), b"device-A")


def test_key_rotation_keeps_old_key_decrypt_only():
    store = TestOnlyMemoryKeyStore()
    provider = AES256GCMEnvelope(store)
    old = provider.encrypt(b"credential", b"device-A")
    store.keys["key-2"] = b"Z" * 32
    store.active = "key-2"
    new = provider.encrypt(b"credential-2", b"device-A")
    assert provider.decrypt(old, b"device-A") == b"credential"
    assert provider.decrypt(new, b"device-A") == b"credential-2"
    assert old[5:6] != new[5:6]


def test_missing_or_invalid_key_fails_closed():
    store = TestOnlyMemoryKeyStore()
    provider = AES256GCMEnvelope(store)
    envelope = provider.encrypt(b"credential", b"device-A")
    del store.keys["key-1"]
    with pytest.raises(MobilePairingAEADError):
        provider.decrypt(envelope, b"device-A")


def test_malformed_envelopes_are_rejected():
    provider = AES256GCMEnvelope(TestOnlyMemoryKeyStore())
    for envelope in (b"", b"STAE", b"NOPE" + b"\x01" * 40):
        with pytest.raises(MobilePairingAEADError):
            provider.decrypt(envelope, b"device-A")
