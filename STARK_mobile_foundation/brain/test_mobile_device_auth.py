import unittest

from mobile_device_auth import (
    make_mobile_device_proof,
    mobile_session_payload,
    verify_mobile_device_proof,
)


class MobileDeviceAuthTests(unittest.TestCase):
    def setUp(self):
        self.credential = bytes(range(32))
        self.device_id = "ipad-device-01"
        self.nonce = "a" * 64
        self.session_id = "session_123"

    def test_valid_proof(self):
        proof = make_mobile_device_proof(
            self.credential, self.device_id, self.nonce, self.session_id
        )
        self.assertTrue(
            verify_mobile_device_proof(
                self.credential, self.device_id, self.nonce, self.session_id, proof
            )
        )

    def test_proof_is_bound_to_device_nonce_and_session(self):
        proof = make_mobile_device_proof(
            self.credential, self.device_id, self.nonce, self.session_id
        )
        self.assertFalse(
            verify_mobile_device_proof(
                self.credential, "other-device", self.nonce, self.session_id, proof
            )
        )
        self.assertFalse(
            verify_mobile_device_proof(
                self.credential, self.device_id, "b" * 64, self.session_id, proof
            )
        )
        self.assertFalse(
            verify_mobile_device_proof(
                self.credential, self.device_id, self.nonce, "other-session", proof
            )
        )

    def test_owner_role_proof_is_not_a_mobile_proof(self):
        owner_token = b"o" * 32
        owner_message = b"freefall owner app\n" + self.nonce.encode()
        owner_proof = __import__("hmac").new(
            owner_token, owner_message, __import__("hashlib").sha256
        ).hexdigest()
        self.assertFalse(
            verify_mobile_device_proof(
                owner_token, self.device_id, self.nonce, self.session_id, owner_proof
            )
        )

    def test_rejects_weak_or_malformed_inputs(self):
        with self.assertRaises(ValueError):
            make_mobile_device_proof(b"short", self.device_id, self.nonce, self.session_id)
        with self.assertRaises(ValueError):
            make_mobile_device_proof(b"x" * 48, self.device_id, self.nonce, self.session_id)
        with self.assertRaises(ValueError):
            make_mobile_device_proof(self.credential, "", self.nonce, self.session_id)
        with self.assertRaises(ValueError):
            make_mobile_device_proof(self.credential, self.device_id, "short", self.session_id)
        self.assertFalse(
            verify_mobile_device_proof(
                self.credential, self.device_id, self.nonce, self.session_id, "not-a-proof"
            )
        )

    def test_mobile_policy_overrides_privileged_client_fields(self):
        supplied = {
            "mode": "drive",
            "modes": ["drive", "background"],
            "drive_consent": True,
            "confirmations": False,
            "capture": "screen",
            "target_app": "UntrustedApp",
            "capabilities": ["screen", "computer.input", "routines"],
            "app_notes": True,
            "owner_nonce": "c" * 64,
            "owner_proof": "desktop-owner-proof",
            "owner_token": "legacy-raw-token",
        }
        result = mobile_session_payload(supplied)
        self.assertEqual(result["mode"], "dry-run")
        self.assertEqual(result["modes"], ["dry-run"])
        self.assertIs(result["drive_consent"], False)
        self.assertIs(result["confirmations"], True)
        self.assertEqual(result["capture"], "app")
        self.assertNotIn("target_app", result)
        self.assertEqual(result["capabilities"], [])
        self.assertIs(result["app_notes"], False)
        self.assertNotIn("owner_nonce", result)
        self.assertNotIn("owner_proof", result)
        self.assertNotIn("owner_token", result)
        self.assertEqual(
            set(result),
            {"mode", "modes", "drive_consent", "confirmations", "capture", "capabilities", "app_notes"},
        )
        self.assertNotIn("client", result)
        self.assertNotIn("platform", result)
        self.assertNotIn("displays", result)
        self.assertEqual(supplied["mode"], "drive")  # input is not mutated

    def test_rejects_non_dictionary_payload(self):
        with self.assertRaises(TypeError):
            mobile_session_payload(None)


if __name__ == "__main__":
    unittest.main()
