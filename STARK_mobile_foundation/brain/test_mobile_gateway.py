import asyncio
import json
import unittest
from types import SimpleNamespace

from mobile_pairing_state import InMemoryMobilePairingAuthority
from mobile_session_authorizer import MobileSessionAuthorizer
from mobile_gateway import MobileGateway


class FakeSession:
    def __init__(self, cfg, websocket, task_ids=None):
        self.cfg = cfg
        self.ws = websocket
        self.id = "generated"
        self.owner = True
        self.owner_proof = "must-be-cleared"
        self.created_payload = None
        self.received = []
        self.closed = False

    async def create(self, payload):
        self.created_payload = payload

    async def receive(self, raw):
        self.received.append(json.loads(raw))

    async def emit(self, kind, **data):
        pass

    async def close(self):
        self.closed = True


class FakeWebSocket:
    def __init__(self, incoming, on_challenge=None):
        self.request = SimpleNamespace(path="/v1/mobile-session")
        self.remote_address = ("127.0.0.1", 12345)
        self.incoming = list(incoming)
        self.on_challenge = on_challenge
        self.sent = []
        self.close_info = None

    async def recv(self):
        if not self.incoming:
            raise StopAsyncIteration
        return self.incoming.pop(0)

    async def send(self, value):
        event = json.loads(value)
        self.sent.append(event)
        if event.get("type") == "auth.challenge" and self.on_challenge is not None:
            self.incoming.extend(self.on_challenge(event["data"]))

    async def close(self, code=1000, reason=""):
        self.close_info = (code, reason)

    def __aiter__(self):
        async def iterator():
            while self.incoming:
                yield self.incoming.pop(0)
        return iterator()


def msg(kind, data):
    return json.dumps({"type": kind, "data": data})


