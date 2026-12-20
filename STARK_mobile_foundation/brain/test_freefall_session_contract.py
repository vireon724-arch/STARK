"""Contract test: the server-owned mobile payload stays valid Freefall v1."""
from __future__ import annotations

import json
import unittest
from pathlib import Path

from mobile_device_auth import mobile_session_payload


SCHEMA_PATH = (
    Path(__file__).resolve().parents[1]
    / "protocol"
    / "freefall-session-create.v1.json"
)


class FreefallSessionCreateContractTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        cls.schema = json.loads(SCHEMA_PATH.read_text(encoding="utf-8"))

    def test_pinned_schema_includes_its_display_references(self) -> None:
        self.assertIn("Display", self.schema["$defs"])
        self.assertIn("DisplayId", self.schema["$defs"])
        display_items = self.schema["properties"]["displays"]["items"]
        self.assertEqual(display_items["$ref"], "#/$defs/Display")

    def test_all_local_schema_references_resolve(self) -> None:
        def visit(node: object) -> None:
            if isinstance(node, dict):
                ref = node.get("$ref")
                if isinstance(ref, str):
                    self.assertTrue(ref.startswith("#/$defs/"), ref)
                    definition = ref.removeprefix("#/$defs/")
                    self.assertIn(definition, self.schema["$defs"])
                for value in node.values():
                    visit(value)
            elif isinstance(node, list):
                for value in node:
                    visit(value)

        visit(self.schema)

    def test_mobile_payload_matches_pinned_session_create_contract(self) -> None:
        schema = self.schema
        properties = schema["properties"]
        payload = mobile_session_payload({})

        self.assertTrue(schema["additionalProperties"] is False)
        self.assertTrue(set(schema["required"]).issubset(payload))
        self.assertTrue(set(payload).issubset(properties))
        self.assertEqual(payload["mode"], "dry-run")
        self.assertIn(payload["mode"], properties["mode"]["enum"])
        self.assertEqual(payload["modes"], ["dry-run"])
        self.assertTrue(
            set(payload["modes"]).issubset(properties["modes"]["items"]["enum"])
        )
        self.assertEqual(payload["capture"], "app")
        self.assertIn(payload["capture"], properties["capture"]["enum"])
        self.assertIs(payload["drive_consent"], False)
        self.assertIs(payload["confirmations"], True)
        self.assertIs(payload["app_notes"], False)
        self.assertEqual(payload["capabilities"], [])
        self.assertNotIn("target_app", payload)
        self.assertNotIn("owner_nonce", payload)
        self.assertNotIn("owner_proof", payload)
        self.assertNotIn("owner_token", payload)

    def test_untrusted_client_fields_cannot_expand_payload(self) -> None:
        payload = mobile_session_payload(
            {
                "mode": "drive",
                "modes": ["drive", "background"],
                "drive_consent": True,
                "confirmations": False,
                "capture": "screen",
                "target_app": "SensitiveApp",
                "capabilities": ["live", "ax.query", "routines"],
                "owner_nonce": "A" * 32,
                "owner_proof": "f" * 64,
                "owner_token": "must-never-be-forwarded",
                "platform": "macos",
                "displays": [{"id": 1}],
            }
        )
        self.assertEqual(
            payload,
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


if __name__ == "__main__":
    unittest.main()
