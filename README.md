# libmitsuha6

libmitsuha6 is the presentation library used by [Mitsuha Six](https://github.com/ryannair05/MitsuhaSix). It now uses
one process-wide loopback receiver and display link, while AudioSnapshotServer2
performs audio capture and DSP once inside `mediaserverd`.

The public audio lifecycle is deliberately small:

```objc
view.audioFeatureMode = MSHFAudioFeatureModeWaveform; // or Spectrum
[view start];
[view stop];
```

`start` registers the view once it is attached to a window. `stop` unregisters
it immediately. Views are held weakly by the shared hub. The older raw audio
source, processing delegates, and exposed point buffers are not part of v2.

AudioSnapshotServer2 2.x is required. Version 2 is not compatible
with v1 package combinations.

## Building

```sh
make package
```