import unittest

from mobile_pairing_state import InMemoryMobilePairingAuthority
from mobile_session_authorizer import MobileSessionAuthorizer


class MobileSessionAuthorizerTests(unittest.TestCase):
    def setUp(self):
        self.now = 100.0
        self.authority = InMemoryMobilePairingAuthority(
            clock=lambda: self.now,
            random_bytes=lambda n: bytes(range(n)),
        )
        ticket = self.authority.create_pairing_ticket()
        self.authority.request_pairing(ticket, "STARK iPad", "ipad_test_01")
        self.authority.approve_pairing(ticket, "ipad_01")
        self.authority.take_approved_credential(ticket)
        self.authorizer = MobileSessionAuthorizer(self.authority)

    def test_authorized_mobile_session_is_never_owner(self):
        session_id = "session_123"
        nonce = self.authority.issue_challenge("ipad_01", session_id)
        proof = self.authority.make_proof_for_test("ipad_01", nonce, session_id)
        session = self.authorizer.authorize(
            device_id="ipad_01",
            session_id=session_id,
            nonce=nonce,
            proof=proof,
            client_payload={"mode": "drive", "capabilities": ["computer.input"]},
        )
        self.assertIsNotNone(session)
        self.assertEqual(session.role, "mobile_dry_run")
        self.assertIs(session.owner, False)
        self.assertIsNone(session.owner_proof)
        self.assertEqual(session.payload["mode"], "dry-run")
        self.assertEqual(session.payload["capabilities"], [])

    def test_authorized_session_ignores_all_privilege_escalation_fields(self):
        session_id = "session_456"
        nonce = self.authority.issue_challenge("ipad_01", session_id)
        proof = self.authority.make_proof_for_test("ipad_01", nonce, session_id)
        session = self.authorizer.authorize(
            device_id="ipad_01",
            session_id=session_id,
            nonce=nonce,
            proof=proof,
            client_payload={
                "mode": "drive",
                "modes": ["drive", "background"],
                "drive_consent": True,
                "confirmations": False,
                "capture": "screen",
                "target_app": "PrivateApp",
                "capabilities": ["live", "ax.query", "routines"],
                "owner_nonce": "A" * 32,
                "owner_proof": "f" * 64,
                "owner_token": "never-forward",
                "platform": "macos",
                "displays": [{"id": 1}],
            },
        )
        self.assertIsNotNone(session)
        self.assertEqual(
            session.payload,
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
        self.assertFalse(session.owner)
        self.assertIsNone(session.owner_proof)

    def test_revoked_device_cannot_authorize_new_session(self):
        self.authority.revoke_device("ipad_01")
        with self.assertRaises(ValueError):
            self.authority.issue_challenge("ipad_01", "session_revoked")

    def test_invalid_proof_is_rejected(self):
        session_id = "session_123"
        nonce = self.authority.issue_challenge("ipad_01", session_id)
        session = self.authorizer.authorize(
            device_id="ipad_01",
            session_id=session_id,
            nonce=nonce,
            proof="0" * 64,
            client_payload={"mode": "dry-run"},
        )
        self.assertIsNone(session)

    def test_challenge_cannot_be_replayed(self):
        session_id = "session_123"
        nonce = self.authority.issue_challenge("ipad_01", session_id)
        proof = self.authority.make_proof_for_test("ipad_01", nonce, session_id)
        args = dict(
            device_id="ipad_01",
            session_id=session_id,
            nonce=nonce,
            proof=proof,
            client_payload={},
        )
        self.assertIsNotNone(self.authorizer.authorize(**args))
        self.assertIsNone(self.authorizer.authorize(**args))


if __name__ == "__main__":
    unittest.main()
