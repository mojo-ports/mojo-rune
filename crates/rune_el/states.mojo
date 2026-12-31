# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-el/src/states.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# Type-erased handler state access (step 86.8 part, `StateAccess` and `StateRef`).
#
# Upstream erases the app state (and, while a playground stage is shown, a second stage state) as
# `&mut dyn Any` and downcasts it per handler. Here each slot is a borrowed pointer, erased to
# `Pointer[NoneType]`, plus the `reflect[S].name()` tag of the type it was erased from. `cast` compares
# the tag and returns None on a mismatch; `downcast` raises (upstream panics with the same message).
#
# Nothing here owns or frees the state: a `StateAccess` must not outlive the value it was built
# from, the same as the Rust `'a` borrow.
"""Type-erased access to the state a handler is called with (`StateAccess`, `StateRef`)."""

from std.reflection import reflect

comptime STATE_MISMATCH = "handler registered for a different state type than the app's"


struct StateSlot(Copyable, ImplicitlyCopyable):
    """One erased state: a borrowed pointer and the type name it was erased from. Empty when `ptr` is None."""

    var ptr: Optional[Pointer[NoneType, MutUntrackedOrigin]]
    var type_name: String

    def __init__(out self):
        self.ptr = None
        self.type_name = ""

    def __init__[S: AnyType](out self, p: Pointer[S, MutAnyOrigin]):
        self.ptr = Optional(p.unsafe_bitcast[NoneType]().unsafe_origin_cast[MutUntrackedOrigin]())
        self.type_name = reflect[S].name()

    def matches[S: AnyType](self) -> Bool:
        return Bool(self.ptr) and self.type_name == reflect[S].name()

    def typed[S: AnyType](self) -> Pointer[S, MutAnyOrigin]:
        return self.ptr.value().unsafe_bitcast[S]().unsafe_origin_cast[MutAnyOrigin]()


struct StateAccess(Movable):
    """`StateAccess<'a>`: the states one handler call can reach (`States` upstream).

    `app` is the application's state. `extra` is the playground stage's state when one is shown,
    else an empty slot. `cast` picks whichever slot holds an `S`, app first, as upstream does.
    """

    var app: StateSlot
    var extra: StateSlot

    def __init__[S: AnyType](out self, app: Pointer[S, MutAnyOrigin]):
        self.app = StateSlot(app)
        self.extra = StateSlot()

    def __init__[S: AnyType, T: AnyType](
        out self, app: Pointer[S, MutAnyOrigin], extra: Pointer[T, MutAnyOrigin]
    ):
        self.app = StateSlot(app)
        self.extra = StateSlot(extra)

    def __init__(out self, *, deinit move: Self):
        self.app = move.app
        self.extra = move.extra

    def cast[S: AnyType](self) -> Optional[Pointer[S, MutAnyOrigin]]:
        """`States::cast`: the `S` in the app slot or, failing that, the extra slot. None if neither."""
        if self.app.matches[S]():
            return self.app.typed[S]()
        if self.extra.matches[S]():
            return self.extra.typed[S]()
        return None

    def downcast[S: AnyType](self) raises -> Pointer[S, MutAnyOrigin]:
        """`StateAccess::downcast`: like `cast`, but raises with the standard message on mismatch."""
        var found = self.cast[S]()
        if not found:
            raise Error(STATE_MISMATCH)
        return found.value()

    def as_state_ref(self) -> StateRef:
        """`StateAccess::as_state_ref`: the read-only view of the same slots."""
        return StateRef(self.app, self.extra)


struct StateRef(Copyable, ImplicitlyCopyable):
    """`StateRef<'a>`: read-only counterpart of `StateAccess` (`StatesRef` upstream).

    Same slots and lookup order. Only the access it hands out differs: callers treat the pointer as
    read-only.
    """

    var app: StateSlot
    var extra: StateSlot

    def __init__(out self, app: StateSlot, extra: StateSlot):
        self.app = app
        self.extra = extra

    def cast[S: AnyType](self) -> Optional[Pointer[S, MutAnyOrigin]]:
        if self.app.matches[S]():
            return self.app.typed[S]()
        if self.extra.matches[S]():
            return self.extra.typed[S]()
        return None

    def downcast[S: AnyType](self) raises -> Pointer[S, MutAnyOrigin]:
        var found = self.cast[S]()
        if not found:
            raise Error(STATE_MISMATCH)
        return found.value()
