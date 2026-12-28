# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-host/src/window/state/reveal.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Bringing a window on screen: one transition whose effects differ only in what each reveal asks
for (focus, restoring a minimised window, whether the frame shown is already drawn).

Deviations from Rust:
- Payload enums are flat: `RevealEffect` is a kind plus one flag (`focus` for OrderIn, `live` for
  Shown, False otherwise); `Found` is a kind plus `minimized` and `covered`; `ResumeAction` is a
  kind plus `reveal`. Mojo 1.3 has no payload enums.
- `Effects` comes from rune_core.machine; `Effects.extend` takes an `Effects`, so the Rust array
  literals are pushed one by one, in the same order.
- `found_for_window` and `resume_action` take the same inputs; the `cfg(not(wasm32))` split is
  dropped (native platforms only).
- `cfg!(target_os = "macos")` is `CompilationTarget.is_macos()`.
"""

from std.sys import CompilationTarget
from rune_core.machine import Effects
from rune_host.window.state.sight import Cover
from rune_host.window.state.life import Life


enum Reveal(Copyable, ImplicitlyCopyable, Equatable):
    # Show: no focus, and a minimised window stays minimised.
    # Open: restores a minimised window and focuses it (also `activate`).
    # Cached: a launcher shows the frame it kept rendering while hidden, and takes the keys.

    case Show
    case Open
    case Cached


enum FoundKind(Copyable, ImplicitlyCopyable, Equatable):
    # Missing: no native window: never created, released while hidden, or unmapped (Wayland).
    # Hidden: a window off screen: hidden, or not shown yet.
    # Shown: on screen, covered or not, minimised or not.
    # ShownSuspended: an existing Wayland toplevel with confirmed Cover::System (SUSPENDED).

    case Missing
    case Hidden
    case Shown
    case ShownSuspended


struct Found(Copyable, ImplicitlyCopyable, Equatable):
    """The window as a reveal finds it. `minimized` is the platform's answer, which on macOS
    stays true into a deminiaturize. `covered` is meaningful only for Shown."""

    var kind: FoundKind
    var minimized: Bool
    var covered: Bool

    def __init__(out self, kind: FoundKind, minimized: Bool = False, covered: Bool = False):
        self.kind = kind
        self.minimized = minimized
        self.covered = covered

    def __eq__(self, o: Found) -> Bool:
        if self.kind != o.kind:
            return False
        if self.kind == FoundKind.Hidden:
            return self.minimized == o.minimized
        if self.kind == FoundKind.Shown:
            return self.minimized == o.minimized and self.covered == o.covered
        return True


enum RevealEffectKind(Copyable, ImplicitlyCopyable, Equatable):
    # ReadSystem: re-reads the accent and scroller style.
    # Build: builds what changed while the window was away and takes its new height.
    # ApplyFrame: applies a pending window frame request at once.
    # Place: applies a placement request.
    # Create: creates the window, which comes on screen as it opens.
    # OrderIn: orders the window in; flag = focus.
    # Unminimize: restores a minimised window.
    # Settle: paints the settled state in the first frame.
    # Shown: on screen and uncovered; flag = live.
    # KeepSystemCover: keeps an existing Wayland window's Cover::System intact.
    # CancelTimerFrame: the frame a resting wake asked for won't stand for its poll.
    # Number: publishes the native window number.
    # Focus: focuses it, or activates it with the open's token.
    # Redraw: a redraw.
    # RedrawIfMoving: asks for a frame only when the frame left motion running.

    case ReadSystem
    case Build
    case ApplyFrame
    case Place
    case Create
    case OrderIn
    case Unminimize
    case Settle
    case Shown
    case KeepSystemCover
    case CancelTimerFrame
    case Number
    case Focus
    case Redraw
    case RedrawIfMoving


struct RevealEffect(Copyable, ImplicitlyCopyable, Equatable):
    var kind: RevealEffectKind
    var flag: Bool

    def __init__(out self, kind: RevealEffectKind, flag: Bool = False):
        self.kind = kind
        self.flag = flag

    def __eq__(self, o: RevealEffect) -> Bool:
        return self.kind == o.kind and self.flag == o.flag


def _push(mut acc: Effects[RevealEffect], kind: RevealEffectKind):
    acc.push(RevealEffect(kind))


def effects_of(reveal: Reveal, found: Found) -> Effects[RevealEffect]:
    """What a reveal does, in order (`Reveal::effects`)."""
    var acc = Effects[RevealEffect]()
    if found.kind == FoundKind.Missing:
        if reveal != Reveal.Cached:
            _push(acc, RevealEffectKind.ReadSystem)
            _push(acc, RevealEffectKind.Create)
        return acc^
    if found.kind == FoundKind.ShownSuspended:
        if reveal == Reveal.Cached:
            acc.push(RevealEffect(RevealEffectKind.OrderIn, True))
            acc.push(RevealEffect(RevealEffectKind.Shown, True))
            _push(acc, RevealEffectKind.CancelTimerFrame)
            _push(acc, RevealEffectKind.Number)
            _push(acc, RevealEffectKind.RedrawIfMoving)
        else:
            _push(acc, RevealEffectKind.ReadSystem)
            _push(acc, RevealEffectKind.Place)
            _push(acc, RevealEffectKind.KeepSystemCover)
            _push(acc, RevealEffectKind.CancelTimerFrame)
            _push(acc, RevealEffectKind.Number)
            if reveal == Reveal.Open:
                _push(acc, RevealEffectKind.Focus)
        return acc^

    var hidden = found.kind == FoundKind.Hidden
    var covered = found.kind == FoundKind.Shown and found.covered
    var minimized = found.minimized

    if reveal == Reveal.Cached:
        if hidden:
            _push(acc, RevealEffectKind.ApplyFrame)
            _push(acc, RevealEffectKind.Place)
        acc.push(RevealEffect(RevealEffectKind.OrderIn, True))
        acc.push(RevealEffect(RevealEffectKind.Shown, True))
        _push(acc, RevealEffectKind.CancelTimerFrame)
        _push(acc, RevealEffectKind.Number)
        _push(acc, RevealEffectKind.RedrawIfMoving)
        return acc^

    var restores = reveal == Reveal.Open and minimized
    _push(acc, RevealEffectKind.ReadSystem)
    if hidden or restores:
        _push(acc, RevealEffectKind.Build)
    _push(acc, RevealEffectKind.Place)
    if hidden:
        acc.push(RevealEffect(RevealEffectKind.OrderIn, False))
    if restores:
        _push(acc, RevealEffectKind.Unminimize)
    if hidden or covered or restores:
        _push(acc, RevealEffectKind.Settle)
    # A minimised window doesn't draw (on macOS occlusion says so instead).
    var stays_minimized = minimized and not restores and not CompilationTarget.is_macos()
    acc.push(RevealEffect(RevealEffectKind.Shown, not stays_minimized))
    _push(acc, RevealEffectKind.CancelTimerFrame)
    _push(acc, RevealEffectKind.Number)
    if reveal == Reveal.Open:
        _push(acc, RevealEffectKind.Focus)
    _push(acc, RevealEffectKind.Redraw)
    return acc^


def found_for_window(life: Life, minimized: Bool, native_visible: Bool, wayland: Bool) -> Found:
    """Classifies an existing native window for `effects_of`. A shown window whose native handle
    is no longer visible maps to Hidden so reveal orders it back in. On Wayland, a shown toplevel
    with confirmed Cover::System maps to ShownSuspended."""
    if life.shown() and not native_visible:
        return Found(FoundKind.Hidden, minimized=minimized)
    if life.shown() and wayland and life.covered_by(Cover.System):
        return Found(FoundKind.ShownSuspended)
    if life.shown():
        return Found(FoundKind.Shown, minimized=minimized, covered=life.covered())
    return Found(FoundKind.Hidden, minimized=minimized)


enum ResumeKind(Copyable, ImplicitlyCopyable, Equatable):
    # Launcher: a macOS launcher panel, created hidden with its cached frame prepared.
    # Open: create the native window at launch.
    # Defer: defer native window creation until the first open() or show().

    case Launcher
    case Open
    case Defer


struct ResumeAction(Copyable, ImplicitlyCopyable, Equatable):
    """What `Host::resume` does for a window at launch. `reveal` is set for Launcher only."""

    var kind: ResumeKind
    var reveal: Bool

    def __init__(out self, kind: ResumeKind, reveal: Bool = False):
        self.kind = kind
        self.reveal = reveal

    def __eq__(self, o: ResumeAction) -> Bool:
        return self.kind == o.kind and self.reveal == o.reveal


def resume_action(launcher: Bool, open_at_start: Bool, visible: Bool, wayland: Bool) -> ResumeAction:
    """Decides whether `Host::resume` creates a native window at launch or defers creation.
    Wayland has no hidden toplevel, so `visible(false)` defers creation there."""
    if launcher:
        return ResumeAction(ResumeKind.Launcher, open_at_start and visible)
    if open_at_start and (visible or not wayland):
        return ResumeAction(ResumeKind.Open)
    return ResumeAction(ResumeKind.Defer)


def create_visible(launcher: Bool, started: Bool, option_visible: Bool) -> Bool:
    """Whether a newly created native window should map visibly. A macOS launcher panel always
    creates hidden; a launch-time creation follows `WindowOptions::visible`; any later one maps."""
    return not launcher and (started or option_visible)


def macos_reveal_draws_synchronously(cached: Bool, ordered_in: Bool, restored_hidden: Bool) -> Bool:
    """Whether a macOS `Host::reveal` runs a synchronous redraw and flushes the Core Animation
    transaction. Cached launcher reveals stay gated strictly on `restored_hidden`."""
    if cached:
        return restored_hidden
    return ordered_in or restored_hidden
