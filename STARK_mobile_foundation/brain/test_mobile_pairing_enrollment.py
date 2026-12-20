"""Tests for secure pairing request and one-time redemption transport."""
import asyncio
import json
import os
import tempfile
import unittest
from types import SimpleNamespace

from mobile_pairing_aead import AES256GCMEnvelope
from mobile_pairing_enrollment import MobilePairingEnrollmentGateway
from persistent_mobile_pairing import PersistentMobilePairingAuthority


class TestOnlyKeyStore:
    def active_key_id(self):
        return "enrollment-test-key"

    def get_key(self, key_id):
        return b"E" * 32 if key_id == "enrollment-test-key" else None


class FakeWebSocket:
    def __init__(self, incoming, remote=("127.0.0.1", 12345)):
        self.request = SimpleNamespace(path="/v1/mobile-pairing")
        self.remote_address = remote
        self.incoming = list(incoming)
        self.sent = []
        self.closed = None

    async def recv(self):
        if not self.incoming:
            raise StopAsyncIteration
        return self.incoming.pop(0)

    async def send(self, value):
        self.sent.append(json.loads(value))

    async def close(self, code=1000, reason=""):
        self.closed = (code, reason)


def message(kind, data):
    return json.dumps({"type": kind, "data": data})


class MobilePairingEnrollmentTests(unittest.IsolatedAsyncioTestCase):
    async def asyncSetUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        provider = AES256GCMEnvelope(TestOnlyKeyStore())
        self.authority = PersistentMobilePairingAuthority(
            os.path.join(self.tmp.name, "pairing.sqlite3"),
            encrypt=provider.encrypt,
            decrypt=provider.decrypt,
        )
        self.gateway = MobilePairingEnrollmentGateway(self.authority)
        self.ticket = self.authority.create_pairing_ticket()

    async def asyncTearDown(self):
        self.authority.close()
        self.tmp.cleanup()

    async def test_request_approval_and_one_time_device_bound_redemption(self):
        device_id = "ipad_enroll_01"
        request = FakeWebSocket([message("pairing.request", {
            "ticket": self.ticket,
            "device_id": device_id,
            "device_name": "STARK iPad",
        })])
        await self.gateway(request)
        self.assertEqual(request.sent[0]["type"], "pairing.pending")

        pending = self.authority.list_pending_pairings()
        self.assertEqual(pending[0]["device_id"], device_id)
        self.authority.approve_pairing_request(pending[0]["request_id"], device_id)

        wrong = FakeWebSocket([message("pairing.redeem", {
            "ticket": self.ticket, "device_id": "ipad_wrong_02"
        })])
        await self.gateway(wrong)
        self.assertEqual(wrong.sent[0]["type"], "pairing.unavailable")

        redeem = FakeWebSocket([message("pairing.redeem", {
            "ticket": self.ticket, "device_id": device_id
        })])
        await self.gateway(redeem)
        self.assertEqual(redeem.sent[0]["type"], "pairing.credential")
        self.assertEqual(redeem.sent[0]["data"]["device_id"], device_id)
        self.assertEqual(len(redeem.sent[0]["data"]["credential"]), 64)

        replay = FakeWebSocket([message("pairing.redeem", {
            "ticket": self.ticket, "device_id": device_id
        })])
        await self.gateway(replay)
        self.assertEqual(replay.sent[0]["type"], "pairing.unavailable")

    async def test_remote_plaintext_enrollment_is_rejected(self):
        ws = FakeWebSocket([], remote=("192.0.2.10", 23456))
        await self.gateway(ws)
        self.assertEqual(ws.closed, (1008, "secure transport required"))
        self.assertEqual(ws.sent, [])


if __name__ == "__main__":
    unittest.main()
