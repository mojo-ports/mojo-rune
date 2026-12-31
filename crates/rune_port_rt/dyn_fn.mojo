# Port runtime helper (no upstream file).
#
# Type-erased stored callbacks: Rust `Box<dyn Fn(..) -> R>` (DynFnN) and `Rc<dyn Fn(..) -> R>`
# (RcDynFnN), where callbacks with different captured state share one type.
#
# Design (raw-pointer vtable):
# - In Mojo 1.3 `def(A) -> R` is a trait. A closure that captures by value,
#   `def f(a: A) {var x, var y} -> R: ...`, is a value of an anonymous type conforming to it,
#   and so is a plain function. Such a value can be moved into heap storage.
# - DynFnN[A.., R] boxes any such value F: `env` is an untyped heap pointer to the F, `call`
#   and `drop` are thin pointers to generic thunks instantiated for F. Callers see only
#   DynFnN[A.., R], so closures with different captures fit in one `List[DynFn1[A, R]]`.
# - Explicit-env callbacks from fn.mojo (Fn0/Fn1/Fn2/FnMut1 with any env type E) erase into
#   the same types through `erase(...)`; fn.mojo itself is unchanged.
# - Arity/convention shapes: DynFn0, DynFn1, DynFn2, DynFnMut1 (`Fn(&mut A)`),
#   DynFn1Mut1 (`Fn(A, &mut B)`), DynFn2Mut1 (`Fn(A, B, &mut C)`, the upstream handler shape
#   `Fn(States, Event, &mut Tx)`).
# - DynFnN are move-only (Box). RcDynFnN share one DynFnN through an ArcPointer (Rc<dyn Fn>);
#   the boxed closure is dropped with the last clone.
# - Rust FnMut state (a callback that mutates its own captures) is not supported directly:
#   capture an ArcPointer to a cell instead, as Rust code would use Rc<RefCell<_>>.
# - Imports only std and this package.

from std.memory import ArcPointer
from std.memory.alloc import unsafe_alloc
from rune_port_rt.`fn` import Fn0, Fn1, Fn2, FnMut1

comptime _Env = Pointer[NoneType, MutUntrackedOrigin]


# --- generic thunks (one instantiation per boxed type F) --------------------------------------


def _box[F: Movable & Deinitable](var f: F) -> _Env:
    var p = unsafe_alloc[F](1)
    p.unsafe_write(f^)
    return p.unsafe_bitcast[NoneType]()


def _drop[F: Movable & Deinitable](env: _Env):
    var p = env.unsafe_bitcast[F]()
    p.unsafe_deinit_pointee()
    p.unsafe_free()


def _call0[R: Movable, F: def() -> R](env: _Env) -> R:
    return env.unsafe_bitcast[F]()[]()


def _call1[A: AnyType, R: Movable, F: def(A) -> R](env: _Env, a: A) -> R:
    return env.unsafe_bitcast[F]()[](a)


def _call2[A: AnyType, B: AnyType, R: Movable, F: def(A, B) -> R](env: _Env, a: A, b: B) -> R:
    return env.unsafe_bitcast[F]()[](a, b)


def _call_mut1[A: AnyType, R: Movable, F: def(mut A) -> R](env: _Env, mut a: A) -> R:
    return env.unsafe_bitcast[F]()[](a)


def _call1_mut1[A: AnyType, B: AnyType, R: Movable, F: def(A, mut B) -> R](env: _Env, a: A, mut b: B) -> R:
    return env.unsafe_bitcast[F]()[](a, b)


def _call2_mut1[
    A: AnyType, B: AnyType, C: AnyType, R: Movable, F: def(A, B, mut C) -> R
](env: _Env, a: A, b: B, mut c: C) -> R:
    return env.unsafe_bitcast[F]()[](a, b, c)


# --- DynFn0 / DynFn1 / DynFn2 -----------------------------------------------------------------


