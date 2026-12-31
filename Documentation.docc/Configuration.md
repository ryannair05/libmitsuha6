# Configuration

Configure Mitsuha views from the trusted local property-list domain.

Application keys are stored as `MSHF<Application><Key>`, then mapped to the
lower-camel-case keys below. Configuration and reload are main-thread-only.

A value of the wrong type, or a number that isn't finite or reaches a million,
counts as missing.

| Key | Plist type | Default | Range / values | Live update | Recreation |
| --- | --- | --- | --- | --- | --- |
| `enabled` | Boolean | `true` | Boolean | yes | no |
| `style` | Integer | `0` | 0 Jello, 1 Bar, 2 Line, 3 Dot, 4 Siri | no | yes |
| `colorMode` | Integer | `0` | 0 artwork, 1 RGB, 2 fixed | partial | mode changes recreate layers |
| `waveOffset` | Number | `0` | view-local Y points | yes | no |
| `waveOffsetOffset` | Number | `0` | additional Y points | yes | no |
| `dynamicColorAlpha` | Number | `0.7` | recommended 0...1 | yes | no |
| `waveColor` | String | gray | RGB hex with optional `:alpha` | yes | no |
| `fps` | Number | `30` | 5...60 Hz, raised to a divisor of 60 | yes | no |
| `numberOfPoints` | Integer | `8` | 4...32 | yes | no |
| `gain` | Number | `50` | finite appearance multiplier | yes | no |
| `sensitivity` | Number | `1` | finite appearance multiplier | yes | no |
| `limiter` | Number | `0` | positive absolute clamp; 0 disables | yes | no |
| `enableFFT` | Boolean | `false` | waveform/spectrum | yes | no |
| `keepsAudioCaptureWarm` | Boolean | `false` | 0 or 10-second source grace | yes | no |
| `barSpacing` | Number | `5` | points | no | yes |
| `barCornerRadius` | Number | `0` | points, clamped by geometry | no | yes |
| `lineThickness` | Number | `5` | points | no | yes |

The warm option keeps only source discovery and selection alive. PCM copying,
analysis, and networking stop when no subscriber remains, and a returning
subscriber starts from fresh samples.
