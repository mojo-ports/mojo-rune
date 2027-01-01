# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-el/src/el/handlers.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# Partial port (step 86.11): the handler type aliases that `El` slots and the handle types in
# handles.mojo store, plus the `Phase`, `SwipeEdge` and `Drag` value types re-exported from
# shared_types_86_50.
#
# Stored closures use the DynFn/RcDynFn mapping in rune_port_rt/dyn_fn.mojo. Every alias is the
# raising variant, because the typed handle constructors downcast the state and raise on a
# mismatch (upstream panics). A non-raising closure still fits.
#
# `DragFn` is `Fn(States, &mut Drag, &mut Tx)`: two mutable arguments. dyn_fn.mojo has no shape
# for that, so this file defines `DynFn1Mut2Raises` / `RcDynFn1Mut2Raises` with the same
# box/thunk/drop design. Move it to dyn_fn.mojo when that crate is next edited.
#
# Not ported here (blocked on other parts): the `pub mod` and `pub use` lines for the sibling
# handler files (closure_bytes, drag_drop, into_press, keymap, long_press, observers, pointer,
# press_drag, selection_menu, setters, system_context_menu, text), the `WindowDrag` enum (needs
# `ResizeEdge`), the `Drag` accessor methods, `take_chain_flags` / `merge_chain_flags` /
# `restore_chain_flags` (they save `retained_only`, which lives in the unported `TxCold`), the
# `Tx` `on_*` builder impl, and the aliases for types or shapes not yet ported: `A11yActionFn`
# and `AnimCompleteFn` / `AnyPressFn` (need a three-value closure shape that dyn_fn.mojo lacks),
# `A11yTextActionFn` (needs `A11yTextAction`), `BackGestureFn` (needs `BackGestureEvent`), `EditFn`
# (lives in upstream el.rs, needs `TextEdit`), and the `PhysicalInput` handler.
#
# Ported in this part: `StepLimitFn`, `DragEndFn` (over `DragOutcome` from rune_transfer) and
# `DragOutFn` (over `DragItem`, with `StateRef` as the `StatesRef` counterpart).
"""Handler type aliases (`PressFn`, `DragFn`, ...) and the handler value types, part 86.11 (partial)."""

from std.memory import ArcPointer
from std.memory.alloc import unsafe_alloc

from rune_core.keys import KeyEvent
from rune_el.el.tx import Tx
from rune_el.handlers.pointer import PointerEvent
from rune_el.shared_types_86_50 import Drag, Phase, SwipeEdge
from rune_el.states import StateAccess, StateRef
from rune_port_rt.dyn_fn import RcDynFn1Mut1Raises, RcDynFn1Raises, RcDynFn2Mut1Raises
from rune_transfer.drag_out.mod import DragItem, DragOutcome

comptime F2 = SIMD[DType.float32, 2]
comptime F4 = SIMD[DType.float32, 4]


# --- DynFn1Mut2Raises: `Box<dyn Fn(&A, &mut B, &mut C) -> R>` for closures that may raise ----
# Local copy of the dyn_fn.mojo box, thunk and drop pattern, for the one shape it lacks.

comptime _DragEnv = Pointer[NoneType, MutUntrackedOrigin]


def _box_drag[F: Movable & Deinitable](var f: F) -> _DragEnv:
    var p = unsafe_alloc[F](1)
    p.unsafe_write(f^)
    return p.unsafe_bitcast[NoneType]()


def _drop_drag[F: Movable & Deinitable](env: _DragEnv):
    var p = env.unsafe_bitcast[F]()
    p.unsafe_deinit_pointee()
    p.unsafe_free()


def _call_drag[
    A: AnyType, B: AnyType, C: AnyType, R: Movable, F: def(A, mut B, mut C) raises -> R
](env: _DragEnv, a: A, mut b: B, mut c: C) raises -> R:
    return env.unsafe_bitcast[F]()[](a, b, c)


