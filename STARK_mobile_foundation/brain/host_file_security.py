"""Fail-closed private file and directory ACL helpers for the STARK host."""
from __future__ import annotations

import os
from pathlib import Path


def secure_private_path(path: str | os.PathLike[str], *, directory: bool = False) -> None:
    """Apply a protected Windows DACL to a private host path.

    On POSIX, require current-user ownership and enforce 0700 directories /
    0600 files. On Windows, only the current user, LocalSystem, and local
    Administrators receive access; directory ACEs are inherited by new files.
    """
    target = Path(path)
    if target.is_symlink() or not target.exists():
        raise PermissionError("private host path must exist and must not be a symlink")
    if directory != target.is_dir() or (not directory and not target.is_file()):
        raise PermissionError("private host path has an unexpected filesystem type")

    if os.name == "posix":
        info = target.stat()
        if info.st_uid != os.getuid():
            raise PermissionError("private host path must be owned by the current user")
        expected_mode = 0o700 if directory else 0o600
        os.chmod(target, expected_mode)
        if target.stat().st_mode & 0o077:
            raise PermissionError("private host path permissions are too broad")
        return
    if os.name != "nt":
        raise RuntimeError("unsupported host filesystem security platform")

    try:
        import win32api
        import win32con
        import win32security
    except ImportError as exc:
        raise RuntimeError("pywin32 is required to secure STARK host file ACLs") from exc

    token = win32security.OpenProcessToken(
        win32api.GetCurrentProcess(), win32con.TOKEN_QUERY
    )
    try:
        user_sid = win32security.GetTokenInformation(
            token, win32security.TokenUser
        )[0]
    finally:
        win32api.CloseHandle(token)

    system_sid = win32security.ConvertStringSidToSid("S-1-5-18")
    administrators_sid = win32security.ConvertStringSidToSid("S-1-5-32-544")
    allowed_sids = (user_sid, system_sid, administrators_sid)

    dacl = win32security.ACL()
    inheritance = 0
    if directory:
        inheritance = (
            win32security.CONTAINER_INHERIT_ACE
            | win32security.OBJECT_INHERIT_ACE
        )
    for sid in allowed_sids:
        dacl.AddAccessAllowedAceEx(
            win32security.ACL_REVISION,
            inheritance,
            win32con.GENERIC_ALL,
            sid,
        )

    win32security.SetNamedSecurityInfo(
        str(target),
        win32security.SE_FILE_OBJECT,
        (
            win32security.OWNER_SECURITY_INFORMATION
            | win32security.DACL_SECURITY_INFORMATION
            | win32security.PROTECTED_DACL_SECURITY_INFORMATION
        ),
        user_sid,
        None,
        dacl,
        None,
    )

    # Read back the descriptor: fail closed if the protected DACL did not
    # persist or if an unexpected principal is present.
    descriptor = win32security.GetFileSecurity(
        str(target),
        win32security.OWNER_SECURITY_INFORMATION | win32security.DACL_SECURITY_INFORMATION,
    )
    if descriptor.GetSecurityDescriptorOwner() != user_sid:
        raise PermissionError("STARK host path must be owned by the current user")
    control, _ = descriptor.GetSecurityDescriptorControl()
    if not control & win32security.SE_DACL_PROTECTED:
        raise PermissionError("STARK host path DACL is not protected")

    actual_dacl = descriptor.GetSecurityDescriptorDacl()
    if actual_dacl is None:
        raise PermissionError("STARK host path has no DACL")
    for index in range(actual_dacl.GetAceCount()):
        ace = actual_dacl.GetAce(index)
        # pywin32 represents a basic ACE as ((type, flags), mask, sid).
        if (
            not isinstance(ace, tuple)
            or len(ace) != 3
            or not isinstance(ace[0], tuple)
            or len(ace[0]) != 2
            or ace[0][0] != win32security.ACCESS_ALLOWED_ACE_TYPE
        ):
            raise PermissionError("STARK host path contains an unsupported ACL entry")
        if ace[2] not in allowed_sids:
            raise PermissionError("STARK host path grants access to an unexpected principal")
