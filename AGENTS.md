# AGENTS.md

## Build and documentation

- Package: `make package`
- DocC: `xcrun docc convert Documentation.docc --fallback-display-name libmitsuhaforever --fallback-bundle-identifier com.ryannair05.libmitsuhaforever --fallback-bundle-version 2.0.0 --output-path .docc-build`
- Physical-device validation is required for rendering, lifecycle, and mixed
  Objective-C/Swift arm64e loading.

## Contracts

- Public view/configuration and all UIKit/QuartzCore mutations are main-thread
  operations. The hub queue exclusively owns socket and subscription state.
- Preserve Objective-C selectors and the public headers under `public/`; this
  package is an ABI dependency of app and SpringBoard tweaks.
- A view exclusively owns its backing layer tree. Style or layer-count changes
  require renderer recreation; supported appearance changes may apply live.
- Do not introduce MediaRemote or SpringBoard-only policy into this library.
- The library performs no runtime logging; validate through host behavior and
  the AudioSnapshotServer2 device probe.

Read the DocC articles before changing architecture:

- `Documentation.docc/Architecture.md`
- `Documentation.docc/ThreadingAndRealTimeSafety.md`
- `Documentation.docc/RenderingPipeline.md`
- `Documentation.docc/AudioFeatureProtocol.md`
- `Documentation.docc/Configuration.md`
- `Documentation.docc/MigrationAndCompatibility.md`
