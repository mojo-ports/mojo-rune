# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-el/src/el/handlers/handles.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# Partial port (step 86.16): the public single-`Rc` handler handles for these signatures:
#   TxHandler        (S, &mut Tx)                  -> PressFn
#   BoolHandler      (S, bool, &mut Tx)            -> WindowFocusFn
#   KeyHandler       (S, &KeyEvent, &mut Tx) -> bool  -> InputKeyFn
#   DragHandler      (S, &mut Drag, &mut Tx)       -> DragFn
#   StepHandler      (S, i32, &mut Tx)             -> StepFn
#   ValueHandler     (S, f64, &mut Tx)             -> SetValueFn
#   LayoutHandler    (S, [f32; 4], &mut Tx)        -> LayoutTxFn
#   PointerHandler   (S, PointerEvent, &mut Tx)    -> PointerFn
#   PointerLockHandler (S, [f32; 2], &mut Tx)      -> PointerMotionFn
#   MagicTapHandler  (S, &mut Tx) -> bool          -> MagicTapFn
#
# Each handle has the upstream constructors `new` (typed: downcasts the state and raises on a
# mismatch, upstream panics), `any` (state-independent), `from_erased` (takes `StateAccess`
# directly) and `call`. The `cached_*` and `CachedHandler` paths are pass-through in this port
# (see el/handlers/zst_cache.mojo), so construction stores exactly one erased closure and no
# shared cache entry. `ptr_eq` is not ported: the Rc identity of a handle is not observable
# through the handle type.
#
# Not ported (blocked on types outside this part): `EditLens` and `SecretEditLens` (need
# `SecretInput` and the `TextEdit` field-level lens types), `PhysicalInputHandler` (needs
# `PhysicalInput`), `WheelHandler` and `MagnifyHandler` (need `WheelEvent` and `MagnifyEvent`),
# `A11yActionHandler` (needs the `A11yAction` table in a11y), `BackGestureHandler` (needs the
# `BackGestureEvent` union wiring into `Tx`), and the `impl_erased_handler_debug` Debug output.
"""Public handler handles (`TxHandler`, `DragHandler`, ...), part 86.16 (partial)."""

from rune_core.keys import KeyEvent
from rune_el.el.tx import Tx
from rune_el.handlers.pointer import PointerEvent
from rune_el.el.handlers.mod import (
    DragFn,
    DynFn1Mut2Raises,
    InputKeyFn,
    LayoutTxFn,
    MagicTapFn,
    PointerFn,
    PointerMotionFn,
    PressFn,
    RcDynFn1Mut2Raises,
    SetValueFn,
    StepFn,
    WindowFocusFn,
)
from rune_el.shared_types_86_50 import Drag
from rune_el.states import StateAccess
from rune_port_rt.dyn_fn import DynFn1Mut1Raises, DynFn2Mut1Raises, RcDynFn1Mut1Raises, RcDynFn2Mut1Raises

comptime F2 = SIMD[DType.float32, 2]
comptime F4 = SIMD[DType.float32, 4]


struct TxHandler(Copyable):
    """Single-`Rc` handler with signature `(&mut S, &mut Tx)` (`TxHandler` upstream)."""

    var _f: PressFn

    def __init__(out self, var f: PressFn):
        self._f = f^

    @staticmethod
    def new[S: AnyType, F: def(mut S, mut Tx) -> None](var f: F) -> Self:
        """Downcasts the active state to `S` and raises on a mismatch."""

        def g(st: StateAccess, mut tx: Tx) raises {var f^} -> NoneType:
            var p = st.downcast[S]()
            f(p[], tx)
            return None

        return Self(PressFn(DynFn1Mut1Raises[StateAccess, Tx, NoneType](g^)))

    @staticmethod
    def any[F: def(mut Tx) -> None](var f: F) -> Self:
        """State-independent handler."""

        def g(st: StateAccess, mut tx: Tx) raises {var f^} -> NoneType:
            f(tx)
            return None

        return Self(PressFn(DynFn1Mut1Raises[StateAccess, Tx, NoneType](g^)))

    @staticmethod
    def from_erased[F: def(StateAccess, mut Tx) -> None](var f: F) -> Self:
        """Operates directly on the erased state access."""

        def g(st: StateAccess, mut tx: Tx) raises {var f^} -> NoneType:
            f(st, tx)
            return None

        return Self(PressFn(DynFn1Mut1Raises[StateAccess, Tx, NoneType](g^)))

    def call(self, state: StateAccess, mut tx: Tx) raises:
        self._f(state, tx)


