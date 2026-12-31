# libmitsuha6

libmitsuha6 draws the waves of [Mitsuha Six](https://github.com/ryannair05/MitsuhaSix). It has
one receiver per process. AudioSnapshotServer2
performs audio capture and DSP once, in one system process
([which one](https://github.com/ryannair05/AudioSnapshotServer2/blob/master/docs/audio-capture.md) depends on the iOS version).

The public audio lifecycle is deliberately small:

```objc
view.audioFeatureMode = MSHFAudioFeatureModeWaveform; // or Spectrum
[view start];
[view stop];
```

`start` registers the view once it is attached to a window. `stop` unregisters
it immediately. Views are held weakly by the shared hub.

AudioSnapshotServer2, libmitsuha6 and Mitsuha Six are updated together: each needs
the others in its own version.

## Building

```sh
make package
```
