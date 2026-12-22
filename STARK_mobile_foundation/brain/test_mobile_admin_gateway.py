"""Tests for the owner-authenticated admin WebSocket route."""
import json
import os
import tempfile
import unittest

from mobile_pairing_aead import AES256GCMEnvelope
from mobile_admin_gateway import MobileAdminGateway
from owner_pairing_admin import OwnerPairingAdmin
from persistent_mobile_pairing import PersistentMobilePairingAuthority


class TestOnlyKeyStore:
    def active_key_id(self):
        return "test-key"

    def get_key(self, key_id):
        return b"A" * 32 if key_id == "test-key" else None


class FakeWebSocket:
    def __init__(self, owner_token, *, wrong_proof=False):
        self.request = type("Request", (), {"path": "/v1/mobile-admin"})()
        self.remote_address = ("127.0.0.1", 23456)
        self.owner_token = owner_token
        self.wrong_proof = wrong_proof
        self.sent = []
        self.closed = None
        self.receives = 0

    async def recv(self):
        self.receives += 1
        if self.receives == 1:
            return json.dumps({
                "type": "admin.start",
                "data": {"action": "ticket.create"},
            })
        challenge = self.sent[-1]["data"]
        proof = OwnerPairingAdmin.make_proof(
            self.owner_token,
            challenge["nonce"],
            challenge["action"],
            challenge["resource_id"],
        )
        if self.wrong_proof:
            proof = "0" * 64
        return json.dumps({
            "type": "admin.proof",
            "data": {
                "nonce": challenge["nonce"],
                "action": challenge["action"],
                "resource_id": challenge["resource_id"],
                "proof": proof,
            },
        })

    async def send(self, value):
        self.sent.append(json.loads(value))

    async def close(self, code, reason):
        self.closed = (code, reason)


class MobileAdminGatewayTests(unittest.IsolatedAsyncioTestCase):
    OWNER_TOKEN = "owner-token-for-tests-only-0123456789"

    async def asyncSetUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        provider = AES256GCMEnvelope(TestOnlyKeyStore())
        self.authority = PersistentMobilePairingAuthority(
            os.path.join(self.tmp.name, "pairing.sqlite3"),
            encrypt=provider.encrypt,
            decrypt=provider.decrypt,
        )
        self.admin = OwnerPairingAdmin(self.authority, self.OWNER_TOKEN)
        self.gateway = MobileAdminGateway(self.admin)

    async def asyncTearDown(self):
        self.authority.close()
        self.tmp.cleanup()

    async def test_valid_owner_proof_creates_ticket(self):
        websocket = FakeWebSocket(self.OWNER_TOKEN)
        await self.gateway(websocket)
        self.assertIsNone(websocket.closed)
        self.assertEqual(websocket.sent[-1]["type"], "admin.result")
        self.assertTrue(websocket.sent[-1]["data"]["ok"])
        self.assertTrue(websocket.sent[-1]["data"]["result"]["ticket"])

    async def test_remote_plaintext_transport_is_rejected(self):
        websocket = FakeWebSocket(self.OWNER_TOKEN)
        websocket.remote_address = ("192.0.2.10", 34567)
        await self.gateway(websocket)
        self.assertEqual(websocket.closed, (1008, "secure transport required"))
        self.assertEqual(websocket.sent, [])

    async def test_invalid_owner_proof_is_denied_without_result(self):
        websocket = FakeWebSocket(self.OWNER_TOKEN, wrong_proof=True)
        await self.gateway(websocket)
        self.assertEqual(websocket.closed, (1008, "owner administration rejected"))
        self.assertEqual(len(websocket.sent), 1)
        self.assertEqual(websocket.sent[0]["type"], "admin.challenge")


if __name__ == "__main__":
    unittest.main()
