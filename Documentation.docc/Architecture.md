# Architecture

Understand the boundary between capture, transport, and rendering.

## Overview

AudioSnapshotServer2 captures the playing audio in one system process: the
output mix in `mediaserverd` (iOS 15-16) or `audiomxd` (iOS 17), or the Now
Playing app from SpringBoard (iOS 18 and later). It reduces PCM to fixed-size waveform and spectrum arrays and
sends only those features over loopback UDP. No raw PCM reaches this library.

Within each UI process, one audio hub owns the transport, subscription lease,
and latest-frame coalescing. When hosted in the same process as the server
(SpringBoard on iOS 18+), it delivers `MSHFFeatureFrame` directly by function
call on the server's control queue without a socket or renewal timer; otherwise
it uses loopback UDP. It computes the union of feature masks and the highest
requested rate across active views. Views are weakly registered, are moved on the
main thread by the hub's one display link, and own their entire layer tree.

`start()` expresses intent to receive features. Registration is deferred until
the view has a window. `stop()` unregisters immediately and only the visual
fade continues. Application targets decide when playback or surface lifecycle
makes a view eligible; the library does not import SpringBoard policy.