struct DynFn0[R: Movable](Movable):
    """`Box<dyn Fn() -> R>` with the closure type erased."""

    var _env: _Env
    var _call: def(_Env) thin -> Self.R
    var _drop: def(_Env) thin -> None

    def __init__[F: def() -> Self.R](out self, var f: F):
        self._env = _box(f^)
        self._call = _call0[Self.R, F]
        self._drop = _drop[F]

    def __init__(out self, *, deinit move: Self):
        self._env = move._env
        self._call = move._call
        self._drop = move._drop

    def __deinit__(deinit self):
        self._drop(self._env)

    def __call__(self) -> Self.R:
        return self._call(self._env)


struct DynFn1[A: AnyType, R: Movable](Movable):
    """`Box<dyn Fn(&A) -> R>` with the closure type erased."""

    var _env: _Env
    var _call: def(_Env, Self.A) thin -> Self.R
    var _drop: def(_Env) thin -> None

    def __init__[F: def(Self.A) -> Self.R](out self, var f: F):
        self._env = _box(f^)
        self._call = _call1[Self.A, Self.R, F]
        self._drop = _drop[F]

    def __init__(out self, *, deinit move: Self):
        self._env = move._env
        self._call = move._call
        self._drop = move._drop

    def __deinit__(deinit self):
        self._drop(self._env)

    def __call__(self, a: Self.A) -> Self.R:
        return self._call(self._env, a)


struct DynFn2[A: AnyType, B: AnyType, R: Movable](Movable):
    """`Box<dyn Fn(&A, &B) -> R>` with the closure type erased."""

    var _env: _Env
    var _call: def(_Env, Self.A, Self.B) thin -> Self.R
    var _drop: def(_Env) thin -> None

    def __init__[F: def(Self.A, Self.B) -> Self.R](out self, var f: F):
        self._env = _box(f^)
        self._call = _call2[Self.A, Self.B, Self.R, F]
        self._drop = _drop[F]

    def __init__(out self, *, deinit move: Self):
        self._env = move._env
        self._call = move._call
        self._drop = move._drop

    def __deinit__(deinit self):
        self._drop(self._env)

    def __call__(self, a: Self.A, b: Self.B) -> Self.R:
        return self._call(self._env, a, b)


# --- shapes with a trailing `&mut` argument ---------------------------------------------------


struct DynFnMut1[A: AnyType, R: Movable](Movable):
    """`Box<dyn Fn(&mut A) -> R>` with the closure type erased."""

    var _env: _Env
    var _call: def(_Env, mut Self.A) thin -> Self.R
    var _drop: def(_Env) thin -> None

    def __init__[F: def(mut Self.A) -> Self.R](out self, var f: F):
        self._env = _box(f^)
        self._call = _call_mut1[Self.A, Self.R, F]
        self._drop = _drop[F]

    def __init__(out self, *, deinit move: Self):
        self._env = move._env
        self._call = move._call
        self._drop = move._drop

    def __deinit__(deinit self):
        self._drop(self._env)

    def __call__(self, mut a: Self.A) -> Self.R:
        return self._call(self._env, a)


struct DynFn1Mut1[A: AnyType, B: AnyType, R: Movable](Movable):
    """`Box<dyn Fn(&A, &mut B) -> R>` with the closure type erased."""

    var _env: _Env
    var _call: def(_Env, Self.A, mut Self.B) thin -> Self.R
    var _drop: def(_Env) thin -> None

    def __init__[F: def(Self.A, mut Self.B) -> Self.R](out self, var f: F):
        self._env = _box(f^)
        self._call = _call1_mut1[Self.A, Self.B, Self.R, F]
        self._drop = _drop[F]

    def __init__(out self, *, deinit move: Self):
        self._env = move._env
        self._call = move._call
        self._drop = move._drop

    def __deinit__(deinit self):
        self._drop(self._env)

    def __call__(self, a: Self.A, mut b: Self.B) -> Self.R:
        return self._call(self._env, a, b)


def _call1_mut1r[
    A: AnyType, B: AnyType, R: Movable, F: def(A, mut B) raises -> R
](env: _Env, a: A, mut b: B) raises -> R:
    return env.unsafe_bitcast[F]()[](a, b)


