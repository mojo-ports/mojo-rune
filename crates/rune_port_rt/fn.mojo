# Port runtime helper (no upstream file).
#
# Stored callbacks: Rust `Box<dyn Fn(..) -> R>` (FnN) and `Rc<dyn Fn(..) -> R>` (RcFnN).
#
# Design: a thin function pointer plus an explicit environment value.
# - Mojo 1.3 rejects `var f: def(A) -> R` as a field ("is a trait"), but accepts a thin
#   function pointer field `var f: def(E, A) thin -> R`. Thin pointers cannot capture, so the
#   captured state is passed in as `env` and handed to the pointer on each call.
# - The env type E is a parameter. It defaults to the plain function pointer type, so a
#   callback built from a plain function (`fn1(f)`) has type `Fn1[A, R]`, and any number of
#   such callbacks fit in one `List[Fn1[A, R]]`.
# - Callbacks with captured state have type `Fn1[A, R, Env]`. All callbacks sharing one Env
#   type are interchangeable; full erasure across different Env types would need a raw
#   pointer vtable, which is not provided here.
# - A handler with a `mut` argument (Rust `Fn(&mut Ctx)`) uses FnMut1. For a closed set of
#   handlers, see fn_template.mojo instead.
# - Imports only std and this package.

from rune_port_rt.arc import Arc, Weak


# --- adapters that call a plain function pointer stored as env ---------------------------


def _plain0[R: Copyable & Deinitable](f: def() thin -> R) -> R:
    return f()


def _plain1[A: Copyable & Deinitable, R: Copyable & Deinitable](f: def(A) thin -> R, a: A) -> R:
    return f(a)


def _plain2[
    A: Copyable & Deinitable, B: Copyable & Deinitable, R: Copyable & Deinitable
](f: def(A, B) thin -> R, a: A, b: B) -> R:
    return f(a, b)


def _plain_mut1[A: AnyType, R: Copyable & Deinitable](f: def(mut A) thin -> R, mut a: A) -> R:
    return f(a)


# --- Fn0 / Fn1 / Fn2 / FnMut1 -------------------------------------------------------------


struct Fn0[R: Copyable & Deinitable, E: Copyable & Deinitable = def() thin -> R](Copyable):
    """`Box<dyn Fn() -> R>`: env plus `def(E) thin -> R`."""

    var env: Self.E
    var f: def(Self.E) thin -> Self.R

    def __init__(out self, var env: Self.E, f: def(Self.E) thin -> Self.R):
        self.env = env^
        self.f = f

    def __call__(self) -> Self.R:
        return self.f(self.env)


struct Fn1[
    A: Copyable & Deinitable, R: Copyable & Deinitable, E: Copyable & Deinitable = def(A) thin -> R
](Copyable):
    """`Box<dyn Fn(A) -> R>`: env plus `def(E, A) thin -> R`."""

    var env: Self.E
    var f: def(Self.E, Self.A) thin -> Self.R

    def __init__(out self, var env: Self.E, f: def(Self.E, Self.A) thin -> Self.R):
        self.env = env^
        self.f = f

    def __call__(self, a: Self.A) -> Self.R:
        return self.f(self.env, a)


struct Fn2[
    A: Copyable & Deinitable,
    B: Copyable & Deinitable,
    R: Copyable & Deinitable,
    E: Copyable & Deinitable = def(A, B) thin -> R,
](Copyable):
    """`Box<dyn Fn(A, B) -> R>`: env plus `def(E, A, B) thin -> R`."""

    var env: Self.E
    var f: def(Self.E, Self.A, Self.B) thin -> Self.R

    def __init__(out self, var env: Self.E, f: def(Self.E, Self.A, Self.B) thin -> Self.R):
        self.env = env^
        self.f = f

    def __call__(self, a: Self.A, b: Self.B) -> Self.R:
        return self.f(self.env, a, b)


struct FnMut1[A: AnyType, R: Copyable & Deinitable, E: Copyable & Deinitable = def(mut A) thin -> R](
    Copyable
):
    """`Box<dyn Fn(&mut A) -> R>`: env plus `def(E, mut A) thin -> R`."""

    var env: Self.E
    var f: def(Self.E, mut Self.A) thin -> Self.R

    def __init__(out self, var env: Self.E, f: def(Self.E, mut Self.A) thin -> Self.R):
        self.env = env^
        self.f = f

    def __call__(self, mut a: Self.A) -> Self.R:
        return self.f(self.env, a)


# --- constructors from plain functions ----------------------------------------------------


def fn0[R: Copyable & Deinitable](f: def() thin -> R) -> Fn0[R]:
    return Fn0[R](f, _plain0[R])


def fn1[A: Copyable & Deinitable, R: Copyable & Deinitable](f: def(A) thin -> R) -> Fn1[A, R]:
    return Fn1[A, R](f, _plain1[A, R])


def fn2[
    A: Copyable & Deinitable, B: Copyable & Deinitable, R: Copyable & Deinitable
](f: def(A, B) thin -> R) -> Fn2[A, B, R]:
    return Fn2[A, B, R](f, _plain2[A, B, R])


def fn_mut1[A: AnyType, R: Copyable & Deinitable](f: def(mut A) thin -> R) -> FnMut1[A, R]:
    return FnMut1[A, R](f, _plain_mut1[A, R])


# --- RcFn0 / RcFn1 / RcFn2: shared callbacks (Rust Rc<dyn Fn>) ------------------------------
# Clones share one FnN in an Arc; the FnN (and its env) is dropped with the last clone.


struct RcFn0[R: Copyable & Deinitable, E: Copyable & Deinitable = def() thin -> R](Copyable):
    var _arc: Arc[Fn0[Self.R, Self.E]]

    def __init__(out self, var f: Fn0[Self.R, Self.E]):
        self._arc = Arc[Fn0[Self.R, Self.E]](f^)

    def __call__(self) -> Self.R:
        return self._arc.get()()

    def strong_count(self) -> Int:
        return self._arc.strong_count()

    def downgrade(self) -> Weak[Fn0[Self.R, Self.E]]:
        return self._arc.downgrade()


struct RcFn1[
    A: Copyable & Deinitable, R: Copyable & Deinitable, E: Copyable & Deinitable = def(A) thin -> R
](Copyable):
    var _arc: Arc[Fn1[Self.A, Self.R, Self.E]]

    def __init__(out self, var f: Fn1[Self.A, Self.R, Self.E]):
        self._arc = Arc[Fn1[Self.A, Self.R, Self.E]](f^)

    def __call__(self, a: Self.A) -> Self.R:
        return self._arc.get()(a)

    def strong_count(self) -> Int:
        return self._arc.strong_count()

    def downgrade(self) -> Weak[Fn1[Self.A, Self.R, Self.E]]:
        return self._arc.downgrade()


struct RcFn2[
    A: Copyable & Deinitable,
    B: Copyable & Deinitable,
    R: Copyable & Deinitable,
    E: Copyable & Deinitable = def(A, B) thin -> R,
](Copyable):
    var _arc: Arc[Fn2[Self.A, Self.B, Self.R, Self.E]]

    def __init__(out self, var f: Fn2[Self.A, Self.B, Self.R, Self.E]):
        self._arc = Arc[Fn2[Self.A, Self.B, Self.R, Self.E]](f^)

    def __call__(self, a: Self.A, b: Self.B) -> Self.R:
        return self._arc.get()(a, b)

    def strong_count(self) -> Int:
        return self._arc.strong_count()

    def downgrade(self) -> Weak[Fn2[Self.A, Self.B, Self.R, Self.E]]:
        return self._arc.downgrade()
