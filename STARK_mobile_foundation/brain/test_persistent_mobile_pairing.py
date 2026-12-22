import hashlib
from concurrent.futures import ThreadPoolExecutor
import hmac
import os
import sqlite3
import tempfile
import unittest

from mobile_device_auth import make_mobile_device_proof
from persistent_mobile_pairing import (
    PersistentMobilePairingAuthority,
    PersistentPairingError,
)


_TEST_KEY = b"test-only-key-for-persistent-pairing"


def test_encrypt(plaintext: bytes, aad: bytes) -> bytes:
    # Test-only authenticated envelope; NOT suitable for production.
    stream = hashlib.sha256(_TEST_KEY + aad).digest()
    body = bytes(value ^ stream[i % len(stream)] for i, value in enumerate(plaintext))
    tag = hmac.new(_TEST_KEY, aad + body, hashlib.sha256).digest()
    return tag + body


def test_decrypt(ciphertext: bytes, aad: bytes) -> bytes:
    # Test-only authenticated envelope; NOT suitable for production.
    tag, body = ciphertext[:32], ciphertext[32:]
    expected = hmac.new(_TEST_KEY, aad + body, hashlib.sha256).digest()
    if not hmac.compare_digest(tag, expected):
        raise ValueError("authentication failed")
    stream = hashlib.sha256(_TEST_KEY + aad).digest()
    return bytes(value ^ stream[i % len(stream)] for i, value in enumerate(body))


class PersistentMobilePairingTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.path = os.path.join(self.tmp.name, "pairing.sqlite3")
        self.now = 1000.0
        self.authority = self.make_authority()

    def tearDown(self):
        self.authority.close()
        self.tmp.cleanup()

    def make_authority(self):
        return PersistentMobilePairingAuthority(
            self.path,
            encrypt=test_encrypt,
            decrypt=test_decrypt,
            clock=lambda: self.now,
            random_bytes=lambda n: bytes(range(n)),
        )

    def pair(self, device_id="ipad_persistent_01"):
        ticket = self.authority.create_pairing_ticket()
        self.authority.request_pairing(ticket, "STARK iPad", device_id)
        pending = self.authority.list_pending_pairings()
        self.assertEqual(len(pending), 1)
        self.authority.approve_pairing_request(pending[0]["request_id"], device_id)
        return ticket, self.authority.take_approved_credential(ticket)

    def test_redemption_is_bound_to_expected_device_id(self):
        ticket = self.authority.create_pairing_ticket()
        self.authority.request_pairing(ticket, "STARK iPad", "ipad_expected_01")
        request_id = self.authority.list_pending_pairings()[0]["request_id"]
        self.authority.approve_pairing_request(request_id, "ipad_expected_01")
        with self.assertRaises(PersistentPairingError):
            self.authority.take_approved_credential(
                ticket, expected_device_id="ipad_wrong_02"
            )
        device_id, credential = self.authority.take_approved_credential(
            ticket, expected_device_id="ipad_expected_01"
        )
        self.assertEqual(device_id, "ipad_expected_01")
        self.assertEqual(len(credential), 32)

    def test_device_and_encrypted_credential_survive_restart(self):
        ticket, (device_id, credential) = self.pair()
        self.authority.close()
        with open(self.path, "rb") as database:
            raw = database.read()
        self.assertNotIn(credential, raw)
        self.authority = self.make_authority()
        self.assertTrue(self.authority.is_device_active(device_id))
        nonce = self.authority.issue_challenge(device_id, "session_01")
        proof = make_mobile_device_proof(credential, device_id, nonce, "session_01")
        self.assertTrue(self.authority.verify_challenge(device_id, "session_01", nonce, proof))
        self.assertFalse(self.authority.verify_challenge(device_id, "session_01", nonce, proof))

    def test_approval_cannot_change_requesting_device_identity(self):
        ticket = self.authority.create_pairing_ticket()
        self.authority.request_pairing(ticket, "STARK iPad", "ipad_bound_01")
        request_id = self.authority.list_pending_pairings()[0]["request_id"]
        with self.assertRaises(PersistentPairingError):
            self.authority.approve_pairing_request(request_id, "ipad_attacker_02")
        self.authority.approve_pairing_request(request_id, "ipad_bound_01")
        device_id, credential = self.authority.take_approved_credential(ticket)
        self.assertEqual(device_id, "ipad_bound_01")
        self.assertEqual(len(credential), 32)

    def test_credential_retrieval_is_atomic_and_single_use(self):
        ticket, (device_id, credential) = self.pair()
        with self.assertRaises(PersistentPairingError):
            self.authority.take_approved_credential(ticket)

    def test_concurrent_credential_redemption_succeeds_exactly_once(self):
        ticket = self.authority.create_pairing_ticket()
        device_id = "ipad_concurrent_01"
        self.authority.request_pairing(ticket, "STARK iPad", device_id)
        request_id = self.authority.list_pending_pairings()[0]["request_id"]
        self.authority.approve_pairing_request(request_id, device_id)

        def redeem():
            try:
                return self.authority.take_approved_credential(ticket)
            except PersistentPairingError:
                return None

        with ThreadPoolExecutor(max_workers=2) as pool:
            results = list(pool.map(lambda _: redeem(), range(2)))
        successful = [item for item in results if item is not None]
        self.assertEqual(len(successful), 1)
        self.assertEqual(successful[0][0], device_id)
        self.assertEqual(len(successful[0][1]), 32)

    def test_rejection_and_expiry_fail_closed(self):
        ticket = self.authority.create_pairing_ticket()
        self.authority.request_pairing(ticket, "Unknown iPad", "ipad_unknown_01")
        request_id = self.authority.list_pending_pairings()[0]["request_id"]
        self.authority.reject_pairing_request(request_id)
        self.assertEqual(self.authority.list_pending_pairings(), [])
        with self.assertRaises(PersistentPairingError):
            self.authority.take_approved_credential(ticket)

        expired = self.authority.create_pairing_ticket()
        self.now += 61
        with self.assertRaises(PersistentPairingError):
            self.authority.request_pairing(expired, "Late iPad", "ipad_late_01")

    def test_revocation_survives_restart_and_invalidates_challenge(self):
        _, (device_id, credential) = self.pair()
        nonce = self.authority.issue_challenge(device_id, "session_02")
        self.authority.revoke_device(device_id)
        self.assertFalse(self.authority.is_device_active(device_id))
        self.authority.close()
        self.authority = self.make_authority()
        self.assertFalse(self.authority.is_device_active(device_id))
        proof = make_mobile_device_proof(credential, device_id, nonce, "session_02")
        self.assertFalse(self.authority.verify_challenge(device_id, "session_02", nonce, proof))
        with self.assertRaises(PersistentPairingError):
            self.authority.issue_challenge(device_id, "session_03")

    def test_ticket_cannot_be_submitted_twice_or_with_invalid_device_id(self):
        ticket = self.authority.create_pairing_ticket()
        with self.assertRaises(PersistentPairingError):
            self.authority.request_pairing(ticket, "STARK iPad", "invalid/device")
        self.authority.request_pairing(ticket, "STARK iPad", "ipad_once_01")
        with self.assertRaises(PersistentPairingError):
            self.authority.request_pairing(ticket, "Second request", "ipad_once_02")
        self.assertEqual(
            [item["device_id"] for item in self.authority.list_pending_pairings()],
            ["ipad_once_01"],
        )

    def test_expired_challenge_is_consumed_and_rejected(self):
        _, (device_id, credential) = self.pair()
        nonce = self.authority.issue_challenge(device_id, "session_expired")
        proof = make_mobile_device_proof(credential, device_id, nonce, "session_expired")
        self.now += 31
        self.assertFalse(
            self.authority.verify_challenge(device_id, "session_expired", nonce, proof)
        )
        self.now -= 31
        self.assertFalse(
            self.authority.verify_challenge(device_id, "session_expired", nonce, proof)
        )

    def test_concurrent_challenge_verification_succeeds_exactly_once(self):
        _, (device_id, credential) = self.pair()
        session_id = "session_concurrent_verify"
        nonce = self.authority.issue_challenge(device_id, session_id)
        proof = make_mobile_device_proof(credential, device_id, nonce, session_id)

        def verify():
            return self.authority.verify_challenge(device_id, session_id, nonce, proof)

        with ThreadPoolExecutor(max_workers=2) as pool:
            results = list(pool.map(lambda _: verify(), range(2)))
        self.assertEqual(results.count(True), 1)
        self.assertEqual(results.count(False), 1)

    def test_wrong_session_does_not_consume_another_sessions_challenge(self):
        _, (device_id, credential) = self.pair()
        session_id = "session_bound"
        nonce = self.authority.issue_challenge(device_id, session_id)
        proof = make_mobile_device_proof(credential, device_id, nonce, session_id)
        self.assertFalse(
            self.authority.verify_challenge(device_id, "different_session", nonce, proof)
        )
        self.assertTrue(
            self.authority.verify_challenge(device_id, session_id, nonce, proof)
        )

    def test_ciphertext_authentication_failure_rejects_credential(self):
        _, (device_id, credential) = self.pair()
        db = sqlite3.connect(self.path)
        try:
            with db:
                ciphertext = db.execute(
                    "SELECT credential_ciphertext FROM mobile_devices WHERE device_id=?",
                    (device_id,),
                ).fetchone()[0]
        finally:
            db.close()
        self.assertNotIn(credential, ciphertext)
        self.assertNotEqual(ciphertext, credential)
        # A wrong external key/provider must fail closed when decrypting.
        def wrong_decrypt(ciphertext, aad):
            raise ValueError("key unavailable or authentication failed")
        self.authority.close()
        self.authority = PersistentMobilePairingAuthority(
            self.path, encrypt=test_encrypt, decrypt=wrong_decrypt,
            clock=lambda: self.now,
        )
        nonce = self.authority.issue_challenge(device_id, "session_04")
        self.assertFalse(self.authority.verify_challenge(device_id, "session_04", nonce, "0" * 64))


if __name__ == "__main__":
    unittest.main()
