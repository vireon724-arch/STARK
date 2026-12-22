# STARK production pairing integration contract

Status: **implementation in progress; deployment acceptance is not complete.** The production AEAD/key-store implementation, owner-authenticated administration, iPad pairing UI, ticket redemption route, and opt-in host composition now exist in code. CI and real host/iPad acceptance remain release gates. The stock Freefall `serve` entry point is not modified; the STARK wrapper is an explicit alternate host entry point.

## 1. Security invariants

1. A mobile device is not trusted because it can reach the host, knows a device ID, or possesses a pairing ticket.
2. Pairing requires a fresh owner-authenticated proof and explicit approval of the exact device request.
3. Mobile credentials are unique per device, exactly 32 random bytes, separate from owner credentials, and delivered only through one-time ticket redemption.
4. Every credential lookup, challenge, proof, session, approval, and revocation is bound to stable device/request/session identifiers.
5. Revocation is authoritative. It removes the stored credential ciphertext, invalidates challenges, and closes the active socket.
6. Malformed input, missing keys, unavailable crypto, database errors, expired challenges, and incomplete authorization fail closed.
7. The stock Freefall Gateway remains unchanged. STARK routes are mounted only through the explicit host wrapper. Loopback is the default; remote access requires an explicit TLS deployment configuration.

## 2. Production AEAD and key management

Implemented under `STARK_mobile_foundation/brain`:

- `mobile_pairing_aead.py`: versioned AES-256-GCM envelopes using the maintained `cryptography` library, fresh 96-bit random nonces, a 128-bit authentication tag, embedded key IDs, and authenticated purpose/version plus caller-supplied associated data.
- `mobile_pairing_keystore.py`: macOS login Keychain and Windows per-user Credential Manager adapters. Unsupported platforms fail closed. Key material is not stored in SQLite, environment variables, source files, or app bundles.
- `PersistentMobilePairingAuthority.from_platform_keystore(...)`: production factory with a key-store service namespace derived from the stable database path.
- `rotate_encryption_key()`: switches to a new key and transactionally re-encrypts all active device credentials. On migration failure, it rolls back the database and restores the previous active key; old key material is retained unless safe cleanup succeeds.
- `retire_encryption_key(key_id)`: refuses to retire the active key or any key still used by an active device. Revocation clears that device's ciphertext so obsolete keys can eventually be retired.

Tests cover tampering, wrong associated data, fresh nonces, missing keys, rotation, rollback, retirement, and production-factory wiring. The Keychain adapter test uses a simulated Security.framework; real login Keychain and Windows Credential Manager behavior still needs host-platform acceptance testing.

## 3. Owner-authenticated pairing administration

Implemented:

- `owner_pairing_admin.py` provides owner-only ticket creation, pending-request listing, exact-request approval/rejection, device revocation, and key rotation/retirement.
- Every operation uses a fresh 32-byte server challenge stored by hash with a short expiry. The HMAC is domain-separated from Freefall session-owner proofs and binds the nonce, exact action, and exact resource ID.
- Challenge consumption is atomic and one-time. Wrong action/resource attempts consume the challenge and are denied.
- `mobile_admin_gateway.py` exposes the opt-in `/v1/mobile-admin` route. The owner token is never sent over the wire; only the action-bound HMAC proof is sent.
- `OwnerAdminAuditLog` writes action/resource/outcome records without tickets, credentials, proofs, or key material. Logs are private and rotated at a bounded size.
- The iPad's `BrainOwnerTokenStore` keeps the host owner token in a separate, non-synchronizable, device-only Keychain item.

The owner token is the same secret used by the trusted Freefall owner context. The iPad UI must be used only by the host owner; a mobile-device credential cannot administer pairing.

## 4. iPad pairing and credential redemption

Implemented:

- `PairingAdminView`: secure host endpoint and owner-token setup, one-time ticket creation, pending request listing, exact-device approve/reject, active-device inventory/revocation, and pairing-key rotation/retirement.
- `PairingAdminClient`: action-bound owner proof exchange with the host admin route.
- `MobilePairingEnrollmentGateway`: opt-in `/v1/mobile-pairing` request and redemption route. A ticket is bound to one device ID; approval opens a bounded five-minute redemption window, redemption checks the expected device ID, and the ticket is consumed once. A revoked device can be explicitly re-paired with a fresh ticket.
- `PairingEnrollmentClient`: requests approval, redeems an approved credential, verifies the returned device ID and fixed 32-byte credential length, then stores the credential in the device-only mobile Keychain. It does not report success unless Keychain storage succeeds.
- If Keychain storage fails after redemption, the UI attempts owner-authenticated revocation when the owner token is available and instructs the owner to revoke/re-pair if that cannot be confirmed.

