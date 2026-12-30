# Validation

Environment: macOS 27.2 (26B123), Apple Silicon, Xcode 27.2, Swift 6.4.2. One attached display; usable frame in Accessibility points: x=63, y=33, width=1449, height=949.

## Completed

### Live keyboard and placement checks on macOS 27.3.1

On a single display with usable bounds (61, 33, 1451, 949), Option–Space followed by V, E, then V produced the expected frames on the first press each time. The fixture recorded (142, 86, 1290, 844), (61, 33, 726, 475), then (142, 86, 1290, 844). The diagnostic restored the starting frame and matched 19 of 20 saved placements. The mixed resize from a wide, short window to a narrower, taller one stopped 52 points short of the requested height.

The subsequent driver revision shrinks only the dimensions that need room, moves the window, then grows it. On the updated shortcut build, **all 20 placements matched** and the original frame was restored. The fixture recorded the previously failing N placement at (383, 33, 806, 949). Option–Space followed by V, E and Shift–V delivered to the panel produced the expected frames. All 21 automated tests passed. A V event directed to the fixture process did not trigger the grid. Physical keyboard delivery in iTerm2 remains unverified. These checks compare OpenTile with its requested frames. Divvy measurements are still pending.

### Activation, Dock behavior and icon update

- `./scripts/test.sh` with access to the macOS display session: **19 tests passed, zero failures, zero skips** (12 core tests plus 7 native AppKit regression tests). In a sandbox without a display connection the 7 AppKit checks skip explicitly.
- Native regression checks cover grid presentation when window access fails, second-activation dismissal, Escape dismissal, placement failures staying in the grid, reopen routing, global-shortcut failure routing, and explicit Settings remaining under accessory activation policy.
- Tests inject a failing window driver and do not inspect or reposition any external window.
- The rebuilt app was opened in Finder and visually inspected: it displayed the tile grid and an inline Accessibility message rather than Settings.
- Both app bundles declare `LSUIElement=true`; both use accessory activation policy. The validation fixture no longer switches to regular Dock-visible mode.
- The generated icon master retains alpha. All 10 standard icon representations (16 through 1024 pixels) were checked, and the 128-pixel representation was visually inspected. Both bundles include a valid `.icns` resource and `CFBundleIconFile` entry.
- Release build and strict signature verification passed for both bundles. On this restricted host `iconutil` required execution outside the sandbox to assemble the icon container.

### Initial implementation checks

- `./scripts/test.sh`: 12 XCTest cases passed, zero failures. Coverage includes inclusive cell bounds, 2× subdivisions, odd dimensions, negative monitor origins, edge/gap margins, invalid geometry, all grid sizes 1–10 and their subdivisions, binary archive and URL import, truncated archives, modifier normalization, duplicate keys, preference keys/defaults, JSON round trip and invalid configurations.
- `./scripts/build-app.sh`: release app and validation fixture build successfully.
- `codesign --verify --deep --strict build/OpenTile.app`: passed. Local ad-hoc signature only; no Developer ID notarization.
- `plutil -lint build/OpenTile.app/Contents/Info.plist`: passed.
- Native settings, shortcut list and shortcut editor opened and visually inspected. Recorder Escape cancellation preserves the original key. Cancel leaves the imported selection unchanged.
- The actual local Divvy archive imported all 20 shortcuts. An independent Python comparison verified every physical key code, modifier mask, enabled/global flag, row/column bound and subdivision against the original archive. Activation remains Option–Space.
- Permission denial produces an actionable error rather than silently attempting placement.
- Temporary Divvy changes were restored: margins off, persistent panel off, monitor cycling off, preview on, edge margins 10. No shortcut was altered. Divvy may persist explicit values equal to its previous defaults.

## Live acceptance and parity: pending

These are **not** covered by the passing unit tests:

1. Re-enable window control for the current build using the [permission instructions](../README.md#build-and-run). macOS invalidates an ad-hoc signed app's grant when its binary changes. Computer Use cannot control System Settings on this host, so the user must do this step.
2. Open `build/OpenTileFixture.app`. In OpenTile → Settings → More → Diagnostics, run **Validate placements on test fixture**. This uses the production Accessibility driver for all saved placements, records expected/actual frames in `~/Library/Application Support/OpenTile/validation.json`, and restores the fixture frame. It verifies driver acceptance, not Divvy parity.
3. Click the fixture physically and apply Divvy Option–Space then E. The fixture records its own actual frame to ignored `.local/fixture.jsonl`. Compare all 20 Divvy placements against OpenTile. The UI tool's targeted inputs do not reliably change the system's foreground app, so attempts to resize the fixture have not yet yielded a measured Divvy frame.
4. Alternatively, with user approval, use the foreground Finder build-folder window. Diagnostics → Inspect active window saves its original frame and measures subsequent frames; Restore inspected window returns it to that frame.
5. Verify rounding and margins against Divvy, then correct any discrepancies. Current arithmetic is provisional until compared with live Divvy results.
6. Exercise actual global/local shortcut delivery, mouse selection, preview, Option subdivision, Command ±, Shift dismissal, global conflicts, CRUD persistence, login registration and configuration export/import.
7. Validate physical multiple-display cycling, full-screen Spaces, minimum-size constraints and nonstandard apps on suitable systems. No second display or Office-specific Automation compatibility has been validated here.

Do not describe this prerelease as exact-placement compatible or fully validated until these live checks pass.
