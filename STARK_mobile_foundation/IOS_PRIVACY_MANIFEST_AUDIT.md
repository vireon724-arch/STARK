# STARK iOS privacy-manifest audit checkpoint

Date: 21 Dec 2026  
Audited source head: `835afc6ef94631d8d2e924bbaaf69eb4bf9ad319`  
Successful exact-head iOS CI: [run #50821440600](https://github.com/vireon724-arch/STARK/actions/runs/50821440600). The same commit's Windows host acceptance run [#50821440535](https://github.com/vireon724-arch/STARK/actions/runs/50821440535) also passed.

## App-owned privacy manifest

The successful Debug and Release `STARK.app` bundles both contain `PrivacyInfo.xcprivacy`. The manifest declares:

- `NSPrivacyAccessedAPICategoryFileTimestamp` with reason `C617.1`.
- `NSPrivacyAccessedAPICategoryUserDefaults` with reason `CA92.1`.

The app-source inventory maps these to app-private file metadata/attributes and `UserDefaults` use. CI validates the manifest in both configurations.

## Exact resolved llama.swift dependency

The successful CI job log records `llama.swift` version `3.2.0`. Its upstream tag resolves to commit `9861a4eff0d3f492f878139312c1fbc2fc68678b`. A SwiftPM `Package.resolved` lockfile has now been committed at:

`STARK_mobile_foundation/mobile/ios/STARK.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved`

The upstream `llama.swift` 3.2.0 package manifest declares the `llama-cpp` binary target as the llama.cpp `b13368` XCFramework, with checksum:

`00ecc2c07b9f3c8fbbc428015e11757b431eec126ef8761b5f67dc18fa40fef6`

The pinned llama.cpp `b13368` source tree has no tracked `PrivacyInfo.xcprivacy`. The built app's embedded `llama.framework` also has no framework-level privacy manifest in either Debug or Release. The binary is present as `org.ggml.llama` / `llama` and targets iOS 16.4.

A basic strings scan of the embedded binary did not find the app's specific `UserDefaults` / Foundation file timestamp identifiers. This scan is only supporting evidence; it is not a complete binary API-use analysis and cannot prove absence of every required-reason API.

## Audit conclusion

- App-owned manifest: **verified in both build configurations**.
- Dependency identity/version/revision: **captured and locked**.
- Upstream source-tree manifest inventory: **no manifest found**.
- Embedded framework manifest: **no manifest found**.
- Third-party binary required-reason API assessment: **targeted source and Debug/Release binary inspection found no direct imports of Apple's listed FileTimestamp APIs and no matching Foundation file-metadata selectors**. The SDK is not named on Apple's mandatory SDK list. This is a provisional pass for the inspected build, not a complete runtime certification; the signed archive privacy report remains outstanding. Do not add an empty or speculative framework manifest.

## Targeted exact-tag source review — 21 Dec 2026

A targeted source review was performed against the exact llama.cpp b13368 Git tree (7b923e60af99239b876f33c192b736623ab573cf), rather than the moving default branch.

- src/llama-mmap.cpp:425 contains an fstat(fd, &file_stats) call inside the #ifdef __linux__ direct-I/O helper. That helper is excluded from the iOS build path; it is not evidence that the iOS framework calls fstat.
- ggml/src/ggml-metal/ggml-metal-device.m:428 calls -[NSFileManager attributesOfItemAtPath:error:] while checking whether a discovered Metal library path is a symbolic link. The code reads NSFileType from the returned attributes; it does not read creation/modification dates or file size at this call site.
- Apple's FileTimestamp required-reason API list names APIs such as stat, fstat, lstat, getattrlist, and date-key accessors. It does not list attributesOfItemAtPath:error: by name. This source finding therefore does not by itself justify adding a FileTimestamp declaration to the framework manifest.
- The targeted source review is not a complete whole-tree build-configuration proof and cannot certify every symbol in the distributed prebuilt XCFramework. It narrows the uncertainty but does not close the binary-level audit.

Exact source references:
- https://github.com/ggml-org/llama.cpp/blob/7b923e60af99239b876f33c192b736623ab573cf/src/llama-mmap.cpp#L419-L437
- https://github.com/ggml-org/llama.cpp/blob/7b923e60af99239b876f33c192b736623ab573cf/ggml/src/ggml-metal/ggml-metal-device.m#L414-L449
- Apple FileTimestamp required-reason API list: https://developer.apple.com/documentation/bundleresources/app-privacy-configuration/nsprivacyaccessedapitypes/nsprivacyaccessedapitype
## CI artifact binary inspection — run #731

The unsigned iOS artifact from [run #50824658721](https://github.com/vireon724-arch/STARK/actions/runs/50824658721) was downloaded and inspected locally. Artifact ZIP SHA-256: `773e1d0aa79af67c3beb0ce9b0a264c89a9ec4e5941a4c1cfabb2676af5a2717`.

- Debug and Release embedded `llama.framework/llama` binaries have identical SHA-256: `3b70fd6d0b4058ced1748dbe0b09292dbc985aa331c351fa2f4bb4df2e40af03`.
- Mach-O symbol and bind-table scans found no direct imports for `stat`, `fstat`, `lstat`, `getattrlist`, `getattrlistbulk`, `fgetattrlist`, or `getattrlistat`.
- The Objective-C selector scan found no `attributesOfItemAtPath:error:`, file modification/creation date selectors, or related date-key strings in the embedded framework executable.
- The framework links Foundation, Metal, Accelerate, libc++, libSystem, CoreFoundation, and libobjc. No network framework is listed among its direct dynamic-library dependencies.

These are static binary observations, not a proof of every runtime behavior or of every possible indirect OS call. They provide stronger evidence than the earlier strings-only scan but do not replace the signed-archive privacy report.
## Release boundary

The CI build is unsigned. This audit does not establish signing, installability, physical iPad acceptance, host deployment acceptance, or App Store readiness.

## Apple policy cross-check — 21 Dec 2026

The current Apple documentation distinguishes two cases:

1. A third-party SDK must include its own manifest if it is on Apple's mandatory SDK list, or if it uses required-reason APIs, collects covered data, enables the app to collect such data, or contacts tracking domains.
2. If a required-reason API is used by the third-party SDK, the SDK's own manifest must declare it; the containing app's manifest cannot substitute for the SDK's declaration.

Apple's current mandatory SDK list does not name `llama.swift`, `llama.cpp`, or `ggml` (checked against the published list on 21 Dec 2026). Therefore, the framework's missing manifest alone does not establish a violation of the named-SDK-list rule. It also does not prove that the framework is exempt: the required-reason API and data-collection criteria still apply.

References:
- Apple, Privacy manifest files: https://developer.apple.com/documentation/bundleresources/privacy-manifest-files
- Apple, Describing use of required reason API: https://developer.apple.com/documentation/bundleresources/describing-use-of-required-reason-api
- Apple, Third-party SDK requirements and current mandatory SDK list: https://developer.apple.com/support/third-party-sdk-requirements/

## Remaining evidence needed to close this audit

- Obtain an upstream/vendor statement or a source/build-level API inventory for the exact `llama.cpp b13368` XCFramework that establishes whether it uses any required-reason API or collects covered data.
- If it does, obtain an upstream-corrected XCFramework containing its own valid manifest (and required signature if applicable), then rebuild and inspect the embedded framework bundle.
- If it does not, retain the vendor/source evidence and repeat the archive privacy report on the signed release archive.

**Current disposition: provisional source/binary audit pass for the inspected llama.cpp b13368 build; final release privacy acceptance remains pending the signed archive privacy report.** No framework manifest was added because the targeted exact-tag source review and both embedded Mach-O binary scans did not identify a direct required-reason API use. Do not add an empty or speculative framework manifest merely to make the bundle appear complete.
