# Audio Feature Protocol

Decode the fixed MSH2 loopback datagram format.

## Transport and byte order

The server binds UDP `127.0.0.1:44333`; clients bind ephemeral loopback ports.
All integers and four-byte IEEE-style floats are encoded little-endian. Packet
bytes are decoded field-by-field; `MSHFPacketHeader` is a host-order result and
is never overlaid onto untrusted bytes. Packets are at most 1,024 bytes.
The `MSH2` marker identifies this fixed wire schema; a future incompatible
schema must use a new marker and package major version.

## Header

| Offset | Size | Field |
| ---: | ---: | --- |
| 0 | 4 | ASCII magic `MSH2` |
| 4 | 2 | message type |
| 6 | 2 | exact payload length |
| 8 | 8 | client session ID |
| 16 | 8 | server instance ID |
| 24 | 8 | datagram/request sequence |

## Messages

`Subscribe` has an 8-byte payload: feature mask at 0, requested rate at 4,
and grace seconds at 6. Rates are 5–60 Hz. Grace is either 0 or 10 seconds.
`Unsubscribe` has no payload. `Feature` starts with this 28-byte prefix:

| Offset | Size | Field |
| ---: | ---: | --- |
| 0 | 8 | stream epoch |
| 8 | 4 | present feature mask |
| 12 | 4 | status mask |
| 16 | 4 | sample rate |
| 20 | 4 | RMS |
| 24 | 4 | peak |

The prefix is followed by 64 signed waveform floats when the waveform mask is
present and then 64 normalized spectrum floats when the spectrum mask is
present. The fixed counts are implied by the mask. Feature masks are waveform
`1<<0` and spectrum `1<<1`; both bits may be present when one process has views
using both modes. Waveform-only and spectrum-only payloads are 284 bytes;
combined payloads are 540 bytes. Status masks are silence, clipping,
discontinuity, nonfinite input, and system mix at bits 0 through 4.

## Identity and restart behavior

A client chooses a nonzero random session ID and refreshes its idempotent
subscription every five seconds. The server expires it after fifteen seconds.
The server chooses a new nonzero instance ID each time its host process loads
the tweak, and puts it on every feature. A changed instance resets client
sequence tracking, for a UI process that outlives a restart of the host
process. Requests leave the field zero and the server ignores it: a client may
still know the instance from before the restart, and must be let in.

A client connects its socket to the server, so the kernel drops what anyone else
sends to it. It checks a packet's lengths and identity, but not its values: the
server replaces samples that can't be audio before it analyzes them, and keeps
waveforms within -1...1 and spectra within 0...1.

Request sequences reject duplicate or stale control packets. Feature sequences
reject duplicate and out-of-order datagrams and are not retransmitted. A stream
epoch changes when the capture source or its format changes. While nothing is audible,
the server repeats one silent frame every two seconds. A client that gets no frame for
three hides its waves. The system mix status is set when
the source is the whole output mix (iOS 15-17) and clear when it is the Now
Playing app alone (iOS 18 and later).