Approval is never inferred from a request, screen visibility, or ticket possession.

## 5. Gateway security and reconnect behavior

Implemented:

- `stark_pairing_host.py` composes the pinned Freefall Hub, persistent authority, mobile session route, owner-admin route, and enrollment route. A per-database process lock prevents concurrent host instances from racing key rotation or database state. `stark_pairing_host_cli.py` is the opt-in command entry point.
- The host wrapper defaults to `127.0.0.1`. A non-loopback bind requires `--allow-remote`, a TLS certificate/key, and an exact Origin allowlist including `https://stark.local`.
- The iPad sends the fixed STARK app Origin and uses normal URLSession certificate/hostname validation. No trust-all or certificate bypass is present.
- Remote plaintext WebSocket peers are rejected by mobile, admin, and enrollment handlers. Loopback plaintext is allowed for local development.
- The router applies per-IP active-connection and per-minute connection limits; the mobile Gateway caps active mobile sessions at eight. Message sizes, handshakes, idle timeouts, ping timeouts, and close timeouts are bounded.
- Mobile sessions remain separate from desktop-owner sessions, text-only, and dry-run. Computer commands are rejected; no tool executor is wired.
- Revocation closes active sessions outside the internal lock.
- `BrainConnection` supports loopback WS or certificate-validated remote WSS and bounded exponential reconnect (up to five attempts). It uses a fresh session ID and fresh challenge after each reconnect, stops on policy close/revocation (1008), pauses the remote session in the background, resumes with fresh authentication in the foreground, and stops immediately on manual disconnect.

Remote access is still opt-in and must not be enabled until the actual host, certificate lifecycle, Origin allowlist, firewall/network boundary, and deployment are reviewed.

## 6. Audit and privacy

The host audit log records timestamp, operation, resource ID, and authorization outcome. It does not include tickets, owner tokens, proofs, mobile credentials, ciphertext, or decrypted values. The log is access-controlled and rotated. The iPad stores owner and mobile credentials in separate device-only Keychain services.

Mobile messages remain text-only. Computer control, screen/audio capture, accessibility, arbitrary tool execution, remote AI provider calls, and automatic approval remain disabled.

## 7. Required verification before acceptance

### Automated CI
- Python pairing/AEAD/keystore/owner-admin/enrollment/Gateway tests on the exact latest PR head.
- Swift owner proof, owner-token Keychain, pairing-admin client, enrollment client, connection lifecycle/reconnect tests.
- iOS Debug and Release builds and package resolution.
- No claim of passing until the exact head's workflow jobs complete successfully.

### Real host and iPad
- Verify actual macOS Keychain and Windows Credential Manager creation, persistence, access prompts, rotation, rollback, and retirement.
- Verify the host wrapper on the intended host OS, including private state directory and audit permissions.
- Verify the certificate chain, hostname validation, exact Origin allowlist, firewall rules, remote opt-in, and shutdown/restart behavior.
- On physical iPad, verify owner-token Keychain storage, mobile credential Keychain storage, approval/rejection, redemption, revocation, reconnect, background/foreground lifecycle, and offline local-model operation.
- Review backup/restore, database migration, clock/expiry behavior, audit retention, and operational recovery.
- Complete a security review of the actual deployment before enabling remote access.

## 8. Explicit non-goals

This work does not authorize computer control, screen/audio capture, accessibility actions, arbitrary tool execution, remote AI provider calls, automatic approval, or public exposure by default. Each requires a separate capability design, threat review, permission UX, and explicit approval.

## 9. Acceptance rule

The five requested workstreams are not considered finished until the exact latest code passes CI, the host wrapper and OS keystore are verified on supported host platforms, the physical iPad flow is accepted, and the actual deployment is security-reviewed. Until those checks are complete, remote access remains opt-in and must stay disabled by default.
