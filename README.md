# EyeLevel

A macOS menu-bar app that watches whether your eyes are level and shows a small
silent banner above every app when your head stays tilted. It's meant to break the
habit of working with your head tilted.

- The built-in camera is read about 4 times a second. Apple's Vision framework finds both
  eyes, and the app measures the angle of the line between them. Frames stay in memory
  and are never saved or sent anywhere.
- **Calibrate** once while sitting straight (this runs on its own at first launch). After
  that only the tilt away from that position counts, so a slightly crooked camera or
  uneven eyes don't trigger warnings.
- The warning appears after the tilt lasts the set delay (3 s by default) at more than
  the set angle (6° by default). It clears once you're back within 1.5° under that angle.
- The camera stops while paused, while the screen is locked and while the Mac sleeps.

## Build

```sh
./build.sh            # build/EyeLevel.app
./build.sh --install  # copy to ~/Applications and start it
swift test            # tilt logic tests
```

The app is ad-hoc signed, so macOS may ask for camera access again after a rebuild.

Menu: Pause, Recalibrate, warning angle, delay, "Swap left / right" (if the banner says the
wrong side), Open at login.

Code: `Sources/EyeLevelCore/Tilt.swift` holds the angle, smoothing and warning rules (with tests),
`Camera.swift` does capture and Vision, `Banner.swift` is the overlay, and `main.swift` has the menu and settings.
