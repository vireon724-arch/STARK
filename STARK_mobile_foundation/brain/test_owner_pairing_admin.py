"""Purpose-bound owner administration tests."""
import asyncio
import os
import tempfile
import unittest
from unittest.mock import patch

from mobile_pairing_aead import AES256GCMEnvelope
from owner_pairing_admin import OwnerPairingAdmin
from persistent_mobile_pairing import PersistentMobilePairingAuthority


class TestOnlyKeyStore:
    def __init__(self):
        self.active = "test-key-1"
        self.keys = {"test-key-1": b"T" * 32}
        self.counter = 1

    def active_key_id(self):
        return self.active

    def get_key(self, key_id):
        return self.keys.get(key_id)

    def rotate(self):
        self.counter += 1
        self.active = f"test-key-{self.counter}"
        self.keys[self.active] = bytes([self.counter]) * 32
        return self.active

    def activate(self, key_id):
        if key_id not in self.keys:
            raise RuntimeError("missing key")
        self.active = key_id

    def retire(self, key_id):
        if key_id == self.active:
            raise ValueError("cannot retire active key")
        self.keys.pop(key_id, None)


class OwnerPairingAdminTests(unittest.TestCase):
    OWNER_TOKEN = "owner-token-for-tests-only-0123456789"

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.path = os.path.join(self.tmp.name, "pairing.sqlite3")
        provider = AES256GCMEnvelope(TestOnlyKeyStore())
        self.authority = PersistentMobilePairingAuthority(
            self.path, encrypt=provider.encrypt, decrypt=provider.decrypt
        )
        self.audit_events = []
        self.admin = OwnerPairingAdmin(
            self.authority,
            self.OWNER_TOKEN,
            audit=lambda action, resource, outcome: self.audit_events.append(
                (action, resource, outcome)
            ),
        )

    def tearDown(self):
        self.authority.close()
        self.tmp.cleanup()

    def proof(self, nonce, action, resource):
        return OwnerPairingAdmin.make_proof(self.OWNER_TOKEN, nonce, action, resource)

    def test_ticket_creation_and_pending_list_require_fresh_owner_proof(self):
        nonce = self.admin.issue_challenge("ticket.create", "new")
        ticket = self.admin.create_ticket(nonce, self.proof(nonce, "ticket.create", "new"))
        self.assertTrue(ticket)

        self.authority.request_pairing(ticket, "STARK iPad", "ipad_admin_test")
        nonce = self.admin.issue_challenge("pairing.list", "pending")
        pending = self.admin.list_pending(
            nonce, self.proof(nonce, "pairing.list", "pending")
        )
        self.assertEqual(len(pending), 1)
        self.assertEqual(pending[0]["device_id"], "ipad_admin_test")

    def test_approval_is_bound_to_exact_request_and_device(self):
        ticket = self.authority.create_pairing_ticket()
        self.authority.request_pairing(ticket, "STARK iPad", "ipad_admin_test")
        request_id = self.authority.list_pending_pairings()[0]["request_id"]

        resource = request_id + ":ipad_admin_test"
        nonce = self.admin.issue_challenge("pairing.approve", resource)
        wrong_proof = self.proof(
            nonce, "pairing.approve", request_id + ":different_device"
        )
        with self.assertRaises(PermissionError):
            self.admin.approve(nonce, wrong_proof, request_id, "ipad_admin_test")

        # The mismatched attempt consumed its nonce; a fresh challenge is needed.
        nonce = self.admin.issue_challenge("pairing.approve", resource)
        self.admin.approve(
            nonce, self.proof(nonce, "pairing.approve", resource),
            request_id, "ipad_admin_test"
        )
        self.assertTrue(self.authority.is_device_active("ipad_admin_test"))

        with self.assertRaises(PermissionError):
            self.admin.approve(
                nonce, self.proof(nonce, "pairing.approve", resource),
                request_id, "ipad_admin_test"
            )

    def test_action_and_resource_binding_prevent_cross_operation_replay(self):
        nonce = self.admin.issue_challenge("pairing.list", "pending")
        proof = self.proof(nonce, "pairing.list", "pending")
        with self.assertRaises(PermissionError):
            self.admin.create_ticket(nonce, proof)
        with self.assertRaises(PermissionError):
            self.admin.list_pending(nonce, proof)

    def test_revoke_requires_purpose_bound_owner_proof(self):
        ticket = self.authority.create_pairing_ticket()
        self.authority.request_pairing(ticket, "STARK iPad", "ipad_admin_revoke")
        request_id = self.authority.list_pending_pairings()[0]["request_id"]
        resource = request_id + ":ipad_admin_revoke"
        nonce = self.admin.issue_challenge("pairing.approve", resource)
        self.admin.approve(
            nonce, self.proof(nonce, "pairing.approve", resource),
            request_id, "ipad_admin_revoke"
        )
        self.assertTrue(self.authority.is_device_active("ipad_admin_revoke"))

        nonce = self.admin.issue_challenge("device.revoke", "ipad_admin_revoke")
        asyncio.run(self.admin.revoke(
            nonce,
            self.proof(nonce, "device.revoke", "ipad_admin_revoke"),
            "ipad_admin_revoke",
        ))
        self.assertFalse(self.authority.is_device_active("ipad_admin_revoke"))

    def test_key_rotation_and_retirement_require_owner_proofs(self):
        self.authority.close()
        store = TestOnlyKeyStore()
        with patch("mobile_pairing_keystore.PlatformPairingKeyStore", return_value=store):
            authority = PersistentMobilePairingAuthority.from_platform_keystore(
                os.path.join(self.tmp.name, "production.sqlite3")
            )
            admin = OwnerPairingAdmin(authority, self.OWNER_TOKEN)
            nonce = admin.issue_challenge("key.rotate", "active")
            previous, active = admin.rotate_key(
                nonce, OwnerPairingAdmin.make_proof(
                    self.OWNER_TOKEN, nonce, "key.rotate", "active"
                )
            )
            self.assertEqual(previous, "test-key-1")
            self.assertEqual(active, "test-key-2")

            nonce = admin.issue_challenge("key.retire", previous)
            admin.retire_key(
                nonce,
                OwnerPairingAdmin.make_proof(
                    self.OWNER_TOKEN, nonce, "key.retire", previous
                ),
                previous,
            )
            self.assertIsNone(store.get_key(previous))
            authority.close()

    def test_audit_events_exclude_proofs_and_tickets(self):
        nonce = self.admin.issue_challenge("ticket.create", "new")
        ticket = self.admin.create_ticket(nonce, self.proof(nonce, "ticket.create", "new"))
        self.assertNotIn(ticket, repr(self.audit_events))
        self.assertTrue(self.audit_events)
        self.assertEqual(self.audit_events[-1], ("ticket.create", "new", "authorized"))


if __name__ == "__main__":
    unittest.main()
