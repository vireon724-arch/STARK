"""Real Windows Credential Manager acceptance tests for STARK pairing keys.

These tests run only on Windows CI. They exercise the actual per-user
Credential Manager adapter rather than a mocked platform API.
"""
import sys
import unittest
import uuid

from mobile_pairing_aead import AES256GCMEnvelope, MobilePairingAEADError
from mobile_pairing_keystore import PlatformPairingKeyStore


@unittest.skipUnless(sys.platform == "win32", "requires Windows Credential Manager")
class WindowsPairingKeyStoreAcceptanceTests(unittest.TestCase):
    def setUp(self):
        self.service = "com.vireonlabs.stark.ci." + uuid.uuid4().hex
        self.store = PlatformPairingKeyStore(self.service)
        self.provider = AES256GCMEnvelope(self.store)

    def tearDown(self):
        active = self.store._read("active-key-id")
        if active:
            try:
                active_id = active.decode("ascii")
                self.store._delete("key-" + active_id)
            finally:
                self.store._delete("active-key-id")

    def test_real_credential_manager_persistence_rotation_and_retirement(self):
        first_id = self.store.active_key_id()
        first_key = self.store.get_key(first_id)
        self.assertEqual(len(first_key), 32)

        second_store = PlatformPairingKeyStore(self.service)
        self.assertEqual(second_store.active_key_id(), first_id)
        self.assertEqual(second_store.get_key(first_id), first_key)

        aad = b"stark/windows-keychain-acceptance/device-01"
        old_envelope = self.provider.encrypt(b"credential-v1", aad)
        second_id = self.store.rotate()
        self.assertNotEqual(second_id, first_id)
        self.assertEqual(self.provider.decrypt(old_envelope, aad), b"credential-v1")

        new_envelope = self.provider.encrypt(b"credential-v2", aad)
        self.assertEqual(self.provider.decrypt(new_envelope, aad), b"credential-v2")
        self.store.retire(first_id)
        self.assertIsNone(self.store.get_key(first_id))
        with self.assertRaises(MobilePairingAEADError):
            self.provider.decrypt(old_envelope, aad)

        self.assertEqual(self.provider.decrypt(new_envelope, aad), b"credential-v2")


if __name__ == "__main__":
    unittest.main()