struct DynFn1Mut1Raises[A: AnyType, B: AnyType, R: Movable](Movable):
    """`Box<dyn Fn(&A, &mut B) -> R>` for closures that may raise (the upstream panic path)."""

    var _env: _Env
    var _call: def(_Env, Self.A, mut Self.B) thin raises -> Self.R
    var _drop: def(_Env) thin -> None

    def __init__[F: def(Self.A, mut Self.B) raises -> Self.R](out self, var f: F):
        self._env = _box(f^)
        self._call = _call1_mut1r[Self.A, Self.B, Self.R, F]
        self._drop = _drop[F]

    def __init__(out self, *, deinit move: Self):
        self._env = move._env
        self._call = move._call
        self._drop = move._drop

    def __deinit__(deinit self):
        self._drop(self._env)

    def __call__(self, a: Self.A, mut b: Self.B) raises -> Self.R:
        return self._call(self._env, a, b)


struct DynFn2Mut1[A: AnyType, B: AnyType, C: AnyType, R: Movable](Movable):
    """`Box<dyn Fn(&A, &B, &mut C) -> R>`: the upstream handler shape `Fn(States, Event, &mut Tx)`."""

    var _env: _Env
    var _call: def(_Env, Self.A, Self.B, mut Self.C) thin -> Self.R
    var _drop: def(_Env) thin -> None

    def __init__[F: def(Self.A, Self.B, mut Self.C) -> Self.R](out self, var f: F):
        self._env = _box(f^)
        self._call = _call2_mut1[Self.A, Self.B, Self.C, Self.R, F]
        self._drop = _drop[F]

    def __init__(out self, *, deinit move: Self):
        self._env = move._env
        self._call = move._call
        self._drop = move._drop

    def __deinit__(deinit self):
        self._drop(self._env)

    def __call__(self, a: Self.A, b: Self.B, mut c: Self.C) -> Self.R:
        return self._call(self._env, a, b, c)


# --- Rc<dyn Fn>: shared, cloneable handles -----------------------------------------------------


struct RcDynFn0[R: Movable](Copyable):
    var _rc: ArcPointer[DynFn0[Self.R]]

    def __init__(out self, var f: DynFn0[Self.R]):
        self._rc = ArcPointer(f^)

    def __call__(self) -> Self.R:
        return self._rc[]()

    def strong_count(self) -> Int:
        return Int(self._rc.count())


struct RcDynFn1[A: AnyType, R: Movable](Copyable):
    var _rc: ArcPointer[DynFn1[Self.A, Self.R]]

    def __init__(out self, var f: DynFn1[Self.A, Self.R]):
        self._rc = ArcPointer(f^)

    def __call__(self, a: Self.A) -> Self.R:
        return self._rc[](a)

    def strong_count(self) -> Int:
        return Int(self._rc.count())


struct RcDynFn2[A: AnyType, B: AnyType, R: Movable](Copyable):
    var _rc: ArcPointer[DynFn2[Self.A, Self.B, Self.R]]

    def __init__(out self, var f: DynFn2[Self.A, Self.B, Self.R]):
        self._rc = ArcPointer(f^)

    def __call__(self, a: Self.A, b: Self.B) -> Self.R:
        return self._rc[](a, b)

    def strong_count(self) -> Int:
        return Int(self._rc.count())


struct RcDynFnMut1[A: AnyType, R: Movable](Copyable):
    var _rc: ArcPointer[DynFnMut1[Self.A, Self.R]]

    def __init__(out self, var f: DynFnMut1[Self.A, Self.R]):
        self._rc = ArcPointer(f^)

    def __call__(self, mut a: Self.A) -> Self.R:
        return self._rc[](a)

    def strong_count(self) -> Int:
        return Int(self._rc.count())


struct RcDynFn1Mut1Raises[A: AnyType, B: AnyType, R: Movable](Copyable):
    """Shared `DynFn1Mut1Raises` (Rc-style): clones share one erased closure."""

    var _rc: ArcPointer[DynFn1Mut1Raises[Self.A, Self.B, Self.R]]

    def __init__(out self, var f: DynFn1Mut1Raises[Self.A, Self.B, Self.R]):
        self._rc = ArcPointer(f^)

    def __call__(self, a: Self.A, mut b: Self.B) raises -> Self.R:
        return self._rc[](a, b)

    def strong_count(self) -> Int:
        return Int(self._rc.count())