struct DynFn1Mut2Raises[A: AnyType, B: AnyType, C: AnyType, R: Movable](Movable):
    var _env: _DragEnv
    var _call: def(_DragEnv, Self.A, mut Self.B, mut Self.C) thin raises -> Self.R
    var _drop: def(_DragEnv) thin -> None

    def __init__[F: def(Self.A, mut Self.B, mut Self.C) raises -> Self.R](out self, var f: F):
        self._env = _box_drag(f^)
        self._call = _call_drag[Self.A, Self.B, Self.C, Self.R, F]
        self._drop = _drop_drag[F]

    def __init__(out self, *, deinit move: Self):
        self._env = move._env
        self._call = move._call
        self._drop = move._drop

    def __deinit__(deinit self):
        self._drop(self._env)

    def __call__(self, a: Self.A, mut b: Self.B, mut c: Self.C) raises -> Self.R:
        return self._call(self._env, a, b, c)


struct RcDynFn1Mut2Raises[A: AnyType, B: AnyType, C: AnyType, R: Movable](Copyable):
    """Shared `DynFn1Mut2Raises` (`Rc<dyn Fn>` style): clones share one erased closure."""

    var _rc: ArcPointer[DynFn1Mut2Raises[Self.A, Self.B, Self.C, Self.R]]

    def __init__(out self, var f: DynFn1Mut2Raises[Self.A, Self.B, Self.C, Self.R]):
        self._rc = ArcPointer(f^)

    def __call__(self, a: Self.A, mut b: Self.B, mut c: Self.C) raises -> Self.R:
        return self._rc[](a, b, c)


# --- handler aliases (upstream `Rc<dyn Fn(States, ...)>`) ------------------------------------

comptime PressFn = RcDynFn1Mut1Raises[StateAccess, Tx, NoneType]  # `Rc<dyn Fn(States, &mut Tx)>`.
comptime WindowFocusFn = RcDynFn2Mut1Raises[StateAccess, Bool, Tx, NoneType]  # `Rc<dyn Fn(States, bool, &mut Tx)>` (el.rs `WindowFocusFn`).
comptime InputKeyFn = RcDynFn2Mut1Raises[StateAccess, KeyEvent, Tx, Bool]  # `Rc<dyn Fn(States, &KeyEvent, &mut Tx) -> bool>`.
comptime SetValueFn = RcDynFn2Mut1Raises[StateAccess, Float64, Tx, NoneType]  # `Rc<dyn Fn(States, f64, &mut Tx)>`.
comptime StepFn = RcDynFn2Mut1Raises[StateAccess, Int32, Tx, NoneType]  # `Rc<dyn Fn(States, i32, &mut Tx)>`.
comptime LayoutTxFn = RcDynFn2Mut1Raises[StateAccess, F4, Tx, NoneType]  # `Rc<dyn Fn(States, [f32; 4], &mut Tx)>` (el.rs `LayoutTxFn`).
comptime PointerFn = RcDynFn2Mut1Raises[StateAccess, PointerEvent, Tx, NoneType]  # `Rc<dyn Fn(States, PointerEvent, &mut Tx)>`.
comptime PointerMotionFn = RcDynFn2Mut1Raises[StateAccess, F2, Tx, NoneType]  # `Rc<dyn Fn(States, [f32; 2], &mut Tx)>`.
comptime MagicTapFn = RcDynFn1Mut1Raises[StateAccess, Tx, Bool]  # `Rc<dyn Fn(States, &mut Tx) -> bool>`.
comptime DragFn = RcDynFn1Mut2Raises[StateAccess, Drag, Tx, NoneType]  # `Rc<dyn Fn(States, &mut Drag, &mut Tx)>`.
comptime StepLimitFn = RcDynFn2Mut1Raises[StateAccess, Bool, Tx, NoneType]  # `Rc<dyn Fn(States, bool, &mut Tx)>`.
comptime DragEndFn = RcDynFn2Mut1Raises[StateAccess, DragOutcome, Tx, NoneType]  # `Rc<dyn Fn(States, DragOutcome, &mut Tx)>`.
comptime DragOutFn = RcDynFn1Raises[StateRef, Optional[DragItem]]  # `Rc<dyn Fn(StatesRef) -> Option<DragItem>>`.
