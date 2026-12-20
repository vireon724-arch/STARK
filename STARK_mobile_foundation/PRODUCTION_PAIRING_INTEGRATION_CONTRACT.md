# STARK production pairing integration contract

Status: partially implemented. The AES-256-GCM envelope and macOS Keychain / Windows Credential Manager adapters are now present, but the owner-admin API, native approval UI, redemption transport, and Gateway deployment integration remain incomplete. This is not authorization to expose the Gateway.

This document defines the minimum interfaces and security gates for replacing the test-only pairing cipher and connecting the persistent pairing authority to a real host deployment. No production endpoint, cryptographic provider, pairing UI, or network listener is enabled by this document.

## 1. Security invariants

1. A mobile device is not trusted because it can reach the host, knows a device ID, or possesses a pairing ticket.
2. Pairing requires an authenticated owner session and a distinct, explicit owner approval decision for the exact device request.
3. Mobile credentials are unique per device, exactly 32 random bytes, never shared with desktop-owner credentials, and never returned after initial redemption.
4. Every credential lookup, challenge, proof, session, approval, and revocation is bound to a stable device ID and the relevant session/request identifiers.
5. Revocation is authoritative. No new session may be created after revocation commits; existing sessions must be closed.
6. Fail closed on malformed input, missing keys, unavailable crypto, database errors, clock uncertainty beyond policy, or incomplete authorization.
7. The mobile Gateway remains disabled until all deployment gates in this contract are met. No public/LAN listener is permitted as part of this work.

## 2. Production AEAD provider boundary

The persistent pairing authority must receive a production implementation through a narrow provider interface. The provider must use a maintained, independently reviewed cryptographic library and an authenticated-encryption construction such as AES-256-GCM or ChaCha20-Poly1305. The project must not implement primitives, nonce generation, KDFs, or encryption modes itself.

Required conceptual operations:

- `seal(plaintext, associated_data) -> { key_id, nonce, ciphertext, tag }`
- `open(key_id, nonce, ciphertext, tag, associated_data) -> plaintext | authentication_failure`

The concrete API may differ, but it must preserve these properties:

- A 256-bit credential is generated with the operating system's cryptographically secure random generator.
- Each encryption uses a nonce/IV generated according to the selected library's documented requirements. Uniqueness requirements must be enforced per key; nonce reuse is a release-blocking defect.
- The key identifier and schema/version are stored with the ciphertext. Key material is held outside SQLite in an OS keystore, KMS, or HSM appropriate to the host deployment.
- Associated data is encoded canonically and binds at least the schema version, record purpose, device ID, and credential record ID. Values must be length-delimited or otherwise unambiguously encoded.
- Authentication failure, unknown key ID, malformed nonce/tag, and unsupported schema all fail closed. There is no plaintext fallback.
- Secrets, plaintext credentials, nonces, proofs, tickets, and decrypted values are never written to logs, analytics, crash reports, or error strings.
- Key rotation supports a controlled active key and older decrypt-only keys during migration. Retirement is allowed only after all records encrypted under that key have been safely re-encrypted or revoked.
- Backup/restore and disaster recovery procedures must preserve key availability without exporting raw key material into application data or source control.

**Forbidden:** the test cipher, hard-coded keys, static nonces, app-bundled master keys, homemade cryptography, silent key regeneration, or treating a hash as reversible encryption.

## 3. Owner-authenticated administration

Administrative pairing operations must be reachable only inside an authenticated owner context. Mobile-device authentication is not sufficient to authorize administration.

The host must validate an owner session using the existing, separately reviewed owner-authentication mechanism. It must then require a fresh, purpose-bound owner authorization for sensitive state changes. The exact mechanism must be reviewed against the host deployment before implementation.

Minimum operations:

- Create a pairing request associated with a server-generated request ID and the requesting device ID.
- List pending requests with minimal identifying metadata.
- Approve or reject one exact pending request.
- Redeem an approved credential exactly once through an authenticated, confidential channel.
- List active/revoked devices without exposing credential material.
- Revoke one exact device and close its active mobile sessions.

Authorization checks must be server-side for every operation. UI visibility is not an authorization boundary. Reject requests missing an owner identity, owner session, fresh authorization, request/device binding, or required audit context.

## 4. Pairing lifecycle and ordering