struct RcDynFn1Mut1[A: AnyType, B: AnyType, R: Movable](Copyable):
    var _rc: ArcPointer[DynFn1Mut1[Self.A, Self.B, Self.R]]

    def __init__(out self, var f: DynFn1Mut1[Self.A, Self.B, Self.R]):
        self._rc = ArcPointer(f^)

    def __call__(self, a: Self.A, mut b: Self.B) -> Self.R:
        return self._rc[](a, b)

    def strong_count(self) -> Int:
        return Int(self._rc.count())


struct RcDynFn2Mut1[A: AnyType, B: AnyType, C: AnyType, R: Movable](Copyable):
    var _rc: ArcPointer[DynFn2Mut1[Self.A, Self.B, Self.C, Self.R]]

    def __init__(out self, var f: DynFn2Mut1[Self.A, Self.B, Self.C, Self.R]):
        self._rc = ArcPointer(f^)

    def __call__(self, a: Self.A, b: Self.B, mut c: Self.C) -> Self.R:
        return self._rc[](a, b, c)

    def strong_count(self) -> Int:
        return Int(self._rc.count())


# --- erase: fn.mojo explicit-env callbacks into the erased types ------------------------------
# Each wraps the FnN in a closure that captures it by value, then boxes that closure.


def erase[R: Copyable & Deinitable, E: Copyable & Deinitable](var f: Fn0[R, E]) -> DynFn0[R]:
    def g() {var f^} -> R:
        return f()

    return DynFn0[R](g^)


def erase[
    A: Copyable & Deinitable, R: Copyable & Deinitable, E: Copyable & Deinitable
](var f: Fn1[A, R, E]) -> DynFn1[A, R]:
    def g(a: A) {var f^} -> R:
        return f(a)

    return DynFn1[A, R](g^)


def erase[
    A: Copyable & Deinitable, B: Copyable & Deinitable, R: Copyable & Deinitable, E: Copyable & Deinitable
](var f: Fn2[A, B, R, E]) -> DynFn2[A, B, R]:
    def g(a: A, b: B) {var f^} -> R:
        return f(a, b)

    return DynFn2[A, B, R](g^)


def erase[
    A: AnyType, R: Copyable & Deinitable, E: Copyable & Deinitable
](var f: FnMut1[A, R, E]) -> DynFnMut1[A, R]:
    def g(mut a: A) {var f^} -> R:
        return f(a)

    return DynFnMut1[A, R](g^)


# --- raising variants: `Box<dyn Fn(..) -> R>` whose closure may panic (a Mojo `raise`) ---------
# Same box/call/drop thunk pattern; the stored call pointer is `thin raises`.


def _call0r[R: Movable, F: def() raises -> R](env: _Env) raises -> R:
    return env.unsafe_bitcast[F]()[]()


def _call1r[A: AnyType, R: Movable, F: def(A) raises -> R](env: _Env, a: A) raises -> R:
    return env.unsafe_bitcast[F]()[](a)


def _call2r[
    A: AnyType, B: AnyType, R: Movable, F: def(A, B) raises -> R
](env: _Env, a: A, b: B) raises -> R:
    return env.unsafe_bitcast[F]()[](a, b)


def _call2_mut1r[
    A: AnyType, B: AnyType, C: AnyType, R: Movable, F: def(A, B, mut C) raises -> R
](env: _Env, a: A, b: B, mut c: C) raises -> R:
    return env.unsafe_bitcast[F]()[](a, b, c)


struct DynFn0Raises[R: Movable](Movable):
    var _env: _Env
    var _call: def(_Env) thin raises -> Self.R
    var _drop: def(_Env) thin -> None

    def __init__[F: def() raises -> Self.R](out self, var f: F):
        self._env = _box(f^)
        self._call = _call0r[Self.R, F]
        self._drop = _drop[F]

    def __init__(out self, *, deinit move: Self):
        self._env = move._env
        self._call = move._call
        self._drop = move._drop

    def __deinit__(deinit self):
        self._drop(self._env)

    def __call__(self) raises -> Self.R:
        return self._call(self._env)


