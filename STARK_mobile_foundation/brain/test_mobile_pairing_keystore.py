"""Platform keystore adapter tests with a simulated Security.framework."""
import sys
import types
import unittest
from unittest.mock import patch

from mobile_pairing_keystore import PlatformPairingKeyStore


class FakeSecurity:
    kSecClass = "class"
    kSecClassGenericPassword = "generic-password"
    kSecAttrService = "service"
    kSecAttrAccount = "account"
    kSecReturnData = "return-data"
    kSecMatchLimit = "match-limit"
    kSecMatchLimitOne = "one"
    kSecValueData = "value-data"
    errSecSuccess = 0
    errSecItemNotFound = -25300
    errSecDuplicateItem = -25299

    def __init__(self):
        self.items = {}

    @staticmethod
    def _identity(query):
        return query["service"], query["account"]

    def SecItemCopyMatching(self, query, _):
        value = self.items.get(self._identity(query))
        return (self.errSecItemNotFound, None) if value is None else (self.errSecSuccess, value)

    def SecItemUpdate(self, query, attributes):
        identity = self._identity(query)
        if identity not in self.items:
            return self.errSecItemNotFound
        self.items[identity] = attributes[self.kSecValueData]
        return self.errSecSuccess

    def SecItemAdd(self, query, _):
        identity = self._identity(query)
        if identity in self.items:
            return self.errSecDuplicateItem
        self.items[identity] = query[self.kSecValueData]
        return self.errSecSuccess

    def SecItemDelete(self, query):
        identity = self._identity(query)
        if identity not in self.items:
            return self.errSecItemNotFound
        del self.items[identity]
        return self.errSecSuccess


class PlatformPairingKeyStoreTests(unittest.TestCase):
    def test_key_survives_store_recreation_and_rotation(self):
        security = FakeSecurity()
        with patch.dict(sys.modules, {"Security": security}), patch("sys.platform", "darwin"):
            first = PlatformPairingKeyStore("test.stark.pairing")
            old_id = first.active_key_id()
            old_key = first.get_key(old_id)
            self.assertEqual(len(old_key), 32)

            second = PlatformPairingKeyStore("test.stark.pairing")
            self.assertEqual(second.active_key_id(), old_id)
            self.assertEqual(second.get_key(old_id), old_key)

            new_id = second.rotate()
            self.assertNotEqual(new_id, old_id)
            self.assertEqual(second.get_key(old_id), old_key)
            self.assertEqual(len(second.get_key(new_id)), 32)

            with self.assertRaises(ValueError):
                second.retire(new_id)
            second.retire(old_id)
            self.assertIsNone(second.get_key(old_id))

    def test_unsupported_platform_fails_closed(self):
        with patch("sys.platform", "linux"):
            store = PlatformPairingKeyStore()
            with self.assertRaises(RuntimeError):
                store.active_key_id()


if __name__ == "__main__":
    unittest.main()
