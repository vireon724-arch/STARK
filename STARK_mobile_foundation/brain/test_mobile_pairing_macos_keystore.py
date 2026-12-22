"""Real macOS login-Keychain acceptance test for the production pairing key store."""
import sys
import unittest
import uuid

from mobile_pairing_aead import AES256GCMEnvelope, MobilePairingAEADError
from mobile_pairing_keystore import PlatformPairingKeyStore


@unittest.skipUnless(sys.platform == "darwin", "requires macOS login Keychain")
class MacOSPairingKeyStoreAcceptanceTests(unittest.TestCase):
    def setUp(self):
        self.service = "com.vireonlabs.stark.ci." + uuid.uuid4().hex
        self.store = PlatformPairingKeyStore(self.service)
        self.key_ids = []

    def tearDown(self):
        for key_id in self.key_ids:
            self.store._delete("key-" + key_id)
        self.store._delete("active-key-id")

    def test_login_keychain_persistence_rotation_and_retirement(self):
        provider = AES256GCMEnvelope(self.store)
        first_id = self.store.active_key_id()
        self.key_ids.append(first_id)
        first_key = self.store.get_key(first_id)
        self.assertEqual(len(first_key), 32)

        second_store = PlatformPairingKeyStore(self.service)
        self.assertEqual(second_store.active_key_id(), first_id)
        self.assertEqual(second_store.get_key(first_id), first_key)

        old_envelope = provider.encrypt(b"credential-v1", b"device-aad")
        second_id = self.store.rotate()
        self.key_ids.append(second_id)
        self.assertNotEqual(second_id, first_id)
        new_envelope = provider.encrypt(b"credential-v2", b"device-aad")
        self.assertEqual(provider.decrypt(old_envelope, b"device-aad"), b"credential-v1")
        self.assertEqual(provider.decrypt(new_envelope, b"device-aad"), b"credential-v2")

        with self.assertRaises(ValueError):
            self.store.retire(second_id)
        self.store.retire(first_id)
        with self.assertRaises(MobilePairingAEADError):
            provider.decrypt(old_envelope, b"device-aad")
        self.assertEqual(provider.decrypt(new_envelope, b"device-aad"), b"credential-v2")


if __name__ == "__main__":
    unittest.main()