struct BoolHandler(Copyable):
    """Single-`Rc` handler with signature `(&mut S, bool, &mut Tx)` (`BoolHandler` upstream)."""

    var _f: WindowFocusFn

    def __init__(out self, var f: WindowFocusFn):
        self._f = f^

    @staticmethod
    def new[S: AnyType, F: def(mut S, Bool, mut Tx) -> None](var f: F) -> Self:
        def g(st: StateAccess, value: Bool, mut tx: Tx) raises {var f^} -> NoneType:
            var p = st.downcast[S]()
            f(p[], value, tx)
            return None

        return Self(WindowFocusFn(DynFn2Mut1Raises[StateAccess, Bool, Tx, NoneType](g^)))

    @staticmethod
    def any[F: def(Bool, mut Tx) -> None](var f: F) -> Self:
        def g(st: StateAccess, value: Bool, mut tx: Tx) raises {var f^} -> NoneType:
            f(value, tx)
            return None

        return Self(WindowFocusFn(DynFn2Mut1Raises[StateAccess, Bool, Tx, NoneType](g^)))

    @staticmethod
    def from_erased[F: def(StateAccess, Bool, mut Tx) -> None](var f: F) -> Self:
        def g(st: StateAccess, value: Bool, mut tx: Tx) raises {var f^} -> NoneType:
            f(st, value, tx)
            return None

        return Self(WindowFocusFn(DynFn2Mut1Raises[StateAccess, Bool, Tx, NoneType](g^)))

    def call(self, state: StateAccess, value: Bool, mut tx: Tx) raises:
        self._f(state, value, tx)


struct KeyHandler(Copyable):
    """Single-`Rc` handler with signature `(&mut S, &KeyEvent, &mut Tx) -> bool` (`KeyHandler` upstream)."""

    var _f: InputKeyFn

    def __init__(out self, var f: InputKeyFn):
        self._f = f^

    @staticmethod
    def new[S: AnyType, F: def(mut S, KeyEvent, mut Tx) -> Bool](var f: F) -> Self:
        def g(st: StateAccess, event: KeyEvent, mut tx: Tx) raises {var f^} -> Bool:
            var p = st.downcast[S]()
            return f(p[], event, tx)

        return Self(InputKeyFn(DynFn2Mut1Raises[StateAccess, KeyEvent, Tx, Bool](g^)))

    @staticmethod
    def any[F: def(KeyEvent, mut Tx) -> Bool](var f: F) -> Self:
        def g(st: StateAccess, event: KeyEvent, mut tx: Tx) raises {var f^} -> Bool:
            return f(event, tx)

        return Self(InputKeyFn(DynFn2Mut1Raises[StateAccess, KeyEvent, Tx, Bool](g^)))

    @staticmethod
    def from_erased[F: def(StateAccess, KeyEvent, mut Tx) -> Bool](var f: F) -> Self:
        def g(st: StateAccess, event: KeyEvent, mut tx: Tx) raises {var f^} -> Bool:
            return f(st, event, tx)

        return Self(InputKeyFn(DynFn2Mut1Raises[StateAccess, KeyEvent, Tx, Bool](g^)))

    def call(self, state: StateAccess, event: KeyEvent, mut tx: Tx) raises -> Bool:
        return self._f(state, event, tx)


struct DragHandler(Copyable):
    """Single-`Rc` handler with signature `(&mut S, &mut Drag, &mut Tx)` (`DragHandler` upstream)."""

    var _f: DragFn

    def __init__(out self, var f: DragFn):
        self._f = f^

    @staticmethod
    def new[S: AnyType, F: def(mut S, mut Drag, mut Tx) -> None](var f: F) -> Self:
        def g(st: StateAccess, mut drag: Drag, mut tx: Tx) raises {var f^} -> NoneType:
            var p = st.downcast[S]()
            f(p[], drag, tx)
            return None

        return Self(DragFn(DynFn1Mut2Raises[StateAccess, Drag, Tx, NoneType](g^)))

    @staticmethod
    def any[F: def(mut Drag, mut Tx) -> None](var f: F) -> Self:
        def g(st: StateAccess, mut drag: Drag, mut tx: Tx) raises {var f^} -> NoneType:
            f(drag, tx)
            return None

        return Self(DragFn(DynFn1Mut2Raises[StateAccess, Drag, Tx, NoneType](g^)))

    @staticmethod
    def from_erased[F: def(StateAccess, mut Drag, mut Tx) -> None](var f: F) -> Self:
        def g(st: StateAccess, mut drag: Drag, mut tx: Tx) raises {var f^} -> NoneType:
            f(st, drag, tx)
            return None

        return Self(DragFn(DynFn1Mut2Raises[StateAccess, Drag, Tx, NoneType](g^)))

    def call(self, state: StateAccess, mut drag: Drag, mut tx: Tx) raises:
        self._f(state, drag, tx)


