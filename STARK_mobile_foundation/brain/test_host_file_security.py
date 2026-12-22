"""Tests for fail-closed private host filesystem permissions."""
import os
import tempfile
import unittest
from pathlib import Path

from host_file_security import secure_private_path


class HostFileSecurityTests(unittest.TestCase):
    def test_posix_private_file_mode_is_enforced(self):
        if os.name != "posix":
            self.skipTest("POSIX-only mode test")
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "private.db"
            path.write_text("test", encoding="utf-8")
            path.chmod(0o644)
            secure_private_path(path)
            self.assertEqual(path.stat().st_mode & 0o777, 0o600)

    def test_posix_private_directory_mode_is_enforced(self):
        if os.name != "posix":
            self.skipTest("POSIX-only mode test")
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "state"
            path.mkdir(mode=0o755)
            secure_private_path(path, directory=True)
            self.assertEqual(path.stat().st_mode & 0o777, 0o700)

    def test_symlink_is_rejected(self):
        if os.name != "posix":
            self.skipTest("POSIX symlink test")
        with tempfile.TemporaryDirectory() as directory:
            target = Path(directory) / "target"
            link = Path(directory) / "link"
            target.write_text("test", encoding="utf-8")
            link.symlink_to(target)
            with self.assertRaises(PermissionError):
                secure_private_path(link)

    def test_windows_dacl_is_protected_and_restricted(self):
        if os.name != "nt":
            self.skipTest("Windows-only DACL test")
        import win32api
        import win32con
        import win32security

        with tempfile.TemporaryDirectory() as directory:
            folder = Path(directory) / "private"
            folder.mkdir()
            file_path = folder / "private.db"
            secure_private_path(folder, directory=True)
            file_path.write_text("test", encoding="utf-8")

            token = win32security.OpenProcessToken(
                win32api.GetCurrentProcess(), win32con.TOKEN_QUERY
            )
            try:
                user_sid = win32security.GetTokenInformation(
                    token, win32security.TokenUser
                )[0]
            finally:
                win32api.CloseHandle(token)
            allowed = {
                win32security.ConvertSidToStringSid(user_sid),
                "S-1-5-18",
                "S-1-5-32-544",
            }
            def assert_restricted_acl(path, *, protected):
                descriptor = win32security.GetFileSecurity(
                    str(path),
                    win32security.OWNER_SECURITY_INFORMATION | win32security.DACL_SECURITY_INFORMATION,
                )
                if protected:
                    self.assertEqual(descriptor.GetSecurityDescriptorOwner(), user_sid)
                control, _ = descriptor.GetSecurityDescriptorControl()
                self.assertEqual(bool(control & win32security.SE_DACL_PROTECTED), protected)
                dacl = descriptor.GetSecurityDescriptorDacl()
                self.assertIsNotNone(dacl)
                for index in range(dacl.GetAceCount()):
                    ace = dacl.GetAce(index)
                    self.assertEqual(ace[0][0], win32security.ACCESS_ALLOWED_ACE_TYPE)
                    self.assertIn(win32security.ConvertSidToStringSid(ace[2]), allowed)

            # A new file inherits only the three principals on the protected
            # state directory. Explicitly protect the file as well.
            assert_restricted_acl(file_path, protected=False)
            secure_private_path(file_path)
            assert_restricted_acl(file_path, protected=True)
            assert_restricted_acl(folder, protected=True)


if __name__ == "__main__":
    unittest.main()
