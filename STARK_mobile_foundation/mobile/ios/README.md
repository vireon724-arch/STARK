# STARK iOS / iPadOS foundation

This is the first isolated mobile client scaffold. It does not modify or replace the original Freefall desktop app or Python Brain.

## Current scope

- SwiftUI app shell sized for iPhone and iPad.
- WebSocket envelope sender/receiver using the existing v1 event names.
- `session.create` starts in `dry-run` only.
- Text messages use `input.text.append`.
- `say`, `task.updated`, and `error` events are surfaced in the UI.
- Any incoming `computer.commands` are rejected with `computer.input.nack` (`scope: permission`). The iPad client never executes computer input.
- Unencrypted `ws://` is allowed only for loopback development addresses.

## Deliberate limitations

1. The existing Brain server is loopback-first and its owner-only startup mode requires an HMAC pairing proof. This scaffold does not bypass that protection or store a Brain owner token.
2. Remote and LAN connections are intentionally blocked until an authenticated WSS gateway and device-pairing flow exist. Do not expose the existing Brain WebSocket directly to the public internet.
3. `ws://127.0.0.1` on a physical iPad points to the iPad itself, not a Mac or Codespace. It is useful only for simulator/local development unless a local forwarding setup is configured.
4. The app advertises no screen, audio, accessibility, or automation capabilities yet.
5. This is a development foundation, not an App Store-ready release.

## Open in Xcode

Open `STARK.xcodeproj` on a Mac with Xcode 16 or newer, select the `STARK` scheme, choose an iPhone/iPad simulator, then Build. A GitHub Actions workflow is included to build the simulator target on a hosted macOS runner after these files are pushed to GitHub; this avoids needing Xcode inside the Linux Codespace.

Bundle identifier placeholder: `com.vireonlabs.stark`. Before distribution, choose and verify the final bundle identifier, signing team, app icon, privacy disclosures, and support/privacy URLs.

## Next engineering steps

1. Add protocol fixtures and tests against the archived v1 JSON schema.
2. Implement an authenticated gateway with TLS, short-lived device credentials, rate limits, origin policy, replay protection, and session authorization.
3. Add pairing UI and certificate validation for LAN and remote Brain endpoints.
4. Run an end-to-end text-only dry-run against the real Brain.
5. Add native audio only after permission, interruption, and privacy tests.
6. Add screen sharing only through supported iOS/iPadOS APIs and explicit user consent.
