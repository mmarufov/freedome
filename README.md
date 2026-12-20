# Vesper

Draw a line through the sky and a koi will play it back. Draw a second line across the first, then strum them both like harp strings.

![Vesper’s opening screen with three koi above a sunset lake, five instrument colors and an Eclipse button](docs/images/opening.jpg)

## Play it on your Mac

You'll need an **Apple silicon Mac running macOS 15 or later**, a recent Xcode toolchain with Swift 6 and the macOS SDK, and a writable folder for the checkout.

```sh
git clone https://github.com/mmarufov/freedome.git
cd freedome
./build.sh
open Vesper.app
```

The script builds and signs the app locally. Vesper compiles its Metal shaders at launch and synthesizes the sound on your Mac. No sample packs, microphone, account or network connection are needed to play.

## Your first duet

1. Draw a short upward hook and let go. Higher points play higher notes. Listen for a wandering koi to answer during the rest.
2. Draw a long, low arc underneath. Press **P** to keep both paths visible. Hold **Option** and pull the middle of the arc up. The melody changes while its timing stays in place.
3. Right-drag across the lines. Try the same sweep higher up, then lower down. Each crossing sounds the note at that spot.

| A harp of rain | Eclipse |
| --- | --- |
| ![Five colored strings stretching across the lake, with sparks where a sweep plucked them](docs/images/harp.jpg) | ![Koi circling the dark sun above the lake as lanterns rise into the night sky](docs/images/eclipse.jpg) |
| Choose **Studies → A harp of rain** and sweep sideways through all five voices. | Press **Space** for a 32-second performance. Keep drawing, or press **Space** again to bring back the sun. |

The other two studies, **Paper wings** and **Two moons**, explore counterpoint and loops. All three are editable. **⌘Z** takes you back to your previous score immediately after loading a study.

### Field guide

| Control | What it does |
| --- | --- |
| Drag · Click | Draw a repeating phrase, or release a lantern to call the wandering koi. |
| Right-drag | Gather the koi and pluck any path you cross. On a trackpad, use a secondary click and drag. |
| Option-drag · Esc | Reshape one path, or cancel the pull. |
| 1–5 | Choose silk, bamboo, crystal, felt or glass. The voice advances after each stroke. |
| ⌘Z or Delete · ⇧⌘Z · ⌘K | Undo, redo or clear the sky. An eighth phrase replaces the oldest. Undo can restore it. |
| P · M · H · F | Toggle paths, live sound, controls or full screen. |
| ? | Open the field guide. Click to close it. |
| ⌘S · ⌘O | Save a named `.vesper` score or open one from inside Vesper. |
| ⌘P · ⌘E | Save a PNG without controls or export an MP4 with sound. Press ⌘E again or Esc to cancel the film. |
| ⇧⌘K | Reveal the Keepsakes folder in Finder. |

### What the film remembers

**⌘P** captures the scene as it looks now. **⌘E** takes a copy of the score and performs a fresh eclipse, including the soundtrack even if live sound is muted. The film runs for 34 seconds at 1600 × 1000, 30 fps, with 48 kHz stereo audio. Live plucks, lanterns, pointer movement and edits made during export stay out of that film.

Vesper writes prints, films and the hidden autosave `.last.vesper` to **Keepsakes** beside the app. Moving the app leaves that folder behind. A score stores paths, voices, timing offsets and the sound setting. Opening a different set of paths backs up your current nonempty score. Undo keeps up to 48 edits in memory, so save favorite variations before quitting.

## How a line becomes music

[Score.swift](Sources/Score.swift) samples each stroke at 129 evenly spaced points along its length. The length sets the phrase duration, so drawing the same shape slowly or quickly gives it the same rhythm. [World.swift](Sources/World.swift) places it on a 16-beat loop at 84 BPM. Height sets pitch, horizontal position sets stereo placement and bends add accents.

A fast sweep can jump over a string between pointer events. [Weave.swift](Sources/Weave.swift) tests the entire segment between events against every path. At each crossing it starts a traveling ripple and sends a note to the [synthesizer](Sources/Sound.swift). Try strumming all five strings in one motion.

<details>
<summary>Inside the renderer, audio engine and film exporter</summary>

- [Koi.swift](Sources/Koi.swift) builds fins and scales around a 48-link spine. The [Metal material](Shaders/Koi.metal) follows the body through turns so the pigment stays on the fish.
- [Land.swift](Sources/Land.swift) builds the ridges, pines, roofs and boats from seeded geometry. The [renderer](Sources/Renderer.swift) reflects the landscape in the lake, draws the moving meshes and diffuses the highlights before adding grain.
- [Sound.swift](Sources/Sound.swift) passes notes through a bounded queue to an AVAudioEngine source node. Each voice has its own resonances and decay. The echoes cross the stereo field in time with the score.
- [Movie.swift](Sources/Movie.swift) advances two copies of the same score at 90 ticks per second. The audio and video encoders can work ahead of each other without changing musical time. Vesper moves the temporary file into place only after encoding succeeds.

Design references include [Yellowtail](https://www.flong.com/archive/projects/yellowtail/index.html) for repeated gestures, [Craig Reynolds’ steering behaviors](https://www.red3d.com/cwr/papers/1999/gdc99steer.html) for movement and [The Kiso Mountains in Snow](https://www.metmuseum.org/art/collection/search/36545) for landscape depth. The project generates the scenery, koi, [Dock icon](Tools/Icon.swift) and audio in code.

</details>

## Verify the build

Run `./verify.sh` in a logged-in Mac desktop session with Metal available. It rebuilds the app, verifies its ad hoc signature, opens a silent test window, checks drawing and editing, renders eight scenes, exercises the offline audio engine, then exports and decodes a film. The [scene checks](Tests/StudioCheck.swift) produced the images above using Vesper's renderer and its AppKit controls. Outputs go under `.context/tmp/`, including about 70 MB per test movie. Rebuilding also keeps the previous app there.

The suite passed on an Apple M5 Pro with macOS 27.3 and Swift 6.4.4. It checks synthesized audio offline. Speaker playback, device switching and other Macs remain unverified. The local build is ad hoc signed and has no Developer ID notarization. Landscape windows work best. Tight turns can carry fins beyond the frame, and heavy rendering loads can slow the live musical clock.
