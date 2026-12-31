# AGENTS.md

This branch, `dev-tools`, is `main` plus `Tests` and this file. Change everything else on `main`, then
`git switch dev-tools && git merge main`. Never merge it into `main`.

## Build and documentation

- Package: `make package`
- DocC: `xcrun docc convert Documentation.docc --fallback-display-name libmitsuhaforever --fallback-bundle-identifier com.ryannair05.libmitsuhaforever --fallback-bundle-version 2.2 --output-path .docc-build`
- Tests: `Tests/run.sh` in a booted Simulator. They draw every style with broken and extreme settings.
- Physical-device validation is required for rendering, lifecycle, and mixed
  Objective-C/Swift arm64e loading.

## Contracts

- Public view/configuration and all UIKit/QuartzCore mutations are main-thread
  operations. The hub queue exclusively owns socket and subscription state.
- Preserve Objective-C selectors and the public headers under `public/`; this
  package is an ABI dependency of app and SpringBoard tweaks.
- A view exclusively owns its backing layer tree. Style or layer-count changes
  require renderer recreation; supported appearance changes may apply live.
- Read pixels only from a bitmap context with an explicit format. `UIGraphicsImageRenderer`
  chooses its own, usually BGRA, which swaps red and blue.
- Do not introduce MediaRemote or SpringBoard-only policy into this library.
- Preferences can hold anything. A number that isn't finite crashes whoever shows the waves, so read them only through
  `MSHFConfig.number(_:_:)`.
- The library performs no runtime logging; validate through host behavior and
  the AudioSnapshotServer2 device probe.

- Cost is composited frames and commits, not path or DSP work: read "What a wave costs" in `RenderingPipeline.md` first.
- Keep one hub per process, fixed-size view, point and history storage, and delivery of only the latest frame.
- Declare a fixed array and every loop or wrap over it with the same `enum` constant. Nothing else catches an overflow.

Read the DocC articles before changing architecture:

- `Documentation.docc/Architecture.md`
- `Documentation.docc/ThreadingAndRealTimeSafety.md`
- `Documentation.docc/RenderingPipeline.md`
- `Documentation.docc/AudioFeatureProtocol.md`
- `Documentation.docc/Configuration.md`
