# LineTracker — tennis match tracker for iPhone

Film a match from one corner of the court. The app follows the ball, finds every hit and bounce,
and for each shot gives you its **type** (topspin, flat, slice, lob), its **speed** off the racquet,
how high it went, how far it cleared the net and where it landed. You get a shot list, a landing
chart, per-type averages, serve speeds and a CSV export.

Everything runs on the phone. No account, no server.

---

## 1. Build and run (about 5 minutes)

You need a Mac with **Xcode 16 or newer** and an iPhone on **iOS 17 or newer**.

1. Unzip and open `LineTracker.xcodeproj`.
2. Click the **LineTracker** project in the left sidebar → target **LineTracker** → **Signing & Capabilities**.
   - Team: pick your Apple ID (Personal Team is fine).
   - Bundle Identifier: change `com.yourname.LineTracker` to something unique, e.g. `com.<yourname>.linetracker`.
   - Do the same for the **LineTrackerTests** target.
3. Plug in the iPhone, pick it as the run destination, press **⌘R**.
   - First time only: on the iPhone, **Settings → General → VPN & Device Management** → trust your developer certificate,
     and turn on **Settings → Privacy & Security → Developer Mode** if asked.
4. Run the unit tests with **⌘U** (they run on the simulator or the phone; no camera needed).

The project uses Xcode's folder-synced groups: any file you drop into the `LineTracker/` folder is
part of the app automatically.

The app builds without warnings in Xcode 27.3 (Debug for the simulator, Release for a device) and all
unit tests pass. It has not been run on a real iPhone or on real match video yet: see section 7.

---

## 2. Filming guide

The measurements are only as good as the video. In order of importance:

| What | Do this | Why |
|---|---|---|
| **Keep the phone still** | Clamp it to the fence or a tripod. Never hand-hold. | Calibration assumes the camera never moves. |
| **Whole court in view** | Both baselines, both doubles sidelines, plus ~2 m beyond the sidelines and room above the far baseline for lobs. | A ball out of frame can't be measured; hits out of frame get guessed. |
| **Height** | 2.5–4 m up (top of a fence, a tall tripod, a balcony). | Higher = less ambiguity between "far away" and "high up", so better speed and spin. |
| **Position** | Behind the near baseline, 3–8 m back, at one corner, aimed at the centre of the court. | The corner view sees depth along the court; directly side-on or ground level is much worse. |
| **Orientation** | Landscape. | More court per pixel. |
| **Resolution / frame rate** | Best: **1080p at 120 fps** or **4K at 60 fps**. 240 fps works but the ball is small at 1080p. | See the trade-off below. |
| **Lens** | 1× if the court fits; 0.5× (ultra-wide) if you're close to the court. | Ultra-wide fits everything but makes the far ball tiny. |
| **Light** | Daylight or good floodlights. Avoid low sun shining into the lens. | Fast shutter = sharp ball. The in-app recorder asks for 1/1000 s or faster. |
| **Ball colour** | Normal optic-yellow balls. | The built-in detector looks for that yellow. |

**Frame rate trade-off** (from the simulated tests in section 7):

| Setting | Shots found | Speed error (typical) | Shot type right |
|---|---|---|---|
| 1080p · 120 fps | ~89% | ~6% (most within 15%) | ~100% of found shots |
| 4K · 60 fps | ~80% | ~11% (most within 23%) | 86–100% of found shots |

More frames per second means the hit and bounce moments are pinned down better, which matters
more than resolution, as long as the ball is still at least ~3 pixels wide at the far baseline.
At the far baseline the ball is about 5 px wide in 4K and ~2.5 px in 1080p from a typical corner
position, so with 1080p keep the phone a bit closer or higher.