1. **Request:** the client creates a pairing request. The host assigns an unpredictable request ID and records the client device ID and expiry.
2. **Owner review:** the owner sees the request and explicitly approves or rejects that exact device. Approval is not inferred from opening a screen or listing requests.
3. **Issuance:** after approval, the host generates a fresh 32-byte credential and stores only its AEAD-protected representation. The request transitions atomically to approved/issued.
4. **Redemption:** the credential is delivered once over an authenticated confidential channel. Redemption is one-time and atomic; replay returns no credential.
5. **Client storage:** the iPad stores the credential in device-only, non-synchronizable Keychain storage. Failure to store must not report pairing success.
6. **Authentication:** each session uses a fresh, short-lived, single-use challenge and a proof bound to device ID, challenge nonce, and session ID. A challenge is consumed exactly once.
7. **Session creation:** check device status and proof within a transactionally consistent authorization boundary before creating a mobile session.
8. **Revocation:** mark the device revoked atomically before closing sessions. Session creation racing with revocation must resolve to denial if revocation commits first; active sockets are closed outside internal locks to avoid lock-order deadlocks.
9. **Removal:** client-side credential deletion is best-effort cleanup, not the security control. Host revocation remains authoritative.

## 5. Transport and deployment requirements

Before any non-loopback deployment:

- Use authenticated WSS with normal certificate-chain and hostname validation. No certificate-validation bypass or trust-all mode.
- Define an explicit host/origin allowlist and deployment-specific network boundary.
- Apply request-size, connection, concurrency, and rate limits before expensive work.
- Use bounded handshake and idle timeouts; reject malformed envelopes and unsupported message types.
- Prevent cross-protocol confusion between desktop owner sessions and mobile sessions.
- Keep mobile messages text-only and dry-run until separate tool-execution security review and user consent design are approved.
- Do not expose debug endpoints, pairing secrets, stack traces, or internal state.
- Keep the Gateway disabled by default and provide an explicit deployment kill switch.
- Complete a threat model and deployment review for the actual host, network, certificate lifecycle, backup model, and operational access.

Loopback development transport does not establish that remote deployment is safe.

## 6. Audit and privacy

Record security-relevant events with timestamps, request IDs, device IDs, outcome codes, and owner identity where applicable. Do not log secrets or raw authentication material. Audit records must be access-controlled, bounded/rotated, and protected against ordinary client modification.

The UI must explain what device is being paired, what the mobile client can access, what data remains local, and what data is transmitted. Approval and revocation must be clear, deliberate actions. No hidden background pairing.

## 7. Required verification before integration is accepted

### Cryptographic provider
- Known-answer tests supplied by the selected vetted library/provider.
- Round-trip seal/open tests and tamper tests for ciphertext, tag, nonce, key ID, and associated data.
- Cross-device/process restart tests proving stable key availability.
- Key rotation and retirement tests, including unavailable/unknown key behavior.
- Review confirming nonce policy and no key material in logs, repository, app bundle, or SQLite plaintext.

### Pairing and authorization
- Unauthenticated owner operations are denied.
- A mobile credential cannot approve or administer pairing.
- Approval is bound to the exact request ID and device ID.
- Reject, expiry, duplicate approval, duplicate redemption, and replay are denied.
- Concurrent redemption yields exactly one credential delivery.
- Wrong-device, wrong-session, wrong-nonce, malformed, and revoked-device proofs are denied.
- Concurrent verification/revocation and session-creation/revocation tests prove the documented ordering.
- Revoked devices cannot reconnect; existing sessions close.
- Database interruption and crypto-provider failure leave no partially trusted state.

### Client and deployment
- Keychain persistence, device-only accessibility, deletion, and failed-write behavior verified on physical iPad.
- Certificate validation, origin policy, rate limits, resource limits, timeout, and kill switch tested in the intended deployment environment.
- Privacy disclosures and owner approval/revocation UI reviewed.
- Security review signs off before any remote listener is enabled.

## 8. Explicit non-goals

This contract does not authorize computer control, screen/audio capture, accessibility actions, arbitrary tool execution, remote AI provider calls, LAN/public access, or automatic approval. Each requires a separate capability design, threat review, permission UX, and explicit approval.

## 9. Acceptance rule

The integration is **not complete** until a production AEAD/key provider is selected and reviewed, owner-authenticated administration and explicit approval UI are implemented, one-time redemption and revocation are integrated end-to-end, all required tests pass, and the actual deployment is reviewed. Until then, the test cipher remains test-only and the Gateway remains disabled.
