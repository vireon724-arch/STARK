# STARK — one-session Mac/Xcode install guide

This guide is for installing the current STARK iPad app on the owner's physical iPad using a borrowed Apple-silicon Mac and a free Apple Personal Team. It does not create an IPA for distribution and does not require a paid Apple Developer Program membership.

## Before borrowing the Mac

Ask the owner to confirm:
- Apple-silicon Mac (M1 or later), power adapter, and at least 25 GB free disk space.
- macOS version: Apple menu → About This Mac.
- Xcode is already installed and opens successfully; record Xcode → About Xcode version.
- Reliable internet is available for Swift Package resolution and the first build.

Use Apple's Xcode system-requirements table to match the installed Xcode to macOS. Do not assume the newest Xcode will run on every macOS version. As of this guide's review, Xcode 27.3 requires macOS Tahoe 26.6 or later; Xcode 26.3 supports macOS Sequoia 15.6 through Tahoe 26.x. Check Apple's live table before the session:
https://developer.apple.com/xcode/system-requirements/

If Xcode is absent or incompatible, a short borrowing session may not be enough to download/install Xcode and all platform components. Arrange a longer session rather than rushing.

## Bring

- The physical iPad that will run STARK, unlocked.
- A known-good USB data cable (not charge-only) and charger.
- Access to the user's own Apple Account. Keep the account owner and parent/guardian present.
- GitHub access to `vireon724-arch/STARK`.

Do not give the Mac owner your Apple Account password or verification codes. Do not paste credentials, certificates, private keys, or provisioning profiles into ChatGPT or commit them to GitHub. Afterward, remove the Apple Account from Xcode on the borrowed Mac and sign out of GitHub if appropriate.

## Install/run using Xcode

1. Clone `https://github.com/vireon724-arch/STARK.git` and check out branch `stark/ipad-local-brain-v1`.
2. Open `STARK_mobile_foundation/mobile/ios/STARK.xcodeproj`.
3. Wait for Swift Package resolution to finish. Confirm the pinned `llama.swift` dependency resolves without changing `Package.resolved`.
4. Connect and unlock the iPad. Accept the iPad's Trust prompt. In Xcode, open Window → Devices and Simulators and confirm the iPad appears.
5. In Xcode → Settings → Accounts, add the user's Apple Account. A free account should show a Personal Team when available.
6. Select the `STARK` scheme and the connected iPad as the run destination.
7. In the project target's Signing & Capabilities, enable Automatically manage signing and select the Personal Team. Keep the existing bundle identifier `com.vireonlabs.stark`; if Apple reports it is unavailable, choose a unique identifier and use it consistently for this local build.
8. If Xcode asks to register the device or create a development profile, follow the Xcode prompts. Resolve signing errors before proceeding; do not disable signing.
9. Choose Product → Build, then Product → Run. Confirm STARK launches on the iPad. Keep the Xcode build log if the build fails.

Apple's official physical-device signing and run instructions:
https://developer.apple.com/documentation/Xcode/running-your-app-on-simulated-or-physical-devices

## First physical-device acceptance pass

Do not treat a successful install or simulator preview as proof of local AI readiness. On the iPad, record pass/fail and any error for each item:

- App launches and onboarding/home screens render.
- Model download is explicitly user initiated; progress is visible.
- Download completes and the app validates the expected SHA-256:
  `d2387ca2dbfee2ffabce7120d3770dadca0b293052bc2f0e138fdc940d9bc7b5`.
- Interrupt a download once, resume it, and confirm final integrity validation.
- Enable Airplane Mode after model installation; send a prompt and confirm inference still works locally.
- Record approximate first-token and response latency; do not assume simulator performance represents iPad performance.
- Observe memory pressure, heat, and battery behavior during a short session. Stop if the device reports a temperature warning or becomes unusually hot.
- Load/unload the model repeatedly and confirm the app remains responsive.
- Check pairing only with a host you control; verify enrollment, owner approval, rejection/revocation, and reconnect behavior.
- Background and foreground the app and confirm the expected reconnect/lifecycle behavior.

The Qwen model is about 1.28 GB. Leave adequate free iPad storage before starting. Keep the app foregrounded during the initial download for the most reliable result.

## Free Personal Team limitations

Apple documents that Personal Team App IDs, registered devices, and provisioning profiles expire after 7 days. A profile used to install the app expires after 7 days; Xcode must rebuild and reinstall the app after expiry. This is for personal testing, not TestFlight or public distribution:
https://developer.apple.com/help/account/basics/about-your-developer-account/

## What this does not prove

- It does not produce a paid-membership/TestFlight distribution build.
- It does not validate host deployment or remote WSS exposure.
- It does not complete the signed-archive privacy report or release review.
- Physical-device measurements must be recorded from the actual iPad; CI and simulator results are not substitutes.

Do not merge the PR or describe STARK as production-ready until the outstanding acceptance gates are reviewed.
