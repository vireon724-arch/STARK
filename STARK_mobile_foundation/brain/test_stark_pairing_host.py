"""End-to-end host router tests for owner approval and ticket redemption."""
import json
import os
import tempfile
import unittest
from types import SimpleNamespace

from mobile_pairing_aead import AES256GCMEnvelope
from mobile_gateway import _ActiveMobileSession
from owner_pairing_admin import OwnerPairingAdmin
from persistent_mobile_pairing import PersistentMobilePairingAuthority
from stark_pairing_host import PairingDatabaseLock, build_pairing_components


OWNER_TOKEN = "owner-token-for-host-integration-tests-0123456789"


class TestOnlyKeyStore:
    def active_key_id(self):
        return "host-test-key"

    def get_key(self, key_id):
        return b"H" * 32 if key_id == "host-test-key" else None


class FakeHub:
    async def websocket(self, websocket):
        await websocket.close(1008, "desktop route not used in this test")


class AdminWebSocket:
    def __init__(self, action, data):
        self.request = SimpleNamespace(path="/v1/mobile-admin")
        self.remote_address = ("127.0.0.1", 31000)
        self.action = action
        self.data = data
        self.sent = []
        self.closed = None
        self.read_count = 0

    async def recv(self):
        self.read_count += 1
        if self.read_count == 1:
            return json.dumps({"type": "admin.start", "data": self.data})
        challenge = self.sent[-1]["data"]
        proof = OwnerPairingAdmin.make_proof(
            OWNER_TOKEN,
            challenge["nonce"],
            challenge["action"],
            challenge["resource_id"],
        )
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


class EnrollmentWebSocket:
    def __init__(self, kind, data):
        self.request = SimpleNamespace(path="/v1/mobile-pairing")
        self.remote_address = ("127.0.0.1", 31000)
        self.incoming = [json.dumps({"type": kind, "data": data})]
        self.sent = []
        self.closed = None

    async def recv(self):
        return self.incoming.pop(0)

    async def send(self, value):
        self.sent.append(json.loads(value))

    async def close(self, code, reason):
        self.closed = (code, reason)


