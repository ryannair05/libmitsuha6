# Rendering Pipeline

Follow a feature frame from normalized values to animated paths.

## Coordinates

The origin is the view's upper-left corner and positive Y points down.
`waveOffset` is a view-local Y coordinate in points. Siri reflection is a path
operation with `y' = 2 × waveOffset − y`; layer transforms are always identity.

Waveform mode shows signed samples at fixed positions. Spectrum
mode maps the complete logarithmic band range, including both endpoints, to
the configured 4–32 visual points. Gain, sensitivity, and the optional limiter
are appearance controls applied after resampling.

## Motion and history

Audio and motion have separate clocks. Every visual point is a critically damped
spring. A feature frame only sets where the springs are heading; one
`CADisplayLink` for all views moves them on every animation frame and sets the
layers directly, without Core Animation animations. So the motion is as even as
the display, however unevenly blocks of audio arrive, and it never stops between
two of them. A point's speed carries over to its next target, so it doesn't jerk.

`mshf_stiffness` is the springs' angular frequency. 32 for Line, Jello and Siri
and 14 for Bar and Dot give the wave heights of 150 and 250 ms ease-out
animations. A frame's time is when its audio arrived, and
`mshf_advanceTo:` moves the springs up to there before it sets new targets.

Multiwave renderers read a fixed timestamped history of the moved points 0, 250
and 500 milliseconds back. Redraws below a 0.15 pt deadband are skipped, and the
display link pauses once every view is at rest.

## What a wave costs

Measured on iOS 27.2.1 in an emulator: nearly all of it is the render server's
fixed price for every frame it composites, about the same for a 10 pt square as
for a full wave, wherever it is. Drawing the path is a few percent of that. So:

- Composite fewer frames. `preferredFramesPerSecond` is raised to the next rate
  that divides 60, which 60 and 120 Hz displays both show evenly: 24 becomes 30.
- Draw all views in one transaction, at the fastest one's rate. Views with their
  own rhythm would cost a composited frame each.
- Don't ask for audio more than 30 times a second. The springs fill in the rest.
- Don't draw what nobody sees: ``MSHFView/pause()`` freezes a covered view.

Jello splits its fill into a wavy `CAShapeLayer` strip above a static solid
`CALayer` (using exact Porter-Duff source-over compositing for normal mode and
screen-blended static layers for Siri mode) so Core Animation never
re-rasterizes the solid body or invalidates backdrop blurs beneath it. Bar and
Dot move plain `CALayer` bounds and positions rather than rasterizing paths, and
a bar is split like Jello. `mshf_reach` is where the moving part ends. It goes down
with a loud peak at once and comes back up seconds later.

To measure, count composited frames with `CARenderServerGetFrameCounter`. In the
emulator `backboardd`'s CPU time says little, because it waits for the GPU busily.

A host may resize a view on every frame, with an animation or under a finger.
`mshf_fitGeometry` then only moves the points sideways and lays the layers out
anew. A host that scales a view with its `transform` gets `mshf_reach` on an edge
between pixels all the same: two translucent layers that meet inside of a pixel
show a line there.

History and motion reset after a point-count change, baseline change,
feature-mode change, start/stop reset, or renderer recreation; stream-epoch and
discontinuity transitions are bridged smoothly by the springs.
