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

1. **Host and OS-keystore acceptance remains pending.** The production AEAD and platform adapters are implemented, but real macOS Keychain and Windows Credential Manager behavior, access prompts, restart persistence, key rotation, rollback, and retirement have not yet been tested on actual host installations.
2. **The STARK host wrapper is opt-in.** The stock Freefall `serve` command is unchanged. The new `stark_pairing_host_cli.py` entry point must be validated against the pinned Freefall runtime and intended host configuration before deployment.
3. **Remote Gateway is not approved for deployment.** The wrapper defaults to loopback. Do not use `--allow-remote` until certificate/hostname validation, exact Origin allowlist, firewall/network boundary, certificate lifecycle, rate limits, audit retention, and deployment-specific threat review are confirmed.
4. **Audit storage and operational recovery need deployment review.** The audit file is private and rotated, but retention, backup, disk-full behavior, host restore, and incident response must be reviewed for the actual installation.
5. **Local history is not separately application-encrypted.** It relies on iOS Data Protection, app sandboxing, and backup exclusion. This is not a substitute for app-level encryption against a compromised unlocked device or process.
6. **Model provenance is integrity-pinned, not publisher-signed.** SHA-256 detects altered downloads relative to the pinned value but does not independently establish publisher identity.
7. **No physical iPad measurements or acceptance.** Memory pressure, thermal behavior, battery use, offline inference, Keychain behavior, pairing/revocation, background/foreground reconnect, and repeated load/unload still require the actual iPad A16.
8. **No signed distribution artifact.** CI signing-disabled builds are not an installable IPA. App Store distribution requires eligible developer enrollment, signing, and release review.
9. **Automated verification for the latest implementation is pending.** The initial AEAD CI attempt exposed PEP 668 restrictions; the workflow was moved to an isolated virtual environment. New pairing/admin/enrollment/key-rotation/reconnect tests and the iOS Debug/Release build must pass on the exact latest PR head before source-level acceptance.

## Pairing concurrency and transaction review

The persistent authority consumes a mobile challenge, decrypts the credential, checks revocation, and verifies the HMAC proof inside one `BEGIN IMMEDIATE` transaction. Verification is serialized against revocation. Owner-admin challenges are also stored by hash and consumed transactionally; wrong action/resource attempts burn the nonce. Credential redemption checks the expected device ID before consuming the ticket.

Tests cover concurrent mobile proof verification, wrong-session binding, owner challenge replay and action/resource binding, enrollment redemption/replay, revocation, AEAD tampering, key rotation and rollback, and remote plaintext rejection. These tests still require the latest exact-head CI result.

## Required release decision

Do not call STARK production-ready or enable remote Gateway deployment until the latest CI passes, supported host OS keystore behavior is verified, the host wrapper is validated, the actual WSS deployment is reviewed, and physical iPad acceptance is complete. The safe default remains loopback-only Gateway access, text-only dry-run sessions, and disabled tool execution.
