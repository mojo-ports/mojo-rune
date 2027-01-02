# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-knobs/src/lens.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Type-erased `Knobs` state projection, so panel views compile once whatever the app state `S` is.

Redesign of the Rust trait object: upstream keeps `Rc<dyn KnobsLensOps>` over a
`TypedKnobsLens<S>(fn(&mut S) -> &mut Knobs)`. Mojo 1.3 has no trait objects, so the two trait
methods become two boxed closures (`DynFn1Raises`, see rune_port_rt/dyn_fn.mojo) in one
`_KnobsLensOps` record behind one `ArcPointer`: still a single refcounted allocation per lens,
cloned by a refcount bump into every handler, as upstream.

- The accessor `fn(&mut S) -> &mut Knobs` is `def(mut S) -> Pointer[Knobs, MutAnyOrigin]`
  (`KnobsAccessor`): Mojo 1.3 has no function type that returns a mutable reference, so it
  returns a pointer to the app's `Knobs` field (`Pointer(to=s.knobs).unsafe_origin_cast[...]()`).
- `assert_state` downcasts only and never calls the accessor (upstream view tests count calls).
- A state type mismatch raises `STATE_MISMATCH` (upstream panics with the same message).
- `press`, `hover`, `key`, `drag`, `pointer` take a closure or function over `mut Knobs` and
  build the rune_el handler (`TxHandler`, `BoolHandler`, `KeyHandler`, `DragHandler`,
  `PointerHandler`) through its erased closure, calling the accessor once per event.
- `edit` returns `EditAccess`, the erased `StateAccess -> &mut TextEdit` closure upstream passes
  to `EditLens::from_erased`. rune_el has no `EditLens` yet (handles.mojo lists it as not
  ported); wrapping `EditAccess` into one is a one-line change once it lands.
