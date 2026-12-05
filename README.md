# EyeLevel

**[orshih6.github.io/eyelevel](https://orshih6.github.io/eyelevel/)** · [Download for Mac](https://github.com/orshih6/eyelevel/releases/latest/download/EyeLevel.zip)

<p align="center"><img src="docs/assets/panel-straight.png" width="300" alt="The EyeLevel panel"></p>

A macOS menu-bar app that checks whether your head is straight and shows a small silent
banner above every app when it stays off. It catches two things: **tilt**, a lean toward a
shoulder, and **turn**, the head pointing to one side while your eyes still look at the screen.
It's meant to break the habit of working with your head crooked.

## Using it

- **First launch** opens a welcome window that explains what the camera is used for, then
  asks for camera access (and, if you leave the box ticked, adds EyeLevel to login items).
- **Click the head in the menu bar** for the panel: a live 3D head with a status chip
  ("Looking straight", "Tilted right"…), a tilt and a turn meter with the green zone where it
  counts as straight, today's score ring with warnings and your habit, the last 7 days, and
  buttons for your own straight position, Progress, Pause and Settings. The line under the
  name says when the next check is ("Next check in 0:42").
- **Right-click the head** for a short menu: Pause, Show Progress, Settings, Quit.
- **Settings** (gear in the panel): *General* (open at login, angles in the menu bar, how
  often to check, pause), *Detection* (tilt and turn limits as sliders, warn-after delay,
  what straight means, swap left/right), *About*.

- **Short checks, not a camera that's always on.** Once a minute the built-in camera opens
  for about 2 seconds (most of it waiting for exposure to settle) and reads the head 4 times a
  second; the middle reading counts. macOS shows its green camera pill only during that check,
  and the app uses almost no power in between. Apple's Vision framework finds the eyes and
  the nose. Frames stay in memory and are never saved or sent anywhere.
- **If a check finds the head off,** the camera stays on so the warning can appear and clear
  as usual, and closes again 2 s after you're straight. If you're still warned after 15 s it
  closes anyway and the warning stays up until a later check finds you straight, so the pill
  doesn't stay on for someone who sits turned.
- **Check every** in the menu: 30 s, 1 min (default), 2 min, 5 min, or **Live**, which keeps
  the camera on all the time (the green pill stays, about 25% of one core while running).
  "Use my position as straight…" always opens the camera for its 3.5 s.
- **Tilt** is the angle of the line between the eyes.
- **Turn** is how far the nose sits beside the midpoint of the eyes, measured along the eye
  line so leaning doesn't change it, and converted to approximate degrees. Vision's own yaw
  angle isn't used: at small angles it's mostly noise, and it didn't change sign when the
  image was mirrored.
- **No calibration needed.** Straight is the real straight: eyes level, nose pointing at the
  camera. It doesn't learn from how you usually sit, because that would learn the habit.
  If the laptop sits off to your side, use "Straight means → Use my position as straight…".
- A warning appears (after a check found the problem) once it lasts the set delay (3 s by default) at more than the
  set angle (tilt 6°, turn 5° by default). It clears once you're back within 1.5° under that
  angle.
- The camera stops while paused, while the screen is locked and while the Mac sleeps.

## 3D head

- **Menu bar:** a small real 3D head (SceneKit, rendered offscreen) shows the last check
  (and moves live while the camera is on),
  like your reflection, and turns orange during a warning. At 22 px small angles are hard to
  see, so the little head moves twice as far as your real head. The numbers next to it are real.
  It's redrawn only when it moves half a degree or more.
- **Top of the panel:** a bigger live 3D head with shoulders, at real angles. Behind it is a
  green "straight" head, so a green edge shows where straight would be.
- **Up and down** (nodding) is shown on the panel's head only: it nods with you, and a small
  badge says "Up 8°", "Down 8°" or "Level". It comes from Vision's face pitch and is for
  information only: no limit, no warning, not counted in the score, and the menu-bar head
  doesn't nod. "Use my position as straight…" also saves it, so with a laptop camera below
  your eyes the head shows level in your own position.

## Progress

- **Panel:** today's score as a ring, warnings, your most common habit ("Mostly tilted
  right") and a bar per day for the last week. Click it for the full window.
- **Progress** opens a window with:
  - today's score next to yesterday's
  - a bar per day for the last 7 or 30 days
  - the chosen day hour by hour, so you can see when it gets worse
  - where the time went: straight, tilted left/right, turned left/right, and warnings
- Only numbers are kept: seconds per hour in `~/Library/Application Support/EyeLevel/stats.json`,
  for a year. It's written every minute and when the app quits. Time counts only while a
  face is in view, and "off" means past the warning angle, whether or not the warning had
  shown yet. A day needs at least a minute at the laptop to get a score.

## Build

```sh
./build.sh            # build/EyeLevel.app
./build.sh --install  # copy to ~/Applications and start it
swift test            # tilt logic tests
swift scripts/make-icon.swift   # redraws Resources/AppIcon.icns
.build/debug/EyeLevel --snapshots /tmp/shots   # every window as PNG (light + dark), sample data
```

The project page is `docs/index.html` (GitHub Pages, served from `docs/`); its screenshots
come from `--snapshots` (made-up sample data). Other launch flags: `--welcome` (show the welcome window again), `--panel`, `--settings`, `--progress`.

The app is ad-hoc signed, so macOS may ask for camera access again after a rebuild.

The menu bar shows live tilt and turn next to the icon (e.g. `tilt R3°  turn L1°`; switch off in Settings → General).

Code: `Sources/EyeLevelCore/Tilt.swift` holds the angle, smoothing and warning rules (with tests),
`Camera.swift` does capture and Vision, `Banner.swift` is the overlay, `main.swift` runs the
checks and feeds `Model.swift`, which the SwiftUI panel (`Panel.swift`), `Settings.swift`,
`Onboarding.swift` and `Progress.swift` show. `Snapshots.swift` is the `--snapshots` dev aid.

## License

MIT, see [LICENSE](LICENSE).
