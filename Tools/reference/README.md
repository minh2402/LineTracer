# Reference implementation and simulator

- `sv_ref.py` — Python twin of `LineTracker/Core` (calibration, tracker, hit/bounce detection,
  flight fitting, shot rules). The Swift files were written from it; change both together.
  `RallyCleaner.swift` is Swift only.
- `sim.py` — synthetic rallies: serve with toss, then flat/topspin/slice/lob shots flown with
  drag + Magnus, bounced, returned; corner camera; noisy detections with misses, false positives
  and the ball hidden around contact.
- `evalrun.py FPS NOISE_PX N_RALLIES` — end-to-end accuracy: shots found, speed error, shot-type
  confusion. Uses 4 CPU cores.
- `swift_test_mirror.py` — the cases in `LineTrackerTests`, run through the Python twin.
- `results_60fps.txt`, `results_120fps.txt` — the last runs, from before `without_tosses` was added.

Needs only Python 3 and numpy (`pip install numpy`).
