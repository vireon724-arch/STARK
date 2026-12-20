"""Integration tests for the production pairing authority factory."""
import contextlib
import os
import tempfile
import unittest
from unittest.mock import patch

from persistent_mobile_pairing import PersistentMobilePairingAuthority, PersistentPairingError


class TestOnlyKeyStore:
    def __init__(self):
        self.active = "key-1"
        self.keys = {"key-1": b"K" * 32}

    def active_key_id(self):
        return self.active

    def get_key(self, key_id):
        return self.keys.get(key_id)

    def rotate(self):
        new_id = "key-" + str(len(self.keys) + 1)
        self.keys[new_id] = bytes([len(self.keys) + 65]) * 32
        self.active = new_id
        return new_id

    def activate(self, key_id):
        if key_id not in self.keys:
            raise KeyError(key_id)
        self.active = key_id

    def retire(self, key_id):
        if key_id == self.active:
            raise ValueError("cannot retire active key")
        self.keys.pop(key_id, None)


class ProductionPairingFactoryTests(unittest.TestCase):
    def test_key_rotation_reencrypts_credentials_before_retirement(self):
        with tempfile.TemporaryDirectory() as directory, contextlib.ExitStack() as stack:
            path = os.path.join(directory, "pairing.sqlite3")
            store = TestOnlyKeyStore()
            with patch("mobile_pairing_keystore.PlatformPairingKeyStore", return_value=store):
                authority = PersistentMobilePairingAuthority.from_platform_keystore(path)
                stack.callback(authority.close)
                old_id = store.active_key_id()
                ticket = authority.create_pairing_ticket()
                authority.request_pairing(ticket, "STARK iPad", "ipad_rotation_test")
                request = authority.list_pending_pairings()[0]
                authority.approve_pairing_request(request["request_id"], "ipad_rotation_test")
                with self.assertRaises(PersistentPairingError):
                    authority.retire_encryption_key(old_id)

                previous_id, new_id = authority.rotate_encryption_key()
                self.assertEqual(previous_id, old_id)
                self.assertNotEqual(new_id, old_id)
                authority.retire_encryption_key(old_id)
                self.assertIsNone(store.get_key(old_id))

                device_id, credential = authority.take_approved_credential(
                    ticket, expected_device_id="ipad_rotation_test"
                )
                self.assertEqual(device_id, "ipad_rotation_test")
                self.assertEqual(len(credential), 32)

    def test_failed_key_rotation_restores_previous_active_key(self):
        with tempfile.TemporaryDirectory() as directory, contextlib.ExitStack() as stack:
            path = os.path.join(directory, "pairing.sqlite3")
            store = TestOnlyKeyStore()
            with patch("mobile_pairing_keystore.PlatformPairingKeyStore", return_value=store):
                authority = PersistentMobilePairingAuthority.from_platform_keystore(path)
                stack.callback(authority.close)
                old_id = store.active_key_id()
                ticket = authority.create_pairing_ticket()
                authority.request_pairing(ticket, "STARK iPad", "ipad_rotation_rollback")
                request = authority.list_pending_pairings()[0]
                authority.approve_pairing_request(request["request_id"], "ipad_rotation_rollback")

                original_encrypt = authority._encrypt
                authority._encrypt = lambda *_args: (_ for _ in ()).throw(RuntimeError("test failure"))
                with self.assertRaises(RuntimeError):
                    authority.rotate_encryption_key()
                authority._encrypt = original_encrypt

                self.assertEqual(store.active_key_id(), old_id)
                self.assertEqual(set(store.keys), {old_id})
                device_id, credential = authority.take_approved_credential(
                    ticket, expected_device_id="ipad_rotation_rollback"
                )
                self.assertEqual(device_id, "ipad_rotation_rollback")
                self.assertEqual(len(credential), 32)

    def test_factory_encrypts_credentials_with_aead_and_reopens_them(self):
        with tempfile.TemporaryDirectory() as directory, contextlib.ExitStack() as stack:
            path = os.path.join(directory, "pairing.sqlite3")
            store = TestOnlyKeyStore()
            with patch("mobile_pairing_keystore.PlatformPairingKeyStore", return_value=store):
                authority = PersistentMobilePairingAuthority.from_platform_keystore(path)
                stack.callback(authority.close)
                ticket = authority.create_pairing_ticket()
                authority.request_pairing(ticket, "STARK iPad", "ipad_factory_test")
                request = authority.list_pending_pairings()[0]
                authority.approve_pairing_request(request["request_id"], "ipad_factory_test")
                device_id, credential = authority.take_approved_credential(ticket)
                self.assertEqual(device_id, "ipad_factory_test")
                self.assertEqual(len(credential), 32)

                with open(path, "rb") as database:
                    stored = database.read()
                self.assertNotIn(credential, stored)

                reopened = PersistentMobilePairingAuthority.from_platform_keystore(path)
                stack.callback(reopened.close)
                self.assertTrue(reopened.is_device_active(device_id))


if __name__ == "__main__":
    unittest.main()