class MobileGatewayTests(unittest.IsolatedAsyncioTestCase):
    def setUp(self):
        self.authority = InMemoryMobilePairingAuthority(
            random_bytes=lambda n: bytes(range(n))
        )
        ticket = self.authority.create_pairing_ticket()
        self.authority.request_pairing(ticket, "STARK iPad", "ipad_01")
        self.authority.approve_pairing(ticket, "ipad_01")
        self.device_id, self.credential = self.authority.take_approved_credential(ticket)
        self.hub = SimpleNamespace(cfg=object(), task_ids=lambda: 1, sessions=set())
        self.sessions = []

        def factory(*args, **kwargs):
            session = FakeSession(*args, **kwargs)
            self.sessions.append(session)
            return session

        self.gateway = MobileGateway(
            self.hub, MobileSessionAuthorizer(self.authority),
            session_factory=factory,
        )

    def proof_reply(self, session_id, *, valid=True, events=()):
        from mobile_device_auth import make_mobile_device_proof

        def respond(challenge):
            nonce = challenge["nonce"]
            proof = make_mobile_device_proof(
                self.credential, self.device_id, nonce, session_id
            )
            if not valid:
                proof = "0" * 64
            return [
                msg("auth.proof", {"nonce": nonce, "proof": proof}),
                msg("session.create", {
                    "owner_token": "must-not-forward",
                    "owner_proof": "must-not-forward",
                    "mode": "drive",
                    "capabilities": ["computer.input", "screen.capture"],
                    "arbitrary_admin_field": True,
                }),
                *events,
            ]

        return respond

    async def _connect(self, events):
        session_id = "session_01"
        ws = FakeWebSocket(
            [msg("auth.start", {"device_id": self.device_id, "session_id": session_id})],
            on_challenge=self.proof_reply(session_id, events=events),
        )
        await self.gateway(ws)
        return ws

    async def test_mobile_session_is_non_owner_and_separate_from_hub(self):
        ws = await self._connect([
            msg("input.text.append", {
                "text": "hello",
                "replay": True,
                "spoken": True,
                "owner_proof": "forged",
                "capability": "computer.input",
            })
        ])
        session = self.sessions[0]
        self.assertFalse(session.owner)
        self.assertIsNone(session.owner_proof)
        self.assertEqual(
            session.created_payload,
            {
                "mode": "dry-run",
                "modes": ["dry-run"],
                "drive_consent": False,
                "confirmations": True,
                "capture": "app",
                "capabilities": [],
                "app_notes": False,
            },
        )
        self.assertEqual(
            session.received,
            [{
                "type": "input.text.append",
                "data": {"text": "hello", "replay": False, "spoken": False},
            }],
        )
        self.assertNotIn(session, self.hub.sessions)
        self.assertNotIn(session, self.gateway.mobile_sessions)
        self.assertTrue(session.closed)
        self.assertIsNone(ws.close_info)

    async def test_remote_plaintext_transport_is_rejected(self):
        ws = FakeWebSocket([])
        ws.remote_address = ("192.0.2.10", 45678)
        await self.gateway(ws)
        self.assertEqual(ws.close_info, (1008, "secure transport required"))
        self.assertEqual(self.sessions, [])

    async def test_invalid_proof_never_constructs_a_freefall_session(self):
        session_id = "session_invalid"
        ws = FakeWebSocket(
            [msg("auth.start", {"device_id": self.device_id, "session_id": session_id})],
            on_challenge=self.proof_reply(session_id, valid=False),
        )
        await self.gateway(ws)
        self.assertEqual(self.sessions, [])
        self.assertEqual(ws.close_info[0], 1008)
        self.assertEqual(ws.close_info[1], "mobile authentication or session rejected")

    async def test_client_cannot_send_computer_or_screen_events(self):
        ws = await self._connect([msg("computer.commands", {"commands": []})])
        session = self.sessions[0]
        self.assertEqual(session.received, [])
        self.assertEqual(ws.close_info[0], 1008)
        self.assertTrue(session.closed)

    async def test_binary_frame_is_rejected(self):
        ws = await self._connect([b"screen-frame"])
        self.assertEqual(ws.close_info[0], 1008)
        self.assertEqual(self.sessions[0].received, [])

    async def test_router_preserves_desktop_route_and_denies_unconfigured_mobile(self):
        called = []

        async def desktop(ws):
            called.append("desktop")

        hub = SimpleNamespace(websocket=desktop)
        router = __import__("mobile_gateway").make_websocket_router(hub)
        desktop_ws = FakeWebSocket([])
        desktop_ws.request.path = "/v1/session"
        await router(desktop_ws)
        self.assertEqual(called, ["desktop"])
        mobile_ws = FakeWebSocket([])
        await router(mobile_ws)
        self.assertEqual(mobile_ws.close_info[0], 1008)

    async def test_router_does_not_apply_mobile_limits_to_desktop_sessions(self):
        calls = []

        async def desktop(ws):
            calls.append(ws)

        hub = SimpleNamespace(websocket=desktop)
        router = __import__("mobile_gateway").make_websocket_router(hub)
        for _ in range(40):
            ws = FakeWebSocket([])
            ws.request.path = "/v1/session"
            await router(ws)
            self.assertIsNone(ws.close_info)
        self.assertEqual(len(calls), 40)

    async def test_router_rate_limits_repeated_connections_per_ip(self):
        hub = SimpleNamespace(websocket=lambda ws: None)
        router = __import__("mobile_gateway").make_websocket_router(hub)
        for _ in range(30):
            ws = FakeWebSocket([])
            ws.request.path = "/not-supported"
            await router(ws)
            self.assertEqual(ws.close_info[0], 1008)
        limited = FakeWebSocket([])
        limited.request.path = "/not-supported"
        await router(limited)
        self.assertEqual(limited.close_info, (1013, "connection rate limit"))

    async def test_revocation_closes_active_socket(self):
        session_id = "session_01"
        entered = asyncio.Event()
        release = asyncio.Event()

        class HeldWebSocket(FakeWebSocket):
            async def recv(self):
                if self.incoming:
                    return self.incoming.pop(0)
                entered.set()
                await release.wait()
                raise StopAsyncIteration

            async def close(self, code=1000, reason=""):
                # A real close handshake can wait for the handler to unwind.
                # Prove revoke_device does not hold the handler's cleanup lock
                # while awaiting that handshake.
                acquired = False
                try:
                    await asyncio.wait_for(self.gateway._lock.acquire(), timeout=0.5)
                    acquired = True
                    self.gateway._lock.release()
                except asyncio.TimeoutError:
                    raise AssertionError("gateway lock held during websocket close")
                await super().close(code, reason)

        ws = HeldWebSocket(
            [msg("auth.start", {"device_id": self.device_id, "session_id": session_id})],
            on_challenge=self.proof_reply(session_id),
        )
        ws.gateway = self.gateway
        task = asyncio.create_task(self.gateway(ws))
        await asyncio.wait_for(entered.wait(), timeout=2.0)
        await self.gateway.revoke_device(self.device_id)
        self.assertEqual(ws.close_info[0], 1008)
        release.set()
        await task
        self.assertTrue(self.sessions[0].closed)


if __name__ == "__main__":
    unittest.main()