struct StepHandler(Copyable):
    """Single-`Rc` handler with signature `(&mut S, i32, &mut Tx)` (`StepHandler` upstream)."""

    var _f: StepFn

    def __init__(out self, var f: StepFn):
        self._f = f^

    @staticmethod
    def new[S: AnyType, F: def(mut S, Int32, mut Tx) -> None](var f: F) -> Self:
        def g(st: StateAccess, delta: Int32, mut tx: Tx) raises {var f^} -> NoneType:
            var p = st.downcast[S]()
            f(p[], delta, tx)
            return None

        return Self(StepFn(DynFn2Mut1Raises[StateAccess, Int32, Tx, NoneType](g^)))

    @staticmethod
    def any[F: def(Int32, mut Tx) -> None](var f: F) -> Self:
        def g(st: StateAccess, delta: Int32, mut tx: Tx) raises {var f^} -> NoneType:
            f(delta, tx)
            return None

        return Self(StepFn(DynFn2Mut1Raises[StateAccess, Int32, Tx, NoneType](g^)))

    @staticmethod
    def from_erased[F: def(StateAccess, Int32, mut Tx) -> None](var f: F) -> Self:
        def g(st: StateAccess, delta: Int32, mut tx: Tx) raises {var f^} -> NoneType:
            f(st, delta, tx)
            return None

        return Self(StepFn(DynFn2Mut1Raises[StateAccess, Int32, Tx, NoneType](g^)))

    def call(self, state: StateAccess, delta: Int32, mut tx: Tx) raises:
        self._f(state, delta, tx)


struct ValueHandler(Copyable):
    """Single-`Rc` handler with signature `(&mut S, f64, &mut Tx)` (`ValueHandler` upstream)."""

    var _f: SetValueFn

    def __init__(out self, var f: SetValueFn):
        self._f = f^

    @staticmethod
    def new[S: AnyType, F: def(mut S, Float64, mut Tx) -> None](var f: F) -> Self:
        def g(st: StateAccess, value: Float64, mut tx: Tx) raises {var f^} -> NoneType:
            var p = st.downcast[S]()
            f(p[], value, tx)
            return None

        return Self(SetValueFn(DynFn2Mut1Raises[StateAccess, Float64, Tx, NoneType](g^)))

    @staticmethod
    def any[F: def(Float64, mut Tx) -> None](var f: F) -> Self:
        def g(st: StateAccess, value: Float64, mut tx: Tx) raises {var f^} -> NoneType:
            f(value, tx)
            return None

        return Self(SetValueFn(DynFn2Mut1Raises[StateAccess, Float64, Tx, NoneType](g^)))

    @staticmethod
    def from_erased[F: def(StateAccess, Float64, mut Tx) -> None](var f: F) -> Self:
        def g(st: StateAccess, value: Float64, mut tx: Tx) raises {var f^} -> NoneType:
            f(st, value, tx)
            return None

        return Self(SetValueFn(DynFn2Mut1Raises[StateAccess, Float64, Tx, NoneType](g^)))

    def call(self, state: StateAccess, value: Float64, mut tx: Tx) raises:
        self._f(state, value, tx)


struct LayoutHandler(Copyable):
    """Single-`Rc` handler with signature `(&mut S, [f32; 4], &mut Tx)` (`LayoutHandler` upstream)."""

    var _f: LayoutTxFn

    def __init__(out self, var f: LayoutTxFn):
        self._f = f^

    @staticmethod
    def new[S: AnyType, F: def(mut S, F4, mut Tx) -> None](var f: F) -> Self:
        def g(st: StateAccess, rect: F4, mut tx: Tx) raises {var f^} -> NoneType:
            var p = st.downcast[S]()
            f(p[], rect, tx)
            return None

        return Self(LayoutTxFn(DynFn2Mut1Raises[StateAccess, F4, Tx, NoneType](g^)))

    @staticmethod
    def any[F: def(F4, mut Tx) -> None](var f: F) -> Self:
        def g(st: StateAccess, rect: F4, mut tx: Tx) raises {var f^} -> NoneType:
            f(rect, tx)
            return None

        return Self(LayoutTxFn(DynFn2Mut1Raises[StateAccess, F4, Tx, NoneType](g^)))

    @staticmethod
    def from_erased[F: def(StateAccess, F4, mut Tx) -> None](var f: F) -> Self:
        def g(st: StateAccess, rect: F4, mut tx: Tx) raises {var f^} -> NoneType:
            f(st, rect, tx)
            return None

        return Self(LayoutTxFn(DynFn2Mut1Raises[StateAccess, F4, Tx, NoneType](g^)))

    def call(self, state: StateAccess, rect: F4, mut tx: Tx) raises:
        self._f(state, rect, tx)