**Record in the app** (Record a match) when you can: it turns off stabilisation (which crops and
shifts the picture), uses a fast shutter, locks focus and exposure while recording (exposure can be left
automatic in the recorder's menu), and saves the lens's real field of view, which makes the
calibration more accurate. **Importing from Photos** also works. If you filmed in the Camera app's
Slo-mo, tell the app the rate you filmed at on the calibration screen (exported slow-motion clips
can report the wrong rate, which would make every speed wrong).

Long matches: a 1-hour 4K60 video is about 216,000 frames. Analysis reads every one, so expect it to
take a good while (roughly real time to a few times real time depending on the iPhone). Keep the
app open and the phone charging. Start with a 5–10 minute clip to tune things.

---

## 3. Using the app

1. **Record a match** or **Analyse a video from Photos**.
2. **Mark the court.** On a still frame, tap the four outer (doubles) corners in the order asked:
   near-left, near-right, far-right, far-left. "Near" is the baseline closest to the phone; left/right
   are as seen from the phone. Drag any dot to fine-tune it (a magnifier appears). Blue court lines
   are then drawn from the calibration: they should sit on the real lines. If the far end is off,
   **Add a point** (service-line T's and singles corners help). The app shows the camera height and
   lens angle it worked out: a sanity check.
3. Pick **Singles** or **Doubles** (which sidelines count as in), check **Filmed at** (frame rate) and press **Analyse match**. If you leave before that, the video waits
   under **Not analysed yet** on the home screen.
4. **Match screen:** three tabs, **Shots**, **Summary** (counts, rallies, serves, average and top speed per
   type) and **Bounce map**, each for both players or just the near or far one.
5. **Shot screen:** replays the shot with the fitted ball path drawn over the video, so you can see
   whether the app followed the right ball. Shows speed, average speed, highest point, net
   clearance, launch angle, spin estimate, contact height, bounce angle, in/out and confidence.
   If the type is wrong, **change it** there. If nobody hit the ball, tap **Not a real shot**, or swipe the shot
   away in the list. **Undo** shows for a few seconds; later, use ⋯ → **Put back removed shots**.
6. **Settings:** mph or km/h, which detector, all shot-type thresholds, and detection sensitivity.
   After changing shot rules, open a match → ⋯ → **Re-apply shot rules** (instant; no re-scan). Types you
   changed by hand are kept.
7. **Highlights:** ⋯ → **Make a highlight clip** joins the fastest serves, fastest shots or longest rallies into one
   captioned video to share or save.
8. **Progress** (home screen): average and top serve, shot speed and share of shots landing in, match by match. Say
   which end you played for each match; if you changed ends, the numbers mix in some of your opponent's shots.
9. **Export:** ⋯ → **Export shots (CSV)**.

**iPhone Duo and landscape.** With the Duo open, the video and the shot list sit side by side; half open, they
move to either side of the fold, so you can stand the phone up like a laptop. Closed, or on any iPhone held
upright, you get one column. Any iPhone in landscape gets two panes. The layout code is in `UI/AdaptivePanes.swift`.

Videos and analyses live in the app's Documents folder, visible in the Files app under
**On My iPhone → LineTracker**.

---

## 4. How it works

```
video frames ─► ball detector ─► tracker ─► hits & bounces ─► fit a 3D flight per shot ─► type + speed
                 (yellow+motion    (one ball,   (kinks in the     (gravity + air drag +        (rules in
                  or Core ML)      jumps to new  path; bounce =    spin lift, matched to        ShotRules.swift)
                                   3-frame runs) on the ground)    every frame's ball position)
```

1. **Court calibration** (`Core/CameraModel.swift`). The 4+ tapped corners give a homography (court
   plane → image). From it the app solves the camera's focal length, position and angle (a full
   pinhole camera), then refines them by least squares. Now any pixel can be turned into a ray in
   court metres.
2. **Ball detection** (`Detection/`).
   - *Built-in* (default): inside the court area, pixels that are optic-yellow now but were not
     3 frames ago, grouped into small blobs. Big blobs (yellow shirts) are dropped. No model needed.
   - *Core ML* (optional): any YOLO-style detector you add as `BallDetector.mlpackage` (section 5).
     The frame is cut into model-sized tiles so the tiny ball isn't shrunk away.
3. **Tracking** (`Core/BallTracker.swift`). Follows one ball: predicts the next position, takes the
   nearest detection inside a gate, and jumps to a new ball only when it finds three detections in
   a row that line up (random false detections almost never do). Isolated wrong points are removed.
4. **Hits and bounces** (`Core/EventDetector.swift`). A hit or bounce is a *kink* in the ball's
   path. At each frame the app compares a smooth curve with a curve allowed to bend at that frame;
   where bending fits much better than the noise level, there is an event. Each event is then
   tested as a bounce: under the pixel, on the ground, does "same velocity, vertical part flipped
   and both parts reduced" explain the before and after motion? If yes it's a bounce, otherwise a
   hit. Two extra rules: a ball can't bounce twice on one side without a hit in between, and a
   bounce on each side means a hit happened between them (hidden by a racquet or the far player).
   Noise still makes some bounces look like hits. `Core/RallyCleaner.swift` looks for places that break the
   rules of a rally (one player hitting twice in a row, two hits with no time between them, impossible
   speeds), tries the other explanations, and keeps the one that fits the ball's path best.
5. **Shot fitting** (`Core/ShotFitter.swift`, `Core/FlightModel.swift`). For each shot the app
   searches for the start position, start velocity and spin lift that, flown with gravity, air drag
   and Magnus lift, land on the ground at the bounce and pass through the ball's position in
   *every* frame (Levenberg–Marquardt). The flight after the bounce is fitted too, and where it
   meets the next hit gives the next shot its starting point.
6. **Shot type** (`Core/ShotRules.swift`):
   - **Lob:** highest point ≥ 4.5 m, or ≥ 3.5 m with launch angle ≥ 15°.
   - **Topspin:** fitted lift coefficient ≥ 0.10 (the ball dips faster than gravity alone), or a
     net clearance ≥ 1.2 m with lift ≥ 0.04.
   - **Slice:** lift coefficient ≤ −0.05 (backspin holds the ball up).
   - **Flat:** everything else.
   All thresholds are editable in Settings.
7. **Speed:** the fitted speed just after the hit (what a radar gun reads), plus the average speed
   from hit to bounce.

### What to expect, honestly

- **Spin is inferred, not seen.** At 60–240 fps the ball's seams can't be read. The app measures
  how the ball *falls* compared with gravity: topspin pulls it down faster, slice holds it up. This
  works well for clear topspin and slice; a lightly-spun drive sits between and can go either way
  (that's the "flat vs slice" mix-up in the 60 fps numbers).
- **One camera can't see depth directly.** Height and distance come from the court calibration plus
  physics (the ball must land on the ground at the bounce). Shots without a visible bounce
  (volleys, balls out of frame) get *medium* or *low* confidence.
- **Speed is an estimate,** typically within 5–15% at 120 fps when the shot has a clear bounce. A bad
  calibration (corners tapped a few pixels off at the far end) shifts all speeds, so take care there.
- **The simulated results above are best-case:** real video adds shadows, other balls lying on the
  court, players in yellow, and lens distortion. The shot-detail replay with the path drawn on top
  is the quickest way to see whether a real video is being tracked well, and Settings lets you tune
  detection for your court.
- Players are labelled **Near / Far** by court end, not by name; they swap at changeovers.

---

## 5. Optional: add a Core ML ball detector

The built-in detector needs no model. A neural detector copes better with busy backgrounds
(spectators, yellow-green fences) but is much slower over a full match, so it's best for short
clips or tricky courts. Any detection model whose labels include `sports ball` or `tennis ball`
(or that has a single class) will work.

**Easiest: Ultralytics YOLO26 (trained on COCO, which has a "sports ball" class).** On your Mac:

```bash
python3 -m venv yolo && source yolo/bin/activate
pip install "ultralytics[export-coreml]"
yolo export model=yolo26n.pt format=coreml nms=True imgsz=1280
```

This downloads `yolo26n.pt` and writes `yolo26n.mlpackage`. `nms=True` makes the model output boxes
that Apple's Vision framework reads directly. `imgsz=1280` keeps small balls visible (the app tiles
the frame at whatever size the model takes).

Then:

1. Rename it to **`BallDetector.mlpackage`** (keep the `.mlpackage` ending).
2. Drag it into the `LineTracker/` folder in Xcode (tick the LineTracker target).
3. Build and run. In Settings → Ball detection, choose **Core ML model** or **Both**.

Notes:
- Ultralytics models are AGPL-3.0 licensed: fine for a personal or open-source project; a closed
  App Store app needs their commercial licence.
- Ultralytics says Core ML export will later move to a newer "Core AI" format; the command above is
  current as of December 2026.
- A general COCO model was not trained on tiny tennis balls seen from far away. For the best
  results, fine-tune it on frames from your own videos (label the ball in a few hundred frames, e.g.
  with Roboflow or Label Studio, then `yolo train` and export the same way). Research ball trackers
  such as TrackNet (which uses three consecutive frames) are more accurate still, but converting
  them to Core ML needs custom work.

---

## 6. Where things are

```
LineTracker/
  LineTrackerApp.swift        app entry, navigation
  Core/                       pure Swift, no Apple frameworks (unit-tested)
    LinAlg.swift              vectors, 3x3 matrices, solvers, Levenberg–Marquardt
    Court.swift               court dimensions, tap points, court lines
    CameraModel.swift         camera, homography, court calibration
    BallTracker.swift         frame-to-frame ball tracking
    EventDetector.swift       hit and bounce detection
    FlightModel.swift         gravity + drag + Magnus physics (RK4)
    ShotFitter.swift          fits a 3D flight to each shot
    ShotRules.swift           shot-type thresholds  ◄ tune here
    RallyCleaner.swift        removes shots nobody hit
    MatchAnalyzer.swift       the whole pipeline after detection
    Models.swift              Shot, MatchAnalysis, summaries, removing shots
    Highlights.swift          picks the moments for a highlight clip
    ProgressStats.swift       numbers for the Progress screen
  Detection/
    VideoFrameReader.swift    reads frames (handles rotated videos)
    ColorMotionDetector.swift built-in ball detector
    CoreMLBallDetector.swift  optional model-based detector
    AnalysisJob.swift         runs an analysis in the background
  Capture/                    in-app recorder (high fps, no stabilisation, fast shutter, locked exposure)
  Export/                     cuts and captions highlight clips
  Storage/                    settings, saved matches, CSV export
  UI/                         SwiftUI screens (AdaptivePanes.swift = two-pane and iPhone Duo layouts)
  Assets.xcassets             app icon (light, dark, tinted) and accent colour
LineTrackerTests/             unit tests on synthetic shots, rallies and a generated video
Tools/make_icon.swift         redraws the app icon: swift Tools/make_icon.swift
Tools/reference/              Python copy of the core + rally simulator used to test it
```

---

## 7. How it was tested

The algorithms were developed in a line-by-line Python twin (`Tools/reference/sv_ref.py`) and tested against a rally simulator (`sim.py`) that
flies balls with drag and spin, bounces them, hides the ball around contact, adds pixel noise,
random false detections and slightly wrong court taps, and films it from a corner camera 4 m up.
The simulator deliberately uses a different drag value and decaying spin so the fitter isn't
handed the exact answer.

```bash
cd Tools/reference
python3 evalrun.py 120 2.0 16     # frame rate, pixel noise, number of rallies
python3 swift_test_mirror.py      # the same cases as the Swift unit tests
```

Results are saved in `results_60fps.txt` and `results_120fps.txt`. The Swift unit tests
(`⌘U`) check calibration, physics, fitting and event detection on the same kind of data, and one test
films a synthetic rally into a real 1080p 120 fps file and runs the whole app pipeline on it.

Swift results on 40 simulated rallies the cleaner was not tuned on (240 shots, 2 px noise, 10% of frames missed):

| Test | Shots found | Right type | Fake shots | Average speed error |
|---|---|---|---|---|
| 120 fps, without the cleaner | 232 | 225 | 21 | not usable: a few absurd fits |
| **120 fps** | **236** | **235** | **3** | **6.3%** |
| 60 fps, without the cleaner | 203 | 186 | 45 | 8.9% |
| **60 fps** | **213** | **196** | **23** | **9.3%** |

The generated 120 fps video gives 5 of 5 shots, all with the right type, no fakes and 0.9% speed error.
A shot counts as found if its hit time is within 0.10 s.

The ball toss before a serve used to be listed as a shot; `withoutTosses` in `MatchAnalyzer.swift` drops it. The
same change is in `sv_ref.py`, but the Python results files are from before it and have not been re-run.
`RallyCleaner.swift` has no Python twin.

**Still to check on a real iPhone:** recording (the simulator has no camera), a real 120 fps match clip, and
how long a full match takes to analyse.

---

## 8. Troubleshooting

| Problem | Try |
|---|---|
| Blue lines don't match the court | Re-tap the far corners using the magnifier; add the far service-line T. |
| Very few shots found | Lower "Ball yellowness" and "New-yellow change" in Settings (shade, dusk); check the ball is ≥ 3 px wide at the far baseline. |
| Lots of nonsense shots | Raise the yellowness values (yellow clothes/fence), or try the Core ML detector. |
| All speeds look too high or too low by the same factor | Check the frame rate on the calibration screen; re-do the calibration. |
| Topspin/slice/flat split looks off for your game | Adjust the lift thresholds in Settings → Shot rules, then Re-apply. |
| Analysis is slow | Expected on long 4K videos; Built-in detector only; analyse a shorter clip. |
