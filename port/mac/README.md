# Hello window

From the repository root, run `port/mac/run.sh` on macOS with Pixi and the Xcode Command Line Tools installed. Click the switch in the 320 × 200 window to toggle Lights off and Lights on. Close the window to exit.

The Mojo runtime rebuilds the Hello element tree, computes layout, and paints a 320 × 200 premultiplied BGRA buffer for each toggle. The AppKit shim displays a copy as a `CGImage` in a `CALayer`. It passes primary-button press and release coordinates to Mojo, which checks both against the laid-out switch and dispatches its press handler.

- `port/mac/run.sh --self-test` opens the window, sends synthetic AppKit mouse events to the window, checks the layer image through 20 toggles, and checks that each redraw reaches the layer in under 16 ms. Run it in an interactive macOS login session.
- `port/mac/run.sh --test-cpu` exercises the same hit test, state changes, and CPU renderer without opening a window. It checks the frame bytes and the 16 ms budget over 20 toggles.
