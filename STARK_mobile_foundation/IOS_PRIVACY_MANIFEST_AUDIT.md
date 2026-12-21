# STARK iOS privacy-manifest audit checkpoint

Date: 21 Dec 2026  
Audited source head: `5dabaaa035592b404adcbf16b2eb2b7601855fa0`  
Build evidence: iOS Push workflow run [50814257709](https://github.com/vireon724-arch/STARK/actions/runs/50814257709), successful on the audited source head. The uploaded `stark-unsigned-ios-builds` artifact was inspected.

## App-owned privacy manifest

The built Debug and Release `STARK.app` bundles both contain `PrivacyInfo.xcprivacy`. The source manifest declares:

- `NSPrivacyAccessedAPICategoryFileTimestamp` with reason `C617.1`.
- `NSPrivacyAccessedAPICategoryUserDefaults` with reason `CA92.1`.

These correspond to the app-source inventory already recorded for file metadata/attributes and app-private `UserDefaults` use. The existing CI step validates the plist and checks both declarations in both configurations.

## Bundled llama framework

Both built app configurations contain `Frameworks/llama.framework` (bundle identifier `org.ggml.llama`, executable `llama`). Neither built framework bundle contains its own `PrivacyInfo.xcprivacy`; the app-level manifest is not a substitute for a framework's own declaration if that framework uses Apple's required-reason APIs.

The upstream `mattt/llama.swift` repository at tag `3.0.0` has no `PrivacyInfo.xcprivacy` in its tracked source tree. Its package manifest identifies the binary target as the `llama-cpp` XCFramework from llama.cpp release `b12359`. This is useful inventory evidence, but it is not proof that the binary contains no required-reason API usage.

## Remaining evidence gap

The project declares a Swift package minimum version of 3.0.0 with an up-to-next-major requirement, but does not commit a `Package.resolved` lockfile. The exact resolved package revision for the inspected CI build is therefore not preserved in the repository. The XCFramework binary's complete contents and API-use profile have not been independently source-audited or attested by its publisher.

Before treating the dependency privacy audit as fully closed:
1. Preserve the exact resolved Swift package revision in a committed `Package.resolved` file.
2. Inspect the exact resolved `llama.swift` package and the embedded `llama.framework` binary for required-reason API use.
3. Obtain or add a valid framework-level privacy manifest if the framework uses any required-reason API, then rerun both Debug and Release archive/build validation.

No app-level privacy declaration has been added speculatively for the third-party binary. No claim is made here that the third-party privacy review is complete.

## Release boundary

The CI artifact is unsigned. This audit does not establish signing, installability, physical iPad acceptance, host deployment acceptance, or App Store readiness.
