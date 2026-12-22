# STARK security review — implementation boundary

Review basis: source-level review of the iPad Local Brain, Keychain credential stores, persistent pairing authority, owner-admin protocol, enrollment protocol, mobile Gateway, and opt-in Freefall host wrapper. This is not a penetration test, cryptographic certification, or physical-device assessment.

## Controls present

- Local chat inference runs through the in-process llama.cpp engine. The Local Brain has no cloud fallback; network use for the model is limited to the explicit first-time download.
- The model is checked against a pinned SHA-256 digest before installation. Model files are excluded from backup and use complete iOS file protection; setup fails closed.
- Chat history is bounded, app-private, excluded from backup, and protected with complete file protection. Clear/save failures are surfaced.
- Mobile credentials and host owner tokens use separate iOS Keychain services. Both are non-synchronizable and device-only.
- Host pairing credentials are encrypted with versioned AES-256-GCM envelopes. macOS uses login Keychain; Windows uses per-user Credential Manager. Unsupported host platforms fail closed.
- Key rotation re-encrypts active credentials in a SQLite transaction. Failed migration restores the previous active key; retirement is refused while active credentials still use a key.
- Owner administration uses fresh, one-time, purpose-bound HMAC proofs. Each proof is bound to an exact action and resource ID; the owner token is never sent over the network. The owner UI can list active devices and revoke a selected device.
- Pairing requests require explicit owner approval. Ticket redemption is one-time and bound to the expected device ID. The iPad verifies the credential length and device ID before storing it in Keychain.
- Revocation marks the device inactive, clears stored credential ciphertext, invalidates challenges, and closes the active socket outside the Gateway lock.
- The opt-in host wrapper defaults to loopback. Remote binding requires explicit opt-in, TLS, and an exact Origin allowlist. Remote plaintext is rejected.
- The router has per-IP connection limits; mobile sessions are capped at eight. A per-database process lock prevents concurrent host instances from racing pairing state or key rotation. Handshake/message/idle/ping/close limits are bounded.
- The iPad Gateway is text-only and dry-run. Computer commands are rejected. Tool permissions remain default-deny and no tool executors are enabled.
- Remote connection recovery uses bounded exponential backoff, fresh session IDs and challenges, pauses in the iOS background, resumes with fresh authentication in the foreground, and stops on policy close/revocation or manual disconnect.

## Findings and release blockers

1. **CI host-keystore acceptance passed; deployment acceptance remains pending.** The exact PR head passed the isolated macOS login-Keychain acceptance test and Windows Credential Manager persistence/rotation/retirement suite in GitHub Actions. This verifies the CI runner environments, not the user's eventual host installation, account permissions, startup configuration, backup/recovery, or operational access prompts.
2. **The STARK host wrapper is opt-in.** The stock Freefall `serve` command is unchanged. The new `stark_pairing_host_cli.py` entry point must be validated against the pinned Freefall runtime and intended host configuration before deployment.
3. **Remote Gateway is not approved for deployment.** The wrapper defaults to loopback. Do not use `--allow-remote` until certificate/hostname validation, exact Origin allowlist, firewall/network boundary, certificate lifecycle, rate limits, audit retention, and deployment-specific threat review are confirmed.
4. **Audit storage and operational recovery need deployment review.** The audit file is private and rotated, but retention, backup, disk-full behavior, host restore, and incident response must be reviewed for the actual installation.
5. **Local history is not separately application-encrypted.** It relies on iOS Data Protection, app sandboxing, and backup exclusion. This is not a substitute for app-level encryption against a compromised unlocked device or process.
6. **Model provenance is integrity-pinned, not publisher-signed.** SHA-256 detects altered downloads relative to the pinned value but does not independently establish publisher identity.
7. **No physical iPad measurements or acceptance.** Memory pressure, thermal behavior, battery use, offline inference, Keychain behavior, pairing/revocation, background/foreground reconnect, and repeated load/unload still require the actual iPad A16.
8. **No signed distribution artifact.** CI signing-disabled builds are not an installable IPA. App Store distribution requires eligible developer enrollment, signing, and release review.
9. **Exact-head automated CI is green; physical and deployment acceptance remain open.** Commit a04b990534654e0e015e1f4fa1702755ef31df4a passed iOS run #50772056281 (including pairing/admin/enrollment, transport/lifecycle, Keychain simulator tests, and iOS device Debug/Release builds), macOS host acceptance, and Windows host acceptance run #50772062627. This does not replace physical iPad testing or validation of the user's deployed host.

## Pairing concurrency and transaction review

The persistent authority consumes a mobile challenge, decrypts the credential, checks revocation, and verifies the HMAC proof inside one `BEGIN IMMEDIATE` transaction. Verification is serialized against revocation. Owner-admin challenges are also stored by hash and consumed transactionally; wrong action/resource attempts burn the nonce. Credential redemption checks the expected device ID before consuming the ticket.

Tests cover concurrent mobile proof verification, wrong-session binding, owner challenge replay and action/resource binding, enrollment redemption/replay, revocation, AEAD tampering, key rotation and rollback, and remote plaintext rejection. The exact-head automated CI run passed these regression suites; physical-device and deployment tests remain open.

