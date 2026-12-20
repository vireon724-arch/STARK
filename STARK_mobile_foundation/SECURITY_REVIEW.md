# STARK security review — implementation boundary

Review basis: source review of the current iPad Local Brain, local history store, Keychain credential store, permission broker, persistent pairing authority, mobile gateway, and the pinned Freefall server contract. This is a code-level review, not a penetration test, cryptographic certification, or physical-device assessment.

## Controls present

- Local chat inference runs through the in-process llama.cpp engine. The Local Brain has no cloud fallback; the only implemented network use is the explicit first-time model download.
- The model is checked against a pinned SHA-256 digest before installation. The model directory is excluded from backup and uses complete iOS file protection; protection setup now fails closed.
- Chat history is bounded, stored in app-private Application Support, excluded from backup, protected with complete file protection, and can be cleared with a destructive confirmation. Save/clear failures are surfaced in the UI.
- Mobile credentials are separate from desktop owner credentials. iOS Keychain storage is non-synchronizable and device-only; both client storage and host proof validation require exactly 32 bytes.
- Mobile HMAC proofs are role-separated and bound to device ID, nonce, and session ID. Challenges are short-lived and consumed once. Persistent pairing state uses SQLite transactions and stores ticket/challenge hashes rather than plaintext tickets/nonces.
- Mobile sessions are separate from desktop owner sessions and are constrained to text-only, dry-run payloads. The gateway is not mounted by default.
- Tool permissions are default-deny; no tool executors are enabled. Computer control, screen capture, audio capture, accessibility, and arbitrary action execution remain disabled.

## Findings and release blockers

1. **Pairing integration remains incomplete.** A production AES-256-GCM envelope provider and OS-backed key-store adapters now exist. macOS uses the login Keychain; Windows uses per-user Credential Manager. The persistent authority has a production factory that wires these together, while test-only callbacks remain isolated. Real OS-keystore acceptance and key lifecycle testing are still pending. The owner-authenticated administrative API, native iPad approval/rejection UI, credential redemption transport, and end-to-end Gateway integration are not yet implemented.
2. **No remote Gateway exposure.** The mobile WebSocket route must remain disabled. Do not enable LAN/public access until authenticated WSS, certificate validation, host/origin allowlists, rate limits, connection limits, and deployment-specific threat review are complete.
3. **Local history is not separately application-encrypted.** It relies on iOS Data Protection (complete), app sandboxing, and backup exclusion. This protects data while the device is locked but is not a substitute for app-level encryption against a compromised unlocked device or a process-level compromise.
4. **Model provenance is integrity-pinned, not publisher-signed.** The SHA-256 digest detects altered downloads relative to the pinned value; it does not independently establish publisher identity. Keep the source URL and expected digest under review when changing model versions.
5. **No physical iPad measurements.** Memory pressure, thermal behavior, battery use, download interruption/recovery, offline inference, and repeated load/unload still require the actual iPad A16.
6. **No signed distribution artifact.** CI builds with signing disabled are unsigned build products, not an installable IPA. App Store distribution requires an eligible Apple Developer account, signing, and release review.
7. **Final acceptance is not complete.** The new AEAD/key-store tests are being added to CI. The first run failed because the macOS runner enforces PEP 668 and the workflow attempted a system-wide pip install; the workflow has been changed to use an isolated virtual environment. The latest exact-head run must pass before these changes are considered verified. This does not replace real OS-keystore acceptance, native pairing deployment, physical iPad acceptance, a broader final regression review, or security/deployment review.

## Latest pairing concurrency review

The persistent pairing authority now performs challenge consumption, credential decryption, and HMAC proof verification inside the same `BEGIN IMMEDIATE` transaction, while checking that the device is not revoked. This serializes proof verification against revocation and prevents a concurrent revoke from racing between challenge consumption and proof acceptance. Input validation rejects blank identifiers/nonces/proofs and credentials that are not exactly 32 bytes. Regression tests cover concurrent verification (exactly one succeeds) and session binding (a wrong-session attempt does not consume the valid session's challenge).

The latest PR-head commit `5354b3c2c5280d614ae95e04ae4b1f826753f144` passed both push workflow #50655223443 and pull-request workflow #50655226583. Both runs completed the restricted Python/Swift security and lifecycle tests, iOS package resolution, unsigned iOS Debug and Release builds, and build-product upload. This is CI verification only; it is not a penetration test, production crypto approval, pairing deployment, or physical iPad acceptance.

## Required release decision

Do not call STARK production-ready or enable remote Gateway/tool execution until every blocker above is closed and the complete automated and physical-device acceptance suites pass. The safe current release boundary is local-only chat with disabled tools and no paired remote Gateway.
