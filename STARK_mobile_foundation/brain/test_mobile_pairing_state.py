import unittest

from mobile_pairing_state import InMemoryMobilePairingAuthority, PairingStateError


class MobilePairingStateTests(unittest.TestCase):
    def setUp(self):
        self.now = 100.0
        self.authority = InMemoryMobilePairingAuthority(
            ticket_ttl_seconds=60,
            challenge_ttl_seconds=30,
            clock=lambda: self.now,
            random_bytes=lambda n: b"\x5a" * n,
        )

    def approved_device(self, device_id="ipad_01"):
        ticket = self.authority.create_pairing_ticket()
        self.authority.request_pairing(ticket, "STARK iPad", device_id)
        self.authority.approve_pairing(ticket, device_id)
        returned_id, credential = self.authority.take_approved_credential(ticket)
        self.assertEqual(returned_id, device_id)
        self.assertEqual(len(credential), 32)
        return device_id

    def test_pairing_requires_request_and_explicit_approval(self):
        ticket = self.authority.create_pairing_ticket()
        with self.assertRaises(PairingStateError):
            self.authority.take_approved_credential(ticket)
        self.authority.request_pairing(ticket, "STARK iPad", "ipad_01")
        self.authority.approve_pairing(ticket, "ipad_01")
        self.assertEqual(self.authority.take_approved_credential(ticket)[0], "ipad_01")

    def test_ticket_is_single_use(self):
        ticket = self.authority.create_pairing_ticket()
        self.authority.request_pairing(ticket, "STARK iPad", "ipad_01")
        self.authority.approve_pairing(ticket, "ipad_01")
        self.authority.take_approved_credential(ticket)
        with self.assertRaises(PairingStateError):
            self.authority.take_approved_credential(ticket)

    def test_expired_ticket_fails_closed(self):
        ticket = self.authority.create_pairing_ticket()
        self.now += 61
        with self.assertRaises(PairingStateError):
            self.authority.request_pairing(ticket, "STARK iPad", "ipad_late_01")

    def test_host_can_review_pending_request_without_ticket_or_credential(self):
        ticket = self.authority.create_pairing_ticket()
        self.authority.request_pairing(ticket, "STARK iPad", "ipad_host_01")
        requests = self.authority.list_pending_pairings()
        self.assertEqual(len(requests), 1)
        request = requests[0]
        self.assertEqual(request["device_name"], "STARK iPad")
        self.assertEqual(request["device_id"], "ipad_host_01")
        self.assertNotIn("ticket", request)
        self.assertNotIn("credential", request)
        self.authority.approve_pairing_request(request["request_id"], "ipad_host_01")
        device_id, credential = self.authority.take_approved_credential(ticket)
        self.assertEqual(device_id, "ipad_host_01")
        self.assertEqual(len(credential), 32)
        self.assertEqual(self.authority.list_pending_pairings(), [])

    def test_host_can_reject_pending_request_without_creating_device(self):
        ticket = self.authority.create_pairing_ticket()
        self.authority.request_pairing(ticket, "Unknown device", "ipad_unknown_01")
        request_id = self.authority.list_pending_pairings()[0]["request_id"]
        self.authority.reject_pairing_request(request_id)
        self.assertEqual(self.authority.list_pending_pairings(), [])
        with self.assertRaises(PairingStateError):
            self.authority.take_approved_credential(ticket)

    def test_host_approval_request_id_is_validated(self):
        with self.assertRaises(PairingStateError):
            self.authority.approve_pairing_request("not-a-request", "ipad_01")
        ticket = self.authority.create_pairing_ticket()
        self.authority.request_pairing(ticket, "Bound iPad", "ipad_bound_01")
        request_id = self.authority.list_pending_pairings()[0]["request_id"]
        with self.assertRaises(PairingStateError):
            self.authority.approve_pairing_request(request_id, "ipad_other_02")
        self.authority.approve_pairing_request(request_id, "ipad_bound_01")
        self.assertEqual(self.authority.take_approved_credential(ticket)[0], "ipad_bound_01")
        with self.assertRaises(PairingStateError):
            self.authority.reject_pairing_request("not-a-request")

    def test_authentication_challenge_is_bound_and_single_use(self):
        device_id = self.approved_device()
        session_id = "session_123"
        nonce = self.authority.issue_challenge(device_id, session_id)
        proof = self.authority.make_proof_for_test(device_id, nonce, session_id)
        self.assertTrue(
            self.authority.verify_challenge(device_id, session_id, nonce, proof)
        )
        self.assertFalse(
            self.authority.verify_challenge(device_id, session_id, nonce, proof)
        )

    def test_wrong_session_cannot_consume_another_sessions_challenge(self):
        device_id = self.approved_device()
        nonce = self.authority.issue_challenge(device_id, "session_123")
        proof = self.authority.make_proof_for_test(device_id, nonce, "session_123")
        self.assertFalse(
            self.authority.verify_challenge(device_id, "other_session", nonce, proof)
        )
        self.assertTrue(
            self.authority.verify_challenge(device_id, "session_123", nonce, proof)
        )

    def test_expired_challenge_fails(self):
        device_id = self.approved_device()
        session_id = "session_123"
        nonce = self.authority.issue_challenge(device_id, session_id)
        proof = self.authority.make_proof_for_test(device_id, nonce, session_id)
        self.now += 31
        self.assertFalse(
            self.authority.verify_challenge(device_id, session_id, nonce, proof)
        )

    def test_revoked_device_cannot_authenticate_or_get_challenge(self):
        device_id = self.approved_device()
        self.authority.revoke_device(device_id)
        with self.assertRaises(PairingStateError):
            self.authority.issue_challenge(device_id, "session_123")

    def test_malformed_ticket_and_duplicate_device_are_rejected(self):
        with self.assertRaises(PairingStateError):
            self.authority.request_pairing("bad", "STARK iPad", "ipad_bad")
        self.approved_device()
        ticket = self.authority.create_pairing_ticket()
        self.authority.request_pairing(ticket, "Second iPad", "ipad_01")
        with self.assertRaises(PairingStateError):
            self.authority.approve_pairing(ticket, "ipad_01")


if __name__ == "__main__":
    unittest.main()