## Required release decision

Do not call STARK production-ready or enable remote Gateway deployment until the latest CI passes, supported host OS keystore behavior is verified, the host wrapper is validated, the actual WSS deployment is reviewed, and physical iPad acceptance is complete. The safe default remains loopback-only Gateway access, text-only dry-run sessions, and disabled tool execution.


## Latest exact-head verification — 21 Dec 2026

- Commit `99b551b90b1624063b26453687f4756087ebfe5e` passed PR iOS workflow #50774173435, including all Swift/Python compatibility and pairing tests, iPadOS Keychain simulator tests, unsigned iOS device Debug and Release builds, and artifact upload.
- The same exact-head run passed macOS host Keychain acceptance; Windows host workflow #50774173224 also passed.
- Push iOS run #50774166227 was intentionally cancelled by `cancel-stale` when the PR run for the same branch/commit was active. The PR run completed successfully; this is not an iOS compile failure.
- The latest source also tightens remote Origin validation to exact HTTPS origins, rejecting plaintext, wildcard, path, credential, and query-bearing entries.
- Remaining blockers: physical iPad acceptance, actual host deployment validation, remote WSS certificate/hostname/firewall review, signed distribution, and release review.


## Exact-head CI and host-storage boundary — 21 Dec 2026

- Commit `bb41934df3bcac621bd97bbf7f44727d6fdb1514` passed iOS workflow #50777263413. The iOS job passed all Swift/Python regression steps, iPadOS Keychain simulator tests, device Debug and Release builds, and unsigned artifact upload; the macOS host job passed compilation and isolated login-Keychain acceptance.
- The same exact commit passed Windows host workflow #50777263520, including the Windows Credential Manager suite and full host/pairing Python tests.
- POSIX host state handling checks user ownership and writable ancestors, sets the pairing state directory to mode 0700, and sets the SQLite database, lock, and audit file to mode 0600. This is code-level hardening, not a substitute for checking the deployed filesystem and backup configuration.
- **Windows state-directory ACL acceptance is still a deployment/security gate.** The Windows workflow verifies Credential Manager and pairing behavior, but the current host wrapper does not perform a dedicated DACL audit for the state directory, database, lock, audit file, or TLS private-key file. Do not interpret the Windows keystore CI pass as proof that every deployed file ACL is private.
- TLS private-key file ACL/permission validation and operational certificate lifecycle review remain open. Keep remote WSS disabled; loopback remains the safe default.
- The uploaded `stark-unsigned-ios-builds` artifact is 10,298,321 bytes and is unsigned. It is not an installable IPA.
- Physical iPad A16 acceptance, actual host installation, remote deployment review, signing/distribution, and release review remain blockers. PR #2 is open/unmerged and `main` is unchanged.


## Follow-up: Windows DACL hardening implemented — 21 Dec 2026

The earlier note that Windows state-file DACL validation was not implemented is superseded by commit `c88188fdd55e86fa8ae7918d2e82a7ee676abaae`.

- The host now applies a protected DACL and current-user ownership to sensitive Windows paths. The allowed principals are the current user, LocalSystem, and local Administrators. The helper reads the resulting descriptor back and fails closed if it is unprotected or contains an unexpected ACE/principal.
- POSIX paths enforce current-user ownership and 0700 directory / 0600 file modes.
- The policy covers the state directory, database, existing/new SQLite WAL/SHM files, process lock, audit log and rotated backups, and TLS private-key file.
- Windows workflow #50782135487 passed the full host/pairing suite, including the Windows DACL inheritance test. iOS workflow #50782135546 macOS host job passed the POSIX permission tests and isolated login-Keychain acceptance.
- Remaining deployment caveat: CI tests the helper and host integration on clean runners; it does not validate an actual user-host install, pre-existing profile-specific ACLs, backup tooling, certificate storage lifecycle, or operational recovery. Inspect the target host at deployment time. Keep remote WSS disabled until certificate/hostname, Origin, firewall, and deployment threat review pass.
- iOS workflow #50782135546 build job is still running; physical iPad acceptance, signing, distribution, and release review remain open.


## Exact-head security verification update — 21 Dec 2026 (commit ea784999b0e7901f1089d01a96e9b5948e3f2f43)

- iOS workflow #50782596641 passed on the exact head, including iPadOS Keychain simulator tests and unsigned device Debug/Release builds.
- Windows workflow #50782596714 passed on the same head, including the full host/pairing test suite and Windows Credential Manager acceptance.
- The host filesystem security helper enforces POSIX owner-only modes and protected Windows DACLs for host state and sensitive paths. macOS POSIX permission tests and isolated login-Keychain acceptance passed on the exact head.
- These are CI-runner checks, not validation of the user's actual host profile, filesystem, backup tooling, certificate lifecycle, or operational recovery.
- Physical iPad A16 testing, actual host installation, remote WSS deployment review, signing, and release review remain blockers. Keep remote Gateway deployment disabled; loopback remains the safe default.

Google OAuth/account login is not implemented and is not part of the current authentication boundary. Device pairing and owner-authenticated administration remain distinct.