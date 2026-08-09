# ``libmitsuhaforever``

Create audio-reactive visualizer views backed by AudioSnapshotServer2.

## Overview

The library shares one loopback receiver and one display link per UI process.
Each running ``MSHFView`` requests waveform or spectrum features, while audio
capture and analysis remain inside `mediaserverd`. Views are held weakly and
all view, layer, history, and configuration updates occur on the main thread.

## Topics

### Creating a visualizer

- ``MSHFConfig``
- ``MSHFView``

### Rendering styles

- ``MSHFJelloView``
- ``MSHFBarView``
- ``MSHFLineView``
- ``MSHFDotView``
- ``MSHFSiriView``

### Audio configuration

- ``MSHFAudioFeatureMode``

### Architecture

- <doc:Architecture>
- <doc:RenderingPipeline>
- <doc:ThreadingAndRealTimeSafety>
- <doc:AudioFeatureProtocol>
- <doc:Configuration>
- <doc:MigrationAndCompatibility>
