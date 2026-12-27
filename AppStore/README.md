# OpenBook App Store releases

The [1.0.0 submission](1.0.0/Release.md) includes the exact PNGs sent to Apple
in `Screenshots/` and their unframed simulator sources in `Captures/`.
Keep these folders immutable for each submitted version. Reuse an existing set
by reference when the UI has not changed. These files are outside the app targets.

## Rebuild the artwork

Run from the repository root on macOS with Xcode selected. This path needs
neither a simulator nor a login.

```sh
AppStore/Scripts/render.sh
diff -qr AppStore/1.0.0/Screenshots .build/appstore/Screenshots
```

The renderer accepts optional input and output directories. It checks the
source dimensions and writes 21 PNGs. Different macOS font or PNG encoders
can change the bytes. Review the rendered result before replacing any artwork.

## Capture a new version

Use two dedicated, booted simulators in portrait with default text size,
standard display zoom and no keyboard overlay. Use an iPhone at 1320 × 2868
and a 13-inch iPad at 2064 × 2752. The original devices were iPhone 18 Pro Max
and iPad Pro 13-inch (M5). Use Python 3 and Xcode with the iOS simulator SDK.

```sh
xcrun simctl list devices booted
AppStore/Scripts/capture.sh IPHONE_UDID IPAD_UDID
```

Replace both arguments with the corresponding simulator identifiers. The
script clears simulator status bar overrides and removes the dedicated
`.storeproofs` app on exit. It leaves the regular OpenBook installation alone.

- `build-demo.sh` builds an isolated Debug copy in `.build/appstore/`.
  The demo uses synthetic REST responses derived from test fixtures, a
  random session placeholder and a local media server on 127.0.0.1 port 46873.
  No real instance, reviewer account or signing credentials are needed.
- `Demo/prepare.py` checks the source locations used for demo setup. If they
  change, update the demo templates. Never archive the demo copy.
- `capture.sh` launches one scene at a time in Italian, English and Finnish.
  The last line names a fresh directory containing Captures and Screenshots.
  Check for incomplete loads, orientation, localization, and the iPad sheet
  crop before copying either directory into a new release folder.
- Edit headlines and framing in `Scripts/Render.swift`. The current design
  uses two lines, an indigo accent, a pale background and no logo.

Keep private contacts and review credentials exclusively in the appropriate
App Store Connect fields. Store correspondence, review notes, submission links
and recording references locally in `AppStore/Private/<version>/`. Git ignores
this directory. Keep public release records limited to general guidance,
distribution settings and synthetic artwork. Do not commit logs, archives or
generated projects.
