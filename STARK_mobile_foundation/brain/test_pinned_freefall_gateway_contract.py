"""Static contract guard for the exact upstream Freefall gitlink revision."""
import pathlib
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[2]
UPSTREAM = ROOT / "vendor" / "freefall" / "src" / "freefall" / "server"


class PinnedFreefallGatewayContractTests(unittest.TestCase):
    def test_exact_upstream_sources_are_checked_out(self):
        self.assertTrue((UPSTREAM / "__init__.py").is_file())
        self.assertTrue((UPSTREAM / "session.py").is_file())

    def test_desktop_owner_gate_and_control_collection_remain_upstream(self):
        hub = (UPSTREAM / "__init__.py").read_text(encoding="utf-8")
        self.assertIn("def owner_only(self)", hub)
        self.assertIn("if proof is None and self.owner_only", hub)
        self.assertIn("self.sessions.add(s)", hub)
        self.assertIn("next(iter(self.sessions)).call(**req)", hub)

    def test_gateway_uses_real_session_lifecycle_seam(self):
        session = (UPSTREAM / "session.py").read_text(encoding="utf-8")
        self.assertIn("class Session:", session)
        self.assertIn("async def create(self, data):", session)
        self.assertIn("async def receive(self, msg):", session)
        self.assertIn("async def close(self):", session)


if __name__ == "__main__":
    unittest.main()