class StarkPairingHostTests(unittest.IsolatedAsyncioTestCase):
    async def asyncSetUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        provider = AES256GCMEnvelope(TestOnlyKeyStore())
        self.authority = PersistentMobilePairingAuthority(
            os.path.join(self.tmp.name, "pairing.sqlite3"),
            encrypt=provider.encrypt,
            decrypt=provider.decrypt,
        )
        self.components = build_pairing_components(
            FakeHub(), self.authority, OWNER_TOKEN
        )

    async def asyncTearDown(self):
        self.authority.close()
        self.tmp.cleanup()

    async def test_database_lock_prevents_two_host_instances(self):
        path = os.path.join(self.tmp.name, "pairing.lock")
        first = PairingDatabaseLock(path)
        second = PairingDatabaseLock(path)
        first.acquire()
        try:
            with self.assertRaises(RuntimeError):
                second.acquire()
        finally:
            first.close()
        second.acquire()
        second.close()

    async def test_remote_listener_requires_explicit_tls_and_exact_origin(self):
        from stark_pairing_host import serve_with_pairing

        with self.assertRaises(ValueError):
            await serve_with_pairing(
                object(), database_path=os.path.join(self.tmp.name, "remote.sqlite3"),
                host="192.0.2.20", allow_remote=False
            )
        with self.assertRaises(ValueError):
            await serve_with_pairing(
                object(), database_path=os.path.join(self.tmp.name, "remote.sqlite3"),
                host="192.0.2.20", allow_remote=True, origins=["https://stark.local"]
            )
        with self.assertRaises(ValueError):
            await serve_with_pairing(
                object(), database_path=os.path.join(self.tmp.name, "remote.sqlite3"),
                host="192.0.2.20", allow_remote=True,
                ssl_context=object(), origins=["https://untrusted.example"]
            )

    async def test_loopback_plaintext_is_the_only_default_listener_mode(self):
        from stark_pairing_host import _is_loopback_host

        self.assertTrue(_is_loopback_host("127.0.0.1"))
        self.assertTrue(_is_loopback_host("::1"))
        self.assertTrue(_is_loopback_host("localhost"))
        self.assertFalse(_is_loopback_host("192.0.2.20"))
        self.assertFalse(_is_loopback_host("stark.local"))

    async def test_owner_approval_and_one_time_enrollment_are_wired_end_to_end(self):
        ticket_socket = AdminWebSocket("ticket.create", {"action": "ticket.create"})
        await self.components.router(ticket_socket)
        ticket_result = ticket_socket.sent[-1]["data"]["result"]
        ticket = ticket_result["ticket"]
        self.assertTrue(ticket)

        device_id = "ipad_host_e2e"
        request_socket = EnrollmentWebSocket("pairing.request", {
            "ticket": ticket,
            "device_id": device_id,
            "device_name": "STARK iPad",
        })
        await self.components.router(request_socket)
        self.assertEqual(request_socket.sent[-1]["type"], "pairing.pending")

        list_socket = AdminWebSocket("pairing.list", {"action": "pairing.list"})
        await self.components.router(list_socket)
        pending = list_socket.sent[-1]["data"]["result"]["pending"]
        self.assertEqual(len(pending), 1)
        request_id = pending[0]["request_id"]

        approve_socket = AdminWebSocket("pairing.approve", {
            "action": "pairing.approve",
            "request_id": request_id,
            "device_id": device_id,
        })
        await self.components.router(approve_socket)
        self.assertTrue(approve_socket.sent[-1]["data"]["result"]["approved"])

        devices_socket = AdminWebSocket("device.list", {"action": "device.list"})
        await self.components.router(devices_socket)
        devices = devices_socket.sent[-1]["data"]["result"]["devices"]
        self.assertEqual(len(devices), 1)
        self.assertEqual(devices[0]["device_id"], device_id)

        redeem_socket = EnrollmentWebSocket("pairing.redeem", {
            "ticket": ticket,
            "device_id": device_id,
        })
        await self.components.router(redeem_socket)
        self.assertEqual(redeem_socket.sent[-1]["type"], "pairing.credential")
        self.assertEqual(redeem_socket.sent[-1]["data"]["device_id"], device_id)
        self.assertEqual(len(redeem_socket.sent[-1]["data"]["credential"]), 64)

        class ActiveSocket:
            def __init__(self):
                self.closed = None

            async def close(self, code, reason):
                self.closed = (code, reason)

        active_socket = ActiveSocket()
        self.components.mobile_gateway._active[device_id] = _ActiveMobileSession(
            device_id, active_socket, object()
        )
        revoke_socket = AdminWebSocket("device.revoke", {
            "action": "device.revoke",
            "device_id": device_id,
        })
        await self.components.router(revoke_socket)
        self.assertEqual(active_socket.closed, (1008, "mobile device revoked"))
        self.assertFalse(self.authority.is_device_active(device_id))
        devices_socket = AdminWebSocket("device.list", {"action": "device.list"})
        await self.components.router(devices_socket)
        self.assertEqual(devices_socket.sent[-1]["data"]["result"]["devices"], [])

        replay_socket = EnrollmentWebSocket("pairing.redeem", {
            "ticket": ticket,
            "device_id": device_id,
        })
        await self.components.router(replay_socket)
        self.assertEqual(replay_socket.sent[-1]["type"], "pairing.unavailable")

        new_ticket_socket = AdminWebSocket("ticket.create", {"action": "ticket.create"})
        await self.components.router(new_ticket_socket)
        new_ticket = new_ticket_socket.sent[-1]["data"]["result"]["ticket"]
        new_request = EnrollmentWebSocket("pairing.request", {
            "ticket": new_ticket,
            "device_id": device_id,
            "device_name": "STARK iPad",
        })
        await self.components.router(new_request)
        new_pending = self.authority.list_pending_pairings()[0]
        new_approve = AdminWebSocket("pairing.approve", {
            "action": "pairing.approve",
            "request_id": new_pending["request_id"],
            "device_id": device_id,
        })
        await self.components.router(new_approve)
        new_redeem = EnrollmentWebSocket("pairing.redeem", {
            "ticket": new_ticket,
            "device_id": device_id,
        })
        await self.components.router(new_redeem)
        self.assertEqual(new_redeem.sent[-1]["type"], "pairing.credential")
        self.assertTrue(self.authority.is_device_active(device_id))


if __name__ == "__main__":
    unittest.main()
