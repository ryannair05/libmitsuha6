# Architecture

Understand the boundary between capture, transport, and rendering.

## Overview

AudioSnapshotServer2 observes one selected `mcmx` output mix inside
`mediaserverd`. It reduces PCM to fixed-size waveform and spectrum arrays and
sends only those features over loopback UDP. No raw PCM reaches this library.

Within each UI process, one audio hub owns the socket, subscription lease,
latest-frame coalescing, and display link. It computes the union of feature
masks and the highest requested rate across active views. Views are weakly
registered, receive frames on the main thread, and own their entire layer tree.

`start()` expresses intent to receive features. Registration is deferred until
the view has a window. `stop()` unregisters immediately and only the visual
fade continues. Application targets decide when playback or surface lifecycle
makes a view eligible; the library does not import SpringBoard policy.
