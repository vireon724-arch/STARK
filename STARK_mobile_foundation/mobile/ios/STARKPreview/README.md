# STARK native UI preview

This folder contains a simulator-only fixture used to render the production SwiftUI interface on a GitHub-hosted macOS iPad Simulator.

## What is real in this preview

- `ContentView.swift` is the production STARK home-screen SwiftUI view.
- The permissions, pairing administration, and remote Brain screens are compiled from their production SwiftUI source files.
- The simulator target uses the production networking, pairing, endpoint-validation, and permission UI source files.

## What is intentionally simulated

`PreviewLocalBrainService.swift` replaces only the local model service for this preview target. It does not import llama.swift, download the GGUF model, or run inference. The preview must never be described as proof of offline model operation, secure pairing against a live host, or physical iPad performance.

The production iOS app target and its local AI runtime are unchanged by this preview target.

## Screenshots

The GitHub Actions workflow `.github/workflows/stark-ui-preview.yml` builds and launches this target on an iPad Simulator and uploads:
- `01-onboarding.png`
- `02-home.png`

Open the workflow run in GitHub Actions and download the `stark-native-swiftui-preview` artifact. Artifacts are retained for seven days.

## Buyer demonstration

Share the repository and the successful simulator workflow run as engineering evidence. Share the screenshots as a UI preview only. Do not represent the simulator fixture as an installable production build. A buyer who needs a hands-on app test still needs a signed installable build and a separate physical-device acceptance test.