struct PointerHandler(Copyable):
    """Single-`Rc` handler with signature `(&mut S, PointerEvent, &mut Tx)` (`PointerHandler` upstream)."""

    var _f: PointerFn

    def __init__(out self, var f: PointerFn):
        self._f = f^

    @staticmethod
    def new[S: AnyType, F: def(mut S, PointerEvent, mut Tx) -> None](var f: F) -> Self:
        def g(st: StateAccess, event: PointerEvent, mut tx: Tx) raises {var f^} -> NoneType:
            var p = st.downcast[S]()
            f(p[], event, tx)
            return None

        return Self(PointerFn(DynFn2Mut1Raises[StateAccess, PointerEvent, Tx, NoneType](g^)))

    @staticmethod
    def any[F: def(PointerEvent, mut Tx) -> None](var f: F) -> Self:
        def g(st: StateAccess, event: PointerEvent, mut tx: Tx) raises {var f^} -> NoneType:
            f(event, tx)
            return None

        return Self(PointerFn(DynFn2Mut1Raises[StateAccess, PointerEvent, Tx, NoneType](g^)))

    @staticmethod
    def from_erased[F: def(StateAccess, PointerEvent, mut Tx) -> None](var f: F) -> Self:
        def g(st: StateAccess, event: PointerEvent, mut tx: Tx) raises {var f^} -> NoneType:
            f(st, event, tx)
            return None

        return Self(PointerFn(DynFn2Mut1Raises[StateAccess, PointerEvent, Tx, NoneType](g^)))

    def call(self, state: StateAccess, event: PointerEvent, mut tx: Tx) raises:
        self._f(state, event, tx)


struct PointerLockHandler(Copyable):
    """Single-`Rc` handler with signature `(&mut S, [f32; 2], &mut Tx)` (`PointerLockHandler` upstream)."""

    var _f: PointerMotionFn

    def __init__(out self, var f: PointerMotionFn):
        self._f = f^

    @staticmethod
    def new[S: AnyType, F: def(mut S, F2, mut Tx) -> None](var f: F) -> Self:
        def g(st: StateAccess, delta: F2, mut tx: Tx) raises {var f^} -> NoneType:
            var p = st.downcast[S]()
            f(p[], delta, tx)
            return None

        return Self(PointerMotionFn(DynFn2Mut1Raises[StateAccess, F2, Tx, NoneType](g^)))

    @staticmethod
    def any[F: def(F2, mut Tx) -> None](var f: F) -> Self:
        def g(st: StateAccess, delta: F2, mut tx: Tx) raises {var f^} -> NoneType:
            f(delta, tx)
            return None

        return Self(PointerMotionFn(DynFn2Mut1Raises[StateAccess, F2, Tx, NoneType](g^)))

    @staticmethod
    def from_erased[F: def(StateAccess, F2, mut Tx) -> None](var f: F) -> Self:
        def g(st: StateAccess, delta: F2, mut tx: Tx) raises {var f^} -> NoneType:
            f(st, delta, tx)
            return None

        return Self(PointerMotionFn(DynFn2Mut1Raises[StateAccess, F2, Tx, NoneType](g^)))

    def call(self, state: StateAccess, delta: F2, mut tx: Tx) raises:
        self._f(state, delta, tx)


struct MagicTapHandler(Copyable):
    """Single-`Rc` handler with signature `(&mut S, &mut Tx) -> bool` (`MagicTapHandler` upstream).

    Return `true` to consume the Magic Tap gesture, `false` to let it bubble.
    """

    var _f: MagicTapFn

    def __init__(out self, var f: MagicTapFn):
        self._f = f^

    @staticmethod
    def new[S: AnyType, F: def(mut S, mut Tx) -> Bool](var f: F) -> Self:
        def g(st: StateAccess, mut tx: Tx) raises {var f^} -> Bool:
            var p = st.downcast[S]()
            return f(p[], tx)

        return Self(MagicTapFn(DynFn1Mut1Raises[StateAccess, Tx, Bool](g^)))

    @staticmethod
    def any[F: def(mut Tx) -> Bool](var f: F) -> Self:
        def g(st: StateAccess, mut tx: Tx) raises {var f^} -> Bool:
            return f(tx)

        return Self(MagicTapFn(DynFn1Mut1Raises[StateAccess, Tx, Bool](g^)))

    @staticmethod
    def from_erased[F: def(StateAccess, mut Tx) -> Bool](var f: F) -> Self:
        def g(st: StateAccess, mut tx: Tx) raises {var f^} -> Bool:
            return f(st, tx)

        return Self(MagicTapFn(DynFn1Mut1Raises[StateAccess, Tx, Bool](g^)))

    def call(self, state: StateAccess, mut tx: Tx) raises -> Bool:
        return self._f(state, tx)
