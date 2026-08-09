# Rendering Pipeline

Follow a feature frame from normalized values to animated paths.

## Coordinates

The origin is the view's upper-left corner and positive Y points down.
`waveOffset` is a view-local Y coordinate in points. Siri reflection is a path
operation with `y' = 2 × waveOffset − y`; layer transforms are always identity.

Waveform mode preserves the legacy fixed-position signed samples. Spectrum
mode maps the complete logarithmic band range, including both endpoints, to
the configured 4–32 visual points. Gain, sensitivity, and the optional limiter
are appearance controls applied after resampling.

## Motion and history

Feature frames enter a fixed timestamped history. Multiwave renderers sample
that history at 0, 250, and 500 milliseconds instead of scheduling delayed
main-queue blocks. Line, Jello, and Siri paths interpolate for 150 milliseconds;
batched Bar and Dot paths interpolate for 250 milliseconds. Each update begins
at presentation-layer geometry and replaces one keyed animation.

History and animations reset after a stream epoch change, delivery gap,
discontinuity, point-count change, bounds change, baseline change, feature-mode
change, start/stop reset, or renderer recreation.
