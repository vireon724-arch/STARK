"""Tests for the AES-GCM envelope; the in-memory key store is test-only."""
import unittest

from mobile_pairing_aead import AES256GCMEnvelope, MobilePairingAEADError


class TestOnlyMemoryKeyStore:
    def __init__(self):
        self.active = "key-1"
        self.keys = {"key-1": bytes(range(32))}

    def active_key_id(self):
        return self.active

    def get_key(self, key_id):
        return self.keys.get(key_id)


class MobilePairingAEADTests(unittest.TestCase):
    def test_round_trip_and_device_associated_data(self):
        provider = AES256GCMEnvelope(TestOnlyMemoryKeyStore())
        plaintext = bytes(range(32, 64))
        envelope = provider.encrypt(plaintext, b"stark-mobile-device:v1:ipad_A")
        self.assertEqual(
            provider.decrypt(envelope, b"stark-mobile-device:v1:ipad_A"),
            plaintext,
        )
        with self.assertRaises(MobilePairingAEADError):
            provider.decrypt(envelope, b"stark-mobile-device:v1:ipad_B")

    def test_ciphertext_and_header_tampering_fail_closed(self):
        provider = AES256GCMEnvelope(TestOnlyMemoryKeyStore())
        envelope = provider.encrypt(b"credential", b"device-A")
        for index in (0, 4, 6, len(envelope) - 1):
            changed = bytearray(envelope)
            changed[index] ^= 1
            with self.subTest(index=index):
                with self.assertRaises(MobilePairingAEADError):
                    provider.decrypt(bytes(changed), b"device-A")

    def test_key_rotation_keeps_old_key_decrypt_only(self):
        store = TestOnlyMemoryKeyStore()
        provider = AES256GCMEnvelope(store)
        old = provider.encrypt(b"credential", b"device-A")
        store.keys["key-2"] = b"Z" * 32
        store.active = "key-2"
        new = provider.encrypt(b"credential-2", b"device-A")
        self.assertEqual(provider.decrypt(old, b"device-A"), b"credential")
        self.assertEqual(provider.decrypt(new, b"device-A"), b"credential-2")
        old_key_length = old[5]
        new_key_length = new[5]
        self.assertNotEqual(old[6:6 + old_key_length], new[6:6 + new_key_length])

    def test_each_encryption_uses_a_fresh_nonce(self):
        provider = AES256GCMEnvelope(TestOnlyMemoryKeyStore())
        first = provider.encrypt(b"credential", b"device-A")
        second = provider.encrypt(b"credential", b"device-A")
        first_nonce_start = 6 + first[5]
        second_nonce_start = 6 + second[5]
        self.assertNotEqual(
            first[first_nonce_start:first_nonce_start + 12],
            second[second_nonce_start:second_nonce_start + 12],
        )

    def test_invalid_associated_data_and_plaintext_are_rejected(self):
        provider = AES256GCMEnvelope(TestOnlyMemoryKeyStore())
        with self.assertRaises(MobilePairingAEADError):
            provider.encrypt(b"", b"device-A")
        with self.assertRaises(MobilePairingAEADError):
            provider.encrypt(b"credential", "device-A")

    def test_missing_key_fails_closed(self):
        store = TestOnlyMemoryKeyStore()
        provider = AES256GCMEnvelope(store)
        envelope = provider.encrypt(b"credential", b"device-A")
        del store.keys["key-1"]
        with self.assertRaises(MobilePairingAEADError):
            provider.decrypt(envelope, b"device-A")

    def test_malformed_envelopes_are_rejected(self):
        provider = AES256GCMEnvelope(TestOnlyMemoryKeyStore())
        for envelope in (b"", b"STAE", b"NOPE" + b"\\x01" * 40):
            with self.subTest(envelope=envelope):
                with self.assertRaises(MobilePairingAEADError):
                    provider.decrypt(envelope, b"device-A")


if __name__ == "__main__":
    unittest.main()
