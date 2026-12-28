# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-host/src/window/state/minimize.rs
# (the state machine is rune-el/src/runtime_pods.rs `minimize`)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""A minimize the app asked for: one state, and one step saying when a shell carries it out.

Deviations from Rust:
- `Minimize::Held { field }` is a `MinimizeKind` plus a `field` Bool, since Mojo 1.3 has no
  payload enums. `field` is only read while `kind == Held`.
- `HiddenPoll::enter` / `leave` / `shell_take` take the runtime's `RuntimeCore`, which is not
  ported yet: they are deferred to the runtime part. Their transitions are `HeldForShow`,
  `Returned` and `Taken` below, so the runtime can call `step` directly.
- The wasm32 split is dropped: the port targets native platforms only."""

from rune_core.machine import Effects


enum MinimizeKind(Copyable, ImplicitlyCopyable, Equatable):
    # None: nothing asked.
    # Asked: asked; a shell minimizes at its next step.
    # Held: a hidden poll in a show turn took the ask out of the shell's hands for its own shell.

    case None_
    case Asked
    case Held


struct Minimize(Copyable, ImplicitlyCopyable, Defaultable, Equatable):
    """A minimize the app asked for, and one a hidden poll holds for the show in the same turn."""

    var kind: MinimizeKind
    # While `Held`: an ask that arrived during the poll's shell, which the shell takes first.
    var field: Bool

    def __init__(out self):
        self.kind = MinimizeKind.None_
        self.field = False

    def __init__(out self, kind: MinimizeKind, field: Bool):
        self.kind = kind
        self.field = field

    def latched(self) -> Bool:
        """Whether an ask waits at all, held or not."""
        return self.kind != MinimizeKind.None_

    def waiting_for_shell(self) -> Bool:
        """What waits for a shell now, dev's `minimize_request`. An ask a hidden poll holds is
        out of it until that poll's shell is done."""
        if self.kind == MinimizeKind.None_:
            return False
        if self.kind == MinimizeKind.Asked:
            return True
        return self.field

    def apply(mut self, event: MinimizeEvent) -> Bool:
        """Steps the state machine, returning whether this shell carries the minimize out now."""
        var effects = step(self, event)
        for i in range(len(effects)):
            if effects.items[i] == MinimizeEffect.Minimize:
                return True
        return False


enum MinimizeEvent(Copyable, ImplicitlyCopyable, Equatable):
    # Asked: `Tx::minimize`, `AppHandle::minimize`, or the standard minimize key.
    # HeldForShow: a hidden poll in a turn that shows it holds the ask for after its shell.
    # Returned: that poll's shell is done: the ask it held is due again.
    # Taken: a shell took what waits.
    # Lost: the window hid or closed: it takes what waits back out.

    case Asked
    case HeldForShow
    case Returned
    case Taken
    case Lost


enum MinimizeEffect(Copyable, ImplicitlyCopyable, Equatable):
    # Minimize the window now (`Host::minimize`).
    case Minimize


def step(mut state: Minimize, event: MinimizeEvent) -> Effects[MinimizeEffect]:
    """The one transition. An ask latches in the field. A hidden poll in a show turn takes it and
    holds it across its own shell, so that shell takes only what arrives meanwhile; when it
    returns the held ask is due again, and the shell after the show takes it once. Hiding or
    closing takes what waits back out."""
    var k = state.kind
    if k == MinimizeKind.None_:
        if event == MinimizeEvent.Asked:
            state = Minimize(MinimizeKind.Asked, False)
        return Effects[MinimizeEffect]()
    if k == MinimizeKind.Asked:
        if event == MinimizeEvent.Asked or event == MinimizeEvent.Returned:
            return Effects[MinimizeEffect]()
        if event == MinimizeEvent.HeldForShow:
            state = Minimize(MinimizeKind.Held, False)
            return Effects[MinimizeEffect]()
        if event == MinimizeEvent.Taken:
            state = Minimize(MinimizeKind.None_, False)
            return Effects[MinimizeEffect].one(MinimizeEffect.Minimize)
        # Lost
        state = Minimize(MinimizeKind.None_, False)
        return Effects[MinimizeEffect]()
    # Held
    if event == MinimizeEvent.HeldForShow:
        if state.field:
            # A second poll in the turn would take the field again, and hold what it finds.
            state = Minimize(MinimizeKind.Held, False)
            return Effects[MinimizeEffect]()
        state = Minimize(MinimizeKind.None_, False)
        return Effects[MinimizeEffect]()
    if event == MinimizeEvent.Asked:
        state = Minimize(MinimizeKind.Held, True)
        return Effects[MinimizeEffect]()
    if event == MinimizeEvent.Returned:
        state = Minimize(MinimizeKind.Asked, False)
        return Effects[MinimizeEffect]()
    if event == MinimizeEvent.Taken:
        if state.field:
            state = Minimize(MinimizeKind.Held, False)
            return Effects[MinimizeEffect].one(MinimizeEffect.Minimize)
        return Effects[MinimizeEffect]()
    # Lost
    state = Minimize(MinimizeKind.Held, False)
    return Effects[MinimizeEffect]()