struct DynFn1Raises[A: AnyType, R: Movable](Movable):
    var _env: _Env
    var _call: def(_Env, Self.A) thin raises -> Self.R
    var _drop: def(_Env) thin -> None

    def __init__[F: def(Self.A) raises -> Self.R](out self, var f: F):
        self._env = _box(f^)
        self._call = _call1r[Self.A, Self.R, F]
        self._drop = _drop[F]

    def __init__(out self, *, deinit move: Self):
        self._env = move._env
        self._call = move._call
        self._drop = move._drop

    def __deinit__(deinit self):
        self._drop(self._env)

    def __call__(self, a: Self.A) raises -> Self.R:
        return self._call(self._env, a)


struct DynFn2Raises[A: AnyType, B: AnyType, R: Movable](Movable):
    var _env: _Env
    var _call: def(_Env, Self.A, Self.B) thin raises -> Self.R
    var _drop: def(_Env) thin -> None

    def __init__[F: def(Self.A, Self.B) raises -> Self.R](out self, var f: F):
        self._env = _box(f^)
        self._call = _call2r[Self.A, Self.B, Self.R, F]
        self._drop = _drop[F]

    def __init__(out self, *, deinit move: Self):
        self._env = move._env
        self._call = move._call
        self._drop = move._drop

    def __deinit__(deinit self):
        self._drop(self._env)

    def __call__(self, a: Self.A, b: Self.B) raises -> Self.R:
        return self._call(self._env, a, b)


struct DynFn2Mut1Raises[A: AnyType, B: AnyType, C: AnyType, R: Movable](Movable):
    var _env: _Env
    var _call: def(_Env, Self.A, Self.B, mut Self.C) thin raises -> Self.R
    var _drop: def(_Env) thin -> None

    def __init__[F: def(Self.A, Self.B, mut Self.C) raises -> Self.R](out self, var f: F):
        self._env = _box(f^)
        self._call = _call2_mut1r[Self.A, Self.B, Self.C, Self.R, F]
        self._drop = _drop[F]

    def __init__(out self, *, deinit move: Self):
        self._env = move._env
        self._call = move._call
        self._drop = move._drop

    def __deinit__(deinit self):
        self._drop(self._env)

    def __call__(self, a: Self.A, b: Self.B, mut c: Self.C) raises -> Self.R:
        return self._call(self._env, a, b, c)


# --- Rc forms of the raising variants ---------------------------------------------------------


struct RcDynFn0Raises[R: Movable](Copyable):
    var _rc: ArcPointer[DynFn0Raises[Self.R]]

    def __init__(out self, var f: DynFn0Raises[Self.R]):
        self._rc = ArcPointer(f^)

    def __call__(self) raises -> Self.R:
        return self._rc[]()

    def strong_count(self) -> Int:
        return Int(self._rc.count())


struct RcDynFn1Raises[A: AnyType, R: Movable](Copyable):
    var _rc: ArcPointer[DynFn1Raises[Self.A, Self.R]]

    def __init__(out self, var f: DynFn1Raises[Self.A, Self.R]):
        self._rc = ArcPointer(f^)

    def __call__(self, a: Self.A) raises -> Self.R:
        return self._rc[](a)

    def strong_count(self) -> Int:
        return Int(self._rc.count())


struct RcDynFn2Raises[A: AnyType, B: AnyType, R: Movable](Copyable):
    var _rc: ArcPointer[DynFn2Raises[Self.A, Self.B, Self.R]]

    def __init__(out self, var f: DynFn2Raises[Self.A, Self.B, Self.R]):
        self._rc = ArcPointer(f^)

    def __call__(self, a: Self.A, b: Self.B) raises -> Self.R:
        return self._rc[](a, b)

    def strong_count(self) -> Int:
        return Int(self._rc.count())


struct RcDynFn2Mut1Raises[A: AnyType, B: AnyType, C: AnyType, R: Movable](Copyable):
    var _rc: ArcPointer[DynFn2Mut1Raises[Self.A, Self.B, Self.C, Self.R]]

    def __init__(out self, var f: DynFn2Mut1Raises[Self.A, Self.B, Self.C, Self.R]):
        self._rc = ArcPointer(f^)

    def __call__(self, a: Self.A, b: Self.B, mut c: Self.C) raises -> Self.R:
        return self._rc[](a, b, c)

    def strong_count(self) -> Int:
        return Int(self._rc.count())
