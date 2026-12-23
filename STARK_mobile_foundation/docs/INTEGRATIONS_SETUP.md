# STARK integrations — setup gates

This document separates code work from account-owned configuration. Local Brain remains the default. No integration may silently capture data, silently send data to a cloud provider, or execute an action because the model suggested it.

## 1. OpenAI Cloud Brain

**Code foundation:** `STARK_mobile_foundation/cloud/`

The gateway uses the OpenAI Responses API, verifies Google ID tokens server-side, applies per-user limits, caps request sizes, and sets `store=False`. The iPad app must send only a short-lived Google ID token and chat content over HTTPS. It must never contain an OpenAI API key.

**Adult/user setup required before activation:**
- Parent/legal guardian reviews and supervises the OpenAI Platform account and any billing/spend limit. OpenAI's Terms require parent/legal-guardian permission for users under 18.
- Adult creates the API key and stores it only in the hosting provider's secret manager. Do not paste it into chat, GitHub, or the iPad app.
- Choose a hosting provider and HTTPS domain; provision Redis with authentication/TLS.
- Set the Google iOS OAuth client ID as the server's expected token audience.
- Review privacy notice, data flow, retention, and cloud opt-in wording.

Cloud mode stays unavailable until these gates and physical-device tests pass.

## 2. Google sign-in

The intended iPad flow is Google Sign-In for iOS using an OAuth **iOS client ID**. The client ID is public configuration, not a password; no client secret belongs in the iPad app.

**Required configuration:**
- A Google Cloud project owned/managed with an adult where required.
- OAuth consent screen with app name, support contact, and appropriate testing audience.
- iOS OAuth client ID for bundle identifier `com.vireonlabs.stark`.
- The exact reversed-client-ID URL scheme registered in the iOS app.
- Add the same client ID to the cloud gateway's `GOOGLE_OAUTH_CLIENT_ID`.
- Add test accounts and verify sign-in/cancellation/token-expiry behavior.

Do not send a Google client secret, password, recovery code, or one-time code. The native sign-in SDK wiring and callback URL registration are not yet active in the app; add them only after the client ID is supplied and reviewed.

## 3. Screen sharing (ReplayKit)

The target design is an iOS Broadcast Upload Extension launched through Apple's system Broadcast Picker. The user must deliberately start and stop the broadcast. STARK must show a persistent broadcast state and stop immediately when the user ends the broadcast or the session is revoked.

Before enabling:
- Add a Broadcast Upload Extension target and its own bundle identifier.
- Configure a narrowly scoped App Group for a short-lived, single-use broadcast ticket; never share the OpenAI API key or long-lived Google token with the extension.
- Obtain a short-lived, user-authorized upload session from the backend.
- Use TLS, bounded frame dimensions/frame rate/bytes, explicit session expiry, and immediate revocation.
- Do not persist frames; do not upload until the user starts the system broadcast.
- Add visible destination/recipient and a clear Stop control.
- Test interruption, backgrounding, lock screen, network loss, and revocation on a physical iPad.

The Broadcast Upload Extension target and entitlements are not yet configured; this feature is not enabled by the current app.

## 4. Approved tool execution

The existing `STARKToolPermissionBroker` is default-deny and issues short-lived, single-use approvals, but no executor is connected.

Initial safe scope should be limited to low-impact, reversible actions such as:
- Open a validated HTTPS link after a confirmation screen.
- Copy text to the clipboard after a confirmation screen.

No arbitrary shell, scripts, terminal commands, file deletion, purchases, messages, external data sharing, accessibility control, or unrestricted cross-app automation. Every request must display the exact action and data, require a direct user tap, expire quickly, be consumed once, and write a local audit entry. Model text is untrusted input and must never be treated as executable code.

The initial allowlist is approved and implemented in PR #7: validated HTTPS link opening and exact-text clipboard copy. Both show the full payload in a confirmation sheet, require a direct user tap, use a request-bound single-use approval, and write a local audit event without storing the payload. Exact-head CI and physical iPad acceptance are still pending.

## Current status

| Integration | Code foundation | External setup | Runtime verification |
|---|---|---|---|
| OpenAI cloud | Backend scaffold added | Adult-supervised account, key, host, Redis, domain | Not run/deployed |
| Google sign-in | Backend ID-token verifier added | iOS OAuth client ID and URL scheme | Native SDK not wired |
| ReplayKit | Design contract documented | Broadcast Extension target/App Group | Not implemented or enabled |
| Approved basic actions | HTTPS open + text copy confirmation/executor and bounded audit log added in PR #7 | No external account setup | CI/device verification pending |

Never describe these integrations as active until the relevant build, security review, and physical-device tests pass.
