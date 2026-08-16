# Threading and Real-Time Safety

Keep every operation on its designated execution context.

## Data flow

```text
AudioUnit render thread
  -> fixed-capacity sample/descriptor rings
  -> serial analysis/control queue
  -> loopback UDP
  -> libmitsuha6 hub queue
  -> main queue
  -> per-view display-link rendering
```

The AudioUnit render callback belongs to AudioSnapshotServer2. It may only
validate immutable source state, downmix into preallocated storage, publish a
descriptor with lock-free atomics, and return. It must never allocate, block,
dispatch, log, query AudioUnit properties, access Objective-C objects, perform
FFT work, or use sockets.

The libmitsuha6 hub queue exclusively owns its socket, protocol parser,
subscription state, and lease timers. It publishes complete feature frames
under a small unfair lock and coalesces packets so at most one main delivery is
outstanding. The main block holds that lock only while copying the newest
fixed-size frame, applies the copy to weakly registered views after unlocking,
and schedules one more delivery only if the generation advanced. Neither queue
synchronously waits for the other.

The hub groups queue-confined transport/session fields separately from its
main-thread registry, display-link, and configuration fields. A subscription
epoch invalidates the latest-frame slot whenever the active subscription starts
or stops, preventing a coalesced frame from crossing subscription lifetimes.

Every public view/configuration call and all UIKit, QuartzCore, point-history,
and renderer mutations are main-thread-only. `start()` and `stop()` accept
off-main calls for compatibility by forwarding them to main, but callers
should not depend on that forwarding for ordering.