- `pin_edit` is a Rust lifetime helper with no Mojo counterpart; `edit` covers it."""

from std.memory import ArcPointer

from rune_core.keys import KeyEvent
from rune_edit.single_line import TextEdit
from rune_el.el.handlers.handles import BoolHandler, DragHandler, KeyHandler, PointerHandler, TxHandler
from rune_el.el.handlers.mod import (
    DragFn,
    DynFn1Mut2Raises,
    InputKeyFn,
    PointerFn,
    PressFn,
    WindowFocusFn,
)
from rune_el.el.tx import Tx
from rune_el.handlers.pointer import PointerEvent
from rune_el.shared_types_86_50 import Drag
from rune_el.states import StateAccess
from rune_knobs.lib import Knobs
from rune_port_rt.dyn_fn import DynFn1Mut1Raises, DynFn1Raises, DynFn2Mut1Raises, RcDynFn1Raises

comptime KnobsPtr = Pointer[Knobs, MutAnyOrigin]
"""`&mut Knobs` handed out by a lens."""
comptime TextEditPtr = Pointer[TextEdit, MutAnyOrigin]
"""`&mut TextEdit` handed out by an edit lens."""
comptime _KnobsRaw = Pointer[Knobs, MutUntrackedOrigin]
comptime _TextEditRaw = Pointer[TextEdit, MutUntrackedOrigin]
comptime EditAccess = RcDynFn1Raises[StateAccess, _TextEditRaw]
"""The erased `Fn(StateAccess) -> &mut TextEdit` that upstream wraps in `EditLens::from_erased`."""


struct _KnobsLensOps(Movable):
    """`dyn KnobsLensOps`: the two trait methods of `TypedKnobsLens<S>`, with `S` erased."""

    var assert_state: DynFn1Raises[StateAccess, NoneType]
    var get_mut: DynFn1Raises[StateAccess, _KnobsRaw]

    def __init__(
        out self,
        var assert_state: DynFn1Raises[StateAccess, NoneType],
        var get_mut: DynFn1Raises[StateAccess, _KnobsRaw],
    ):
        self.assert_state = assert_state^
        self.get_mut = get_mut^


struct KnobsLens(Copyable):
    """Single-`Rc` type-erased lens from an app's `StateAccess` to `&mut Knobs`.

    Allocated once per open panel build and cloned cheaply (refcount bump only) into handlers."""

    var _ops: ArcPointer[_KnobsLensOps]

    def __init__(out self, var ops: _KnobsLensOps):
        self._ops = ArcPointer(ops^)

    @staticmethod
    def new[S: AnyType, F: def(mut S) -> KnobsPtr](var lens: F) -> KnobsLens:
        """`KnobsLens::new::<S>(lens)`: erases the app state type behind one `ArcPointer`."""

        def assert_fn(st: StateAccess) raises -> NoneType:
            _ = st.downcast[S]()
            return None

        def get_fn(st: StateAccess) raises {var lens^} -> _KnobsRaw:
            var p = st.downcast[S]()
            return lens(p[]).unsafe_origin_cast[MutUntrackedOrigin]()

        return KnobsLens(
            _KnobsLensOps(
                DynFn1Raises[StateAccess, NoneType](assert_fn),
                DynFn1Raises[StateAccess, _KnobsRaw](get_fn^),
            )
        )

    def assert_state(self, state: StateAccess) raises:
        """Checks the state is the app's `S` without calling the accessor; raises on a mismatch."""
        self._ops[].assert_state(state)

    def get_mut(self, state: StateAccess) raises -> KnobsPtr:
        """The app's `Knobs`, through the accessor; raises on a state type mismatch."""
        return self._ops[].get_mut(state).unsafe_origin_cast[MutAnyOrigin]()

    def strong_count(self) -> Int:
        """How many clones share this lens (the `Rc` strong count)."""
        return Int(self._ops.count())

    def press[F: def(mut Knobs, mut Tx) -> None](self, var f: F) -> TxHandler:
        var lens = self.copy()

        def g(st: StateAccess, mut tx: Tx) raises {var lens^, var f^} -> NoneType:
            var k = lens.get_mut(st)
            f(k[], tx)
            return None

        return TxHandler(PressFn(DynFn1Mut1Raises[StateAccess, Tx, NoneType](g^)))

    def hover[F: def(mut Knobs, Bool, mut Tx) -> None](self, var f: F) -> BoolHandler:
        var lens = self.copy()

        def g(st: StateAccess, inside: Bool, mut tx: Tx) raises {var lens^, var f^} -> NoneType:
            var k = lens.get_mut(st)
            f(k[], inside, tx)
            return None

        return BoolHandler(WindowFocusFn(DynFn2Mut1Raises[StateAccess, Bool, Tx, NoneType](g^)))

    def key[F: def(mut Knobs, KeyEvent, mut Tx) -> Bool](self, var f: F) -> KeyHandler:
        var lens = self.copy()

        def g(st: StateAccess, ev: KeyEvent, mut tx: Tx) raises {var lens^, var f^} -> Bool:
            var k = lens.get_mut(st)
            return f(k[], ev, tx)

        return KeyHandler(InputKeyFn(DynFn2Mut1Raises[StateAccess, KeyEvent, Tx, Bool](g^)))

    def drag[F: def(mut Knobs, mut Drag, mut Tx) -> None](self, var f: F) -> DragHandler:
        var lens = self.copy()

        def g(st: StateAccess, mut drag: Drag, mut tx: Tx) raises {var lens^, var f^} -> NoneType:
            var k = lens.get_mut(st)
            f(k[], drag, tx)
            return None

        return DragHandler(DragFn(DynFn1Mut2Raises[StateAccess, Drag, Tx, NoneType](g^)))

    def pointer[F: def(mut Knobs, PointerEvent, mut Tx) -> None](self, var f: F) -> PointerHandler:
        var lens = self.copy()

        def g(st: StateAccess, ev: PointerEvent, mut tx: Tx) raises {var lens^, var f^} -> NoneType:
            var k = lens.get_mut(st)
            f(k[], ev, tx)
            return None

        return PointerHandler(PointerFn(DynFn2Mut1Raises[StateAccess, PointerEvent, Tx, NoneType](g^)))

    def edit[F: def(mut Knobs) -> TextEditPtr](self, var f: F) -> EditAccess:
        """The erased text-field lens `EditLens::from_erased` takes upstream (see the module note)."""
        var lens = self.copy()

        def g(st: StateAccess) raises {var lens^, var f^} -> _TextEditRaw:
            var k = lens.get_mut(st)
            return f(k[]).unsafe_origin_cast[MutUntrackedOrigin]()

        return EditAccess(DynFn1Raises[StateAccess, _TextEditRaw](g^))
