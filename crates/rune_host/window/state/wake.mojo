# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-host/src/window/state/wake.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""What a drain of other threads' requests asks of the window: one decision, WakeWork, from
the window as the drain finds it and what its updates found.

Deviation: upstream takes `minimized: impl FnOnce() -> bool` and calls it only when the answer
could be a frame. Mojo 1.3 has no closures, so the caller passes the already-read `minimized`
flag. The caller must read it only when the answer could be a frame (it is a pure read, so the
decision is the same either way)."""


enum WakeWork(Copyable, ImplicitlyCopyable, Equatable):
    # What a drain asks of the window:
    # Nothing: the drain neither polls nor draws.
    # HiddenFrame: a hidden launcher renders what changed into its cached frame, paced (refresh_hidden).
    # CoveredFrame: a shown window that can't draw (covered, or minimised) runs its turn without a
    #   drawable (covered_frame).
    # Paint: a shown window draws.

    case Nothing
    case HiddenFrame
    case CoveredFrame
    case Paint


struct WakeFacts(Copyable, ImplicitlyCopyable, Defaultable):
    """The window as a drain finds it, and what its updates found."""

    # window: the window exists to be asked.
    # launcher: a macOS launcher, which keeps a cached frame while hidden.
    # visible: it shows now (Life::shown).
    # was_shown: it showed when the drain began, before this turn's requests.
    # changed: an update changed state the view reads.
    # quiet: only updates that changed nothing woke it.
    # covered: the shown window is covered (Life::covered).

    var window: Bool
    var launcher: Bool
    var visible: Bool
    var was_shown: Bool
    var changed: Bool
    var quiet: Bool
    var covered: Bool

    def __init__(
        out self,
        window: Bool = False,
        launcher: Bool = False,
        visible: Bool = False,
        was_shown: Bool = False,
        changed: Bool = False,
        quiet: Bool = False,
        covered: Bool = False,
    ):
        self.window = window
        self.launcher = launcher
        self.visible = visible
        self.was_shown = was_shown
        self.changed = changed
        self.quiet = quiet
        self.covered = covered


def wake_work_of(f: WakeFacts, minimized: Bool) -> WakeWork:
    """What this drain asks of the window, decided once. A hidden launcher renders a change into
    its cached frame however quiet the turn; any other window draws only for a turn that is
    not quiet. A window that can't draw (covered, or minimised) runs its turn without a
    drawable, and a launcher's cached frame is paced. `minimized` is the caller's read of the
    window, needed only when the answer could be a frame."""
    if not f.window:
        return WakeWork.Nothing
    if f.launcher and not f.visible:
        if f.changed:
            return WakeWork.HiddenFrame
        return WakeWork.Nothing
    if f.quiet:
        return WakeWork.Nothing
    # A shown launcher also draws as it shows; any other window draws because it shows.
    var asked: Bool
    if f.launcher:
        asked = f.changed or (f.was_shown and f.visible)
    else:
        asked = f.visible
    if not asked:
        return WakeWork.Nothing
    if (not f.launcher and f.covered) or minimized:
        return WakeWork.CoveredFrame
    return WakeWork.Paint
