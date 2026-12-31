# Threading and Real-Time Safety

Keep every operation on its designated execution context.

## Data flow

```text
AudioUnit render thread (iOS 15-17) -> fixed-capacity rings -> serial control queue
  or ATAudioTap AudioQueue (iOS 18+) -> serial control queue
  -> loopback UDP (out-of-process) or direct MSHFLocalServer callback (in-process)
  -> libmitsuha6 hub queue (targets server control queue when in-process)
  -> CADisplayLink on the main run loop (latest frame only)
  -> one Core Animation transaction for all views
```

The AudioUnit render callback belongs to AudioSnapshotServer2. It may only
validate immutable source state, downmix into preallocated storage, publish a
descriptor with lock-free atomics, and return. It must never allocate, block,
dispatch, log, query AudioUnit properties, access Objective-C objects, perform
FFT work, or use sockets.

The libmitsuha6 hub queue exclusively owns its socket, protocol parser,
subscription state, and lease timers. It publishes complete feature frames
under a small unfair lock, where a newer frame replaces one not yet read. The
display link holds that lock only while copying the newest fixed-size frame, then
moves the weakly registered views in one Core Animation transaction. It pauses
when nothing moves, and the next published frame wakes it. Neither queue
synchronously waits for the other.

The hub groups queue-confined transport/session fields separately from its
main-thread registry and configuration fields. The latest-frame slot is
invalidated whenever the active subscription starts or stops (both on the main
thread when the last active view unregisters and on the hub queue), preventing a
coalesced frame from crossing subscription lifetimes.

Every public view/configuration call and all UIKit, QuartzCore, point-history,
and renderer mutations are main-thread-only, and nothing forwards a call from
another thread. The exceptions are ``MSHFAverageColorOfImage`` and
``MSHFAverageColorOfImageData``, which read a picture and belong on a
background queue. A serial one keeps the newest color last.
