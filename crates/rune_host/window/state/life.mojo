# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-host/src/window/state/life.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Where a window is in its life: not shown yet, on screen, hidden, or closed for good.

Deviations from Rust:
- `Life` is a struct (a kind tag, plus the payloads `sight` for Shown and `at` for Hidden) because
  Mojo 1.3 enums carry no payloads. Payloads a kind does not use stay at their zero value, so
  `==` compares only what the kind means.
- `hide(stamp: impl FnOnce() -> u64)` takes the stamp value. The caller reads the stamp
  (`reopen::stamp` order) before the call; Mojo 1.3 has no closures. Upstream reads it only when
  the window was shown, so the caller must not treat a read as having side effects.
- The `#[cfg(not(wasm32))]` split is dropped: the port targets native platforms only.
"""

from rune_host.window.state.sight import Cover, Sight


enum LifeKind(Copyable, ImplicitlyCopyable, Equatable):
    # Unopened: not shown yet: created hidden, not created, or its creation failed.
    # Shown: on screen, possibly minimised, and whether anything says none of it shows (sight).
    # Hidden: hidden after it showed, at a reopen stamp (at).
    # Finished: closed without keep_running, or its --frames trace ended: it never shows again.

    case Unopened
    case Shown
    case Hidden
    case Finished


struct Life(Copyable, ImplicitlyCopyable, Equatable, Defaultable):
    """A window's life. Default is Unopened."""

    var kind: LifeKind
    var sight: Sight
    var at: UInt64

    def __init__(out self):
        self.kind = LifeKind.Unopened
        self.sight = Sight.seen()
        self.at = 0

    @staticmethod
    def unopened() -> Life:
        return Life()

    @staticmethod
    def shown_with(sight: Sight) -> Life:
        var r = Life()
        r.kind = LifeKind.Shown
        r.sight = sight
        return r

    @staticmethod
    def hidden_at(at: UInt64) -> Life:
        var r = Life()
        r.kind = LifeKind.Hidden
        r.at = at
        return r

    @staticmethod
    def finished_life() -> Life:
        var r = Life()
        r.kind = LifeKind.Finished
        return r

    def __eq__(self, o: Life) -> Bool:
        if self.kind != o.kind:
            return False
        if self.kind == LifeKind.Shown:
            return self.sight.bits == o.sight.bits
        if self.kind == LifeKind.Hidden:
            return self.at == o.at
        return True

    def __ne__(self, o: Life) -> Bool:
        return not self.__eq__(o)

    def shown(self) -> Bool:
        return self.kind == LifeKind.Shown

    def uncovered(self) -> Bool:
        """Shown, and on screen as far as anything says."""
        return self.kind == LifeKind.Shown and self.sight.bits == 0

    def covered(self) -> Bool:
        return self.kind == LifeKind.Shown and self.sight.covered()

    def covered_by(self, cover: Cover) -> Bool:
        """Shown, and `cover` says none of it shows."""
        return self.kind == LifeKind.Shown and self.sight.has(cover)

    def finished(self) -> Bool:
        return self.kind == LifeKind.Finished

    def hidden_stamp(self) -> Optional[UInt64]:
        """When it last hid, for reopening."""
        if self.kind == LifeKind.Hidden:
            return self.at
        return None

    def show(mut self) -> Bool:
        """Comes on screen, uncovered. False for a window closed for good, which stays closed."""
        if self.finished():
            return False
        self = Life.shown_with(Sight.seen())
        return True

    def show_preserving_system_cover(mut self) -> Bool:
        """Comes on screen, keeping confirmed `Cover::System` on an already-shown window
        (Wayland `xdg_toplevel` v6 `SUSPENDED`). False for a window closed for good."""
        if self.finished():
            return False
        var sight = Sight.seen()
        if self.covered_by(Cover.System):
            sight = Sight.seen().step(Cover.System, True)
        self = Life.shown_with(sight)
        return True

    def hide(mut self, stamp: UInt64):
        """Leaves the screen; a window that wasn't shown keeps its state and stamp. `stamp` is
        the value upstream's `stamp()` closure would return."""
        if self.shown():
            self = Life.hidden_at(stamp)

    def cover(mut self, cover: Cover, on: Bool) -> Bool:
        """`cover` starts or stops saying a shown window can't be seen. Returns whether it was
        covered. A window off screen has nothing to cover: showing uncovers it."""
        if self.kind != LifeKind.Shown:
            return False
        var was = self.sight.covered()
        self.sight = self.sight.step(cover, on)
        return was

    def finish(mut self):
        self = Life.finished_life()

    def fail_create(mut self, keep_running: Bool, shown: Bool) -> Bool:
        """What a failed window creation does to a host's life: an app that didn't ask to stay
        alive without a window and has never created one finishes so the run ends with the error;
        otherwise the life stays so a later open can retry."""
        if not keep_running and not shown:
            self.finish()
            return True
        return False

    def closes(self, keep_running: Bool, exists: Bool) -> Bool:
        """Whether a close runs `App::on_close`: the window is shown, or it isn't and
        `keep_running` doesn't keep it. A window hidden without its native window closes as one
        that kept it does; one never created (`exists`) has nothing to close."""
        if self.kind == LifeKind.Shown:
            return True
        if self.kind == LifeKind.Hidden:
            return not keep_running
        if self.kind == LifeKind.Unopened:
            return exists and not keep_running
        return False
